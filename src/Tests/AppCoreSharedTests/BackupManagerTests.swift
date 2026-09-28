import XCTest
import SQLite3
import DataCore
@testable import AppCoreShared

final class BackupManagerTests: XCTestCase {
    private var rootURL: URL!

    override func setUpWithError() throws {
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupManagerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: rootURL)
    }

    func testSessionBackupCreatesVerifiedIndependentDatabase() throws {
        let sourceURL = rootURL.appendingPathComponent("Wedding.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: sourceURL, for: 0)
        try DataCoreManager.shared.execute(query: "CREATE TABLE BACKUP_SENTINEL (VALUE TEXT);")
        try DataCoreManager.shared.execute(query: "INSERT INTO BACKUP_SENTINEL VALUES ('preserved');")

        let session = try makeSession(type: 0)
        session.name = "Wedding"
        let destination = rootURL.appendingPathComponent("Backups", isDirectory: true)
        let backupURL = try performBackup(session, to: destination)

        XCTAssertEqual(backupURL.pathExtension, "cosessiondb")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertNotNil(session.lastBackupDate)
        XCTAssertEqual(try scalarText("SELECT VALUE FROM BACKUP_SENTINEL;", at: backupURL), "preserved")
        XCTAssertEqual(try scalarText("PRAGMA integrity_check;", at: backupURL), "ok")
    }

    func testCatalogBackupUsesPackageAndAvoidsNameCollisions() throws {
        let catalog = rootURL.appendingPathComponent("Travel.cocatalog", isDirectory: true)
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
        let sourceURL = catalog.appendingPathComponent("Travel.cocatalogdb")
        try DataCoreManager.shared.createDatabase(at: sourceURL, for: 1)

        let session = try makeSession(type: 1)
        session.name = "Travel"
        let destination = rootURL.appendingPathComponent("Backups", isDirectory: true)
        let first = try performBackup(session, to: destination)
        let second = try performBackup(session, to: destination)

        XCTAssertEqual(first.pathExtension, "cocatalog")
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.appendingPathComponent("Travel.cocatalogdb").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.appendingPathComponent("Travel.cocatalogdb").path))
    }

    func testBackupRejectsAnotherDocumentWithSameType() throws {
        let sourceURL = rootURL.appendingPathComponent("Primary.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: sourceURL, for: 0)
        let otherSession = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        let destination = rootURL.appendingPathComponent("Backups", isDirectory: true)

        XCTAssertThrowsError(try performBackup(otherSession, to: destination)) { error in
            XCTAssertEqual(error as? BackupError, .documentTypeMismatch)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testSessionHydratesDatabaseDocumentIdentity() throws {
        let sourceURL = rootURL.appendingPathComponent("Hydration.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: sourceURL, for: 0)
        let info = try DataCoreManager.shared.reader().fetchSessionInfo()

        let session = SessionBase(dictionary: info, context: nil)
        XCTAssertEqual(session.documentUUID, info["ZDOCUMENTUUID"] as? String)
        XCTAssertEqual(session.documentType, 0)

        let catalog = rootURL.appendingPathComponent("Hydration.cocatalogdb")
        try DataCoreManager.shared.createDatabase(at: catalog, for: 1)
        let catalogInfo = try DataCoreManager.shared.reader().fetchSessionInfo()
        let catalogSession = SessionBase(dictionary: catalogInfo, context: nil)
        XCTAssertEqual(catalogSession.documentUUID, catalogInfo["ZDOCUMENTUUID"] as? String)
        XCTAssertEqual(catalogSession.documentType, 1)
        XCTAssertTrue(catalogSession.isCatalog)
    }

    private func makeSession(type: Int16) throws -> SessionBase {
        let info = try DataCoreManager.shared.reader().fetchSessionInfo()
        let uuid = try XCTUnwrap(info["ZDOCUMENTUUID"] as? String)
        return SessionBase(documentUUID: uuid, type: type, context: nil)
    }

    private func performBackup(_ session: SessionBase, to destination: URL) throws -> URL {
        let completed = expectation(description: "backup")
        var result: Result<URL, Error>?
        BackupManager.shared.performBackup(for: session, to: destination) {
            result = $0
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
        guard let result else {
            XCTFail("Missing backup result")
            throw BackupError.unreadableBackup
        }
        return try result.get()
    }

    private func scalarText(_ query: String, at url: URL) throws -> String? {
        var database: OpaquePointer?
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let database else {
            throw BackupError.unreadableBackup
        }
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw BackupError.sqlite(String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: value)
    }
}
