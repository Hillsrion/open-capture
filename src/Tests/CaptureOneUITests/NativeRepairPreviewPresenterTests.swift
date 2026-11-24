import CoreImage
import XCTest
@testable import CaptureOneUI

final class NativeRepairPreviewPresenterTests: XCTestCase {
    func testOnlyLatestSampleIsRenderedAndPublishedAfterAnInFlightSample() {
        var background: [() -> Void] = [], main: [() -> Void] = []
        let presenter = NativeRepairPreviewPresenter(launch: { background.append($0) }, deliver: { main.append($0) })
        let a = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
        let c = CIImage(color: CIColor(red: 0, green: 0, blue: 1))
        presenter.submit(render: { .coreImage(a) }, isCurrent: { true })
        background.removeFirst()()
        presenter.submit(render: { XCTFail("Superseded sample rendered"); return nil }, isCurrent: { true })
        presenter.submit(render: { .coreImage(c) }, isCurrent: { true })
        XCTAssertTrue(background.isEmpty)
        main.removeFirst()()
        XCTAssertNil(presenter.image)
        XCTAssertEqual(background.count, 1)
        background.removeFirst()()
        main.removeFirst()()
        XCTAssertTrue(presenter.image?.coreImage === c)
    }

    func testReleaseAndChangedContextRestoreBaseAndRejectLateDelivery() {
        var background: [() -> Void] = [], main: [() -> Void] = []
        let presenter = NativeRepairPreviewPresenter(launch: { background.append($0) }, deliver: { main.append($0) })
        let image = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
        var frameVersion = 1
        presenter.submit(render: { .coreImage(image) }, isCurrent: { frameVersion == 1 })
        background.removeFirst()()
        main.removeFirst()()
        XCTAssertNotNil(presenter.image)
        presenter.submit(render: { .coreImage(image) }, isCurrent: { frameVersion == 1 })
        background.removeFirst()()
        frameVersion = 2
        main.removeFirst()()
        XCTAssertNil(presenter.image)

        presenter.submit(render: { .coreImage(image) }, isCurrent: { true })
        background.removeFirst()()
        presenter.submit(render: { XCTFail("Cancelled pending sample rendered"); return nil }, isCurrent: { true })
        presenter.cancel()
        main.removeFirst()()
        XCTAssertTrue(background.isEmpty)
        XCTAssertNil(presenter.image)

        presenter.submit(render: { .coreImage(image) }, isCurrent: { true })
        background.removeFirst()()
        main.removeFirst()()
        presenter.submit(render: { nil }, isCurrent: { true })
        background.removeFirst()()
        main.removeFirst()()
        XCTAssertNil(presenter.image)
    }
}
