import AppCoreShared
import ImageCore
import XCTest

final class UndoRedoTests: XCTestCase {
    func testFirstAdjustmentIsUndoableAndRedoable() {
        let variant = makeVariant()
        let manager = COUndoRedoManager.shared
        manager.clearHistory(for: variant)

        variant.mcVariant?.setObject(1.25, forKey: "ZEXPOSURE")
        variant.isModified = true
        manager.pushState(for: variant, actionName: "Exposure")

        XCTAssertTrue(manager.canUndo)
        manager.undo(for: variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 0)
        XCTAssertFalse(variant.isModified)
        XCTAssertTrue(manager.canRedo)

        manager.redo(for: variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 1.25)
        XCTAssertTrue(variant.isModified)
    }

    func testGroupedOperationCapturesBeforeAndAfterWithoutManualPush() {
        let variant = makeVariant()
        let manager = COUndoRedoManager.shared
        manager.clearHistory(for: variant)

        manager.performGrouped(for: variant, actionName: "Auto Adjust") {
            variant.mcVariant?.setObject(0.5, forKey: "ZEXPOSURE")
            variant.mcVariant?.setObject(12.0, forKey: "ZCONTRAST")
            variant.isModified = true
        }

        manager.undo(for: variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 0)
        XCTAssertNil(variant.mcVariant?.objectForKey("ZCONTRAST"))
        XCTAssertFalse(manager.canUndo)

        manager.redo(for: variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 0.5)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZCONTRAST") as? Double, 12)
    }

