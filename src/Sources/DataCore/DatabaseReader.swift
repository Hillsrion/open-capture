import Foundation
import SQLite3

/// Reconstructed logic for reading and inspecting Capture One databases.
/// Implements the 'Document Reader' pattern found in disassembly.
public class DatabaseReader {
    
    private var db: OpaquePointer?
    
    public init(database: OpaquePointer?) {
        self.db = database
    }
    
    // MARK: - Metadata Retrieval
    
    /// Reconstructed logic for fetching version information.
    public func getVersionInfo() throws -> DCVersionInfo {
        let query = "SELECT ZVERSION, ZCOMPATIBLEVERSION, ZAUTHOR, ZFORMAT FROM ZVERSIONINFO ORDER BY ROWID DESC LIMIT 1;"
        var statement: OpaquePointer?
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            if sqlite3_step(statement) == SQLITE_ROW {
                let version = sqlite3_column_int(statement, 0)
                let compVersion = sqlite3_column_int(statement, 1)
                let author = String(cString: sqlite3_column_text(statement, 2))
                let format = sqlite3_column_text(statement, 3).map { String(cString: $0) } ?? ""
                
                sqlite3_finalize(statement)
                return DCVersionInfo(version: Int(version), compatibleVersion: Int(compVersion), author: author, format: format)
            }
        }
        sqlite3_finalize(statement)
        throw NSError(domain: "DataCore", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to read version info"])
    }
    
