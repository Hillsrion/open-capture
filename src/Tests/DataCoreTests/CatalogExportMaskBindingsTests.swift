import Foundation
import SQLite3
import XCTest
@testable import DataCore

final class CatalogExportMaskBindingsTests: XCTestCase {
    private let sharedID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let retouchID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let firstID = UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA")!
    private let secondID = UUID(uuidString: "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB")!
    private let thirdID = UUID(uuidString: "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC")!
    private var root: URL!
    private var source: OpaquePointer?
    private var destination: OpaquePointer?
    private var sourceURL: URL { root.appendingPathComponent("Source.cosessiondb") }
    private var destinationURL: URL { root.appendingPathComponent("Target.cocatalog/Target.cocatalogdb") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CatalogMaskBinding-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0, 1]).write(to: root.appendingPathComponent("frame.nef"))
        XCTAssertEqual(sqlite3_open(sourceURL.path, &source), SQLITE_OK)
        XCTAssertEqual(sqlite3_open(destinationURL.path, &destination), SQLITE_OK)
        try execute(source, DatabaseSchema.createTablesQuery)
        try execute(source, """
            INSERT INTO ZDOCUMENTCONTENT (Z_PK,ZDOCUMENTTYPE,ZDOCUMENTUUID) VALUES (1,0,'source');
            INSERT INTO ZCOLLECTION (Z_PK,Z_ENT,ZUUID,ZNAME) VALUES (7,2,'album','Album');
            INSERT INTO ZIMAGE (Z_PK,Z_ENT,ZIMAGEUUID,ZIMAGEFILENAME,ZISINSIDECATALOG) VALUES (11,12,'image','frame.nef',0);
            INSERT INTO ZVARIANT (Z_PK,Z_ENT,ZVARIANTUUID,ZIMAGE,ZINDEX) VALUES (100,15,'first',11,0),(101,15,'second',11,1);
            INSERT INTO ZVARIANTLAYER (Z_PK,Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZEXPOSURE)
              VALUES (50,23,100,1,'\(sharedID.uuidString)',0.5),(51,23,100,2,'\(sharedID.uuidString)',0.75),
              (52,23,101,1,'\(sharedID.uuidString)',1.25),(53,18,101,0,NULL,NULL);
            INSERT INTO ZIMAGEINCOLLECTION (Z_PK,Z_ENT,ZCOLLECTION,ZIMAGE) VALUES (1,47,7,11);
            CREATE TABLE ZRETOUCHINGLAYER (Z_PK INTEGER PRIMARY KEY,ZVARIANT INTEGER,ZFACE TEXT,ZBLEMISHREMOVALMASKUUID TEXT,ZOPACITY FLOAT);
            INSERT INTO ZRETOUCHINGLAYER VALUES (70,100,'face','\(retouchID.uuidString)',0.4);
            """)
    }

    override func tearDownWithError() throws {
        sqlite3_close(source)
        sqlite3_close(destination)
        try? FileManager.default.removeItem(at: root)
    }

    func testSharedMasksRemainThreeOrderedLayerRequestsAcrossAndWithinVariants() throws {
        try withGraph { _, graph in
            let refs = try CatalogExportMaskBindings.references(in: graph)
            XCTAssertEqual(refs.map(\.layerRowID), [50, 51, 52])
            XCTAssertEqual(refs.map(\.variantRowID), [100, 100, 101])
            XCTAssertEqual(refs.map(\.imageRowID), [11, 11, 11])
            XCTAssertEqual(refs.map(\.sourceID), [sharedID, sharedID, sharedID])
        }
    }

    func testBindingsRequireExactCoverageAndDistinctFreshIDsIncludingRetouchSourceIDs() throws {
        try withGraph { _, graph in
            for replacements in [[50: firstID], [50: firstID, 51: secondID, 52: thirdID, 999: UUID()]] {
                XCTAssertThrowsError(try CatalogExportMaskBindings(graph: graph, replacements: replacements)) {
                    XCTAssertEqual($0 as? CatalogExportMaskBindings.BindingError, .incompleteCoverage)
                }
            }
            XCTAssertThrowsError(try CatalogExportMaskBindings(graph: graph, replacements: [50: firstID, 51: firstID, 52: secondID])) {
                XCTAssertEqual($0 as? CatalogExportMaskBindings.BindingError, .duplicateDestinationID)
            }
            for reused in [sharedID, retouchID] {
                XCTAssertThrowsError(try CatalogExportMaskBindings(graph: graph, replacements: [50: firstID, 51: secondID, 52: reused])) {
                    XCTAssertEqual($0 as? CatalogExportMaskBindings.BindingError, .reusedSourceID)
                }
            }
        }
    }

    func testSQLRebindsEachLocalLayerButPreservesRetouchUUIDsAndOtherAdjustments() throws {
        let before = try scalar(source, "SELECT group_concat(ZMASKUUID) FROM ZVARIANTLAYER;")
        try withGraph { snapshot, graph in
            let bindings = try CatalogExportMaskBindings(graph: graph, replacements: [50: firstID, 51: secondID, 52: thirdID])
            let result = try transfer(snapshot: snapshot, graph: graph, bindings: bindings)
            XCTAssertEqual(result.maskUUIDs, bindings.replacements)
            for (row, id) in bindings.replacements {
                XCTAssertEqual(try scalar(destination, "SELECT ZMASKUUID FROM ZVARIANTLAYER WHERE Z_PK=\(result.layerIDs[row]!);"), id.uuidString)
            }
            XCTAssertEqual(try scalar(destination, "SELECT ZEXPOSURE FROM ZVARIANTLAYER WHERE Z_PK=\(result.layerIDs[52]!);"), "1.25")
            XCTAssertNil(try scalar(destination, "SELECT ZMASKUUID FROM ZVARIANTLAYER WHERE Z_PK=\(result.layerIDs[53]!);"))
            XCTAssertEqual(try scalar(destination, "SELECT ZBLEMISHREMOVALMASKUUID FROM ZRETOUCHINGLAYER;"), retouchID.uuidString)
            XCTAssertEqual(try scalar(destination, "SELECT ZOPACITY FROM ZRETOUCHINGLAYER;"), "0.4")
            XCTAssertNil(try scalar(destination, "PRAGMA foreign_key_check;"))
        }
        XCTAssertEqual(try scalar(source, "SELECT group_concat(ZMASKUUID) FROM ZVARIANTLAYER;"), before)
    }

    func testRawSnapshotMismatchRejectsBindingsBeforeDestinationSchemaExists() throws {
        try withGraph { snapshot, graph in
            var layers = graph.layers
            layers[0]["ZMASKUUID"] = UUID().uuidString
            let wrongRevision = replacingLayers(in: graph, with: layers)
            let bindings = try CatalogExportMaskBindings(graph: wrongRevision, replacements: [50: firstID, 51: secondID, 52: thirdID])
            XCTAssertThrowsError(try transfer(snapshot: snapshot, graph: graph, bindings: bindings)) {
                XCTAssertEqual($0 as? CatalogExportMaskBindings.BindingError, .sourceRevisionMismatch)
            }
            XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%';"), "0")
        }
    }

    func testMalformedAndHistoricalMaskLayersAreNotTreatedAsFreshLocalMasks() throws {
        try withGraph { _, graph in
            for value: Any in ["not-a-uuid", sharedID.uuidString + "\0", Data(sharedID.uuidString.utf8), 1] {
                var layers = graph.layers
                layers[0]["ZMASKUUID"] = value
                XCTAssertThrowsError(try CatalogExportMaskBindings.references(in: replacingLayers(in: graph, with: layers)))
            }
            var historical = graph.layers
            historical[0]["Z_ENT"] = 43
            XCTAssertThrowsError(try CatalogExportMaskBindings.references(in: replacingLayers(in: graph, with: historical))) {
                XCTAssertEqual($0 as? CatalogExportMaskBindings.BindingError, .unsupportedLayer(50))
            }
        }
    }

    func testSameUUIDWithWrongVariantOwnerAlsoRejectsStaleBindings() throws {
        try withGraph { snapshot, graph in
            var layers = graph.layers
            layers[0]["ZVARIANT"] = 101
            let bindings = try CatalogExportMaskBindings(graph: replacingLayers(in: graph, with: layers),
                replacements: [50: firstID, 51: secondID, 52: thirdID])
            XCTAssertThrowsError(try transfer(snapshot: snapshot, graph: graph, bindings: bindings)) {
                XCTAssertEqual($0 as? CatalogExportMaskBindings.BindingError, .sourceRevisionMismatch)
            }
            XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%';"), "0")
        }
    }

    private func replacingLayers(in graph: CatalogExportGraph, with layers: [[String: Any]]) -> CatalogExportGraph {
        CatalogExportGraph(collections: graph.collections, images: graph.images, variants: graph.variants,
            layers: layers, retouchingLayers: graph.retouchingLayers, metadata: graph.metadata, locations: graph.locations,
            imageMembership: graph.imageMembership, variantMembership: graph.variantMembership,
            originals: graph.originals, missingOriginals: graph.missingOriginals)
    }

    private func withGraph(_ body: (OpaquePointer, CatalogExportGraph) throws -> Void) throws {
        try CatalogExportSource.withSnapshot(from: try XCTUnwrap(source), sourceDatabaseURL: sourceURL, scope: .collection(7),
            includeSubfolders: true, includeReferencedOriginals: false, body: body)
    }

    private func transfer(snapshot: OpaquePointer, graph: CatalogExportGraph,
                          bindings: CatalogExportMaskBindings) throws -> CatalogExportDatabase.Transfer {
        try CatalogExportDatabase.transfer(from: snapshot, graph: graph, into: try XCTUnwrap(destination),
            catalogDatabaseURL: destinationURL,
            originals: [11: .init(url: root.appendingPathComponent("frame.nef"), isManaged: false, sidecarPath: "date/1/frame.nef")],
            maskBindings: bindings)
    }

    private func execute(_ db: OpaquePointer?, _ query: String) throws {
        guard sqlite3_exec(db, query, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "MaskBindingsTests", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func scalar(_ db: OpaquePointer?, _ query: String) throws -> String? {
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, query, -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: value)
    }
}
