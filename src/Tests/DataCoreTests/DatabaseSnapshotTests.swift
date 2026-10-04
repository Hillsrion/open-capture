import DataCore
import Foundation
import SQLite3
import XCTest

final class DatabaseSnapshotTests: XCTestCase {
    private var root: URL!
    private var sourceURL: URL!
    private var source: OpaquePointer!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DatabaseSnapshot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sourceURL = root.appendingPathComponent("source.sqlite")
        source = try open(sourceURL)
        try execute(source, "CREATE TABLE records (id INTEGER PRIMARY KEY, payload BLOB, custom TEXT);")
        try execute(source, "INSERT INTO records VALUES (1, X'0001FF00', 'committed');")
    }

    override func tearDownWithError() throws {
        XCTAssertEqual(sqlite3_close(source), SQLITE_OK)
        source = nil
        try FileManager.default.removeItem(at: root)
    }

    func testPreservesArbitrarySchemaColumnsBlobsTriggersAndDatabaseMetadata() throws {
        try execute(source, """
            ALTER TABLE records ADD COLUMN future_value REAL DEFAULT 4.25;
            CREATE TABLE audit (record_id INTEGER, raw BLOB);
            CREATE INDEX custom_index ON records (custom);
            CREATE VIEW custom_view AS SELECT custom, payload, future_value FROM records;
            CREATE TRIGGER custom_trigger AFTER INSERT ON records
            BEGIN INSERT INTO audit VALUES (new.id, new.payload); END;
            CREATE TABLE opaque (key TEXT PRIMARY KEY, data BLOB) WITHOUT ROWID;
            INSERT INTO opaque VALUES ('settings', X'0000FEFF7F00');
            INSERT INTO records VALUES (2, zeroblob(1048576), NULL, -0.5);
            PRAGMA user_version=407;
            PRAGMA application_id=1128354388;
            """)
        let expectedSchema = try text(source, "SELECT group_concat(sql, '|') FROM (SELECT sql FROM sqlite_master ORDER BY name);")
        let destination = root.appendingPathComponent("export.sqlite")
        try DatabaseSnapshot.copy(from: source, to: destination)
        let snapshot = try open(destination)
        defer { sqlite3_close(snapshot) }
        XCTAssertEqual(try text(snapshot, "SELECT group_concat(sql, '|') FROM (SELECT sql FROM sqlite_master ORDER BY name);"), expectedSchema)
        XCTAssertEqual(try text(snapshot, "SELECT hex(payload) FROM records WHERE id=1;"), "0001FF00")
        XCTAssertEqual(try text(snapshot, "SELECT length(payload) FROM records WHERE id=2;"), "1048576")
        XCTAssertEqual(try text(snapshot, "SELECT future_value FROM records WHERE id=1;"), "4.25")
        XCTAssertEqual(try text(snapshot, "SELECT custom IS NULL FROM records WHERE id=2;"), "1")
        XCTAssertEqual(try text(snapshot, "SELECT hex(data) FROM opaque;"), "0000FEFF7F00")
        XCTAssertEqual(try text(snapshot, "PRAGMA user_version;"), "407")
        XCTAssertEqual(try text(snapshot, "PRAGMA application_id;"), "1128354388")
        XCTAssertEqual(try text(snapshot, "PRAGMA integrity_check;"), "ok")
        try execute(snapshot, "INSERT INTO records(id, payload) VALUES (3, X'FE0001');")
        XCTAssertEqual(try text(snapshot, "SELECT hex(raw) FROM audit WHERE record_id=3;"), "FE0001")
        XCTAssertEqual(try text(source, "SELECT COUNT(*) FROM audit;"), "1")
    }

    func testCopiesCommittedWALRowsFromAnotherConnectionAndKeepsSourceWritable() throws {
        XCTAssertEqual(try text(source, "PRAGMA journal_mode=WAL;"), "wal")
        try execute(source, "PRAGMA wal_autocheckpoint=0;")
        let writer = try open(sourceURL)
        defer { sqlite3_close(writer) }
        try execute(writer, "PRAGMA wal_autocheckpoint=0; INSERT INTO records VALUES (2, X'FF0002', 'wal');")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path + "-wal"))
        let destination = root.appendingPathComponent("export.sqlite")
        try DatabaseSnapshot.copy(from: source, to: destination)
        XCTAssertEqual(try text(source, "PRAGMA journal_mode;"), "wal")
        XCTAssertEqual(sqlite3_get_autocommit(source), 1)
        try execute(source, "INSERT INTO records VALUES (3, X'03', 'after export');")
        // Copy just the database to a different directory to prove no WAL companion is needed.
        let moved = root.appendingPathComponent("standalone.sqlite")
        try FileManager.default.copyItem(at: destination, to: moved)
        let snapshot = try open(moved)
        XCTAssertEqual(try text(snapshot, "SELECT COUNT(*) FROM records;"), "2")
        XCTAssertEqual(try text(snapshot, "SELECT hex(payload) FROM records WHERE id=2;"), "FF0002")
        XCTAssertEqual(try text(snapshot, "PRAGMA journal_mode;"), "delete")
        XCTAssertEqual(sqlite3_close(snapshot), SQLITE_OK)
        let reopened = try open(moved)
        defer { sqlite3_close(reopened) }
        XCTAssertEqual(try text(reopened, "PRAGMA integrity_check;"), "ok")
        XCTAssertEqual(try text(source, "SELECT COUNT(*) FROM records;"), "3")
        try assertNoExportArtifacts(except: ["source.sqlite", "source.sqlite-wal", "source.sqlite-shm", "export.sqlite", "standalone.sqlite"])
    }

    func testExistingDestinationIsNeverOverwritten() throws {
        let destination = root.appendingPathComponent("export.sqlite")
        let bytes = Data("keep this document".utf8)
        try bytes.write(to: destination)
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: destination))
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        try assertNoExportArtifacts(except: ["source.sqlite", "export.sqlite"])
    }

    func testWALSnapshotExcludesAnotherConnectionsUncommittedRows() throws {
        try execute(source, "PRAGMA journal_mode=WAL;")
        let writer = try open(sourceURL)
        defer { sqlite3_close(writer) }
        try execute(writer, "BEGIN IMMEDIATE; INSERT INTO records VALUES (2, X'02', 'pending');")
        defer { sqlite3_exec(writer, "ROLLBACK;", nil, nil, nil) }
        let destination = root.appendingPathComponent("export.sqlite")
        try DatabaseSnapshot.copy(from: source, to: destination)
        let snapshot = try open(destination)
        defer { sqlite3_close(snapshot) }
        XCTAssertEqual(try text(snapshot, "SELECT COUNT(*) FROM records;"), "1")
        XCTAssertEqual(try text(writer, "SELECT COUNT(*) FROM records;"), "2")
        XCTAssertEqual(sqlite3_get_autocommit(writer), 0)
    }

    func testExistingDirectoryAndDanglingSymlinkArePreserved() throws {
        let directory = root.appendingPathComponent("directory")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("missing"))
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: directory))
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: link))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), root.appendingPathComponent("missing").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }

    func testSourcePathAndAliasesAreRejectedWithoutChangingSource() throws {
        let link = root.appendingPathComponent("source-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: sourceURL)
        for destination in [sourceURL!, link] {
            XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: destination))
        }
        XCTAssertEqual(try text(source, "SELECT hex(payload) FROM records;"), "0001FF00")
        try execute(source, "UPDATE records SET custom='still writable';")
    }

    func testSourceHardLinkDestinationIsRejectedAndPreserved() throws {
        let separateURL = root.appendingPathComponent("separate.sqlite")
        let separate = try open(separateURL)
        try execute(separate, "CREATE TABLE data (raw BLOB); INSERT INTO data VALUES (X'00FF');")
        XCTAssertEqual(sqlite3_close(separate), SQLITE_OK)
        let before = try Data(contentsOf: separateURL)
        let hardLink = root.appendingPathComponent("source-hard-link")
        try FileManager.default.linkItem(at: separateURL, to: hardLink)
        let database = try open(separateURL)
        defer { sqlite3_close(database) }
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: database, to: hardLink))
        XCTAssertEqual(try Data(contentsOf: separateURL), before)
        XCTAssertEqual(try Data(contentsOf: hardLink), before)
    }

    func testRenamedSourceWithReplacementDatabaseIsRejectedWithoutTouchingEither() throws {
        let renamed = root.appendingPathComponent("original.sqlite")
        let originalBytes = try Data(contentsOf: sourceURL)
        let originalChanges = sqlite3_total_changes(source)
        try FileManager.default.moveItem(at: sourceURL, to: renamed)
        let replacement = try open(sourceURL)
        defer { sqlite3_close(replacement) }
        try execute(replacement, "CREATE TABLE replacement (value TEXT); INSERT INTO replacement VALUES ('different database');")
        let replacementBytes = try Data(contentsOf: sourceURL)
        let destination = root.appendingPathComponent("export.sqlite")

        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: destination)) { error in
            let code = (error as NSError).code
            XCTAssertTrue(code == Int(SQLITE_CANTOPEN) || code & 0xff == Int(SQLITE_IOERR))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try Data(contentsOf: renamed), originalBytes)
        XCTAssertEqual(try Data(contentsOf: sourceURL), replacementBytes)
        XCTAssertEqual(try text(replacement, "SELECT value FROM replacement;"), "different database")
        try execute(replacement, "INSERT INTO replacement VALUES ('still writable');")
        XCTAssertEqual(sqlite3_total_changes(source), originalChanges)
        XCTAssertEqual(sqlite3_get_autocommit(source), 1)
        XCTAssertEqual(sqlite3_db_readonly(source, "main"), 0)
        try assertNoExportArtifacts(except: ["original.sqlite", "source.sqlite"])
    }

    func testUnlinkedSourceIsRejectedWithoutRecreatingSourceOrPublishingSnapshot() throws {
        let originalChanges = sqlite3_total_changes(source)
        let originalFilename = String(cString: sqlite3_db_filename(source, "main"))
        try FileManager.default.removeItem(at: sourceURL)
        let destination = root.appendingPathComponent("export.sqlite")

        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: destination)) { error in
            let code = (error as NSError).code
            XCTAssertTrue(code == Int(SQLITE_CANTOPEN) || code & 0xff == Int(SQLITE_IOERR))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(sqlite3_total_changes(source), originalChanges)
        XCTAssertEqual(sqlite3_get_autocommit(source), 1)
        XCTAssertEqual(sqlite3_db_readonly(source, "main"), 0)
        XCTAssertEqual(String(cString: sqlite3_db_filename(source, "main")), originalFilename)
        try assertNoExportArtifacts(except: [])
    }

    func testUnsupportedFileIdentityControlFailsClosed() throws {
        try withIdentityControl(failingOn: 1, failureCode: SQLITE_NOTFOUND) {
            XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: root.appendingPathComponent("export.sqlite"))) { error in
                XCTAssertEqual((error as NSError).code, Int(SQLITE_NOTFOUND))
            }
        }
        XCTAssertEqual(try text(source, "SELECT custom FROM records;"), "committed")
        try execute(source, "UPDATE records SET custom='still writable';")
        try assertNoExportArtifacts(except: ["source.sqlite"])
    }

    func testMovedSignalAfterReaderOpenAndBackupCleansReservedDestination() throws {
        // Inject the native VFS signal at each identity checkpoint, deterministically.
        // Check 3 is just after reader open, 4 after backup, and 5 before publication.
        for checkpoint in [3, 4, 5] {
            try withIdentityControl(failingOn: checkpoint, failureCode: SQLITE_OK) {
                XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: root.appendingPathComponent("export.sqlite"))) { error in
                    XCTAssertEqual((error as NSError).code, Int(SQLITE_CANTOPEN))
                }
                XCTAssertEqual(Self.identityCheckCount, checkpoint)
            }
            try assertNoExportArtifacts(except: ["source.sqlite"])
            XCTAssertEqual(try text(source, "SELECT custom FROM records;"), "committed")
        }
        try execute(source, "UPDATE records SET custom='still writable';")
    }

    func testRejectsActiveTransactionsWithoutCommittingOrRollingBack() throws {
        for begin in ["BEGIN;", "BEGIN IMMEDIATE;", "SAVEPOINT export_test;"] {
            try execute(source, begin)
            try execute(source, "INSERT INTO records VALUES (2, X'02', 'uncommitted');")
            let destination = root.appendingPathComponent("export.sqlite")
            XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: destination))
            XCTAssertEqual(sqlite3_get_autocommit(source), 0)
            XCTAssertEqual(try text(source, "SELECT COUNT(*) FROM records;"), "2")
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            try execute(source, "ROLLBACK;")
            XCTAssertEqual(try text(source, "SELECT COUNT(*) FROM records;"), "1")
        }
        let destination = root.appendingPathComponent("after-rollback.sqlite")
        try DatabaseSnapshot.copy(from: source, to: destination)
        let snapshot = try open(destination)
        defer { sqlite3_close(snapshot) }
        XCTAssertEqual(try text(snapshot, "SELECT COUNT(*) FROM records;"), "1")
    }

    func testRejectsExplicitReadTransactionEvenBeforeAnyWrite() throws {
        try execute(source, "BEGIN; SELECT * FROM records;")
        defer { sqlite3_exec(source, "ROLLBACK;", nil, nil, nil) }
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: root.appendingPathComponent("export.sqlite")))
        XCTAssertEqual(sqlite3_get_autocommit(source), 0)
    }

    func testRejectsImplicitWriteTransactionWithAutocommitEnabled() throws {
        let statement = try prepare(source, "INSERT INTO records VALUES (2, X'02', 'pending') RETURNING id;")
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(sqlite3_get_autocommit(source), 1)
        XCTAssertEqual(sqlite3_txn_state(source, "main"), SQLITE_TXN_WRITE)
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: root.appendingPathComponent("export.sqlite")))
        XCTAssertEqual(sqlite3_txn_state(source, "main"), SQLITE_TXN_WRITE)
    }

    func testBusySourceFailsPromptlyAndRemovesOnlyOwnedArtifacts() throws {
        let blocker = try open(sourceURL)
        defer { sqlite3_close(blocker) }
        try execute(blocker, "BEGIN EXCLUSIVE; UPDATE records SET custom='not committed';")
        defer { sqlite3_exec(blocker, "ROLLBACK;", nil, nil, nil) }
        let before = ProcessInfo.processInfo.systemUptime
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: root.appendingPathComponent("export.sqlite"))) { error in
            XCTAssertEqual((error as NSError).code, Int(SQLITE_BUSY))
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - before, 2)
        try assertNoExportArtifacts(except: ["source.sqlite", "source.sqlite-journal"])
        XCTAssertEqual(sqlite3_get_autocommit(source), 1)
    }

    func testDoesNotReplaceOrInvokeSourceBusyHandler() throws {
        var calls: Int32 = 0
        try withUnsafeMutablePointer(to: &calls) { context in
            sqlite3_busy_handler(source, { context, _ in
                context?.assumingMemoryBound(to: Int32.self).pointee += 1
                return 0
            }, context)
            defer { sqlite3_busy_handler(source, nil, nil) }
            let blocker = try open(sourceURL)
            defer { sqlite3_close(blocker) }
            try execute(blocker, "BEGIN EXCLUSIVE;")
            defer { sqlite3_exec(blocker, "ROLLBACK;", nil, nil, nil) }
            XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: root.appendingPathComponent("export.sqlite")))
            XCTAssertEqual(context.pointee, 0)
            XCTAssertEqual(sqlite3_exec(source, "SELECT * FROM records;", nil, nil, nil), SQLITE_BUSY)
            XCTAssertEqual(context.pointee, 1)
        }
    }

    func testConcurrentCopiesReserveDestinationExclusively() throws {
        let first = try open(sourceURL)
        let second = try open(sourceURL)
        defer { sqlite3_close(first); sqlite3_close(second) }
        let destination = root.appendingPathComponent("export.sqlite")
        let outcomes = Outcomes()
        let group = DispatchGroup()
        for database in [first, second] {
            group.enter()
            DispatchQueue.global().async {
                defer { group.leave() }
                do {
                    try DatabaseSnapshot.copy(from: database, to: destination)
                    outcomes.record(nil)
                } catch { outcomes.record(error) }
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(outcomes.successes, 1)
        XCTAssertEqual(outcomes.errors.count, 1)
        let snapshot = try open(destination)
        defer { sqlite3_close(snapshot) }
        XCTAssertEqual(try text(snapshot, "SELECT COUNT(*) FROM records;"), "1")
        try assertNoExportArtifacts(except: ["source.sqlite", "export.sqlite"])
    }

    func testErrorCleanupPreservesReplacementDestinationAndUnownedSidecars() throws {
        let blocker = try open(sourceURL)
        defer { sqlite3_close(blocker) }
        try execute(blocker, "BEGIN EXCLUSIVE;")
        defer { sqlite3_exec(blocker, "ROLLBACK;", nil, nil, nil) }
        let destination = root.appendingPathComponent("export.sqlite")
        let database = source!
        let outcomes = Outcomes()
        let done = expectation(description: "bounded backup failure")
        DispatchQueue.global().async {
            defer { done.fulfill() }
            do {
                try DatabaseSnapshot.copy(from: database, to: destination)
                outcomes.record(nil)
            } catch { outcomes.record(error) }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        while !FileManager.default.fileExists(atPath: destination.path),
              ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.001)
        }
        let bytes = Data("replacement owned by someone else".utf8)
        // Atomic replacement ensures the path has a different inode from the reserved file.
        try bytes.write(to: destination, options: .atomic)
        let sidecar = URL(fileURLWithPath: destination.path + "-wal")
        try bytes.write(to: sidecar)
        wait(for: [done], timeout: 3)
        XCTAssertEqual(outcomes.errors.count, 1)
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        XCTAssertEqual(try Data(contentsOf: sidecar), bytes)
        try assertNoExportArtifacts(except: ["source.sqlite", "export.sqlite", "export.sqlite-wal"])
    }

    func testExistingSidecarsIncludingDanglingLinksArePreserved() throws {
        let destination = root.appendingPathComponent("export.sqlite")
        for suffix in ["-journal", "-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: destination.path + suffix)
            let bytes = Data("not owned by snapshot".utf8)
            try bytes.write(to: sidecar)
            XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: destination))
            XCTAssertEqual(try Data(contentsOf: sidecar), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            try FileManager.default.removeItem(at: sidecar)
        }
        let dangling = URL(fileURLWithPath: destination.path + "-wal")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: root.appendingPathComponent("absent"))
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: destination))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: dangling.path), root.appendingPathComponent("absent").path)
    }

    func testBackupErrorCleansReservedFileAndStagingDirectory() throws {
        let corruptURL = root.appendingPathComponent("corrupt.sqlite")
        let bytes = Data("not a SQLite database".utf8)
        try bytes.write(to: corruptURL)
        let corrupt = try open(corruptURL)
        defer { sqlite3_close(corrupt) }
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: corrupt, to: root.appendingPathComponent("export.sqlite")))
        XCTAssertEqual(try Data(contentsOf: corruptURL), bytes)
        try assertNoExportArtifacts(except: ["source.sqlite", "corrupt.sqlite"])
    }

    func testInMemorySourceAndNonDefaultPageSize() throws {
        var memory: OpaquePointer?
        XCTAssertEqual(sqlite3_open(":memory:", &memory), SQLITE_OK)
        let database = try XCTUnwrap(memory)
        defer { sqlite3_close(database) }
        try execute(database, "PRAGMA page_size=8192; CREATE TABLE settings (raw BLOB); INSERT INTO settings VALUES (X'00FF00');")
        let destination = root.appendingPathComponent("export.sqlite")
        try DatabaseSnapshot.copy(from: database, to: destination)
        let snapshot = try open(destination)
        defer { sqlite3_close(snapshot) }
        XCTAssertEqual(try text(snapshot, "PRAGMA page_size;"), "8192")
        XCTAssertEqual(try text(snapshot, "SELECT hex(raw) FROM settings;"), "00FF00")
    }

    func testReadOnlySourceRemainsOpen() throws {
        let reader = try open(sourceURL, flags: SQLITE_OPEN_READONLY)
        defer { sqlite3_close(reader) }
        try DatabaseSnapshot.copy(from: reader, to: root.appendingPathComponent("export.sqlite"))
        XCTAssertEqual(try text(reader, "SELECT COUNT(*) FROM records;"), "1")
        XCTAssertEqual(sqlite3_db_readonly(reader, "main"), 1)
    }

    func testRejectsRemoteURLAndMissingParentWithoutCreatingFiles() throws {
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: XCTUnwrap(URL(string: "https://example.com/export.sqlite"))))
        XCTAssertThrowsError(try DatabaseSnapshot.copy(from: source, to: root.appendingPathComponent("absent/export.sqlite")))
        try assertNoExportArtifacts(except: ["source.sqlite"])
    }

    private func open(_ url: URL, flags: Int32 = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX) throws -> OpaquePointer {
        var database: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &database, flags, nil)
        guard result == SQLITE_OK, let database else {
            if let database { sqlite3_close(database) }
            throw NSError(domain: "DatabaseSnapshotTests", code: Int(result))
        }
        return database
    }

    private func execute(_ database: OpaquePointer, _ sql: String) throws {
        let result = sqlite3_exec(database, sql, nil, nil, nil)
        guard result == SQLITE_OK else {
            throw NSError(domain: "DatabaseSnapshotTests", code: Int(result),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))])
        }
    }

    private func prepare(_ database: OpaquePointer, _ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            throw NSError(domain: "DatabaseSnapshotTests", code: Int(result),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))])
        }
        return statement
    }

    private func text(_ database: OpaquePointer, _ sql: String) throws -> String {
        let statement = try prepare(database, sql)
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else {
            throw NSError(domain: "DatabaseSnapshotTests", code: Int(result))
        }
        return String(cString: value)
    }

    private func assertNoExportArtifacts(except names: Set<String>, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)), names, file: file, line: line)
    }

    private static let identityControlLock = NSLock()
    private static var identityCheckCount = 0
    private static var failingIdentityCheck = 0
    private static var identityFailureCode: Int32 = SQLITE_OK

    private func withIdentityControl(failingOn check: Int, failureCode: Int32, body: () throws -> Void) throws {
        Self.identityControlLock.lock()
        defer { Self.identityControlLock.unlock() }
        Self.identityCheckCount = 0
        Self.failingIdentityCheck = check
        Self.identityFailureCode = failureCode
        var pointer: UnsafeMutablePointer<sqlite3_file>?
        XCTAssertEqual(sqlite3_file_control(source, "main", SQLITE_FCNTL_FILE_POINTER, &pointer), SQLITE_OK)
        let file = try XCTUnwrap(pointer)
        let original = try XCTUnwrap(file.pointee.pMethods)
        var methods = original.pointee
        methods.xFileControl = { _, operation, argument in
            guard operation == SQLITE_FCNTL_HAS_MOVED else { return SQLITE_NOTFOUND }
            DatabaseSnapshotTests.identityCheckCount += 1
            let fails = DatabaseSnapshotTests.identityCheckCount == DatabaseSnapshotTests.failingIdentityCheck
            argument?.assumingMemoryBound(to: Int32.self).pointee = fails ? 1 : 0
            return fails ? DatabaseSnapshotTests.identityFailureCode : SQLITE_OK
        }
        try withUnsafePointer(to: &methods) { replacement in
            file.pointee.pMethods = replacement
            defer { file.pointee.pMethods = original }
            try body()
        }
    }

    private final class Outcomes: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var successes = 0
        private(set) var errors: [Error] = []

        func record(_ error: Error?) {
            lock.lock()
            defer { lock.unlock() }
            if let error { errors.append(error) } else { successes += 1 }
        }
    }
}