    /// Reconstructed logic for counting entities in a table.
    public func countEntities(in table: String) -> Int {
        let query = "SELECT COUNT(*) FROM \(table);"
        var statement: OpaquePointer?
        var count = 0
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            if sqlite3_step(statement) == SQLITE_ROW {
                count = Int(sqlite3_column_int(statement, 0))
            }
        }
        sqlite3_finalize(statement)
        return count
    }
    
    /// Reconstructed logic for fetching variants based on a predicate.
    /// Used by Smart Albums and Browser filtering.
    public func fetchVariants(with predicate: COFilterPredicate) throws -> [String] {
        let whereClause = predicate.toSQL()
        let query = """
        SELECT ZVARIANTUUID FROM ZVARIANT 
        JOIN ZIMAGE ON ZVARIANT.ZIMAGE = ZIMAGE.Z_PK
        JOIN ZVARIANTLAYER ON ZVARIANT.ZDEFAULTLAYER = ZVARIANTLAYER.Z_PK
        JOIN ZVARIANTMETADATA ON ZVARIANTLAYER.ZMETADATA = ZVARIANTMETADATA.Z_PK
        WHERE \(whereClause);
        """
        
        var statement: OpaquePointer?
        var results: [String] = []
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            while sqlite3_step(statement) == SQLITE_ROW {
                if let uuid = sqlite3_column_text(statement, 0) {
                    results.append(String(cString: uuid))
                }
            }
        }
        sqlite3_finalize(statement)
        return results
    }

    /// Fetches the columns used by saved searches without loading image assets or edit layers.
    public func fetchSmartAlbumVariantRows() throws -> [[String: Any]] {
        let imageColumns = try fetchRows(query: "PRAGMA table_info(ZIMAGE);")
        let iso = imageColumns.contains { ($0["name"] as? String) == "ZISO" } ? "I.ZISO" : "NULL"
        return try fetchRows(query: """
            SELECT V.ZVARIANTUUID, I.ZDISPLAYNAME, I.ZIMAGEFILENAME, \(iso) AS ZISO,
                   M.ZBASIC_RATING, M.ZCOLOR_TAG_INDEX
            FROM ZVARIANT V
            JOIN ZIMAGE I ON I.Z_PK = V.ZIMAGE
            LEFT JOIN ZVARIANTLAYER L ON L.Z_PK = V.ZDEFAULTLAYER
            LEFT JOIN ZVARIANTMETADATA M ON M.Z_PK = L.ZMETADATA
            WHERE COALESCE(I.ZISTRASHED, 0) = 0
            ORDER BY I.ZINDEX, I.Z_PK, V.ZINDEX, V.Z_PK;
            """)
    }
    
    /// Reconstructed logic for fetching full variant settings from ZVARIANT.
    public func fetchVariantSettings(uuid: String) throws -> [String: Any] {
        let query = "SELECT ZLENS_DISTORTION, ZLENS_SHARPNESS_FALLOFF, ZLENS_LIGHT_FALLOFF, ZLENS_SHIFT_X, ZLENS_SHIFT_Y, ZCHROMATIC_ABERRATION, ZLCC_ACTIVE, ZLCC_PROFILE_UUID FROM ZVARIANT WHERE ZVARIANTUUID = ?;"
        var statement: OpaquePointer?
        var settings: [String: Any] = [:]
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (uuid as NSString).utf8String, -1, nil)
            
            if sqlite3_step(statement) == SQLITE_ROW {
                settings["ZLENS_DISTORTION"] = sqlite3_column_double(statement, 0)
                settings["ZLENS_SHARPNESS_FALLOFF"] = sqlite3_column_double(statement, 1)
                settings["ZLENS_LIGHT_FALLOFF"] = sqlite3_column_double(statement, 2)
                settings["ZLENS_SHIFT_X"] = Float(sqlite3_column_double(statement, 3))
                settings["ZLENS_SHIFT_Y"] = Float(sqlite3_column_double(statement, 4))
                settings["ZCHROMATIC_ABERRATION"] = sqlite3_column_int(statement, 5) != 0
                settings["ZLCC_ACTIVE"] = sqlite3_column_int(statement, 6) != 0
                if let profileUUID = sqlite3_column_text(statement, 7) {
                    settings["ZLCC_PROFILE_UUID"] = String(cString: profileUUID)
                }
            }
        }
        sqlite3_finalize(statement)
        return settings
    }

    /// Reads the complete default-layer payload for a variant using the real database columns.
    /// This keeps newly imported Browser objects in sync without maintaining a second key list.
    public func fetchDefaultLayerSettings(uuid: String) throws -> [String: Any] {
        let query = """
            SELECT L.* FROM ZVARIANTLAYER L
            JOIN ZVARIANT V ON V.ZDEFAULTLAYER = L.Z_PK
            WHERE V.ZVARIANTUUID = ? LIMIT 1;
        """
        return try fetchDictionary(query: query, textParameter: uuid)
    }

    /// Reads the metadata linked to the default layer of a variant.
    public func fetchVariantMetadata(uuid: String) throws -> [String: Any] {
        let query = """
            SELECT M.* FROM ZVARIANTMETADATA M
            JOIN ZVARIANTLAYER L ON L.ZMETADATA = M.Z_PK
            JOIN ZVARIANT V ON V.ZDEFAULTLAYER = L.Z_PK
            WHERE V.ZVARIANTUUID = ? LIMIT 1;
        """
        return try fetchDictionary(query: query, textParameter: uuid)
    }

    /// Reads the persisted image properties, including multi-shot sequence fields.
    public func fetchImageSettings(uuid: String) throws -> [String: Any] {
        try fetchDictionary(query: "SELECT * FROM ZIMAGE WHERE ZIMAGEUUID = ? LIMIT 1;", textParameter: uuid)
    }

    /// Reads persisted browser rows without assuming every database uses our reconstructed schema.
    public func fetchImageRows() throws -> [[String: Any]] {
        try fetchRows(query: "SELECT * FROM ZIMAGE ORDER BY ZINDEX, Z_PK;")
    }

    package func fetchImageRow(id: Int) throws -> [String: Any]? {
        try fetchRows(query: "SELECT * FROM ZIMAGE WHERE Z_PK = \(id) LIMIT 1;").first
    }

    public func fetchVariantRows() throws -> [[String: Any]] {
        try fetchRows(query: "SELECT * FROM ZVARIANT ORDER BY ZIMAGE, ZINDEX, Z_PK;")
    }

    package func fetchVariantRows(imageUUID: String) throws -> [[String: Any]] {
        try fetchRows(query: """
            SELECT V.* FROM ZVARIANT V JOIN ZIMAGE I ON V.ZIMAGE = I.Z_PK
            WHERE I.ZIMAGEUUID = ? ORDER BY V.ZINDEX, V.Z_PK;
            """, textParameter: imageUUID)
    }

    public func fetchVariantRow(uuid: String) throws -> [String: Any] {
        try fetchDictionary(query: "SELECT * FROM ZVARIANT WHERE ZVARIANTUUID = ? LIMIT 1;", textParameter: uuid)
    }

    /// Exact local/technical stack without materializing every layer of every
    /// image merely to validate one native mask operation.
    public func fetchVariantLayerRows(variantUUID: String) throws -> [[String: Any]] {
        try fetchRows(query: """
            SELECT L.* FROM ZVARIANTLAYER L JOIN ZVARIANT V ON
              L.ZVARIANT = V.Z_PK OR L.Z_PK = V.ZDEFAULTLAYER OR
              L.Z_PK = V.ZADJUSTMENTLAYER OR L.Z_PK = V.ZCOMBINEDSETTINGS
            WHERE V.ZVARIANTUUID = ?
            ORDER BY L.ZVARIANT, L.ZINDEX, L.Z_PK;
            """, textParameter: variantUUID)
    }

    public func containsVariant(uuid: String) throws -> Bool {
        !((try fetchDictionary(query: "SELECT Z_PK FROM ZVARIANT WHERE ZVARIANTUUID = ? LIMIT 1;",
                               textParameter: uuid)).isEmpty)
    }

    public func fetchVariantLayerRows() throws -> [[String: Any]] {
        try fetchRows(query: "SELECT * FROM ZVARIANTLAYER ORDER BY ZVARIANT, ZINDEX, Z_PK;")
    }

    public func fetchVariantMetadataRows() throws -> [[String: Any]] {
        try fetchRows(query: "SELECT * FROM ZVARIANTMETADATA ORDER BY Z_PK;")
    }

    public func fetchPathLocationRows() throws -> [[String: Any]] {
        guard !((try fetchRows(query: "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'ZPATHLOCATION';")).isEmpty) else {
            return []
        }
        return try fetchRows(query: "SELECT * FROM ZPATHLOCATION ORDER BY Z_PK;")
    }

    public func fetchCollectionRows() throws -> [[String: Any]] {
        try fetchRows(query: "SELECT * FROM ZCOLLECTION ORDER BY Z_PK;")
    }

    public func fetchImageCollectionRows() throws -> [[String: Any]] {
        try fetchRowsIfTableExists("ZIMAGEINCOLLECTION")
    }

    public func fetchVariantCollectionRows() throws -> [[String: Any]] {
        try fetchRowsIfTableExists("ZVARIANTINCOLLECTION")
    }

    /// Modern face-retouch rows are separate from ZVARIANTLAYER. Kept final/internal
    /// so export inspection does not add a dynamically dispatched reader API.
    final func fetchCatalogRetouchingLayerRows() throws -> [[String: Any]] {
        let rows = try fetchRowsIfTableExists("ZRETOUCHINGLAYER")
        guard !rows.isEmpty else { return [] }
        let columns = Set(try fetchRows(query: "PRAGMA table_info(ZRETOUCHINGLAYER);")
            .compactMap { $0["name"] as? String })
        guard Set(["Z_PK", "ZVARIANT", "ZFACE", "ZBLEMISHREMOVALMASKUUID"]).isSubset(of: columns) else {
            // BLOCKED(original parity): the 16.7 binary carries no ZFACERECT/ZFACESCALE,
            // ZPERSONINDEX or ZRETOUCHINGLAYER strings (checked AppCoreShared, ModelCore
            // and Main slices), and the measured 16.7 session document has no
            // ZRETOUCHINGLAYER table. The historical layouts belong to older versions
            // absent from this binary; their migration law is not statically measurable
            // and needs an older native document sample.
            throw NSError(domain: "DataCore", code: 24, userInfo: [NSLocalizedDescriptionKey:
                "Historical retouching layers require native schema migration before catalog export."])
        }
        return rows
    }

    package func lccRegistration(name: String) throws -> (displayName: String, hash: String)? {
        let columns = Set(try fetchRows(query: "PRAGMA table_info(ZSIDECAR);").compactMap { $0["name"] as? String })
        guard columns.isSuperset(of: ["ZNAME", "ZDISPLAYNAME", "ZTYPE", "ZFILEHASH"]) else { return nil }
        let records = try fetchRows(query: """
            SELECT ZDISPLAYNAME, ZFILEHASH FROM ZSIDECAR WHERE ZTYPE = 1 AND ZNAME = ? LIMIT 2;
            """, textParameter: name)
        guard !records.isEmpty else { return nil }
        guard records.count == 1, let displayName = records[0]["ZDISPLAYNAME"] as? String,
              let hash = records[0]["ZFILEHASH"] as? String else {
            throw NSError(domain: "DataCore", code: 24, userInfo: [
                NSLocalizedDescriptionKey: "The LCC sidecar registration is incomplete or ambiguous."])
        }
        return (displayName, hash)
    }

    private func fetchRowsIfTableExists(_ table: String) throws -> [[String: Any]] {
        guard !((try fetchRows(query: "SELECT name FROM sqlite_master WHERE type = 'table' AND name = '\(table)';")).isEmpty) else {
            return []
        }
        return try fetchRows(query: "SELECT * FROM \(table) ORDER BY Z_PK;")
    }

    private func fetchRows(query: String, textParameter: String? = nil) throws -> [[String: Any]] {
        guard let db else {
            throw NSError(domain: "DataCore", code: 3, userInfo: [NSLocalizedDescriptionKey: "No database is open."])
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw NSError(domain: "DataCore", code: 24,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        defer { sqlite3_finalize(statement) }
        if let textParameter {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(statement, 1, (textParameter as NSString).utf8String, -1, transient)
        }

        var rows: [[String: Any]] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return rows }
            guard result == SQLITE_ROW else {
                throw NSError(domain: "DataCore", code: 24,
                              userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
            rows.append(readRow(statement))
        }
    }

    private func readRow(_ statement: OpaquePointer) -> [String: Any] {
        var values: [String: Any] = [:]
        for index in 0..<sqlite3_column_count(statement) {
            guard let rawName = sqlite3_column_name(statement, index) else { continue }
            let name = String(cString: rawName)
            switch sqlite3_column_type(statement, index) {
            case SQLITE_INTEGER:
                values[name] = Int(sqlite3_column_int64(statement, index))
            case SQLITE_FLOAT:
                values[name] = sqlite3_column_double(statement, index)
            case SQLITE_TEXT:
                if let value = sqlite3_column_text(statement, index) {
                    values[name] = String(decoding: UnsafeBufferPointer(start: value,
                        count: Int(sqlite3_column_bytes(statement, index))), as: UTF8.self)
                }
            case SQLITE_BLOB:
                let count = Int(sqlite3_column_bytes(statement, index))
                if count == 0 {
                    values[name] = Data()
                } else if let bytes = sqlite3_column_blob(statement, index) {
                    values[name] = Data(bytes: bytes, count: count)
                }
            default:
                break
            }
        }
        return values
    }

    private func fetchDictionary(query: String, textParameter: String) throws -> [String: Any] {
        guard let db else {
            throw NSError(domain: "DataCore", code: 3, userInfo: [NSLocalizedDescriptionKey: "No database is open."])
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw NSError(
                domain: "DataCore",
                code: 24,
                userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))]
            )
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, (textParameter as NSString).utf8String, -1, transient)

        let result = sqlite3_step(statement)
        guard result == SQLITE_ROW else {
            if result == SQLITE_DONE { return [:] }
            throw NSError(
                domain: "DataCore",
                code: 24,
                userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))]
            )
        }

        return readRow(statement)
    }
    
    /// Reconstructed logic for fetching session metadata from ZDOCUMENTCONTENT.
    public func fetchSessionInfo() throws -> [String: Any] {
        // Original 16.7 databases store folder references through ZCOLLECTION and
        // ZPATHLOCATION rather than the direct Z*FOLDER columns in our new schema.
        var info = try fetchRows(query: "SELECT * FROM ZDOCUMENTCONTENT LIMIT 1;").first ?? [:]
        guard let rootID = info["ZROOTCOLLECTION"] as? Int,
              let root = try? fetchRows(query: "SELECT * FROM ZCOLLECTION WHERE Z_PK = \(rootID) LIMIT 1;").first else {
            return info
        }
        let collections = try fetchRows(query: "SELECT Z_PK, ZFOLDERLOCATION FROM ZCOLLECTION;")
        let locations = try fetchPathLocationRows()
        let locationByID = Dictionary(uniqueKeysWithValues: locations.compactMap { row -> (Int, [String: Any])? in
            guard let id = row["Z_PK"] as? Int else { return nil }
            return (id, row)
        })
        let collectionByID = Dictionary(uniqueKeysWithValues: collections.compactMap { row -> (Int, [String: Any])? in
            guard let id = row["Z_PK"] as? Int else { return nil }
            return (id, row)
        })
        let folderReferences = [
            ("ZCAPTUREFOLDER", "ZCAPTURECOLLECTION"),
            ("ZSELECTSFOLDER", "ZMOVETOCOLLECTION"),
            ("ZOUTPUTFOLDER", "ZPROCESSCOLLECTION"),
            ("ZTRASHFOLDER", "ZTRASHCOLLECTION")
        ]
        for (folderKey, collectionKey) in folderReferences {
            guard let collectionID = root[collectionKey] as? Int,
                  let locationID = collectionByID[collectionID]?["ZFOLDERLOCATION"] as? Int,
                  let location = locationByID[locationID] else { continue }
            let relative = location["ZRELATIVEPATH"] as? String ?? ""
            if (location["ZISRELATIVE"] as? Int ?? 0) != 0 {
                info[folderKey] = relative
            } else if let resolved = PathLocationResolver.resolve(location, documentFolder: nil) {
                info[folderKey] = resolved.path
            }
        }
        return info
    }
    
    /// Reconstructed logic for fetching all keywords from ZKEYWORD.
    public func fetchAllKeywords() throws -> [[String: Any]] {
        let query = "SELECT ZUUID, ZNAME, ZPARENT, Z_PK FROM ZKEYWORD;"
        var statement: OpaquePointer?
        var results: [[String: Any]] = []
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            while sqlite3_step(statement) == SQLITE_ROW {
                var row: [String: Any] = [:]
                if let uuid = sqlite3_column_text(statement, 0) { row["ZUUID"] = String(cString: uuid) }
                if let name = sqlite3_column_text(statement, 1) { row["ZNAME"] = String(cString: name) }
                row["ZPARENT"] = sqlite3_column_int(statement, 2)
                row["Z_PK"] = sqlite3_column_int(statement, 3)
                results.append(row)
            }
        }
        sqlite3_finalize(statement)
        return results
    }
}
