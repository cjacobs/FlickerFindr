//
//  CameraControllerTests.swift
//  FlickerFindrTests
//

import AVFoundation
import XCTest
@testable import FlickerFindr

final class CameraControllerTests: XCTestCase {
    /// The simulator has no cameras, so this checks that finding none shows
    /// a message instead of crashing.
    func testNoCamerasGivesAnErrorMessage() throws {
        let hasBackCamera = !AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera],
            mediaType: .video,
            position: .back
        ).devices.isEmpty
        try XCTSkipIf(hasBackCamera, "Needs a device with no back camera, such as the simulator")

        let camera = CameraController()
        XCTAssertTrue(camera.discoverDevices().isEmpty)

        let messageShown = expectation(description: "error message")
        DispatchQueue.main.async {
            XCTAssertEqual(camera.errorMessage, "No camera found.")
            messageShown.fulfill()
        }
        wait(for: [messageShown], timeout: 1)
    }

    func testFineFrameRateRangeStaysInsideTheFormat() {
        XCTAssertEqual(CameraController.fineFrameRateRange(base: 240, supported: 1...240), 230...240)
        XCTAssertEqual(CameraController.fineFrameRateRange(base: 60, supported: 1...240), 50...70)
    }

    func testFormatChoiceLeavesRoomAboveTheRate() {
        // Formats in device order: 30 fps, 60 fps, 120 fps, 240 fps, another 240 fps.
        let limits: [ClosedRange<Double>] = [1...30, 1...60, 1...120, 1...240, 1...240]
        // 60 fps: the 120 fps format reaches 70, and comes before the 240 ones.
        XCTAssertEqual(CameraController.bestFormatIndex(frameRateLimits: limits, frameRate: 60), 2)
        // 240 fps: the first 240 fps format.
        XCTAssertEqual(CameraController.bestFormatIndex(frameRateLimits: limits, frameRate: 240), 3)
        XCTAssertNil(CameraController.bestFormatIndex(frameRateLimits: limits, frameRate: 480))
    }

    func testSettingsChangesWithoutACameraDontCrash() {
        let camera = CameraController()
        camera.useSampleCameras()
        camera.selectedCameraID = "telephoto"
        camera.baseFrameRate = 120
        camera.frameRate = 125
        camera.zoomFactor = 3
        XCTAssertEqual(camera.selectedCameraID, "telephoto")
        XCTAssertEqual(camera.cameras.count, 3)
    }
}
