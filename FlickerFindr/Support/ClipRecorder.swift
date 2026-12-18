//
//  ClipRecorder.swift
//  FlickerFindr
//

import AVFoundation

/// Records a short clip of raw camera frames to a QuickTime movie.
///
/// Frames are retimed as they're written, so a high-frame-rate capture plays
/// back as slow motion at `playbackFrameRate` (240 fps captured → 30 fps
/// playback is 8× slower). Every captured frame becomes one movie frame.
///
/// The encoder only exists while a clip is being recorded; when idle,
/// `append` is just a lock and a nil check.
final class ClipRecorder: @unchecked Sendable {
    /// What a finished recording produced.
    struct Recording {
        let url: URL
        let framesWritten: Int
        /// Frames dropped because the encoder wasn't ready for them.
        let framesSkipped: Int
    }

    enum RecorderError: LocalizedError {
        case alreadyRecording
        case noFrames
        case writerFailed(Error?)

        var errorDescription: String? {
            switch self {
            case .alreadyRecording: "A clip is already being recorded."
            case .noFrames: "No frames were captured."
            case .writerFailed(let error):
                "Couldn't write the clip: \(error?.localizedDescription ?? "unknown error")"
            }
        }
    }

    /// Metadata keys recording how the clip was retimed, so the player can show
    /// real (capture) time instead of slowed-down movie time.
    static let captureFrameRateKey = "com.flickerfindr.capture-frame-rate"
    static let timeScaleKey = "com.flickerfindr.time-scale"

    let playbackFrameRate: Double

    private let lock = NSLock()
    private var session: Session?

    private final class Session {
        let url: URL
        let duration: TimeInterval
        let captureFrameRate: Double
        /// Movie seconds per real second (>= 1).
        let timeScale: Double
        let completion: (Result<Recording, Error>) -> Void

        var writer: AVAssetWriter?
        var receiver: AVAssetWriterInput.PixelBufferReceiver?
        var firstFrameTime: CMTime = .invalid
        var lastMediaTime: CMTime = .invalid
        var framesWritten = 0
        var framesSkipped = 0
        var isFinishing = false

        init(url: URL, duration: TimeInterval, captureFrameRate: Double, timeScale: Double,
             completion: @escaping (Result<Recording, Error>) -> Void) {
            self.url = url
            self.duration = duration
            self.captureFrameRate = captureFrameRate
            self.timeScale = timeScale
            self.completion = completion
        }
    }

    init(playbackFrameRate: Double = 30) {
        self.playbackFrameRate = playbackFrameRate
    }

    var isRecording: Bool {
        lock.withLock { session != nil }
    }

    /// Arms the recorder. The movie is created when the next frame arrives and
    /// finishes on its own after `duration` seconds of capture time (or on `stop()`).
    /// `completion` is called on the main queue.
    func start(
        url: URL,
        duration: TimeInterval,
        captureFrameRate: Double,
        completion: @escaping (Result<Recording, Error>) -> Void
    ) throws {
        try lock.withLock {
            guard session == nil else { throw RecorderError.alreadyRecording }
            let timeScale = max(1, captureFrameRate / playbackFrameRate)
            session = Session(
                url: url,
                duration: duration,
                captureFrameRate: captureFrameRate,
                timeScale: timeScale,
                completion: completion
            )
        }
    }

    /// Feeds one camera frame. Call this from the capture queue for every frame.
    func append(_ pixelBuffer: CVPixelBuffer, at captureTime: CMTime) {
        lock.lock()
        guard let session, !session.isFinishing else {
            lock.unlock()
            return
        }

        do {
            if session.writer == nil {
                try makeWriter(for: session, firstFrame: pixelBuffer)
                session.firstFrameTime = captureTime
            }

            let elapsed = captureTime - session.firstFrameTime
            if elapsed.seconds >= session.duration {
                lock.unlock()
                stop()
                return
            }

            let mediaTime = CMTimeMultiplyByFloat64(elapsed, multiplier: session.timeScale)
            if session.lastMediaTime.isValid, mediaTime <= session.lastMediaTime {
                lock.unlock()
                return
            }

            guard let receiver = session.receiver else {
                lock.unlock()
                return
            }
            let frame = CVReadOnlyPixelBuffer(unsafeBuffer: pixelBuffer)
            if try receiver.appendImmediately(frame, with: mediaTime) {
                session.framesWritten += 1
                session.lastMediaTime = mediaTime
            } else {
                // The encoder fell behind; better to lose a frame than stall capture.
                session.framesSkipped += 1
            }
            lock.unlock()
        } catch {
            session.isFinishing = true
            session.writer?.cancelWriting()
            lock.unlock()
            try? FileManager.default.removeItem(at: session.url)
            finish(session, with: .failure(error))
        }
    }

