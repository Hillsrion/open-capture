import Foundation
import SQLite3

public enum MetadataSynchronizationError: LocalizedError {
    case databaseUnavailable
    case metadataNotFound(String)
    case invalidSidecar(String)
    case sqlite(String)

    public var errorDescription: String? {
        switch self {
        case .databaseUnavailable: return "The metadata database is not open."
        case .metadataNotFound(let uuid): return "No variant metadata exists for image \(uuid)."
        case .invalidSidecar(let path): return "The existing sidecar could not be read as XMP at \(path)."
        case .sqlite(let message): return "Metadata synchronization failed: \(message)"
        }
    }
}

/// Synchronizes Capture One's default-layer metadata with Adobe-compatible XMP sidecars.
public final class MetadataSynchronizer {
    public struct OriginalMetadata {
        public let imageProperties: [String: Any]
        public let fields: [String: Any]

        // EXIF identity for the initial calibration. Keep it separate from
        // the descriptive metadata that a sidecar can override.
        package let cameraModel: String?
        package let lensModel: String?
        package let exifOrientation: Int32?

        public init(imageProperties: [String: Any], fields: [String: Any],
                    cameraModel: String? = nil, lensModel: String? = nil, exifOrientation: Int32? = nil) {
            self.exifOrientation = exifOrientation
            self.cameraModel = cameraModel
            self.lensModel = lensModel
            self.imageProperties = imageProperties
            self.fields = fields
        }
    }

    public struct Changes {
        public let image: [String: Any]
        public let variant: [String: Any]
        public var isEmpty: Bool { image.isEmpty && variant.isEmpty }

