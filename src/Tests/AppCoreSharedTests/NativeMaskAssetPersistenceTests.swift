import DataCore
import Combine
import Foundation
import ImageCore
import XCTest
@testable import AppCoreShared

final class NativeMaskAssetPersistenceTests: XCTestCase {
    private var directory: URL!
    private var databaseURL: URL!
    private var variant: VariantBase!
    private var layer: LayerBase!
    private var maskURL: URL { directory.appendingPathComponent("CaptureOne/Settings1674/frame.nef.comask") }
    private let a = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let b = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let root = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let c = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private let d = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("NativeAssetDocument-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        databaseURL = directory.appendingPathComponent("Session.cosessiondb")
        let image = directory.appendingPathComponent("frame.nef")
        try Data([0]).write(to: image)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "image", path: image.path, fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = LayerBase(uuid: "native", name: "Native graph", context: nil)
        variant.layers.append(layer)
        variant.activeLayerIndex = 1
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    override func tearDownWithError() throws {
        if let variant { COUndoRedoManager.shared.clearHistory(for: variant) }
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: directory)
    }

    func testNonemptyNativeCoverVectorsHydrateAndReopenWithoutLegacySyntheticArrows() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        let loaded = try savedLayer()
        XCTAssertEqual(loaded.type, .heal)
        XCTAssertEqual(loaded.nativeMaskAsset, installed)
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.arrowCount, 3)
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.arrows.last?.sourceX, 0.375)
        XCTAssertTrue(loaded.repairArrows.isEmpty)
        XCTAssertNil(loaded.mask)
        XCTAssertNotNil(loaded.maskLoadingError)
        XCTAssertTrue(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0].repairArrows.isEmpty)
        let bytes = try Data(contentsOf: maskURL)
        layer.opacity = 0.4
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testOriginalSingleCloneReopensWithNativeRenderInputAndSavedOpacity() throws {
        try verifySingleNativeRepairReopens(type: 1)
    }

    func testOriginalSingleHealReopensWithNativeRenderInputAndSavedOpacity() throws {
        try verifySingleNativeRepairReopens(type: 2)
    }

    private func analysedHealFixture(_ name: String = "analysed-heal") throws -> NativeMaskAsset {
        try repairFixture(name, family: "NativeHealArchive")
    }

    private func repairFixture(_ name: String, family: String) throws -> NativeMaskAsset {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ImageCoreTests/Fixtures/\(family)/\(name).comask")
        let archive = try NativeMaskArchive(data: Data(contentsOf: fixture))
        return try NativeMaskAsset(archive: archive, id: XCTUnwrap(archive.masks.first?.id))
    }

    func testClonePaintDragAndDeletePublishOneSnapshotPerGestureAndReopen() throws {
        let family = "NativeCloneArchive"
        layer.setNativeMaskAsset(try repairFixture("single-clone-updated", family: family))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let single = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let stroke = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try stroke.commitStroke(samples: [
            .init(x: 184, y: 156, time: 0, size: 22, hardness: 25, opacity: 100, flow: 100)
        ], seed: 16, rawType: 1, sourcePoint: .init(x: 250, y: 46), destinationPoint: .init(x: 184, y: 156)))
        let pair = try XCTUnwrap(savedLayer().nativeMaskAsset)
        let originalPair = try repairFixture("overlapping-clone", family: family)
        XCTAssertEqual(pair.coverMetadata, originalPair.coverMetadata)
        XCTAssertTrue(pair.raster == originalPair.raster)
        guard case .zonedClone? = pair.nativeRepair else { return XCTFail("Expected the new Clone zone map") }
        let drag = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 1)
        try drag.updateSource(.init(x: 202, y: 144))
        XCTAssertNotNil(drag.renderPreview)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, pair)
        XCTAssertTrue(try drag.commitSource())
        let moved = try XCTUnwrap(savedLayer().nativeMaskAsset)
        XCTAssertEqual(moved.coverMetadata, try repairFixture("clone-source-commit", family: family).coverMetadata)

        let delete = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try delete.apply(.delete(index: 0)))
        let survivor = try XCTUnwrap(savedLayer().nativeMaskAsset)
        XCTAssertEqual(survivor.coverMetadata?.arrows, moved.coverMetadata?.arrows.suffix(1).map { $0 })
        guard case .zonedClone? = survivor.nativeRepair else { return XCTFail("Expected the surviving weighted Clone") }
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, moved)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, pair)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, single)
        XCTAssertFalse(history.stack(for: variant).canUndo)
        for _ in 0..<3 { history.redo(for: variant) }
        XCTAssertEqual(try savedLayer().nativeMaskAsset, survivor)

        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        let loaded = try XCTUnwrap(reopened.layers.first { $0.type == .clone })
        XCTAssertEqual(loaded.nativeMaskAsset, survivor)
        XCTAssertNil(loaded.maskLoadingError)
        guard case .zonedClone? = VariantProcessSettingsBuilder.makeSettings(for: reopened).localAdjustments.first?.nativeRepair
        else { return XCTFail("Expected the weighted Clone in the reopened render settings") }
    }

    func testAnalysedNativeHealReopensWithStoredZonesAndNoLegacyMask() throws {
        let asset = try analysedHealFixture()
        layer.setNativeMaskAsset(asset)
        layer.opacity = 0.65
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        // First assignment binds the archive root to the document's own UUID.
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(installed.raster.pixels, asset.raster.pixels)
        XCTAssertEqual(installed.coverMetadata, asset.coverMetadata)
        let persisted = try Data(contentsOf: maskURL)

        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        let reloaded = try XCTUnwrap(reopened.layers.first { $0.type == .heal })
        XCTAssertEqual(reloaded.nativeMaskAsset?.data, installed.data)
        XCTAssertNil(reloaded.maskLoadingError)
        let local = try XCTUnwrap(VariantProcessSettingsBuilder.makeSettings(for: reopened).localAdjustments.first)
        guard case .heal? = local.nativeRepair else { return XCTFail("Expected a typed native Heal input") }
        XCTAssertEqual(local.opacity, 0.65)
        XCTAssertNil(local.maskData)
        XCTAssertTrue(local.repairArrows.isEmpty)
        reloaded.opacity = 0.85
        XCTAssertTrue(try LayerStackPersistence.synchronize(reopened))
        XCTAssertEqual(try Data(contentsOf: maskURL), persisted)
    }

    func testMovingAnalysedHealSourcePreservesStoredZoneAcrossUndoAndRedo() throws {
        layer.setNativeMaskAsset(try analysedHealFixture())
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let before = try Data(contentsOf: maskURL)
        let drag = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 0)
        try drag.updateSource(.init(x: 37, y: 112))
        XCTAssertEqual(drag.previewArrows.first?.sourceX, 37)
        XCTAssertEqual(try Data(contentsOf: maskURL), before)
        XCTAssertFalse(history.stack(for: variant).canUndo)
        XCTAssertTrue(try drag.commitSource())

        let moved = try XCTUnwrap(try savedLayer().nativeMaskAsset)
        XCTAssertEqual(moved.coverMetadata?.arrows.first?.sourceX, 37)
        XCTAssertEqual(moved.coverMetadata?.arrows.first?.destinationX, 160)
        XCTAssertEqual(moved.raster.pixels, original.raster.pixels)
        XCTAssertTrue(moved.nativeRepair?.isRenderable == true)
        let after = try Data(contentsOf: maskURL)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset?.data, original.data)
        XCTAssertFalse(history.stack(for: variant).canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset?.data, moved.data)
        XCTAssertEqual(try Data(contentsOf: maskURL), after)
    }

    func testReopeningAndMovingWeightedMultiHealKeepsOneRenderableLayer() throws {
        layer.setNativeMaskAsset(try analysedHealFixture("overlapping-heal"))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        let before = try Data(contentsOf: maskURL)
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = try XCTUnwrap(variant.layers.first { $0.type == .heal })
        variant.activeLayerIndex = try XCTUnwrap(variant.layers.firstIndex { $0 === layer })
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertEqual(layer.nativeMaskAsset?.data, installed.data)
        XCTAssertNil(layer.maskLoadingError)
        let original = try XCTUnwrap(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments.first)
        guard case .zonedHeal? = original.nativeRepair else { return XCTFail("Expected the weighted repair") }
        XCTAssertNil(original.maskData)
        XCTAssertTrue(original.repairArrows.isEmpty)

        let drag = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 1)
        XCTAssertNil(drag.renderPreview)
        try drag.updateSource(.init(x: 202, y: 144))
        XCTAssertEqual(drag.previewArrows.map(\.options), [20, 16])
        XCTAssertNotNil(drag.renderPreview)
        XCTAssertEqual(layer.nativeMaskAsset?.data, installed.data)
        XCTAssertEqual(layer.nativeMaskAsset?.coverMetadata?.arrows.map(\.options), [16, 16])
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments.first?.nativeRepairOwner,
                       installed.id)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
        XCTAssertEqual(try Data(contentsOf: maskURL), before)
        XCTAssertTrue(try drag.commitSource(.init(x: 238, y: 46)))
        XCTAssertNil(drag.renderPreview)
        let moved = try XCTUnwrap(try savedLayer().nativeMaskAsset)
        XCTAssertEqual(moved.coverMetadata?.arrows.map(\.sourceX), [32, 238])
        XCTAssertEqual(moved.coverMetadata?.arrows.map(\.options), [16, 16])
        XCTAssertTrue(moved.nativeRepair?.isRenderable == true)
        let after = try Data(contentsOf: maskURL)
        let history = COUndoRedoManager.shared
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset?.data, installed.data)
        XCTAssertFalse(history.stack(for: variant).canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset?.data, moved.data)
        XCTAssertEqual(try Data(contentsOf: maskURL), after)
    }

    func testHealStrokeWritesZonesAndUndoRestoresThePreviousDrawingAndGains() throws {
        layer.setNativeMaskAsset(try analysedHealFixture("stroke-heal-base"))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let append = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try append.commitStroke(samples: [
            .init(x: 184, y: 156, time: 0, size: 22, hardness: 25, opacity: 100, flow: 100)
        ], seed: 8, rawType: 2, sourcePoint: .init(x: 250, y: 46), destinationPoint: .init(x: 184, y: 156)))
        let appended = try XCTUnwrap(savedLayer().nativeMaskAsset)
        XCTAssertEqual(appended.raster, try analysedHealFixture("stroke-heal-append-fitted").raster)
        guard case .zonedHeal? = appended.nativeRepair else { return XCTFail("Expected two saved Heal zones") }

        let extend = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try extend.extendStroke(samples: [
            .init(x: 178, y: 149, time: 0, size: 9, hardness: 50, opacity: 67, flow: 100)
        ], seed: 12, index: 0))
        let extended = try XCTUnwrap(savedLayer().nativeMaskAsset)
        XCTAssertEqual(extended.raster, appended.raster)
        XCTAssertEqual(extended.coverMetadata?.arrows, appended.coverMetadata?.arrows)
        // Compare canonical roots under the SAME UUID: the database's fresh
        // history binding must not be the only difference.
        let rebound = try extended.archive.cloningMaskIDs(makeUUID: { appended.id }).archive
        XCTAssertNotEqual(rebound.serialized(), appended.data)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, appended)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.stack(for: variant).canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, appended)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, extended)
        let bytes = try Data(contentsOf: maskURL)

        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        let reloaded = try XCTUnwrap(reopened.layers.first { $0.type == .heal })
        XCTAssertEqual(reloaded.nativeMaskAsset, extended)
        XCTAssertNil(reloaded.maskLoadingError)
        guard case .zonedHeal? = VariantProcessSettingsBuilder.makeSettings(for: reopened).localAdjustments.first?.nativeRepair
        else { return XCTFail("Expected weighted Heal in the reopened render settings") }
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        variant = reopened
        layer = reloaded
        history.clearHistory(for: variant)
        XCTAssertTrue(try NativeCoverArrowTransaction.clearMask(on: layer, in: variant))
        let cleared = try XCTUnwrap(savedLayer().nativeMaskAsset)
        XCTAssertEqual(cleared.coverMetadata?.arrows, [])
        XCTAssertTrue(cleared.raster.pixels.allSatisfy { $0 == 0 })
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, extended)
    }

    func testDeletingWeightedHealPersistsTheNativeResultWithOneUndo() throws {
        layer.setNativeMaskAsset(try analysedHealFixture("delete-heal-triple-base"))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let stale = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let deletion = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try deletion.apply(.delete(index: 0)))

        let expected = try analysedHealFixture("delete-heal-triple-0")
        let installed = try XCTUnwrap(savedLayer().nativeMaskAsset)
        XCTAssertEqual(installed.coverMetadata, expected.coverMetadata)
        XCTAssertEqual(installed.raster, expected.raster)
        XCTAssertThrowsError(try stale.apply(.delete(index: 0)))
        let sidecar = try Data(contentsOf: maskURL)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.stack(for: variant).canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        XCTAssertEqual(try Data(contentsOf: maskURL), sidecar)

        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(reopened.layers.first { $0.type == .heal }?.nativeMaskAsset, installed)
        guard case .zonedHeal? = VariantProcessSettingsBuilder.makeSettings(for: reopened).localAdjustments.first?.nativeRepair
        else { return XCTFail("Expected remapped native Heal in the reopened image pipeline") }
    }

    func testLastDeletedHealAndEmptyZonesAreNotActiveRepairs() throws {
        let residue = try analysedHealFixture("delete-heal-last")
        let emptyZones = try analysedHealFixture("delete-heal-all-boxes-empty")
        let validRepair = try analysedHealFixture("overlapping-heal")
        layer.setNativeMaskAsset(residue)
        let other = LayerBase(uuid: "heal-with-empty-zones", name: "Empty Heal", context: nil)
        other.setNativeMaskAsset(emptyZones)
        let active = LayerBase(uuid: "heal-with-coverage", name: "Heal", context: nil)
        active.setNativeMaskAsset(validRepair)
        variant.layers.append(contentsOf: [other, active])
        XCTAssertTrue(residue.raster.pixels.contains { $0 != 0 })
        XCTAssertTrue(emptyZones.raster.pixels.contains { $0 != 0 })
        XCTAssertNil(layer.maskLoadingError)
        XCTAssertNil(other.maskLoadingError)
        let local = VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments.filter { $0.nativeRepairOwner != nil }
        XCTAssertEqual(local.count, 3)
        XCTAssertEqual(local.compactMap(\.nativeRepair).count, 1)
        guard case .zonedHeal? = local.last?.nativeRepair else { return XCTFail("Expected the only active repair") }
    }

    private func verifySingleNativeRepairReopens(type: Int) throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ImageCoreTests/Fixtures/NativeCoverInsert/cover-\(type)-1.comask")
        let archive = try NativeMaskArchive(data: Data(contentsOf: fixture))
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: archive, id: XCTUnwrap(archive.masks.first?.id)))
        layer.opacity = 0.65
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))

        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        let local = try XCTUnwrap(VariantProcessSettingsBuilder.makeSettings(for: reopened).localAdjustments.first)
        switch (type, local.nativeRepair) {
        case (1, .clone?), (2, .heal?): break
        default: XCTFail("Expected a typed native repair input for Cover \(type)")
        }
        XCTAssertEqual(local.opacity, 0.65)
        XCTAssertNil(local.maskData)
        XCTAssertTrue(local.repairArrows.isEmpty)
    }

    func testNativeVectorTransactionPublishesPlacementWithOneDurableUndoAndRejectsReuse() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try edit.apply(.placement(index: 1, source: .init(x: 0.0625, y: 0.9375),
            destination: .init(x: 0.8125, y: 0.1875), mode: .mode1)))
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(installed.id, original.id)
        XCTAssertEqual(installed.coverMetadata?.arrows.map(\.options), [4, 16, 4])
        XCTAssertEqual(installed.raster, original.raster)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        XCTAssertThrowsError(try edit.apply(.clear))
        let bytes = try Data(contentsOf: maskURL)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testNativeSourcePlacementKeepsDestinationAndDurableUndoRedoAfterReopen() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let before = try XCTUnwrap(original.coverMetadata?.arrows)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        XCTAssertTrue(try NativeCoverArrowTransaction(variant: variant, layer: layer).apply(
            .sourcePlacement(index: 2, source: .init(x: 0.0625, y: 0.9375), mode: .mode1)))
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        let after = try XCTUnwrap(installed.coverMetadata?.arrows)
        XCTAssertEqual(after.map(\.destinationXBits), before.map(\.destinationXBits))
        XCTAssertEqual(after.map(\.destinationYBits), before.map(\.destinationYBits))
        XCTAssertEqual(after.map(\.options), [4, 4, 16])
        XCTAssertEqual(after[2].sourceXBits, Float(0.0625).bitPattern)
        XCTAssertEqual(after[2].sourceYBits, Float(0.9375).bitPattern)
        XCTAssertEqual(after.prefix(2).map(\.sourceXBits), before.prefix(2).map(\.sourceXBits))
        XCTAssertEqual(installed.raster, original.raster)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        let bytes = try Data(contentsOf: maskURL)
        let historyItem = history.stack(for: variant).currentItem?.id
        XCTAssertTrue(try NativeCoverArrowTransaction(variant: variant, layer: layer).apply(
            .sourcePlacement(index: 2, source: .init(x: 0.0625, y: 0.9375), mode: .mode1)))
        XCTAssertEqual(layer.nativeMaskAsset, installed)
        XCTAssertEqual(history.stack(for: variant).currentItem?.id, historyItem)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testNativeArrowInsertionPersistsAnAppendedVectorWithoutChangingDrawing() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 1))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)

        XCTAssertTrue(try edit.apply(.insert(rawType: 2, source: .init(x: 1.25, y: 0.25),
                                              destination: .init(x: 2.5, y: 1.5))))
        let installed = try XCTUnwrap(savedLayer().nativeMaskAsset)
        let arrows = try XCTUnwrap(installed.coverMetadata?.arrows)
        XCTAssertEqual(Array(arrows.dropLast()), original.coverMetadata?.arrows)
        XCTAssertEqual(arrows.count, 2)
        XCTAssertEqual(arrows.last?.rawType, 2)
        XCTAssertEqual(arrows.last?.options, 0)
        XCTAssertEqual(arrows.last?.sourceX, 1.25)
        XCTAssertEqual(arrows.last?.destinationY, 1.5)
        XCTAssertEqual(installed.raster, original.raster)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
    }

    func testNativeStrokeSavesCoverageAndArrowWithOneUndoAndRejectsStaleTransactions() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 1))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let source = NativeCoverArrow.Point(x: 1, y: 1), destination = NativeCoverArrow.Point(x: 2, y: 1)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let stale = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let unchanged = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try unchanged.commitStroke(samples: [], seed: 5, rawType: 2,
                                                 sourcePoint: source, destinationPoint: destination))
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)

        let samples: [NativeCoverBrushStroke.Sample] = [
            .init(x: 0, y: 0, time: 100, size: 3, hardness: 100, opacity: 100, flow: 100),
            .init(x: 2, y: 1, time: 112, size: 1, hardness: 30, opacity: 60, flow: 45)
        ]
        let stroke = try NativeCoverBrushStroke.applying(samples, to: original.raster, seed: 5)
        XCTAssertEqual(stroke.pixels[0], 255)
        XCTAssertNotEqual(stroke, original.raster)
        XCTAssertTrue(try edit.commitStroke(samples: samples, seed: 5, rawType: 2,
                                            sourcePoint: source, destinationPoint: destination))
        let installed = try XCTUnwrap(savedLayer().nativeMaskAsset)
        XCTAssertEqual(installed.raster, stroke)
        XCTAssertEqual(installed.coverMetadata?.arrowCount, 2)
        XCTAssertEqual(installed.coverMetadata?.arrows.last?.sourceX, 1)
        XCTAssertEqual(installed.coverMetadata?.arrows.last?.destinationX, 2)
        XCTAssertThrowsError(try stale.commitStroke(samples: samples, seed: 5, rawType: 2,
                                                   sourcePoint: source, destinationPoint: destination))
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
    }

    func testNativeStrokeExtendsSelectedVectorWithoutRewritingTheTable() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let samples: [NativeCoverBrushStroke.Sample] = [
            .init(x: 1, y: 1, time: 0, size: 3, hardness: 50, opacity: 100, flow: 100)
        ]
        XCTAssertThrowsError(try edit.extendStroke(samples: samples, seed: 5, index: -1))
        XCTAssertTrue(try edit.extendStroke(samples: samples, seed: 5, index: 1))
        let installed = try XCTUnwrap(savedLayer().nativeMaskAsset)
        XCTAssertNotEqual(installed.raster, original.raster)
        XCTAssertEqual(installed.coverMetadata, original.coverMetadata)
        let noOp = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try noOp.extendStroke(samples: [], seed: 6, index: 1))
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
    }

    func testNativeSourceSessionPreviewAndCancelNeverPublishOrCreateHistory() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let baseline = history.stack(for: variant).currentItem?.id
        let modified = variant.isModified
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 1)
        for x: Float in [0.125, 0.375, 0.625] {
            try session.updateSource(.init(x: x, y: 0.9375))
            XCTAssertEqual(session.previewArrows.map(\.options), [4, 16, 4])
            XCTAssertEqual(session.previewArrows[1].sourceX, x)
            XCTAssertEqual(session.previewArrows.map(\.destinationYBits), original.coverMetadata?.arrows.map(\.destinationYBits))
            XCTAssertEqual(layer.nativeMaskAsset, original)
            XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
            XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
            XCTAssertEqual(variant.isModified, modified)
            XCTAssertEqual(history.stack(for: variant).currentItem?.id, baseline)
        }
        session.cancel()
        XCTAssertEqual(session.state, .cancelled)
        XCTAssertEqual(session.previewArrows, original.coverMetadata?.arrows)
        XCTAssertThrowsError(try session.commitSource())
        XCTAssertThrowsError(try session.updateSource(.init(x: 1, y: 1)))
        XCTAssertFalse(history.canUndo)
    }

    func testNativeSourceSessionReleaseUsesFinalPointAndClearsTransientModeBitsWithOneUndo() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 2)
        try session.updateSource(.init(x: 0.25, y: 0.5))
        try session.updateSource(.init(x: 0.5, y: 0.75))
        XCTAssertEqual(session.previewArrows.map(\.options), [4, 4, 16])
        XCTAssertTrue(try session.commitSource(.init(x: 0.0625, y: 0.9375)))
        XCTAssertEqual(session.state, .committed)
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(installed.coverMetadata?.arrows, session.previewArrows)
        XCTAssertEqual(session.previewArrows.map(\.options), [0, 0, 16])
        XCTAssertEqual(session.previewArrows[2].sourceX, 0.0625)
        XCTAssertEqual(session.previewArrows[2].sourceY, 0.9375)
        XCTAssertEqual(session.previewArrows.map(\.destinationXBits), original.coverMetadata?.arrows.map(\.destinationXBits))
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        let bytes = try Data(contentsOf: maskURL)
        XCTAssertThrowsError(try session.commitSource())
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testNativeSourceSessionSelectionOnlyDoesNotCreateAnEditAndInvalidSelectionThrows() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        for index in [-1, 3, Int.max] {
            XCTAssertThrowsError(try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: index))
        }
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 1)
        XCTAssertTrue(try session.commitSource())
        XCTAssertEqual(session.state, .committed)
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        XCTAssertThrowsError(try session.updateSource(.init(x: 1, y: 1)))
    }

    func testNativeKeyboardReleasePublishesOnlyTheFinalSampleAndOneNamedHistoryItem() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let originalFile = try Data(contentsOf: maskURL)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 0)

        try session.updateSource(.init(x: 20, y: 41))
        try session.updateSource(.init(x: 20, y: 46))
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), originalFile)
        XCTAssertFalse(history.canUndo)

        let release = NativeCoverArrow.Point(x: 20, y: Float(46).nextDown)
        XCTAssertTrue(try session.commitNudgedSource(release))
        let final = try XCTUnwrap(savedLayer().nativeMaskAsset)
        XCTAssertEqual(final.coverMetadata?.arrows[0].sourceYBits, release.yBits)
        XCTAssertEqual(final.coverMetadata?.arrows.map(\.options), [16, 0, 0])
        XCTAssertEqual(history.stack(for: variant).currentItem?.name, "Move Mask Selection Point")
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, final)
    }

    func testNativeSourceSessionRejectsChangedContextBeforePreviewWithoutMutatingLayer() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 0)
        try session.updateSource(.init(x: 0.5, y: 0.75))
        variant.activeLayerIndex = 0
        XCTAssertThrowsError(try session.updateSource(.init(x: 0.75, y: 0.5)))
        XCTAssertEqual(session.state, .failed)
        XCTAssertEqual(session.previewArrows, original.coverMetadata?.arrows)
        XCTAssertThrowsError(try session.commitSource())
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testNativeSourceSessionObserverCanReleaseFirstPreviewWithoutLosingItsPoint() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 1)
        var released: Result<Bool, Error>?
        let observation = session.objectWillChange.sink {
            guard released == nil, session.state == .active else { return }
            released = Result { try session.commitSource() }
        }
        defer { observation.cancel() }
        try session.updateSource(.init(x: 0.0625, y: 0.9375))
        XCTAssertTrue(try XCTUnwrap(released).get())
        XCTAssertEqual(session.state, .committed)
        XCTAssertEqual(session.previewArrows.map(\.options), [0, 16, 0])
        XCTAssertEqual(session.previewArrows[1].sourceX, 0.0625)
        XCTAssertEqual(session.previewArrows[1].sourceY, 0.9375)
        XCTAssertEqual(layer.nativeMaskAsset?.coverMetadata?.arrows, session.previewArrows)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, layer.nativeMaskAsset)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
    }

    func testNativeSourceSessionObserverCancellationIsTerminalAndDoesNotRevivePreview() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 1)
        var notifications = 0
        let observation = session.objectWillChange.sink {
            notifications += 1
            session.cancel()
        }
        defer { observation.cancel() }
        try session.updateSource(.init(x: 0.0625, y: 0.9375))
        XCTAssertEqual(session.state, .cancelled)
        XCTAssertEqual(session.previewArrows, original.coverMetadata?.arrows)
        XCTAssertEqual(notifications, 2)
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(history.canUndo)
        XCTAssertThrowsError(try session.commitSource())
    }

    func testNativeSourceSessionReleaseRejectsFileChangesAfterItsLastPreview() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 1)
        try session.updateSource(.init(x: 0.0625, y: 0.9375))
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        let external = try pack.editingCoverArrows(for: original.id,
            .sourcePlacement(index: 2, source: .init(x: 0.5, y: 0.75), mode: .mode0)).serialized()
        try external.write(to: maskURL)
        XCTAssertThrowsError(try session.commitSource())
        XCTAssertEqual(session.state, .failed)
        XCTAssertEqual(session.previewArrows, original.coverMetadata?.arrows)
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), external)
        XCTAssertFalse(history.canUndo)
        XCTAssertThrowsError(try session.commitSource())
    }

    func testNativeSourceSessionSQLFailureDiscardsPreviewAndAddsNoUndoItem() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 1)
        try session.updateSource(.init(x: 0.5, y: 0.75))
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectSourceRelease BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject release'); END;")
        XCTAssertFalse(try session.commitSource())
        XCTAssertEqual(session.state, .failed)
        XCTAssertEqual(session.previewArrows, original.coverMetadata?.arrows)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, original)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testLayerMenuClearNativeCoverTargetsItsExplicitRowAndKeepsRoleHistoryAndSibling() throws {
        let filled = try coverAsset()
        let arrows = try XCTUnwrap(nativeArrowAsset(count: 3).coverMetadata?.arrows)
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: filled.archive.settingCoverArrows(arrows, for: filled.id), id: filled.id))
        layer.opacity = 0.35
        let sibling = LayerBase(uuid: "drawing", name: "Other layer", context: nil)
        sibling.setMask(Array(repeating: 1, count: 6), width: 3, height: 2)
        variant.layers.append(sibling)
        variant.activeLayerIndex = 2
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let siblingBinding = try XCTUnwrap(sibling.maskUUID.flatMap(UUID.init(uuidString:)))
        let sourceBytes = try Data(contentsOf: maskURL)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let previewOwner = UUID()
        XCTAssertTrue(sibling.setMaskPreview(Array(repeating: 0, count: 6), width: 3, height: 2, owner: previewOwner))
        XCTAssertFalse(LayerMaskEditor.supports(.clear, layer: layer, variant: variant))
        XCTAssertThrowsError(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertEqual(sibling.maskPreviewOwner, previewOwner)
        XCTAssertEqual(try Data(contentsOf: maskURL), sourceBytes)
        XCTAssertFalse(history.canUndo)
        sibling.clearMaskPreview(owner: previewOwner)
        XCTAssertTrue(LayerMaskEditor.supports(.clear, layer: layer, variant: variant))
        for operation in [LayerMaskEditor.Operation.fill, .invert, .rasterize] {
            XCTAssertFalse(LayerMaskEditor.supports(operation, layer: layer, variant: variant))
        }
        XCTAssertThrowsError(try NativeCoverArrowTransaction(variant: variant, layer: layer))
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertTrue(variant.activeLayer === sibling)
        let cleared = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(cleared.id, original.id)
        XCTAssertTrue(original.raster.pixels.contains { $0 != 0 })
        XCTAssertEqual(cleared.raster.pixels, Array(repeating: 0, count: 6))
        XCTAssertEqual(cleared.coverMetadata?.arrows, [])
        XCTAssertEqual(layer.type, .heal)
        XCTAssertNil(layer.mask)
        XCTAssertEqual(layer.opacity, 0.35)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, cleared)
        let bytes = try Data(contentsOf: maskURL), pack = try NativeMaskArchive(data: bytes)
        XCTAssertEqual(try pack.isolatingMask(original.id).serialized(), original.data)
        XCTAssertEqual(try pack.isolatingMask(siblingBinding).serialized(),
                       try NativeMaskArchive(data: sourceBytes).isolatingMask(siblingBinding).serialized())
        let current = history.stack(for: variant).currentItem?.id
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertEqual(history.stack(for: variant).currentItem?.id, current)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, cleared)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testLayerMenuClearTypeZeroCoverPublishesCanonicalDrawingAndRestoresOnUndo() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3, zeroType: true))
        let sibling = LayerBase(uuid: "drawing", name: "Other layer", context: nil)
        sibling.setMask(Array(repeating: 1, count: 6), width: 3, height: 2)
        variant.layers.append(sibling)
        variant.activeLayerIndex = 2
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        let binding = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertNil(layer.maskLoadingError)
        XCTAssertEqual(layer.mask, Array(repeating: 0, count: 6))
        XCTAssertEqual(try savedLayer().maskUUID, binding.uuidString)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertNil(try pack.coverMetadata(for: binding))
        XCTAssertEqual(try pack.raster(for: binding).pixels, Array(repeating: 0, count: 6))
        let previewOwner = UUID(), bytes = try Data(contentsOf: maskURL)
        let historyItem = COUndoRedoManager.shared.stack(for: variant).currentItem?.id
        XCTAssertTrue(sibling.setMaskPreview(Array(repeating: 0, count: 6), width: 3, height: 2, owner: previewOwner))
        XCTAssertFalse(LayerMaskEditor.supports(.clear, layer: layer, variant: variant))
        XCTAssertThrowsError(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertEqual(sibling.maskPreviewOwner, previewOwner)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(COUndoRedoManager.shared.stack(for: variant).currentItem?.id, historyItem)
        sibling.clearMaskPreview(owner: previewOwner)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
    }

    func testLayerMenuClearNativeCoverRejectsPreviewAndRollsBackSQLFailure() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), before = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        let owner = UUID()
        XCTAssertTrue(layer.setMaskPreview(Array(repeating: 1, count: 6), width: 3, height: 2, owner: owner))
        XCTAssertFalse(LayerMaskEditor.supports(.clear, layer: layer, variant: variant))
        XCTAssertThrowsError(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        layer.clearMaskPreview(owner: owner)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectClearCover BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject clear'); END;")
        XCTAssertFalse(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, original)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), before)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testRemovingLastTypeZeroVectorPublishesExactDrawingAndUndoRetainsNativeVectors() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3, zeroType: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        COUndoRedoManager.shared.clearHistory(for: variant)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try edit.apply(.clear))
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertEqual(layer.mask, Array(repeating: Float(0), count: 6))
        let drawingID = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        XCTAssertNotEqual(drawingID, original.id)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertNil(try pack.coverMetadata(for: drawingID))
        XCTAssertEqual(try pack.coverMetadata(for: original.id)?.arrowCount, 3)
        XCTAssertNil(try savedLayer().nativeMaskAsset)
        let bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(try savedLayer().maskUUID, drawingID.uuidString)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testNativeVectorNoopDoesNotCreateUUIDFileOrHistoryVersion() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try NativeCoverArrowTransaction(variant: variant, layer: layer).apply(.clear))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testNativeVectorTransactionRejectsChangedSQLBindingWithoutPublishingAnyRoot() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let rowID = try XCTUnwrap(layer.databaseRowID)
        try DataCoreManager.shared.execute(query: "UPDATE ZVARIANTLAYER SET ZMASKUUID='\(UUID())' WHERE Z_PK=\(rowID);")
        XCTAssertThrowsError(try edit.apply(.delete(index: 0)))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testNativeVectorTransactionRejectsChangedSameUUIDFileAndVariantContext() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        let changed = try pack.editingCoverArrows(for: original.id, .delete(index: 0)).serialized()
        try changed.write(to: maskURL)
        XCTAssertThrowsError(try edit.apply(.clear))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), changed)
        try pack.serialized().write(to: maskURL)
        variant.mcVariant?.setObject(2.0, forKey: "ZEXPOSURE")
        XCTAssertThrowsError(try edit.apply(.clear))
        XCTAssertEqual(layer.nativeMaskAsset, original)
    }

    func testNativeVectorTransactionDoesNotDeleteSiblingAddedThroughAnotherLoadedInstance() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let other = try XCTUnwrap(try images().first?.primaryVariant)
        other.layers.append(LayerBase(uuid: "external", name: "External Sibling", context: nil))
        XCTAssertTrue(try LayerStackPersistence.synchronize(other))
        let bytes = try Data(contentsOf: maskURL)
        XCTAssertThrowsError(try edit.apply(.delete(index: 0)))
        let loaded = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(loaded.layers.count, 3)
        XCTAssertEqual(loaded.layers[2].name, "External Sibling")
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testExpectedStackRechecksSiblingControlsInsideSQLBeforeMaskPublication() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        let sibling = LayerBase(uuid: "sibling", name: "Sibling", context: nil)
        variant.layers.append(sibling)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let expected = try XCTUnwrap(LayerStackPersistenceExpectation.capture(for: variant))
        let rowID = try XCTUnwrap(sibling.databaseRowID)
        try DataCoreManager.shared.execute(query: "UPDATE ZVARIANTLAYER SET ZOPACITY=37 WHERE Z_PK=\(rowID);")
        let bytes = try Data(contentsOf: maskURL)
        // Bypass the editor's preflight to test the check inside synchronize's
        // actual SQL transaction, before prepare can publish a changed mask.
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant, expectedStack: expected))
        let loaded = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(loaded.layers[2].opacity, 0.37)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testNativeVectorTransactionDoesNotOverwriteSameUUIDSiblingFileChanges() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        let sibling = LayerBase(uuid: "sibling", name: "Sibling", context: nil)
        sibling.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        variant.layers.append(sibling)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        COUndoRedoManager.shared.clearHistory(for: variant)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let siblingID = try XCTUnwrap(sibling.nativeMaskAsset?.id)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        let external = try pack.editingCoverArrows(for: siblingID, .delete(index: 0)).serialized()
        try external.write(to: maskURL)
        XCTAssertFalse(try edit.apply(.delete(index: 1)))
        XCTAssertEqual(try Data(contentsOf: maskURL), external)
        let loaded = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(loaded.layers[2].nativeMaskAsset?.coverMetadata?.arrowCount, 2)
        XCTAssertEqual(loaded.layers[1].nativeMaskAsset?.coverMetadata?.arrowCount, 3)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testNativeVectorTransactionAllowsUnrelatedRootAppendInAnotherVariant() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "other", imagePK: imageID)
        let other = try XCTUnwrap(try images().first?.variants.first { $0.variantUUID == "other" })
        let unrelated = LayerBase(uuid: "unrelated", name: "Unrelated", context: nil)
        unrelated.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        other.layers.append(unrelated)
        XCTAssertTrue(try LayerStackPersistence.synchronize(other))
        let retained = try XCTUnwrap(unrelated.nativeMaskAsset)
        XCTAssertTrue(try edit.apply(.delete(index: 1)))
        let loaded = try XCTUnwrap(try images().first?.variants.first { $0.variantUUID == "other" })
        XCTAssertEqual(loaded.layers.last?.nativeMaskAsset, retained)
    }

    func testScopedLayerStackQueriesBindUUIDAndDoNotMaterializeOtherVariants() throws {
        let reader = DataCoreManager.shared.reader()
        let rows = try reader.fetchVariantLayerRows(variantUUID: variant.variantUUID)
        XCTAssertFalse(rows.isEmpty)
        XCTAssertEqual(try reader.fetchVariantRow(uuid: variant.variantUUID)["ZVARIANTUUID"] as? String, variant.variantUUID)
        XCTAssertTrue(try reader.fetchVariantLayerRows(variantUUID: "missing' OR 1=1 --").isEmpty)
        XCTAssertTrue(try reader.fetchVariantRow(uuid: "missing' OR 1=1 --").isEmpty)
    }

    func testNativePercentOpacityIncludingSubOnePercentRoundTripsAndAllowsVectorEdits() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        for opacity: Float in [0.005, 0.33333334, 0.0039215689] {
            layer.opacity = opacity
            XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            XCTAssertEqual(try savedLayer().opacity, opacity)
            let rowID = try XCTUnwrap(layer.databaseRowID)
            let row = try XCTUnwrap(try DataCoreManager.shared.reader().fetchVariantLayerRows(variantUUID: variant.variantUUID)
                .first { ($0["Z_PK"] as? Int).map(Int64.init) == rowID })
            XCTAssertEqual(try XCTUnwrap((row["ZOPACITY"] as? NSNumber)?.doubleValue), Double(opacity) * 100, accuracy: 0.00000001)
            let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
            XCTAssertTrue(try edit.apply(.placement(index: 0, source: .init(x: 0.0625, y: 0.9375),
                destination: .init(x: 0.8125, y: 0.1875), mode: .mode2)))
            XCTAssertEqual(try savedLayer().opacity, opacity)
        }
    }

    func testNativeVectorCaptureDoesNotTreatDifferentInvalidSiblingBindingsAsBothNil() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        let sibling = LayerBase(uuid: "opaque", name: "Opaque", context: nil)
        sibling.maskUUID = "invalid-old-binding"
        variant.layers.append(sibling)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let rowID = try XCTUnwrap(sibling.databaseRowID)
        try DataCoreManager.shared.execute(query: "UPDATE ZVARIANTLAYER SET ZMASKUUID='invalid-new-binding' WHERE Z_PK=\(rowID);")
        XCTAssertThrowsError(try NativeCoverArrowTransaction(variant: variant, layer: layer))
        let loaded = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(loaded.layers[2].maskUUID, "invalid-new-binding")
    }

    func testNativeVectorTransactionSQLFailureRestoresOriginalAssetAndNoUndoEntry() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectNativeEdit BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject vector'); END;")
        XCTAssertFalse(try edit.apply(.delete(index: 1)))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, original)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testDetachedNativeVectorEditorDoesNotInventPrimitiveHistoryOnLastTypeZeroClear() throws {
        let detached = VariantBase(variantUUID: "detached", image: nil, context: ObjectContext())
        let native = LayerBase(uuid: "native", name: "Native", context: nil)
        native.setNativeMaskAsset(try nativeArrowAsset(count: 3, zeroType: true), bindingIdentity: false)
        detached.layers = [native]
        let original = native.nativeMaskAsset
        let edit = try NativeCoverArrowTransaction(variant: detached, layer: native)
        XCTAssertThrowsError(try edit.apply(.clear))
        XCTAssertEqual(native.nativeMaskAsset, original)
        XCTAssertNil(native.maskUUID); XCTAssertNil(native.mask)
        COUndoRedoManager.shared.clearHistory(for: detached)
    }

    func testTypeZeroWithNativeVectorsCannotBecomeAnUnboundEmptyOrOrdinaryDrawingLayer() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3, zeroType: true))
        XCTAssertFalse(layer.hasUnboundEmptyMask)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let loaded = try savedLayer()
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.type, 0)
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.arrowCount, 3)
        XCTAssertNil(loaded.mask)
        XCTAssertNotNil(loaded.maskLoadingError)
        XCTAssertNil(VariantProcessSettingsBuilder.makeLumaRangeSettings(for: variant, layer: layer))
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: layer))
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
    }

    func testEqualRawPixelsDifferentNativeVectorsHaveDistinctDurableUndoRedo() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 1))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let changed = try nativeArrowAsset(count: 3)
        XCTAssertEqual(original.raster, changed.raster)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        history.performGrouped(for: variant, actionName: "Native Repair Vectors") {
            layer.setNativeMaskAsset(changed)
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(installed.id, original.id)
        let bytes = try Data(contentsOf: maskURL)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testNativeVectorSnapshotCopiesKeepOrderedRecordsAndRemapOnlyOwningIndex() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let copy = try XCTUnwrap(COVariantHistorySnapshot(variant: variant)
            .makeLayerCopies(context: nil, regeneratingIdentifiers: true).last)
        XCTAssertNil(copy.maskUUID); XCTAssertNil(copy.mask)
        XCTAssertEqual(copy.nativeMaskAsset, original)
        variant.layers.append(copy)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(copy.nativeMaskAsset)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertNotEqual(installed.id, original.id)
        XCTAssertEqual(try pack.coverMetadata(for: installed.id)?.maskIndex, 1)
        XCTAssertEqual(try pack.coverMetadata(for: installed.id)?.arrows, original.coverMetadata?.arrows)
        XCTAssertEqual(installed.coverMetadata?.maskIndex, 0)
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(reopened.layers[1].nativeMaskAsset, original)
        XCTAssertEqual(reopened.layers[2].nativeMaskAsset, installed)
    }

    func testVectorSQLFailureRestoresOriginalNativeBodyAndLeavesNoHistoryEdit() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 1))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        let previous = COVariantHistorySnapshot(variant: variant), changed = try nativeArrowAsset(count: 3)
        COUndoRedoManager.shared.clearHistory(for: variant)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectVector BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject vector'); END;")
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Native Repair Vectors") {
            layer.setNativeMaskAsset(changed)
            XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: previous))
        }
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, original)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    // Genuine native Save64 arrow fixtures, all empty3x2, same UUID.
    private func nativeArrowAsset(count: Int, zeroType: Bool = false) throws -> NativeMaskAsset {
        let data: Data
        switch (count, zeroType) {
        case (1, false):
            data = Data(base64Encoded:
                "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
                "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
                "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
                "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAgAAAAEAAAD+Ff//" +
                "A1ZlYwAi/xgBAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If5BR/5DYv5EVf8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAA" +
                "AAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5GRQ=="
            )!
        case (3, false):
            data = Data(base64Encoded:
                "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
                "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
                "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
                "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAgAAAAMAAAD+Ff//" +
                "A1ZlYwAi/xgBAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If//A1ZlYwAi/xgBAAAAAABAPgAAoD4AADA/AABQPwAAAAD+If//" +
                "A1ZlYwAi/xgBAAAAAADAPgAA4D4AABA/AAAgPwAAAAD+If5CT/5Eav5FXf8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAA" +
                "AAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5HTQ=="
            )!
        case (3, true):
            data = Data(base64Encoded:
                "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
                "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
                "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
                "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAAAAAAMAAAD+Ff//" +
                "A1ZlYwAi/xgBAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If//A1ZlYwAi/xgBAAAAAABAPgAAoD4AADA/AABQPwAAAAD+If//" +
                "A1ZlYwAi/xgBAAAAAADAPgAA4D4AABA/AAAgPwAAAAD+If5CT/5Eav5FXf8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAA" +
                "AAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5HTQ=="
            )!
        default: throw NSError(domain: "NativeArrowFixture", code: 1)
        }
        return try NativeMaskAsset(archive: NativeMaskArchive(data: data), id: c)
    }

    func testNativeCoverHydratesOwnedMetadataWithoutPretendingRawDrawingIsRepairOutput() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertNil(layer.mask)
        XCTAssertEqual(layer.type, .heal)
        XCTAssertNil(layer.maskLoadingError)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(installed.coverMetadata?.type, 2)
        let reopened = try savedLayer()
        XCTAssertEqual(reopened.type, .heal)
        XCTAssertEqual(reopened.nativeMaskAsset, installed)
        XCTAssertNil(reopened.mask)
        XCTAssertNil(reopened.maskLoadingError)
        XCTAssertNil(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0].maskData)
        XCTAssertNil(VariantProcessSettingsBuilder.makeSettings(for: variant, includeMaskPreviews: true).localAdjustments[0].maskData)
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: layer))
        // A cleared Cover retains its role and identity without contributing pixels.
        let drawing = LayerBase(uuid: "drawing", name: "Drawing", context: nil)
        variant.layers.append(drawing)
        let luma = try XCTUnwrap(VariantProcessSettingsBuilder.makeLumaRangeSettings(for: variant, layer: drawing))
        XCTAssertEqual(luma.localAdjustments[0].nativeRepairOwner, installed.id)
        XCTAssertTrue(luma.nativeRepairLayers.isEmpty)
        XCTAssertNotNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: drawing))
    }

    func testCoverControlSavesAndDurableUndoRedoNeverRewriteNativePack() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let bytes = try Data(contentsOf: maskURL)
        let modified = try FileManager.default.attributesOfItem(atPath: maskURL.path)[.modificationDate] as? Date
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        history.performGrouped(for: variant, actionName: "Cover Controls") {
            layer.opacity = 0.375; layer.name = "Preserved Heal"; layer.isVisible = false
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        XCTAssertEqual(try savedLayer().opacity, 0.375)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().opacity, 1)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().opacity, 0.375)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: maskURL.path)[.modificationDate] as? Date, modified)
    }

    func testUnknownNumericCoverRolesArePreservedWithoutGuessingCloneOrHeal() throws {
        for type: UInt32 in [101, 102] {
            layer.setNativeMaskAsset(try coverAsset(type: type))
            XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            let loaded = try savedLayer()
            XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.type, type)
            XCTAssertEqual(loaded.type, .adjustment)
            XCTAssertNil(loaded.mask)
            XCTAssertNotNil(loaded.maskLoadingError)
        }
    }

    func testCoverTransferToDifferentKnownSourceGridRefusesBeforeCreatingAnyFileOrBinding() throws {
        layer.setNativeMaskAsset(try coverAsset())
        variant.image?.mcImage = MCImage(dictionary: ["ZWIDTH": 6, "ZHEIGHT": 4])
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertFalse(FileManager.default.fileExists(atPath: maskURL.path))
        XCTAssertNil(layer.databaseRowID)
    }

    func testDetachedCoverSnapshotCopyRetainsDescriptorButGetsFreshBindingAndCorrectIndex() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let copy = try XCTUnwrap(COVariantHistorySnapshot(variant: variant)
            .makeLayerCopies(context: nil, regeneratingIdentifiers: true).last)
        XCTAssertEqual(copy.nativeMaskAsset, original)
        XCTAssertNil(copy.maskUUID); XCTAssertNil(copy.databaseRowID); XCTAssertNil(copy.mask)
        XCTAssertEqual(copy.maskLoadingError, layer.maskLoadingError)
        variant.layers.append(copy)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(copy.nativeMaskAsset)
        XCTAssertNotEqual(installed.id, original.id)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertEqual(try pack.coverMetadata(for: original.id)?.maskIndex, 0)
        XCTAssertEqual(try pack.coverMetadata(for: installed.id)?.maskIndex, 1)
        XCTAssertEqual(installed.coverMetadata?.maskIndex, 0)
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(reopened.layers[1].nativeMaskAsset, original)
        XCTAssertEqual(reopened.layers[2].nativeMaskAsset, installed)
        XCTAssertEqual(reopened.layers[2].type, .heal)
        XCTAssertNil(reopened.layers[2].mask)
    }

    func testCoverSQLFailureAndUnsupportedPixelEditRestoreOriginalDescriptorWithoutFlattening() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        let snapshot = COVariantHistorySnapshot(variant: variant)
        layer.setMask(Array(repeating: 0.5, count: 6), width: 3, height: 2)
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: snapshot))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, original)
        XCTAssertNil(variant.layers.last?.mask)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectCover BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject cover'); END;")
        variant.layers.last?.opacity = 0.25
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: snapshot))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
    }

    // Native Save64, filled3x2 drawing with zero-arrow Cover type2.
    private func coverAsset(type: UInt32 = 2) throws -> NativeMaskAsset {
        var data = Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
            "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTEx" +
            "MTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
            "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAIA//4K////BUNvdmVyACIA////A0hkcgAi/wwCAAAA" +
            "AgAAAAAAAAD+Ff4j/kNJ/kN8//8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA" +
            "/gj+N/5FbQ=="
        )!
        // Parameterize only the proven fixed-width Cover type word; native
        // readback tests independently exercise the accepted numeric values.
        let header = try XCTUnwrap(data.range(of: Data([2, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0])))
        data.replaceSubrange((header.lowerBound + 4)..<(header.lowerBound + 8),
                             with: (0..<4).map { UInt8(truncatingIfNeeded: type >> ($0 * 8)) })
        return try NativeMaskAsset(archive: NativeMaskArchive(data: data), id: a)
    }

    func testCompoundAndCachedLumaPublishFreshBindingsAndReopenEditableDescriptors() throws {
        for compound in [false, true] {
            layer.setNativeMaskAsset(try asset(compound: compound))
            let original = try XCTUnwrap(layer.nativeMaskAsset)
            XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            let installed = try XCTUnwrap(layer.nativeMaskAsset)
            XCTAssertNotEqual(installed.id, original.id)
            XCTAssertEqual(installed.kind, original.kind)
            XCTAssertEqual(installed.raster, original.raster)
            let reopened = try savedLayer()
            XCTAssertNil(reopened.maskLoadingError)
            XCTAssertEqual(reopened.nativeMaskAsset, installed)
            XCTAssertEqual(reopened.maskUUID, installed.id.uuidString)
            XCTAssertEqual(reopened.mask, layer.mask)
            XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0].maskData, layer.mask)
            let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
            if compound {
                let graph = try XCTUnwrap(pack.compositeMask(for: installed.id))
                XCTAssertEqual(graph.components.count, 2)
                XCTAssertEqual(graph.components[1].composition.mode, .intersect)
                let luma = try XCTUnwrap(graph.components[0].archive.cachedLumaMask(for: graph.components[0].id))
                XCTAssertEqual(luma.parameters.data.suffix(3), Data([0x12, 0x34, 0x56]))
                XCTAssertEqual(luma.nameData, Data([0, 255, 17]))
                try verifyOriginal(pack: maskURL, root: installed.id, expected: installed.raster)
            } else {
                XCTAssertNotNil(try pack.cachedLumaMask(for: installed.id))
            }
        }
    }

    func testRootChildAliasAndNoOpSettingsSavesPreserveNativePackBytes() throws {
        layer.setNativeMaskAsset(try asset(compound: true, alias: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(installed.archive.compositeMask(for: installed.id))
        XCTAssertEqual(graph.components[0].id, installed.id)
        let bytes = try Data(contentsOf: maskURL)
        let before = try FileManager.default.attributesOfItem(atPath: maskURL.path)[.modificationDate] as? Date
        layer.opacity = 0.375
        layer.isVisible = false
        layer.name = "Renamed native graph"
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: maskURL.path)[.modificationDate] as? Date, before)
        XCTAssertEqual(layer.nativeMaskAsset, installed)
        let reopened = try savedLayer()
        XCTAssertEqual(reopened.nativeMaskAsset, installed)
        XCTAssertEqual(reopened.opacity, 0.375)
        XCTAssertFalse(reopened.isVisible)
        XCTAssertEqual(reopened.name, layer.name)
    }

    func testNativeGraphUsingPriorDrawingUUIDCreatesNewVersionRatherThanRejectingTypeTransition() throws {
        let graph = try asset(compound: true)
        layer.setMask(graph.raster.pixels.map { Float($0) / 255 }, width: graph.raster.width, height: graph.raster.height)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let drawingID = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        let oldPixels = try XCTUnwrap(layer.mask)
        var data = graph.data
        data.replaceSubrange(try XCTUnwrap(data.range(of: Data(graph.id.uuidString.utf8))), with: Data(drawingID.uuidString.utf8))
        let changed = try NativeMaskAsset(archive: NativeMaskArchive(data: data), id: drawingID)
        layer.setNativeMaskAsset(changed)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertNotEqual(layer.maskUUID, drawingID.uuidString)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertEqual(try pack.raster(for: drawingID).pixels, oldPixels.map { UInt8(($0 * 255).rounded()) })
        XCTAssertNotNil(try pack.compositeMask(for: XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))))
        XCTAssertEqual(try savedLayer().nativeMaskAsset, layer.nativeMaskAsset)
    }

    func testSharedVariantBindingsReuseOwnedNativeByteAndRasterStorage() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let id = try XCTUnwrap(layer.maskUUID)
        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "shared-variant", imagePK: imageID)
        try DataCoreManager.shared.execute(query: "INSERT INTO ZVARIANTLAYER (Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZENABLED,ZOPACITY) SELECT 23,Z_PK,0,'\(id)',1,100 FROM ZVARIANT WHERE ZVARIANTUUID='shared-variant';")
        let loaded = try XCTUnwrap(try images().first)
        let first = try XCTUnwrap(loaded.variants.first { $0.variantUUID == "variant" }?.layers.last?.nativeMaskAsset)
        let second = try XCTUnwrap(loaded.variants.first { $0.variantUUID == "shared-variant" }?.layers.last?.nativeMaskAsset)
        XCTAssertEqual(first, second)
        first.data.withUnsafeBytes { a in
            second.data.withUnsafeBytes { b in XCTAssertEqual(a.baseAddress, b.baseAddress) }
        }
        first.raster.pixels.withUnsafeBufferPointer { a in
            second.raster.pixels.withUnsafeBufferPointer { b in XCTAssertEqual(a.baseAddress, b.baseAddress) }
        }
    }

    func testDetachedSnapshotCopyKeepsSourceAndUsesDistinctRootAndChildBindings() throws {
        layer.setNativeMaskAsset(try asset(compound: true, alias: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let copy = try XCTUnwrap(COVariantHistorySnapshot(variant: variant)
            .makeLayerCopies(context: nil, regeneratingIdentifiers: true).last)
        XCTAssertEqual(copy.nativeMaskAsset, original)
        XCTAssertNil(copy.maskUUID)
        XCTAssertNil(copy.databaseRowID)
        variant.layers.append(copy)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let copied = try XCTUnwrap(copy.nativeMaskAsset)
        XCTAssertNotEqual(copied.id, original.id)
        XCTAssertEqual(copied.raster, original.raster)
        XCTAssertEqual(layer.nativeMaskAsset, original)
        let first = try XCTUnwrap(original.archive.compositeMask(for: original.id))
        let second = try XCTUnwrap(copied.archive.compositeMask(for: copied.id))
        XCTAssertTrue(Set(first.components.map(\.id)).isDisjoint(with: second.components.map(\.id)))
        XCTAssertEqual(first.components.map(\.composition), second.components.map(\.composition))
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(reopened.layers.count, 3)
        XCTAssertEqual(reopened.layers[1].nativeMaskAsset, original)
        XCTAssertEqual(reopened.layers[2].nativeMaskAsset, copied)
    }

    func testNativeSnapshotTransferIntoDifferentImagePackPreservesBothDocumentsAndOldTargetDrawing() throws {
        layer.setNativeMaskAsset(try asset(compound: true, alias: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let sourceBytes = try Data(contentsOf: maskURL)
        let copy = try XCTUnwrap(COVariantHistorySnapshot(variant: variant)
            .makeLayerCopies(context: nil, regeneratingIdentifiers: true).last)
        let image = directory.appendingPathComponent("other.nef")
        try Data([1]).write(to: image)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "other-image", path: image.path, fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "other-variant", imagePK: imageID)
        let target = try XCTUnwrap(try images().flatMap(\.variants).first { $0.variantUUID == "other-variant" })
        let drawing = LayerBase(uuid: "target-drawing", name: "Target drawing", context: nil)
        let samples = original.raster.pixels.map { Float(255 - $0) / 255 }
        drawing.setMask(samples, width: original.raster.width, height: original.raster.height)
        target.layers.append(drawing)
        XCTAssertTrue(try LayerStackPersistence.synchronize(target))
        let oldDrawingID = try XCTUnwrap(drawing.maskUUID.flatMap(UUID.init(uuidString:)))
        target.layers.append(copy)
        XCTAssertTrue(try LayerStackPersistence.synchronize(target))
        let copied = try XCTUnwrap(copy.nativeMaskAsset)
        XCTAssertNotEqual(copied.id, original.id)
        XCTAssertEqual(copied.raster, original.raster)
        let destinationURL = directory.appendingPathComponent("CaptureOne/Settings1674/other.nef.comask")
        let destination = try NativeMaskArchive(data: Data(contentsOf: destinationURL))
        XCTAssertEqual(try destination.raster(for: oldDrawingID).pixels, samples.map { UInt8(($0 * 255).rounded()) })
        XCTAssertEqual(try NativeMaskAsset(archive: destination, id: copied.id), copied)
        XCTAssertEqual(try Data(contentsOf: maskURL), sourceBytes)
        XCTAssertEqual(layer.nativeMaskAsset, original)
        let reopened = try XCTUnwrap(try images().flatMap(\.variants).first { $0.variantUUID == "other-variant" })
        XCTAssertEqual(reopened.layers.last?.nativeMaskAsset, copied)
        try verifyOriginal(pack: destinationURL, root: copied.id, expected: copied.raster)
    }

    func testOtherDrawingSaveRetainsNativeGraphAndOriginalCompressedCache() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let drawing = LayerBase(uuid: "drawing", name: "Separate drawing", context: nil)
        drawing.setMask(Array(repeating: Float(0.5), count: original.raster.width * original.raster.height),
                        width: original.raster.width, height: original.raster.height)
        variant.layers.append(drawing)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertEqual(try NativeMaskAsset(archive: pack, id: original.id), original)
        XCTAssertNotNil(drawing.maskUUID)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
    }

    func testSamePixelsDifferentLumaParametersRemainDistinctHistoryAndDurableUndoRedo() throws {
        layer.setNativeMaskAsset(try asset(compound: true, radius: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let changed = try asset(compound: true, radius: 12)
        XCTAssertEqual(old.raster, changed.raster)
        history.performGrouped(for: variant, actionName: "Luma Range Mask") {
            layer.setNativeMaskAsset(changed)
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        let updated = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(updated.id, old.id)
        let bytes = try Data(contentsOf: maskURL)
        history.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        history.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, updated)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, updated)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testSQLFailureRollsBackWholeNativeDescriptorAndAssetWithoutStagingResidue() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let bytes = try Data(contentsOf: maskURL)
        let previous = COVariantHistorySnapshot(variant: variant)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectNative BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject native'); END;")
        layer.setNativeMaskAsset(try asset(compound: false, radius: 17))
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: previous))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(variant.layers.last?.maskUUID, old.id.uuidString)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: maskURL.deletingLastPathComponent().path).contains { $0.hasSuffix(".stage") })
    }

    func testLegacyPixelMutationCannotSilentlyFlattenAnAttachedNativeGraph() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let bytes = try Data(contentsOf: maskURL)
        let previous = COVariantHistorySnapshot(variant: variant)
        var samples = try XCTUnwrap(layer.mask)
        samples[0] = 1 - samples[0]
        layer.setMask(samples, width: old.raster.width, height: old.raster.height)
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: previous))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testCrossResolutionNativeTransferFailsWithoutChangingSavedRoot() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let bytes = try Data(contentsOf: maskURL)
        let previous = COVariantHistorySnapshot(variant: variant)
        layer.setNativeMaskAsset(try asset(compound: true, width: 3, height: 2))
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: previous))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testPreviewAndSnapshotCopiesKeepCommittedGraphAndIgnoreUnrelatedPackHistory() throws {
        let original = try asset(compound: true)
        layer.setNativeMaskAsset(original)
        let snapshot = COVariantHistorySnapshot(variant: variant)
        let owner = UUID()
        XCTAssertTrue(layer.setMaskPreview(Array(repeating: 0, count: original.raster.pixels.count),
                                          width: original.raster.width, height: original.raster.height, owner: owner))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0].maskData, layer.mask)
        let restored = try XCTUnwrap(snapshot.makeLayerCopies(context: nil).last)
        XCTAssertNil(restored.maskPreviewOwner)
        XCTAssertEqual(restored.nativeMaskAsset, original)
        for operation in LayerMaskEditor.Operation.allCases {
            XCTAssertFalse(LayerMaskEditor.supports(operation, layer: layer, variant: variant))
        }
    }

    func testDetachedHistoryDistinguishesParameterOnlyChangeWithSameUUIDAndPixels() throws {
        variant.hasLoadedPersistedLayers = false
        let old = try asset(compound: true, radius: 3)
        let changed = try asset(compound: true, radius: 17)
        XCTAssertEqual(old.id, changed.id)
        XCTAssertEqual(old.raster, changed.raster)
        XCTAssertNotEqual(old, changed)
        layer.setNativeMaskAsset(old)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        history.performGrouped(for: variant, actionName: "Luma parameters") { layer.setNativeMaskAsset(changed) }
        history.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        history.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, changed)
    }

    func testGraphReplacementPublishesOneUndoStepAndRetainsNativeSourceVersions() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let incoming = try asset(compound: false, radius: 17)
        let imported = try old.archive.importingMask(from: incoming.archive, id: incoming.id)
        let incomingID = try XCTUnwrap(imported.idMap[incoming.id])
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try LayerNativeMaskEditor.apply(.replace(componentID: graph.components[0].id, sourceID: incomingID),
            using: imported.archive, to: layer, in: variant, actionName: "Luma Range Mask"))
        let changed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(changed.id, old.id)
        let updated = try XCTUnwrap(changed.archive.compositeMask(for: changed.id))
        XCTAssertEqual(updated.components.map(\.composition), graph.components.map(\.composition))
        XCTAssertEqual(try updated.components[0].archive.cachedLumaMask(for: updated.components[0].id)?.parameters,
                       try incoming.archive.cachedLumaMask(for: incoming.id)?.parameters)
        let bytes = try Data(contentsOf: maskURL)
        XCTAssertEqual(try NativeMaskAsset(archive: NativeMaskArchive(data: bytes), id: old.id), old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, changed)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, changed)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, changed)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testGraphAddAndRemoveCollapseToCachedLumaWithoutFlattening() throws {
        layer.setNativeMaskAsset(try asset(compound: false))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let incoming = try asset(compound: false, radius: 17)
        let imported = try old.archive.importingMask(from: incoming.archive, id: incoming.id)
        XCTAssertTrue(try LayerNativeMaskEditor.apply(.add(sourceID: XCTUnwrap(imported.idMap[incoming.id])),
            using: imported.archive, to: layer, in: variant))
        let composed = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(composed.archive.compositeMask(for: composed.id))
        XCTAssertEqual(graph.components[0].id, composed.id)
        XCTAssertTrue(try LayerNativeMaskEditor.apply(.remove(componentID: graph.components[1].id),
            using: composed.archive, to: layer, in: variant))
        let collapsed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(collapsed.kind, .luma)
        XCTAssertEqual(collapsed.raster, old.raster)
        XCTAssertEqual(try collapsed.archive.cachedLumaMask(for: collapsed.id)?.parameters,
                       try old.archive.cachedLumaMask(for: old.id)?.parameters)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, collapsed)
    }

    func testGraphCollapseToDrawingImportsSurvivorMetadataAndUndoRedoReuseExactRoots() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let survivor = graph.components[1]
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try LayerNativeMaskEditor.apply(.remove(componentID: graph.components[0].id),
            using: old.archive, to: layer, in: variant, actionName: "Remove Mask"))
        XCTAssertNil(layer.nativeMaskAsset)
        let drawingID = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        XCTAssertNotEqual(drawingID, old.id)
        let bytes = try Data(contentsOf: maskURL)
        let pack = try NativeMaskArchive(data: bytes)
        let expected = try survivor.archive.raster(for: survivor.id)
        XCTAssertEqual(try pack.raster(for: drawingID), expected)
        XCTAssertEqual(try pack.nameData(for: drawingID), survivor.nameData)
        XCTAssertEqual(try pack.compositionParameters(for: drawingID), survivor.composition)
        var ownedBytes = try pack.isolatingMask(drawingID).serialized()
        ownedBytes.replaceSubrange(try XCTUnwrap(ownedBytes.range(of: Data(drawingID.uuidString.utf8))), with: Data(old.id.uuidString.utf8))
        XCTAssertEqual(ownedBytes, try old.archive.editingGraph(for: old.id, .remove(componentID: graph.components[0].id)).serialized())
        XCTAssertEqual(try NativeMaskAsset(archive: pack, id: old.id), old)
        XCTAssertEqual(try savedLayer().maskUUID, drawingID.uuidString)
        XCTAssertNil(try savedLayer().nativeMaskAsset)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.maskUUID, drawingID.uuidString)
        XCTAssertNil(variant.layers.last?.nativeMaskAsset)
        XCTAssertEqual(try savedLayer().maskUUID, drawingID.uuidString)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testGraphCommandSQLFailureRestoresDescriptorFileAndHistory() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectGraph BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject graph'); END;")
        XCTAssertFalse(try LayerNativeMaskEditor.apply(.remove(componentID: graph.components[0].id),
            using: old.archive, to: layer, in: variant))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    func testGraphCollapseToProceduralSurvivorRetainsGeometrySeedsAndDurableHistory() throws {
        func words(_ values: [UInt32]) -> Data {
            Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
        }
        let gradients: [NativeMaskArchive.ProceduralParameters] = [
            .init(kind: .linear, data: words([Float(1).bitPattern, 0, Float(64).bitPattern,
                Float(69).bitPattern, Float(0.37).bitPattern]), randomSeed: 7),
            .init(kind: .radial, data: words([Float(32).bitPattern, Float(35).bitPattern, Float(30).bitPattern,
                0, 0, Float(25).bitPattern, Float(0.5).bitPattern, 7]), randomSeed: .max),
            .init(kind: .constant, data: words([Float(0.25).bitPattern]))
        ]
        for parameters in gradients {
            layer = try XCTUnwrap(variant.layers.last)
            let luma = try asset(compound: false)
            let primitiveID = UUID(), rootID = UUID()
            let source = try luma.archive.settingProceduralMask(.init(id: primitiveID, width: 65, height: 70,
                parameters: parameters, nameData: Data("surviving gradient".utf8)))
                .composingMask(rootID, components: [.init(sourceID: luma.id, id: UUID()), .init(sourceID: primitiveID, id: UUID())])
            layer.setNativeMaskAsset(try NativeMaskAsset(archive: source, id: rootID))
            XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            let old = try XCTUnwrap(layer.nativeMaskAsset)
            let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
            COUndoRedoManager.shared.clearHistory(for: variant)
            XCTAssertTrue(try LayerNativeMaskEditor.apply(.remove(componentID: graph.components[0].id),
                using: old.archive, to: layer, in: variant))
            XCTAssertNil(layer.nativeMaskAsset)
            XCTAssertEqual(layer.nativeProceduralParameters, parameters)
            XCTAssertEqual(layer.linearGradient != nil, parameters.kind == .linear)
            XCTAssertEqual(layer.radialGradient != nil, parameters.kind == .radial)
            XCTAssertEqual(try savedLayer().nativeProceduralParameters, parameters)
            let id = try XCTUnwrap(layer.maskUUID)
            let bytes = try Data(contentsOf: maskURL)
            COUndoRedoManager.shared.undo(for: variant)
            XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
            COUndoRedoManager.shared.redo(for: variant)
            XCTAssertEqual(variant.layers.last?.nativeProceduralParameters, parameters)
            XCTAssertEqual(try savedLayer().maskUUID, id)
            XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        }
    }

    func testPrimitiveReplacementRefusesWrongOwnersOrCoverageWithoutPublishing() throws {
        layer.setMask(Array(repeating: 0, count: 6), width: 3, height: 2)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: maskURL)
        let root = try NativeMaskArchive.drawingMasks([.init(id: UUID(),
            raster: .init(width: 3, height: 2, pixels: Array(repeating: 255, count: 6)))])
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant, nativePrimitiveReplacements: ["missing": root]))
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant, nativePrimitiveReplacements: [layer.id: root]))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testSingletonRemovalNoOpHasNoHistoryOrPackChurnAndRejectsWrongDocumentGeneration() throws {
        let luma = try asset(compound: false)
        let rootID = UUID()
        let single = try luma.archive.composingMask(rootID, components: [.init(sourceID: luma.id, id: UUID())],
            nameData: Data("{\"SelectedSubmaskIndex\":0}".utf8))
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: single, id: rootID))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let edit = NativeMaskArchive.GraphEdit.remove(componentID: graph.components[0].id)
        let bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(edit, using: old.archive, to: layer, in: variant,
            expectedDatabaseGeneration: UUID()))
        XCTAssertTrue(try LayerNativeMaskEditor.apply(edit, using: old.archive, to: layer, in: variant))
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
        XCTAssertEqual(layer.nativeMaskAsset, old)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testGraphCommandRefusesStaleReadOnlyPreviewAndDetachedPrimitiveCollapse() throws {
        variant.hasLoadedPersistedLayers = false
        let old = try asset(compound: true)
        layer.setNativeMaskAsset(old)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let edit = NativeMaskArchive.GraphEdit.remove(componentID: graph.components[0].id)
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(edit, using: old.archive, to: layer, in: variant))
        let incoming = try asset(compound: false, radius: 17)
        let imported = try old.archive.importingMask(from: incoming.archive, id: incoming.id)
        let add = NativeMaskArchive.GraphEdit.add(sourceID: try XCTUnwrap(imported.idMap[incoming.id]))
        layer.setNativeMaskAsset(try asset(compound: true, radius: 19))
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(add, using: imported.archive, to: layer, in: variant))
        layer.setNativeMaskAsset(old)
        variant.isReadOnly = true
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(add, using: imported.archive, to: layer, in: variant))
        variant.isReadOnly = false
        XCTAssertTrue(layer.setMaskPreview(old.raster.pixels.map { Float($0) / 255 },
            width: old.raster.width, height: old.raster.height, owner: UUID()))
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(add, using: imported.archive, to: layer, in: variant))
        XCTAssertEqual(layer.nativeMaskAsset, old)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    private func asset(compound: Bool, alias: Bool = false, radius: Float = 3, width: Int = 65, height: Int = 70) throws -> NativeMaskAsset {
        var parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255,
                                                       radius: radius, sensitivity: 50).data
        parameters.replaceSubrange(25..<28, with: [0x12, 0x34, 0x56])
        let raster = NativeMaskArchive.Raster(width: width, height: height,
            pixels: (0..<(width * height)).map { UInt8(truncatingIfNeeded: $0 * 37 + ($0 / width) * 19) })
        var archive = try NativeMaskArchive.cachedLumaMasks([.init(id: a, raster: raster,
            parameters: NativeLumaRangeParameters(data: parameters), nameData: Data([0, 255, 17]))])
        if !compound { return try NativeMaskAsset(archive: archive, id: a) }
        archive = try archive.settingDrawingMask(.init(id: b, raster: .init(width: width, height: height,
            pixels: raster.pixels.reversed().map { $0 }), nameData: Data("drawing".utf8)))
        archive = try archive.composingMask(root, components: [
            .init(sourceID: a, id: c), .init(sourceID: b, id: d, composition: NativeMaskCompositionParameters(mode: .intersect))
        ], nameData: Data("{\"SelectedSubmaskIndex\":0}".utf8))
        if alias {
            var bytes = archive.serialized()
            bytes.replaceSubrange(try XCTUnwrap(bytes.range(of: Data(root.uuidString.utf8))), with: Data(c.uuidString.utf8))
            archive = try NativeMaskArchive(data: bytes)
        }
        return try NativeMaskAsset(archive: archive, id: alias ? c : root)
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil)
    }

    private func savedLayer() throws -> LayerBase {
        try XCTUnwrap(try images().first?.primaryVariant?.layers.first { $0.type != .background })
    }

    private func verifyOriginal(pack: URL, root: UUID, expected: NativeMaskArchive.Raster) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_COMPOSITE_REFERENCE"] else { return }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let output = directory.appendingPathComponent("original-\(UUID()).comask")
        let gray = output.appendingPathExtension("gray8")
        let bytes = try Data(contentsOf: pack)
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = [library, "load", pack.path, output.path, gray.path, root.uuidString]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
        XCTAssertEqual(Array(try Data(contentsOf: gray)), expected.pixels)
        XCTAssertEqual(try Data(contentsOf: pack), bytes)
    }
}
