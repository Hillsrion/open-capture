import Foundation
import SQLite3

/// Reconstructed central manager for database operations in DataCore.
/// Manages SQLite connections for Catalogs and Sessions.
public class DataCoreManager {
    
    public static let shared = DataCoreManager(observeChanges: true)
    
    public var db: OpaquePointer?
    public var documentURL: URL?
    public var documentType: Int16? // 0 for Session, 1 for Catalog
    /// Invalidates deferred work even if SQLite reuses a handle when reopening the same document.
    public private(set) var databaseGeneration = UUID()
    // Opening a document can close the old one. Keep an import's handle alive
    // until its transaction finishes, including on a same-path reopen.
    private let documentLock = NSRecursiveLock()
    
    private init(observeChanges: Bool = false) {
        if observeChanges { observeNotifications() }
    }
    
    private func observeNotifications() {
        // Variant Metadata (Rating, Color Tag)
        NotificationCenter.default.addObserver(forName: .DCVariantMetadataDidChange, object: nil, queue: .main) { notification in
            guard let userInfo = notification.userInfo,
                  userInfo["persisted"] as? Bool != true,
                  let uuid = userInfo["uuid"] as? String,
                  let rating = userInfo["rating"] as? Int,
                  let colorTag = userInfo["colorTag"] as? Int else { return }
            
            do {
                try self.writer().updateVariantMetadata(
                    uuid: uuid,
                    rating: rating,
                    colorTag: colorTag
                )
                NotificationCenter.default.post(name: .DCVariantMetadataDidPersist,
                                                object: nil, userInfo: userInfo)
                print("[DataCore] Persisted metadata for variant \(uuid)")
            } catch {
                print("[DataCore] Error persisting metadata: \(error.localizedDescription)")
            }
        }

        NotificationCenter.default.addObserver(forName: .DCVariantIPTCMetadataDidChange, object: nil, queue: .main) { notification in
            guard let userInfo = notification.userInfo,
                  let uuid = userInfo["uuid"] as? String,
                  let metadata = userInfo["metadata"] as? [String: Any] else { return }

            do {
                try self.writer().applyVariantMetadataOverrides(variantUUID: uuid, metadata: metadata)
                NotificationCenter.default.post(name: .DCVariantMetadataDidPersist,
                                                object: notification.object, userInfo: userInfo)
            } catch {
                print("[DataCore] Error persisting IPTC metadata: \(error.localizedDescription)")
            }
        }
        
    }
    
    // MARK: - Document Management
    
    public func createDatabase(at url: URL, for documentType: Int16) throws {
        documentLock.lock()
        defer { documentLock.unlock() }
        closeDatabase()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try openDatabase(at: url)
        do {
            try execute(query: DatabaseSchema.createTablesQuery)
            try execute(query: DatabaseSchema.seedEntitiesQuery)
            let escapedUUID = UUID().uuidString.replacingOccurrences(of: "'", with: "''")
            let timestamp = Date().timeIntervalSince1970
            try execute(query: """
                INSERT INTO ZDOCUMENTCONTENT
                    (Z_ENT, Z_PK, ZDOCUMENTUUID, ZDOCUMENTTYPE, ZDATECREATED)
                VALUES (NULL, 1, '\(escapedUUID)', \(documentType), \(timestamp));
                """)
            self.documentType = documentType
        } catch {
            closeDatabase()
            throw error
        }
    }
    
    /// Build in a caller-owned staging directory. A transient manager must never
    /// subscribe to edits or switch the application away from its open document.
    package static func initializeSession(at url: URL, capture: String, selects: String,
                                          output: String, trash: String, autoFavorite: Bool) throws {
        let staged = DataCoreManager()
        defer { staged.closeDatabase() }
        try staged.createDatabase(at: url, for: 0)
        let roles: [(DCSystemFolderRole, String)] = [
            (.capture, capture), (.selects, selects), (.output, output), (.trash, trash)
        ]
        let writer = staged.writer()
        for (role, path) in roles {
            _ = try writer.setSystemFolder(role: role, path: path, existingCollectionRowID: nil,
                                           newCollectionUUID: UUID().uuidString, ensureFavorite: autoFavorite)
        }
        // setSystemFolder creates user collections when no folder exists.
        // On a fresh session only these four rows can be folder collections.
        if !autoFavorite {
            try staged.execute(query: "UPDATE ZCOLLECTION SET ZADDEDBYUSER = 0 WHERE Z_ENT = 3;")
        }
    }

