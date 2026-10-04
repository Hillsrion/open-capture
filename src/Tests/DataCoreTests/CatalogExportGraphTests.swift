import DataCore
import Foundation
import SQLite3
import XCTest

final class CatalogExportGraphTests: XCTestCase {
    private var root: URL!
    private var database: OpaquePointer?

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CatalogExportGraph-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertEqual(sqlite3_open(databaseURL.path, &database), SQLITE_OK)
        try execute(DatabaseSchema.createTablesQuery)
        try execute("""
            INSERT INTO ZDOCUMENTCONTENT (Z_PK,ZDOCUMENTUUID,ZDOCUMENTTYPE,ZROOTCOLLECTION) VALUES (1,'source-document',0,1);
            INSERT INTO ZCOLLECTION (Z_PK,Z_ENT,ZUUID,ZNAME,ZPARENT) VALUES
              (1,7,'root','root',NULL), (2,7,'project','Project',1),
              (3,2,'album','Album',2), (4,2,'other-album','Other Album',1);
            INSERT INTO ZPATHLOCATION (Z_PK,Z_ENT,ZISRELATIVE,ZMACROOT,ZRELATIVEPATH) VALUES
              (1,38,1,'','Capture'), (2,38,1,'','Capture/Nested'), (3,38,1,'','Capture-other');
            INSERT INTO ZCOLLECTION (Z_PK,Z_ENT,ZUUID,ZFOLDERLOCATION) VALUES
              (5,3,'capture',1), (6,3,'nested',2), (7,3,'sibling',3);
            ALTER TABLE ZVARIANTLAYER ADD COLUMN ZOPAQUEADJUSTMENT BLOB;
            ALTER TABLE ZVARIANTMETADATA ADD COLUMN ZOPAQUEMETADATA BLOB;
            """)
        for id in 1...3 {
            let folder = ["Capture", "Capture/Nested", "Capture-other"][id - 1]
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
            try Data([UInt8(id)]).write(to: root.appendingPathComponent("\(folder)/frame.nef"))
            try execute("""
                INSERT INTO ZIMAGE (Z_PK,Z_ENT,ZIMAGEUUID,ZIMAGELOCATION,ZIMAGEFILENAME,ZISINSIDECATALOG,ZINDEX)
                VALUES (\(id),12,'image-\(id)',\(id),'frame.nef',\(id == 2 ? 1 : 0),\(id));
                INSERT INTO ZVARIANT (Z_PK,Z_ENT,ZVARIANTUUID,ZIMAGE,ZINDEX,ZDEFAULTLAYER,ZADJUSTMENTLAYER,ZCOMBINEDSETTINGS)
                VALUES (\(id),15,'variant-\(id)',\(id),0,\(id * 10),\(id * 10 + 1),\(id * 10 + 2));
                INSERT INTO ZVARIANTLAYER (Z_PK,Z_ENT,ZVARIANT,ZMETADATA,ZINDEX,ZEXPOSURE,ZWHITEBALANCE,ZOPAQUEADJUSTMENT)
                VALUES (\(id * 10),18,\(id),\(id * 10),0,1.25,'native-wb',X'0001FF'),
                       (\(id * 10 + 1),17,\(id),NULL,1,NULL,NULL,NULL),
                       (\(id * 10 + 2),20,\(id),NULL,2,NULL,NULL,NULL),
                       (\(id * 10 + 3),23,\(id),NULL,3,NULL,NULL,X'CAFE');
                INSERT INTO ZVARIANTMETADATA (Z_PK,Z_ENT,ZLAYER,ZBASIC_RATING,ZOPAQUEMETADATA)
                VALUES (\(id * 10),13,\(id * 10),5,X'ABCD');
                """)
        }
        try execute("""
            INSERT INTO ZVARIANT (Z_PK,Z_ENT,ZVARIANTUUID,ZIMAGE,ZINDEX,ZDEFAULTLAYER)
            VALUES (4,15,'second-variant',1,1,40);
            INSERT INTO ZVARIANTLAYER (Z_PK,Z_ENT,ZVARIANT,ZMETADATA,ZINDEX,ZMASKUUID,ZBRUSHFLOW,ZRELATIVESPOTS)
            VALUES (40,18,4,40,0,NULL,NULL,NULL), (41,23,4,NULL,1,'native-mask-uuid',30,'opaque-spots');
            INSERT INTO ZVARIANTMETADATA (Z_PK,Z_ENT,ZLAYER,ZBASIC_RATING) VALUES (40,13,40,2);
            INSERT INTO ZVARIANTINCOLLECTION (Z_PK,Z_ENT,ZCOLLECTION,ZVARIANT) VALUES (1,48,3,1),(2,48,4,3);
            INSERT INTO ZIMAGEINCOLLECTION (Z_PK,Z_ENT,ZCOLLECTION,ZIMAGE) VALUES (1,47,3,1),(2,47,4,3);
            """)
    }

    override func tearDownWithError() throws {
        sqlite3_close(database)
        database = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testAlbumCarriesAllImageVariantsAndOpaqueSettingsButNotUnrelatedMembership() throws {
        let graph = try read(.collection(3))
        XCTAssertEqual(ids(graph.images), [1])
        XCTAssertEqual(ids(graph.variants), [1, 4])
        XCTAssertEqual(ids(graph.layers), [10, 11, 12, 13, 40, 41])
        XCTAssertEqual(ids(graph.metadata), [10, 40])
        XCTAssertEqual(ids(graph.locations), [1])
        XCTAssertEqual(ids(graph.collections), [3])
        XCTAssertEqual(ids(graph.imageMembership), [1])
        XCTAssertEqual(ids(graph.variantMembership), [1])
        XCTAssertEqual(graph.layers.first { ($0["Z_PK"] as? Int) == 10 }?["ZOPAQUEADJUSTMENT"] as? Data, Data([0, 1, 255]))
        XCTAssertEqual(graph.metadata.first?["ZOPAQUEMETADATA"] as? Data, Data([0xab, 0xcd]))
        XCTAssertEqual(graph.layers.first { ($0["Z_PK"] as? Int) == 41 }?["ZMASKUUID"] as? String, "native-mask-uuid")
        XCTAssertEqual(graph.layers.first { ($0["Z_PK"] as? Int) == 41 }?["ZBRUSHFLOW"] as? Double, 30)
        XCTAssertEqual(graph.originals.map(\.imageRowID), [1])
        XCTAssertTrue(graph.originals[0].shouldCopy)
    }

    func testProjectRecursesAlbumsRegardlessOfSubfolderSetting() throws {
        let graph = try read(.collection(2), subfolders: false)
        XCTAssertEqual(ids(graph.collections), [2, 3])
        XCTAssertEqual(ids(graph.images), [1])
    }

    func testModernRetouchFacesFollowAllScopedImageVariantsWithoutUnrelatedFaces() throws {
        try createRetouchingLayers()
        let graph = try read(.collection(3))
        XCTAssertEqual(ids(graph.retouchingLayers), [80, 81, 82])
        XCTAssertEqual(Set(graph.retouchingLayers.compactMap { $0["ZVARIANT"] as? Int }), [1, 4])
        XCTAssertEqual(graph.retouchingLayers.first?["ZFACE"] as? String, "opaque-face")
        XCTAssertEqual(graph.retouchingLayers.first?["ZBLEMISHREMOVALMASKUUID"] as? String, "face-mask")
        XCTAssertEqual(graph.retouchingLayers.first?["ZOPAQUE"] as? Data, Data([0, 255]))
        XCTAssertNil(graph.retouchingLayers[1]["ZFACE"])
        XCTAssertTrue(try read(.collection(4)).retouchingLayers.isEmpty)
    }

    func testMissingOriginalAlsoExcludesSeparateRetouchFaces() throws {
        try createRetouchingLayers()
        try FileManager.default.removeItem(at: root.appendingPathComponent("Capture/frame.nef"))
        let graph = try read(.collection(3))
        XCTAssertTrue(graph.retouchingLayers.isEmpty)
        XCTAssertEqual(graph.missingOriginals.count, 1)
    }

    func testRetouchFacesWithMissingOrNullVariantOwnerCannotBeSilentlyDropped() throws {
        try createRetouchingLayers()
        for value in ["999", "NULL", "0"] {
            try execute("UPDATE ZRETOUCHINGLAYER SET ZVARIANT=\(value) WHERE Z_PK=80;")
            XCTAssertThrowsError(try read(.collection(3)))
        }
    }

    func testPopulatedHistoricalRetouchLayoutRequiresMigrationRatherThanModernInterpretation() throws {
        try execute("CREATE TABLE ZRETOUCHINGLAYER (Z_PK INTEGER PRIMARY KEY,ZVARIANT INTEGER,ZMASKUUID TEXT,ZPERSONINDEX INTEGER);")
        XCTAssertTrue(try read(.collection(3)).retouchingLayers.isEmpty)
        try execute("INSERT INTO ZRETOUCHINGLAYER VALUES (80,1,'old-mask',0);")
        XCTAssertThrowsError(try read(.collection(3)))
    }

    private func createRetouchingLayers() throws {
        try execute("""
            CREATE TABLE ZRETOUCHINGLAYER (Z_PK INTEGER PRIMARY KEY,ZVARIANT INTEGER,ZFACE TEXT,
              ZBLEMISHREMOVALMASKUUID TEXT,ZOPAQUE BLOB);
            INSERT INTO ZRETOUCHINGLAYER VALUES (80,1,'opaque-face','face-mask',X'00FF'),
              (81,1,NULL,NULL,X''),(82,4,'second-variant-face','other-mask',NULL),
              (83,2,'outside-face','outside-mask',X'FEED');
            """)
    }

    func testFolderSubfoldersArePathScopedWithoutSiblingPrefixLeakOrParentRows() throws {
        let exact = try read(.folder(root.appendingPathComponent("Capture")), subfolders: false)
        XCTAssertEqual(ids(exact.images), [1])
        XCTAssertEqual(ids(exact.collections), [5])
        let recursive = try read(.collection(5), subfolders: true)
        XCTAssertEqual(ids(recursive.images), [1, 2])
        XCTAssertEqual(ids(recursive.collections), [5, 6])
        XCTAssertEqual(Set(recursive.originals.map { $0.sourceURL.lastPathComponent }), ["frame.nef"])
        XCTAssertNotEqual(recursive.originals[0].sourceURL, recursive.originals[1].sourceURL)
    }

    func testManagedOriginalAlwaysCopiesWhileReferencedOptionControlsExternalOriginal() throws {
        let graph = try read(.folder(root.appendingPathComponent("Capture")), subfolders: true, copy: false)
        XCTAssertEqual(graph.originals.map(\.shouldCopy), [false, true])
        XCTAssertEqual(graph.originals[0].sourceURL.path, root.appendingPathComponent("Capture/frame.nef").path)
    }

    func testMissingOriginalRemovesItsEntireSettingsGraphAndMembershipAndIsReported() throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent("Capture/frame.nef"))
        let graph = try read(.collection(3), copy: false)
        XCTAssertEqual(graph.missingOriginals.map(\.path), [root.appendingPathComponent("Capture/frame.nef").path])
        XCTAssertTrue(graph.images.isEmpty)
        XCTAssertTrue(graph.variants.isEmpty)
        XCTAssertTrue(graph.layers.isEmpty)
        XCTAssertTrue(graph.metadata.isEmpty)
        XCTAssertTrue(graph.imageMembership.isEmpty)
        XCTAssertTrue(graph.variantMembership.isEmpty)
        XCTAssertTrue(graph.originals.isEmpty)
        XCTAssertEqual(ids(graph.collections), [3])
    }

    func testSmartScopeRequiresResolvedNativeFilteredImagesNotStoredLinksOrAllImages() throws {
        try execute("INSERT INTO ZCOLLECTION (Z_PK,Z_ENT,ZUUID,ZPARENT,ZSMARTCRITERIA) VALUES (8,5,'smart',1,'unsupported-native-XML');")
        XCTAssertThrowsError(try read(.collection(8)))
        let graph = try read(.collection(8, filteredImageUUIDs: ["image-2"]))
        XCTAssertEqual(ids(graph.images), [2])
        XCTAssertEqual(ids(graph.variants), [2])
        XCTAssertTrue(try read(.collection(8, filteredImageUUIDs: [])).images.isEmpty)
        XCTAssertThrowsError(try read(.collection(8, filteredImageUUIDs: ["not-an-image"])))
    }

    func testOrdinaryFiltersCannotAddImagesOutsideCollectionAndDoNotSelectOnlyOneVariant() throws {
        XCTAssertEqual(ids(try read(.collection(3, filteredImageUUIDs: ["image-1", "image-3"])).images), [1])
        XCTAssertEqual(ids(try read(.collection(3, filteredImageUUIDs: ["image-1"])).variants), [1, 4])
        XCTAssertTrue(try read(.collection(3, filteredImageUUIDs: [])).images.isEmpty)
        XCTAssertThrowsError(try read(.collection(3, filteredImageUUIDs: ["variant-1"])))
    }

    func testCycleAndUnsupportedCollectionFailWithoutChangingSource() throws {
        try execute("UPDATE ZCOLLECTION SET ZPARENT=3 WHERE Z_PK=2;")
        XCTAssertThrowsError(try read(.collection(2)))
        try execute("UPDATE ZCOLLECTION SET Z_ENT=49 WHERE Z_PK=3;")
        XCTAssertThrowsError(try read(.collection(3)))
        XCTAssertEqual(try DatabaseReader(database: database).fetchImageRows().count, 3)
        XCTAssertEqual(try DatabaseReader(database: database).fetchVariantRows().count, 4)
    }

    func testDanglingMembershipAndSettingsFailRatherThanPublishingIncompleteGraph() throws {
        try execute("UPDATE ZVARIANTINCOLLECTION SET ZVARIANT=999 WHERE ZCOLLECTION=3;")
        XCTAssertThrowsError(try read(.collection(3)))
        try execute("UPDATE ZVARIANTINCOLLECTION SET ZVARIANT=1 WHERE ZCOLLECTION=3; UPDATE ZVARIANT SET ZDEFAULTLAYER=999 WHERE Z_PK=1;")
        XCTAssertThrowsError(try read(.collection(3)))
        try execute("UPDATE ZVARIANT SET ZDEFAULTLAYER=20 WHERE Z_PK=1;")
        XCTAssertThrowsError(try read(.collection(3)))
        try execute("UPDATE ZVARIANT SET ZDEFAULTLAYER=10 WHERE Z_PK=1; UPDATE ZVARIANTLAYER SET ZMETADATA=20 WHERE Z_PK=10;")
        XCTAssertThrowsError(try read(.collection(3)))
    }

    func testNativeRoleLayerWithoutVariantBackPointerIsStillIncluded() throws {
        try execute("UPDATE ZVARIANTLAYER SET ZVARIANT=NULL WHERE Z_PK=10;")
        XCTAssertTrue(ids(try read(.collection(3)).layers).contains(10))
    }

    func testRejectsInvalidFilenameUnresolvedLocationAndDirectoryOriginal() throws {
        try execute("UPDATE ZIMAGE SET ZIMAGEFILENAME='../frame.nef' WHERE Z_PK=1;")
        XCTAssertThrowsError(try read(.collection(3)))
        try execute("UPDATE ZIMAGE SET ZIMAGEFILENAME='frame.nef',ZIMAGELOCATION=999 WHERE Z_PK=1;")
        XCTAssertThrowsError(try read(.collection(3)))
        try execute("UPDATE ZIMAGE SET ZIMAGELOCATION=1 WHERE Z_PK=1;")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Capture/frame.nef"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Capture/frame.nef"), withIntermediateDirectories: false)
        XCTAssertThrowsError(try read(.collection(3)))
    }

    func testLegacyOriginalPathDoesNotConfuseNativeCOSSidecarWithOriginal() throws {
        try execute("UPDATE ZIMAGE SET ZIMAGELOCATION=NULL,ZSIDECARPATH='Capture/frame.nef' WHERE Z_PK=1;")
        XCTAssertEqual(try read(.collection(3)).originals.first?.sourceURL.path, root.appendingPathComponent("Capture/frame.nef").path)
        try execute("UPDATE ZIMAGE SET ZSIDECARPATH='CaptureOne/Settings/frame.nef.cos' WHERE Z_PK=1;")
        let graph = try read(.collection(3))
        XCTAssertTrue(graph.originals.isEmpty)
        XCTAssertEqual(graph.missingOriginals.first?.path, root.appendingPathComponent("frame.nef").path)
    }

    func testReadLeavesSourceConnectionDocumentAndRowsUntouched() throws {
        let reader = DatabaseReader(database: database)
        let images = try reader.fetchImageRows().map(NSDictionary.init(dictionary:))
        let variants = try reader.fetchVariantRows().map(NSDictionary.init(dictionary:))
        let layers = try reader.fetchVariantLayerRows().map(NSDictionary.init(dictionary:))
        let collections = try reader.fetchCollectionRows().map(NSDictionary.init(dictionary:))
        _ = try read(.collection(3))
        XCTAssertEqual(try reader.fetchImageRows().map(NSDictionary.init(dictionary:)), images)
        XCTAssertEqual(try reader.fetchVariantRows().map(NSDictionary.init(dictionary:)), variants)
        XCTAssertEqual(try reader.fetchVariantLayerRows().map(NSDictionary.init(dictionary:)), layers)
        XCTAssertEqual(try reader.fetchCollectionRows().map(NSDictionary.init(dictionary:)), collections)
        XCTAssertEqual(try reader.fetchSessionInfo()["ZDOCUMENTUUID"] as? String, "source-document")
        try execute("UPDATE ZVARIANTLAYER SET ZEXPOSURE=2 WHERE Z_PK=10;")
        XCTAssertEqual(try reader.fetchVariantLayerRows().first?["ZEXPOSURE"] as? Double, 2)
    }

    func testEmptyBlobAndEmbeddedNullTextAreNotMistakenForNullOrTruncated() throws {
        try execute("UPDATE ZVARIANTLAYER SET ZOPAQUEADJUSTMENT=X'',ZWHITEBALANCE=CAST(X'610062' AS TEXT) WHERE Z_PK=10;")
        let row = try XCTUnwrap(try read(.collection(3)).layers.first { ($0["Z_PK"] as? Int) == 10 })
        XCTAssertEqual(row["ZOPAQUEADJUSTMENT"] as? Data, Data())
        XCTAssertEqual(row["ZWHITEBALANCE"] as? String, "a\u{0}b")
        XCTAssertNil(row["ZMASKUUID"])
    }

    func testOriginalSessionGraphRetainsNativeColumnsAndAllVariantLayerMetadataRows() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let copied = root.appendingPathComponent("Native.cosessiondb")
        try FileManager.default.copyItem(at: fixture, to: copied)
        var native: OpaquePointer?
        XCTAssertEqual(sqlite3_open(copied.path, &native), SQLITE_OK)
        defer { sqlite3_close(native) }
        let reader = DatabaseReader(database: native)
        let images = try reader.fetchImageRows()
        let variants = try reader.fetchVariantRows()
        let layers = try reader.fetchVariantLayerRows()
        let metadata = try reader.fetchVariantMetadataRows()
        let locations = try reader.fetchPathLocationRows()
        for image in images {
            let id = try XCTUnwrap(image["ZIMAGELOCATION"] as? Int)
            let location = try XCTUnwrap(locations.first { ($0["Z_PK"] as? Int) == id })
            let folder = try XCTUnwrap(PathLocationResolver.resolve(location, documentFolder: root))
            guard folder.pathComponents.starts(with: root.pathComponents) else {
                XCTFail("Fixture originals must remain in the disposable test folder.")
                return
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = try XCTUnwrap(image["ZIMAGEFILENAME"] as? String)
            try Data([0]).write(to: folder.appendingPathComponent(name))
        }
        // Native ZENTITIES identifies CatalogAllImagesCollection as entity 40, not an album.
        XCTAssertEqual(sqlite3_exec(native, "INSERT INTO ZCOLLECTION (Z_PK,Z_ENT,ZUUID,ZNAME) VALUES (999,40,'test-all-images','All Images');",
                                    nil, nil, nil), SQLITE_OK)
        let graph = try CatalogExportGraph.read(reader: reader, sourceDatabaseURL: copied,
            scope: .collection(999, filteredImageUUIDs: Set(images.compactMap { $0["ZIMAGEUUID"] as? String })),
            includeSubfolders: false, includeReferencedOriginals: false)
        XCTAssertEqual(graph.images.map(NSDictionary.init(dictionary:)), images.map(NSDictionary.init(dictionary:)))
        XCTAssertEqual(graph.variants.map(NSDictionary.init(dictionary:)), variants.map(NSDictionary.init(dictionary:)))
        XCTAssertEqual(graph.layers.map(NSDictionary.init(dictionary:)), layers.map(NSDictionary.init(dictionary:)))
        XCTAssertEqual(graph.metadata.map(NSDictionary.init(dictionary:)), metadata.map(NSDictionary.init(dictionary:)))
        XCTAssertEqual(graph.originals.count, 92)
        XCTAssertTrue(graph.missingOriginals.isEmpty)
        XCTAssertTrue(graph.originals.allSatisfy { !$0.shouldCopy })
    }

    func testSourceSnapshotReadsCommittedWALAndResolvesLocationsAgainstOriginalDocument() throws {
        try execute("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;")
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(databaseURL.path, &writer), SQLITE_OK)
        defer { sqlite3_close(writer) }
        XCTAssertEqual(sqlite3_exec(writer, "UPDATE ZVARIANTLAYER SET ZEXPOSURE=3.75 WHERE Z_PK=10;", nil, nil, nil), SQLITE_OK)
        let graph = try readSnapshot()
        XCTAssertEqual(graph.layers.first { ($0["Z_PK"] as? Int) == 10 }?["ZEXPOSURE"] as? Double, 3.75)
        XCTAssertEqual(graph.originals.first?.sourceURL.path, root.appendingPathComponent("Capture/frame.nef").path)
        XCTAssertEqual(ids(graph.images), [1])
        try execute("UPDATE ZVARIANTLAYER SET ZEXPOSURE=4.25 WHERE Z_PK=10;")
        XCTAssertEqual(graph.layers.first { ($0["Z_PK"] as? Int) == 10 }?["ZEXPOSURE"] as? Double, 3.75)
        XCTAssertEqual(try DatabaseReader(database: database).fetchVariantLayerRows().first?["ZEXPOSURE"] as? Double, 4.25)
    }

    func testSourceSnapshotRejectsWrongDocumentEvenWithSameTypeAndRelativeLocations() throws {
        XCTAssertThrowsError(try CatalogExportSource.read(from: try XCTUnwrap(database),
            sourceDatabaseURL: root.appendingPathComponent("Other.cosessiondb"), scope: .collection(3),
            includeSubfolders: false, includeReferencedOriginals: true))
        XCTAssertEqual(try DatabaseReader(database: database).fetchSessionInfo()["ZDOCUMENTUUID"] as? String, "source-document")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Other.cosessiondb").path))
    }

    func testSourceSnapshotCannotCommitOrRollBackAnUnfinishedSourceEdit() throws {
        try execute("BEGIN; UPDATE ZVARIANTLAYER SET ZEXPOSURE=9 WHERE Z_PK=10;")
        defer { sqlite3_exec(database, "ROLLBACK;", nil, nil, nil) }
        XCTAssertThrowsError(try readSnapshot())
        XCTAssertEqual(sqlite3_get_autocommit(database), 0)
        XCTAssertEqual(try DatabaseReader(database: database).fetchVariantLayerRows().first?["ZEXPOSURE"] as? Double, 9)
    }

    func testSourceSnapshotReadsAliasWithoutSwitchingTheOriginalConnection() throws {
        let aliases = root.appendingPathComponent("Aliases")
        try FileManager.default.createDirectory(at: aliases, withIntermediateDirectories: true)
        let alias = aliases.appendingPathComponent("Alias.cosessiondb")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: databaseURL)
        let before = String(cString: sqlite3_db_filename(database, "main"))
        let graph = try CatalogExportSource.read(from: try XCTUnwrap(database), sourceDatabaseURL: alias,
            scope: .collection(3), includeSubfolders: false, includeReferencedOriginals: false)
        XCTAssertEqual(ids(graph.images), [1])
        XCTAssertEqual(graph.originals.first?.sourceURL.path, root.appendingPathComponent("Capture/frame.nef").path)
        XCTAssertEqual(String(cString: sqlite3_db_filename(database, "main")), before)
        XCTAssertEqual(sqlite3_db_readonly(database, "main"), 0)
    }

    private func readSnapshot() throws -> CatalogExportGraph {
        try CatalogExportSource.read(from: try XCTUnwrap(database), sourceDatabaseURL: databaseURL,
            scope: .collection(3), includeSubfolders: false, includeReferencedOriginals: true)
    }

    private var databaseURL: URL { root.appendingPathComponent("Source.cosessiondb") }
    private func read(_ scope: CatalogExportGraph.Scope, subfolders: Bool = false, copy: Bool = true) throws -> CatalogExportGraph {
        try CatalogExportGraph.read(reader: DatabaseReader(database: database), sourceDatabaseURL: databaseURL,
                                    scope: scope, includeSubfolders: subfolders, includeReferencedOriginals: copy)
    }
    private func ids(_ rows: [[String: Any]]) -> Set<Int> { Set(rows.compactMap { $0["Z_PK"] as? Int }) }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "CatalogExportGraphTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))])
        }
    }
}
