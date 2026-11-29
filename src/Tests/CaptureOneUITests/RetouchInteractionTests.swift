import XCTest
import AppCoreShared
import ImageCore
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
        // The commit writes the measured native key forms
        // (CORetouchFaceDetectionManager.SettingsKeys), not the legacy
        // CamelCase ones.
        let keys = CORetouchFaceDetectionManager.SettingsKeys.self
        XCTAssertEqual(model.objectForKey(keys.blemishRemovalAmount) as? Double, 40)
        XCTAssertEqual(model.objectForKey(keys.darkCirclesReductionAmount) as? Double, 30)
        XCTAssertEqual(model.objectForKey(keys.skinEveningAmount) as? Double, 55)
        XCTAssertEqual(model.objectForKey(keys.skinEveningTexture) as? Double, 65)
        XCTAssertEqual(model.objectForKey(keys.teethWhiteningBrightness) as? Double, 25)
        XCTAssertEqual(model.objectForKey(keys.teethWhiteningDesaturation) as? Double, 45)
        XCTAssertEqual(model.objectForKey(keys.eyeBrightBothIrisAmount) as? Double, 35)
        XCTAssertEqual(model.objectForKey(keys.eyeBrightBothScleraAmount) as? Double, 20)

        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        // THE MEASURED RENDER GATE (fillRetouchingLayerProcessSettings,
        // AppCoreShared 0x119b4): variant-level retouch amounts never
        // render on their own - the native requires per-face
        // retouching-layer records and fills an empty face list without
        // them. The plain layer here carries no role and no retouch keys,
        // so the retouching stays neutral.
        XCTAssertTrue(settings.localAdjustments[0].settings.retouching.isNeutral)
    }

    func testRetouchCommitRefreshesThePerFaceRecords() throws {
        // THE MEASURED DERIVED-STATE LAW: the per-face records are kept
        // fresh with the variant mirrors (retouchingValueObserver + the
        // refresh flow re-apply them when the values change), so the
        // per-face amounts never go stale against the sliders.
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [:])
        let face = CORetouchFaceDetectionManager.FaceLandmarks(
            faceRect: CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.5),
            leftEye: CGPoint(x: 0.3, y: 0.4),
            rightEye: CGPoint(x: 0.5, y: 0.4),
            nose: CGPoint(x: 0.4, y: 0.5),
            mouth: CGPoint(x: 0.4, y: 0.62),
            blemishes: []
        )
        let skin = ICMaskResult(
            samples: [Float](repeating: 1, count: 200 * 100),
            width: 200,
            height: 100
        )
        CORetouchFaceDetectionManager.shared.installFeatureLayers(
            for: variant,
            faces: [face],
            skinResult: skin
        )

        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        let committed = expectation(
            forNotification: .COVariantProcessSettingsDidChange,
            object: variant
        )
        controller.evenSkinAmount = 30
        controller.retouchingOpacity = 45
        wait(for: [committed], timeout: 1)

        let keys = CORetouchFaceDetectionManager.SettingsKeys.self
        let records = try XCTUnwrap(
            variant.mcVariant?.objectForKey(keys.retouchingLayers) as? [[String: Any]]
        )
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record[keys.FaceRecord.skinEveningAmount] as? Double, 30)
        XCTAssertEqual(record[keys.FaceRecord.opacity] as? Double, 45)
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

    func testLegacyRepairReleaseDoesNotRetargetAnotherLayerOrCursor() throws {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/legacy-repair-target.raw", context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        variant.mcVariant = MCVariant(dictionary: [:])
        let heal = LayerBase(uuid: UUID().uuidString, name: "Heal A", type: .heal, context: nil)
        let other = LayerBase(uuid: UUID().uuidString, name: "Heal B", type: .heal, context: nil)
        variant.layers = [heal, other]
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        let brush = CORetouchBrushController()
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        defer { controller.bind(to: nil); history.clearHistory(for: variant) }
        let size = CGSize(width: 100, height: 80)
        let point = CGPoint(x: 25, y: 35)

        brush.handleMouseDown(at: point, canvasSize: size, mode: .heal, using: controller)
        variant.activeLayerIndex = 1
        brush.handleMouseUp(at: point, canvasSize: size, mode: .heal, using: controller)
        XCTAssertTrue(heal.repairArrows.isEmpty)
        XCTAssertTrue(other.repairArrows.isEmpty)
        XCTAssertFalse(history.canUndo)

        variant.activeLayerIndex = 0
        brush.handleMouseDown(at: point, canvasSize: size, mode: .heal, using: controller)
        brush.handleMouseUp(at: point, canvasSize: size, mode: .clone, using: controller)
        XCTAssertTrue(heal.repairArrows.isEmpty)
        XCTAssertEqual(variant.layers.count, 2)
        XCTAssertFalse(history.canUndo)

        brush.handleMouseDown(at: point, canvasSize: size, mode: .heal, using: controller)
        brush.handleMouseUp(at: point, canvasSize: size, mode: .heal, using: controller)
        XCTAssertEqual(heal.repairArrows.count, 1)
        XCTAssertTrue(other.repairArrows.isEmpty)
        XCTAssertTrue(history.canUndo)
    }
}
