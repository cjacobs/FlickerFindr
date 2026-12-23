//
//  CameraController.swift
//  FlickerFindr
//

import AVFoundation
import Foundation

/// A camera the user can pick.
struct CameraOption: Identifiable, Hashable {
    /// The device's `uniqueID`.
    let id: String
    let name: String
}

/// Sets up and runs the camera, and holds the camera settings.
///
/// Captured frames go to `sampleBufferDelegate`, on a background queue.
/// Settings can change while the camera runs. The new value is applied on
/// the session queue.
@Observable class CameraController {
    var isRunning: Bool = false
    /// Why the camera couldn't start, if it couldn't.
    var errorMessage: String? = nil

    // camera
    /// The back cameras that can be used, wide angle first.
    private(set) var cameras: [CameraOption] = []
    /// The camera in use, by `CameraOption.id`.
    var selectedCameraID: String? = nil {
        didSet {
            guard selectedCameraID != oldValue else { return }
            settingsChanged()
        }
    }

    // frame rate
    /// The coarse frame rates offered.
    static let baseFrameRates: [Double] = [60, 120, 240]
    /// How far the fine frame rate control goes from the base rate.
    static let fineFrameRateSpan: Double = 10
    /// The base frame rates the selected camera supports.
    private(set) var availableBaseFrameRates: [Double] = baseFrameRates
    var baseFrameRate: Double = 240 {
        didSet {
            guard baseFrameRate != oldValue else { return }
            settingsChanged(resetFrameRate: true)
        }
    }
    /// The frame rate the camera captures at. The camera holds this rate
    /// exactly, even in dim light.
    var frameRate: Double = 240 {
        didSet {
            guard frameRate != oldValue, !isAdjusting else { return }
            applyFrameRate()
        }
    }
    /// The frame rates the fine control can choose, around `baseFrameRate`.
    private(set) var frameRateRange: ClosedRange<Double> = 230...240

    // zoom
    /// Most zoom offered, even if the camera can do more.
    static let maxZoom: CGFloat = 10
    var zoomFactor: CGFloat = 1 {
        didSet {
            guard zoomFactor != oldValue, !isAdjusting else { return }
            applyZoom()
        }
    }
    private(set) var zoomRange: ClosedRange<CGFloat> = 1...maxZoom

    // exposure
    /// Exposure bias in EV. Negative values darken the image, which keeps
    /// bright lights from saturating.
    var exposureBias: Float = 0 {
        didSet {
            guard exposureBias != oldValue, !isAdjusting else { return }
            applyExposureSettings()
        }
    }
    /// Stops the camera adjusting the exposure. The bias still applies.
    var isExposureLocked = false {
        didSet { applyExposureSettings() }
    }
    /// The bias values the current camera supports.
    private(set) var exposureBiasRange: ClosedRange<Float> = -8...8

    /// Receives the captured frames. Set it before calling `start()`.
    @ObservationIgnored weak var sampleBufferDelegate: AVCaptureVideoDataOutputSampleBufferDelegate?

    /// The cameras in `cameras`, by ID.
    @ObservationIgnored private var devices: [String: AVCaptureDevice] = [:]
    /// Set while one setting is being adjusted to fit another, so the
    /// adjustment doesn't reconfigure the camera again.
    @ObservationIgnored private var isAdjusting = false
    @ObservationIgnored private var hasStarted = false

    // Only used on `sessionQueue`.
    @ObservationIgnored private let captureSession = AVCaptureSession()
    @ObservationIgnored private let sessionQueue = DispatchQueue(label: "sessionQueue")
    @ObservationIgnored private let videoOutput = AVCaptureVideoDataOutput()
    @ObservationIgnored private var videoInput: AVCaptureDeviceInput? = nil
    /// The camera the session is using.
    @ObservationIgnored private var activeDevice: AVCaptureDevice? = nil

