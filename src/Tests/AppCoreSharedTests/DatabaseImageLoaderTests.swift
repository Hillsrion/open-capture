import DataCore
import SQLite3
import XCTest
@testable import AppCoreShared

final class DatabaseImageLoaderTests: XCTestCase {
    func testHydratesPersistedImageVariantAndPathLocation() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("image-loader-\(UUID().uuidString)", isDirectory: true)
        let capture = root.appendingPathComponent("Capture", isDirectory: true)
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        let databaseURL = root.appendingPathComponent("Session.cosessiondb")
        let imageURL = capture.appendingPathComponent("frame.CR3")
        try Data().write(to: imageURL)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageUUID = UUID().uuidString
        let variantUUID = UUID().uuidString
        let imagePK = try writer.registerImportedImage(
            uuid: imageUUID, path: imageURL.path, fileName: imageURL.lastPathComponent,
            copyIntoCatalog: false,
            imageProperties: ["ZMULTISHOT_SEQUENCEID": "FS-1", "ZMULTISHOT_TYPE": 6,
                              "ZMULTISHOT_COUNT": 1, "ZMULTISHOT_TOTAL": 2]
        )
        try writer.createVariant(uuid: variantUUID, imagePK: imagePK)
        try writer.applyStyleAdjustments(variantUUID: variantUUID, adjustments: ["ZEXPOSURE": 1.25])
        try DataCoreManager.shared.execute(query: """
            INSERT OR REPLACE INTO ZPATHLOCATION (Z_PK, ZRELATIVEPATH, ZISRELATIVE) VALUES (1, 'Capture', 1);
            UPDATE ZIMAGE SET ZSIDECARPATH = NULL, ZIMAGELOCATION = 1 WHERE Z_PK = \(imagePK);
            INSERT INTO ZVARIANTLAYER (ZVARIANT, ZINDEX, ZNAME, ZMASKUUID, ZOPACITY, ZENABLED, ZEXPOSURE)
            SELECT Z_PK, 0, 'Dodge', 'mask-test', 64.0, 1, 0.2
            FROM ZVARIANT WHERE ZVARIANTUUID = '\(variantUUID)';
            """)

