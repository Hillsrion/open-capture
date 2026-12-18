import Foundation
import SQLite3

public struct LocalLayerRecord {
    public var rowID: Int64?
    public var index: Int
    public var name: String
    public var opacity: Double
    public var isVisible: Bool
    public var maskUUID: String?
    /// The layer's point-select address in ZLAYERSELECTPOINT's "x;y" form
    /// (measured on the real Sarah document's Dodge layers, six decimals).
    public var selectPoint: String?

    public init(rowID: Int64?, index: Int, name: String, opacity: Double, isVisible: Bool, maskUUID: String?,
                selectPoint: String? = nil) {
        self.rowID = rowID
        self.index = index
        self.name = name
        self.opacity = opacity
        self.isVisible = isVisible
        self.maskUUID = maskUUID
        self.selectPoint = selectPoint
    }
}

public struct DCTrashCollectionLinks {
    public struct ImageLink {
        public let entity: Int32
        public let collectionID: Int64
    }

    public struct VariantLink {
        public let entity: Int32
        public let collectionID: Int64
        public let variantID: Int64
    }

    public let imageLinks: [ImageLink]
    public let variantLinks: [VariantLink]
    public let addedTrashCollectionID: Int64?
}

public enum DCSystemFolderRole {
    case capture, selects, output, trash

    var collectionColumn: String {
        switch self {
        case .capture: return "ZCAPTURECOLLECTION"
        case .selects: return "ZMOVETOCOLLECTION"
        case .output: return "ZPROCESSCOLLECTION"
        case .trash: return "ZTRASHCOLLECTION"
        }
    }

    var destinationColumn: String {
        switch self {
        case .capture: return "ZCAPTUREDESTINATIONLOCATION"
        case .selects: return "ZSELECTSDESTINATIONLOCATION"
        case .output: return "ZPROCESSDESTINATIONLOCATION"
        case .trash: return "ZTRASHDESTINATIONLOCATION"
        }
    }

    var directPathColumn: String {
        switch self {
        case .capture: return "ZCAPTUREFOLDER"
        case .selects: return "ZSELECTSFOLDER"
        case .output: return "ZOUTPUTFOLDER"
        case .trash: return "ZTRASHFOLDER"
        }
    }
}

/// Reconstructed logic for writing to Capture One databases.
/// Implements the 'Document Writer' pattern found in disassembly.
public class DatabaseWriter {
    
    private var db: OpaquePointer?
    
    public init(database: OpaquePointer?) {
        self.db = database
    }

    /// Runs a unit of database work atomically. Import uses one transaction per asset so a
    /// failed layer/style write cannot leave a half-created image or variant behind.
    public func performTransaction<T>(_ work: () throws -> T) throws -> T {
        let database = try requireDatabase()
        guard sqlite3_get_autocommit(database) != 0 else {
            return try work()
        }

        try executeTransactionSQL("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let result = try work()
            try executeTransactionSQL("COMMIT;")
            return result
        } catch {
            try? executeTransactionSQL("ROLLBACK;")
            throw error
        }
    }

    /// Filesystem-backed operations must own the commit boundary before removing staged files.
    public func requireIndependentTransaction() throws {
        guard sqlite3_get_autocommit(try requireDatabase()) != 0 else {
            throw NSError(domain: "DataCore", code: 29,
                          userInfo: [NSLocalizedDescriptionKey: "Cannot delete files inside an existing database transaction."])
        }
    }

    private func requireDatabase() throws -> OpaquePointer {
        guard let db else {
            throw NSError(domain: "DataCore", code: 3, userInfo: [NSLocalizedDescriptionKey: "No database is open."])
        }
        return db
    }

