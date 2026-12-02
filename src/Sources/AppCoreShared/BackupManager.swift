import Foundation
import Combine
import DataCore
import SQLite3

/// Creates consistent, independently readable backups of open Capture One documents.
public final class BackupManager: ObservableObject {
    public static let shared = BackupManager()

    @Published public private(set) var lastBackupDate: Date?
    @Published public private(set) var isBackupInProgress = false

    private let lastBackupKey = "COLastCatalogBackupDate"
    private let backupFrequencyKey = "COBackupReminderInterval"
    private let workerQueue = DispatchQueue(label: "com.captureone.backup", qos: .userInitiated)

    private init() {
        lastBackupDate = UserDefaults.standard.object(forKey: lastBackupKey) as? Date
    }

    /// Backs up the currently open project through SQLite's online-backup API.
    /// The source remains usable while SQLite takes a transactionally consistent snapshot.
    public func performBackup(
        for session: SessionBase,
        to destinationURL: URL,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        guard !isBackupInProgress else {
            completion(.failure(BackupError.backupAlreadyRunning))
            return
        }
        guard let sourceURL = DataCoreManager.shared.documentURL,
              DataCoreManager.shared.db != nil else {
            completion(.failure(BackupError.noOpenDocument))
            return
        }
        guard DataCoreManager.shared.documentType == session.documentType else {
            completion(.failure(BackupError.documentTypeMismatch))
            return
        }

        isBackupInProgress = true
        workerQueue.async { [weak self] in
            guard let self else { return }
            let result = Result {
                try self.withSourceDatabase(at: sourceURL) { sourceDatabase in
                    try self.verifyDocumentIdentity(session, in: sourceDatabase)
                    try self.verifyIntegrity(of: sourceDatabase, label: sourceURL.lastPathComponent)
                    let locations = try self.makeBackupLocations(
                        session: session,
                        sourceDatabaseURL: sourceURL,
                        targetFolder: destinationURL
                    )
                    do {
                        try self.copyDatabase(from: sourceDatabase, to: locations.database)
                        try self.optimizeAndVerifyBackup(at: locations.database)
                        return locations.output
                    } catch {
                        try? FileManager.default.removeItem(at: locations.output)
                        throw error
                    }
                }
            }

            DispatchQueue.main.async {
                self.isBackupInProgress = false
                if case .success = result {
                    let now = Date()
                    self.lastBackupDate = now
                    session.lastBackupDate = now
                    UserDefaults.standard.set(now, forKey: self.lastBackupKey)
                }
                completion(result)
            }
        }
    }

    public func shouldRemindBackup(now: Date = Date()) -> Bool {
        guard let lastBackupDate else { return true }
        let configuredInterval = UserDefaults.standard.double(forKey: backupFrequencyKey)
        guard configuredInterval > 0 else { return false }
        return now.timeIntervalSince(lastBackupDate) >= configuredInterval
    }

    private func makeBackupLocations(
        session: SessionBase,
        sourceDatabaseURL: URL,
        targetFolder: URL
    ) throws -> (output: URL, database: URL) {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: targetFolder, withIntermediateDirectories: true)

        let sourceName = sourceDatabaseURL.deletingPathExtension().lastPathComponent
        let requestedName = session.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = sanitizedFileName(requestedName?.isEmpty == false ? requestedName! : sourceName)
        let timestamp = Self.backupDateFormatter.string(from: Date())

        if session.isCatalog {
            let package = collisionSafeURL(
                in: targetFolder,
                baseName: "\(baseName)_\(timestamp)",
                pathExtension: "cocatalog"
            )
            try fileManager.createDirectory(at: package, withIntermediateDirectories: false)
            // The preview/cache backup policy is NOT statically measurable: the backup
            // command lives in Main's document controller (Swift, stripped symbols)
            // and its optional-resources switch is an app-level preference, with no
            // engine surface in AppCoreShared (no Backup* class exists there). This
            // port backs up the authoritative database only; extending the copy to
            // the package's optional resources needs that policy recovered from a
            // live app (the transcripts/screenshots corpus has no backup walkthrough).
            return (package, package.appendingPathComponent("\(baseName).cocatalogdb"))
        }

