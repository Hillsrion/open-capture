import Foundation
import SQLite3

/// Reconstructed central manager for database operations in DataCore.
/// Manages SQLite connections for Catalogs and Sessions.
public class DataCoreManager {
    
    public static let shared = DataCoreManager()
    
    public var db: OpaquePointer?
    public var documentURL: URL?
    public var documentType: Int16? // 0 for Session, 1 for Catalog
    
    private init() {
        observeNotifications()
    }
    
    private func observeNotifications() {
        // Variant Metadata (Rating, Color Tag)
        NotificationCenter.default.addObserver(forName: .DCVariantMetadataDidChange, object: nil, queue: .main) { notification in
            guard let userInfo = notification.userInfo,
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
            } catch {
                print("[DataCore] Error persisting IPTC metadata: \(error.localizedDescription)")
            }
        }
        
        // Image Naming (Renaming file)
        NotificationCenter.default.addObserver(forName: .DCImageNameDidChange, object: nil, queue: .main) { notification in
            guard let userInfo = notification.userInfo,
                  let uuid = userInfo["uuid"] as? String,
                  let displayName = userInfo["displayName"] as? String,
                  let fileName = userInfo["fileName"] as? String,
                  let path = userInfo["path"] as? String else { return }
            
            do {
                try self.writer().updateImageName(
                    uuid: uuid,
                    displayName: displayName,
                    fileName: fileName,
                    path: path
                )
                print("[DataCore] Persisted name change for image \(uuid)")
            } catch {
                print("[DataCore] Error persisting image name: \(error.localizedDescription)")
            }
        }
    }
    
    // MARK: - Document Management
    
    public func createDatabase(at url: URL, for documentType: Int16) throws {
        closeDatabase()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try openDatabase(at: url)
        do {
            try execute(query: DatabaseSchema.createTablesQuery)
            let escapedUUID = UUID().uuidString.replacingOccurrences(of: "'", with: "''")
            let timestamp = Date().timeIntervalSince1970
            try execute(query: """
                INSERT INTO ZDOCUMENTCONTENT
                    (Z_ENT, Z_PK, ZDOCUMENTUUID, ZDOCUMENTTYPE, ZDATECREATED)
                VALUES (1, 1, '\(escapedUUID)', \(documentType), \(timestamp));
                """)
            self.documentType = documentType
        } catch {
            closeDatabase()
            throw error
        }
    }
    
    public func openDatabase(at url: URL) throws {
        closeDatabase()
        self.documentURL = url
        if sqlite3_open(url.path, &db) != SQLITE_OK {
            let error = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            db = nil
            documentURL = nil
            throw NSError(domain: "DataCore", code: 1, userInfo: [NSLocalizedDescriptionKey: error])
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
        if let db {
            sqlite3_close(db)
        }
        db = nil
        documentURL = nil
        documentType = nil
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
    public let format: Int
}

// MARK: - Notifications
extension Notification.Name {
    public static let DCVariantMetadataDidChange = Notification.Name("DCVariantMetadataDidChangeNotification")
    public static let DCVariantMetadataDidPersist = Notification.Name("DCVariantMetadataDidPersistNotification")
    public static let DCVariantIPTCMetadataDidChange = Notification.Name("DCVariantIPTCMetadataDidChangeNotification")
    public static let DCImageNameDidChange = Notification.Name("DCImageNameDidChangeNotification")
}
