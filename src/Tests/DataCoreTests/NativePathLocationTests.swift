import DataCore
import Foundation
import SQLite3
import XCTest

final class NativePathLocationTests: XCTestCase {
    private var root: URL!
    private var database: OpaquePointer?

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("NativePaths-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("Session.cosessiondb").path, &database), SQLITE_OK)
        try execute(DatabaseSchema.createTablesQuery)
        try execute("INSERT INTO ZDOCUMENTCONTENT (Z_PK, Z_ENT, ZDOCUMENTTYPE) VALUES (1, 1, 0);")
    }

    override func tearDownWithError() throws {
        sqlite3_close(database)
        database = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testAbsoluteAndRelativeAliasesReuseOneLocationAndKeepSeparateCollections() throws {
        let writer = DatabaseWriter(database: database)
        let first = try writer.createFolderFavorite(uuid: "absolute", name: "A", path: root.appendingPathComponent("Capture").path)
        let second = try writer.createFolderFavorite(uuid: "relative", name: "B", path: "Capture/./Nested/..")
        let imageID = try writer.registerImportedImage(uuid: "image", path: "Capture/frame.nef", fileName: "frame.nef", copyIntoCatalog: false)
        let reader = DatabaseReader(database: database)
        let locations = try reader.fetchPathLocationRows()
        XCTAssertEqual(locations.count, 1)
        XCTAssertEqual(locations.first?["ZISRELATIVE"] as? Int, 1)
        XCTAssertEqual(locations.first?["ZRELATIVEPATH"] as? String, "Capture")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Set(try reader.fetchCollectionRows().compactMap { $0["ZFOLDERLOCATION"] as? Int }),
                       Set(locations.compactMap { $0["Z_PK"] as? Int }))
        XCTAssertEqual(try reader.fetchImageSettings(uuid: "image")["ZIMAGELOCATION"] as? Int, locations.first?["Z_PK"] as? Int)
        XCTAssertEqual(try reader.fetchImageCollectionRows().filter { ($0["ZIMAGE"] as? Int) == imageID }.count, 2)
    }