    /// Ends the current clip early. Safe to call when not recording.
    func stop() {
        lock.lock()
        guard let session, !session.isFinishing else {
            lock.unlock()
            return
        }
        session.isFinishing = true
        lock.unlock()

        guard let writer = session.writer, let receiver = session.receiver, session.framesWritten > 0
        else {
            session.writer?.cancelWriting()
            try? FileManager.default.removeItem(at: session.url)
            finish(session, with: .failure(RecorderError.noFrames))
            return
        }

        receiver.finish()
        let frameDuration = CMTime(seconds: 1 / playbackFrameRate, preferredTimescale: 600_000)
        writer.endSession(atSourceTime: session.lastMediaTime + frameDuration)
        writer.finishWriting { [self] in
            if writer.status == .completed {
                finish(session, with: .success(Recording(
                    url: session.url,
                    framesWritten: session.framesWritten,
                    framesSkipped: session.framesSkipped
                )))
            } else {
                try? FileManager.default.removeItem(at: session.url)
                finish(session, with: .failure(RecorderError.writerFailed(writer.error)))
            }
        }
    }

    // MARK: - Private

    private func finish(_ finished: Session, with result: Result<Recording, Error>) {
        lock.withLock {
            if session === finished { session = nil }
        }
        DispatchQueue.main.async {
            finished.completion(result)
        }
    }

    /// Called with `lock` held.
    private func makeWriter(for session: Session, firstFrame: CVPixelBuffer) throws {
        try? FileManager.default.removeItem(at: session.url)
        let writer = try AVAssetWriter(outputURL: session.url, fileType: .mov)

        let width = CVPixelBufferGetWidth(firstFrame)
        let height = CVPixelBufferGetHeight(firstFrame)
        // ~0.25 bits per pixel per (playback) frame: generous, since flicker
        // shows up as subtle brightness changes that heavy compression smears.
        let bitRate = Int(Double(width * height) * playbackFrameRate * 0.25)

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: playbackFrameRate,
                // Frequent keyframes and no B-frames keep scrubbing and
                // stepping backwards frame-by-frame fast.
                AVVideoMaxKeyFrameIntervalKey: Int(playbackFrameRate / 2),
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]

        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw RecorderError.writerFailed(nil)
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        // Deprecated in the iOS 27 SDK in favor of appendImmediately(), but it's
        // still what sizes the input's queue for live sources: measured on the
        // simulator, appendImmediately() at 240 fps accepts ~25% of frames
        // without this flag and 100% with it.
        input.expectsMediaDataInRealTime = true
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)

        writer.metadata = Self.metadata(
            captureFrameRate: session.captureFrameRate,
            timeScale: session.timeScale
        )

        try writer.start()
        writer.startSession(atSourceTime: .zero)

        session.writer = writer
        session.receiver = receiver
    }

    private static func metadata(captureFrameRate: Double, timeScale: Double) -> [AVMetadataItem] {
        let rate = AVMutableMetadataItem()
        rate.keySpace = .quickTimeMetadata
        rate.key = captureFrameRateKey as NSString
        rate.value = NSNumber(value: captureFrameRate)

        let scale = AVMutableMetadataItem()
        scale.keySpace = .quickTimeMetadata
        scale.key = timeScaleKey as NSString
        scale.value = NSNumber(value: timeScale)

        let description = AVMutableMetadataItem()
        description.identifier = .quickTimeMetadataDescription
        description.value = String(
            format: "Captured at %.0f fps, plays back %.0f× slower",
            captureFrameRate,
            timeScale
        ) as NSString

        return [rate, scale, description]
    }
}
