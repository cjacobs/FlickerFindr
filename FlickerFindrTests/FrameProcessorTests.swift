//
//  FrameProcessorTests.swift
//  FlickerFindrTests
//

import CoreImage
import XCTest
@testable import FlickerFindr

final class FrameProcessorTests: XCTestCase {
    private let context = CIContext()
    private let frameRect = CGRect(x: 0, y: 0, width: 128, height: 128)

    /// A frame of a single gray level, from 0 (black) to 1 (white).
    private func frame(gray: CGFloat) -> CIImage {
        CIImage(color: CIColor(red: gray, green: gray, blue: gray))
            .cropped(to: frameRect)
    }

    /// The average gray level of an image, from 0 to 1.
    private func averageGray(_ image: CIImage) -> Double {
        let average = image.applyingFilter(
            "CIAreaAverage",
            parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)]
        )
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            average,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
        return Double(pixel[1]) / 255
    }

    private func averageGray(_ image: CGImage) -> Double {
        averageGray(CIImage(cgImage: image))
    }

    /// Feeds frames to a processor and returns what it returned for each.
    private func process(
        _ frames: [CIImage],
        settings: FilterSettings
    ) -> [ProcessedFrame?] {
        let processor = FrameProcessor(settings: settings, context: context)
        return frames.map { processor.process($0) }
    }

    func testReturnsOneResultPerUpdatePeriod() {
        var settings = FilterSettings()
        settings.framesPerUpdate = 4
        let results = process(Array(repeating: frame(gray: 0.5), count: 9), settings: settings)

        // The first frame has nothing to compare with, so the first result
        // comes one update period later.
        let resultIndices = results.indices.filter { results[$0] != nil }
        XCTAssertEqual(resultIndices, [4, 8])
    }

    func testImageDiffWithNoMaskShowsTheCameraFrame() throws {
        var settings = FilterSettings()
        settings.filterMode = .imageDiff
        settings.maskDisplayType = .none
        settings.framesPerUpdate = 1
        let input = frame(gray: 0.25)
        let result = try XCTUnwrap(process([input, input], settings: settings).last ?? nil)

        XCTAssertEqual(result.image.width, Int(frameRect.width))
        XCTAssertEqual(averageGray(result.image), averageGray(input), accuracy: 2.0 / 255)
    }

    func testMinMaxDiffIsBrightForFlickerAndDarkForSteadyLight() throws {
        var settings = FilterSettings()
        settings.filterMode = .minMax
        settings.minMaxDisplayType = .diff
        settings.framesPerUpdate = 4

        let flickering = (0..<9).map { frame(gray: $0.isMultiple(of: 2) ? 0 : 1) }
        let flickerResult = try XCTUnwrap(process(flickering, settings: settings).last ?? nil)
        XCTAssertGreaterThan(averageGray(flickerResult.image), 0.9)

        let steady = Array(repeating: frame(gray: 0.5), count: 9)
        let steadyResult = try XCTUnwrap(process(steady, settings: settings).last ?? nil)
        XCTAssertLessThan(averageGray(steadyResult.image), 0.02)
    }

    func testDifferenceIsLowForSteadyLightAndHighForFlicker() {
        var settings = FilterSettings()
        settings.framesPerUpdate = 2

        // The mask of two identical frames isn't completely black, so the
        // value for steady light is small but not 0.
        let steady = process(Array(repeating: frame(gray: 0.5), count: 9), settings: settings)
            .compactMap { $0 }
        XCTAssertFalse(steady.isEmpty)
        for result in steady {
            XCTAssertLessThan(result.difference, 0.1)
        }

        let flickering = (0..<9).map { frame(gray: $0.isMultiple(of: 2) ? 0 : 1) }
        let flicker = process(flickering, settings: settings).compactMap { $0 }
        XCTAssertFalse(flicker.isEmpty)
        for result in flicker {
            XCTAssertGreaterThan(result.difference, 0.5)
        }
    }

    func testSettingsChangesApplyToLaterFrames() {
        let processor = FrameProcessor(context: context)
        processor.settings.framesPerUpdate = 1
        let input = frame(gray: 0.5)

        XCTAssertNil(processor.process(input))  // nothing to compare with yet
        XCTAssertNotNil(processor.process(input))
        XCTAssertNotNil(processor.process(input))

        processor.settings.framesPerUpdate = 3
        let results = (0..<6).map { _ in processor.process(input) }
        XCTAssertEqual(results.filter { $0 != nil }.count, 2)
    }
}
