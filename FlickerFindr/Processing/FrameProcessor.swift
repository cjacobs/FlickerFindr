//
//  FrameProcessor.swift
//  FlickerFindr
//

import CoreImage
import CoreImage.CIFilterBuiltins
import os

/// The result of one update period.
struct ProcessedFrame {
    /// The image to display.
    let image: CGImage
    /// How much the mask's average brightness changed since the last update.
    let difference: Float
}

/// Turns camera frames into the image to display and a frame-difference value.
///
/// Call `process(_:)` with every captured frame, always from the same thread.
/// It has no camera code, so tests can feed it any images.
final class FrameProcessor {
    private let lockedSettings: OSAllocatedUnfairLock<FilterSettings>

    /// Can be changed from any thread. Each frame uses the settings as they
    /// were when it started processing.
    var settings: FilterSettings {
        get { lockedSettings.withLock { $0 } }
        set { lockedSettings.withLock { $0 = newValue } }
    }

    private let context: CIContext
    private var chunkFrameIndex = 0
    private var prevProcessedFrame: CIImage? = nil
    private var prevAverageBrightness: Float = 0.0
    private var isMinPhase: Bool = true

    private let diffFilter = CIFilter.colorAbsoluteDifference()
    private let minFilter: MinFilter
    private let maxFilter: MaxFilter
    private let colorMaskFilter = CIColorMaskFilter()

    // CIFilters
    // gaussian blur
    // componentMultiply
    // colorAbsoluteDifference
    // componentAdd
    // componentMax
    // divide
    // falseColor (for grayscale conversion)
    // gammaAdjust
    // CIAreaAverage

    init(
        settings: FilterSettings = FilterSettings(),
        context: CIContext = CIContext()
    ) {
        self.lockedSettings = OSAllocatedUnfairLock(initialState: settings)
        self.context = context
        self.minFilter = MinFilter(context: context)
        self.maxFilter = MaxFilter(context: context)
    }

    /// Processes one captured frame.
    ///
    /// Returns a result once every `framesPerUpdate` frames, and `nil` for
    /// the others.
    func process(_ inputFrame: CIImage) -> ProcessedFrame? {
        let settings = self.settings
        defer {
            chunkFrameIndex = (chunkFrameIndex + 1) % max(1, settings.framesPerUpdate)
        }

        let processedFrame = preprocessFrame(
            inputFrame,
            blurRadius: settings.blurRadius
        )
        defer { self.prevProcessedFrame = processedFrame }

        if settings.useMinFilter {
            minFilter.processFrame(frame: inputFrame)
        }

        if settings.useMaxFilter {
            maxFilter.processFrame(frame: inputFrame)
        }

        if chunkFrameIndex != 0 { return nil }
        // the following only happens once per `framesPerUpdate` frames

        guard let prevProcessedFrame else { return nil }

        // The mask is always computed, whatever the display settings, because
        // the difference bars are based on it.
        let maskImage = makeMaskImage(
            currentFrame: processedFrame,
            prevFrame: prevProcessedFrame,
            divisorConstant: settings.divisorConstant
        )

        // this is expensive! and maybe worthless!
        let avgFrameDifference = averageBrightness(maskImage) ?? 0
        defer { prevAverageBrightness = avgFrameDifference }
        let diff = abs(avgFrameDifference - prevAverageBrightness)

        // TODO: make a clone of displayFrame
        let displayFrame = getDisplayFrame(
            frame: inputFrame,
            mask: settings.useMask ? maskImage : nil,
            settings: settings
        )

        defer {
            if settings.useMinFilter { minFilter.reset() }
            if settings.useMaxFilter { maxFilter.reset() }
        }

        guard
            let cgImage = context.createCGImage(
                displayFrame,
                from: displayFrame.extent
            )
        else { return nil }

        return ProcessedFrame(image: cgImage, difference: diff)
    }

    func maskDisplayFrame(
        frame: CIImage,
        mask: CIImage,
        maskDisplayType: MaskDisplay
    ) -> CIImage {
        let multFilter = CIBlendKernel.componentMultiply

        let filter = colorMaskFilter
        filter.inputImage1 = frame
        filter.inputImage2 = mask

        return switch maskDisplayType {
        case .masked:
            multFilter.apply(foreground: frame, background: mask)!
        case .colormap:
            filter.outputImage!
        case .none:
            frame
        }

    }