    func testSnapshotRestoresLayersMasksRetouchGradientsAndAnnotations() throws {
        let variant = makeVariant()
        let local = LayerBase(uuid: "local-layer", name: "Local", type: .heal, context: nil)
        local.opacity = 0.75
        local.databaseRowID = 123
        local.maskUUID = "persisted-mask"
        local.setMask([0, 0.5, 1], width: 3, height: 1)
        local.mcLayer = MCAdjLayer(dictionary: ["ZEXPOSURE": -0.25])
        local.repairArrows = [RepairArrow(
            id: "repair-1",
            source: CGPoint(x: 0.1, y: 0.2),
            destination: CGPoint(x: 0.3, y: 0.4),
            type: .heal,
            radius: 0.08,
            hardness: 0.7,
            opacity: 0.9
        )]
        local.linearGradient = LinearGradientMask(
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: 1, y: 1)
        )
        variant.layers.append(local)
        variant.activeLayerIndex = 1
        variant.annotations.lines = [MCAnnotationsLine(
            id: "line-1",
            points: [CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)]
        )]

        let manager = COUndoRedoManager.shared
        manager.clearHistory(for: variant)
        manager.performGrouped(for: variant, actionName: "Mask and Retouch") {
            local.opacity = 0.2
            local.setMask([1, 1, 1], width: 1, height: 3)
            local.mcLayer?.setObject(2.0, forKey: "ZEXPOSURE")
            local.repairArrows.append(RepairArrow(
                id: "repair-2",
                source: .zero,
                destination: CGPoint(x: 0.8, y: 0.8),
                type: .clone
            ))
            local.radialGradient = RadialGradientMask(
                center: CGPoint(x: 0.5, y: 0.5),
                radius: CGSize(width: 0.2, height: 0.3),
                rotation: 15,
                feather: 0.4
            )
            variant.annotations.notes.append(MCAnnotationsNote(
                id: "note-1",
                text: "Retouch",
                position: CGPoint(x: 10, y: 20)
            ))
            variant.isModified = true
        }

        manager.undo(for: variant)
        let restored = try XCTUnwrap(variant.layers.first(where: { $0.uuid == "local-layer" }))
        XCTAssertEqual(restored.opacity, 0.75)
        XCTAssertEqual(restored.databaseRowID, 123)
        XCTAssertEqual(restored.maskUUID, "persisted-mask")
        XCTAssertEqual(restored.mask ?? [], [0, 0.5, 1])
        XCTAssertEqual(restored.maskSize, CGSize(width: 3, height: 1))
        XCTAssertEqual(restored.mcLayer?.objectForKey("ZEXPOSURE") as? Double, -0.25)
        XCTAssertEqual(restored.repairArrows.map(\.id), ["repair-1"])
        XCTAssertEqual(restored.repairArrows.first?.radius, 0.08)
        XCTAssertEqual(restored.repairArrows.first?.hardness, 0.7)
        XCTAssertEqual(restored.repairArrows.first?.opacity, 0.9)
        XCTAssertNotNil(restored.linearGradient)
        XCTAssertNil(restored.radialGradient)
        XCTAssertEqual(variant.annotations.lines.map(\.id), ["line-1"])
        XCTAssertTrue(variant.annotations.notes.isEmpty)

        manager.redo(for: variant)
        let redone = try XCTUnwrap(variant.layers.first(where: { $0.uuid == "local-layer" }))
        XCTAssertEqual(redone.opacity, 0.2)
        XCTAssertEqual(redone.mask ?? [], [1, 1, 1])
        XCTAssertEqual(redone.maskSize, CGSize(width: 1, height: 3))
        XCTAssertEqual(redone.mcLayer?.objectForKey("ZEXPOSURE") as? Double, 2)
        XCTAssertEqual(redone.repairArrows.map(\.id), ["repair-1", "repair-2"])
        XCTAssertNotNil(redone.radialGradient)
        XCTAssertEqual(variant.annotations.notes.map(\.id), ["note-1"])
    }

    func testNewEditAfterUndoInvalidatesRedo() {
        let variant = makeVariant()
        let manager = COUndoRedoManager.shared
        manager.clearHistory(for: variant)
        variant.mcVariant?.setObject(1.0, forKey: "ZEXPOSURE")
        manager.pushState(for: variant, actionName: "First")
        manager.undo(for: variant)

        variant.mcVariant?.setObject(-1.0, forKey: "ZEXPOSURE")
        manager.pushState(for: variant, actionName: "Replacement")

        XCTAssertFalse(manager.canRedo)
        manager.undo(for: variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 0)
    }

    func testNestedGroupingCreatesSingleUndoStep() {
        let variant = makeVariant()
        let manager = COUndoRedoManager.shared
        manager.clearHistory(for: variant)

        manager.beginGrouping(for: variant, actionName: "Outer")
        variant.mcVariant?.setObject(1.0, forKey: "ZEXPOSURE")
        manager.beginGrouping(for: variant, actionName: "Inner")
        variant.mcVariant?.setObject(2.0, forKey: "ZCONTRAST")
        manager.endGrouping(for: variant)
        manager.endGrouping(for: variant)

        manager.undo(for: variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 0)
        XCTAssertNil(variant.mcVariant?.objectForKey("ZCONTRAST"))
        XCTAssertFalse(manager.canUndo)
    }

    func testMagicBrushLayerSubtypeAndSettingsSurviveUndoRedo() throws {
        let variant = makeVariant()
        let magicLayer = VariantMagicBrushLayer(
            uuid: "magic-layer",
            name: "Magic Brush",
            type: .adjustment,
            context: variant.managedObjectContext
        )
        magicLayer.magicBrushSettings.tolerance = 34
        magicLayer.magicBrushSettings.sampleEntirePhoto = true
        magicLayer.magicBrushSettings.sampledColor = [0.1, 0.2, 0.3]
        variant.layers.append(magicLayer)
        variant.activeLayerIndex = 1

        let manager = COUndoRedoManager.shared
        manager.clearHistory(for: variant)
        manager.performGrouped(for: variant, actionName: "Magic Brush") {
            magicLayer.mask = [0, 1, 0, 1]
            magicLayer.magicBrushSettings.tolerance = 80
            variant.isModified = true
        }

        manager.undo(for: variant)
        let restored = try XCTUnwrap(variant.layers[1] as? VariantMagicBrushLayer)
        XCTAssertNil(restored.mask)
        XCTAssertEqual(restored.magicBrushSettings.tolerance, 34)
        XCTAssertTrue(restored.magicBrushSettings.sampleEntirePhoto)
        XCTAssertEqual(restored.magicBrushSettings.sampledColor ?? [], [0.1, 0.2, 0.3])

        manager.redo(for: variant)
        let redone = try XCTUnwrap(variant.layers[1] as? VariantMagicBrushLayer)
        XCTAssertEqual(redone.mask ?? [], [0, 1, 0, 1])
        XCTAssertEqual(redone.magicBrushSettings.tolerance, 80)
    }

    private func makeVariant() -> VariantBase {
        let variant = VariantBase(
            variantUUID: "undo-\(UUID().uuidString)",
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: ["ZEXPOSURE": 0.0])
        return variant
    }
}
