import DataCore
import SQLite3
import XCTest

final class EntityRegistryTests: XCTestCase {
    private var database: OpaquePointer?
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("entity-registry-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        sqlite3_close(database)
        database = nil
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    func testCreateProjectSeedsMeasuredEntityRegistry() throws {
        let url = tempDirectory.appendingPathComponent("registry.cosessiondb")
        try DatabaseProjectManager.shared.createProject(at: url, type: .session)

        try openDatabase(at: url)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM ZENTITIES;"), 48)
        // Spot-check ids the rest of the port relies on (measured 16.7 registry).
        XCTAssertEqual(try scalarInt("SELECT Z_ENT FROM ZENTITIES WHERE ZNAME = 'Sidecar';"), 29)
        XCTAssertEqual(try scalarInt("SELECT Z_ENT FROM ZENTITIES WHERE ZNAME = 'CloneLayer';"), 43)
        XCTAssertEqual(try scalarInt("SELECT Z_ENT FROM ZENTITIES WHERE ZNAME = 'PathLocation';"), 38)
        XCTAssertEqual(try scalarInt("SELECT Z_ENT FROM ZENTITIES WHERE ZNAME = 'LocalAdjustmentsLayer';"), 23)
        XCTAssertEqual(try scalarInt("SELECT Z_ENT FROM ZENTITIES WHERE ZNAME = 'ProjectCollection';"), 7)
        XCTAssertEqual(try scalarInt("SELECT Z_ENT FROM ZENTITIES WHERE ZNAME = 'VersionInfo';"), 32)
        XCTAssertEqual(try scalarInt("SELECT Z_ENT FROM ZENTITIES WHERE ZNAME = 'DocumentContent';"), 34)
        // The measured registry is not contiguous: 14 and 33 are absent.
        XCTAssertNil(try optionalScalarInt("SELECT Z_ENT FROM ZENTITIES WHERE ZNAME = 'KeywordTags';"))
        XCTAssertFalse(try entityIds().contains(14))
        XCTAssertFalse(try entityIds().contains(33))

        XCTAssertEqual(EntityIdentifiers.identifier(named: "CloneLayer", in: database), 43)
        XCTAssertEqual(EntityIdentifiers.identifier(named: "Sidecar", in: database), 29)
    }

    func testCreateProjectWritesMeasuredVersionRowAndNullSingletonEntity() throws {
        let url = tempDirectory.appendingPathComponent("version.cosessiondb")
        try DatabaseProjectManager.shared.createProject(at: url, type: .session, author: "Sarah")

        try openDatabase(at: url)
        XCTAssertEqual(try scalarInt("SELECT ZVERSION FROM ZVERSIONINFO;"), 1650)
        XCTAssertEqual(try scalarInt("SELECT ZCOMPATIBLEVERSION FROM ZVERSIONINFO;"), 1650)
        XCTAssertEqual(try scalarText("SELECT ZCOMPATIBILITY FROM ZVERSIONINFO;"),
                       "9.0.0 Mac / 9.0.0 Win / 0.1.0 iOS")
        XCTAssertEqual(try scalarText("SELECT ZFORMAT FROM ZVERSIONINFO;"), "16.5.9.7 Studio Mac")
        XCTAssertEqual(try scalarText("SELECT ZAUTHOR FROM ZVERSIONINFO;"), "Sarah")
        // The original leaves Z_ENT empty on the document-content singleton.
        XCTAssertNil(try optionalScalarInt("SELECT Z_ENT FROM ZDOCUMENTCONTENT;"))
        XCTAssertEqual(try scalarInt("SELECT ZDOCUMENTTYPE FROM ZDOCUMENTCONTENT;"), 0)

        let info = try DatabaseReader(database: database).getVersionInfo()
        XCTAssertEqual(info.version, 1650)
        XCTAssertEqual(info.compatibleVersion, 1650)
        XCTAssertEqual(info.author, "Sarah")
        XCTAssertEqual(info.format, "16.5.9.7 Studio Mac")
    }

    func testValidateSidecarEntityIdResolvesFromDocumentRegistry() throws {
        try openFreshSchemaDatabase()
        // A foreign schema version where Sidecar is entity 31, not 29.
        try execute("INSERT INTO ZENTITIES (Z_ENT, ZNAME) VALUES (31, 'Sidecar');")
        try execute("INSERT INTO ZSIDECAR (Z_ENT, Z_PK, ZIMAGE, ZPATH, ZTYPE, ZLASTSYNCDATE) VALUES (31, 1, NULL, 'a.xmp', 0, 0);")
        try execute("INSERT INTO ZSIDECAR (Z_ENT, Z_PK, ZIMAGE, ZPATH, ZTYPE, ZLASTSYNCDATE) VALUES (29, 2, NULL, 'b.xmp', 0, 0);")
        try execute("INSERT INTO ZSIDECAR (Z_ENT, Z_PK, ZIMAGE, ZPATH, ZTYPE, ZLASTSYNCDATE) VALUES (12, 3, NULL, 'c.xmp', 0, 0);")

        try MetadataSynchronizer(database: database).validateSidecars()

        XCTAssertEqual(try sidecarEntities().sorted(), [31, 31, 31])
        XCTAssertEqual(EntityIdentifiers.identifier(named: "Sidecar", in: database), 31)
    }

    func testValidateSidecarEntityIdFallsBackToNativeRegistryWithoutZENTITIES() throws {
        try openFreshSchemaDatabase()
        try execute("DROP TABLE ZENTITIES;")
        try execute("INSERT INTO ZSIDECAR (Z_ENT, Z_PK, ZIMAGE, ZPATH, ZTYPE, ZLASTSYNCDATE) VALUES (29, 1, NULL, 'a.xmp', 0, 0);")
        try execute("INSERT INTO ZSIDECAR (Z_ENT, Z_PK, ZIMAGE, ZPATH, ZTYPE, ZLASTSYNCDATE) VALUES (12, 2, NULL, 'b.xmp', 0, 0);")

        try MetadataSynchronizer(database: database).validateSidecars()

        XCTAssertEqual(try sidecarEntities().sorted(), [29, 29])
        XCTAssertEqual(EntityIdentifiers.identifier(named: "Sidecar", in: database), 29)
        // Native rows are left untouched when they already match.
        XCTAssertEqual(EntityIdentifiers.native["Sidecar"], 29)
    }

    // MARK: - Helpers

    private func openDatabase(at url: URL) throws {
        guard sqlite3_open(url.path, &database) == SQLITE_OK else {
            XCTFail("Failed to open \(url.path)")
            return
        }
    }

    /// Builds a reconstructed document with the seeded schema but no registry rows,
    /// mimicking documents written before ZENTITIES was seeded.
    private func openFreshSchemaDatabase() throws {
        let url = tempDirectory.appendingPathComponent("schema.cosessiondb")
        try openDatabase(at: url)
        try execute(DatabaseSchema.createTablesQuery)
    }

    private func sidecarEntities() throws -> [Int] {
        var statement: OpaquePointer?
        let query = "SELECT Z_ENT FROM ZSIDECAR ORDER BY Z_PK;"
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }
        var results: [Int] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            results.append(Int(sqlite3_column_int64(statement, 0)))
        }
        return results
    }

    private func entityIds() throws -> Set<Int> {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT Z_ENT FROM ZENTITIES;", -1, &statement, nil) == SQLITE_OK,
              let statement else { throw databaseError() }
        defer { sqlite3_finalize(statement) }
        var results: Set<Int> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            results.insert(Int(sqlite3_column_int64(statement, 0)))
        }
        return results
    }

    private func scalarInt(_ sql: String) throws -> Int {
        guard let value = try optionalScalarInt(sql) else { throw databaseError() }
        return value
    }

    private func optionalScalarInt(_ sql: String) throws -> Int? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        if sqlite3_column_type(statement, 0) == SQLITE_NULL { return nil }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func scalarText(_ sql: String) throws -> String {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw databaseError() }
        return sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? ""
    }

    private func execute(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &message) == SQLITE_OK else {
            let description = message.map { String(cString: $0) } ?? "Unknown SQLite error"
            sqlite3_free(message)
            throw databaseError(description)
        }
    }

    private func databaseError(_ description: String? = nil) -> NSError {
        NSError(
            domain: "EntityRegistryTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey:
                description ?? database.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error"]
        )
    }
}