        public init(image: [String: Any] = [:], variant: [String: Any] = [:]) {
            self.image = image
            self.variant = variant
        }
    }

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
        try syncToSidecar(imageUUID: imageUUID, url: URL(fileURLWithPath: xmpPath), changing: nil)
    }

    private func syncToSidecar(imageUUID: String, url: URL, changing columns: Set<String>?) throws {
        let db = try requireDatabase()
        try transaction(in: db) {
            let metadata = try self.fetchMetadata(imageUUID: imageUUID, in: db)
            let existingData: Data?
            do {
                existingData = try Data(contentsOf: url)
            } catch CocoaError.fileReadNoSuchFile {
                existingData = nil
            }
            if let existingData, !XMPNamespacePreserver.containsRDF(existingData) {
                throw MetadataSynchronizationError.invalidSidecar(url.path)
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let xml = XMPNamespacePreserver.generateXMPPreservingForeignNamespaces(
                metadata: metadata, existingData: existingData,
                properties: columns.map(Self.xmpProperties(for:))
            )
            try xml.write(to: url, atomically: true, encoding: .utf8)
            let timestamp = try self.modificationDate(of: url)
            try self.updateSyncDates(imageUUID: imageUUID, timestamp: timestamp, source: .sidecar, in: db)
        }
    }

    /// Applies only fields present in the sidecar, preserving local values for omitted fields.
    @discardableResult
    public func syncFromSidecar(imageUUID: String, xmpPath: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: xmpPath)
        let date = try modificationDate(of: url)
        let db = try requireDatabase()
        let values = Self.variantValues(from: try sidecarFields(at: url))
        try transaction(in: db) {
            if !values.isEmpty { try self.updateMetadata(values, imageUUID: imageUUID, in: db) }
            try self.updateSyncDates(imageUUID: imageUUID, timestamp: date, source: .sidecar, in: db)
        }
        return values.mapValues(\.value)
    }

    /// Seeds the default layer before import styles and user-supplied fields.
    public func initializeOriginalMetadata(
        imageUUID: String, original: OriginalMetadata?, originalURL: URL, sidecarURL: URL, preferSidecar: Bool,
        containedOriginalDate: Date? = nil
    ) throws {
        let db = try requireDatabase()
        let sidecarDate = try? modificationDate(of: sidecarURL)
        // An unreadable sidecar stays alongside the original. It can be
        // loaded on a subsequent change after its contents become readable.
        let sidecar = sidecarDate.flatMap { _ in try? sidecarFields(at: sidecarURL) }
        let fields = Self.mergeFields(embedded: original?.fields ?? [:], sidecar: sidecar ?? [:], preferSidecar: preferSidecar)
        let values = Self.variantValues(from: fields)
        try DatabaseWriter(database: db).performTransaction {
            if !values.isEmpty { try self.updateMetadata(values, imageUUID: imageUUID, in: db) }
            if let original, let date = containedOriginalDate?.timeIntervalSince1970 ?? (try? self.modificationDate(of: originalURL)) {
                try self.updateSyncDates(
                    imageUUID: imageUUID, timestamp: date, source: .original, imageProperties: original.imageProperties, in: db
                )
            }
            if sidecar != nil {
                try self.updateSyncDates(imageUUID: imageUUID, timestamp: sidecarDate, source: .sidecar, in: db)
            }
        }
    }

    /// Reconciles the original and its sidecar with the active document.
    /// Only incoming values are returned for publication to the live image and variants.
    public func synchronizeAutomatically(
        imageUUID: String, imageRowID: Int? = nil, originalURL: URL, sidecarURL: URL, writeEnabled: Bool, preferSidecar: Bool,
        readOriginal: (URL) -> OriginalMetadata?,
        readContainedOriginalDate: (URL) -> Date? = { _ in nil },
        editingVariantUUID: String? = nil, changedColumns: Set<String> = []
    ) throws -> Changes {
        let db = try requireDatabase()
        guard sqlite3_db_readonly(db, "main") == 0,
              let state = try syncState(imageUUID: imageUUID, imageRowID: imageRowID, in: db) else { return Changes() }
        func originalTimestamp() throws -> TimeInterval {
            if let containedDate = readContainedOriginalDate(originalURL) { return containedDate.timeIntervalSince1970 }
            return try modificationDate(of: originalURL)
        }
        let originalDate = try originalTimestamp()
        let originalChanged = !Self.datesMatch(originalDate, state.savedOriginalDate)
        let sidecarDate: TimeInterval?
        do {
            sidecarDate = try modificationDate(of: sidecarURL)
        } catch CocoaError.fileReadNoSuchFile {
            sidecarDate = nil
        } catch CocoaError.fileNoSuchFile {
            sidecarDate = nil
        }
        let editingPrimary = editingVariantUUID == state.primaryVariantUUID && !changedColumns.isEmpty
        let sidecarChanged = !Self.datesMatch(sidecarDate, state.savedSidecarDate)
        let localDate = state.localDate ?? 0
        let localChanged = Self.isAfter(localDate, state.savedSidecarDate)
            || (editingPrimary && !sidecarChanged)
        let files = FileManager.default
        let canWrite = writeEnabled && files.isWritableFile(atPath: sidecarURL.deletingLastPathComponent().path)
            && (sidecarDate == nil || files.isWritableFile(atPath: sidecarURL.path))
        let shouldWrite = canWrite && localChanged
            && (sidecarDate == nil || Self.isAfter(localDate, sidecarDate) || (editingPrimary && !sidecarChanged))
        let shouldReadSidecar = sidecarChanged && (!shouldWrite || editingPrimary)
        let original = originalChanged || shouldReadSidecar ? readOriginal(originalURL) : nil
        var changes = Changes()
        if original != nil || shouldReadSidecar {
            let sidecar = sidecarDate != nil && (!shouldWrite || editingPrimary) ? try sidecarFields(at: sidecarURL) : [:]
            let originalFields = original?.fields ?? [:]
            let merged = Self.mergeFields(embedded: originalFields, sidecar: sidecar, preferSidecar: preferSidecar)
            var values = Self.variantValues(from: merged)
            if !shouldReadSidecar {
                // A RAW-only event must not replay sidecar-only values over
                // edits made since that unchanged sidecar was loaded.
                let rawColumns = Self.variantValues(from: originalFields).keys
                values = values.filter { rawColumns.contains($0.key) }
            }
            if shouldWrite {
                values = editingPrimary ? values.filter { !changedColumns.contains($0.key) } : [:]
            }
            if original != nil, !Self.datesMatch(try originalTimestamp(), originalDate) {
                // The next filesystem event will pick up the replacement.
                return Changes()
            }
            if let sidecarDate, !shouldWrite || editingPrimary,
               !Self.datesMatch(try modificationDate(of: sidecarURL), sidecarDate) {
                return Changes()
            }
            let refreshOriginal = originalChanged && original != nil
            let image = refreshOriginal ? original?.imageProperties ?? [:] : [:]
            try transaction(in: db) {
                if !values.isEmpty { try self.updateMetadata(values, imageUUID: imageUUID, in: db) }
                if refreshOriginal {
                    try self.updateSyncDates(
                        imageUUID: imageUUID, timestamp: originalDate, source: .original, imageProperties: image, in: db
                    )
                }
                if shouldReadSidecar {
                    try self.updateSyncDates(imageUUID: imageUUID, timestamp: sidecarDate, source: .sidecar, in: db)
                }
            }
            changes = Changes(
                image: image, variant: values.mapValues(\.value)
            )
        }
        if shouldWrite {
            try syncToSidecar(
                imageUUID: imageUUID, url: sidecarURL,
                changing: editingPrimary ? changedColumns : nil
            )
        }
        return changes
    }

    private func sidecarFields(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        let parsed = try XMPParser().parseThrowing(xmp: data)
        guard !parsed.isEmpty || XMPNamespacePreserver.containsRDF(data) else {
            throw MetadataSynchronizationError.invalidSidecar(url.path)
        }
        return parsed
    }

    /// Measured with ModelCore's mergeImageXMP:sidecarXMP:preferSidecar:.
    /// Scalars favor the preferred nonempty value. Lists are a union in the
    /// order of the secondary source followed by the preferred source.
    private static func mergeFields(
        embedded: [String: Any], sidecar: [String: Any], preferSidecar: Bool
    ) -> [String: Any] {
        guard !embedded.isEmpty, !sidecar.isEmpty else { return embedded.isEmpty ? sidecar : embedded }
        let preferred = preferSidecar ? sidecar : embedded
        let secondary = preferSidecar ? embedded : sidecar
        var merged = secondary.merging(preferred) { other, preferredValue in
            if let text = preferredValue as? String, text.isEmpty { return other }
            return preferredValue
        }
        for field in ["creators", "keywords", "hierarchicalKeywords"] {
            let first = secondary[field] as? [String] ?? []
            let second = preferred[field] as? [String] ?? []
            if secondary[field] != nil || preferred[field] != nil {
                var seen: Set<String> = []
                merged[field] = (first + second).filter { seen.insert($0).inserted }
            }
        }
        return merged
    }

    private static func variantValues(from parsed: [String: Any]) -> [String: DatabaseValue] {
        var values: [String: DatabaseValue] = [:]

        if let rating = parsed["rating"] as? Int {
            values["ZBASIC_RATING"] = .integer(max(0, min(5, rating)))
        }
        if let label = parsed["colorTag"] as? String {
            values["ZBASIC_LABEL"] = .text(label)
            values["ZCOLOR_TAG_INDEX"] = .integer(Self.colorTagIndex(for: label))
        }
        if let creators = parsed["creators"] as? [String] {
            values["ZCONTACT_CREATOR"] = .text(creators.joined(separator: ","))
        } else {
            mapText(parsed, key: "creator", column: "ZCONTACT_CREATOR", into: &values)
        }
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
        if parsed["keywords"] != nil || parsed["hierarchicalKeywords"] != nil {
            let keywords = parsed["keywords"] as? [String] ?? []
            let hierarchy = parsed["hierarchicalKeywords"] as? [String] ?? []
            let hierarchicalNames = Set(hierarchy.compactMap { $0.split(separator: "|").last.map(String.init) })
            let combined = keywords.filter { !hierarchicalNames.contains($0) } + hierarchy
            values["ZCONTENT_KEYWORDS"] = .text(combined.joined(separator: ", "))
        }

        return values
    }

    public func readFromSidecar(xmpPath: String) throws -> [String: Any] {
        let data = try Data(contentsOf: URL(fileURLWithPath: xmpPath))
        return try XMPParser().parseThrowing(xmp: data)
    }

    private func modificationDate(of url: URL) throws -> TimeInterval {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let date = attributes[.modificationDate] as? Date else {
            throw MetadataSynchronizationError.invalidSidecar(url.path)
        }
        return date.timeIntervalSince1970
    }

    private func syncState(
        imageUUID: String, imageRowID: Int?, in db: OpaquePointer
    ) throws -> (savedOriginalDate: TimeInterval?, savedSidecarDate: TimeInterval?,
                 primaryVariantUUID: String, localDate: TimeInterval?)? {
        // The native database indexes the image primary key and V.ZIMAGE.
        // Reuse the loaded row ID when scanning a catalog of tracked originals.
        let rowFilter = imageRowID != nil ? "AND I.Z_PK = ?" : ""
        let statement = try prepare(
            """
            SELECT I.ZRAWMETADATAMODIFICATIONDATE, I.ZXMPMETADATAMODIFICATIONDATE,
                   V.ZVARIANTUUID, V.ZLASTMETADATAMODIFICATIONDATE
            FROM ZIMAGE I JOIN ZVARIANT V ON V.ZIMAGE = I.Z_PK
            WHERE I.ZIMAGEUUID = ? AND COALESCE(I.ZISTRASHED, 0) = 0 \(rowFilter)
            ORDER BY V.ZINDEX, V.Z_PK LIMIT 1;
            """, in: db
        )
        defer { sqlite3_finalize(statement) }
        bind(imageUUID, to: statement, at: 1)
        if let imageRowID { sqlite3_bind_int64(statement, 2, Int64(imageRowID)) }
        let result = sqlite3_step(statement)
        if result == SQLITE_DONE { return nil }
        guard result == SQLITE_ROW, let uuid = text(at: 2, in: statement) else { throw sqliteError(in: db) }
        return (timestamp(at: 0, in: statement), timestamp(at: 1, in: statement), uuid, timestamp(at: 3, in: statement))
    }

    private func timestamp(at index: Int32, in statement: OpaquePointer) -> TimeInterval? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        let value = sqlite3_column_double(statement, index)
        // ImageRow reads these dates with dateWithTimeIntervalSince1970:,
        // treating zero as absent (0xaeec4).
        return value.isFinite && value != 0 ? value : nil
    }

    private static func datesMatch(_ first: TimeInterval?, _ second: TimeInterval?) -> Bool {
        guard let first, let second else { return first == second }
        // NSDate(Additions).compareMsPrecision: loads 0.0001 at 0x146c0.
        return abs(first - second) < 0.0001
    }

    private static func isAfter(_ first: TimeInterval, _ second: TimeInterval?) -> Bool {
        first > (second ?? 0) && !datesMatch(first, second)
    }

    private static func xmpProperties(for columns: Set<String>) -> Set<String> {
        let mapping: [String: String] = [
            "ZBASIC_RATING": "Rating", "ZBASIC_LABEL": "Label", "ZCOLOR_TAG_INDEX": "Label",
            "ZCONTACT_CREATOR": "creator", "ZSTATUS_COPYRIGHTNOTICE": "rights",
            "ZCONTENT_DESCRIPTION": "description", "ZSTATUS_TITLE": "title", "ZCONTENT_HEADLINE": "Headline",
            "ZSTATUS_JOBIDENTIFIER": "TransmissionReference", "ZIMAGE_CITY": "City", "ZIMAGE_STATE": "State",
            "ZIMAGE_COUNTRY": "Country", "ZIMAGE_ISOCOUNTRYCODE": "CountryCode", "ZIMAGE_LOCATION": "Location"
        ]
        var properties = Set(columns.compactMap { mapping[$0] })
        if columns.contains("ZCONTENT_KEYWORDS") {
            properties.formUnion(["subject", "hierarchicalSubject"])
        }
        return properties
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
        let keywords = Self.commaSeparatedValues(from: text(at: 6, in: statement))
        let paths = keywords.map { $0.components(separatedBy: "||")[0] }
        var seen = Set<String>()
        let flatKeywords = paths.compactMap { $0.split(separator: "|").last.map(String.init) }
            .filter { seen.insert($0).inserted }
        return XMPMetadata(
            rating: rating,
            colorLabel: explicitLabel ?? Self.colorLabel(for: colorIndex) ?? "",
            creators: Self.commaSeparatedValues(from: text(at: 3, in: statement)),
            copyright: text(at: 4, in: statement),
            description: text(at: 5, in: statement),
            title: text(at: 13, in: statement),
            headline: text(at: 7, in: statement),
            jobIdentifier: text(at: 8, in: statement),
            keywords: flatKeywords,
            hierarchicalKeywords: paths.filter { $0.contains("|") },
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

    private enum SourceDateColumn: String {
        case original = "ZRAWMETADATAMODIFICATIONDATE"
        case sidecar = "ZXMPMETADATAMODIFICATIONDATE"
    }

    private func updateSyncDates(
        imageUUID: String, timestamp: TimeInterval?, source: SourceDateColumn,
        imageProperties: [String: Any] = [:], in db: OpaquePointer
    ) throws {
        let candidateColumns = ["ZISO", "ZEXP_APERTURE", "ZEXP_SHUTTERSPEED", "ZEXP_FOCALLENGTH", "ZEXP_DATE", "ZWIDTH", "ZHEIGHT"]
        let keys = candidateColumns.filter { key in
            imageProperties[key] is NSNumber
                && sqlite3_table_column_metadata(db, "main", "ZIMAGE", key, nil, nil, nil, nil, nil) == SQLITE_OK
        }
        let column = source.rawValue
        let assignments = ([column] + keys).map { "\($0) = ?" }.joined(separator: ", ")
        let image = try prepare("UPDATE ZIMAGE SET \(assignments) WHERE ZIMAGEUUID = ?;", in: db)
        defer { sqlite3_finalize(image) }
        bind(timestamp, to: image, at: 1)
        for (index, key) in keys.enumerated() {
            bind((imageProperties[key] as? NSNumber)?.doubleValue, to: image, at: Int32(index + 2))
        }
        bind(imageUUID, to: image, at: Int32(keys.count + 2))
        guard sqlite3_step(image) == SQLITE_DONE else { throw sqliteError(in: db) }
        guard sqlite3_changes(db) > 0 else { throw MetadataSynchronizationError.metadataNotFound(imageUUID) }

        let variants = try prepare(
            """
            UPDATE ZVARIANT SET \(column) = ?
            WHERE ZIMAGE = (SELECT Z_PK FROM ZIMAGE WHERE ZIMAGEUUID = ?);
            """,
            in: db
        )
        defer { sqlite3_finalize(variants) }
        bind(timestamp, to: variants, at: 1)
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

    private func bind(_ value: Double?, to statement: OpaquePointer, at index: Int32) {
        if let value {
            sqlite3_bind_double(statement, index, value)
        } else {
            sqlite3_bind_null(statement, index)
        }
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

    private static func mapText(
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

        var value: Any {
            switch self {
            case .integer(let value): return value
            case .text(let value): return value
            }
        }
    }

    private static func commaSeparatedValues(from value: String?) -> [String] {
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
