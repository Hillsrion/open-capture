import Foundation
import SQLite3

public enum MetadataSynchronizationError: LocalizedError {
    case databaseUnavailable
    case metadataNotFound(String)
    case sqlite(String)

    public var errorDescription: String? {
        switch self {
        case .databaseUnavailable: return "The metadata database is not open."
        case .metadataNotFound(let uuid): return "No variant metadata exists for image \(uuid)."
        case .sqlite(let message): return "Metadata synchronization failed: \(message)"
        }
    }
}

/// Synchronizes Capture One's default-layer metadata with Adobe-compatible XMP sidecars.
public final class MetadataSynchronizer {
    private let db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(database: OpaquePointer?) {
        db = database
    }

    /// Repairs the historical sidecar entity identifier used by the reconstructed schema.
    public func validateSidecars() throws {
        let db = try requireDatabase()
        // Resolved from the document's own ZENTITIES registry so documents from
        // other schema versions keep their own ids; falls back to the measured
        // native registry (Sidecar = 29 in the 16.7 session document).
        let sidecarEntity = EntityIdentifiers.identifier(named: "Sidecar", in: db) ?? 29
        let query = "SELECT COUNT(*) FROM ZSIDECAR WHERE Z_ENT != \(sidecarEntity);"
        let statement = try prepare(query, in: db)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw sqliteError(in: db) }
        if sqlite3_column_int(statement, 0) > 0 {
            try execute("UPDATE ZSIDECAR SET Z_ENT = \(sidecarEntity) WHERE Z_ENT != \(sidecarEntity);", in: db)
        }
    }

    public func syncToSidecar(imageUUID: String, xmpPath: String) throws {
        let db = try requireDatabase()
        let metadata = try fetchMetadata(imageUUID: imageUUID, in: db)
        let url = URL(fileURLWithPath: xmpPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try XMPGenerator.generateXMP(metadata: metadata)
            .write(to: url, atomically: true, encoding: .utf8)

        let modificationDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? Date()
        try updateSyncDates(imageUUID: imageUUID, timestamp: modificationDate.timeIntervalSince1970, in: db)
    }

    /// Applies only fields present in the sidecar, preserving local values for omitted fields.
    public func syncFromSidecar(imageUUID: String, xmpPath: String) throws {
        let db = try requireDatabase()
        let url = URL(fileURLWithPath: xmpPath)
        let parsed = try XMPParser().parseThrowing(xmp: Data(contentsOf: url))
        var values: [String: DatabaseValue] = [:]

        if let rating = parsed["rating"] as? Int {
            values["ZBASIC_RATING"] = .integer(max(0, min(5, rating)))
        }
        if let label = parsed["colorTag"] as? String {
            values["ZBASIC_LABEL"] = .text(label)
            values["ZCOLOR_TAG_INDEX"] = .integer(Self.colorTagIndex(for: label))
        }
        mapText(parsed, key: "creator", column: "ZCONTACT_CREATOR", into: &values)
        mapText(parsed, key: "copyright", column: "ZSTATUS_COPYRIGHTNOTICE", into: &values)
        mapText(parsed, key: "description", column: "ZCONTENT_DESCRIPTION", into: &values)
        mapText(parsed, key: "title", column: "ZSTATUS_TITLE", into: &values)
        mapText(parsed, key: "headline", column: "ZCONTENT_HEADLINE", into: &values)
        mapText(parsed, key: "jobIdentifier", column: "ZSTATUS_JOBIDENTIFIER", into: &values)
        mapText(parsed, key: "city", column: "ZIMAGE_CITY", into: &values)
        mapText(parsed, key: "state", column: "ZIMAGE_STATE", into: &values)
        mapText(parsed, key: "country", column: "ZIMAGE_COUNTRY", into: &values)
        mapText(parsed, key: "countryCode", column: "ZIMAGE_ISOCOUNTRYCODE", into: &values)
        mapText(parsed, key: "location", column: "ZIMAGE_LOCATION", into: &values)
        if let keywords = parsed["keywords"] as? [String] {
            values["ZCONTENT_KEYWORDS"] = .text(keywords.joined(separator: ", "))
        }

        let timestamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
            .timeIntervalSince1970 ?? Date().timeIntervalSince1970
        try transaction(in: db) {
            if !values.isEmpty {
                try self.updateMetadata(values, imageUUID: imageUUID, in: db)
            }
            try self.updateSyncDates(imageUUID: imageUUID, timestamp: timestamp, in: db)
        }
    }

    public func readFromSidecar(xmpPath: String) throws -> [String: Any] {
        let data = try Data(contentsOf: URL(fileURLWithPath: xmpPath))
        return try XMPParser().parseThrowing(xmp: data)
    }

    private func fetchMetadata(imageUUID: String, in db: OpaquePointer) throws -> XMPMetadata {
        let query = """
            SELECT M.ZBASIC_RATING, M.ZBASIC_LABEL, M.ZCOLOR_TAG_INDEX,
                   M.ZCONTACT_CREATOR, M.ZSTATUS_COPYRIGHTNOTICE, M.ZCONTENT_DESCRIPTION,
                   M.ZCONTENT_KEYWORDS, M.ZCONTENT_HEADLINE, M.ZSTATUS_JOBIDENTIFIER,
                   M.ZIMAGE_CITY, M.ZIMAGE_STATE, M.ZIMAGE_COUNTRY, M.ZIMAGE_LOCATION,
                   M.ZSTATUS_TITLE, M.ZIMAGE_ISOCOUNTRYCODE
            FROM ZIMAGE I
            JOIN ZVARIANT V ON V.ZIMAGE = I.Z_PK
            JOIN ZVARIANTLAYER L ON L.Z_PK = V.ZDEFAULTLAYER
            JOIN ZVARIANTMETADATA M ON M.Z_PK = L.ZMETADATA
            WHERE I.ZIMAGEUUID = ?
            ORDER BY V.ZINDEX, V.Z_PK
            LIMIT 1;
            """
        let statement = try prepare(query, in: db)
        defer { sqlite3_finalize(statement) }
        bind(imageUUID, to: statement, at: 1)
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw MetadataSynchronizationError.metadataNotFound(imageUUID)
        }

        let rating = integer(at: 0, in: statement)
        let explicitLabel = text(at: 1, in: statement)
        let colorIndex = integer(at: 2, in: statement) ?? 0
        return XMPMetadata(
            rating: rating,
            colorLabel: explicitLabel.flatMap(Self.nonEmpty) ?? Self.colorLabel(for: colorIndex),
            creators: text(at: 3, in: statement).flatMap(Self.nonEmpty).map { [$0] } ?? [],
            copyright: text(at: 4, in: statement),
            description: text(at: 5, in: statement),
            title: text(at: 13, in: statement),
            headline: text(at: 7, in: statement),
            jobIdentifier: text(at: 8, in: statement),
            keywords: Self.keywords(from: text(at: 6, in: statement)),
            city: text(at: 9, in: statement),
            state: text(at: 10, in: statement),
            country: text(at: 11, in: statement),
            countryCode: text(at: 14, in: statement),
            location: text(at: 12, in: statement)
        )
    }

    private func updateMetadata(
        _ values: [String: DatabaseValue],
        imageUUID: String,
        in db: OpaquePointer
    ) throws {
        let keys = values.keys.sorted()
        let assignments = keys.map { "\($0) = ?" }.joined(separator: ", ")
        let query = """
            UPDATE ZVARIANTMETADATA SET \(assignments)
            WHERE Z_PK IN (
                SELECT L.ZMETADATA FROM ZIMAGE I
                JOIN ZVARIANT V ON V.ZIMAGE = I.Z_PK
                JOIN ZVARIANTLAYER L ON L.Z_PK = V.ZDEFAULTLAYER
                WHERE I.ZIMAGEUUID = ?
            );
            """
        let statement = try prepare(query, in: db)
        defer { sqlite3_finalize(statement) }
        for (offset, key) in keys.enumerated() {
            bind(values[key]!, to: statement, at: Int32(offset + 1))
        }
        bind(imageUUID, to: statement, at: Int32(keys.count + 1))
        guard sqlite3_step(statement) == SQLITE_DONE else { throw sqliteError(in: db) }
        guard sqlite3_changes(db) > 0 else { throw MetadataSynchronizationError.metadataNotFound(imageUUID) }
    }

    private func updateSyncDates(imageUUID: String, timestamp: TimeInterval, in db: OpaquePointer) throws {
        let image = try prepare(
            "UPDATE ZIMAGE SET ZXMPMETADATAMODIFICATIONDATE = ? WHERE ZIMAGEUUID = ?;",
            in: db
        )
        defer { sqlite3_finalize(image) }
        sqlite3_bind_double(image, 1, timestamp)
        bind(imageUUID, to: image, at: 2)
        guard sqlite3_step(image) == SQLITE_DONE else { throw sqliteError(in: db) }
        guard sqlite3_changes(db) > 0 else { throw MetadataSynchronizationError.metadataNotFound(imageUUID) }

        let variants = try prepare(
            """
            UPDATE ZVARIANT SET ZXMPMETADATAMODIFICATIONDATE = ?
            WHERE ZIMAGE = (SELECT Z_PK FROM ZIMAGE WHERE ZIMAGEUUID = ?);
            """,
            in: db
        )
        defer { sqlite3_finalize(variants) }
        sqlite3_bind_double(variants, 1, timestamp)
        bind(imageUUID, to: variants, at: 2)
        guard sqlite3_step(variants) == SQLITE_DONE else { throw sqliteError(in: db) }
    }

    private func transaction(in db: OpaquePointer, operation: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE TRANSACTION;", in: db)
        do {
            try operation()
            try execute("COMMIT;", in: db)
        } catch {
            try? execute("ROLLBACK;", in: db)
            throw error
        }
    }

    private func execute(_ query: String, in db: OpaquePointer) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, query, nil, nil, &errorMessage) == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errorMessage)
            throw MetadataSynchronizationError.sqlite(message)
        }
    }

    private func prepare(_ query: String, in db: OpaquePointer) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw sqliteError(in: db)
        }
        return statement
    }

    private func requireDatabase() throws -> OpaquePointer {
        guard let db else { throw MetadataSynchronizationError.databaseUnavailable }
        return db
    }

    private func sqliteError(in db: OpaquePointer) -> MetadataSynchronizationError {
        .sqlite(String(cString: sqlite3_errmsg(db)))
    }

    private func bind(_ value: String, to statement: OpaquePointer, at index: Int32) {
        sqlite3_bind_text(statement, index, (value as NSString).utf8String, -1, transient)
    }

    private func bind(_ value: DatabaseValue, to statement: OpaquePointer, at index: Int32) {
        switch value {
        case .integer(let value): sqlite3_bind_int64(statement, index, sqlite3_int64(value))
        case .text(let value): bind(value, to: statement, at: index)
        }
    }

    private func text(at index: Int32, in statement: OpaquePointer) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let pointer = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: pointer)
    }

    private func integer(at index: Int32, in statement: OpaquePointer) -> Int? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int64(statement, index))
    }

    private func mapText(
        _ parsed: [String: Any],
        key: String,
        column: String,
        into values: inout [String: DatabaseValue]
    ) {
        if let value = parsed[key] as? String { values[column] = .text(value) }
    }

    private enum DatabaseValue {
        case integer(Int)
        case text(String)
    }

    private static func keywords(from value: String?) -> [String] {
        value?.split(separator: ",").compactMap { nonEmpty(String($0)) } ?? []
    }

    private static func nonEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func colorLabel(for index: Int) -> String? {
        [1: "Red", 2: "Orange", 3: "Yellow", 4: "Green", 5: "Blue", 6: "Purple", 7: "Pink"][index]
    }

    private static func colorTagIndex(for label: String) -> Int {
        let labels = ["red", "orange", "yellow", "green", "blue", "purple", "pink"]
        return labels.firstIndex(of: label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            .map { $0 + 1 } ?? 0
    }
}
