import XCTest
@testable import CaptureOneUI

final class ViewerRenderPublicationTests: XCTestCase {
    func testLateDisplayCannotReplaceFinalOfSameRequest() {
        var state = ViewerRenderPublication()
        let generation = state.beginRequest()
        XCTAssertTrue(state.publish(generation, final: true))
        XCTAssertFalse(state.publish(generation, final: false))
        state.didPresentFinal(generation)
        XCTAssertTrue(state.isPresented)
    }

    func testOnlyPresentedFinalForCurrentGenerationIsEligible() {
        var state = ViewerRenderPublication()
        let old = state.beginRequest()
        XCTAssertTrue(state.publish(old, final: true))
        let current = state.beginRequest()
        XCTAssertFalse(state.publish(old, final: true))
        XCTAssertTrue(state.publish(current, final: false))
        state.didPresentFinal(current)
        XCTAssertFalse(state.isPresented)
        XCTAssertTrue(state.publish(current, final: true))
        state.didPresentFinal(old)
        XCTAssertFalse(state.isPresented)
        state.didPresentFinal(current)
        XCTAssertTrue(state.isPresented)
        state.invalidatePresentation()
        XCTAssertFalse(state.isPresented)
    }
}