    private func prepare(_ query: String, code: Int) throws -> OpaquePointer {
        let database = try requireDatabase()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw sqliteError(database: database, code: code, operation: "prepare")
        }
        return statement
    }

    private func executeDone(_ statement: OpaquePointer, code: Int) throws {
        let database = try requireDatabase()
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw sqliteError(database: database, code: code, operation: "execute")
        }
    }

    private func executeTransactionSQL(_ query: String) throws {
        let database = try requireDatabase()
        guard sqlite3_exec(database, query, nil, nil, nil) == SQLITE_OK else {
            throw sqliteError(database: database, code: 19, operation: query)
        }
    }

    private func sqliteError(database: OpaquePointer, code: Int, operation: String) -> NSError {
        let message = String(cString: sqlite3_errmsg(database))
        return NSError(
            domain: "DataCore",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: "SQLite \(operation) failed: \(message)"]
        )
    }

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func bindText(_ value: String, to statement: OpaquePointer, at index: Int32) {
        sqlite3_bind_text(statement, index, (value as NSString).utf8String, -1, Self.sqliteTransient)
    }

    private func bindValue(_ value: Any?, to statement: OpaquePointer, at index: Int32) {
        switch value {
        case let value as Bool:
            sqlite3_bind_int(statement, index, value ? 1 : 0)
        case let value as Double:
            sqlite3_bind_double(statement, index, value)
        case let value as Float:
            sqlite3_bind_double(statement, index, Double(value))
        case let value as Int:
            sqlite3_bind_int64(statement, index, sqlite3_int64(value))
        case let value as Int64:
            sqlite3_bind_int64(statement, index, sqlite3_int64(value))
        case let value as Data:
            _ = value.withUnsafeBytes { bytes in
                sqlite3_bind_blob(statement, index, bytes.baseAddress, Int32(value.count), Self.sqliteTransient)
            }
        case let value as String:
            bindText(value, to: statement, at: index)
        default:
            sqlite3_bind_null(statement, index)
        }
    }
    
    /// Reconstructed logic for registering a newly imported image.
    public func registerImportedImage(
        uuid: String,
        path: String,
        fileName: String,
        copyIntoCatalog: Bool = true,
        imageProperties: [String: Any] = [:]
    ) throws -> Int {
        // Handle physical file storage differences between Catalogs and Sessions
        let finalPath = copyIntoCatalog
            ? try DataCoreManager.shared.handleImageStorage(sourcePath: path, fileName: fileName)
            : path
        
        return try performTransaction {
            let locationID = try imagePathLocationID(path: finalPath)
            let database = try requireDatabase()
            let supportedImageKeys = [
                "ZISO", "ZEXP_APERTURE", "ZEXP_SHUTTERSPEED", "ZEXP_FOCALLENGTH",
                "ZMULTISHOT_SEQUENCEID", "ZMULTISHOT_TYPE", "ZMULTISHOT_COUNT", "ZMULTISHOT_TOTAL"
            ]
            let metadataKeys = supportedImageKeys.filter { key in
                imageProperties[key] != nil
                    && sqlite3_table_column_metadata(database, "main", "ZIMAGE", key, nil, nil, nil, nil, nil) == SQLITE_OK
            }
            let columns = [
                "Z_ENT", "ZIMAGEUUID", "ZSIDECARPATH", "ZDISPLAYNAME", "ZIMAGEFILENAME",
                "ZRAWMETADATAMODIFICATIONDATE", "ZIMAGELOCATION", "ZISINSIDECATALOG"
            ] + metadataKeys
            let placeholders = Array(repeating: "?", count: columns.count).joined(separator: ", ")
            let query = "INSERT INTO ZIMAGE (\(columns.joined(separator: ", "))) VALUES (\(placeholders));"
            let statement = try prepare(query, code: 5)
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_int(statement, 1, 12)
            bindText(uuid, to: statement, at: 2)
            // Compatibility mirror for existing reconstructed consumers; the native path is
            // now ZIMAGELOCATION + ZIMAGEFILENAME, as in Capture One's ImageBase relation.
            bindText(finalPath, to: statement, at: 3)
            bindText(fileName, to: statement, at: 4)
            bindText(fileName, to: statement, at: 5)
            sqlite3_bind_double(statement, 6, Date().timeIntervalSince1970)
            sqlite3_bind_int64(statement, 7, locationID)
            let isManaged = copyIntoCatalog && DataCoreManager.shared.documentType == 1
                && !(finalPath as NSString).isAbsolutePath
            sqlite3_bind_int(statement, 8, isManaged ? 1 : 0)
            for (offset, key) in metadataKeys.enumerated() {
                bindValue(imageProperties[key], to: statement, at: Int32(offset + 9))
            }
            try executeDone(statement, code: 5)
            let imageID = sqlite3_last_insert_rowid(database)
            try synchronizePhysicalFolderLinks(imageID: imageID, path: finalPath)
            return Int(imageID)
        }
    }
    
    /// Updates the image name and filename in the database (WF-501).
    public func updateImageName(uuid: String, displayName: String, fileName: String, path: String) throws {
        try updateStoredImagePath(uuid: uuid, path: path, displayName: displayName, fileName: fileName)
    }

    /// Reuses a folder row without mutating locations shared by other images or collections.
    private func imagePathLocationID(path: String) throws -> Int64 {
        let relative = !(path as NSString).isAbsolutePath
        let folder = relative
            ? (path as NSString).deletingLastPathComponent
            : URL(fileURLWithPath: path).standardizedFileURL.deletingLastPathComponent().path
        return try folderPathLocationID(folder: folder)
    }

    private func folderPathLocationID(folder: String) throws -> Int64 {
        let root = try documentFolderURL()
        let input = folder.isEmpty ? "." : folder
        let absolute = (input as NSString).isAbsolutePath
        let url: URL
        if absolute {
            url = URL(fileURLWithPath: input, isDirectory: true).standardizedFileURL
        } else if let root {
            url = root.appendingPathComponent(input, isDirectory: true).standardizedFileURL
        } else {
            throw NSError(domain: "DataCore", code: 7, userInfo: [
                NSLocalizedDescriptionKey: "A document folder is required to store a relative location."
            ])
        }

        // MOPathLocation 0x157f30 first queries ObjectContext's full-path cache (0x16d334).
        // Rebuild that lookup from the bound database, not the application's active document.
        // Never rewrite an existing shared location just because the input uses another style.
        let reader = DatabaseReader(database: try requireDatabase())
        let rows = try reader.fetchPathLocationRows().sorted {
            ($0["Z_PK"] as? Int ?? 0) < ($1["Z_PK"] as? Int ?? 0)
        }
        for row in rows {
            if let id = row["Z_PK"] as? Int,
               PathLocationResolver.resolve(row, documentFolder: root)?.path == url.path {
                return Int64(id)
            }
        }

        let isRelative = root.map { url.pathComponents.starts(with: $0.pathComponents) } ?? false
        let storedFolder: String
        let macRoot: String
        let volume: String
        if isRelative, let root {
            // Native makePathRelativeToDocument: (0x26dd10) stores "." at the root.
            storedFolder = FolderPathRelocation.relativePath(from: root, to: url)
            macRoot = ""
            volume = ""
        } else if url.pathComponents.count >= 3, url.pathComponents[1] == "Volumes" {
            // _getRoot:volume:fromLivePath: 0x159380; _calculateRelativePath... 0x159120.
            volume = url.pathComponents[2]
            macRoot = "/Volumes/\(volume)"
            storedFolder = String(url.path.dropFirst(macRoot.count))
            // Measured remount surface: MOPathLocation caches volumeLowercaseCached so
            // remounts under different casing still match (ported in
            // PathLocationResolver), LeafVolumeCache invalidates its leaf-path facts
            // on didUnmountVolume:, and +[NSString(PathProperties)
            // volumeNameForFolderPath:] / createVolumeMountPointForPath:] name and
            // materialize mount points. A renamed/unavailable share's full
            // volume-identity recovery rides MOCatalog's setupVolumes:/volumesFromPaths:
            // lifecycle, which is document-architecture side; the lexical name stays
            // the stored value.
        } else {
            macRoot = "/"
            volume = "/"
            storedFolder = String(url.path.dropFirst())
        }
        let insert = try prepare(
            "INSERT INTO ZPATHLOCATION (Z_ENT, ZRELATIVEPATH, ZISRELATIVE, ZMACROOT, ZVOLUME) VALUES (38, ?, ?, ?, ?);", code: 7
        )
        defer { sqlite3_finalize(insert) }
        bindText(storedFolder, to: insert, at: 1)
        sqlite3_bind_int(insert, 2, isRelative ? 1 : 0)
        bindText(macRoot, to: insert, at: 3)
        bindText(volume, to: insert, at: 4)
        try executeDone(insert, code: 7)
        return sqlite3_last_insert_rowid(try requireDatabase())
    }

    private func updateStoredImagePath(
        uuid: String, path: String, displayName: String? = nil,
        fileName: String? = nil, isTrashed: Bool? = nil
    ) throws {
        try performTransaction {
            let reader = DatabaseReader(database: try requireDatabase())
            let image = try reader.fetchImageSettings(uuid: uuid)
            guard !image.isEmpty else {
                throw NSError(domain: "DataCore", code: 7,
                              userInfo: [NSLocalizedDescriptionKey: "Image not found in the open document."])
            }
            let locationID = try imagePathLocationID(path: path)
            let sidecar = image["ZSIDECARPATH"] as? String
            // Older reconstructed documents used ZSIDECARPATH for the original's path.
            // Keep that mirror in sync, but never replace C1's actual sidecar path with a RAW.
            var isLegacyMirror = sidecar.map {
                ($0 as NSString).lastPathComponent == (image["ZIMAGEFILENAME"] as? String)
            } ?? false
            if isLegacyMirror, let sidecar, !(sidecar as NSString).isAbsolutePath,
               try reader.fetchSessionInfo()["ZDOCUMENTTYPE"] as? Int == 1 {
                // A native catalog stem also ends with the original's name.
                // Only a relative path resolving to the old original is a mirror.
                let root = try documentFolderURL()
                let row = try reader.fetchPathLocationRows().first { $0["Z_PK"] as? Int == image["ZIMAGELOCATION"] as? Int }
                let folder = row.flatMap { PathLocationResolver.resolve($0, documentFolder: root) }
                let original = folder?.appendingPathComponent(image["ZIMAGEFILENAME"] as? String ?? "").standardizedFileURL
                isLegacyMirror = original != nil && root?.appendingPathComponent(sidecar).standardizedFileURL == original
            }
            var fields: [(String, Any?)] = [
                ("ZIMAGELOCATION", locationID),
                ("ZIMAGEFILENAME", fileName ?? (path as NSString).lastPathComponent),
                ("ZSIDECARPATH", isLegacyMirror ? path : sidecar)
            ]
            if let displayName { fields.append(("ZDISPLAYNAME", displayName)) }
            if let isTrashed { fields.append(("ZISTRASHED", isTrashed)) }
            let assignments = fields.map { "\($0.0) = ?" }.joined(separator: ", ")
            let statement = try prepare("UPDATE ZIMAGE SET \(assignments) WHERE ZIMAGEUUID = ?;", code: 7)
            defer { sqlite3_finalize(statement) }
            for (index, field) in fields.enumerated() {
                bindValue(field.1, to: statement, at: Int32(index + 1))
            }
            bindText(uuid, to: statement, at: Int32(fields.count + 1))
            try executeDone(statement, code: 7)
            guard sqlite3_changes(try requireDatabase()) == 1 else {
                throw NSError(domain: "DataCore", code: 7,
                              userInfo: [NSLocalizedDescriptionKey: "Image not found in the open document."])
            }
            try synchronizePhysicalFolderLinks(imageID: try imageRowID(uuid: uuid), path: path)
            // Measured: genuine ZSIDECARPATH values are not relocatable filesystem
            // paths. Session documents store them EMPTY (measured on the real
            // session document - the settings/mask asset paths derive from the
            // original's location at load time), and catalog documents store the
            // bundle-internal adjustments stem (the LAM layout keys
            // "Adjustments/LAM/<stem>.comask" by it), which moves with the
            // document bundle, not the original. Substituting the original's path
            // here would corrupt both - the legacy-mirror sync above is the only
            // safe rewrite.
        }
    }

    /// Commits the catalog mask stem under the same SQL transaction as its layer bindings.
    package func assignCatalogMaskSidecar(_ path: String, imageID: Int, counter: Int?) throws {
        let statement = try prepare("UPDATE ZIMAGE SET ZSIDECARPATH = ? WHERE Z_PK = ?;", code: 7)
        defer { sqlite3_finalize(statement) }
        bindText(path, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, Int64(imageID))
        try executeDone(statement, code: 7)
        guard sqlite3_changes(try requireDatabase()) == 1 else {
            throw NSError(domain: "DataCore", code: 7, userInfo: [NSLocalizedDescriptionKey: "The mask image no longer exists."])
        }
        // Existing reconstructed catalogs may predate the native counter column.
        if let counter, try tableColumns("ZDOCUMENTCONTENT").contains("ZIMPORTCONFLICTCOUNTER") {
            let update = try prepare("UPDATE ZDOCUMENTCONTENT SET ZIMPORTCONFLICTCOUNTER = ? WHERE ZDOCUMENTTYPE = 1;", code: 7)
            defer { sqlite3_finalize(update) }
            sqlite3_bind_int64(update, 1, Int64(counter))
            try executeDone(update, code: 7)
        }
    }

    private func documentFolderURL() throws -> URL? {
        guard let name = sqlite3_db_filename(try requireDatabase(), "main") else { return nil }
        let path = String(cString: name)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL
    }

    /// LibraryCopyMoveHelper recursively relocates the folder graph. Keep shared location
    /// identities and all image/variant memberships instead of rebuilding individual images.
    public func relocateFolderPaths(from source: URL, to destination: URL) throws {
        let relocation = FolderPathRelocation(source: source, destination: destination)
        guard relocation.source.path != relocation.destination.path else { return }
        try performTransaction {
            let root = try documentFolderURL()
            let reader = DatabaseReader(database: try requireDatabase())
            let locations = try reader.fetchPathLocationRows()
            var renamedLocationIDs = Set<Int>()
            for row in locations {
                guard let id = row["Z_PK"] as? Int,
                      let oldURL = PathLocationResolver.resolve(row, documentFolder: root),
                      let newURL = relocation.relocate(oldURL) else { continue }
                if oldURL.path == relocation.source.path { renamedLocationIDs.insert(id) }
                let relative = (row["ZISRELATIVE"] as? Int ?? 0) != 0
                let macRoot = row["ZMACROOT"] as? String ?? ""
                let newPath: String
                var newMacRoot = row["ZMACROOT"] as? String
                if relative {
                    guard let root else { continue }
                    newPath = FolderPathRelocation.relativePath(from: root, to: newURL)
                } else if macRoot.contains("://") || (macRoot.isEmpty && !(row["ZVOLUME"] as? String ?? "").isEmpty) {
                    var baseRow = row
                    baseRow["ZRELATIVEPATH"] = ""
                    guard let mount = PathLocationResolver.resolve(baseRow, documentFolder: root) else { continue }
                    newPath = FolderPathRelocation.relativePath(from: mount, to: newURL)
                    // Keep the share's protocol/host and volume identity when renaming a
                    // directory inside it. Native mount/share renaming remains to be decoded.
                } else if !macRoot.isEmpty {
                    let oldRoot = URL(fileURLWithPath: macRoot)
                    let updatedRoot = relocation.relocate(oldRoot) ?? oldRoot
                    newMacRoot = updatedRoot.path
                    newPath = FolderPathRelocation.relativePath(from: updatedRoot, to: newURL)
                } else {
                    newPath = newURL.path
                }
                let statement = try prepare(
                    "UPDATE ZPATHLOCATION SET ZRELATIVEPATH = ?, ZMACROOT = ? WHERE Z_PK = ?;", code: 7
                )
                defer { sqlite3_finalize(statement) }
                bindText(newPath, to: statement, at: 1)
                bindValue(newMacRoot, to: statement, at: 2)
                sqlite3_bind_int64(statement, 3, Int64(id))
                try executeDone(statement, code: 7)
            }
            for row in try reader.fetchCollectionRows() {
                guard [3, 4, 8, 36].contains(row["Z_ENT"] as? Int ?? -1),
                      let location = row["ZFOLDERLOCATION"] as? Int,
                      renamedLocationIDs.contains(location), let id = row["Z_PK"] as? Int else { continue }
                let statement = try prepare("UPDATE ZCOLLECTION SET ZNAME = ? WHERE Z_PK = ?;", code: 7)
                defer { sqlite3_finalize(statement) }
                bindText(relocation.destination.lastPathComponent, to: statement, at: 1)
                sqlite3_bind_int64(statement, 2, Int64(id))
                try executeDone(statement, code: 7)
            }
            // Both native settings-sidecar paths and the reconstruction's original-path
            // compatibility mirror move with the directory, retaining their path style.
            try relocateStoredFolderPaths(in: "ZIMAGE", columns: ["ZSIDECARPATH"],
                                          relocation: relocation, root: root)
            try relocateStoredFolderPaths(in: "ZDOCUMENTCONTENT", columns: [
                "ZCAPTUREFOLDER", "ZSELECTSFOLDER", "ZOUTPUTFOLDER", "ZTRASHFOLDER", "ZIMPORTFOLDER"
            ], relocation: relocation, root: root)
            // Newly reconstructed sessions may still use implicit default system folders.
            // Persist their renamed fallback too, otherwise reopening would return to Capture.
            let documentColumns = try tableColumns("ZDOCUMENTCONTENT")
            let info = try reader.fetchSessionInfo()
            if (info["ZDOCUMENTTYPE"] as? Int) == 0, let root {
                for (column, name) in [("ZCAPTUREFOLDER", "Capture"), ("ZSELECTSFOLDER", "Selects"),
                                       ("ZOUTPUTFOLDER", "Output"), ("ZTRASHFOLDER", "Trash")]
                    where documentColumns.contains(column) && info[column] == nil {
                    guard let updated = relocation.relocate(root.appendingPathComponent(name)) else { continue }
                    let statement = try prepare("UPDATE ZDOCUMENTCONTENT SET \(column) = ? WHERE \(column) IS NULL;", code: 7)
                    defer { sqlite3_finalize(statement) }
                    bindText(updated.path, to: statement, at: 1)
                    try executeDone(statement, code: 7)
                }
            }
            // No opaque archive is rewritten by this flow: only the measured text
            // columns above are relocated. The proprietary recipe/settings payloads
            // (.cos archives; the same undecodable format as POImporter:284, no
            // real sample exists) are deliberately left byte-identical - the
            // native relocation is not measurable without one, and string
            // replacement inside an opaque blob stays forbidden.
        }
    }

    private func relocateStoredFolderPaths(
        in table: String, columns: [String], relocation: FolderPathRelocation, root: URL?
    ) throws {
        let available = try tableColumns(table)
        for column in columns where available.contains(column) {
            let read = try prepare("SELECT Z_PK, \(column) FROM \(table) WHERE \(column) IS NOT NULL;", code: 7)
            var changes: [(Int64, String)] = []
            var result = sqlite3_step(read)
            while result == SQLITE_ROW {
                if let value = sqlite3_column_text(read, 1),
                   let path = relocation.relocateStoredPath(String(cString: value), relativeTo: root) {
                    changes.append((sqlite3_column_int64(read, 0), path))
                }
                result = sqlite3_step(read)
            }
            sqlite3_finalize(read)
            guard result == SQLITE_DONE else {
                throw sqliteError(database: try requireDatabase(), code: 7, operation: "read folder paths")
            }
            for (id, path) in changes {
                let update = try prepare("UPDATE \(table) SET \(column) = ? WHERE Z_PK = ?;", code: 7)
                defer { sqlite3_finalize(update) }
                bindText(path, to: update, at: 1)
                sqlite3_bind_int64(update, 2, id)
                try executeDone(update, code: 7)
            }
        }
    }

    private func folderURL(forImagePath path: String) throws -> URL? {
        if (path as NSString).isAbsolutePath {
            return URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL
        }
        return try documentFolderURL()?.appendingPathComponent(path)
            .deletingLastPathComponent().standardizedFileURL
    }

    private func pathLocations(reader: DatabaseReader) throws -> [Int: URL] {
        let root = try documentFolderURL()
        return Dictionary(uniqueKeysWithValues: try reader.fetchPathLocationRows().compactMap { row in
            guard let id = row["Z_PK"] as? Int,
                  let url = PathLocationResolver.resolve(row, documentFolder: root) else { return nil }
            return (id, url)
        })
    }

    /// FolderCollectionSync compares the immediate parent of each image path, not descendants.
    /// Update the persisted links alongside the path so reopening cannot resurrect stale folders.
    private func synchronizePhysicalFolderLinks(imageID: Int64, path: String) throws {
        guard !(try tableColumns("ZIMAGEINCOLLECTION")).isEmpty,
              let destination = try folderURL(forImagePath: path) else { return }
        let reader = DatabaseReader(database: try requireDatabase())
        let locations = try pathLocations(reader: reader)
        let folders = try reader.fetchCollectionRows().compactMap { row -> (Int64, URL)? in
            guard [3, 4, 8, 36].contains(row["Z_ENT"] as? Int ?? -1),
                  let id = row["Z_PK"] as? Int,
                  let locationID = row["ZFOLDERLOCATION"] as? Int,
                  let url = locations[locationID] else { return nil }
            return (Int64(id), url)
        }
        let hasVariantLinks = !(try tableColumns("ZVARIANTINCOLLECTION")).isEmpty
        for (collectionID, url) in folders {
            if url == destination {
                try insertPhysicalFolderLink(imageID: imageID, collectionID: collectionID)
            } else {
                try removePhysicalFolderLinks(imageID: imageID, collectionID: collectionID,
                                              hasVariantLinks: hasVariantLinks)
            }
        }
    }

    /// Reconciles a successfully scanned folder without deleting settings for absent originals.
    /// Other folders, albums, and smart collections are not affected by this snapshot.
    public func synchronizePhysicalFolderContents(path: String, presentImageUUIDs: Set<String>) throws {
        try performTransaction {
            guard !(try tableColumns("ZIMAGEINCOLLECTION")).isEmpty else { return }
            let reader = DatabaseReader(database: try requireDatabase())
            let locations = try pathLocations(reader: reader)
            guard let destination = PathLocationResolver.resolve(
                ["ZRELATIVEPATH": path, "ZISRELATIVE": (path as NSString).isAbsolutePath ? 0 : 1],
                documentFolder: try documentFolderURL()
            ) else { return }
            let folderIDs = try reader.fetchCollectionRows().compactMap { row -> Int64? in
                guard [3, 4, 8, 36].contains(row["Z_ENT"] as? Int ?? -1),
                      let id = row["Z_PK"] as? Int,
                      let locationID = row["ZFOLDERLOCATION"] as? Int,
                      locations[locationID] == destination else { return nil }
                return Int64(id)
            }
            guard !folderIDs.isEmpty else { return }
            let images = try reader.fetchImageRows()
            let presentIDs = Set(try images.compactMap { image -> Int64? in
                guard let uuid = image["ZIMAGEUUID"] as? String, presentImageUUIDs.contains(uuid),
                      let id = image["Z_PK"] as? Int else { return nil }
                let folder: URL?
                if let locationID = image["ZIMAGELOCATION"] as? Int {
                    folder = locations[locationID]
                } else if let legacyPath = image["ZSIDECARPATH"] as? String,
                          (legacyPath as NSString).lastPathComponent == (image["ZIMAGEFILENAME"] as? String) {
                    folder = try folderURL(forImagePath: legacyPath)
                } else {
                    folder = nil
                }
                return folder == destination ? Int64(id) : nil
            })
            let imageLinks = try reader.fetchImageCollectionRows()
            let hasVariantLinks = !(try tableColumns("ZVARIANTINCOLLECTION")).isEmpty
            let variantLinks = hasVariantLinks ? try reader.fetchVariantCollectionRows() : []
            let variantImages = Dictionary(uniqueKeysWithValues: try reader.fetchVariantRows().compactMap { row -> (Int, Int64)? in
                guard let id = row["Z_PK"] as? Int, let imageID = row["ZIMAGE"] as? Int else { return nil }
                return (id, Int64(imageID))
            })
            for collectionID in folderIDs {
                let linkedIDs = Set(imageLinks.compactMap { row -> Int64? in
                    guard (row["ZCOLLECTION"] as? Int) == Int(collectionID), let id = row["ZIMAGE"] as? Int else { return nil }
                    return Int64(id)
                }).union(variantLinks.compactMap { row -> Int64? in
                    guard (row["ZCOLLECTION"] as? Int) == Int(collectionID), let id = row["ZVARIANT"] as? Int else { return nil }
                    return variantImages[id]
                })
                for imageID in linkedIDs.subtracting(presentIDs) {
                    try removePhysicalFolderLinks(imageID: imageID, collectionID: collectionID,
                                                  hasVariantLinks: hasVariantLinks)
                }
                for imageID in presentIDs.subtracting(linkedIDs) {
                    try insertPhysicalFolderLink(imageID: imageID, collectionID: collectionID)
                }
            }
            // Measured sync-job law (FolderCollectionSyncJob initWithFolderCollection:
            // priority: 0x27e7a0): the default job sets canInsertImages=YES,
            // canRemoveImages=YES, recursive=NO, newImagesOnly=NO, type=0, no searched
            // collections - folder sync mirrors the directory, so absent members drop
            // out natively (removeVariantsFromCatalog: exists for catalog mode, while
            // _reuseImagesFromContext: re-attaches returning originals). The port keeps
            // the graphs deliberately: retention lets a returning original reuse its
            // identifiers, variants, edits and album links, and the per-collection-type
            // transient gating (BaseObject isTransient, transientFetchArrayForClass:)
            // that decides which collections actually reclaim is Main-side. This stays
            // a documented divergence until that gating is measurable.
        }
    }

    private func removePhysicalFolderLinks(imageID: Int64, collectionID: Int64, hasVariantLinks: Bool) throws {
        let remove = try prepare("DELETE FROM ZIMAGEINCOLLECTION WHERE ZIMAGE = ? AND ZCOLLECTION = ?;", code: 31)
        defer { sqlite3_finalize(remove) }
        sqlite3_bind_int64(remove, 1, imageID)
        sqlite3_bind_int64(remove, 2, collectionID)
        try executeDone(remove, code: 31)
        if hasVariantLinks {
            let variants = try prepare("""
                DELETE FROM ZVARIANTINCOLLECTION WHERE ZCOLLECTION = ?
                AND ZVARIANT IN (SELECT Z_PK FROM ZVARIANT WHERE ZIMAGE = ?);
                """, code: 31)
            defer { sqlite3_finalize(variants) }
            sqlite3_bind_int64(variants, 1, collectionID)
            sqlite3_bind_int64(variants, 2, imageID)
            try executeDone(variants, code: 31)
        }
    }

    private func insertPhysicalFolderLink(imageID: Int64, collectionID: Int64) throws {
        let insert = try prepare("""
            INSERT INTO ZIMAGEINCOLLECTION (Z_ENT, ZCOLLECTION, ZIMAGE)
            SELECT 47, ?, ? WHERE NOT EXISTS (
                SELECT 1 FROM ZIMAGEINCOLLECTION WHERE ZCOLLECTION = ? AND ZIMAGE = ?
            );
            """, code: 31)
        defer { sqlite3_finalize(insert) }
        sqlite3_bind_int64(insert, 1, collectionID)
        sqlite3_bind_int64(insert, 2, imageID)
        sqlite3_bind_int64(insert, 3, collectionID)
        sqlite3_bind_int64(insert, 4, imageID)
        try executeDone(insert, code: 31)
    }

    private func populatePhysicalFolder(collectionID: Int64, path: String) throws {
        guard !(try tableColumns("ZIMAGEINCOLLECTION")).isEmpty else { return }
        let reader = DatabaseReader(database: try requireDatabase())
        let locations = try pathLocations(reader: reader)
        guard let destination = PathLocationResolver.resolve(
            ["ZRELATIVEPATH": path, "ZISRELATIVE": (path as NSString).isAbsolutePath ? 0 : 1],
            documentFolder: try documentFolderURL()
        ) else { return }
        for image in try reader.fetchImageRows() {
            guard let imageID = image["Z_PK"] as? Int else { continue }
            let folder: URL?
            if let id = image["ZIMAGELOCATION"] as? Int, let location = locations[id] {
                folder = location
            } else if let legacyPath = image["ZSIDECARPATH"] as? String,
                      (legacyPath as NSString).lastPathComponent == (image["ZIMAGEFILENAME"] as? String) {
                folder = try folderURL(forImagePath: legacyPath)
            } else {
                folder = nil
            }
            if folder == destination {
                try insertPhysicalFolderLink(imageID: Int64(imageID), collectionID: collectionID)
            }
        }
    }

    /// Deletes an image's persisted variant graph and collection memberships in one transaction.
    /// The original session schema and our reconstructed schema have different auxiliary tables.
    public func deleteImageGraph(uuid: String) throws {
        try performTransaction {
            let lookup = try prepare("SELECT Z_PK FROM ZIMAGE WHERE ZIMAGEUUID = ?;", code: 29)
            bindText(uuid, to: lookup, at: 1)
            let step = sqlite3_step(lookup)
            let imageID = step == SQLITE_ROW ? sqlite3_column_int64(lookup, 0) : 0
            sqlite3_finalize(lookup)
            guard step == SQLITE_ROW else {
                throw NSError(domain: "DataCore", code: 29,
                              userInfo: [NSLocalizedDescriptionKey: "Image not found in the open document."])
            }

            let variantIDs = "SELECT Z_PK FROM ZVARIANT WHERE ZIMAGE = ?"
            let layerIDs = "SELECT Z_PK FROM ZVARIANTLAYER WHERE ZVARIANT IN (\(variantIDs))"
            let deletes: [(table: String, columns: [String], predicate: String)] = [
                ("ZIMAGEINCOLLECTION", ["ZIMAGE"], "ZIMAGE = ?"),
                ("ZIMAGEINCOLLECTIONPROPERTIES", ["ZIMAGE"], "ZIMAGE = ?"),
                ("ZVARIANTINCOLLECTION", ["ZVARIANT"], "ZVARIANT IN (\(variantIDs))"),
                ("ZSELECTEDVARIANTS", ["ZSELECTEDVARIANTS"], "ZSELECTEDVARIANTS IN (\(variantIDs))"),
                ("ZPROCESSHISTORY", ["ZVARIANT"], "ZVARIANT IN (\(variantIDs))"),
                ("ZMETADATA", ["ZIMAGE", "ZVARIANT"], "ZIMAGE = ? OR ZVARIANT IN (\(variantIDs))"),
                ("ZVARIANTMETADATA", ["ZLAYER"], "ZLAYER IN (\(layerIDs))"),
                ("ZVARIANTLAYER", ["ZVARIANT"], "ZVARIANT IN (\(variantIDs))"),
                ("ZVARIANT", ["ZIMAGE"], "ZIMAGE = ?"),
                ("ZSIDECAR", ["ZIMAGE"], "ZIMAGE = ?"),
            ]
            for item in deletes {
                let available = try tableColumns(item.table)
                guard Set(item.columns).isSubset(of: available) else { continue }
                let statement = try prepare("DELETE FROM \(item.table) WHERE \(item.predicate);", code: 29)
                defer { sqlite3_finalize(statement) }
                // Every nested query in this fixed schema is scoped to the same image row.
                for index in 1...Int32(item.predicate.filter { $0 == "?" }.count) {
                    sqlite3_bind_int64(statement, index, imageID)
                }
                try executeDone(statement, code: 29)
            }
            let removeImage = try prepare("DELETE FROM ZIMAGE WHERE Z_PK = ?;", code: 29)
            defer { sqlite3_finalize(removeImage) }
            sqlite3_bind_int64(removeImage, 1, imageID)
            try executeDone(removeImage, code: 29)
            guard sqlite3_changes(try requireDatabase()) == 1 else {
                throw NSError(domain: "DataCore", code: 29,
                              userInfo: [NSLocalizedDescriptionKey: "Image could not be deleted."])
            }
            // ZSELECTEDVARIANTS pruned above (measured link table: ZSELECTEDINCOLLECTIONS
            // -> ZCOLLECTION.Z_PK, ZSELECTEDVARIANTS -> ZVARIANT.Z_PK; entity 37 in the
            // measured registry). BLOCKED(original parity): the proprietary cache and
            // mask assets still require their document-bundle locations and opaque
            // archive payloads (.comask/.cos) before they can be pruned; the settings
            // sidecar group is documented in TrashManager's measured auxiliary law.
        }
    }

    private func tableColumns(_ table: String) throws -> Set<String> {
        let statement = try prepare("PRAGMA table_info(\(table));", code: 29)
        defer { sqlite3_finalize(statement) }
        var columns = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) {
                columns.insert(String(cString: name))
            }
        }
        return columns
    }

    /// Mirrors the original deletion helper: remove non-smart memberships and link the image
    /// to the document's Trash collection. Returned links support restoration in the current process.
    public func moveImageToTrashCollections(uuid: String, userCollectionsOnly: Bool = false) throws -> DCTrashCollectionLinks {
        try performTransaction {
            let imageID = try imageRowID(uuid: uuid)
            let trashID = try documentTrashCollectionID()
            // The original helper excludes the root and smart albums for user collections.
            // Sessions additionally relocate physical-folder links with the original file.
            let eligibleEntities = userCollectionsOnly ? "c.Z_ENT IN (2, 7)" : "c.Z_ENT != 5"
            let eligible = "\(eligibleEntities) AND c.Z_PK NOT IN (SELECT ZROOTCOLLECTION FROM ZDOCUMENTCONTENT WHERE ZROOTCOLLECTION IS NOT NULL)"
            var imageLinks: [DCTrashCollectionLinks.ImageLink] = []
            var variantLinks: [DCTrashCollectionLinks.VariantLink] = []
            let hasImageLinks = !(try tableColumns("ZIMAGEINCOLLECTION")).isEmpty
            let hasVariantLinks = !(try tableColumns("ZVARIANTINCOLLECTION")).isEmpty

            if hasImageLinks {
                let statement = try prepare("""
                    SELECT link.Z_ENT, link.ZCOLLECTION
                    FROM ZIMAGEINCOLLECTION link JOIN ZCOLLECTION c ON c.Z_PK = link.ZCOLLECTION
                    WHERE link.ZIMAGE = ? AND \(eligible) AND link.ZCOLLECTION != COALESCE(?, -1);
                    """, code: 30)
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_int64(statement, 1, imageID)
                if let trashID { sqlite3_bind_int64(statement, 2, trashID) }
                while true {
                    let result = sqlite3_step(statement)
                    if result == SQLITE_DONE { break }
                    guard result == SQLITE_ROW else {
                        throw sqliteError(database: try requireDatabase(), code: 30, operation: "read image memberships")
                    }
                    imageLinks.append(.init(
                        entity: sqlite3_column_int(statement, 0),
                        collectionID: sqlite3_column_int64(statement, 1)
                    ))
                }
            }
            if hasVariantLinks {
                let statement = try prepare("""
                    SELECT link.Z_ENT, link.ZCOLLECTION, link.ZVARIANT
                    FROM ZVARIANTINCOLLECTION link
                    JOIN ZCOLLECTION c ON c.Z_PK = link.ZCOLLECTION
                    JOIN ZVARIANT v ON v.Z_PK = link.ZVARIANT
                    WHERE v.ZIMAGE = ? AND \(eligible) AND link.ZCOLLECTION != COALESCE(?, -1);
                    """, code: 30)
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_int64(statement, 1, imageID)
                if let trashID { sqlite3_bind_int64(statement, 2, trashID) }
                while true {
                    let result = sqlite3_step(statement)
                    if result == SQLITE_DONE { break }
                    guard result == SQLITE_ROW else {
                        throw sqliteError(database: try requireDatabase(), code: 30, operation: "read variant memberships")
                    }
                    variantLinks.append(.init(
                        entity: sqlite3_column_int(statement, 0),
                        collectionID: sqlite3_column_int64(statement, 1),
                        variantID: sqlite3_column_int64(statement, 2)
                    ))
                }
            }
            for link in imageLinks {
                let remove = try prepare(
                    "DELETE FROM ZIMAGEINCOLLECTION WHERE ZIMAGE = ? AND ZCOLLECTION = ?;", code: 30
                )
                defer { sqlite3_finalize(remove) }
                sqlite3_bind_int64(remove, 1, imageID)
                sqlite3_bind_int64(remove, 2, link.collectionID)
                try executeDone(remove, code: 30)
            }
            for link in variantLinks {
                let remove = try prepare(
                    "DELETE FROM ZVARIANTINCOLLECTION WHERE ZVARIANT = ? AND ZCOLLECTION = ?;", code: 30
                )
                defer { sqlite3_finalize(remove) }
                sqlite3_bind_int64(remove, 1, link.variantID)
                sqlite3_bind_int64(remove, 2, link.collectionID)
                try executeDone(remove, code: 30)
            }

            var addedTrashID: Int64?
            if hasImageLinks, let trashID {
                let insert = try prepare("""
                    INSERT INTO ZIMAGEINCOLLECTION (Z_ENT, ZCOLLECTION, ZIMAGE)
                    SELECT 47, ?, ? WHERE NOT EXISTS (
                        SELECT 1 FROM ZIMAGEINCOLLECTION WHERE ZCOLLECTION = ? AND ZIMAGE = ?
                    );
                    """, code: 30)
                defer { sqlite3_finalize(insert) }
                sqlite3_bind_int64(insert, 1, trashID)
                sqlite3_bind_int64(insert, 2, imageID)
                sqlite3_bind_int64(insert, 3, trashID)
                sqlite3_bind_int64(insert, 4, imageID)
                try executeDone(insert, code: 30)
                if sqlite3_changes(try requireDatabase()) > 0 { addedTrashID = trashID }
            }
            return DCTrashCollectionLinks(imageLinks: imageLinks, variantLinks: variantLinks,
                                          addedTrashCollectionID: addedTrashID)
        }
    }

    public func restoreImageCollectionLinks(uuid: String, links: DCTrashCollectionLinks?) throws {
        try performTransaction {
            let imageID = try imageRowID(uuid: uuid)
            let trashID = try links?.addedTrashCollectionID ?? documentTrashCollectionID()
            if let trashID, !(try tableColumns("ZIMAGEINCOLLECTION")).isEmpty {
                let remove = try prepare(
                    "DELETE FROM ZIMAGEINCOLLECTION WHERE ZIMAGE = ? AND ZCOLLECTION = ?;", code: 30
                )
                defer { sqlite3_finalize(remove) }
                sqlite3_bind_int64(remove, 1, imageID)
                sqlite3_bind_int64(remove, 2, trashID)
                try executeDone(remove, code: 30)
            }
            for link in links?.imageLinks ?? [] {
                let insert = try prepare("""
                    INSERT INTO ZIMAGEINCOLLECTION (Z_ENT, ZCOLLECTION, ZIMAGE)
                    SELECT ?, ?, ? WHERE EXISTS (SELECT 1 FROM ZCOLLECTION WHERE Z_PK = ?)
                    AND NOT EXISTS (SELECT 1 FROM ZIMAGEINCOLLECTION WHERE ZCOLLECTION = ? AND ZIMAGE = ?);
                    """, code: 30)
                defer { sqlite3_finalize(insert) }
                sqlite3_bind_int(insert, 1, link.entity)
                sqlite3_bind_int64(insert, 2, link.collectionID)
                sqlite3_bind_int64(insert, 3, imageID)
                sqlite3_bind_int64(insert, 4, link.collectionID)
                sqlite3_bind_int64(insert, 5, link.collectionID)
                sqlite3_bind_int64(insert, 6, imageID)
                try executeDone(insert, code: 30)
            }
            for link in links?.variantLinks ?? [] {
                let insert = try prepare("""
                    INSERT INTO ZVARIANTINCOLLECTION (Z_ENT, ZCOLLECTION, ZVARIANT)
                    SELECT ?, ?, ? WHERE EXISTS (SELECT 1 FROM ZCOLLECTION WHERE Z_PK = ?)
                    AND EXISTS (SELECT 1 FROM ZVARIANT WHERE Z_PK = ?)
                    AND NOT EXISTS (SELECT 1 FROM ZVARIANTINCOLLECTION WHERE ZCOLLECTION = ? AND ZVARIANT = ?);
                    """, code: 30)
                defer { sqlite3_finalize(insert) }
                sqlite3_bind_int(insert, 1, link.entity)
                sqlite3_bind_int64(insert, 2, link.collectionID)
                sqlite3_bind_int64(insert, 3, link.variantID)
                sqlite3_bind_int64(insert, 4, link.collectionID)
                sqlite3_bind_int64(insert, 5, link.variantID)
                sqlite3_bind_int64(insert, 6, link.collectionID)
                sqlite3_bind_int64(insert, 7, link.variantID)
                try executeDone(insert, code: 30)
            }
        }
    }

    private func imageRowID(uuid: String) throws -> Int64 {
        let statement = try prepare("SELECT Z_PK FROM ZIMAGE WHERE ZIMAGEUUID = ?;", code: 30)
        defer { sqlite3_finalize(statement) }
        bindText(uuid, to: statement, at: 1)
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw NSError(domain: "DataCore", code: 30,
                          userInfo: [NSLocalizedDescriptionKey: "Image not found in the open document."])
        }
        return sqlite3_column_int64(statement, 0)
    }

    private func documentTrashCollectionID() throws -> Int64? {
        let statement = try prepare("""
            SELECT root.ZTRASHCOLLECTION FROM ZDOCUMENTCONTENT document
            JOIN ZCOLLECTION root ON root.Z_PK = document.ZROOTCOLLECTION
            JOIN ZCOLLECTION trash ON trash.Z_PK = root.ZTRASHCOLLECTION LIMIT 1;
            """, code: 30)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              sqlite3_column_type(statement, 0) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(statement, 0)
    }
    
    /// Reconstructed logic for creating a variant for an image.
    public func createVariant(uuid: String, imagePK: Int) throws {
        _ = try insertVariant(uuid: uuid, imagePK: imagePK, index: nil, engine: nil)
    }

    private func insertVariant(uuid: String, imagePK: Int, index: Int?, engine: Int?) throws
        -> (variant: Int, defaults: Int, adjustments: Int, combined: Int) {
        let query = index == nil
            ? "INSERT INTO ZVARIANT (Z_ENT, ZVARIANTUUID, ZIMAGE, ZISMODIFIED) VALUES (15, ?, ?, 0);"
            : "INSERT INTO ZVARIANT (Z_ENT, ZVARIANTUUID, ZIMAGE, ZISMODIFIED, ZINDEX, ZPROCESSINGENGINE) VALUES (15, ?, ?, 0, ?, ?);"
        let database = try requireDatabase()
        let statement = try prepare(query, code: 6)
        bindText(uuid, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, sqlite3_int64(imagePK))
        if let index {
            bindValue(index, to: statement, at: 3)
            bindValue(engine, to: statement, at: 4)
        }
        do {
            try executeDone(statement, code: 6)
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
        sqlite3_finalize(statement)
        let variantPK = Int(sqlite3_last_insert_rowid(database))
        
        // Create default + adjustment + combined settings layers to match the C1 schema expectations.
        // TODO: Capture One seeds layer presets and canvas sizes; we only create empty layers for now.
        let defaultLayerPK = try createVariantLayer(variantPK: variantPK, entityType: 18)
        let adjustmentLayerPK = try createVariantLayer(variantPK: variantPK, entityType: 17)
        let combinedLayerPK = try createVariantLayer(variantPK: variantPK, entityType: 20)
        
        try updateVariantLayerLinks(
            variantPK: variantPK,
            defaultLayerPK: defaultLayerPK,
            adjustmentLayerPK: adjustmentLayerPK,
            combinedLayerPK: combinedLayerPK
        )
        return (variantPK, defaultLayerPK, adjustmentLayerPK, combinedLayerPK)
    }

    package func createRestoredVariant(
        uuid: String, imagePK: Int, index: Int, engine: Int?, defaults: [String: Any],
        adjustments: [String: Any], styles: [[String: Any]], locals: [(LocalLayerRecord, [String: Any])]
    ) throws {
        let layers = try insertVariant(uuid: uuid, imagePK: imagePK, index: index, engine: engine)
        let supported = try tableColumns("ZVARIANTLAYER")
        func available(_ settings: [String: Any]) -> [String: Any] {
            settings.filter { supported.contains($0.key) }
        }
        try updateLayerSettings(available(defaults), layerPK: layers.defaults)
        try updateLayerSettings(available(adjustments), layerPK: layers.adjustments)
        let combined = ([adjustments] + styles).reduce(defaults) { current, next in
            current.merging(next) { _, later in later }
        }
        try updateLayerSettings(available(combined), layerPK: layers.combined)

        for (index, style) in styles.enumerated() {
            let row = try createVariantLayer(variantPK: layers.variant, entityType: 19)
            var settings = available(style)
            settings["ZINDEX"] = index
            try updateLayerSettings(settings, layerPK: row)
        }

        let rowIDs = try synchronizeLocalLayers(variantUUID: uuid, layers: locals.map { $0.0 }, isModified: true)
        for (rowID, local) in zip(rowIDs, locals) {
            try updateLayerSettings(available(local.1), layerPK: Int(rowID))
        }
    }

    /// Reconciles only user-visible local layers; the three technical variant layers are immutable here.
    /// Capture One 16.7 stores local opacity on a 0...100 scale and uses Z_ENT = 23.
    public func synchronizeLocalLayers(variantUUID: String, layers: [LocalLayerRecord], isModified: Bool) throws -> [Int64] {
        try synchronizeLocalLayers(variantUUID: variantUUID, layers: layers, isModified: isModified, adjustmentUpdates: [:])
    }

    package func synchronizeLocalLayers(variantUUID: String, layers: [LocalLayerRecord], isModified: Bool,
                                        adjustmentUpdates: [Int: [String: Any]]) throws -> [Int64] {
        try performTransaction {
            let database = try requireDatabase()
            let variantQuery = "SELECT Z_PK, ZDEFAULTLAYER, ZADJUSTMENTLAYER, ZCOMBINEDSETTINGS FROM ZVARIANT WHERE ZVARIANTUUID = ? LIMIT 1;"
            let variantStatement = try prepare(variantQuery, code: 25)
            bindText(variantUUID, to: variantStatement, at: 1)
            guard sqlite3_step(variantStatement) == SQLITE_ROW else {
                sqlite3_finalize(variantStatement)
                throw NSError(domain: "DataCore", code: 25,
                              userInfo: [NSLocalizedDescriptionKey: "Variant \(variantUUID) is not in the active database."])
            }
            let variantID = sqlite3_column_int64(variantStatement, 0)
            let internalIDs = Set((1...3).map { sqlite3_column_int64(variantStatement, Int32($0)) })
            sqlite3_finalize(variantStatement)

            let existingStatement = try prepare("""
                SELECT Z_PK FROM ZVARIANTLAYER WHERE ZVARIANT = ? AND COALESCE(Z_ENT, 0) <> 19;
                """, code: 25)
            sqlite3_bind_int64(existingStatement, 1, variantID)
            var existing = Set<Int64>()
            while true {
                let result = sqlite3_step(existingStatement)
                if result == SQLITE_DONE { break }
                guard result == SQLITE_ROW else {
                    sqlite3_finalize(existingStatement)
                    throw sqliteError(database: database, code: 25, operation: "read local layers")
                }
                let rowID = sqlite3_column_int64(existingStatement, 0)
                if !internalIDs.contains(rowID) { existing.insert(rowID) }
            }
            sqlite3_finalize(existingStatement)

            let columns = adjustmentUpdates.isEmpty ? [] : try tableColumns("ZVARIANTLAYER")
            var retained = Set<Int64>()
            var resolvedIDs: [Int64] = []
            for layer in layers {
                guard layer.opacity.isFinite else {
                    throw NSError(domain: "DataCore", code: 25,
                                  userInfo: [NSLocalizedDescriptionKey: "Layer opacity must be finite."])
                }
                let opacity = min(max(layer.opacity, 0), 1) * 100
                let rowID: Int64
                if let requestedID = layer.rowID, existing.contains(requestedID), !retained.contains(requestedID) {
                    let statement = try prepare("""
                        UPDATE ZVARIANTLAYER SET ZINDEX = ?, ZNAME = ?, ZOPACITY = ?, ZENABLED = ?, ZMASKUUID = ?,
                            ZLAYERSELECTPOINT = ?
                        WHERE Z_PK = ? AND ZVARIANT = ?;
                        """, code: 25)
                    sqlite3_bind_int64(statement, 1, sqlite3_int64(layer.index))
                    bindText(layer.name, to: statement, at: 2)
                    sqlite3_bind_double(statement, 3, opacity)
                    sqlite3_bind_int(statement, 4, layer.isVisible ? 1 : 0)
                    bindValue(layer.maskUUID, to: statement, at: 5)
                    bindValue(layer.selectPoint, to: statement, at: 6)
                    sqlite3_bind_int64(statement, 7, requestedID)
                    sqlite3_bind_int64(statement, 8, variantID)
                    defer { sqlite3_finalize(statement) }
                    try executeDone(statement, code: 25)
                    rowID = requestedID
                } else {
                    let statement = try prepare("""
                        INSERT INTO ZVARIANTLAYER
                            (Z_ENT, ZVARIANT, ZINDEX, ZNAME, ZOPACITY, ZENABLED, ZMASKUUID, ZLAYERSELECTPOINT)
                        VALUES (23, ?, ?, ?, ?, ?, ?, ?);
                        """, code: 25)
                    sqlite3_bind_int64(statement, 1, variantID)
                    sqlite3_bind_int64(statement, 2, sqlite3_int64(layer.index))
                    bindText(layer.name, to: statement, at: 3)
                    sqlite3_bind_double(statement, 4, opacity)
                    sqlite3_bind_int(statement, 5, layer.isVisible ? 1 : 0)
                    bindValue(layer.maskUUID, to: statement, at: 6)
                    bindValue(layer.selectPoint, to: statement, at: 7)
                    defer { sqlite3_finalize(statement) }
                    try executeDone(statement, code: 25)
                    rowID = sqlite3_last_insert_rowid(database)
                }
                if let fields = adjustmentUpdates[layer.index] {
                    guard Set(fields.keys).isSubset(of: columns) else {
                        throw NSError(domain: "DataCore", code: 25,
                                      userInfo: [NSLocalizedDescriptionKey: "The local adjustment columns are unavailable in the open document."])
                    }
                    try updateLayerSettings(fields, layerPK: Int(rowID))
                }
                retained.insert(rowID)
                resolvedIDs.append(rowID)
            }

            let deleteStatement = try prepare("DELETE FROM ZVARIANTLAYER WHERE Z_PK = ? AND ZVARIANT = ?;", code: 25)
            defer { sqlite3_finalize(deleteStatement) }
            for rowID in existing.subtracting(retained) {
                sqlite3_reset(deleteStatement)
                sqlite3_clear_bindings(deleteStatement)
                sqlite3_bind_int64(deleteStatement, 1, rowID)
                sqlite3_bind_int64(deleteStatement, 2, variantID)
                try executeDone(deleteStatement, code: 25)
            }
            // Measured stance: the mask pack is one shared archive per image - its
            // roots are referenced by ZMASKUUID values across variants, retouching
            // and the undo history (NativeMaskArchive's clone law preserves old
            // roots verbatim for exactly that sharing), so the database alone
            // cannot decide orphanhood. A root is released only when the pack is
            // next rewritten without it, which the native does inside the compiled
            // save path; the port keeps unreferenced rows rather than deleting
            // payload another owner may still claim.
            let modifiedStatement = try prepare("UPDATE ZVARIANT SET ZISMODIFIED = ? WHERE Z_PK = ?;", code: 25)
            defer { sqlite3_finalize(modifiedStatement) }
            sqlite3_bind_int(modifiedStatement, 1, isModified ? 1 : 0)
            sqlite3_bind_int64(modifiedStatement, 2, variantID)
            try executeDone(modifiedStatement, code: 25)
            return resolvedIDs
        }
    }

    /// Applies the adjustment vocabulary currently represented by the reconstructed layer schema.
    public func applyStyleAdjustments(variantUUID: String, adjustments: [String: Any]) throws {
        try applyStyleAdjustments(variantUUID: variantUUID, adjustments: adjustments, toRestoredVariant: false)
    }

    package func applyStyleAdjustments(variantUUID: String, adjustments: [String: Any], toRestoredVariant: Bool) throws {
        guard let defaultLayerPK = try fetchDefaultLayerPK(variantUUID: variantUUID) else { return }
        
        // Map supported adjustments directly onto ZVARIANTLAYER columns.
        let supportedKeys: Set<String> = [
            "ZEXPOSURE",
            "ZCONTRAST",
            "ZSATURATION",
            "ZBRIGHTNESS",
            "ZCLARITY",
            "ZCLARITYSTRUCTURE",
            "ZCLARITYMETHOD",
            "ZHIGHLIGHTRECOVERY",
            "ZSHADOWRECOVERY",
            "ZWHITERECOVERY",
            "ZBLACKRECOVERY",
            "ZDEHAZEAMOUNT",
            "ZDEHAZECOLOR",
            "ZCALCULATEDDEHAZECOLOR",
            "ZDEHAZELEVELHIGH",
            "ZDEHAZELEVELLOW",
            "ZLEVELSHIGHLIGHT",
            "ZLEVELSSHADOW",
            "ZLEVELSTARGETHIGHLIGHT",
            "ZLEVELSTARGETSHADOW",
            "ZLEVELSTARGETENABLE",
            "ZGRADATIONCURVE",
            "ZGRADATIONCURVERED",
            "ZGRADATIONCURVEGREEN",
            "ZGRADATIONCURVEBLUE",
            "ZGRADATIONCURVEY",
            "ZFILMCURVE",
            "ZWHITEBALANCE",
            "ZICCPROFILE",
            "ZROTATION",
            "ZFLIP",
            "ZCROP",
            "ZCROPOUTSIDEIMAGE",
            "ZCROPASPECTRATIONAME",
            "ZCANVASSIZE",
            "ZIMAGEDIMENSIONS",
            "ZMIDTONE",
            "ZOPACITY",
            "ZUSMAMOUNT",
            "ZUSMRADIUS",
            "ZUSMTHRESHOLD",
            "ZUSMHALOCONTROL",
            "ZUSMMETHOD",
            "ZNOISEREDUCTIONAMOUNT",
            "ZNOISEDETAILSAMOUNT",
            "ZCNRAMOUNT",
            "ZCLEANLONGEXPOSUREAMOUNT",
            "ZFILMGRAINAMOUNT",
            "ZFILMGRAINDENSITY",
            "ZFILMGRAINGRANULARITY",
            "ZFILMGRAINTYPE",
            "ZFINEGRAINAMOUNT",
            "ZTECHNICALPROCESSINGMETHOD",
            "ZCOLORBALANCE",
            "ZCOLORBALANCESHADOW",
            "ZCOLORBALANCEMIDTONE",
            "ZCOLORBALANCEHIGHLIGHT",
            "ZCOLORCORRECTIONS",
            "ZCORRESPONDINGPOINTS",
            "ZLENSAPERTURE",
            "ZLENSFOCALLENGTH",
            "ZLENSDISTORTION",
            "ZLENSLIGHTFALLOFF",
            "ZLENSLCC",
            "ZLENSLCCLIGHTFALLOFF",
            "ZLENSLCCLIGHTFALLOFFAMOUNT",
            "ZLENSLCCBITMAPHASH",
            "ZLENSOPTICCENTER",
            "ZLENSOPTICCENTERENABLED",
            "ZLENSSHIFT",
            "ZLENSSHIFTDIRECTION",
            "ZLENSSHIFTXY",
            "ZLENSTILT",
            "ZLENSTILTDIRECTION",
            "ZLENSRADIALBLUR",
            "ZLENSCOLORCASTENABLED",
            "ZLENSCHROMABRENABLED",
            "ZLENSCHROMABRORIGIN",
            "ZLENSCUSTOMCHROMABR",
            "ZLENSCUSTOMCHROMABRNAME",
            "ZLENSDEFAULTCHROMABR",
            "ZLENSCHROMAFRINGING",
            "ZLENSPURPLEFRINGINGAMOUNT",
            "ZLENSVIGNETTING",
            "ZLENSDUSTREMOVALENABLED",
            "ZLENSIDGUID",
            "ZLENSREVISIONIDGUID",
            "ZLENSDIFFRACTIONCORRECTIONENABLED",
            "ZGEOMETRYCANVASCLIPPING",
            "ZGEOMETRYKEYSTONEAMOUNT",
            "ZGEOMETRYKEYSTONEASPECT",
            "ZGEOMETRYKEYSTONEFOCALLENGTH",
            "ZGEOMETRYKEYSTONETILTX",
            "ZGEOMETRYKEYSTONETILTY",
            "ZGEOMETRYKEYSTONESKEW",
            "ZBWENABLED",
            "ZBWRED",
            "ZBWYELLOW",
            "ZBWGREEN",
            "ZBWCYAN",
            "ZBWBLUE",
            "ZBWMAGENTA",
            "ZBWLIGHTTONEHUE",
            "ZBWLIGHTTONESATURATION",
            "ZBWDARKTONEHUE",
            "ZBWDARKTONESATURATION",
            "ZMOIRE",
            "ZSPOTS",
            "ZRELATIVESPOTS",
            "ZRELATIVEDUST",
            "ZMASKUUID",
            "ZBRUSHSTYLEUUID",
            "ZBRUSHSTYLENAME",
            "ZBRUSHSIZE",
            "ZBRUSHHARDNESS",
            "ZBRUSHOPACITY",
            "ZBRUSHFLOW",
            "ZBRUSHAIRBRUSH",
            "ZBRUSHUSEPENPRESSURE",
            "ZBRUSHAUTOMASK",
            "ZERASERSIZE",
            "ZERASERHARDNESS",
            "ZERASEROPACITY",
            "ZERASERFLOW",
            "ZERASERAIRBRUSH",
            "ZERASERUSEPENPRESSURE",
            "ZERASERAUTOMASK",
            "ZLAYERSELECTPOINT",
            "ZSTYLEUUID",
            "ZSTYLESOURCE",
            "ZSTYLEMODIFIED"
        ]
        
        let filtered = adjustments.filter { supportedKeys.contains($0.key) }
        guard !filtered.isEmpty else {
            // TODO: The style only contained unsupported keys; wire these once the corresponding schema
            // bindings and adjustment persistence are implemented.
            if !adjustments.isEmpty {
                print("[DataCore] Style adjustments contained unsupported keys: \(Array(adjustments.keys).sorted())")
            }
            return
        }
        
        if toRestoredVariant {
            let row = try DatabaseReader(database: requireDatabase()).fetchVariantRow(uuid: variantUUID)
            let editablePK = row["ZADJUSTMENTLAYER"] as? Int ?? defaultLayerPK
            try updateLayerSettings(filtered, layerPK: editablePK)
            if let combinedPK = row["ZCOMBINEDSETTINGS"] as? Int, combinedPK != editablePK {
                try updateLayerSettings(filtered, layerPK: combinedPK)
            }
        } else {
            try updateLayerSettings(filtered, layerPK: defaultLayerPK)
        }

        let modifiedQuery = "UPDATE ZVARIANT SET ZISMODIFIED = 1 WHERE ZVARIANTUUID = ?;"
        let modifiedStatement = try prepare(modifiedQuery, code: 13)
        defer { sqlite3_finalize(modifiedStatement) }
        bindText(variantUUID, to: modifiedStatement, at: 1)
        try executeDone(modifiedStatement, code: 13)
    }

    /// Called within the adjustment transaction. Older OpenC1 documents
    /// have only filesystem sidecars. Keep their schema intact.
    package func registerLCC(name: String, displayName: String, fileHash: String) throws {
        let database = try requireDatabase()
        guard try tableColumns("ZSIDECAR").isSuperset(of: ["ZNAME", "ZDISPLAYNAME", "ZTYPE", "ZFILEHASH"]) else { return }
        if let prior = try DatabaseReader(database: database).lccRegistration(name: name) {
            guard prior.hash == fileHash else {
                throw NSError(domain: "DataCore", code: 13, userInfo: [
                    NSLocalizedDescriptionKey: "The LCC name already refers to another profile."])
            }
            return
        }
        let statement = try prepare("""
            INSERT INTO ZSIDECAR (Z_ENT, ZNAME, ZDISPLAYNAME, ZTYPE, ZFILEHASH) VALUES (?, ?, ?, 1, ?);
            """, code: 13)
        defer { sqlite3_finalize(statement) }
        bindValue(EntityIdentifiers.identifier(named: "Sidecar", in: database) ?? 29, to: statement, at: 1)
        bindText(name, to: statement, at: 2)
        bindText(displayName, to: statement, at: 3)
        bindText(fileHash, to: statement, at: 4)
        try executeDone(statement, code: 13)
    }

    package func updateScalarAdjustmentLayers(variantUUID: String, updates: [Int: [String: Any]]) throws {
        let reader = DatabaseReader(database: try requireDatabase())
        let variant = try reader.fetchVariantRow(uuid: variantUUID)
        let styles = try reader.fetchVariantLayerRows(variantUUID: variantUUID).filter { $0["Z_ENT"] as? Int == 19 }
        let editable = Set(styles.compactMap { $0["Z_PK"] as? Int }
                           + ["ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"].compactMap { variant[$0] as? Int })
        let columns = try tableColumns("ZVARIANTLAYER")
        for (row, fields) in updates {
            guard editable.contains(row), Set(fields.keys).isSubset(of: columns) else {
                throw NSError(domain: "DataCore", code: 13,
                              userInfo: [NSLocalizedDescriptionKey: "The adjustment columns or layers are unavailable in the open document."])
            }
            try updateLayerSettings(fields, layerPK: row)
        }
    }

    private func updateLayerSettings(_ values: [String: Any], layerPK: Int) throws {
        guard !values.isEmpty else { return }
        let sortedKeys = values.keys.sorted()
        let assignments = sortedKeys.map { "\($0) = ?" }.joined(separator: ", ")
        let query = "UPDATE ZVARIANTLAYER SET \(assignments) WHERE Z_PK = ?;"
        let statement = try prepare(query, code: 13)
        defer { sqlite3_finalize(statement) }

        var bindIndex: Int32 = 1
        for key in sortedKeys {
            bindValue(values[key], to: statement, at: bindIndex)
            bindIndex += 1
        }
        sqlite3_bind_int64(statement, bindIndex, sqlite3_int64(layerPK))
        try executeDone(statement, code: 13)
    }

    /// Applies metadata overrides to the variant metadata table.
    /// Only updates supported keys present in the metadata dictionary.
    public func applyVariantMetadataOverrides(variantUUID: String, metadata: [String: Any]) throws {
        guard let metadataPK = try fetchVariantMetadataPK(variantUUID: variantUUID) else { return }

        let supportedKeys: Set<String> = [
            "ZBASIC_RATING",
            "ZBASIC_LABEL",
            "ZCOLOR_TAG_INDEX",
            "ZCONTACT_CREATOR",
            "ZCONTACT_EMAILS",
            "ZCONTACT_PHONES",
            "ZCONTACT_POSTALCODE",
            "ZCONTACT_WEBSITES",
            "ZCONTACT_ADDRESS",
            "ZCONTACT_CITY",
            "ZCONTACT_COUNTRY",
            "ZCONTACT_CREATORSTITLE",
            "ZCONTACT_STATE_PROVINCE",
            "ZCONTENT_SUBJECTCODE",
            "ZCONTENT_DESCRIPTIONWRITER",
            "ZCONTENT_KEYWORDS",
            "ZCONTENT_DESCRIPTION",
            "ZCONTENT_HEADLINE",
            "ZCONTENT_CATEGORY",
            "ZCONTENT_SUPPLEMENTALCATEGORIES",
            "ZSTATUS_COPYRIGHTNOTICE",
            "ZSTATUS_JOBIDENTIFIER",
            "ZSTATUS_SOURCE",
            "ZSTATUS_USAGETERMS",
            "ZSTATUS_PROVIDER",
            "ZSTATUS_INSTRUCTIONS",
            "ZSTATUS_TITLE",
            "ZIMAGE_LOCATION",
            "ZIMAGE_CITY",
            "ZIMAGE_STATE",
            "ZIMAGE_COUNTRY",
            "ZIMAGE_INTELLECTUALGENRE",
            "ZIMAGE_DATECREATED",
            "ZIMAGE_ISOCOUNTRYCODE",
            "ZIMAGE_SCENE",
            "ZGETTY_PARENTMEID",
            "ZGETTY_ORIGINALFILENAME",
            "ZGETTY_PERSONALITY"
        ]

        let filtered = metadata.filter { supportedKeys.contains($0.key) }
        guard !filtered.isEmpty else { return }

        let sortedKeys = filtered.keys.sorted()
        let assignments = sortedKeys.map { "\($0) = ?" }.joined(separator: ", ")
        let query = "UPDATE ZVARIANTMETADATA SET \(assignments) WHERE Z_PK = ?;"
        let statement = try prepare(query, code: 18)
        defer { sqlite3_finalize(statement) }

        var bindIndex: Int32 = 1
        for key in sortedKeys {
            bindValue(filtered[key], to: statement, at: bindIndex)
            bindIndex += 1
        }
        sqlite3_bind_int64(statement, bindIndex, sqlite3_int64(metadataPK))
        try executeDone(statement, code: 18)

        let modified = try prepare(
            "UPDATE ZVARIANT SET ZLASTMETADATAMODIFICATIONDATE = ? WHERE ZVARIANTUUID = ?;",
            code: 18
        )
        defer { sqlite3_finalize(modified) }
        sqlite3_bind_double(modified, 1, Date().timeIntervalSince1970)
        bindText(variantUUID, to: modified, at: 2)
        try executeDone(modified, code: 18)
    }

    private func fetchVariantMetadataPK(variantUUID: String) throws -> Int? {
        let query = """
            SELECT ZMETADATA FROM ZVARIANTLAYER
            WHERE Z_PK = (SELECT ZDEFAULTLAYER FROM ZVARIANT WHERE ZVARIANTUUID = ?);
        """
        let statement = try prepare(query, code: 18)
        defer { sqlite3_finalize(statement) }
        bindText(variantUUID, to: statement, at: 1)
        let result = sqlite3_step(statement)
        if result == SQLITE_ROW, sqlite3_column_type(statement, 0) != SQLITE_NULL {
            return Int(sqlite3_column_int64(statement, 0))
        }
        guard result == SQLITE_DONE else {
            throw sqliteError(database: try requireDatabase(), code: 18, operation: "fetch variant metadata")
        }
        return nil
    }

    /// Applies smart adjustment deltas to the default layer (exposure + white balance).
    /// The white balance format is preserved as a semicolon-separated triplet.
    public func applySmartAdjustmentDeltas(variantUUID: String, exposureDelta: Double?, kelvinDelta: Double?, tintDelta: Double?) throws {
        try applySmartAdjustmentDeltas(variantUUID: variantUUID, exposureDelta: exposureDelta,
                                       kelvinDelta: kelvinDelta, tintDelta: tintDelta, toRestoredVariant: false)
    }

    package func applySmartAdjustmentDeltas(
        variantUUID: String, exposureDelta: Double?, kelvinDelta: Double?, tintDelta: Double?, toRestoredVariant: Bool
    ) throws {
        guard let defaultLayerPK = try fetchDefaultLayerPK(variantUUID: variantUUID) else { return }
        let layerPK = toRestoredVariant
            ? try DatabaseReader(database: requireDatabase()).fetchVariantRow(uuid: variantUUID)["ZCOMBINEDSETTINGS"] as? Int
            : defaultLayerPK

        let query = "SELECT ZEXPOSURE, ZWHITEBALANCE FROM ZVARIANTLAYER WHERE Z_PK = ?;"
        var currentExposure: Double = 0.0
        var currentWhiteBalance: String?

        let statement = try prepare(query, code: 20)
        sqlite3_bind_int64(statement, 1, sqlite3_int64(layerPK ?? defaultLayerPK))
        let result = sqlite3_step(statement)
        if result == SQLITE_ROW {
            if sqlite3_column_type(statement, 0) != SQLITE_NULL {
                currentExposure = sqlite3_column_double(statement, 0)
            }
            if let wbText = sqlite3_column_text(statement, 1) {
                currentWhiteBalance = String(cString: wbText)
            }
        } else if result != SQLITE_DONE {
            let error = sqliteError(database: try requireDatabase(), code: 20, operation: "fetch smart adjustment base")
            sqlite3_finalize(statement)
            throw error
        }
        sqlite3_finalize(statement)

        var adjustments: [String: Any] = [:]
        if let exposureDelta, exposureDelta != 0 {
            adjustments["ZEXPOSURE"] = currentExposure + exposureDelta
        }

        if kelvinDelta != nil || tintDelta != nil {
            let wbComponents = parseWhiteBalance(currentWhiteBalance)
            var nextWB = wbComponents

            // ZWHITEBALANCE stores camera RGB gains (green normalized to 1), not Kelvin/Tint.
            // Without the source camera matrix we cannot recover an absolute temperature, but
            // relative temperature/tint changes can be applied faithfully as gain ratios.
            if let kelvinDelta {
                let normalizedDelta = min(max(kelvinDelta / 5_000.0, -1.0), 1.0)
                let temperatureFactor = exp(normalizedDelta * 0.5)
                nextWB[0] *= temperatureFactor
                nextWB[2] /= temperatureFactor
            }
            if let tintDelta {
                let normalizedDelta = min(max(tintDelta / 100.0, -1.0), 1.0)
                let magentaFactor = exp(normalizedDelta * 0.25)
                nextWB[0] *= magentaFactor
                nextWB[2] *= magentaFactor
            }
            let green = max(nextWB[1], 0.000_001)
            nextWB = nextWB.map { min(max($0 / green, 0.05), 8.0) }
            adjustments["ZWHITEBALANCE"] = formatWhiteBalance(nextWB)
        }

        guard !adjustments.isEmpty else { return }
        try applyStyleAdjustments(variantUUID: variantUUID, adjustments: adjustments, toRestoredVariant: toRestoredVariant)
    }

    private func parseWhiteBalance(_ value: String?) -> [Double] {
        if let value {
            let parts = value.split(separator: ";").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count >= 3 {
                return [parts[0], parts[1], parts[2]]
            }
        }
        // Default neutral-ish values from observed sessions
        return [2.0, 1.0, 1.5]
    }

    private func formatWhiteBalance(_ values: [Double]) -> String {
        guard values.count >= 3 else { return "2.000000;1.000000;1.500000" }
        return String(format: "%.6f;%.6f;%.6f", values[0], values[1], values[2])
    }

    private func fetchDefaultLayerPK(variantUUID: String) throws -> Int? {
        let query = "SELECT ZDEFAULTLAYER FROM ZVARIANT WHERE ZVARIANTUUID = ?;"
        let statement = try prepare(query, code: 13)
        defer { sqlite3_finalize(statement) }
        bindText(variantUUID, to: statement, at: 1)
        let result = sqlite3_step(statement)
        if result == SQLITE_ROW, sqlite3_column_type(statement, 0) != SQLITE_NULL {
            return Int(sqlite3_column_int64(statement, 0))
        }
        guard result == SQLITE_DONE else {
            throw sqliteError(database: try requireDatabase(), code: 13, operation: "fetch default layer")
        }
        return nil
    }
    
    private func createVariantLayer(variantPK: Int, entityType: Int32) throws -> Int {
        let database = try requireDatabase()
        let insertQuery = "INSERT INTO ZVARIANTLAYER (Z_ENT, ZVARIANT) VALUES (?, ?);"
        let statement = try prepare(insertQuery, code: 14)
        sqlite3_bind_int(statement, 1, entityType)
        sqlite3_bind_int64(statement, 2, sqlite3_int64(variantPK))
        do {
            try executeDone(statement, code: 14)
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
        sqlite3_finalize(statement)
        let layerPK = Int(sqlite3_last_insert_rowid(database))
        
        let metadataPK = try createVariantMetadata(layerPK: layerPK)
        try updateVariantLayerMetadata(layerPK: layerPK, metadataPK: metadataPK)
        return layerPK
    }
    
    private func createVariantMetadata(layerPK: Int) throws -> Int {
        let database = try requireDatabase()
        let insertQuery = "INSERT INTO ZVARIANTMETADATA (Z_ENT, ZLAYER, ZBASIC_RATING, ZCOLOR_TAG_INDEX) VALUES (13, ?, 0, 0);"
        let statement = try prepare(insertQuery, code: 15)
        sqlite3_bind_int64(statement, 1, sqlite3_int64(layerPK))
        do {
            try executeDone(statement, code: 15)
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
        sqlite3_finalize(statement)
        return Int(sqlite3_last_insert_rowid(database))
    }
    
    private func updateVariantLayerMetadata(layerPK: Int, metadataPK: Int) throws {
        let updateQuery = "UPDATE ZVARIANTLAYER SET ZMETADATA = ? WHERE Z_PK = ?;"
        let statement = try prepare(updateQuery, code: 16)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, sqlite3_int64(metadataPK))
        sqlite3_bind_int64(statement, 2, sqlite3_int64(layerPK))
        try executeDone(statement, code: 16)
    }
    
    private func updateVariantLayerLinks(variantPK: Int, defaultLayerPK: Int, adjustmentLayerPK: Int, combinedLayerPK: Int) throws {
        let updateQuery = """
            UPDATE ZVARIANT
            SET ZDEFAULTLAYER = ?, ZADJUSTMENTLAYER = ?, ZCOMBINEDSETTINGS = ?
            WHERE Z_PK = ?;
        """
        let statement = try prepare(updateQuery, code: 17)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, sqlite3_int64(defaultLayerPK))
        sqlite3_bind_int64(statement, 2, sqlite3_int64(adjustmentLayerPK))
        sqlite3_bind_int64(statement, 3, sqlite3_int64(combinedLayerPK))
        sqlite3_bind_int64(statement, 4, sqlite3_int64(variantPK))
        try executeDone(statement, code: 17)
    }
    
    /// Reconstructed logic for updating an image's path (e.g., during move to selects/trash).
    public func updateImagePath(imageUUID: String, newPath: String) throws {
        try updateStoredImagePath(uuid: imageUUID, path: newPath)
    }

    public func updateImageLocation(imageUUID: String, path: String, isTrashed: Bool) throws {
        try updateStoredImagePath(uuid: imageUUID, path: path, isTrashed: isTrashed)
    }
    
    /// Reconstructed logic for saving session metadata.
    public func saveSessionInfo(uuid: String, capture: String?, selects: String?, output: String?, trash: String?) throws {
        let query = "UPDATE ZDOCUMENTCONTENT SET ZCAPTUREFOLDER = ?, ZSELECTSFOLDER = ?, ZOUTPUTFOLDER = ?, ZTRASHFOLDER = ? WHERE ZDOCUMENTUUID = ?;"
        var statement: OpaquePointer?
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (capture as NSString?)?.utf8String, -1, nil)
            sqlite3_bind_text(statement, 2, (selects as NSString?)?.utf8String, -1, nil)
            sqlite3_bind_text(statement, 3, (output as NSString?)?.utf8String, -1, nil)
            sqlite3_bind_text(statement, 4, (trash as NSString?)?.utf8String, -1, nil)
            sqlite3_bind_text(statement, 5, (uuid as NSString).utf8String, -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 8, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
    }
    
    /// Reconstructed logic for updating variant metadata (rating, color tag) (CORE-009).
    /// Updated to match Capture One 16.7.x schema using ZVARIANTMETADATA.
    public func updateVariantMetadata(uuid: String, rating: Int, colorTag: Int) throws {
        try performTransaction {
            do {
                let metadata = try prepare("""
                    UPDATE ZVARIANTMETADATA SET ZBASIC_RATING = ?,
                        ZBASIC_LABEL = CASE WHEN COALESCE(ZCOLOR_TAG_INDEX, 0) != ? THEN NULL ELSE ZBASIC_LABEL END,
                        ZCOLOR_TAG_INDEX = ?
                    WHERE Z_PK = (
                        SELECT ZMETADATA FROM ZVARIANTLAYER
                        WHERE Z_PK = (SELECT ZDEFAULTLAYER FROM ZVARIANT WHERE ZVARIANTUUID = ?)
                    );
                    """, code: 10)
                defer { sqlite3_finalize(metadata) }
                sqlite3_bind_int(metadata, 1, Int32(rating))
                sqlite3_bind_int(metadata, 2, Int32(colorTag))
                sqlite3_bind_int(metadata, 3, Int32(colorTag))
                bindText(uuid, to: metadata, at: 4)
                try executeDone(metadata, code: 10)
            }
            guard sqlite3_changes(try requireDatabase()) == 1 else {
                throw NSError(domain: "DataCore", code: 10,
                              userInfo: [NSLocalizedDescriptionKey: "Variant metadata not found in the open document."])
            }

            let variant = try prepare("""
                UPDATE ZVARIANT SET ZISMODIFIED = 1, ZLASTMETADATAMODIFICATIONDATE = ?
                WHERE ZVARIANTUUID = ?;
                """, code: 10)
            defer { sqlite3_finalize(variant) }
            sqlite3_bind_double(variant, 1, Date().timeIntervalSince1970)
            bindText(uuid, to: variant, at: 2)
            try executeDone(variant, code: 10)
        }
    }

    /// Links a variant to a collection (ZVARIANTINCOLLECTION).
    @discardableResult
    public func addVariantToCollection(variantUUID: String, collectionUUID: String) throws -> Bool {
        let query = """
            INSERT INTO ZVARIANTINCOLLECTION (Z_ENT, ZCOLLECTION, ZVARIANT)
            SELECT 48,
                   (SELECT Z_PK FROM ZCOLLECTION WHERE ZUUID = ?),
                   (SELECT Z_PK FROM ZVARIANT WHERE ZVARIANTUUID = ?)
            WHERE NOT EXISTS (
                SELECT 1 FROM ZVARIANTINCOLLECTION 
                WHERE ZCOLLECTION = (SELECT Z_PK FROM ZCOLLECTION WHERE ZUUID = ?)
                AND ZVARIANT = (SELECT Z_PK FROM ZVARIANT WHERE ZVARIANTUUID = ?)
            );
        """
        let statement = try prepare(query, code: 12)
        defer { sqlite3_finalize(statement) }
        bindText(collectionUUID, to: statement, at: 1)
        bindText(variantUUID, to: statement, at: 2)
        bindText(collectionUUID, to: statement, at: 3)
        bindText(variantUUID, to: statement, at: 4)
        try executeDone(statement, code: 12)
        return sqlite3_changes(try requireDatabase()) > 0
    }

    /// Creates a keyword, optionally nested below another keyword.
    public func createKeyword(uuid: String, name: String, parentPK: Int?) throws {
        let query = "INSERT INTO ZKEYWORD (ZUUID, ZNAME, ZPARENT) VALUES (?, ?, ?);"
        let statement = try prepare(query, code: 23)
        defer { sqlite3_finalize(statement) }
        bindText(uuid, to: statement, at: 1)
        bindText(name, to: statement, at: 2)
        if let parentPK {
            sqlite3_bind_int64(statement, 3, sqlite3_int64(parentPK))
        } else {
            sqlite3_bind_null(statement, 3)
        }
        try executeDone(statement, code: 23)
    }

    /// Original C1 sessions store Smart Album criteria as MatchOperator XML, not SQL.
    public func updateSmartAlbumCriteria(uuid: String, name: String, criteriaXML: String) throws {
        let statement = try prepare(
            "UPDATE ZCOLLECTION SET ZNAME = ?, ZSMARTCRITERIA = ? WHERE ZUUID = ? AND Z_ENT = 5;",
            code: 13
        )
        defer { sqlite3_finalize(statement) }
        bindText(name, to: statement, at: 1)
        bindText(criteriaXML, to: statement, at: 2)
        bindText(uuid, to: statement, at: 3)
        try executeDone(statement, code: 13)
        guard sqlite3_changes(try requireDatabase()) == 1 else {
            throw NSError(domain: "DataCore", code: 13, userInfo: [NSLocalizedDescriptionKey: "Smart Album not found in the open document."])
        }
    }

    /// Creates a user collection below the document root or a persisted parent.
    public func createUserCollection(uuid: String, name: String, entity: Int,
                                     parentRowID: Int64?, criteriaXML: String?) throws -> Int64 {
        try performTransaction {
            let parentID = try parentRowID ?? ensureRootCollection()
            let nextIndex = try nextCollectionIndex(parentRowID: parentID)
            let statement = try prepare(
                "INSERT INTO ZCOLLECTION (Z_ENT, ZUUID, ZNAME, ZPARENT, ZSMARTCRITERIA, ZADDEDBYUSER, ZCOLLECTIONINDEX) "
                    + "VALUES (?, ?, ?, ?, ?, 1, ?);",
                code: 24
            )
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int(statement, 1, Int32(entity))
            bindText(uuid, to: statement, at: 2)
            bindText(name, to: statement, at: 3)
            sqlite3_bind_int64(statement, 4, parentID)
            if let criteriaXML {
                bindText(criteriaXML, to: statement, at: 5)
            } else {
                sqlite3_bind_null(statement, 5)
            }
            sqlite3_bind_int64(statement, 6, nextIndex)
            try executeDone(statement, code: 24)
            return sqlite3_last_insert_rowid(try requireDatabase())
        }
    }

    private func nextCollectionIndex(parentRowID: Int64) throws -> Int64 {
        let lookup = try prepare("SELECT COALESCE(MAX(ZCOLLECTIONINDEX), -1) FROM ZCOLLECTION WHERE ZPARENT = ?;", code: 33)
        defer { sqlite3_finalize(lookup) }
        sqlite3_bind_int64(lookup, 1, parentRowID)
        guard sqlite3_step(lookup) == SQLITE_ROW, sqlite3_column_type(lookup, 0) == SQLITE_INTEGER else {
            throw NSError(domain: "DataCore", code: 33, userInfo: [
                NSLocalizedDescriptionKey: "The collection indices could not be read."
            ])
        }
        let (index, overflow) = sqlite3_column_int64(lookup, 0).addingReportingOverflow(128)
        guard !overflow else {
            throw NSError(domain: "DataCore", code: 33, userInfo: [
                NSLocalizedDescriptionKey: "The collection index range is exhausted."
            ])
        }
        return index
    }

    /// Mirrors LibraryInspectorTool's recursive reorderChildrenOfCollection: action.
    /// Fixed children keep their relative order, followed by the sorted user collections.
    public func sortUserCollectionsByName(parentUUID: String? = nil) throws -> [Int64: [Int64]] {
        try performTransaction {
            let reader = DatabaseReader(database: try requireDatabase())
            let document = try reader.fetchSessionInfo()
            let rows = try reader.fetchCollectionRows()
            guard let rootID = document["ZROOTCOLLECTION"] as? Int else {
                if rows.isEmpty && parentUUID == nil { return [:] }
                throw NSError(domain: "DataCore", code: 33, userInfo: [
                    NSLocalizedDescriptionKey: "The document's root collection is missing."
                ])
            }
            let byID = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (Int, [String: Any])? in
                guard let id = row["Z_PK"] as? Int else { return nil }
                return (id, row)
            })
            guard let root = byID[rootID] else {
                throw NSError(domain: "DataCore", code: 33, userInfo: [
                    NSLocalizedDescriptionKey: "The document's root collection is missing."
                ])
            }
            let isCatalog = (document["ZDOCUMENTTYPE"] as? Int) == 1
            let targetID: Int
            if isCatalog, let parentUUID {
                guard let target = rows.first(where: { ($0["ZUUID"] as? String) == parentUUID }),
                      let id = target["Z_PK"] as? Int,
                      [1, 7].contains(target["Z_ENT"] as? Int ?? -1) else {
                    throw NSError(domain: "DataCore", code: 33, userInfo: [
                        NSLocalizedDescriptionKey: "Choose a saved group or project to sort its collections."
                    ])
                }
                targetID = id
            } else {
                // Original sessions always reorder from their root, not the selected album.
                targetID = rootID
            }
            let fixedIDs = Set([
                root["ZCAPTURECOLLECTION"], root["ZMOVETOCOLLECTION"],
                root["ZPROCESSCOLLECTION"], root["ZTRASHCOLLECTION"],
                root["ZALLIMAGESCOLLECTION"], root["ZLASTIMPORTSCOLLECTION"],
                root["ZLASTCAPTURESCOLLECTION"]
            ].compactMap { $0 as? Int })
            let children = Dictionary(grouping: rows.filter { $0["ZPARENT"] as? Int != nil }) {
                $0["ZPARENT"] as? Int ?? -1
            }
            var orders: [Int64: [Int64]] = [:]
            var newIndices: [Int64: Int64] = [:]
            var visiting = Set<Int>()
            func visit(_ parentID: Int) throws {
                guard visiting.insert(parentID).inserted else {
                    throw NSError(domain: "DataCore", code: 33, userInfo: [
                        NSLocalizedDescriptionKey: "The collection hierarchy contains a cycle."
                    ])
                }
                defer { visiting.remove(parentID) }
                let siblings = (children[parentID] ?? []).sorted {
                    let lhs = $0["ZCOLLECTIONINDEX"] as? Int ?? Int.max
                    let rhs = $1["ZCOLLECTIONINDEX"] as? Int ?? Int.max
                    return lhs == rhs ? ($0["Z_PK"] as? Int ?? 0) < ($1["Z_PK"] as? Int ?? 0) : lhs < rhs
                }
                func isUserCollection(_ row: [String: Any]) -> Bool {
                    guard let id = row["Z_PK"] as? Int, id != rootID, !fixedIDs.contains(id) else { return false }
                    let entity = row["Z_ENT"] as? Int ?? -1
                    // 49 = CloudCollection in the measured ZENTITIES registry; cloud
                    // collections mirror user-created folders, so they join the
                    // ZADDEDBYUSER-gated folder-subclass family.
                    if [3, 4, 8, 36, 49].contains(entity) { return (row["ZADDEDBYUSER"] as? Int) == 1 }
                    return [1, 2, 5, 7].contains(entity)
                }
                let userCollections = siblings.filter(isUserCollection).sorted {
                    // Original comparator block 0x100fc4c24 uses compare:options:range:, 0xC1.
                    let lhs = $0["ZNAME"] as? String ?? ""
                    let rhs = $1["ZNAME"] as? String ?? ""
                    return lhs.compare(rhs, options: [.caseInsensitive, .numeric, .diacriticInsensitive]) == .orderedAscending
                }
                if isCatalog || parentID == rootID || (byID[parentID]?["Z_ENT"] as? Int) == 7 {
                    let fixedChildren = siblings.filter { !isUserCollection($0) }
                    let ordered = fixedChildren + userCollections
                    orders[Int64(parentID)] = ordered.compactMap { ($0["Z_PK"] as? Int).map(Int64.init) }
                    // IndexSortedFetchArray didInsert:atIndex: (0x2af48) appends at
                    // previousIndex + 128; an empty array's previous index is -1.
                    var previousIndex = fixedChildren.isEmpty ? Int64(-1)
                        : Int64(fixedChildren.last?["ZCOLLECTIONINDEX"] as? Int ?? 0)
                    for child in userCollections {
                        let (index, overflow) = previousIndex.addingReportingOverflow(128)
                        guard !overflow else {
                            throw NSError(domain: "DataCore", code: 33, userInfo: [
                                NSLocalizedDescriptionKey: "The collection index range is exhausted."
                            ])
                        }
                        if let id = child["Z_PK"] as? Int { newIndices[Int64(id)] = index }
                        previousIndex = index
                    }
                }
                for child in siblings {
                    if let id = child["Z_PK"] as? Int { try visit(id) }
                }
            }
            try visit(targetID)
            let update = try prepare("UPDATE ZCOLLECTION SET ZCOLLECTIONINDEX = ? WHERE Z_PK = ?;", code: 33)
            defer { sqlite3_finalize(update) }
            for (id, index) in newIndices where (byID[Int(id)]?["ZCOLLECTIONINDEX"] as? Int) != Int(index) {
                sqlite3_reset(update)
                sqlite3_clear_bindings(update)
                sqlite3_bind_int64(update, 1, index)
                sqlite3_bind_int64(update, 2, id)
                try executeDone(update, code: 33)
            }
            // Cloud user collections are classified above (49 = CloudCollection in
            // the measured ZENTITIES registry); remaining unknown or system rows
            // (slideshow, WCES, catalog internal) keep their relative order.
            return orders
        }
    }

    /// Stores a Session Favorite as C1's FolderCollection -> PathLocation link.
    public func createFolderFavorite(uuid: String, name: String, path: String) throws -> Int64 {
        try performTransaction {
            let locationID = try folderPathLocationID(folder: path)
            let collectionID = try createUserCollection(
                uuid: uuid, name: name, entity: 3, parentRowID: nil, criteriaXML: nil
            )
            let update = try prepare(
                "UPDATE ZCOLLECTION SET ZFOLDERLOCATION = ? WHERE Z_PK = ?;", code: 27
            )
            defer { sqlite3_finalize(update) }
            sqlite3_bind_int64(update, 1, locationID)
            sqlite3_bind_int64(update, 2, collectionID)
            try executeDone(update, code: 27)
            try populatePhysicalFolder(collectionID: collectionID, path: path)
            return collectionID
        }
    }

    /// Mirrors C1's root-to-FolderCollection relation; creates a saved folder when needed.
    public func setSystemFolder(role: DCSystemFolderRole, path: String,
                                existingCollectionRowID: Int64?, newCollectionUUID: String,
                                ensureFavorite: Bool = false) throws -> Int64 {
        try performTransaction {
            let rootID = try ensureRootCollection()
            let collectionID: Int64
            if let existingCollectionRowID {
                collectionID = existingCollectionRowID
            } else {
                collectionID = try createFolderFavorite(
                    uuid: newCollectionUUID,
                    name: (path as NSString).lastPathComponent,
                    path: path
                )
            }
            let rows = try DatabaseReader(database: requireDatabase()).fetchCollectionRows()
            guard let root = rows.first(where: { Int64($0["Z_PK"] as? Int ?? 0) == rootID }),
                  let folder = rows.first(where: { Int64($0["Z_PK"] as? Int ?? 0) == collectionID }),
                  [3, 4, 8, 36].contains(folder["Z_ENT"] as? Int ?? -1),
                  let newLocation = folder["ZFOLDERLOCATION"] as? Int else {
                throw NSError(domain: "DataCore", code: 28,
                              userInfo: [NSLocalizedDescriptionKey: "System folder collection or location is missing."])
            }

            let oldCollectionID = root[role.collectionColumn] as? Int
            let oldLocation = rows.first { ($0["Z_PK"] as? Int) == oldCollectionID }?["ZFOLDERLOCATION"] as? Int
            let followsOldFolder = oldLocation != nil && (root[role.destinationColumn] as? Int) == oldLocation
            if ensureFavorite {
                let favorite = try prepare("""
                    UPDATE ZCOLLECTION SET ZADDEDBYUSER = 1, ZUUID = COALESCE(ZUUID, ?),
                    ZNAME = COALESCE(ZNAME, ?) WHERE Z_PK = ?;
                    """, code: 28)
                defer { sqlite3_finalize(favorite) }
                bindText(newCollectionUUID, to: favorite, at: 1)
                bindText((path as NSString).lastPathComponent, to: favorite, at: 2)
                sqlite3_bind_int64(favorite, 3, collectionID)
                try executeDone(favorite, code: 28)
            }
            let updateRoot = try prepare(
                "UPDATE ZCOLLECTION SET \(role.collectionColumn) = ? WHERE Z_PK = ?;", code: 28
            )
            defer { sqlite3_finalize(updateRoot) }
            sqlite3_bind_int64(updateRoot, 1, collectionID)
            sqlite3_bind_int64(updateRoot, 2, rootID)
            try executeDone(updateRoot, code: 28)

            if followsOldFolder, root.keys.contains(role.destinationColumn) {
                let destination = try prepare(
                    "UPDATE ZCOLLECTION SET \(role.destinationColumn) = ? WHERE Z_PK = ?;", code: 28
                )
                defer { sqlite3_finalize(destination) }
                sqlite3_bind_int(destination, 1, Int32(newLocation))
                sqlite3_bind_int64(destination, 2, rootID)
                try executeDone(destination, code: 28)
            }

            let documentColumns = try documentColumnNames()
            if documentColumns.contains(role.directPathColumn) {
                let direct = try prepare(
                    "UPDATE ZDOCUMENTCONTENT SET \(role.directPathColumn) = ?;", code: 28
                )
                defer { sqlite3_finalize(direct) }
                bindText(path, to: direct, at: 1)
                try executeDone(direct, code: 28)
            }
            return collectionID
        }
    }

    private func documentColumnNames() throws -> Set<String> {
        let statement = try prepare("PRAGMA table_info(ZDOCUMENTCONTENT);", code: 28)
        defer { sqlite3_finalize(statement) }
        var names: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) {
                names.insert(String(cString: name))
            }
        }
        return names
    }

    public func updateCollectionName(uuid: String, name: String) throws {
        let statement = try prepare("UPDATE ZCOLLECTION SET ZNAME = ? WHERE ZUUID = ?;", code: 25)
        defer { sqlite3_finalize(statement) }
        bindText(name, to: statement, at: 1)
        bindText(uuid, to: statement, at: 2)
        try executeDone(statement, code: 25)
        guard sqlite3_changes(try requireDatabase()) == 1 else {
            throw NSError(domain: "DataCore", code: 25,
                          userInfo: [NSLocalizedDescriptionKey: "Collection not found in the open document."])
        }
    }

    /// Removes a user collection, its descendants and membership rows atomically.
    public func deleteUserCollection(uuid: String) throws {
        try performTransaction {
            let rootLookup = try prepare("SELECT ZROOTCOLLECTION FROM ZDOCUMENTCONTENT LIMIT 1;", code: 26)
            let rootID: Int64 = sqlite3_step(rootLookup) == SQLITE_ROW
                ? sqlite3_column_int64(rootLookup, 0) : 0
            sqlite3_finalize(rootLookup)

            let descendants = try prepare("""
                WITH RECURSIVE subtree(id) AS (
                    SELECT Z_PK FROM ZCOLLECTION WHERE ZUUID = ?
                    UNION ALL
                    SELECT child.Z_PK FROM ZCOLLECTION child JOIN subtree ON child.ZPARENT = subtree.id
                ) SELECT id FROM subtree;
                """, code: 26)
            bindText(uuid, to: descendants, at: 1)
            var ids: [Int64] = []
            while sqlite3_step(descendants) == SQLITE_ROW {
                ids.append(sqlite3_column_int64(descendants, 0))
            }
            sqlite3_finalize(descendants)
            guard !ids.isEmpty else {
                throw NSError(domain: "DataCore", code: 26,
                              userInfo: [NSLocalizedDescriptionKey: "Collection not found in the open document."])
            }

            var protectedIDs: Set<Int64> = [rootID]
            if rootID > 0 {
                let root = try DatabaseReader(database: requireDatabase())
                    .fetchCollectionRows().first { Int64($0["Z_PK"] as? Int ?? 0) == rootID }
                for key in ["ZCAPTURECOLLECTION", "ZMOVETOCOLLECTION", "ZPROCESSCOLLECTION",
                            "ZTRASHCOLLECTION", "ZALLIMAGESCOLLECTION", "ZLASTIMPORTSCOLLECTION",
                            "ZLASTCAPTURESCOLLECTION"] {
                    if let id = root?[key] as? Int {
                        protectedIDs.insert(Int64(id))
                    }
                }
            }
            guard protectedIDs.isDisjoint(with: ids) else {
                throw NSError(domain: "DataCore", code: 26,
                              userInfo: [NSLocalizedDescriptionKey: "System collections cannot be deleted."])
            }

            for id in ids.reversed() {
                for table in ["ZIMAGEINCOLLECTION", "ZVARIANTINCOLLECTION"] {
                    let unlink = try prepare("DELETE FROM \(table) WHERE ZCOLLECTION = ?;", code: 26)
                    sqlite3_bind_int64(unlink, 1, id)
                    defer { sqlite3_finalize(unlink) }
                    try executeDone(unlink, code: 26)
                }
                let remove = try prepare("DELETE FROM ZCOLLECTION WHERE Z_PK = ?;", code: 26)
                sqlite3_bind_int64(remove, 1, id)
                defer { sqlite3_finalize(remove) }
                try executeDone(remove, code: 26)
            }
        }
    }

    private func ensureRootCollection() throws -> Int64 {
        let database = try requireDatabase()
        let lookup = try prepare("SELECT ZROOTCOLLECTION FROM ZDOCUMENTCONTENT LIMIT 1;", code: 24)
        let existing: Int64?
        if sqlite3_step(lookup) == SQLITE_ROW, sqlite3_column_type(lookup, 0) != SQLITE_NULL {
            existing = sqlite3_column_int64(lookup, 0)
        } else {
            existing = nil
        }
        sqlite3_finalize(lookup)
        if let existing { return existing }

        let root = try prepare("INSERT INTO ZCOLLECTION (Z_ENT, ZUUID, ZNAME) VALUES (7, ?, 'root');", code: 24)
        defer { sqlite3_finalize(root) }
        bindText(UUID().uuidString, to: root, at: 1)
        try executeDone(root, code: 24)
        let rootID = sqlite3_last_insert_rowid(database)
        let update = try prepare("UPDATE ZDOCUMENTCONTENT SET ZROOTCOLLECTION = ?;", code: 24)
        defer { sqlite3_finalize(update) }
        sqlite3_bind_int64(update, 1, rootID)
        try executeDone(update, code: 24)
        return rootID
    }
}