    func computeDiff(image1: CIImage, image2: CIImage) -> CIImage {
        diffFilter.inputImage = image1
        diffFilter.inputImage2 = image2
        let diffImage = diffFilter.outputImage!
        return diffImage
    }

    // difference value between 2 processed images
    // TODO: implement this in Metal
    func makeMaskImage(
        currentFrame: CIImage,
        prevFrame: CIImage,
        divisorConstant: CGFloat
    ) -> CIImage? {
        let diffImage = computeDiff(image1: currentFrame, image2: prevFrame)

        let maxFilter = CIBlendKernel.componentMax
        let maxImage = maxFilter.apply(
            foreground: currentFrame,
            background: prevFrame
        )!

        let constImage = CIImage(
            color: CIColor(
                red: divisorConstant,
                green: divisorConstant,
                blue: divisorConstant
            )
        ).cropped(to: maxImage.extent)
        let addFilter = CIBlendKernel.componentAdd
        let divisorImage = addFilter.apply(
            foreground: maxImage,
            background: constImage
        )!

        let divideFilter = CIBlendKernel.divide  // bg / fg
        let divideImage = divideFilter.apply(
            foreground: divisorImage,
            background: diffImage
        )

        return divideImage
    }

    func blurImage(_ image: CIImage, blurRadius: Double) -> CIImage {
        let result = image.applyingFilter(
            "CIGaussianBlur",
            parameters: [
                kCIInputRadiusKey: NSNumber(value: blurRadius)
            ]
        ).cropped(
            to: image.extent.insetBy(
                dx: CGFloat(blurRadius),
                dy: CGFloat(blurRadius)
            )
        )
        return result
    }

    // preprocessing images before they're differenced
    func preprocessFrame(
        _ image: CIImage,
        blurRadius: Double = 2,
        gamma: Float = 4
    ) -> CIImage {
        let falseColorFilter = CIFilter.falseColor()
        falseColorFilter.color0 = .black
        falseColorFilter.color1 = .white
        falseColorFilter.inputImage = image

        let grayscale = falseColorFilter.outputImage!
        let gray = grayscale.applyingFilter(
            "CIGaussianBlur",
            parameters: [
                kCIInputRadiusKey: NSNumber(value: blurRadius)
            ]
        ).cropped(
            to: grayscale.extent.insetBy(
                dx: CGFloat(blurRadius),
                dy: CGFloat(blurRadius)
            )
        )

        let gammaFilter = CIFilter.gammaAdjust()
        gammaFilter.inputImage = gray
        gammaFilter.power = gamma

        let output = gammaFilter.outputImage!
        return output
    }

    func averageBrightness(_ image: CIImage?) -> Float? {
        guard let image else { return nil }
        let cropVector = CIVector(cgRect: image.extent)

        let outputImage = image.applyingFilter(
            "CIAreaAverage",
            parameters: [
                kCIInputImageKey: image, kCIInputExtentKey: cropVector,
            ]
        )

        guard
            let cgImage = context.createCGImage(
                outputImage,
                from: CGRect(x: 0, y: 0, width: 1, height: 1)
            ),
            let dataProvider = cgImage.dataProvider,
            let data = CFDataGetBytePtr(dataProvider.data)
        else { return nil }

        // TODO: convert RGB to Luminance
        return Float(data[1]) / 255
    }

    func getDisplayFrame(
        frame: CIImage,
        mask: CIImage?,
        settings: FilterSettings
    ) -> CIImage {
        let displayFrame: CIImage? =
            switch settings.filterMode {
            case .minMax:
                switch settings.minMaxDisplayType {
                case .min:
                    minFilter.outputImage
                case .max:
                    maxFilter.outputImage
                case .alternating:
                    isMinPhase ? minFilter.outputImage : maxFilter.outputImage
                case .diff:
                    if let minImage = minFilter.outputImage,
                        let maxImage = maxFilter.outputImage
                    {
                        computeDiff(image1: minImage, image2: maxImage)
                    } else {
                        nil
                    }
                }
            case .imageDiff:
                if let mask {
                    maskDisplayFrame(
                        frame: frame,
                        mask: mask,
                        maskDisplayType: settings.maskDisplayType
                    )
                } else {
                    frame
                }
            }

        if settings.minMaxDisplayType == .alternating {
            isMinPhase.toggle()
        }

        return displayFrame ?? frame
    }
}