        let loaded = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil
        )
        let image = try XCTUnwrap(loaded.first)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(image.imageUUID, imageUUID)
        XCTAssertEqual(image.path, imageURL.path)
        XCTAssertFalse(image.isMissing)
        XCTAssertEqual(image.mcImage?.objectForKey("ZMULTISHOT_SEQUENCEID") as? String, "FS-1")
        let variant = try XCTUnwrap(image.primaryVariant)
        XCTAssertEqual(variant.variantUUID, variantUUID)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 1.25)
        XCTAssertGreaterThan(variant.defaultLayerRowID, 0)
        XCTAssertEqual(variant.layers.count, 2)
        let local = variant.layers[1]
        XCTAssertEqual(local.name, "Dodge")
        XCTAssertEqual(local.maskUUID, "mask-test")
        XCTAssertEqual(local.opacity, 0.64, accuracy: 0.001)
        XCTAssertTrue(local.isVisible)
        XCTAssertEqual(local.mcLayer?.objectForKey("ZEXPOSURE") as? Double, 0.2)
        XCTAssertEqual(variant.mcVariant?.layers.count, 2)
        variant.hasLoadedPersistedLayers = false
        XCTAssertFalse(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantLayerRows().count, 4)
        variant.hasLoadedPersistedLayers = true

        local.name = "Burn"
        local.opacity = 0.35
        local.isVisible = false
        variant.isModified = true
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        var reopened = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil
        )
        XCTAssertEqual(reopened[0].primaryVariant?.layers[1].name, "Burn")
        XCTAssertEqual(reopened[0].primaryVariant?.layers[1].opacity ?? -1, 0.35, accuracy: 0.001)
        XCTAssertEqual(reopened[0].primaryVariant?.layers[1].isVisible, false)
        XCTAssertEqual(reopened[0].primaryVariant?.layers[1].maskUUID, "mask-test")

        let second = LayerBase(uuid: "new-local", name: "New adjustment", context: nil)
        variant.layers.append(second)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertNotNil(second.databaseRowID)
        variant.layers.remove(at: 1)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        reopened = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil
        )
        XCTAssertEqual(reopened[0].primaryVariant?.layers.map(\.name), ["Background", "New adjustment"])
        let layerRows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        XCTAssertEqual(layerRows.count, 4)
        XCTAssertEqual(Set(layerRows.compactMap { $0["Z_ENT"] as? Int }), [17, 18, 20, 23])

        let undo = COUndoRedoManager.shared
        undo.clearHistory(for: variant)
        undo.performGrouped(for: variant, actionName: "Add Layer") {
            variant.layers.append(LayerBase(uuid: "undo-local", name: "Undo layer", context: nil))
            variant.isModified = true
            do {
                XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            } catch {
                XCTFail("Layer persistence failed: \(error)")
            }
        }
        XCTAssertEqual(try reloadedLayerNames(at: databaseURL), ["Background", "New adjustment", "Undo layer"])
        undo.undo(for: variant)
        XCTAssertEqual(try reloadedLayerNames(at: databaseURL), ["Background", "New adjustment"])
        undo.redo(for: variant)
        XCTAssertEqual(try reloadedLayerNames(at: databaseURL), ["Background", "New adjustment", "Undo layer"])
        undo.clearHistory(for: variant)
    }

    func testReadsOriginalSessionDatabaseWithoutReconstructedFolderColumns() throws {
        let fixture = originalSessionFixture
        var database: OpaquePointer?
        guard sqlite3_open_v2(fixture.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let database else {
            XCTFail("Original Capture One session fixture is unavailable")
            return
        }
        defer { sqlite3_close(database) }
        let reader = DatabaseReader(database: database)
        let info = try reader.fetchSessionInfo()
        XCTAssertEqual(info["ZDOCUMENTUUID"] as? String, "4397CD33-AC37-4D3E-9DEB-8FBEDAFFA0CE")
        XCTAssertEqual(info["ZDOCUMENTTYPE"] as? Int, 0)
        XCTAssertEqual(info["ZCAPTUREFOLDER"] as? String, "Capture")
        XCTAssertEqual(info["ZSELECTSFOLDER"] as? String, "Selects")

        let images = try DatabaseImageLoader.loadImages(reader: reader, databaseURL: fixture, context: nil)
        XCTAssertEqual(images.count, 92)
        let image = try XCTUnwrap(images.first { $0.imageUUID == "52C7F3E4-708D-4CCE-A292-B69082C93F89" })
        XCTAssertEqual(image.imageFileName, "0D2A4500.CR3")
        XCTAssertEqual(image.path, fixture.deletingLastPathComponent()
            .appendingPathComponent("Selects/0D2A4500.CR3").path)
        XCTAssertNotNil(image.primaryVariant)
        XCTAssertTrue(image.isMissing)
        XCTAssertEqual(try XCTUnwrap(image.captureDate).timeIntervalSince1970, 1_748_375_480.87, accuracy: 0.01)
        let localVariants = images.flatMap(\.variants).filter { $0.layers.count > 1 }
        XCTAssertEqual(localVariants.count, 4)
        let dodge = try XCTUnwrap(localVariants.first { $0.variantUUID == "AAB51AA6-B408-4129-B11C-720FB3DE2C87" })
        XCTAssertEqual(dodge.layers.count, 2)
        XCTAssertEqual(dodge.layers[1].name, "Dodge (brighten) 1")
        XCTAssertEqual(dodge.layers[1].maskUUID, "84DBA332-03B1-4A76-BE08-5BD2DAF5E5D4")
        XCTAssertEqual(dodge.layers[1].opacity, 1)
        XCTAssertNil(dodge.layers[1].mask)
    }

    func testUpdatesLocalLayerInOriginalSessionSchema() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("original-layer-edit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        let databaseURL = root.appendingPathComponent("Sarah.cosessiondb")
        try FileManager.default.copyItem(at: originalSessionFixture, to: databaseURL)
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let images = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil
        )
        let variant = try XCTUnwrap(images.flatMap(\.variants).first {
            $0.variantUUID == "AAB51AA6-B408-4129-B11C-720FB3DE2C87"
        })
        variant.layers[1].opacity = 0.42
        variant.layers[1].isVisible = false
        variant.isModified = true
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))

        let reloaded = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil
        )
        let saved = try XCTUnwrap(reloaded.flatMap(\.variants).first {
            $0.variantUUID == variant.variantUUID
        })
        XCTAssertEqual(saved.layers[1].opacity, 0.42, accuracy: 0.001)
        XCTAssertFalse(saved.layers[1].isVisible)
        XCTAssertEqual(saved.layers[1].maskUUID, "84DBA332-03B1-4A76-BE08-5BD2DAF5E5D4")
        XCTAssertEqual(saved.layers.count, 2)
    }

    private var originalSessionFixture: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
    }

    private func reloadedLayerNames(at databaseURL: URL) throws -> [String] {
        let images = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil
        )
        return try XCTUnwrap(images.first?.primaryVariant).layers.map(\.name)
    }
}
