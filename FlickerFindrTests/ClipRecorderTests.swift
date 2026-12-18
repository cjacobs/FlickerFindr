//
//  ClipRecorderTests.swift
//  FlickerFindrTests
//

import AVFoundation
import XCTest
@testable import FlickerFindr

final class ClipRecorderTests: XCTestCase {
    private var outputURL: URL!

    override func setUpWithError() throws {
        outputURL = FileManager.default.temporaryDirectory
            .appending(path: "ClipRecorderTests-\(UUID().uuidString).mov")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: outputURL)
    }

    /// Feeds 3 s of synthetic 240 fps frames, paced like a camera, into a 2 s clip.
    func testRecordsSlowMotionClipThatStopsOnItsOwn() async throws {
        let recorder = ClipRecorder(playbackFrameRate: 30)
        let finished = expectation(description: "clip finished")
        var result: Result<ClipRecorder.Recording, Error>?

        try recorder.start(url: outputURL, duration: 2, captureFrameRate: 240) {
            result = $0
            finished.fulfill()
        }
        XCTAssertTrue(recorder.isRecording)

        await feedFrames(to: recorder, fps: 240, seconds: 3)
        await fulfillment(of: [finished], timeout: 10)

        let recording = try XCTUnwrap(result).get()
        XCTAssertFalse(recorder.isRecording)

        let loaded = await ClipInfo.load(from: recording.url)
        let info = try XCTUnwrap(loaded)
        XCTAssertEqual(info.captureFrameRate, 240)
        XCTAssertEqual(info.timeScale, 8)
        XCTAssertEqual(info.realDuration, 2, accuracy: 0.05)
        XCTAssertEqual(info.mediaDuration, 16, accuracy: 0.4)

        // Every frame in the 2 s window is either in the file or reported as skipped.
        let frames = try await countVideoSamples(in: recording.url)
        XCTAssertEqual(frames, recording.framesWritten)
        XCTAssertEqual(Double(recording.framesWritten + recording.framesSkipped), 480, accuracy: 2)
        // The simulator's software encoder can't always keep up with 240 fps;
        // the device's hardware encoder should. Still, most frames must land.
        XCTAssertGreaterThan(recording.framesWritten, 400)
        print("ClipRecorderTests: wrote \(recording.framesWritten), skipped \(recording.framesSkipped)")
    }

    func testStopEndsClipEarly() async throws {
        let recorder = ClipRecorder()
        let finished = expectation(description: "clip finished")
        var result: Result<ClipRecorder.Recording, Error>?

        try recorder.start(url: outputURL, duration: 4, captureFrameRate: 240) {
            result = $0
            finished.fulfill()
        }
        await feedFrames(to: recorder, fps: 240, seconds: 0.5)
        recorder.stop()
        await fulfillment(of: [finished], timeout: 10)

        let recording = try XCTUnwrap(result).get()
        let loaded = await ClipInfo.load(from: recording.url)
        let info = try XCTUnwrap(loaded)
        XCTAssertEqual(info.realDuration, 0.5, accuracy: 0.1)
    }

    func testStopWithoutFramesFails() async throws {
        let recorder = ClipRecorder()
        let finished = expectation(description: "clip finished")
        var result: Result<ClipRecorder.Recording, Error>?

        try recorder.start(url: outputURL, duration: 2, captureFrameRate: 240) {
            result = $0
            finished.fulfill()
        }
        recorder.stop()
        await fulfillment(of: [finished], timeout: 5)

        XCTAssertThrowsError(try XCTUnwrap(result).get())
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path(percentEncoded: false)))
    }

    func testCannotStartTwice() throws {
        let recorder = ClipRecorder()
        try recorder.start(url: outputURL, duration: 2, captureFrameRate: 240) { _ in }
        XCTAssertThrowsError(
            try recorder.start(url: outputURL, duration: 2, captureFrameRate: 240) { _ in }
        )
    }

    // MARK: - Helpers

    /// Appends camera-sized frames that alternate brightness, like a flickering LED.
    private func feedFrames(to recorder: ClipRecorder, fps: Double, seconds: Double) async {
        let bright = makePixelBuffer(luma: 235)
        let dark = makePixelBuffer(luma: 40)
        let frameCount = Int(fps * seconds)
        let start = CMTime(seconds: 1000, preferredTimescale: 1_000_000_000)
        let interval = 1 / fps
        let clock = ContinuousClock()
        let begin = clock.now

        for i in 0..<frameCount {
            let time = start + CMTime(seconds: Double(i) * interval, preferredTimescale: 1_000_000_000)
            recorder.append(i % 4 < 2 ? bright : dark, at: time)
            try? await clock.sleep(until: begin + .seconds(Double(i + 1) * interval))
        }
    }

    private func makePixelBuffer(luma: UInt8, width: Int = 1280, height: Int = 720) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            attributes as CFDictionary, &buffer
        )
        let pixelBuffer = buffer!
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        let yBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0) * CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        memset(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0), Int32(luma), yBytes)
        let cBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1) * CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
        memset(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1), 128, cBytes)
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        return pixelBuffer
    }

    private func countVideoSamples(in url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { count += 1 }
        }
        return count
    }
}