    func testExistingAbsoluteRelativeAndMacRootRowsAreReusedWithoutRewriting() throws {
        try execute("""
            INSERT INTO ZPATHLOCATION (Z_PK, Z_ENT, ZISRELATIVE, ZMACROOT, ZRELATIVEPATH, ZVOLUME)
            VALUES (41, 38, 0, '', '\(root.path)/Absolute', NULL),
                   (42, 38, 1, '', './Relative', ''),
                   (43, 38, 0, '\(root.path)', '/Rooted', '/');
            """)
        let reader = DatabaseReader(database: database)
        let before = try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:))
        let writer = DatabaseWriter(database: database)
        for (name, id) in [("Absolute", 41), ("Relative", 42), ("Rooted", 43)] {
            _ = try writer.registerImportedImage(uuid: name, path: root.appendingPathComponent("\(name)/frame.nef").path,
                                                fileName: "frame.nef", copyIntoCatalog: false)
            XCTAssertEqual(try reader.fetchImageSettings(uuid: name)["ZIMAGELOCATION"] as? Int, id)
        }
        XCTAssertEqual(try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:)), before)
    }

    func testDuplicateResolvedPathsReuseLowestIDWithoutMutatingEitherRow() throws {
        try execute("""
            INSERT INTO ZPATHLOCATION (Z_PK, Z_ENT, ZISRELATIVE, ZRELATIVEPATH)
            VALUES (51, 38, 0, '\(root.path)/Capture'), (50, 38, 1, 'Capture');
            """)
        let reader = DatabaseReader(database: database)
        let before = try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:))
        _ = try DatabaseWriter(database: database).createFolderFavorite(uuid: "favorite", name: "Capture", path: "Capture")
        XCTAssertEqual(try reader.fetchCollectionRows().first { ($0["ZUUID"] as? String) == "favorite" }?["ZFOLDERLOCATION"] as? Int, 50)
        XCTAssertEqual(try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:)), before)
    }

    func testRootIsDotAndSiblingPrefixIsExternalUsingBoundDatabaseNotGlobalDocument() throws {
        let writer = DatabaseWriter(database: database)
        _ = try writer.createFolderFavorite(uuid: "root", name: "Root", path: root.path)
        let sibling = URL(fileURLWithPath: root.path + "-sibling/Capture")
        _ = try writer.createFolderFavorite(uuid: "external", name: "External", path: sibling.path)
        let locations = try DatabaseReader(database: database).fetchPathLocationRows()
        XCTAssertEqual(locations[0]["ZRELATIVEPATH"] as? String, ".")
        XCTAssertEqual(locations[0]["ZISRELATIVE"] as? Int, 1)
        XCTAssertEqual(locations[1]["ZISRELATIVE"] as? Int, 0)
        XCTAssertEqual(locations[1]["ZMACROOT"] as? String, "/")
        XCTAssertEqual(locations[1]["ZVOLUME"] as? String, "/")
        XCTAssertEqual(locations[1]["ZRELATIVEPATH"] as? String, String(sibling.path.dropFirst()))
        XCTAssertEqual(PathLocationResolver.resolve(locations[1], documentFolder: root)?.path, sibling.path)
    }

    func testMountedVolumeStoresRootVolumeAndNativeLeadingSlashSuffix() throws {
        let writer = DatabaseWriter(database: database)
        _ = try writer.createFolderFavorite(uuid: "external", name: "Photos", path: "/Volumes/Photo Archive/Shoot/Capture")
        _ = try writer.createFolderFavorite(uuid: "volume", name: "Volume", path: "/Volumes/Photo Archive")
        let rows = try DatabaseReader(database: database).fetchPathLocationRows()
        XCTAssertEqual(rows[0]["ZMACROOT"] as? String, "/Volumes/Photo Archive")
        XCTAssertEqual(rows[0]["ZVOLUME"] as? String, "Photo Archive")
        XCTAssertEqual(rows[0]["ZRELATIVEPATH"] as? String, "/Shoot/Capture")
        XCTAssertEqual(rows[0]["ZISRELATIVE"] as? Int, 0)
        XCTAssertEqual(PathLocationResolver.resolve(rows[0], documentFolder: root)?.path, "/Volumes/Photo Archive/Shoot/Capture")
        XCTAssertEqual(rows[1]["ZRELATIVEPATH"] as? String, "")
        XCTAssertEqual(PathLocationResolver.resolve(rows[1], documentFolder: root)?.path, "/Volumes/Photo Archive")
    }

    func testNetworkAndVolumeOnlyLocationsResolveAndAreReused() throws {
        try execute("""
            INSERT INTO ZPATHLOCATION (Z_PK, Z_ENT, ZISRELATIVE, ZMACROOT, ZRELATIVEPATH, ZVOLUME)
            VALUES (61, 38, 0, 'smb://studio/Photos', '/Shoot', 'studio'),
                   (62, 38, 0, NULL, '/Capture', 'Archive');
            """)
        let reader = DatabaseReader(database: database)
        let before = try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:))
        let writer = DatabaseWriter(database: database)
        for (uuid, path, id) in [("network", "/Volumes/Photos/Shoot", 61), ("volume", "/Volumes/Archive/Capture", 62)] {
            _ = try writer.createFolderFavorite(uuid: uuid, name: uuid, path: path)
            XCTAssertEqual(try reader.fetchCollectionRows().first { ($0["ZUUID"] as? String) == uuid }?["ZFOLDERLOCATION"] as? Int, id)
        }
        XCTAssertEqual(try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:)), before)
    }

    func testFailedFavoriteWriteRollsBackNewLocationAndDoesNotPoisonNextLookup() throws {
        try execute("""
            CREATE TRIGGER fail_collection BEFORE INSERT ON ZCOLLECTION
            BEGIN SELECT RAISE(ABORT, 'injected failure'); END;
            """)
        let writer = DatabaseWriter(database: database)
        XCTAssertThrowsError(try writer.createFolderFavorite(uuid: "favorite", name: "Capture", path: "Capture"))
        XCTAssertTrue(try DatabaseReader(database: database).fetchPathLocationRows().isEmpty)
        try execute("DROP TRIGGER fail_collection;")
        _ = try writer.createFolderFavorite(uuid: "favorite", name: "Capture", path: "Capture")
        XCTAssertEqual(try DatabaseReader(database: database).fetchPathLocationRows().count, 1)
    }

    func testSessionRolesResolveNetworkAndVolumeOnlyLocationsAfterFolderRename() throws {
        try execute("""
            INSERT INTO ZPATHLOCATION (Z_PK, Z_ENT, ZISRELATIVE, ZMACROOT, ZRELATIVEPATH, ZVOLUME)
            VALUES (61, 38, 0, 'smb://studio/Photos', '/Shoot', 'studio'),
                   (62, 38, 0, NULL, '/Capture', 'Archive');
            """)
        let writer = DatabaseWriter(database: database)
        _ = try writer.setSystemFolder(role: .capture, path: "/Volumes/Photos/Shoot",
                                      existingCollectionRowID: nil, newCollectionUUID: "capture")
        _ = try writer.setSystemFolder(role: .selects, path: "/Volumes/Archive/Capture",
                                      existingCollectionRowID: nil, newCollectionUUID: "selects")
        let reader = DatabaseReader(database: database)
        XCTAssertEqual(try reader.fetchSessionInfo()["ZCAPTUREFOLDER"] as? String, "/Volumes/Photos/Shoot")
        XCTAssertEqual(try reader.fetchSessionInfo()["ZSELECTSFOLDER"] as? String, "/Volumes/Archive/Capture")
        try writer.relocateFolderPaths(from: URL(fileURLWithPath: "/Volumes/Photos/Shoot"),
                                      to: URL(fileURLWithPath: "/Volumes/Photos/Selected"))
        try writer.relocateFolderPaths(from: URL(fileURLWithPath: "/Volumes/Archive/Capture"),
                                      to: URL(fileURLWithPath: "/Volumes/Archive/Selected"))
        let locations = try reader.fetchPathLocationRows()
        XCTAssertEqual(locations.first { ($0["Z_PK"] as? Int) == 61 }?["ZMACROOT"] as? String, "smb://studio/Photos")
        XCTAssertEqual(locations.first { ($0["Z_PK"] as? Int) == 61 }?["ZVOLUME"] as? String, "studio")
        XCTAssertEqual(locations.first { ($0["Z_PK"] as? Int) == 62 }?["ZVOLUME"] as? String, "Archive")
        XCTAssertEqual(try reader.fetchSessionInfo()["ZCAPTUREFOLDER"] as? String, "/Volumes/Photos/Selected")
        XCTAssertEqual(try reader.fetchSessionInfo()["ZSELECTSFOLDER"] as? String, "/Volumes/Archive/Selected")
    }

    func testInMemoryDatabaseRequiresDocumentRootOnlyForRelativeInputs() throws {
        var memory: OpaquePointer?
        XCTAssertEqual(sqlite3_open(":memory:", &memory), SQLITE_OK)
        defer { sqlite3_close(memory) }
        XCTAssertEqual(sqlite3_exec(memory, DatabaseSchema.createTablesQuery, nil, nil, nil), SQLITE_OK)
        let writer = DatabaseWriter(database: memory)
        XCTAssertThrowsError(try writer.createFolderFavorite(uuid: "relative", name: "Capture", path: "Capture"))
        XCTAssertTrue(try DatabaseReader(database: memory).fetchPathLocationRows().isEmpty)
        _ = try writer.createFolderFavorite(uuid: "absolute", name: "Capture", path: "/Volumes/Archive/Capture")
        XCTAssertEqual(try DatabaseReader(database: memory).fetchPathLocationRows().first?["ZISRELATIVE"] as? Int, 0)
    }

    /// The measured remount law: MOPathLocation caches volumeLowercaseCached, so a
    /// share that remounts under different casing still matches its stored location.
    func testRemountedVolumeMatchesStoredNameCaseInsensitively() throws {
        let mounts = root.appendingPathComponent("Volumes", isDirectory: true)
        try FileManager.default.createDirectory(at: mounts.appendingPathComponent("Field Studio"),
                                                withIntermediateDirectories: true)
        XCTAssertEqual(PathLocationResolver.remountedVolume(named: "field studio", in: mounts), "Field Studio")
        XCTAssertEqual(PathLocationResolver.remountedVolume(named: "FIELD STUDIO", in: mounts), "Field Studio")
        XCTAssertNil(PathLocationResolver.remountedVolume(named: "missing", in: mounts))
    }

    /// ZSELECTEDVARIANTS (entity 37 in the measured registry) is a plain link table
    /// (ZSELECTEDINCOLLECTIONS -> ZCOLLECTION, ZSELECTEDVARIANTS -> ZVARIANT); image
    /// deletion must prune the selections that reference its variants.
    func testDeleteImageGraphPrunesSelectedVariantLinks() throws {
        try execute("""
            CREATE TABLE ZSELECTEDVARIANTS (Z_ENT INTEGER, Z_PK INTEGER PRIMARY KEY,
                                           ZSELECTEDINCOLLECTIONS INTEGER, ZSELECTEDVARIANTS INTEGER);
            """)
        let writer = DatabaseWriter(database: database)
        let imageID = try writer.registerImportedImage(uuid: "image", path: "Capture/frame.nef",
                                                       fileName: "frame.nef", copyIntoCatalog: false)
        _ = try writer.createVariant(uuid: "variant", imagePK: imageID)
        let variantID = try XCTUnwrap(
            try DatabaseReader(database: database).fetchVariantRows().first?["Z_PK"] as? Int
        )
        try execute("INSERT INTO ZSELECTEDVARIANTS VALUES (37, 1, 3, \(variantID));")
        try execute("INSERT INTO ZSELECTEDVARIANTS VALUES (37, 2, 3, 999);")

        try writer.deleteImageGraph(uuid: "image")

        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(database, "SELECT ZSELECTEDVARIANTS FROM ZSELECTEDVARIANTS ORDER BY Z_PK;",
                                          -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        var remaining: [Int] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            remaining.append(Int(sqlite3_column_int64(statement, 0)))
        }
        XCTAssertEqual(remaining, [999])
    }

    private func execute(_ query: String) throws {
        guard sqlite3_exec(database, query, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "NativePathLocationTests", code: 1, userInfo: [
                NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))
            ])
        }
    }
}
