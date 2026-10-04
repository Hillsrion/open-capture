import Darwin
import Foundation
import SQLite3

/// Copies the complete main database without taking ownership of the source connection.
public enum DatabaseSnapshot {
    /// The caller must keep `database` alive and serialize access if it has no SQLite mutex.
    /// Explicit transactions (including read transactions) and implicit writes are rejected.
    /// The destination is reserved exclusively; it is usable only after this call succeeds.
    public static func copy(from database: OpaquePointer, to destination: URL) throws {
        guard destination.isFileURL, !destination.path.utf8.contains(0) else {
            throw failure("The snapshot destination must be a local file URL.")
        }
        let mutex = sqlite3_db_mutex(database)
        guard sqlite3_mutex_try(mutex) == SQLITE_OK else {
            throw failure("The source connection is in use.", code: SQLITE_BUSY)
        }
        defer { sqlite3_mutex_leave(mutex) }

        guard sqlite3_get_autocommit(database) != 0,
              sqlite3_txn_state(database, nil) != SQLITE_TXN_WRITE else {
            throw failure("Finish or roll back the source transaction before exporting.", code: SQLITE_LOCKED)
        }
        let sourcePath = sqlite3_db_filename(database, "main").map { String(cString: $0) } ?? ""
        if !sourcePath.isEmpty {
            try requireUnmoved(database)
            let source = URL(fileURLWithPath: sourcePath)
            guard source.resolvingSymlinksInPath().standardizedFileURL !=
                    destination.resolvingSymlinksInPath().standardizedFileURL else {
                throw failure("The snapshot destination is the source database.")
            }
        }
        try requireNoSidecars(destination)

        // Keep the descriptor open: publication must not reopen a path another caller can replace.
        let descriptor = destination.path.withCString {
            Darwin.open($0, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        }
        guard descriptor >= 0 else { throw posixFailure("Cannot reserve the snapshot destination") }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var published = false
        defer {
            if !published { removeIfOwned(destination, descriptor: descriptor) }
            try? output.close()
        }

        // SQLite never opens the public path, so pre-existing or racing sidecars are not ours.
        // mkdtemp creates an exclusive, owner-only directory for every SQLite artifact.
        var template = Array(destination.deletingLastPathComponent()
            .appendingPathComponent(".database-snapshot-XXXXXX").path.utf8CString)
        guard mkdtemp(&template) != nil else { throw posixFailure("Cannot create snapshot staging directory") }
        let staging = URL(fileURLWithPath: String(cString: template), isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let stagedDatabase = staging.appendingPathComponent("snapshot.sqlite")
        // backup_init can invoke the source busy handler, which has no public getter to restore.
        // A private reader bounds that wait without changing the caller's connection policy.
        // Memory/temporary databases have no reopenable filename or external filesystem locks.
        var reader: OpaquePointer?
        defer { if let reader { sqlite3_close(reader) } }
        if !sourcePath.isEmpty {
            try requireUnmoved(database)
            let result = sqlite3_open_v2(sourcePath, &reader,
                                        SQLITE_OPEN_READONLY | SQLITE_OPEN_PRIVATECACHE | SQLITE_OPEN_FULLMUTEX, nil)
            guard result == SQLITE_OK, let reader else {
                throw sqliteFailure(reader, code: result)
            }
            sqlite3_busy_timeout(reader, 0)
            try requireUnmoved(database)
            try requireUnmoved(reader)
        }
        try backup(reader ?? database, to: stagedDatabase)
        if let reader {
            try requireUnmoved(database)
            try requireUnmoved(reader)
        }

        let input = try FileHandle(forReadingFrom: stagedDatabase)
        defer { try? input.close() }
        while let bytes = try input.read(upToCount: 1_048_576), !bytes.isEmpty {
            try output.write(contentsOf: bytes)
        }
        try output.synchronize()
        if let reader {
            try requireUnmoved(database)
            try requireUnmoved(reader)
        }
        try requireNoSidecars(destination)
        guard isOwned(destination, descriptor: descriptor) else {
            throw failure("The reserved snapshot destination was replaced during export.")
        }
        published = true
    }

    private static func backup(_ source: OpaquePointer, to destination: URL) throws {
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(destination.path, &handle,
                                    SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_PRIVATECACHE, nil)
        guard result == SQLITE_OK, let target = handle else {
            let error = sqliteFailure(handle, code: result)
            if let handle { sqlite3_close(handle) }
            throw error
        }
        var closed = false
        defer { if !closed { sqlite3_close_v2(target) } }
        // Only the new connection's busy policy is changed; the caller's handler is untouched.
        sqlite3_busy_timeout(target, 0)
        guard let backup = sqlite3_backup_init(target, "main", source, "main") else {
            throw sqliteFailure(target, code: sqlite3_errcode(target))
        }
        var finished = false
        defer { if !finished { sqlite3_backup_finish(backup) } }
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        var lockAttempts = 0
        while true {
            let step = sqlite3_backup_step(backup, 128)
            if step == SQLITE_DONE { break }
            let primary = step & 0xff
            guard primary == SQLITE_OK || primary == SQLITE_BUSY || primary == SQLITE_LOCKED else {
                // Do not access the destination connection until the backup handle is finished.
                throw failure("SQLite snapshot failed (code \(step)).", code: step)
            }
            if primary == SQLITE_BUSY || primary == SQLITE_LOCKED {
                lockAttempts += 1
                guard lockAttempts < 20 else {
                    throw failure("The database stayed busy or locked during export.", code: step)
                }
                sqlite3_sleep(25)
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw failure("The database snapshot exceeded its time budget.", code: SQLITE_BUSY)
            }
        }
        let finish = sqlite3_backup_finish(backup)
        finished = true
        guard finish == SQLITE_OK else { throw sqliteFailure(target, code: finish) }

        // A WAL source can copy WAL header flags. Ensure the result is a standalone file.
        guard sqlite3_exec(target, "PRAGMA journal_mode=DELETE;", nil, nil, nil) == SQLITE_OK else {
            throw sqliteFailure(target, code: sqlite3_errcode(target))
        }
        let close = sqlite3_close(target)
        guard close == SQLITE_OK else { throw sqliteFailure(target, code: close) }
        closed = true
    }

    private static func isOwned(_ url: URL, descriptor: Int32) -> Bool {
        var created = stat()
        var current = stat()
        return fstat(descriptor, &created) == 0 && lstat(url.path, &current) == 0 &&
            created.st_dev == current.st_dev && created.st_ino == current.st_ino
    }

    private static func requireUnmoved(_ database: OpaquePointer) throws {
        // Inspect the bound file, not merely its pathname: a replacement can have the same name.
        var moved: Int32 = -1
        let result = sqlite3_file_control(database, "main", SQLITE_FCNTL_HAS_MOVED, &moved)
        guard result == SQLITE_OK else {
            throw failure("The source VFS cannot verify database file identity (code \(result)).", code: result)
        }
        guard moved == 0 else {
            throw failure("The source database was renamed, unlinked, or replaced during export.", code: SQLITE_CANTOPEN)
        }
    }

    private static func requireNoSidecars(_ destination: URL) throws {
        for suffix in ["-journal", "-wal", "-shm"] {
            var item = stat()
            let result = lstat(destination.path + suffix, &item)
            guard result != 0 else {
                throw failure("The snapshot destination has an existing SQLite sidecar: \(suffix).")
            }
            guard errno == ENOENT else { throw posixFailure("Cannot inspect snapshot sidecars") }
        }
    }

    private static func removeIfOwned(_ url: URL, descriptor: Int32) {
        if isOwned(url, descriptor: descriptor) { _ = unlink(url.path) }
    }

    private static func failure(_ message: String, code: Int32 = SQLITE_MISUSE) -> NSError {
        NSError(domain: "DataCore.DatabaseSnapshot", code: Int(code),
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func sqliteFailure(_ database: OpaquePointer?, code: Int32) -> NSError {
        failure(String(cString: sqlite3_errmsg(database)), code: code)
    }

    private static func posixFailure(_ message: String) -> NSError {
        let code = errno
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSLocalizedDescriptionKey: "\(message): \(String(cString: strerror(code)))."
        ])
    }
}
