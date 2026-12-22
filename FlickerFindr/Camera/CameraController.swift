//
//  CameraController.swift
//  FlickerFindr
//

import AVFoundation
import Foundation

/// Sets up and runs the camera, and holds the camera settings.
///
/// Captured frames go to `sampleBufferDelegate`, on a background queue.
@Observable class CameraController {
    var isRunning: Bool = false
    var desiredFps: Double = 240
    /// Highest frame rate of the active capture format.
    var captureFrameRate: Double = 0
    var currentDevice: AVCaptureDevice? = nil
    /// Why the camera couldn't start, if it couldn't.
    var errorMessage: String? = nil

    // exposure
    /// Exposure bias in EV. Negative values darken the image, which keeps
    /// bright lights from saturating.
    var exposureBias: Float = 0 {
        didSet { applyExposureSettings() }
    }
    /// Stops the camera adjusting the exposure. The bias still applies.
    var isExposureLocked = false {
        didSet { applyExposureSettings() }
    }
    /// The bias values the current camera supports.
    var exposureBiasRange: ClosedRange<Float> = -8...8

    typealias DeviceMap = [AVCaptureDevice: [(
        format: AVCaptureDevice.Format, frameRate: AVFrameRateRange
    )]]

    var availableDeviceMap: DeviceMap = [:]
    var availableDeviceNames: [String] {
        availableDeviceMap.keys.map { $0.localizedName }
    }

    /// Receives the captured frames. Set it before calling `start()`.
    @ObservationIgnored weak var sampleBufferDelegate: AVCaptureVideoDataOutputSampleBufferDelegate?

    @ObservationIgnored private var permissionGranted = false
    @ObservationIgnored private let captureSession = AVCaptureSession()
    @ObservationIgnored private let sessionQueue = DispatchQueue(label: "sessionQueue")

    func start() {
        self.checkPermission()
        sessionQueue.async { [unowned self] in
            self.setUpCaptureSession()
            self.run()
        }
    }

    func pause() {
        sessionQueue.async { [unowned self] in
            self.captureSession.stopRunning()
            isRunning = self.captureSession.isRunning
            self.withMutation(keyPath: \.isRunning) {}
        }

    }

    func run() {
        sessionQueue.async { [unowned self] in
            self.captureSession.startRunning()
            isRunning = self.captureSession.isRunning
            self.withMutation(keyPath: \.isRunning) {}
        }
    }
    
    func checkPermission() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:  // The user has previously granted access to the camera.
            self.permissionGranted = true

        case .notDetermined:  // The user has not yet been asked for camera access.
            self.requestPermission()

        // Combine the two other cases into the default case
        default:
            self.permissionGranted = false
        }
    }

    func requestPermission() {
        // Strong reference not a problem here but might become one in the future.
        AVCaptureDevice.requestAccess(for: .video) { [unowned self] granted in
            self.permissionGranted = granted
        }
    }

    func setUpCaptureSession() {
        guard permissionGranted else {
            // On first launch the permission prompt may still be up, so only
            // complain if access was actually refused.
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .denied, .restricted:
                showError("FlickerFindr needs camera access. You can allow it in Settings.")
            default:
                break
            }
            return
        }

        availableDeviceMap = discoverDevices()
        if availableDeviceMap.isEmpty { return }

        let videoOutput = AVCaptureVideoDataOutput()

        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }
        captureSession.sessionPreset = .inputPriority

        let entry = availableDeviceMap.first!
        let device = entry.key
        let format = entry.value.first!.format
        let range = entry.value.first!.frameRate

        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            device.activeFormat = format

            //            let desiredFrameDuration = 1 / desiredFps
            //            device.activeVideoMinFrameDuration = CMTime(
            //                seconds: desiredFrameDuration,
            //                preferredTimescale: range.minFrameDuration.timescale
            //            )
            //            device.activeVideoMaxFrameDuration = CMTime(
            //                seconds: desiredFrameDuration,
            //                preferredTimescale: range.maxFrameDuration.timescale
            //            )

            device.activeVideoMinFrameDuration =
                range.minFrameDuration
            device.activeVideoMaxFrameDuration =
                range.maxFrameDuration
            captureFrameRate = range.maxFrameRate

        } catch {
            print("ERROR in switchFormatWithDesiredFPS")
            // handle error
        }

        guard
            let videoDeviceInput = try? AVCaptureDeviceInput(
                device: device
            )
        else { return }
        guard captureSession.canAddInput(videoDeviceInput) else { return }
        captureSession.addInput(videoDeviceInput)
        videoOutput.setSampleBufferDelegate(
            sampleBufferDelegate,
            queue: DispatchQueue(label: "sampleBufferQueue")
        )

        // TODO: make `alwaysDiscardsLateVideoFrames` be selectable
        videoOutput.alwaysDiscardsLateVideoFrames = true
        guard captureSession.canAddOutput(videoOutput) else { return }
        captureSession.addOutput(videoOutput)

        let connection = videoOutput.connection(with: .video)
        guard let connection else { return }
        connection.videoRotationAngle = 90.0

        if connection.isVideoStabilizationSupported {
            connection.preferredVideoStabilizationMode = .lowLatency
        }

        self.currentDevice = device
        let biasRange = device.minExposureTargetBias...device.maxExposureTargetBias
        DispatchQueue.main.async { [unowned self] in
            exposureBiasRange = biasRange
        }
        applyExposureSettings()
    }

    func discoverDevices() -> DeviceMap {
        let cameraTypes: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .builtInUltraWideCamera,
            .builtInTelephotoCamera,
            .builtInDualCamera,  // Wide + Telephoto combo
            .builtInDualWideCamera,  // Wide + UltraWide combo
            .builtInTripleCamera,  // UltraWide + Wide + Telephoto combo
        ]

        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: cameraTypes,
            mediaType: .video,
            position: .back
        )

        let devices = discoverySession.devices
        guard !devices.isEmpty else {
            showError("No camera found.")
            return [:]
        }

        var deviceMap: DeviceMap = [:]

        // TODO: factor this out into getAvailableDevices or something
        for device in devices {
            for format in device.formats {
                if let goodRange = format.videoSupportedFrameRateRanges.first(
                    where: {
                        $0.minFrameRate <= desiredFps
                            && desiredFps <= $0.maxFrameRate
                    })
                {
                    deviceMap[device, default: []].append(
                        (format: format, frameRate: goodRange)
                    )
                }
            }
        }

        guard !deviceMap.isEmpty else {
            showError("No camera supports \(Int(desiredFps)) fps.")
            return [:]
        }

        // print(deviceMap.keys)
        // returns:
        //        [[Back Camera][com.apple.avfoundation.avcapturedevice.built-in_video:0],
        //         [Back Telephoto Camera][com.apple.avfoundation.avcapturedevice.built-in_video:2],
        //         [Back Ultra Wide Camera][com.apple.avfoundation.avcapturedevice.built-in_video:5]]

        return deviceMap
    }

    private func showError(_ message: String) {
        DispatchQueue.main.async { [unowned self] in
            errorMessage = message
        }
    }

    /// Applies `exposureBias` and `isExposureLocked` to the current camera.
    private func applyExposureSettings() {
        let bias = exposureBias
        let locked = isExposureLocked
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
            } catch {
                print("Couldn't lock the camera to set exposure: \(error)")
                return
            }
            defer { device.unlockForConfiguration() }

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
}
