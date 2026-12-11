import DataCore
import Foundation
import ImageCore
import XCTest
@testable import AppCoreShared

/// New Clone/Heal layers own a fresh zero-arrow native Cover from creation,
/// persist it and reload their role from the Cover type.
final class NativeRepairLayerAuthoringTests: XCTestCase {
    private var directory: URL!
    private var databaseURL: URL!
    private var variant: VariantBase!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("NativeRepairAuthoring-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        databaseURL = directory.appendingPathComponent("Session.cosessiondb")
        // A real bitmap file so the image reports the full source grid.
        let image = directory.appendingPathComponent("frame.tiff")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 6,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 8 * 3, bitsPerPixel: 24))
        try XCTUnwrap(bitmap.tiffRepresentation).write(to: image)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "image", path: image.path,
                                                       fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    override func tearDownWithError() throws {
        if let variant { COUndoRedoManager.shared.clearHistory(for: variant) }
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: directory)
    }

    func testNewRepairLayerOwnsAFreshCoverAndReopensWithItsRole() throws {
        let layer = try NativeRepairLayerAuthoring.createLayer(of: .heal, in: variant)
        XCTAssertEqual(layer.type, .heal)
        XCTAssertTrue(variant.activeLayer === layer)
        XCTAssertEqual(layer.name, "Heal 1")
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(asset.coverMetadata?.type, 2)
        XCTAssertEqual(asset.coverMetadata?.arrowCount, 0)
        XCTAssertEqual(asset.raster.width, 8)
        XCTAssertEqual(asset.raster.height, 6)
        XCTAssertTrue(asset.raster.pixels.allSatisfy { $0 == 0 })
        XCTAssertEqual(layer.maskUUID, asset.id.uuidString)
        XCTAssertNil(asset.nativeRepair)
        // The empty Cover contributes no repair and suppresses nothing.
        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        XCTAssertTrue(settings.nativeRepairLayers.isEmpty)
        XCTAssertTrue(settings.localAdjustments.contains { $0.nativeRepairOwner == asset.id })

        // Undo removes the layer with its asset; redo restores both.
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertFalse(variant.layers.contains { $0 === layer })
        COUndoRedoManager.shared.redo(for: variant)
        let restored = try XCTUnwrap(variant.layers.first { $0.type == .heal })
        XCTAssertEqual(restored.nativeMaskAsset?.coverMetadata?.type, 2)
        XCTAssertEqual(restored.nativeMaskAsset?.coverMetadata?.arrowCount, 0)

        // A reload pass reads the layer role back from its persisted Cover.
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        let loaded = try XCTUnwrap(reopened.layers.first { $0.type == .heal })
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.type, 2)
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.arrowCount, 0)
        XCTAssertEqual(loaded.nativeMaskAsset?.raster, asset.raster)
        XCTAssertEqual(loaded.maskUUID, asset.id.uuidString)
    }

    func testFirstNativeStrokeOnACreatedCloneLayerCommitsThroughTheTransaction() throws {
        let layer = try NativeRepairLayerAuthoring.createLayer(of: .clone, in: variant)
        XCTAssertEqual(layer.name, "Clone 1")
        let transaction = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertTrue(try transaction.commitStroke(samples: [
            .init(x: 6, y: 3, time: 0, size: 4, hardness: 50, opacity: 1, flow: 100)
        ], seed: 7, rawType: 1, sourcePoint: .init(x: 2, y: 1), destinationPoint: .init(x: 6, y: 3)))
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(asset.coverMetadata?.arrowCount, 1)
        XCTAssertEqual(asset.coverMetadata?.arrows.first?.sourceX, 2)
        XCTAssertTrue(asset.raster.pixels.contains { $0 != 0 })
        // The settings now expose the renderable native repair.
        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        XCTAssertEqual(settings.nativeRepairLayers.count, 1)
        XCTAssertEqual(settings.nativeRepairLayers.first?.owner, asset.id)

        // The committed stroke survives a reload pass.
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        let loaded = try XCTUnwrap(reopened.layers.first { $0.type == .clone })
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.arrowCount, 1)
        XCTAssertEqual(loaded.nativeMaskAsset?.raster, asset.raster)
    }

    func testConsecutiveAutomaticHealStrokesAndSourceMoveSurviveReopenAndUndo() throws {
        let layer = try NativeRepairLayerAuthoring.createLayer(of: .heal, in: variant)
        for (x, y) in [(Int32(2), Int32(2)), (6, 4)] {
            let transaction = try NativeCoverArrowTransaction(variant: variant, layer: layer)
            XCTAssertTrue(try transaction.commitAutoStroke(samples: [
                .init(x: x, y: y, time: 0, size: 4, hardness: 50, opacity: 80, flow: 100)
            ], seed: 9, sourcePoint: .init(x: 4, y: 1), destinationPoint: .init(x: Float(x), y: Float(y))))
        }
        let painted = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(painted.coverMetadata?.arrows.map(\.options), [0x08, 0x08])
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(reopened.layers.first { $0.type == .heal }?.nativeMaskAsset?.data, painted.data)

        COUndoRedoManager.shared.clearHistory(for: variant)
        let drag = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 0)
        try drag.updateSource(.init(x: 5, y: 1))
        XCTAssertEqual(drag.previewArrows.map(\.options), [0x18, 0x0c])
        XCTAssertEqual(layer.nativeMaskAsset?.data, painted.data)
        XCTAssertTrue(try drag.commitSource())
        XCTAssertEqual(layer.nativeMaskAsset?.coverMetadata?.arrows.map(\.options), [0x18, 0x08])
        XCTAssertEqual(layer.nativeMaskAsset?.raster, painted.raster)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.first { $0.type == .heal }?.nativeMaskAsset?.data, painted.data)
        let afterUndo = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(afterUndo.layers.first { $0.type == .heal }?.nativeMaskAsset?.data, painted.data)
    }

    func testRepairLayerCreationRejectsUnsupportedTypesAndReadOnlyVariants() throws {
        XCTAssertThrowsError(try NativeRepairLayerAuthoring.createLayer(of: .adjustment, in: variant))
        let count = variant.layers.count
        variant.isReadOnly = true
        XCTAssertThrowsError(try NativeRepairLayerAuthoring.createLayer(of: .heal, in: variant))
        XCTAssertEqual(variant.layers.count, count)
        variant.isReadOnly = false
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil)
    }
}
