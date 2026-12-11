import AppCoreShared
import CoreImage
import XCTest
@testable import CaptureOneUI

final class ViewerInspectionTests: XCTestCase {
    @MainActor func testNavigationDoesNotWritePhotoSettingsOrCreateUndoSteps() throws {
        let controller = AdjustmentToolController()
        func makeVariant() -> VariantBase {
            let value = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
            value.mcVariant = MCVariant(dictionary: ["ZEXPOSURE": 0.5])
            return value
        }
        let first = makeVariant(), second = makeVariant()
        controller.bind(to: first)
        controller.zoomLevel = 4
        controller.viewportRect.origin = CGPoint(x: 0.5, y: 0.25)
        let saved = controller.viewportRect
        controller.focusPoint = CGPoint(x: 0.3, y: 0.4)
        controller.focusAIMode = 1
        controller.syncFocusPoint(to: [first, second])
        controller.focusPoint = CGPoint(x: 0.6, y: 0.7)
        controller.flushPendingAdjustments()
        XCTAssertFalse(controller.isInteracting)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: first).canUndo)
        XCTAssertFalse(first.isModified)
        controller.bind(to: second)
        XCTAssertEqual(controller.viewportRect, saved)
        XCTAssertEqual(controller.focusPoint, CGPoint(x: 0.3, y: 0.4))
        controller.zoomLevel = 1
        controller.bind(to: first)
        XCTAssertEqual(controller.zoomLevel, 4)
        XCTAssertEqual(controller.viewportRect, saved)
        XCTAssertEqual(controller.focusPoint, CGPoint(x: 0.6, y: 0.7))
        for variant in [first, second] {
            let model = try XCTUnwrap(variant.mcVariant)
            XCTAssertEqual(Set(model.properties.keys), ["ZEXPOSURE"])
            XCTAssertEqual(model.objectForKey("ZEXPOSURE") as? Double, 0.5)
        }
    }

    func testNavigatorAccountsForLetterboxingAndClampsEdges() throws {
        let drawable = CGSize(width: 800, height: 600)
        let model = try XCTUnwrap(ViewerInspectionGeometry(image: CGSize(width: 3200, height: 600), drawable: drawable))
        XCTAssertEqual(model.visibleRect(.fit), CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertNil(model.imagePoint(CGPoint(x: 400, y: 100), in: drawable, pose: .fit))
        let pose = model.presentation(center: CGPoint(x: 0.9, y: 0), zoom: model.actual)
        XCTAssertEqual(model.visibleRect(pose), CGRect(x: 0.75, y: 0, width: 0.25, height: 1))
        XCTAssertEqual(model.imagePoint(CGPoint(x: 400, y: 300), in: drawable, pose: pose),
                       CGPoint(x: 0.875, y: 0.5))
    }

    func testFocusTileAndPickerAgreeOnPortraitAtDeviceScale() throws {
        let image = CGSize(width: 4480, height: 6720)
        let drawable = CGSize(width: 400, height: 400)
        let geometry = try XCTUnwrap(ViewerInspectionGeometry(image: image, drawable: drawable))
        let focus = CGPoint(x: 0.25, y: 0.75)
        let source = CIImage(color: .red).cropped(to: CGRect(origin: .zero, size: image))
        for factor: Double in [1, 2, 4] {
            let pose = geometry.presentation(center: focus, zoom: geometry.actual * factor)
            let rect = geometry.visibleRect(pose)
            XCTAssertEqual(rect.width * image.width, 400 / factor, accuracy: 1e-6)
            XCTAssertEqual(rect.height * image.height, 400 / factor, accuracy: 1e-6)
            let mapped = pose.image(source, in: drawable).extent
            XCTAssertEqual(mapped.minX + focus.x * mapped.width, 200, accuracy: 1e-6)
            XCTAssertEqual(mapped.maxY - focus.y * mapped.height, 200, accuracy: 1e-6)
            let point = try XCTUnwrap(geometry.imagePoint(CGPoint(x: 100, y: 100),
                                                        in: CGSize(width: 200, height: 200), pose: pose))
            XCTAssertEqual(point.x, focus.x, accuracy: 1e-6)
            XCTAssertEqual(point.y, focus.y, accuracy: 1e-6)
        }
    }

    @MainActor func testFocusPickerAndToolShareStateAndZoomSurvivesReopening() throws {
        let id = "FocusTool-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let adjustments = AdjustmentToolController()
        let tool = COFocusToolController(adjustments: adjustments, defaults: defaults)
        XCTAssertEqual(tool.zoomIndex, 0)
        tool.zoomIndex = 2
        let reopened = COFocusToolController(adjustments: adjustments, defaults: defaults)
        XCTAssertEqual(reopened.zoomIndex, 2)
        tool.focusPoint = CGPoint(x: 0.7, y: 0.2)
        XCTAssertEqual(adjustments.focusPoint, tool.focusPoint)
        adjustments.focusPoint = CGPoint(x: 0.3, y: 0.8)
        XCTAssertEqual(reopened.focusPoint, adjustments.focusPoint)
        tool.aiMode = 2
        XCTAssertEqual(adjustments.focusAIMode, 2)
    }
}
