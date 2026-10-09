import DataCore
import Foundation
import ImageCore
import XCTest
@testable import AppCoreShared

final class LayerMaskPersistenceTests: XCTestCase {
    private var root: URL!
    private var databaseURL: URL!
    private var variant: VariantBase!
    private var layer: LayerBase!
    private var file: URL { root.appendingPathComponent("CaptureOne/Settings1674/frame.nef.comask") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("LayerMaskPersistence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        databaseURL = root.appendingPathComponent("Session.cosessiondb")
        let image = root.appendingPathComponent("frame.nef")
        try Data([0]).write(to: image)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "image", path: image.path, fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = LayerBase(uuid: "painted", name: "Drawing", context: nil)
        layer.setMask(Array(repeating: 0, count: 64), width: 8, height: 8)
        variant.layers.append(layer)
        variant.isModified = true
    }

    override func tearDownWithError() throws {
        if let variant { COUndoRedoManager.shared.clearHistory(for: variant) }
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testFirstDrawingCreatesNativeAssetBeforePersistingUUIDAndReopensQuantizedPixels() throws {
        layer.setMask((0..<64).map { Float($0) / 63 }, width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let id = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        let archive = try NativeMaskArchive(data: Data(contentsOf: file))
        XCTAssertEqual(archive.masks.map(\.id), [id])
        let reopened = try savedLayer()
        XCTAssertNil(reopened.maskLoadingError)
        XCTAssertEqual(reopened.maskUUID, id.uuidString)
        XCTAssertEqual(reopened.maskSize, CGSize(width: 8, height: 8))
        XCTAssertEqual(reopened.mask, layer.mask)
        XCTAssertEqual(try archive.raster(for: id).pixels, layer.mask!.map { UInt8(($0 * 255).rounded()) })
    }

    func testCatalogDrawingsUseNestedPersistedSidecarLayout() throws {
        try DataCoreManager.shared.execute(query: "UPDATE ZDOCUMENTCONTENT SET ZDOCUMENTTYPE=1; UPDATE ZIMAGE SET ZSIDECARPATH='2026/10/06/1/frame.nef';")
        DataCoreManager.shared.documentType = 1
        layer.setMask(Array(repeating: 0.5, count: 64), width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let catalogFile = root.appendingPathComponent("Adjustments/LAM/2026/10/06/1/frame.nef.comask")
        XCTAssertTrue(FileManager.default.fileExists(atPath: catalogFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try savedLayer().mask, Array(repeating: Float(128) / 255, count: 64))
    }

    func testChangedPixelsCreateNewRootButOldUUIDKeepsOldPixelsForUndo() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let oldID = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let newID = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        XCTAssertNotEqual(oldID, newID)
        let archive = try NativeMaskArchive(data: Data(contentsOf: file))
        XCTAssertEqual(try archive.raster(for: oldID).pixels, Array(repeating: 0, count: 64))
        XCTAssertEqual(try archive.raster(for: newID).pixels, Array(repeating: 255, count: 64))
        XCTAssertEqual(try savedLayer().maskUUID, newID.uuidString)
    }

    func testOpacityOnlySaveDoesNotTouchPackBytesOrAppendVersions() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let before = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        layer.opacity = 0.4
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, before)
        XCTAssertEqual(try savedLayer().opacity, 0.4)
    }

    func testProceduralSourceSurvivesOpacityPaintingOtherVariantAndDurableUndoRedo() throws {
        let golden = NativeParametricDocumentFixture.goldens[0]
        let sourceID = NativeParametricDocumentFixture.id
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try golden.archive.write(to: file)
        layer.setMask(golden.samples, width: golden.width, height: golden.height)
        layer.maskUUID = sourceID
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        layer.opacity = 0.4
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), golden.archive)
        XCTAssertEqual(try savedLayer().mask, golden.samples)

        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "other", imagePK: imageID)
        try DataCoreManager.shared.execute(query: "INSERT INTO ZVARIANTLAYER (Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZENABLED,ZOPACITY) SELECT 23,Z_PK,0,'\(sourceID)',1,100 FROM ZVARIANT WHERE ZVARIANTUUID='other';")
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        var changed = golden.samples
        changed[0] = 1 - changed[0]
        history.performGrouped(for: variant, actionName: "Paint Procedural Mask") {
            layer.setMask(changed, width: golden.width, height: golden.height)
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        let newID = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(newID, sourceID)
        let bytes = try Data(contentsOf: file)
        let archive = try NativeMaskArchive(data: bytes)
        XCTAssertEqual(try archive.raster(for: UUID(uuidString: sourceID)!).pixels, golden.pixels)
        let other = try XCTUnwrap(try images().first?.variants.first { $0.variantUUID == "other" })
        XCTAssertEqual(other.layers.last?.mask, golden.samples)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().maskUUID, sourceID)
        XCTAssertEqual(try savedLayer().mask, golden.samples)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().maskUUID, newID)
        XCTAssertEqual(try savedLayer().mask, changed)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testSQLFailureRestoresOldAssetUUIDRowsAndLeavesNoStagingFile() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        try rejectWrites()
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantLayerRows()).isEqual(to: rows))
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 64))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).contains { $0.hasSuffix(".stage") })
    }

    func testFailedFirstSaveDoesNotPublishAnAssetOrAssignModelDatabaseIdentity() throws {
        try rejectWrites()
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(layer.maskUUID)
        XCTAssertNil(layer.databaseRowID)
        XCTAssertEqual(try images().first?.primaryVariant?.layers.count, 1)
    }

    func testUndoAndRedoRestoreDurablePixelsWithoutOverwritingOldRootVersions() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let oldID = layer.maskUUID
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        history.performGrouped(for: variant, actionName: "Paint") {
            layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        let newID = layer.maskUUID
        let bytes = try Data(contentsOf: file)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().maskUUID, oldID)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 64))
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().maskUUID, newID)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 1, count: 64))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testExistingTransactionReadOnlySourceAndCorruptPackRejectWithoutWrites() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        try DataCoreManager.shared.execute(query: "BEGIN IMMEDIATE;")
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        try DataCoreManager.shared.execute(query: "ROLLBACK;")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try Data([0, 1]).write(to: file)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), Data([0, 1]))
        XCTAssertEqual(layer.maskUUID, id)
    }

    func testOtherVariantSharingSourceUUIDKeepsItsPixelsAfterPainting() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let originalID = try XCTUnwrap(layer.maskUUID)
        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "other", imagePK: imageID)
        try DataCoreManager.shared.execute(query: "INSERT INTO ZVARIANTLAYER (Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZENABLED,ZOPACITY) SELECT 23,Z_PK,0,'\(originalID)',1,100 FROM ZVARIANT WHERE ZVARIANTUUID='other';")
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let other = try XCTUnwrap(try images().first?.variants.first { $0.variantUUID == "other" })
        XCTAssertEqual(other.layers.last?.maskUUID, originalID)
        XCTAssertEqual(other.layers.last?.mask, Array(repeating: 0, count: 64))
        XCTAssertNil(other.layers.last?.maskLoadingError)
    }

    func testNonfiniteAndDifferingResolutionDoNotCreateAnUnprovenPack() throws {
        layer.setMask(Array(repeating: Float.nan, count: 64), width: 8, height: 8)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        layer.setMask(Array(repeating: 0, count: 64), width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: file)
        layer.setMask(Array(repeating: 0, count: 63), width: 9, height: 7)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testOriginalEngineLoadsPublishedDrawingUsingPersistedSQLUUIDWhenConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CAPTURE_NATIVE_MASK_REFERENCE"] != nil || env["CAPTURE_NATIVE_IMAGECORE"] != nil else {
            throw XCTSkip("Optional original-engine oracle is not configured")
        }
        let oracle = try XCTUnwrap(env["CAPTURE_NATIVE_MASK_REFERENCE"])
        let framework = try XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"])
        let pixels: [Float] = (0..<128).flatMap { y in (0..<128).map { x in
            Float(UInt8(truncatingIfNeeded: x * 17 + y * 29 + (x / 16) * 23 + (y / 16) * 37)) / 255
        } }
        layer.setMask(pixels, width: 128, height: 128)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let saved = try savedLayer()
        XCTAssertEqual(saved.mask, pixels)
        let uuid = try XCTUnwrap(saved.maskUUID)
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: oracle)
        process.arguments = [framework, "check-pattern", file.path, uuid]
        process.standardOutput = output; process.standardError = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .exit)
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: bytes, as: UTF8.self))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("frame.nef")), Data([0]))
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil)
    }
    private func savedLayer() throws -> LayerBase {
        try XCTUnwrap(try images().first?.primaryVariant?.layers.last)
    }
    private func rejectWrites() throws {
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER reject_mask_write BEFORE UPDATE OF ZISMODIFIED ON ZVARIANT BEGIN SELECT RAISE(ABORT,'injected mask SQL failure'); END;")
    }
}
