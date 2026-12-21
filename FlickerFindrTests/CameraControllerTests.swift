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
}
