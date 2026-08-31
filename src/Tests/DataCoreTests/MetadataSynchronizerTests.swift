import DataCore
import SQLite3
import XCTest

final class MetadataSynchronizerTests: XCTestCase {
    private var database: OpaquePointer?
    private var tempDirectory: URL!
    private let imageUUID = "image-'quoted"
    private let variantUUID = "variant-metadata"

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("metadata-sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        let databaseURL = tempDirectory.appendingPathComponent("session.cosessiondb")
        guard sqlite3_open(databaseURL.path, &database) == SQLITE_OK else {
            throw databaseError()
        }
        try execute(DatabaseSchema.createTablesQuery)

        let writer = DatabaseWriter(database: database)
        let imagePK = try writer.registerImportedImage(
            uuid: imageUUID,
            path: tempDirectory.appendingPathComponent("source.CR3").path,
            fileName: "source.CR3"
        )
        try writer.createVariant(uuid: variantUUID, imagePK: imagePK)
    }

    override func tearDownWithError() throws {
        sqlite3_close(database)
        database = nil
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    func testSyncToSidecarReadsDefaultVariantMetadataAndUpdatesDates() throws {
        let writer = DatabaseWriter(database: database)
        try writer.applyVariantMetadataOverrides(variantUUID: variantUUID, metadata: [
            "ZBASIC_RATING": 4,
            "ZCOLOR_TAG_INDEX": 4,
            "ZCONTACT_CREATOR": "Alice & Bob",
            "ZSTATUS_COPYRIGHTNOTICE": "Studio <2026>",
            "ZCONTENT_DESCRIPTION": "Campaign portrait",
            "ZCONTENT_KEYWORDS": "portrait, studio",
            "ZCONTENT_HEADLINE": "Launch",
            "ZSTATUS_JOBIDENTIFIER": "JOB-42",
            "ZIMAGE_CITY": "Paris",
            "ZIMAGE_STATE": "Ile-de-France",
            "ZIMAGE_COUNTRY": "France",
            "ZIMAGE_ISOCOUNTRYCODE": "FRA",
            "ZIMAGE_LOCATION": "Studio A"
        ])

        let sidecarURL = tempDirectory.appendingPathComponent("source.CR3.xmp")
        try MetadataSynchronizer(database: database).syncToSidecar(
            imageUUID: imageUUID,
            xmpPath: sidecarURL.path
        )

        let parsed = try XMPParser().parseThrowing(xmp: Data(contentsOf: sidecarURL))
        XCTAssertEqual(parsed["rating"] as? Int, 4)
        XCTAssertEqual(parsed["colorTag"] as? String, "Green")
        XCTAssertEqual(parsed["creator"] as? String, "Alice & Bob")
        XCTAssertEqual(parsed["copyright"] as? String, "Studio <2026>")
        XCTAssertEqual(parsed["keywords"] as? [String], ["portrait", "studio"])
        XCTAssertEqual(parsed["headline"] as? String, "Launch")
        XCTAssertEqual(parsed["jobIdentifier"] as? String, "JOB-42")
        XCTAssertEqual(parsed["countryCode"] as? String, "FRA")
        XCTAssertGreaterThan(try scalarDouble(
            "SELECT ZXMPMETADATAMODIFICATIONDATE FROM ZIMAGE WHERE ZIMAGEUUID = 'image-''quoted';"
        ), 0)
        XCTAssertGreaterThan(try scalarDouble(
            "SELECT ZXMPMETADATAMODIFICATIONDATE FROM ZVARIANT WHERE ZVARIANTUUID = 'variant-metadata';"
        ), 0)
    }

    func testSyncFromSidecarUpdatesPresentFieldsWithoutClearingOmittedMetadata() throws {
        let writer = DatabaseWriter(database: database)
        try writer.applyVariantMetadataOverrides(variantUUID: variantUUID, metadata: [
            "ZBASIC_RATING": 5,
            "ZCOLOR_TAG_INDEX": 1,
            "ZSTATUS_COPYRIGHTNOTICE": "Keep this copyright",
            "ZCONTENT_HEADLINE": "Old headline"
        ])
        let sidecarURL = tempDirectory.appendingPathComponent("incoming.xmp")
        let incoming = XMPMetadata(
            rating: 2,
            colorLabel: "Blue",
            creators: ["Incoming Creator"],
            description: "Incoming description",
            headline: "New headline",
            keywords: ["one", "two"],
            city: "Lyon"
        )
        try XMPGenerator.generateXMP(metadata: incoming)
            .write(to: sidecarURL, atomically: true, encoding: .utf8)

        try MetadataSynchronizer(database: database).syncFromSidecar(
            imageUUID: imageUUID,
            xmpPath: sidecarURL.path
        )

        let metadata = try DatabaseReader(database: database).fetchVariantMetadata(uuid: variantUUID)
        XCTAssertEqual(metadata["ZBASIC_RATING"] as? Int, 2)
        XCTAssertEqual(metadata["ZBASIC_LABEL"] as? String, "Blue")
        XCTAssertEqual(metadata["ZCOLOR_TAG_INDEX"] as? Int, 5)
        XCTAssertEqual(metadata["ZCONTACT_CREATOR"] as? String, "Incoming Creator")
        XCTAssertEqual(metadata["ZCONTENT_DESCRIPTION"] as? String, "Incoming description")
        XCTAssertEqual(metadata["ZCONTENT_HEADLINE"] as? String, "New headline")
        XCTAssertEqual(metadata["ZCONTENT_KEYWORDS"] as? String, "one, two")
        XCTAssertEqual(metadata["ZIMAGE_CITY"] as? String, "Lyon")
        XCTAssertEqual(metadata["ZSTATUS_COPYRIGHTNOTICE"] as? String, "Keep this copyright")
    }

    func testMalformedSidecarDoesNotMutateDatabase() throws {
        let writer = DatabaseWriter(database: database)
        try writer.applyVariantMetadataOverrides(
            variantUUID: variantUUID,
            metadata: ["ZBASIC_RATING": 3]
        )
        let sidecarURL = tempDirectory.appendingPathComponent("broken.xmp")
        try "<rdf:RDF>".write(to: sidecarURL, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try MetadataSynchronizer(database: database).syncFromSidecar(
            imageUUID: imageUUID,
            xmpPath: sidecarURL.path
        ))
        let metadata = try DatabaseReader(database: database).fetchVariantMetadata(uuid: variantUUID)
        XCTAssertEqual(metadata["ZBASIC_RATING"] as? Int, 3)
    }

    private func execute(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &message) == SQLITE_OK else {
            let description = message.map { String(cString: $0) } ?? "Unknown SQLite error"
            sqlite3_free(message)
            throw NSError(domain: "MetadataSynchronizerTests", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
        }
    }

    private func scalarDouble(_ sql: String) throws -> Double {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw databaseError() }
        return sqlite3_column_double(statement, 0)
    }

    private func databaseError() -> NSError {
        NSError(
            domain: "MetadataSynchronizerTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: database.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error"]
        )
    }
}
