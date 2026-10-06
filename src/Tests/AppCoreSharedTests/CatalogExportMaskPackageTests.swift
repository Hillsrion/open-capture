import AppCoreShared
import DataCore
import Foundation
import ImageCore
import SQLite3
import XCTest

final class CatalogExportMaskPackageTests: XCTestCase {
    private let sourceID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let sourceSubmaskID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private var root: URL!
    private var source: OpaquePointer?
    private var sourceURL: URL { root.appendingPathComponent("Source.cosessiondb") }
    private var originalURL: URL { root.appendingPathComponent("Capture/frame.nef") }
    private var maskURL: URL { root.appendingPathComponent("Capture/CaptureOne/Settings1674/frame.nef.comask") }
    private var target: URL { root.appendingPathComponent("Export.cocatalog") }

    // Original-engine-generated XCon container golden, shared with codec tests.
    // It proves framing, UUID slots and a compound constant-fill subtree, NOT RAW
    // visual/raster equivalence or the original application's whole import pipeline.
    private var maskBytes: Data {
        Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr/" +
            "/whNYXNrSW5mbwAiAANIZHIAIv8YAQAAAAgAAAAIAAAAAQAAAAAAAAAAAAAA/iH//wlNYXNr" +
            "SW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQx" +
            "MTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIi97Im5hbWUiOiIxMTExMTExMS0x" +
            "MTExLTQxMTEtODExMS0xMTExMTExMTExMTEiff44/kF2CE1hc2tUeXBlACIE/wAAAP4R" +
            "//8JQ29tcFBhcmFtACL///8QAAAAAAAAAAAAAAAAAAAAAP4h//8NQ29tcG9zaXRlTWFzawAi" +
            "////BAEAAAAJTWFza0luZGV4ACL///8EAAAAAAhVc2VySW5mbwAiAARJbmZvACIkMjIyMjIy" +
            "MjItMjIyMi00MjIyLTgyMjItMjIyMjIyMjIyMjIy/i3//wROYW1lACIveyJuYW1lIjoiMTEx" +
            "MTExMTEtMTExMS00MTExLTgxMTEtMTExMTExMTExMTExIn3+OP5BdghNYXNrVHlwZQAi" +
            "BAIAAAD+Ef//CUNvbXBQYXJhbQAi////EAAAAAAAAAAAAAAAAAAAAAD+If//DENvbnN0YW50" +
            "RmlsbAAiBAAAgD/+Ff5DW/5Ddv5Gff5HcP//BkZ1dHVyZYAi/0JIMTExMTExMTEtMTEx" +
            "MS00MTExLTgxMTEtMTExMTExMTExMTExAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBka" +
            "GxwdHh8gISIjJCUmJygpKissLS4vMDEyMzQ1Njc4OTo7PD0+P0BBQkNERUZHSElKS0xN" +
            "Tk9QUVJTVFVWV1hZWltcXV5fYGFiYwRJbmZvACIkMTExMTExMTEtMTExMS00MTExLTgx" +
            "MTEtMTExMTExMTExMTEx/i3+Q0P+S24="
        )!
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CatalogNativeMasks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: maskURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0, 1, 255]).write(to: originalURL)
        try maskBytes.write(to: maskURL)
        XCTAssertEqual(sqlite3_open(sourceURL.path, &source), SQLITE_OK)
        try execute(DatabaseSchema.createTablesQuery)
        try execute("""
            INSERT INTO ZDOCUMENTCONTENT (Z_PK,ZDOCUMENTTYPE,ZDOCUMENTUUID) VALUES (1,0,'source');
            INSERT INTO ZCOLLECTION (Z_PK,Z_ENT,ZUUID,ZNAME) VALUES (7,2,'album','Album');
            INSERT INTO ZPATHLOCATION (Z_PK,Z_ENT,ZISRELATIVE,ZRELATIVEPATH) VALUES (6,38,1,'Capture');
            INSERT INTO ZIMAGE (Z_PK,Z_ENT,ZIMAGEUUID,ZIMAGEFILENAME,ZIMAGELOCATION,ZISINSIDECATALOG) VALUES (11,12,'image','frame.nef',6,0);
            INSERT INTO ZVARIANT (Z_PK,Z_ENT,ZVARIANTUUID,ZIMAGE,ZINDEX) VALUES (100,15,'first',11,0),(101,15,'second',11,1);
            INSERT INTO ZVARIANTLAYER (Z_PK,Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZEXPOSURE)
              VALUES (50,23,100,1,'\(sourceID.uuidString)',0.5),(51,23,100,2,'\(sourceID.uuidString)',0.75),
              (52,23,101,1,'\(sourceID.uuidString)',1.25);
            INSERT INTO ZIMAGEINCOLLECTION (Z_PK,Z_ENT,ZCOLLECTION,ZIMAGE) VALUES (1,47,7,11);
            CREATE TABLE ZRETOUCHINGLAYER (Z_PK INTEGER PRIMARY KEY,ZVARIANT INTEGER,ZFACE TEXT,ZBLEMISHREMOVALMASKUUID TEXT,ZOPACITY FLOAT);
            INSERT INTO ZRETOUCHINGLAYER VALUES (70,100,'face','\(sourceID.uuidString)',0.4);
            """)
    }

    override func tearDownWithError() throws {
        sqlite3_close(source)
        try? FileManager.default.removeItem(at: root)
    }

    func testDefaultPackageClonesEachSharedLocalMaskAndKeepsRetouchMaskForManagedAndReferencedImages() throws {
        let before = try Data(contentsOf: sourceURL)
        for copy in [true, false] {
            let result = try export(copy: copy)
            XCTAssertEqual(Set(result.transfer.maskUUIDs.keys), [50, 51, 52])
            XCTAssertEqual(Set(result.transfer.maskUUIDs.values).count, 3)
            XCTAssertFalse(result.transfer.maskUUIDs.values.contains(sourceID))
            let database = try open(result.databaseURL)
            let reader = DatabaseReader(database: database)
            let image = try XCTUnwrap(try reader.fetchImageRows().first)
            let sidecar = try XCTUnwrap(image["ZSIDECARPATH"] as? String)
            let archive = try NativeMaskArchive(data: Data(contentsOf: target.appendingPathComponent("Adjustments/LAM/\(sidecar).comask")))
            let layerRows = try reader.fetchVariantLayerRows()
            for (oldRow, id) in result.transfer.maskUUIDs {
                let layer = try XCTUnwrap(layerRows.first { ($0["Z_PK"] as? Int) == result.transfer.layerIDs[oldRow] })
                XCTAssertEqual(layer["ZMASKUUID"] as? String, id.uuidString)
                XCTAssertTrue(archive.masks.contains { $0.id == id })
            }
            XCTAssertEqual(archive.masks.count, 4)
            XCTAssertEqual(Set(archive.masks.map(\.id)), Set(result.transfer.maskUUIDs.values).union([sourceID]))
            let retained = try XCTUnwrap(archive.masks.first { $0.id == sourceID })
            XCTAssertEqual(retained.submasks.map(\.id), [sourceSubmaskID])
            let clonedSubIDs = archive.masks.filter { $0.id != sourceID }.flatMap { $0.submasks.map(\.id) }
            XCTAssertEqual(Set(clonedSubIDs).count, 3)
            XCTAssertFalse(clonedSubIDs.contains(sourceSubmaskID))
            XCTAssertEqual(try scalar(database, "SELECT ZBLEMISHREMOVALMASKUUID FROM ZRETOUCHINGLAYER;"), sourceID.uuidString)
            XCTAssertEqual(try scalar(database, "SELECT ZOPACITY FROM ZRETOUCHINGLAYER;"), "0.4")
            XCTAssertNil(try scalar(database, "PRAGMA foreign_key_check;"))
            sqlite3_close(database)
            XCTAssertEqual(try Data(contentsOf: sourceURL), before)
            XCTAssertEqual(try Data(contentsOf: maskURL), maskBytes)
            XCTAssertEqual(try Data(contentsOf: originalURL), Data([0, 1, 255]))
            try FileManager.default.removeItem(at: target)
        }
    }

    func testRepeatedExportsGenerateDisjointPerLayerDestinationMaskIdentities() throws {
        let first = try export()
        let firstIDs = Set(first.transfer.maskUUIDs.values)
        try FileManager.default.removeItem(at: target)
        let second = try export()
        XCTAssertTrue(firstIDs.isDisjoint(with: second.transfer.maskUUIDs.values))
        XCTAssertEqual(try Data(contentsOf: maskURL), maskBytes)
    }

    /// Genuine native save -> package copy/clone -> reopened SQL -> native load.
    /// Native engine use is opt-in; production remains independent of ImageCore.
    /// TODO(original parity): repeat with compound/face-effect masks and regenerated composites.
    func testNativeEngineReloadsPublishedPackageMasksUsingReopenedSQLUUIDsWhenConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CAPTURE_NATIVE_MASK_REFERENCE"] != nil || env["CAPTURE_NATIVE_IMAGECORE"] != nil else {
            throw XCTSkip("Optional original-engine oracle is not configured")
        }
        let oracle = try XCTUnwrap(env["CAPTURE_NATIVE_MASK_REFERENCE"])
        let framework = try XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"])
        let sourceDatabase = try Data(contentsOf: sourceURL)
        for mode in ["empty", "filled", "pattern", "edge"] {
            // Only disposable test files are regenerated; no fixture/database is altered.
            try FileManager.default.removeItem(at: maskURL)
            try runOracle(oracle, arguments: [framework, "generate-\(mode)", maskURL.path])
            let nativeSource = try Data(contentsOf: maskURL)
            for copy in [true, false] {
                let result = try export(copy: copy)
                let database = try open(result.databaseURL)
                let sidecar: String
                var expectedIDs: [String] = []
                do {
                    defer { sqlite3_close(database) }
                    sidecar = try XCTUnwrap(try scalar(database, "SELECT ZSIDECARPATH FROM ZIMAGE;"))
                    for sourceRow in [50, 51, 52] {
                        let newRow = try XCTUnwrap(result.transfer.layerIDs[sourceRow])
                        let persisted = try XCTUnwrap(try scalar(database, "SELECT ZMASKUUID FROM ZVARIANTLAYER WHERE Z_PK=\(newRow);"))
                        XCTAssertEqual(persisted, result.transfer.maskUUIDs[sourceRow]?.uuidString)
                        XCTAssertNotEqual(persisted, sourceID.uuidString)
                        expectedIDs.append(persisted)
                    }
                    let retouch = try XCTUnwrap(try scalar(database, "SELECT ZBLEMISHREMOVALMASKUUID FROM ZRETOUCHINGLAYER;"))
                    XCTAssertEqual(retouch, sourceID.uuidString)
                    expectedIDs.append(retouch)
                    let images = try DatabaseImageLoader.loadImages(
                        reader: DatabaseReader(database: database), databaseURL: result.databaseURL, context: nil
                    )
                    let locals = images.flatMap(\.variants).flatMap(\.layers).filter { $0.maskUUID != nil }
                    XCTAssertEqual(locals.count, 3)
                    let width = mode == "edge" ? 65 : (mode == "pattern" ? 128 : 8)
                    let height = mode == "edge" ? 70 : width
                    let expectedPixels = (0..<height).flatMap { y in
                        (0..<width).map { x -> Float in
                            let value: UInt8 = mode == "pattern" || mode == "edge"
                                ? UInt8(truncatingIfNeeded: x * 17 + y * 29 + (x / 16) * 23 + (y / 16) * 37)
                                : (mode == "filled" ? 255 : 0)
                            return Float(value) / 255
                        }
                    }
                    for local in locals {
                        XCTAssertNil(local.maskLoadingError)
                        XCTAssertEqual(local.maskWidth, width)
                        XCTAssertEqual(local.maskHeight, height)
                        XCTAssertEqual(local.mask, expectedPixels)
                    }
                }
                let file = target.appendingPathComponent("Adjustments/LAM/\(sidecar).comask")
                try runOracle(oracle, arguments: [framework, "check-\(mode)", file.path] + expectedIDs)
                XCTAssertEqual(try Data(contentsOf: maskURL), nativeSource)
                XCTAssertEqual(try Data(contentsOf: sourceURL), sourceDatabase)
                try FileManager.default.removeItem(at: target)
            }
        }
    }

    func testMissingReferencedMaskAbortsRatherThanSilentlyPreservingOrInventingAMask() throws {
        let missing = UUID()
        try execute("UPDATE ZVARIANTLAYER SET ZMASKUUID='\(missing.uuidString)' WHERE Z_PK=50;")
        XCTAssertThrowsError(try export()) { error in
            XCTAssertEqual(error as? NativeMaskArchive.ArchiveError, .maskNotFound(missing))
        }
        try assertUnpublished()
        XCTAssertEqual(try Data(contentsOf: maskURL), maskBytes)
    }

    func testUnsupportedOrTruncatedArchiveNeverFallsBackToOpaqueCopy() throws {
        for data in [Data([0, 255, 7]), maskBytes.prefix(maskBytes.count - 1)] {
            try data.write(to: maskURL)
            XCTAssertThrowsError(try export())
            try assertUnpublished()
            XCTAssertEqual(try Data(contentsOf: maskURL), data)
        }
    }

    func testExplicitDiagnosticOpaquePolicyIsDistinctFromNativeDefault() throws {
        let result = try export(policy: .preserveOpaque)
        XCTAssertTrue(result.transfer.maskUUIDs.isEmpty)
        let database = try open(result.databaseURL)
        let sidecar = try XCTUnwrap(try DatabaseReader(database: database).fetchImageRows().first?["ZSIDECARPATH"] as? String)
        sqlite3_close(database)
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/LAM/\(sidecar).comask")), maskBytes)
    }

    func testReadOnlySourceMaskPermissionsDoNotPreventPrivateCloneWriting() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: maskURL.path)
        let result = try export()
        XCTAssertEqual(result.transfer.maskUUIDs.count, 3)
        XCTAssertEqual(try Data(contentsOf: maskURL), maskBytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: maskURL.path)[.posixPermissions] as? Int, 0o444)
    }

    func testCancellationAfterClonedFileCopyLeavesNoVisibleCatalogAndSourceUnchanged() throws {
        var cancelled = false
        XCTAssertThrowsError(try export(cancelled: { cancelled }, progress: { done, total in
            if done == total { cancelled = true }
        })) { XCTAssertTrue($0 is CancellationError) }
        try assertUnpublished()
        XCTAssertEqual(try Data(contentsOf: maskURL), maskBytes)
    }

    private func export(copy: Bool = true, policy: CatalogExportPackage.MaskPolicy = .cloneLocalMasks,
                        cancelled: () -> Bool = { false }, progress: (Int, Int) -> Void = { _, _ in }) throws -> CatalogExportPackage.Result {
        try CatalogExportPackage.export(from: try XCTUnwrap(source), sourceDatabaseURL: sourceURL, scope: .collection(7),
            to: target, includeReferencedOriginals: copy, cancelled: cancelled, progress: progress) { _, graph, finalURL in
            let locations = try CatalogExportPathPlanner.plan(originals: Dictionary(uniqueKeysWithValues:
                graph.originals.map { ($0.imageRowID, .init(sourceURL: $0.sourceURL, shouldCopy: $0.shouldCopy)) }),
                finalPackageURL: finalURL, date: Date(timeIntervalSince1970: 1_700_000_000))
            let inventory = try CatalogExportAuxiliaries.inventory(originalURL: self.originalURL, source: .session(), options: .masks)
            return try CatalogExportAssets.plan(graph: graph, originals: locations, inventories: [11: inventory], maskPolicy: policy)
        }
    }

    private func assertUnpublished() throws {
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".capture-export-") }.isEmpty)
    }

    private func runOracle(_ executable: String, arguments: [String]) throws {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .exit)
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: bytes, as: UTF8.self))
    }

    private func execute(_ query: String) throws {
        guard sqlite3_exec(source, query, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "NativeMaskPackageTests", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(source))])
        }
    }

    private func open(_ url: URL) throws -> OpaquePointer {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        return try XCTUnwrap(database)
    }

    private func scalar(_ database: OpaquePointer?, _ query: String) throws -> String? {
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(database, query, -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: value)
    }
}
