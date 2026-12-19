import CryptoKit
import Darwin
import Foundation
import SQLite3

/// One journal per document. The SQL decision is recorded in the same
/// transaction as the adjustments, without adding a table to a native schema.
/// SQLite rolls the settings date back on an interrupted COMMIT, including WAL.
package final class AdjustmentRecovery {
    private struct Stamp: Codable, Equatable {
        let row: Int64
        let image: String
        let date: Double?

        static func read(_ db: OpaquePointer, variant: String) throws -> Self {
            var statement: OpaquePointer?
            let query = """
                SELECT i.Z_PK, i.ZIMAGEUUID, i.ZSETTINGSMODIFICATIONDATE
                FROM main.ZIMAGE i JOIN main.ZVARIANT v ON v.ZIMAGE=i.Z_PK WHERE v.ZVARIANTUUID=?;
                """
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK, let statement else {
                throw adjustmentRecoveryError("The document has no supported settings modification date.")
            }
            defer { sqlite3_finalize(statement) }
            return try variant.withCString { text in
                defer { sqlite3_clear_bindings(statement) }
                guard sqlite3_bind_text(statement, 1, text, -1, nil) == SQLITE_OK,
                      sqlite3_step(statement) == SQLITE_ROW, let uuid = sqlite3_column_text(statement, 1),
                      [SQLITE_NULL, SQLITE_INTEGER, SQLITE_FLOAT].contains(sqlite3_column_type(statement, 2)) else {
                    throw adjustmentRecoveryError("Cannot identify the image whose adjustments were edited.")
                }
                let result = Self(row: sqlite3_column_int64(statement, 0), image: String(cString: uuid),
                                  date: sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 2))
                guard sqlite3_step(statement) == SQLITE_DONE, result.date?.isFinite != false else {
                    throw adjustmentRecoveryError("Ambiguous image or invalid settings date.")
                }
                return result
            }
        }

        func advance(_ db: OpaquePointer) throws -> Self {
            let time = Date().timeIntervalSince1970
            let next = date == time ? time.nextUp : time
            var statement: OpaquePointer?
            let update = "UPDATE main.ZIMAGE SET ZSETTINGSMODIFICATIONDATE=? WHERE Z_PK=?;"
            guard sqlite3_prepare_v2(db, update, -1, &statement, nil) == SQLITE_OK, let statement else {
                throw adjustmentRecoveryError("Cannot update the settings date.")
            }
            defer { sqlite3_finalize(statement) }
            guard sqlite3_bind_double(statement, 1, next) == SQLITE_OK,
                  sqlite3_bind_int64(statement, 2, row) == SQLITE_OK, sqlite3_step(statement) == SQLITE_DONE,
                  sqlite3_changes(db) == 1 else { throw adjustmentRecoveryError("Cannot record the settings date.") }
            return Self(row: row, image: image, date: next)
        }
    }

    private struct Record: Codable {
        let database: AdjustmentPublication.Identity
        let variant: String
        let before: Stamp
        let after: Stamp
        let files: [AdjustmentPublication]
    }

    private struct Store {
        let directory: URL
        let name: String
        let database: AdjustmentPublication.Identity

        init(_ db: OpaquePointer) throws {
            // Opening and closing a second descriptor on a SQLite database
            // would release the process's POSIX locks. Use lstat only.
            guard let filename = sqlite3_db_filename(db, "main"), let canonical = realpath(filename, nil) else {
                throw adjustmentRecoveryError("Cannot resolve the document for adjustment recovery.")
            }
            defer { free(canonical) }
            var info = stat()
            guard lstat(canonical, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                throw adjustmentRecoveryError("Cannot identify the document for adjustment recovery.")
            }
            var moved: Int32 = -1
            guard sqlite3_file_control(db, "main", SQLITE_FCNTL_HAS_MOVED, &moved) == SQLITE_OK, moved == 0 else {
                throw adjustmentRecoveryError("The open document was moved or replaced.")
            }
            database = .init(info)
            let path = String(cString: canonical)
            let fm = FileManager.default
            // Foundation can shorten /private/var to /var. Use the same
            // canonical paths for temporary test documents and for open(2).
            let base: URL
            if let temporary = realpath(fm.temporaryDirectory.path, nil) {
                defer { free(temporary) }
                let location = String(cString: temporary)
                if path.hasPrefix(location + "/") {
                    base = URL(fileURLWithPath: location, isDirectory: true)
                } else {
                    base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
                }
            } else {
                throw adjustmentRecoveryError("Cannot locate the user temporary directory.")
            }
            directory = base.appendingPathComponent("OpenC1/Recovery", isDirectory: true)
            name = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined() + ".json"
        }

        func openDirectory(create: Bool) throws -> Int32? {
            if create {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                       attributes: [.posixPermissions: 0o700])
            }
            let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            if fd < 0 && !create && errno == ENOENT { return nil }
            var info = stat()
            guard fd >= 0, fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
                if fd >= 0 { close(fd) }
                throw adjustmentRecoveryError("Cannot access the private recovery folder at \(directory.path).")
            }
            return fd
        }
    }

    private let directory: Int32
    private let journal: Int32
    private let name: String
    private static let limit = 8 * 1024 * 1024

    /// The open file lock spans the SQL decision and backup cleanup. A second
    /// process can neither replace this journal nor interpret an in-flight save.
    package init(database db: OpaquePointer, variant: String, files: [AdjustmentPublication]) throws {
        guard !files.isEmpty, sqlite3_txn_state(db, "main") == SQLITE_TXN_WRITE else {
            throw adjustmentRecoveryError("Adjustment publication requires a database write transaction.")
        }
        let store = try Store(db)
        let before = try Stamp.read(db, variant: variant)
        let after = try before.advance(db)
        guard try Stamp.read(db, variant: variant) == after else {
            throw adjustmentRecoveryError("The document did not retain the settings date.")
        }
        let bytes = try JSONEncoder().encode(Record(database: store.database, variant: variant, before: before,
                                                     after: after, files: files))
        guard bytes.count <= Self.limit, let folder = try store.openDirectory(create: true) else {
            throw adjustmentRecoveryError("Cannot prepare the recovery journal.")
        }
        let staging = UUID().uuidString + ".tmp"
        let file = openat(folder, staging, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
        guard file >= 0 else {
            close(folder)
            throw adjustmentRecoveryError("Cannot reserve the recovery journal.")
        }
        do {
            try FileHandle(fileDescriptor: file, closeOnDealloc: false).write(contentsOf: bytes)
            guard fsync(file) == 0,
                  renameatx_np(folder, staging, folder, store.name, UInt32(RENAME_EXCL)) == 0,
                  fsync(folder) == 0 else {
                throw adjustmentRecoveryError("Cannot publish the recovery journal. Reopen the document to check for a pending edit.")
            }
        } catch {
            _ = unlinkat(folder, staging, 0)
            close(file)
            close(folder)
            throw error
        }
        directory = folder
        journal = file
        name = store.name
    }

    deinit {
        close(journal)
        close(directory)
    }

    /// After SQL commit cleanup errors may delay the next save, but can never
    /// cause a caller to roll a successfully committed variant back in memory.
    package func finish() {
        _ = unlinkat(directory, name, 0)
        _ = fsync(directory)
    }

    static func recoverIfNeeded(_ db: OpaquePointer) throws {
        guard let filename = sqlite3_db_filename(db, "main"), filename.pointee != 0 else { return }
        let store = try Store(db)
        guard let folder = try store.openDirectory(create: false) else { return }
        defer { close(folder) }
        let fd = openat(folder, store.name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | O_EXLOCK)
        if fd < 0 && errno == ENOENT { return }
        guard fd >= 0 else { throw adjustmentRecoveryError("Another save is active or its recovery journal is unavailable.") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == geteuid(),
              info.st_size > 0, info.st_size <= limit else { throw adjustmentRecoveryError("Unsafe recovery journal.") }
        let data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: limit) ?? Data()
        let record = try JSONDecoder().decode(Record.self, from: data)
        guard record.database == store.database, !record.files.isEmpty else {
            throw adjustmentRecoveryError("A different document has pending adjustments at this location.")
        }
        try DatabaseWriter(database: db).performTransaction {
            let current = try Stamp.read(db, variant: record.variant)
            guard current == record.before || current == record.after else {
                throw adjustmentRecoveryError("Image settings changed after the interruption. The recovery files were preserved.")
            }
            for checkOnly in [true, false] {
                for file in record.files.reversed() {
                    try file.recover(committed: current == record.after, checkOnly: checkOnly)
                }
            }
        }
        guard unlinkat(folder, store.name, 0) == 0, fsync(folder) == 0 else {
            throw adjustmentRecoveryError("Adjustments were recovered but the journal could not be removed.")
        }
    }
}
