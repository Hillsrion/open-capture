import XCTest
import AppCoreShared
@testable import CaptureOneUI

final class RetouchInteractionTests: XCTestCase {
    func testRecoveredFaceControlsPersistWithOriginalModelKeys() throws {
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(
            uuid: UUID().uuidString,
            name: "Retouch Face",
            type: .adjustment,
            context: variant.managedObjectContext
        )
        layer.setMask([1], width: 1, height: 1)
        variant.layers.append(layer)
        variant.activeLayerIndex = 1
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        let committed = expectation(
            forNotification: .COVariantProcessSettingsDidChange,
            object: variant
        )

        controller.blemishAmount = 40
        controller.darkCirclesAmount = 30
        controller.evenSkinAmount = 55
        controller.evenSkinTexture = 65
        controller.retouchTeethBrightness = 25
        controller.retouchTeethDesaturation = 45
        controller.retouchEyesBothIris = 35
        controller.retouchEyesBothSclera = 20
        wait(for: [committed], timeout: 1)

        let model = try XCTUnwrap(variant.mcVariant)
        XCTAssertEqual(model.objectForKey("RetouchingBlemishRemovalAmount") as? Double, 40)
        XCTAssertEqual(model.objectForKey("RetouchingDarkCirclesReductionAmount") as? Double, 30)
        XCTAssertEqual(model.objectForKey("RetouchingSkinEveningAmount") as? Double, 55)
        XCTAssertEqual(model.objectForKey("RetouchingSkinEveningTexture") as? Double, 65)
        XCTAssertEqual(model.objectForKey("RetouchingTeethWhiteningBrightness") as? Double, 25)
        XCTAssertEqual(model.objectForKey("RetouchingTeethWhiteningDesaturation") as? Double, 45)
        XCTAssertEqual(model.objectForKey("RetouchingEyeBrightBothIrisAmount") as? Double, 35)
        XCTAssertEqual(model.objectForKey("RetouchingEyeBrightBothScleraAmount") as? Double, 20)

        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        XCTAssertEqual(settings.localAdjustments[0].settings.retouching.skinEveningAmount, 55)
        XCTAssertEqual(settings.localAdjustments[0].settings.retouching.teethWhiteningDesaturation, 45)
        XCTAssertEqual(settings.localAdjustments[0].settings.retouching.eyeBrightBothIrisAmount, 35)
    }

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
