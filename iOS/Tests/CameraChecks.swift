import AVFoundation
import XCTest
@testable import Obotok

final class CameraChecks: XCTestCase {
    @MainActor
    func testPreviewOutlivesStopWhenCameraDisappearsFirst() async {
        await checkTeardown(disappearFirst: true)
    }

    @MainActor
    func testDismantlingPreviewBeforeDisappearanceAlsoStopsCamera() async {
        await checkTeardown(disappearFirst: false)
    }

    @MainActor
    private func checkTeardown(disappearFirst: Bool) async {
        let session = SlowCameraSession()
        let engine = CameraEngine(session: session)
        let view = Viewfinder()
        view.bind(engine)
        view.onRelease = { XCTFail("Shutter fired after leaving the camera") }
        if disappearFirst {
            engine.setActive(false)
            await fulfillment(of: [session.stopping], timeout: 2)
        }
        CameraPreview.dismantleUIView(view, coordinator: ())
        if !disappearFirst {
            await fulfillment(of: [session.stopping], timeout: 2)
            engine.setActive(false)
        }
        XCTAssertFalse(view.shutter.isEnabled)
        XCTAssertNil(view.onRelease)
        XCTAssertNil(view.engine)
        XCTAssertTrue(view.preview.session === session)
        session.resumeStop.signal()
        await fulfillment(of: [session.stopped], timeout: 2)
        for _ in 0..<100 where view.preview.session != nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(view.preview.session)
    }
}

private final class SlowCameraSession: AVCaptureSession {
    let stopping = XCTestExpectation(description: "Camera stopping")
    let stopped = XCTestExpectation(description: "Camera stopped")
    let resumeStop = DispatchSemaphore(value: 0)
    private var simulatedRunning = true

    override var isRunning: Bool { simulatedRunning }

    override func stopRunning() {
        XCTAssertFalse(Thread.isMainThread)
        stopping.fulfill()
        XCTAssertEqual(resumeStop.wait(timeout: .now() + 3), .success)
        simulatedRunning = false
        stopped.fulfill()
    }
}
