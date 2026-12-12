import XCTest
import ImageCore
@testable import CaptureOneUI

final class ViewerRenderCoalescerTests: XCTestCase {
    @MainActor
    func testSynchronousPropertyUpdatesPublishOnlyLatestAndAllowReentrantUpdate() {
        let coalescer = RenderCoalescer()
        let completed = expectation(description: "Following run loop turn")
        var observed: [Int] = []
        for index in 1...153 {
            coalescer.enqueueModelUpdate {
                observed.append(index)
                if index == 153 {
                    coalescer.enqueueModelUpdate {
                        observed.append(154)
                        completed.fulfill()
                    }
                }
            }
        }
        XCTAssertTrue(observed.isEmpty)
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(observed, [153, 154])
    }

    @MainActor
    func testForcedFrameEstablishesViewportWithoutSuppressingRealZoom() {
        let coalescer = RenderCoalescer(throttleInterval: 0, debounceInterval: 0.01)
        let viewport = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        coalescer.willRenderImmediately(viewport: viewport)
        let finished = expectation(description: "Final zoom frame")
        var frames: [IC_ProcessQuality] = []
        coalescer.submit(settings: .init(), viewport: viewport, isInteracting: false) { _, quality in
            frames.append(quality)
        }
        XCTAssertEqual(frames, [.render])
        coalescer.submit(settings: .init(), viewport: .zero, isInteracting: false) { _, quality in
            frames.append(quality)
            if quality == .render { finished.fulfill() }
        }
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(frames, [.render, .display, .render])
    }
}