    /// Keep the previous handle (and generation) until the whole candidate graph loads.
    package func openExistingDocument<T>(at url: URL, load: (DatabaseReader) throws -> T) throws -> T {
        documentLock.lock()
        defer { documentLock.unlock() }
        let candidate = DataCoreManager()
        defer { candidate.closeDatabase() }
        try candidate.openDatabase(at: url, create: false)
        let result = try load(candidate.reader())
        closeDatabase()
        db = candidate.db
        candidate.db = nil
        documentType = candidate.documentType
        documentURL = url
        return result
    }

    public func openDatabase(at url: URL) throws {
        try openDatabase(at: url, create: true)
    }

    private func openDatabase(at url: URL, create: Bool) throws {
        documentLock.lock()
        defer { documentLock.unlock() }
        closeDatabase()
        self.documentURL = url
        // macOS can default to multi-thread mode, with no mutex on an individual
        // connection. Readers in the UI and background writers share this one.
        let flags = SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0) | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(url.path, &db, flags, nil) != SQLITE_OK {
            let error = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            db = nil
            documentURL = nil
            throw NSError(domain: "DataCore", code: 1, userInfo: [NSLocalizedDescriptionKey: error])
        }
        do {
            if let db { try AdjustmentRecovery.recoverIfNeeded(db) }
        } catch {
            closeDatabase()
            throw error
        }
        print("Successfully opened database at \(url.path)")
        
