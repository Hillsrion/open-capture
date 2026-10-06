import AppCoreShared
import DataCore
import SQLite3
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

    func testFailedUndoRetainsDatabaseModelAndHistoryAndCanRetry() throws {
        try assertFailedHistoryStepCanRetry(redo: false)
    }

    func testFailedRedoRetainsDatabaseModelAndHistoryAndCanRetry() throws {
        try assertFailedHistoryStepCanRetry(redo: true)
    }

    func testUndoAndRedoRejectExistingDatabaseTransactionAndCanRetry() throws {
        try assertFailedHistoryStepCanRetry(redo: false, existingTransaction: true)
        try assertFailedHistoryStepCanRetry(redo: true, existingTransaction: true)
    }

    func testUndoRedoDoNotInterruptOpenNestedGrouping() {
        let variant = makeVariant()
        let manager = COUndoRedoManager.shared
        manager.clearHistory(for: variant)
        variant.mcVariant?.setObject(1.0, forKey: "ZEXPOSURE")
        manager.pushState(for: variant, actionName: "First")
        variant.mcVariant?.setObject(2.0, forKey: "ZEXPOSURE")
        manager.pushState(for: variant, actionName: "Second")
        manager.undo(for: variant)
        let stack = manager.stack(for: variant)
        let currentID = stack.currentItem?.id
        XCTAssertTrue(stack.canUndo)
        XCTAssertTrue(stack.canRedo)

        manager.beginGrouping(for: variant, actionName: "Outer")
        variant.mcVariant?.setObject(1.5, forKey: "ZEXPOSURE")
        manager.beginGrouping(for: variant, actionName: "Inner")
        variant.mcVariant?.setObject(3.0, forKey: "ZCONTRAST")
        let notifications = HistoryNotifications(variant: variant)
        defer { notifications.stop() }
        manager.undo(for: variant)
        manager.redo(for: variant)
        manager.endGrouping(for: variant)
        manager.undo(for: variant)
        manager.redo(for: variant)

        XCTAssertEqual(stack.currentItem?.id, currentID)
        XCTAssertTrue(stack.canUndo)
        XCTAssertTrue(stack.canRedo)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 1.5)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZCONTRAST") as? Double, 3)
        XCTAssertEqual(notifications.updates, 0)
        XCTAssertTrue(notifications.failures.isEmpty)
        manager.endGrouping(for: variant)
        XCTAssertFalse(manager.canRedo)
        manager.undo(for: variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 1)
        XCTAssertNil(variant.mcVariant?.objectForKey("ZCONTRAST"))
        manager.undo(for: variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 0)
    }

    private func assertFailedHistoryStepCanRetry(redo: Bool, existingTransaction: Bool = false) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("undo-failure-\(UUID().uuidString)", isDirectory: true)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        let databaseURL = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(
            uuid: UUID().uuidString, path: root.appendingPathComponent("frame.CR3").path,
            fileName: "frame.CR3", copyIntoCatalog: false
        )
        try writer.createVariant(uuid: UUID().uuidString, imagePK: imageID)
        let images = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil
        )
        let variant = try XCTUnwrap(images.first?.primaryVariant)
        let manager = COUndoRedoManager.shared
        defer { manager.clearHistory(for: variant) }
        variant.mcVariant?.setObject(0.0, forKey: "ZEXPOSURE")
        variant.layers.append(LayerBase(uuid: "first", name: "First", context: nil))
        variant.layers.append(LayerBase(uuid: "second", name: "Second", context: nil))
        variant.isModified = false
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        manager.clearHistory(for: variant)

        variant.layers[1].name = "Edited"
        variant.layers[1].opacity = 0.35
        variant.layers[1].isVisible = false
        variant.layers[1].maskUUID = "edited-mask"
        variant.layers.removeLast()
        let added = LayerBase(uuid: "added", name: "Added", context: nil)
        added.setMask([0, 0.5, 1], width: 3, height: 1)
        variant.layers.append(added)
        variant.activeLayerIndex = 2
        variant.mcVariant?.setObject(1.25, forKey: "ZEXPOSURE")
        variant.annotations.notes.append(MCAnnotationsNote(id: "edited-note", text: "Edited", position: .zero))
        variant.isModified = true
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        manager.pushState(for: variant, actionName: "Edited")
        let recordedAddedRowID = added.databaseRowID

        variant.layers[1].name = "Later"
        variant.layers.removeLast()
        variant.layers.append(LayerBase(uuid: "later", name: "Later layer", context: nil))
        variant.activeLayerIndex = 1
        variant.mcVariant?.setObject(2.5, forKey: "ZEXPOSURE")
        variant.annotations.notes.removeAll()
        variant.isModified = false
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        manager.pushState(for: variant, actionName: "Later")
        manager.undo(for: variant)
        // Re-insertion changes the live mapping without rewriting the recorded snapshot.
        XCTAssertNotEqual(variant.layers[2].databaseRowID, recordedAddedRowID)
        variant.mcVariant?.setObject(19.0, forKey: "ZCONTRAST")

        let stack = manager.stack(for: variant)
        let currentID = stack.currentItem?.id
        let originalModel = try XCTUnwrap(variant.mcVariant)
        let originalProperties = originalModel.properties
        let originalModelLayers = originalModel.layers
        let originalLayers = variant.layers
        let originalRowIDs = originalLayers.map(\.databaseRowID)
        let originalLayerKeys = originalLayers.map { $0.mcLayer?.layerKey }
        let originalAnnotations = variant.annotations
        let reader = DataCoreManager.shared.reader()
        let databaseLayers = try reader.fetchVariantLayerRows()
        let databaseVariants = try reader.fetchVariantRows()
        let notifications = HistoryNotifications(variant: variant)
        defer { notifications.stop() }
        XCTAssertTrue(manager.canUndo)
        XCTAssertTrue(manager.canRedo)

        if existingTransaction {
            try DataCoreManager.shared.execute(query: "BEGIN IMMEDIATE TRANSACTION;")
        } else {
            // Fail the final write, after layer updates, insertions, and deletions have run.
            try DataCoreManager.shared.execute(query: """
                CREATE TRIGGER reject_history_write BEFORE UPDATE OF ZISMODIFIED ON ZVARIANT
                BEGIN SELECT RAISE(ABORT, 'injected history write failure'); END;
                """)
        }
        if redo { manager.redo(for: variant) } else { manager.undo(for: variant) }

        XCTAssertTrue(NSArray(array: try reader.fetchVariantLayerRows()).isEqual(to: databaseLayers))
        XCTAssertTrue(NSArray(array: try reader.fetchVariantRows()).isEqual(to: databaseVariants))
        XCTAssertTrue(variant.mcVariant === originalModel)
        XCTAssertTrue(NSDictionary(dictionary: originalModel.properties).isEqual(to: originalProperties))
        XCTAssertEqual(variant.layers.count, originalLayers.count)
        for (restored, original) in zip(variant.layers, originalLayers) {
            XCTAssertTrue(restored === original)
        }
        for (restored, original) in zip(originalModel.layers, originalModelLayers) {
            XCTAssertTrue(restored === original)
        }
        XCTAssertEqual(originalModel.layers.count, originalModelLayers.count)
        XCTAssertEqual(variant.layers.map(\.databaseRowID), originalRowIDs)
        XCTAssertEqual(variant.layers.map { $0.mcLayer?.layerKey }, originalLayerKeys)
        XCTAssertEqual(variant.layers[1].name, "Edited")
        XCTAssertEqual(variant.layers[1].opacity, 0.35)
        XCTAssertFalse(variant.layers[1].isVisible)
        XCTAssertEqual(variant.layers[1].maskUUID, "edited-mask")
        // A durable native Gray8 mask quantizes half coverage to 128/255.
        XCTAssertEqual(variant.layers[2].mask ?? [], [0, Float(128) / 255, 1])
        XCTAssertEqual(variant.activeLayerIndex, 2)
        XCTAssertTrue(variant.isModified)
        XCTAssertTrue(variant.annotations === originalAnnotations)
        XCTAssertEqual(variant.annotations.notes.map(\.id), ["edited-note"])
        XCTAssertEqual(stack.currentItem?.id, currentID)
        XCTAssertTrue(stack.canUndo)
        XCTAssertTrue(stack.canRedo)
        XCTAssertTrue(manager.canUndo)
        XCTAssertTrue(manager.canRedo)
        XCTAssertEqual(notifications.failures.count, 1)
        XCTAssertTrue(notifications.failures.first?.contains(existingTransaction
            ? "independent database transaction" : "injected history write failure") == true)
        XCTAssertEqual(notifications.updates, 0)

        if existingTransaction {
            XCTAssertEqual(sqlite3_get_autocommit(DataCoreManager.shared.db), 0)
            try DataCoreManager.shared.execute(query: "ROLLBACK;")
        } else {
            try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_history_write;")
        }
        if redo { manager.redo(for: variant) } else { manager.undo(for: variant) }
        XCTAssertNotEqual(stack.currentItem?.id, currentID)
        XCTAssertEqual(manager.canUndo, redo)
        XCTAssertEqual(manager.canRedo, !redo)
        XCTAssertEqual(variant.layers.map(\.name), redo
            ? ["Background", "Later", "Later layer"] : ["Background", "First", "Second"])
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, redo ? 2.5 : 0)
        XCTAssertNil(variant.mcVariant?.objectForKey("ZCONTRAST"))
        XCTAssertEqual(variant.activeLayerIndex, redo ? 1 : 0)
        XCTAssertFalse(variant.isModified)
        XCTAssertTrue(variant.annotations.notes.isEmpty)
        let reloaded = try DatabaseImageLoader.loadImages(
            reader: reader, databaseURL: databaseURL, context: nil
        )
        let saved = try XCTUnwrap(reloaded.first?.primaryVariant)
        XCTAssertEqual(saved.layers.map(\.name), variant.layers.map(\.name))
        XCTAssertEqual(saved.layers.map(\.databaseRowID), variant.layers.map(\.databaseRowID))
        XCTAssertFalse(saved.isModified)
        XCTAssertEqual(saved.layers.map(\.opacity), variant.layers.map(\.opacity))
        XCTAssertEqual(saved.layers.map(\.isVisible), variant.layers.map(\.isVisible))
        XCTAssertEqual(saved.layers.map(\.maskUUID), variant.layers.map(\.maskUUID))
        for layer in variant.layers {
            XCTAssertEqual(layer.mcLayer?.layerKey, layer.databaseRowID.map { String($0) })
        }
        XCTAssertEqual(notifications.failures.count, 1)
        XCTAssertEqual(notifications.updates, 1)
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

private final class HistoryNotifications {
    var updates = 0
    var failures: [String] = []
    private var observers: [NSObjectProtocol] = []

    init(variant: VariantBase) {
        observers.append(NotificationCenter.default.addObserver(
            forName: .COUndoRedoDidUpdate, object: variant, queue: nil
        ) { [weak self] _ in
            self?.updates += 1
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .COLayerPersistenceDidFail, object: variant, queue: nil
        ) { [weak self] notification in
            self?.failures.append(notification.userInfo?["message"] as? String ?? "")
        })
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }
}
