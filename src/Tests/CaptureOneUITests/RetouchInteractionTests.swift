import XCTest
import AppCoreShared
@testable import CaptureOneUI

final class RetouchInteractionTests: XCTestCase {
    func testRepairArrowStoresNormalizedBrushSettingsAndIsUndoable() throws {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/retouch-test.raw", context: nil)
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: image,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(
            uuid: UUID().uuidString,
            name: "Heal",
            type: .heal,
            context: variant.managedObjectContext
        )
        variant.layers = [layer]
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let controller = AdjustmentToolController()
        controller.bind(to: variant)

        controller.addRepairArrow(
            at: CGPoint(x: 0.9, y: 0.8),
            type: .heal,
            radius: 0.06,
            hardness: 0.7,
            opacity: 0.75
        )

        let arrow = try XCTUnwrap(layer.repairArrows.first)
        XCTAssertEqual(arrow.destinationPoint, CGPoint(x: 0.9, y: 0.8))
        XCTAssertEqual(arrow.sourcePoint.x, 0.78, accuracy: 0.0001)
        XCTAssertEqual(arrow.sourcePoint.y, 0.72, accuracy: 0.0001)
        XCTAssertEqual(arrow.radius, 0.06)
        XCTAssertEqual(arrow.hardness, 0.7)
        XCTAssertEqual(arrow.opacity, 0.75)
        XCTAssertTrue(history.canUndo)

        history.undo(for: variant)
        XCTAssertTrue(variant.layers[0].repairArrows.isEmpty)
    }
}
