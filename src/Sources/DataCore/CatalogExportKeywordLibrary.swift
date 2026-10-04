import Foundation
import SQLite3

/// A NEW document keyword cache is seeded by imported variants, not by cloning the
/// source document's unused vocabulary/synonyms. Native DocumentReader 0x49444 and
/// DocumentKeywordCache/save (AppCoreShared 0x4fccc, 0x1754d0) derive persistence this way.
enum CatalogExportKeywordLibrary {
    struct Record {
        let id: Int
        let name: Data
        let parent: Int?
        let left: Int
        let right: Int
    }

    static func records(from database: OpaquePointer, imageIDs: Set<Int>) throws -> [Record] {
        guard !imageIDs.isEmpty else { return [] }
        guard imageIDs.allSatisfy({ $0 > 0 }) else { throw failure("Invalid keyword-cache image scope.") }
        let scope = imageIDs.sorted().map(String.init).joined(separator: ",")
        // Exact native effective-keyword query (DataCore 0x494c8-0x49504). In particular,
        // do NOT union every default layer with adjustment/combined/local metadata, and
        // do NOT reinterpret an explicitly empty adjustment as deleting the whole cache.
        let query = """
            SELECT ZVM.ZCONTENT_KEYWORDS FROM ZIMAGE AS ZI, ZVARIANT AS ZV,
                ZVARIANTLAYER AS ZVL, ZVARIANTMETADATA AS ZVM
            WHERE ZI.Z_PK IN (\(scope)) AND ZI.Z_PK=ZV.ZIMAGE AND ZV.Z_PK=ZVL.ZVARIANT
                AND ZVL.Z_PK=ZVM.ZLAYER AND ZVM.ZCONTENT_KEYWORDS<>''
                AND (ZVL.ZVARIANT NOT IN (
                    SELECT ZVL.ZVARIANT FROM ZVARIANTLAYER AS ZVL, ZVARIANTMETADATA AS ZVM
                    WHERE ZVL.Z_ENT IN (17,18) AND ZVL.Z_PK=ZVM.ZLAYER AND ZVM.ZCONTENT_KEYWORDS<>''
                ) OR ZVL.Z_ENT IS NOT 18)
            GROUP BY ZVM.ZCONTENT_KEYWORDS;
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            throw failure(String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        var paths = Set<Data>()
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else { throw failure(String(cString: sqlite3_errmsg(database))) }
            let count = Int(sqlite3_column_bytes(statement, 0))
            guard count == 0 || sqlite3_column_blob(statement, 0) != nil else { throw failure("Cannot read native keyword bytes.") }
            let fullBytes: [UInt8] = count == 0 ? [] : Array(Data(bytes: sqlite3_column_blob(statement, 0)!, count: count))
            // Native SqliteStatement::GetText 0x43c88 constructs a C string (stops at NUL).
            // The transferred ZCONTENT_KEYWORDS value itself is still copied without truncation.
            let bytes = Array(fullBytes.prefix(while: { $0 != 0 }))
            // Native 0x4959c trims the complete payload, not each comma-separated entry.
            // 0x495c4 splits at comma; 0x49668-0x496ac strips the first || suffix.
            for token in split(trim(bytes), at: 44) {
                var path = token
                if let index = path.indices.dropLast().first(where: { path[$0] == 124 && path[$0 + 1] == 124 }) {
                    path = Array(path.prefix(index))
                }
                if !path.isEmpty { paths.insert(Data(path)) }
            }
        }
        let root = Node(name: Data())
        for path in paths.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let components = split(Array(path), at: 124)
            // KeywordLibraryData ValidateKeywordValue 0x74aa8 checks exactly
            // six bytes at 0x99230: ,|;<>\n. Invalid paths are ignored by AddKeyword,
            // while their original metadata payload remains byte-for-byte in SQL.
            guard path.last != 124, !components.isEmpty, components.allSatisfy({ component in
                !component.isEmpty && !component.contains(where: { [44, 124, 59, 60, 62, 10].contains($0) })
            }) else { continue }
            var node = root
            for component in components {
                let name = Data(component)
                if let existing = node.children.first(where: { $0.name == name }) { node = existing }
                else {
                    let child = Node(name: name)
                    node.children.append(child)
                    node = child
                }
            }
        }
        var records: [Record] = []
        var boundary = 1
        func append(_ node: Node, parent: Int?) {
            let id = records.count + 1
            let index = records.count
            let left = boundary
            boundary += 1
            records.append(Record(id: id, name: node.name, parent: parent, left: left, right: 0))
            for child in node.children { append(child, parent: id) }
            records[index] = Record(id: id, name: node.name, parent: parent, left: left, right: boundary)
            boundary += 1
        }
        // PrepareRows 0x6f1c8 starts PK/boundary counters at 1. RowsFromTree 0x6ed58
        // creates ENT44 rows, with NULL root parents and nested-set boundaries.
        for child in root.children { append(child, parent: nil) }
        return records
    }

    private final class Node {
        let name: Data
        var children: [Node] = []
        init(name: Data) { self.name = name }
    }

    /// C++ getline keeps interior/leading empty components but omits a trailing empty one.
    private static func split(_ bytes: [UInt8], at separator: UInt8) -> [[UInt8]] {
        guard !bytes.isEmpty else { return [] }
        var parts = bytes.split(separator: separator, omittingEmptySubsequences: false).map(Array.init)
        if bytes.last == separator { parts.removeLast() }
        return parts
    }

    private static func trim(_ bytes: [UInt8]) -> [UInt8] {
        let whitespace: Set<UInt8> = [9, 10, 11, 12, 13, 32]
        return Array(bytes.drop(while: { whitespace.contains($0) }).reversed()
            .drop(while: { whitespace.contains($0) }).reversed())
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "CatalogExportKeywordLibrary", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
