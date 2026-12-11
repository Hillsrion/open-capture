import AppCoreShared
import Combine
import CoreImage
import ImageCore
import XCTest
@testable import CaptureOneUI

final class ViewerHistogramTests: XCTestCase {
    @MainActor
    func testDevelopedExposureAndCropReachToolsWithoutAnotherAdjustment() throws {
        let controller = AdjustmentToolController()
        let display = controller.viewerHistogram
        let image = CIImage(color: CIColor(red: 0.3, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 8))
            .composited(over: CIImage(color: .green).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 8)))
        var changes = 0
        let observe = controller.objectWillChange.sink { changes += 1 }
        defer { observe.cancel() }
        func render(_ graph: CIImage) -> POHistogram {
            let ready = expectation(description: "Histogram published on main thread")
            let token = display.$value.dropFirst().sink { _ in
                XCTAssertTrue(Thread.isMainThread)
                ready.fulfill()
            }
            display.submit { graph }
            wait(for: [ready], timeout: 5)
            token.cancel()
            return controller.currentHistogram
        }
        let whole = render(image)
        let crop = image.cropped(to: CGRect(x: 0, y: 0, width: 16, height: 8))
        let cropped = render(crop)
        let developed = render(crop.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 1]))
        XCTAssertGreaterThan(whole.green[255], 0)
        XCTAssertEqual(cropped.green[255], 0)
        XCTAssertGreaterThan(try XCTUnwrap(developed.red.firstIndex(where: { $0 > 0 })),
                             try XCTUnwrap(cropped.red.firstIndex(where: { $0 > 0 })))
        XCTAssertEqual(changes, 0)
    }

    @MainActor
    func testSwitchDiscardsRunningAndQueuedGraphsAndPublishesOnlyLatest() {
        let controller = AdjustmentToolController()
        let display = controller.viewerHistogram
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Background preview")
        let finished = expectation(description: "Replacement preview")
        let rect = CGRect(x: 0, y: 0, width: 8, height: 8)
        display.submit {
            XCTAssertFalse(Thread.isMainThread)
            started.fulfill()
            _ = gate.wait(timeout: .now() + 5)
            return CIImage(color: .red).cropped(to: rect)
        }
        wait(for: [started], timeout: 5)
        display.submit { XCTFail("Obsolete graph evaluated"); return nil }
        controller.currentVariant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
        XCTAssertEqual(controller.currentHistogram.luminance.max(), 0)
        let token = display.$value.dropFirst().sink { histogram in
            XCTAssertEqual(histogram.blue[255], 1)
            XCTAssertEqual(histogram.red[255], 0)
            finished.fulfill()
        }
        display.submit { XCTFail("Intermediate slider value evaluated"); return nil }
        display.submit { CIImage(color: .blue).cropped(to: rect) }
        gate.signal()
        wait(for: [finished], timeout: 5)
        token.cancel()
        controller.currentVariant = nil
        XCTAssertEqual(controller.currentHistogram.blue.max(), 0)
    }
}