    /// Asks for camera access if needed, then finds the cameras and starts
    /// the default one.
    /// Does nothing after the first call.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        // Hold the session queue until the user answers the permission prompt.
        let queue = sessionQueue
        queue.suspend()
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            // Always resume: releasing a suspended queue crashes.
            defer { queue.resume() }
            guard let self else { return }
            if granted {
                findCameras()
            } else {
                showError("FlickerFindr needs camera access. You can allow it in Settings.")
            }
        }
    }

    func pause() {
        // Stopping takes a moment, so show it as stopped right away. That
        // way nothing (such as recording) starts in the meantime.
        isRunning = false
        sessionQueue.async { [weak self] in
            guard let self else { return }
            captureSession.stopRunning()
            updateIsRunning()
        }
    }

    func run() {
        sessionQueue.async { [weak self] in
            guard let self, videoInput != nil else { return }
            captureSession.startRunning()
            updateIsRunning()
        }
    }

    private func updateIsRunning() {
        let running = captureSession.isRunning
        DispatchQueue.main.async { [weak self] in
            self?.isRunning = running
        }
    }

    /// Finds the cameras, then selects the wide angle camera and starts it.
    private func findCameras() {
        let found = discoverDevices()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            devices = Dictionary(uniqueKeysWithValues: found.map { ($0.uniqueID, $0) })
            cameras = found.map { CameraOption(id: $0.uniqueID, name: $0.localizedName) }
            guard let first = cameras.first else { return }
            // Setting the selection configures the camera.
            if selectedCameraID == first.id {
                settingsChanged()
            } else {
                selectedCameraID = first.id
            }
            run()
        }
    }

    /// The back cameras with at least one of the base frame rates, wide
    /// angle first. Lens-switching virtual cameras are left out, since a
    /// lens change mid-capture would look like flicker.
    func discoverDevices() -> [AVCaptureDevice] {
        let cameraTypes: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .builtInUltraWideCamera,
            .builtInTelephotoCamera,
        ]

        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: cameraTypes,
            mediaType: .video,
            position: .back
        ).devices
        guard !devices.isEmpty else {
            showError("No camera found.")
            return []
        }

        let usable = devices
            .filter { !Self.supportedBaseFrameRates(for: $0).isEmpty }
            .sorted {
                (cameraTypes.firstIndex(of: $0.deviceType) ?? cameraTypes.count)
                    < (cameraTypes.firstIndex(of: $1.deviceType) ?? cameraTypes.count)
            }
        guard !usable.isEmpty else {
            showError("No camera supports \(Int(Self.baseFrameRates[0])) fps.")
            return []
        }
        return usable
    }

    // MARK: - Applying settings

    /// Fits the dependent settings to the selected camera and base frame
    /// rate, then reconfigures the camera with all of them.
    private func settingsChanged(resetFrameRate: Bool = false) {
        guard !isAdjusting else { return }
        isAdjusting = true
        defer { isAdjusting = false }

        guard let id = selectedCameraID, let device = devices[id] else { return }

        availableBaseFrameRates = Self.supportedBaseFrameRates(for: device)
        if !availableBaseFrameRates.contains(baseFrameRate),
            let fastest = availableBaseFrameRates.last
        {
            baseFrameRate = fastest
            frameRate = fastest
        }
        if resetFrameRate {
            frameRate = baseFrameRate
        }
        guard let format = Self.format(for: device, frameRate: baseFrameRate) else { return }

        frameRateRange = Self.fineFrameRateRange(
            base: baseFrameRate,
            supported: Self.frameRateLimits(of: format)
        )
        frameRate = frameRateRange.clamp(frameRate)

        zoomRange = device.minAvailableVideoZoomFactor...max(
            device.minAvailableVideoZoomFactor,
            min(format.videoMaxZoomFactor, Self.maxZoom)
        )
        zoomFactor = zoomRange.clamp(zoomFactor)

        exposureBiasRange = device.minExposureTargetBias...device.maxExposureTargetBias
        exposureBias = exposureBiasRange.clamp(exposureBias)

        let frameRate = frameRate
        let zoomFactor = zoomFactor
        sessionQueue.async { [weak self] in
            self?.configureSession(
                device: device, format: format, frameRate: frameRate, zoomFactor: zoomFactor)
        }
        applyExposureSettings()
    }

    /// Switches the session to `device` if needed and applies the format,
    /// frame rate and zoom. Call on `sessionQueue`.
    private func configureSession(
        device: AVCaptureDevice, format: AVCaptureDevice.Format,
        frameRate: Double, zoomFactor: CGFloat
    ) {
        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }
        captureSession.sessionPreset = .inputPriority

        if videoInput?.device != device {
            if let videoInput {
                captureSession.removeInput(videoInput)
                self.videoInput = nil
                activeDevice = nil
            }
            let input: AVCaptureDeviceInput
            do {
                input = try AVCaptureDeviceInput(device: device)
            } catch {
                showError("Couldn't open \(device.localizedName): \(error.localizedDescription)")
                return
            }
            guard captureSession.canAddInput(input) else {
                showError("Couldn't use \(device.localizedName).")
                return
            }
            captureSession.addInput(input)
            videoInput = input
            activeDevice = device
        }

        if !captureSession.outputs.contains(videoOutput) {
            videoOutput.setSampleBufferDelegate(
                sampleBufferDelegate,
                queue: DispatchQueue(label: "sampleBufferQueue")
            )
            // TODO: make `alwaysDiscardsLateVideoFrames` be selectable
            videoOutput.alwaysDiscardsLateVideoFrames = true
            guard captureSession.canAddOutput(videoOutput) else { return }
            captureSession.addOutput(videoOutput)
        }

        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if device.activeFormat != format {
                device.activeFormat = format
            }
            setFrameRate(frameRate, on: device)
            setZoom(zoomFactor, on: device)
        } catch {
            showError("Couldn't configure \(device.localizedName): \(error.localizedDescription)")
        }

        // A new input makes a new connection, so set it up each time.
        if let connection = videoOutput.connection(with: .video) {
            connection.videoRotationAngle = 90.0
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .lowLatency
            }
        }
    }

    private func applyFrameRate() {
        let frameRate = frameRate
        withActiveDevice { self.setFrameRate(frameRate, on: $0) }
    }

    private func applyZoom() {
        let zoomFactor = zoomFactor
        withActiveDevice { self.setZoom(zoomFactor, on: $0) }
    }

    /// Applies `exposureBias` and `isExposureLocked` to the current camera.
    private func applyExposureSettings() {
        let bias = exposureBias
        let locked = isExposureLocked
        withActiveDevice { device in
            let mode: AVCaptureDevice.ExposureMode =
                locked ? .locked : .continuousAutoExposure
            if device.isExposureModeSupported(mode) {
                device.exposureMode = mode
            }
            let clampedBias = min(
                max(bias, device.minExposureTargetBias),
                device.maxExposureTargetBias
            )
            device.setExposureTargetBias(clampedBias)
        }
    }

    /// Runs `body` on the session queue with the active camera locked for
    /// configuration. Does nothing if no camera is active yet.
    private func withActiveDevice(_ body: @escaping (AVCaptureDevice) -> Void) {
        sessionQueue.async { [weak self] in
            guard let device = self?.activeDevice else { return }
            do {
                try device.lockForConfiguration()
            } catch {
                print("Couldn't lock the camera for configuration: \(error)")
                return
            }
            defer { device.unlockForConfiguration() }
            body(device)
        }
    }

    /// Sets an exact frame duration, so the camera can't slow down in dim
    /// light. The device must be locked.
    private func setFrameRate(_ frameRate: Double, on device: AVCaptureDevice) {
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        guard let shortest = ranges.map(\.minFrameDuration).min(),
            let longest = ranges.map(\.maxFrameDuration).max()
        else { return }
        // 1/rate as an exact fraction: 1000 / (rate × 1000). Rounding it to
        // a decimal number of seconds can land just outside the format's
        // range (240.04 fps), which throws.
        let exact = CMTime(value: 1000, timescale: CMTimeScale((frameRate * 1000).rounded()))
        let duration = min(max(exact, shortest), longest)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    /// The device must be locked.
    private func setZoom(_ zoomFactor: CGFloat, on device: AVCaptureDevice) {
        let limits = device.minAvailableVideoZoomFactor...device.maxAvailableVideoZoomFactor
        device.videoZoomFactor = limits.clamp(zoomFactor)
    }

    private func showError(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.errorMessage = message
        }
    }

    // MARK: - Formats

    /// The base frame rates some format of `device` supports.
    static func supportedBaseFrameRates(for device: AVCaptureDevice) -> [Double] {
        let limits = device.formats.map(frameRateLimits(of:))
        return baseFrameRates.filter { rate in limits.contains { $0.contains(rate) } }
    }

    /// A format of `device` that supports `frameRate`, preferring one that
    /// leaves room for the fine control above it, then the first listed
    /// (the smallest image).
    static func format(for device: AVCaptureDevice, frameRate: Double) -> AVCaptureDevice.Format? {
        let index = bestFormatIndex(
            frameRateLimits: device.formats.map(frameRateLimits(of:)),
            frameRate: frameRate
        )
        return index.map { device.formats[$0] }
    }

    /// The index of the format `format(for:frameRate:)` picks, given each
    /// format's frame rate limits.
    static func bestFormatIndex(
        frameRateLimits: [ClosedRange<Double>], frameRate: Double
    ) -> Int? {
        let candidates = frameRateLimits.indices.filter { frameRateLimits[$0].contains(frameRate) }
        // The first of those that reach furthest above the rate, up to the
        // fine control's span.
        func headroom(_ index: Int) -> Double {
            min(frameRateLimits[index].upperBound, frameRate + fineFrameRateSpan)
        }
        return candidates.max { headroom($0) < headroom($1) || (headroom($0) == headroom($1) && $0 > $1) }
    }

    /// The lowest to highest frame rate a format supports.
    static func frameRateLimits(of format: AVCaptureDevice.Format) -> ClosedRange<Double> {
        let ranges = format.videoSupportedFrameRateRanges
        guard let low = ranges.map(\.minFrameRate).min(),
            let high = ranges.map(\.maxFrameRate).max()
        else { return 0...0 }
        return low...high
    }

    /// The range for the fine control: `fineFrameRateSpan` either side of
    /// `base`, within what the format supports.
    static func fineFrameRateRange(
        base: Double, supported: ClosedRange<Double>
    ) -> ClosedRange<Double> {
        let wanted = (base - fineFrameRateSpan)...(base + fineFrameRateSpan)
        return wanted.clamped(to: supported)
    }

    #if DEBUG
    /// Fills in a camera list without real cameras, for previews.
    func useSampleCameras() {
        isAdjusting = true
        defer { isAdjusting = false }
        cameras = [
            CameraOption(id: "wide", name: "Back Camera"),
            CameraOption(id: "ultraWide", name: "Back Ultra Wide Camera"),
            CameraOption(id: "telephoto", name: "Back Telephoto Camera"),
        ]
        selectedCameraID = "wide"
    }
    #endif
}

extension ClosedRange {
    /// `value`, moved inside the range if it's outside.
    func clamp(_ value: Bound) -> Bound {
        Swift.min(Swift.max(value, lowerBound), upperBound)
    }
}
