import Darwin
import Foundation
import SQLite3

/// Captures one committed export revision without switching or closing the active document.
public enum CatalogExportSource {
    /// Call synchronously while the bound source handle is alive and access is serialized.
    /// Folder discovery and filteredImages evaluation must be completed before this call.
    /// This prepares a graph only; it does NOT create or publish a catalog package.
    public static func read(
        from database: OpaquePointer, sourceDatabaseURL: URL, scope: CatalogExportGraph.Scope,
        includeSubfolders: Bool, includeReferencedOriginals: Bool
    ) throws -> CatalogExportGraph {
        try withSnapshot(from: database, sourceDatabaseURL: sourceDatabaseURL, scope: scope,
            includeSubfolders: includeSubfolders, includeReferencedOriginals: includeReferencedOriginals) { _, graph in graph }
    }

    /// Keeps raw native rows and the resolved graph at the SAME revision throughout transfer.
    /// The snapshot handle is borrowed by `body` and must never escape this synchronous call.
    public static func withSnapshot<T>(
        from database: OpaquePointer, sourceDatabaseURL: URL, scope: CatalogExportGraph.Scope,
        includeSubfolders: Bool, includeReferencedOriginals: Bool,
        body: (OpaquePointer, CatalogExportGraph) throws -> T
    ) throws -> T {
        guard sourceDatabaseURL.isFileURL, !sourceDatabaseURL.path.utf8.contains(0) else {
            throw failure("The source database must be a local file.")
        }
        guard let filename = sqlite3_db_filename(database, "main"), filename.pointee != 0 else {
            throw failure("Open a saved document before preparing a catalog export.")
        }
        let boundURL = URL(fileURLWithPath: String(cString: filename))
        guard boundURL.resolvingSymlinksInPath().standardizedFileURL ==
                sourceDatabaseURL.resolvingSymlinksInPath().standardizedFileURL else {
            throw failure("The export source is not the bound document database.")
        }

        var template = Array(FileManager.default.temporaryDirectory
            .appendingPathComponent("catalog-export-source-XXXXXX").path.utf8CString)
        guard mkdtemp(&template) != nil else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [
                NSLocalizedDescriptionKey: "Cannot create a private export workspace."
            ])
        }
        let workspace = URL(fileURLWithPath: String(cString: template), isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let snapshotURL = workspace.appendingPathComponent("source.sqlite")
        try DatabaseSnapshot.copy(from: database, to: snapshotURL)

        var snapshot: OpaquePointer?
        let result = sqlite3_open_v2(snapshotURL.path, &snapshot, SQLITE_OPEN_READONLY | SQLITE_OPEN_PRIVATECACHE, nil)
        guard result == SQLITE_OK, let snapshot else {
            let message = String(cString: sqlite3_errmsg(snapshot))
            if let snapshot { sqlite3_close(snapshot) }
            throw failure(message)
        }
        defer { sqlite3_close(snapshot) }
        // Relative locations belong to the ORIGINAL document, never to our temporary snapshot.
        let graph = try CatalogExportGraph.read(reader: DatabaseReader(database: snapshot),
            sourceDatabaseURL: boundURL, scope: scope, includeSubfolders: includeSubfolders,
            includeReferencedOriginals: includeReferencedOriginals)
        return try body(snapshot, graph)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "CatalogExportSource", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
