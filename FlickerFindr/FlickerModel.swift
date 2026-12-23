//
//  FlickerModel.swift
//  FlickerFindr
//
//  Created by Charles Jacobs on 1/22/24.
//

// Taken from tutorial at: https://github.com/daved01/LiveCameraSwiftUI/blob/main/LiveCameraSwiftUI/FrameHandler.swift

import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

typealias FrameInfo = (difference: Float, frame: CGImage?, dropped: Bool)
typealias TimeIntervalFrameList = TimeIntervalList<FrameInfo>

@Observable class FlickerModel: NSObject {
    var frame: CGImage? = nil
    let visibleTimeSpan: TimeInterval = 1
    var droppedFrames: TimeIntervalList<Int>
    var frameDifferenceValues: TimeIntervalFrameList

    /// Settings for the frame processing. Changes take effect from the next
    /// captured frame.
    var filterSettings = FilterSettings() {
        didSet { processor.settings = filterSettings }
    }

    let camera = CameraController()
    @ObservationIgnored private let processor = FrameProcessor()

    @ObservationIgnored private var prevCapturedFrame: CIImage? = nil
    private var prevDisplayFrame: CIImage? = nil

    // clip recording
    @ObservationIgnored private let clipRecorder = ClipRecorder()
    var clipDuration: TimeInterval = 2
    var isRecordingClip = false
    var clipStatus: String? = nil

    @ObservationIgnored private var prevCaptureTimestamp: CMTime = .negativeInfinity
    @ObservationIgnored private var prevProcessTimestamp: CMTime = .negativeInfinity

    override init() {
        self.droppedFrames = TimeIntervalList<Int>(span: 1.0)
        self.frameDifferenceValues = TimeIntervalFrameList(span: 1.0)

        super.init()
    }

    func start() {
        camera.sampleBufferDelegate = self
        camera.start()
    }

    func pause() {
        clipRecorder.stop()
        camera.pause()
    }

    func run() {
        camera.run()
    }
    
    /// Records the next `clipDuration` seconds of raw camera frames to a new clip.
    func recordClip() {
        guard camera.isRunning, !isRecordingClip else { return }
        do {
            let url = try ClipStore.newClipURL()
            try clipRecorder.start(
                url: url,
                duration: clipDuration,
                captureFrameRate: camera.frameRate
            ) { [weak self] result in
                guard let self else { return }
                isRecordingClip = false
                switch result {
                case .success(let recording):
                    clipStatus = "Saved \(recording.framesWritten) frames"
                    if recording.framesSkipped > 0 {
                        clipStatus! += " (\(recording.framesSkipped) dropped: encoder busy)"
                    }
                case .failure(let error):
                    clipStatus = error.localizedDescription
                }
            }
            isRecordingClip = true
            clipStatus = "Recording…"
        } catch {
            clipStatus = error.localizedDescription
        }
    }

    /// Ends the clip being recorded early (it's still saved).
    func stopClip() {
        clipRecorder.stop()
    }
}

//
// AVCaptureVideoDataOutputSampleBufferDelegate protocol
//
extension FlickerModel: AVCaptureVideoDataOutputSampleBufferDelegate {
    //
    // Captured a frame handler
    //
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let captureTimestamp = sampleBuffer.presentationTimeStamp
               
        prevCaptureTimestamp = captureTimestamp
        prevProcessTimestamp = captureTimestamp

        // Raw frames go to the clip recorder (a no-op unless a clip is being recorded).
        if let cameraBuffer = sampleBuffer.imageBuffer {
            clipRecorder.append(cameraBuffer, at: captureTimestamp)
        }

        guard let imageBuffer = sampleBuffer.imageBuffer?.copy() ?? nil
        else { return }

        let inputFrame = CIImage(cvPixelBuffer: imageBuffer)

        defer { self.prevCapturedFrame = inputFrame }

        guard let result = processor.process(inputFrame) else { return }

        // The views read frameDifferenceValues on the main thread, so only
        // change it there.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.frameDifferenceValues.append(
                (difference: result.difference, frame: nil, dropped: false),
                t: captureTimestamp
            )
            self.withMutation(keyPath: \.frameDifferenceValues) {}
            self.frame = result.image
        }

    }

    //
    // Dropped frame handler
    //
    func captureOutput(
        _ output: AVCaptureOutput,
        didDrop sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let timestamp = sampleBuffer.presentationTimeStamp
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.frameDifferenceValues.append(
                (difference: 1.0, frame: nil, dropped: true),
                t: timestamp
            )
            self.withMutation(keyPath: \.frameDifferenceValues) {}
            self.droppedFrames.append(1, t: timestamp)
            self.withMutation(keyPath: \.droppedFrames) {
            }
        }

//        let reason = CMGetAttachment(
//            sampleBuffer,
//            key: kCMSampleBufferAttachmentKey_DroppedFrameReason,
//            attachmentModeOut: nil
//        )
//        // TODO: if frame was late, print how late
//        print(
//            "reason \(String(describing: reason))"
//        )
    }
}