        let query = "SELECT ZDOCUMENTTYPE FROM ZDOCUMENTCONTENT LIMIT 1;"
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            if sqlite3_step(statement) == SQLITE_ROW {
                self.documentType = Int16(sqlite3_column_int(statement, 0))
            }
        }
        sqlite3_finalize(statement)
    }
    
    public func closeDatabase() {
        documentLock.lock()
        defer { documentLock.unlock() }
        databaseGeneration = UUID()
        if let db {
            sqlite3_close(db)
        }
        db = nil
        documentURL = nil
        documentType = nil
    }

    package func matchesDocumentGeneration(_ generation: UUID) -> Bool {
        documentLock.withLock { generation == databaseGeneration }
    }

    /// Serialize the check for an independent transaction, SQL changes and
    /// companion files against imports, other writers and document replacement.
    package func withAdjustmentDatabase(_ body: (OpaquePointer) throws -> Bool) throws -> Bool {
        try documentLock.withLock {
            guard let db else { return false }
            guard let mutex = sqlite3_db_mutex(db) else {
                throw adjustmentRecoveryError("Adjustment saving requires a serialized database.")
            }
            sqlite3_mutex_enter(mutex)
            defer { sqlite3_mutex_leave(mutex) }
            return try body(db)
        }
    }

    /// Only call synchronous database work inside this scope. Never wait for
    /// UI callbacks while holding the document or SQLite connection mutex.
    package func performImportTransaction<T>(
        in generation: UUID, _ work: (DatabaseWriter, DatabaseReader, OpaquePointer) throws -> T
    ) throws -> T {
        try documentLock.withLock {
            guard databaseGeneration == generation, let db else { throw CancellationError() }
            // FULLMUTEX serializes individual calls. Keep the recursive mutex
            // through COMMIT so a reader cannot observe a partly restored asset.
            guard let mutex = sqlite3_db_mutex(db) else {
                throw NSError(domain: "DataCore", code: 30,
                              userInfo: [NSLocalizedDescriptionKey: "The import requires a serialized database connection."])
            }
            sqlite3_mutex_enter(mutex)
            defer { sqlite3_mutex_leave(mutex) }
            let writer = DatabaseWriter(database: db)
            guard sqlite3_get_autocommit(db) != 0 else {
                throw NSError(domain: "DataCore", code: 31,
                              userInfo: [NSLocalizedDescriptionKey: "Cannot import inside another transaction."])
            }
            return try writer.performTransaction { try work(writer, DatabaseReader(database: db), db) }
        }
    }
    
    // MARK: - File Handling
    
    /// Handles physical file storage differences between Catalogs and Sessions
    public func handleImageStorage(sourcePath: String, fileName: String) throws -> String {
        guard let type = documentType else { return sourcePath }
        
        if type == 1 { // Catalog
            let originalsURL = try importDestinationURL()
            
            if !FileManager.default.fileExists(atPath: originalsURL.path) {
                try FileManager.default.createDirectory(at: originalsURL, withIntermediateDirectories: true, attributes: nil)
            }
            
            let sourceURL = URL(fileURLWithPath: sourcePath).standardizedFileURL
            let standardizedOriginals = originalsURL.standardizedFileURL

            if sourceURL.path == standardizedOriginals.path || sourceURL.path.hasPrefix(standardizedOriginals.path + "/") {
                let relativePath = String(sourceURL.path.dropFirst(standardizedOriginals.path.count + 1))
                return "Originals/\(relativePath)"
            }

            let destinationURL = standardizedOriginals.appendingPathComponent(fileName)
            
            if sourceURL != destinationURL {
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    throw NSError(
                        domain: "DataCore",
                        code: 21,
                        userInfo: [NSLocalizedDescriptionKey: "Managed original already exists at \(destinationURL.path)."]
                    )
                }
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                print("[DataCore] Copied image to Catalog managed storage: \(destinationURL.path)")
            }
            
            return "Originals/\(fileName)"
        } else { // Session
            return sourcePath
        }
    }

    /// Resolves the real import root of the currently open project.
    /// Catalogs use their managed Originals directory; sessions use the configured Capture folder.
    public func importDestinationURL() throws -> URL {
        guard let documentURL, let documentType else {
            throw NSError(
                domain: "DataCore",
                code: 22,
                userInfo: [NSLocalizedDescriptionKey: "Open a catalog or session before importing inside it."]
            )
        }

        let projectRoot = documentURL.deletingLastPathComponent()
        if documentType == 1 {
            return projectRoot.appendingPathComponent("Originals", isDirectory: true)
        }

        let sessionInfo = try reader().fetchSessionInfo()
        if let configuredPath = sessionInfo["ZCAPTUREFOLDER"] as? String, !configuredPath.isEmpty {
            return (configuredPath as NSString).isAbsolutePath
                ? URL(fileURLWithPath: configuredPath, isDirectory: true)
                : projectRoot.appendingPathComponent(configuredPath, isDirectory: true)
        }
        return projectRoot.appendingPathComponent("Capture", isDirectory: true)
    }
    
    public func reader() -> DatabaseReader {
        return DatabaseReader(database: db)
    }
    
    public func writer() -> DatabaseWriter {
        return DatabaseWriter(database: db)
    }
    
    // MARK: - Query Wrappers
    
    public func execute(query: String) throws {
        guard let db = db else { return }
        if sqlite3_exec(db, query, nil, nil, nil) != SQLITE_OK {
            let error = String(cString: sqlite3_errmsg(db))
            throw NSError(domain: "DataCore", code: 2, userInfo: [NSLocalizedDescriptionKey: error])
        }
    }
}

/// Reconstructed representation of project version info.
public struct DCVersionInfo {
    public let version: Int
    public let compatibleVersion: Int
    public let author: String
    /// The original writes a display string here ("16.5.9.7 Studio Mac").
    public let format: String
}

// MARK: - Notifications
extension Notification.Name {
    public static let DCVariantMetadataDidChange = Notification.Name("DCVariantMetadataDidChangeNotification")
    public static let DCVariantMetadataDidPersist = Notification.Name("DCVariantMetadataDidPersistNotification")
    public static let DCVariantIPTCMetadataDidChange = Notification.Name("DCVariantIPTCMetadataDidChangeNotification")
    public static let DCImageNameDidPersist = Notification.Name("DCImageNameDidPersistNotification")
}
