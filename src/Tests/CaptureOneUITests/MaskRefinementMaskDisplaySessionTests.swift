import XCTest
import AppCoreShared
@testable import CaptureOneUI

@MainActor
final class MaskRefinementMaskDisplaySessionTests: XCTestCase {
    func testSharedLeasePreventsTwoDialogsFromRestoringOverOneAnother() {
        controller.setTransientMaskDisplay(mode: 2, overlay: false)
        let first = MaskRefinementMaskDisplaySession(controller: controller)
        XCTAssertTrue(first.hasOwnership)
        first.update(showMask: true)
        let second = MaskRefinementMaskDisplaySession(controller: controller)
        XCTAssertFalse(second.hasOwnership)
        second.update(showMask: false)
        XCTAssertEqual(controller.maskVisibilityMode, 1)
        second.restore()
        XCTAssertTrue(first.hasOwnership)
        first.restore()
        XCTAssertEqual(controller.maskVisibilityMode, 2)
        XCTAssertFalse(controller.showMaskOverlay)
        XCTAssertFalse(MaskRefinementMaskDisplaySession.hasActiveOwner(for: controller))
    }
    private var controller: AdjustmentToolController!
    private var originalMode: Int!
    private var originalOverlay: Bool!
    private var originalVariant: VariantBase?

    override func setUpWithError() throws {
        controller = AdjustmentToolController.shared
        originalMode = controller.maskVisibilityMode
        originalOverlay = controller.showMaskOverlay
        originalVariant = controller.currentVariant
    }

    override func tearDownWithError() throws {
        controller.currentVariant = originalVariant
        controller.maskVisibilityMode = originalMode
        controller.showMaskOverlay = originalOverlay
    }

    func testRestoreRecoversBothBrushingModeAndActualOverlayState() {
        for overlay in [false, true] {
            controller.maskVisibilityMode = 2
            controller.showMaskOverlay = overlay
            let display = MaskRefinementMaskDisplaySession(controller: controller)
            display.update(showMask: true)
            XCTAssertEqual(controller.maskVisibilityMode, 1)
            XCTAssertTrue(controller.showMaskOverlay)
            display.update(showMask: false)
            XCTAssertFalse(controller.showMaskOverlay)
            display.restore()
            XCTAssertEqual(controller.maskVisibilityMode, 2)
            XCTAssertEqual(controller.showMaskOverlay, overlay)
        }
    }

    func testGrayscaleIsRetainedAndRestoreIsIdempotentAfterDismissal() {
        controller.maskVisibilityMode = 3
        let display = MaskRefinementMaskDisplaySession(controller: controller)
        display.update(showMask: false)
        XCTAssertFalse(controller.showMaskOverlay)
        display.update(showMask: true)
        XCTAssertEqual(controller.maskVisibilityMode, 3)
        display.restore()
        controller.maskVisibilityMode = 0
        display.restore() // onDisappear after Apply/Cancel must not restore again.
        display.update(showMask: true)
        XCTAssertEqual(controller.maskVisibilityMode, 0)
        XCTAssertFalse(controller.showMaskOverlay)
    }

    func testNewerVisibilityOrOverlayEditIsNotOverwrittenByDismissal() {
        controller.maskVisibilityMode = 0
        let first = MaskRefinementMaskDisplaySession(controller: controller)
        first.update(showMask: true)
        controller.maskVisibilityMode = 3
        first.restore()
        XCTAssertEqual(controller.maskVisibilityMode, 3)
        XCTAssertTrue(controller.showMaskOverlay)

        let second = MaskRefinementMaskDisplaySession(controller: controller)
        second.update(showMask: false)
        controller.showMaskOverlay = true
        second.restore()
        XCTAssertEqual(controller.maskVisibilityMode, 0)
        XCTAssertTrue(controller.showMaskOverlay)
    }

    func testUnshownDialogDoesNotRestoreOverAnotherVisibilityEdit() {
        controller.maskVisibilityMode = 0
        let display = MaskRefinementMaskDisplaySession(controller: controller)
        controller.maskVisibilityMode = 3
        display.restore()
        XCTAssertEqual(controller.maskVisibilityMode, 3)
    }

    func testChangingVariantRejectsBothLateDisplayAndRestoreEvenWithIdenticalVisibility() {
        controller.maskVisibilityMode = 0
        let display = MaskRefinementMaskDisplaySession(controller: controller)
        display.update(showMask: true)
        controller.currentVariant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: nil)
        controller.maskVisibilityMode = 1
        controller.showMaskOverlay = true
        display.update(showMask: false)
        XCTAssertEqual(controller.maskVisibilityMode, 1)
        XCTAssertTrue(controller.showMaskOverlay)
        display.restore()
        XCTAssertEqual(controller.maskVisibilityMode, 1)
        XCTAssertTrue(controller.showMaskOverlay)
    }
}