        let database = collisionSafeURL(
            in: targetFolder,
            baseName: "\(baseName)_\(timestamp)",
            pathExtension: "cosessiondb"
        )
        return (database, database)
    }

    private func copyDatabase(from source: OpaquePointer, to destinationURL: URL) throws {
        var destination: OpaquePointer?
        guard sqlite3_open_v2(
            destinationURL.path,
            &destination,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE,
            nil
        ) == SQLITE_OK, let destination else {
            let message = destination.map { String(cString: sqlite3_errmsg($0)) } ?? "Unable to create backup database."
            if let destination { sqlite3_close(destination) }
            throw BackupError.sqlite(message)
        }
        defer { sqlite3_close(destination) }

        guard let backup = sqlite3_backup_init(destination, "main", source, "main") else {
            throw BackupError.sqlite(String(cString: sqlite3_errmsg(destination)))
        }
        let stepResult = sqlite3_backup_step(backup, -1)
        let finishResult = sqlite3_backup_finish(backup)
        guard stepResult == SQLITE_DONE, finishResult == SQLITE_OK else {
            throw BackupError.sqlite(String(cString: sqlite3_errmsg(destination)))
        }
    }

    private func withSourceDatabase<T>(at url: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
        var source: OpaquePointer?
        guard sqlite3_open_v2(url.path, &source, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let source else {
            let message = source.map { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open source database."
            if let source { sqlite3_close(source) }
            throw BackupError.sqlite(message)
        }
        defer { sqlite3_close(source) }
        return try body(source)
    }

    private func verifyDocumentIdentity(_ session: SessionBase, in database: OpaquePointer) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT ZDOCUMENTUUID, ZDOCUMENTTYPE FROM ZDOCUMENTCONTENT LIMIT 1;", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw BackupError.sqlite(String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let uuid = sqlite3_column_text(statement, 0),
              String(cString: uuid) == session.documentUUID,
              Int16(sqlite3_column_int(statement, 1)) == session.documentType else {
            throw BackupError.documentTypeMismatch
        }
    }

    private func optimizeAndVerifyBackup(at url: URL) throws {
        var database: OpaquePointer?
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let database else {
            if let database { sqlite3_close(database) }
            throw BackupError.unreadableBackup
        }
        defer { sqlite3_close(database) }

        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(database, "VACUUM;", nil, nil, &errorMessage)
        if result != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) }
                ?? String(cString: sqlite3_errmsg(database))
            sqlite3_free(errorMessage)
            throw BackupError.sqlite(message)
        }
        try verifyIntegrity(of: database, label: url.lastPathComponent)
    }

    private func verifyIntegrity(of database: OpaquePointer, label: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "PRAGMA integrity_check;", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw BackupError.sqlite(String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0),
              String(cString: value).caseInsensitiveCompare("ok") == .orderedSame else {
            throw BackupError.integrityCheckFailed(label)
        }
    }

    private func collisionSafeURL(in folder: URL, baseName: String, pathExtension: String) -> URL {
        var suffix = 0
        while true {
            let candidateName = suffix == 0 ? baseName : "\(baseName)-\(suffix)"
            let candidate = folder.appendingPathComponent(candidateName).appendingPathExtension(pathExtension)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            suffix += 1
        }
    }

    private func sanitizedFileName(_ value: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\")
        let parts = value.components(separatedBy: forbidden).filter { !$0.isEmpty }
        return parts.joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let backupDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return formatter
    }()
}

public enum BackupError: LocalizedError, Equatable {
    case backupAlreadyRunning
    case noOpenDocument
    case documentTypeMismatch
    case integrityCheckFailed(String)
    case unreadableBackup
    case sqlite(String)

    public var errorDescription: String? {
        switch self {
        case .backupAlreadyRunning:
            return "A backup is already in progress."
        case .noOpenDocument:
            return "Open a catalog or session before starting a backup."
        case .documentTypeMismatch:
            return "The active database does not match the document being backed up."
        case .integrityCheckFailed(let name):
            return "The SQLite integrity check failed for \(name)."
        case .unreadableBackup:
            return "The completed backup could not be reopened."
        case .sqlite(let message):
            return "SQLite backup failed: \(message)"
        }
    }
}
