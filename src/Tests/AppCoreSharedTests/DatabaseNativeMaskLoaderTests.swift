import DataCore
import Foundation
import SQLite3
import XCTest
@testable import AppCoreShared

final class DatabaseNativeMaskLoaderTests: XCTestCase {
    private var root: URL!
    private var databaseURL: URL!
    private var database: OpaquePointer?
    private var reader: DatabaseReader { DatabaseReader(database: database) }
    private let seed = "11111111-1111-4111-8111-111111111111"

    // Genuine IC_MaskSave64 filled 8x8 golden; the optional native oracle also
    // tests 128x128 Delta masks through full package export and DatabaseImageLoader.
    private var filled: Data {
        Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNr" +
            "SW5mbwAiAANIZHIAIv8YAQAAAAgAAAAIAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQA" +
            "AAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTEx" +
            "MTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//CUNvbXBQYXJhbQAi////" +
            "EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAIA//4K/kJi/kNV/wNCbGsAIgD/A0hkcgAi/xAAAAAAAA" +
            "AAAAAAAAAAAAAA/hn//wNJZHgAIgD+CANkYXQAAAD+CP43/kVF")!
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DatabaseNativeMasks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Capture"), withIntermediateDirectories: true)
        databaseURL = root.appendingPathComponent("Session.cosessiondb")
        XCTAssertEqual(sqlite3_open(databaseURL.path, &database), SQLITE_OK)
        try execute(DatabaseSchema.createTablesQuery)
        try Data([0]).write(to: root.appendingPathComponent("Capture/frame.nef"))
        try execute("""
            INSERT INTO ZDOCUMENTCONTENT (Z_PK,ZDOCUMENTTYPE) VALUES (1,0);
            INSERT INTO ZPATHLOCATION (Z_PK,ZISRELATIVE,ZRELATIVEPATH) VALUES (6,1,'Capture');
            INSERT INTO ZIMAGE (Z_PK,ZIMAGEUUID,ZIMAGEFILENAME,ZIMAGELOCATION,ZSIDECARPATH)
              VALUES (11,'image','frame.nef',6,'2026/10/06/1/frame.nef');
            INSERT INTO ZVARIANT (Z_PK,ZVARIANTUUID,ZIMAGE,ZINDEX) VALUES (100,'first',11,0),(101,'second',11,1);
            INSERT INTO ZVARIANTLAYER (Z_PK,Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZEXPOSURE,ZOPACITY,ZENABLED)
              VALUES (50,23,100,0,'\(seed)',0.5,50,1),(51,23,101,0,'\(seed)',0.75,75,0);
            """)
    }

    override func tearDownWithError() throws {
        sqlite3_close(database)
        try? FileManager.default.removeItem(at: root)
    }

    func testSessionFullFilenameMaskLoadsIntoBothVariantsAndRendererSettings() throws {
        try write(filled, path: "Capture/CaptureOne/Settings1674/frame.nef.comask")
        let variants = try load().variants
        XCTAssertEqual(variants.count, 2)
        for variant in variants {
            let layer = try XCTUnwrap(variant.layers.last)
            XCTAssertEqual(layer.mask, Array(repeating: Float(1), count: 64))
            XCTAssertEqual(layer.maskSize, CGSize(width: 8, height: 8))
            XCTAssertNil(layer.maskLoadingError)
            let config = VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0]
            XCTAssertEqual(config.maskWidth, 8)
            XCTAssertEqual(config.maskHeight, 8)
            XCTAssertEqual(config.maskData, layer.mask)
            XCTAssertEqual(config.opacity, layer.opacity)
            XCTAssertEqual(config.isVisible, layer.isVisible)
        }
        XCTAssertEqual(variants[0].layers.last?.opacity, 0.5)
        XCTAssertEqual(variants[1].layers.last?.opacity, 0.75)
        XCTAssertEqual(variants[1].layers.last?.isVisible, false)
    }

    func testCatalogUsesPersistedNestedSidecarPathNotAdjacentSessionAsset() throws {
        try execute("UPDATE ZDOCUMENTCONTENT SET ZDOCUMENTTYPE=1;")
        try write(filled, path: "Adjustments/LAM/2026/10/06/1/frame.nef.comask")
        try write(Data([0, 1]), path: "Capture/CaptureOne/Settings1674/frame.nef.comask")
        for variant in try load().variants {
            XCTAssertNil(variant.layers.last?.maskLoadingError)
            XCTAssertEqual(variant.layers.last?.mask, Array(repeating: Float(1), count: 64))
        }
    }

    func testOriginalProceduralMasksLoadThroughSQLIntoBothVariantsAndRenderer() throws {
        for golden in NativeParametricDocumentFixture.goldens {
            try write(golden.archive, path: "Capture/CaptureOne/Settings1674/frame.nef.comask")
            for variant in try load().variants {
                let layer = try XCTUnwrap(variant.layers.last)
                XCTAssertNil(layer.maskLoadingError, golden.name)
                XCTAssertEqual(layer.mask, golden.samples, golden.name)
                XCTAssertEqual(layer.maskSize, CGSize(width: golden.width, height: golden.height), golden.name)
                let config = VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0]
                XCTAssertEqual(config.maskData, golden.samples, golden.name)
                XCTAssertEqual(config.maskWidth, golden.width, golden.name)
                XCTAssertEqual(config.maskHeight, golden.height, golden.name)
                XCTAssertEqual(config.opacity, layer.opacity)
                XCTAssertEqual(config.isVisible, layer.isVisible)
            }
        }
    }

    func testMissingCorruptAndWrongUUIDPacksLeaveLayersIntactWithDiagnostics() throws {
        for data in [nil, Data([0, 1]), filled] as [Data?] {
            if let data { try write(data, path: "Capture/CaptureOne/Settings1674/frame.nef.comask") }
            if data == filled { try execute("UPDATE ZVARIANTLAYER SET ZMASKUUID='AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA';") }
            let layer = try XCTUnwrap(try load().primaryVariant?.layers.last)
            XCTAssertNil(layer.mask)
            XCTAssertNil(layer.maskSize)
            XCTAssertNotNil(layer.maskLoadingError)
            XCTAssertTrue(layer.isVisible)
            XCTAssertEqual(layer.opacity, 0.5)
            XCTAssertEqual(layer.mcLayer?.objectForKey("ZEXPOSURE") as? Double, 0.5)
        }
    }

    func testSessionDoesNotGuessStemUUIDOrOlderFolderAssetNames() throws {
        for path in ["Capture/CaptureOne/Settings1674/frame.comask",
                     "Capture/CaptureOne/Settings1674/\(seed).comask",
                     "Capture/CaptureOne/Settings162/frame.nef.comask"] {
            try write(filled, path: path)
        }
        let layer = try XCTUnwrap(try load().primaryVariant?.layers.last)
        XCTAssertNil(layer.mask)
        XCTAssertNotNil(layer.maskLoadingError)
    }

    func testInvalidIdentityAndUnsafeCatalogPathDoNotReadAlternativeAssets() throws {
        try write(filled, path: "Capture/CaptureOne/Settings1674/frame.nef.comask")
        try execute("UPDATE ZVARIANTLAYER SET ZMASKUUID='not-a-uuid';")
        var layer = try XCTUnwrap(try load().primaryVariant?.layers.last)
        XCTAssertTrue(layer.maskLoadingError?.contains("Invalid native mask UUID") == true)
        try execute("UPDATE ZVARIANTLAYER SET ZMASKUUID='\(seed)'; UPDATE ZDOCUMENTCONTENT SET ZDOCUMENTTYPE=1; UPDATE ZIMAGE SET ZSIDECARPATH='../frame.nef';")
        layer = try XCTUnwrap(try load().primaryVariant?.layers.last)
        XCTAssertNil(layer.mask)
        XCTAssertNotNil(layer.maskLoadingError)
    }

    func testPaintingOrClearingMissingMaskRemovesStaleLoadingDiagnostic() throws {
        let layer = try XCTUnwrap(try load().primaryVariant?.layers.last)
        XCTAssertNotNil(layer.maskLoadingError)
        layer.setMask([0, 1], width: 2, height: 1)
        XCTAssertNil(layer.maskLoadingError)
        layer.setMask(nil, width: 0, height: 0)
        layer.maskLoadingError = "missing"
        layer.maskUUID = nil
        XCTAssertNil(layer.maskLoadingError)
    }

    private func load() throws -> ImageBase {
        try XCTUnwrap(DatabaseImageLoader.loadImages(reader: reader, databaseURL: databaseURL, context: nil).first)
    }

    private func write(_ data: Data, path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "TestSQL", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))])
        }
    }
}
