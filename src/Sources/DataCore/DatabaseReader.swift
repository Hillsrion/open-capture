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
                let format = sqlite3_column_int(statement, 3)
                
                sqlite3_finalize(statement)
                return DCVersionInfo(version: Int(version), compatibleVersion: Int(compVersion), author: author, format: Int(format))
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
                if let text = sqlite3_column_text(statement, index) {
                    values[name] = String(cString: text)
                }
            case SQLITE_BLOB:
                if let bytes = sqlite3_column_blob(statement, index) {
                    values[name] = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, index)))
                }
            default:
                break
            }
        }
        return values
    }
    
    /// Reconstructed logic for fetching session metadata from ZDOCUMENTCONTENT.
    public func fetchSessionInfo() throws -> [String: Any] {
        let query = "SELECT ZDOCUMENTUUID, ZDOCUMENTTYPE, ZCAPTUREFOLDER, ZSELECTSFOLDER, ZOUTPUTFOLDER, ZTRASHFOLDER FROM ZDOCUMENTCONTENT LIMIT 1;"
        var statement: OpaquePointer?
        var info: [String: Any] = [:]
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            if sqlite3_step(statement) == SQLITE_ROW {
                if let uuid = sqlite3_column_text(statement, 0) {
                    info["ZDOCUMENTUUID"] = String(cString: uuid)
                }
                info["ZDOCUMENTTYPE"] = sqlite3_column_int(statement, 1)
                
                if let path = sqlite3_column_text(statement, 2) { info["ZCAPTUREFOLDER"] = String(cString: path) }
                if let path = sqlite3_column_text(statement, 3) { info["ZSELECTSFOLDER"] = String(cString: path) }
                if let path = sqlite3_column_text(statement, 4) { info["ZOUTPUTFOLDER"] = String(cString: path) }
                if let path = sqlite3_column_text(statement, 5) { info["ZTRASHFOLDER"] = String(cString: path) }
            }
        }
        sqlite3_finalize(statement)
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
