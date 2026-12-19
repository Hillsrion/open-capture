import Darwin
import DataCore
import Foundation
import SQLite3

/// Publishes a scoped native database AND its resolved physical assets as one new package.
/// This backend does not change the active document or enable an incomplete Library action.
public enum CatalogExportPackage {
    public enum MaskPolicy {
        /// Native per-local-layer fresh masks; retouch masks retain their source UUIDs.
        /// Unsupported archive formats fail, never silently switch to opaque copying.
        case cloneLocalMasks
        /// Explicit diagnostic/lossless-copy mode, NOT native import semantics.
        case preserveOpaque
    }
    public struct Asset {
        public let sourceURL: URL
        /// Relative to the final catalog package, never to a source directory.
        public let relativePath: String

        public init(sourceURL: URL, relativePath: String) {
            self.sourceURL = sourceURL
            self.relativePath = relativePath
        }
    }

    public struct Plan {
        public let originals: [Int: CatalogExportDatabase.OriginalLocation]
        public let auxiliaries: [Asset]
        public let maskPolicy: MaskPolicy

        /// The resolver must cover all transferred native mask/profile references. SQL rows
        /// alone cannot prove external-asset closure. Prefer CatalogExportAssets.plan, which
        /// enforces required masks and rejects unresolved native profile references.
        /// Do not supply guessed UUID mask paths.
        public init(originals: [Int: CatalogExportDatabase.OriginalLocation], auxiliaries: [Asset],
                    maskPolicy: MaskPolicy = .cloneLocalMasks) {
            self.originals = originals
            self.auxiliaries = auxiliaries
            self.maskPolicy = maskPolicy
        }
    }

    public struct Result {
        public let packageURL: URL
        public let databaseURL: URL
        public let transfer: CatalogExportDatabase.Transfer
        public let missingOriginals: [URL]
        public let copiedFileCount: Int
    }

    /// Resolve assets against the borrowed immutable snapshot; the handle must not escape.
    /// `finalPackageURL` passed to the resolver has a canonical parent, NOT a staging path.
    ///
    /// The remaining integrations (native filteredImages/folder synchronization and the
    /// custom profile/EIP/temporary-storage resolvers) are NOT statically measurable:
    /// AppCoreShared carries no catalog-export class (only OriginalFilesExportActivity,
    /// which is the originals export), the package assembly lives in Main's Swift
    /// document controller (stripped symbols), and no exported .cocatalog/.backup
    /// sample exists to diff against. Replacement stays deliberately refused until a
    /// native .backup restoration can be measured.
    public static func export(
        from source: OpaquePointer, sourceDatabaseURL: URL,
        scope: CatalogExportGraph.Scope, to packageURL: URL,
        includeSubfolders: Bool = true, includeReferencedOriginals: Bool = true,
        date: Date = Date(), cancelled: () -> Bool = { false },
        progress: (Int, Int) -> Void = { _, _ in },
        resolveAssets: (OpaquePointer, CatalogExportGraph, URL) throws -> Plan
    ) throws -> Result {
        try CatalogExportFileIO.checkCancellation(cancelled)
        let finalURL = try destination(packageURL)
        let parent = finalURL.deletingLastPathComponent()
        let parentDescriptor = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parentDescriptor >= 0 else { throw CatalogExportFileIO.posix("Cannot open the export destination", parent) }
        defer { close(parentDescriptor) }
        try requireAbsent(finalURL.lastPathComponent, at: parentDescriptor)
        var template = Array(parent.appendingPathComponent(".capture-export-XXXXXX").path.utf8CString)
        guard mkdtemp(&template) != nil else {
            throw CatalogExportFileIO.posix("Cannot prepare a private catalog", parent)
        }
        let workspace = URL(fileURLWithPath: String(cString: template), isDirectory: true)
        var ownedWorkspace = stat()
        guard fstatat(parentDescriptor, workspace.lastPathComponent, &ownedWorkspace, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw CatalogExportFileIO.posix("Cannot bind the private export workspace", workspace)
        }
        defer { CatalogExportFileIO.removeWorkspace(name: workspace.lastPathComponent, parent: parentDescriptor, owned: ownedWorkspace) }
        let stagedPackage = workspace.appendingPathComponent(finalURL.lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: stagedPackage, withIntermediateDirectories: false)
        let databaseName = finalURL.deletingPathExtension().lastPathComponent + ".cocatalogdb"
        let finalDatabase = finalURL.appendingPathComponent(databaseName)
        let stagedDatabase = stagedPackage.appendingPathComponent(databaseName)

        return try CatalogExportSource.withSnapshot(from: source, sourceDatabaseURL: sourceDatabaseURL,
            scope: scope, includeSubfolders: includeSubfolders,
            includeReferencedOriginals: includeReferencedOriginals) { snapshot, graph in
            try CatalogExportFileIO.checkCancellation(cancelled)
            let plan = try resolveAssets(snapshot, graph, finalURL)
            let copies = try validate(plan, graph: graph, finalURL: finalURL, databaseName: databaseName)
            let masks = plan.maskPolicy == .cloneLocalMasks ? try CatalogExportMasks(graph: graph, plan: plan) : nil
            var identities = try graph.originals.filter { !$0.shouldCopy }.map {
                try CatalogExportFileIO.inspect($0.sourceURL)
            }
            progress(0, copies.count)
            for (index, asset) in copies.enumerated() {
                let target = stagedPackage.appendingPathComponent(asset.relativePath)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                identities.append(try CatalogExportFileIO.copy(asset.sourceURL, to: target, cancelled: cancelled,
                    transform: masks?.transform(for: asset)))
                progress(index + 1, copies.count)
            }
            try CatalogExportFileIO.checkCancellation(cancelled)
            let maskBindings = try masks?.finish()
            let database = try openDatabase(stagedDatabase, readonly: false)
            let transfer: CatalogExportDatabase.Transfer
            do {
                transfer = try CatalogExportDatabase.transfer(from: snapshot, graph: graph, into: database,
                    catalogDatabaseURL: finalDatabase, originals: plan.originals, date: date, maskBindings: maskBindings)
            } catch {
                sqlite3_close(database)
                throw error
            }
            guard sqlite3_close(database) == SQLITE_OK else {
                sqlite3_close_v2(database)
                throw CatalogExportFileIO.failure("Cannot finish the exported database.")
            }
            try verifyDatabase(stagedDatabase, graph: graph)
            try CatalogExportFileIO.checkCancellation(cancelled)
            for identity in identities { try identity.verify() }
            // A callback may request cancellation or create the destination even at completion.
            // The final check and exclusive rename must never overwrite that intervening item.
            try CatalogExportFileIO.checkCancellation(cancelled)
            guard try CatalogExportFileIO.canonicalDirectory(parent) == parent,
                  try sameDirectory(parent, descriptor: parentDescriptor) else {
                throw CatalogExportFileIO.failure("The export destination directory changed during preparation.")
            }
            let workspaceDescriptor = open(workspace.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard workspaceDescriptor >= 0 else { throw CatalogExportFileIO.posix("Cannot publish the catalog", workspace) }
            defer { close(workspaceDescriptor) }
            guard renameatx_np(workspaceDescriptor, finalURL.lastPathComponent,
                               parentDescriptor, finalURL.lastPathComponent, UInt32(RENAME_EXCL)) == 0 else {
                throw CatalogExportFileIO.posix("Cannot publish without replacing an existing catalog", finalURL)
            }
            // No fallible operations after publication: success owns the final package;
            // failure before this point only removes our private workspace.
            return Result(packageURL: finalURL, databaseURL: finalDatabase, transfer: transfer,
                          missingOriginals: graph.missingOriginals, copiedFileCount: copies.count)
        }
    }

    private static func validate(_ plan: Plan, graph: CatalogExportGraph, finalURL: URL,
                                 databaseName: String) throws -> [Asset] {
        guard Set(plan.originals.keys) == Set(graph.originals.map(\.imageRowID)) else {
            throw CatalogExportFileIO.failure("Every exported image needs exactly one original location.")
        }
        var assets: [Asset] = []
        var paths: [String: URL] = [:]
        let packageComponents = finalURL.standardizedFileURL.pathComponents
        func add(_ asset: Asset) throws {
            let parts = asset.relativePath.split(separator: "/", omittingEmptySubsequences: false)
            guard !parts.isEmpty, !asset.relativePath.contains("\0"),
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  ![databaseName, databaseName + "-wal", databaseName + "-shm", databaseName + "-journal"].contains(String(parts[0])) else {
                throw CatalogExportFileIO.failure("An auxiliary has an unsafe or reserved destination: \(asset.relativePath)")
            }
            guard asset.sourceURL.isFileURL, !asset.sourceURL.path.contains("\0") else {
                throw CatalogExportFileIO.failure("An auxiliary must be an absolute local file.")
            }
            // Conservative case-folding prevents collisions on the native default filesystem.
            let key = asset.relativePath.precomposedStringWithCanonicalMapping.lowercased()
            if let previous = paths[key] {
                guard previous == asset.sourceURL, assets.contains(where: { $0.relativePath == asset.relativePath }) else {
                    throw CatalogExportFileIO.failure("Two exported files conflict at \(asset.relativePath).")
                }
                return
            }
            for existing in paths.keys where key.hasPrefix(existing + "/") || existing.hasPrefix(key + "/") {
                throw CatalogExportFileIO.failure("Exported files conflict with a required directory.")
            }
            paths[key] = asset.sourceURL
            assets.append(asset)
        }
        for original in graph.originals {
            guard let location = plan.originals[original.imageRowID], location.isManaged == original.shouldCopy else {
                throw CatalogExportFileIO.failure("The original copy policy changed during planning.")
            }
            if original.shouldCopy {
                let components = location.url.standardizedFileURL.pathComponents
                let prefix = finalURL.appendingPathComponent("Originals").standardizedFileURL.pathComponents
                guard location.url.isFileURL, components.starts(with: prefix), components.count > prefix.count else {
                    throw CatalogExportFileIO.failure("A managed original must belong to the exported Originals directory.")
                }
                let relative = components.dropFirst(packageComponents.count).joined(separator: "/")
                try add(Asset(sourceURL: original.sourceURL, relativePath: relative))
            } else {
                guard location.url.standardizedFileURL == original.sourceURL.standardizedFileURL,
                      !location.url.standardizedFileURL.pathComponents.starts(with: packageComponents) else {
                    throw CatalogExportFileIO.failure("A referenced original must retain its source path outside the new catalog.")
                }
            }
        }
        for asset in plan.auxiliaries { try add(asset) }
        return assets
    }

    private static func destination(_ url: URL) throws -> URL {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0"),
              url.pathExtension.lowercased() == "cocatalog", !url.deletingPathExtension().lastPathComponent.isEmpty else {
            throw CatalogExportFileIO.failure("Choose an absolute .cocatalog package destination.")
        }
        let parent = try CatalogExportFileIO.canonicalDirectory(url.deletingLastPathComponent())
        return parent.appendingPathComponent(url.lastPathComponent, isDirectory: true)
    }

    private static func requireAbsent(_ name: String, at directory: Int32) throws {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) != 0 else {
            throw CatalogExportFileIO.failure("Catalog export does not replace an existing destination.")
        }
        guard errno == ENOENT else { throw CatalogExportFileIO.posix("Cannot inspect the export destination", nil) }
    }

    private static func sameDirectory(_ url: URL, descriptor: Int32) throws -> Bool {
        var bound = stat()
        var current = stat()
        guard fstat(descriptor, &bound) == 0, lstat(url.path, &current) == 0 else {
            throw CatalogExportFileIO.posix("Cannot verify the export destination directory", url)
        }
        return current.st_mode & S_IFMT == S_IFDIR && bound.st_dev == current.st_dev && bound.st_ino == current.st_ino
    }

    private static func openDatabase(_ url: URL, readonly: Bool) throws -> OpaquePointer {
        var database: OpaquePointer?
        let flags = readonly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_EXCLUSIVE
        guard sqlite3_open_v2(url.path, &database, flags | SQLITE_OPEN_PRIVATECACHE, nil) == SQLITE_OK,
              let database else {
            let message = String(cString: sqlite3_errmsg(database))
            if let database { sqlite3_close(database) }
            throw CatalogExportFileIO.failure(message)
        }
        return database
    }

    private static func verifyDatabase(_ url: URL, graph: CatalogExportGraph) throws {
        let database = try openDatabase(url, readonly: true)
        defer { sqlite3_close(database) }
        let reader = DatabaseReader(database: database)
        let layers = try reader.fetchVariantLayerRows()
        var checked = Set<String>()
        for layer in layers {
            let hash = layer["ZLENSLCCBITMAPHASH"] as? String
            let bitmap = hash?.isEmpty == false ? hash : nil
            guard let id = layer["ZLENSLCC"] as? String, !id.isEmpty,
                  let registration = try reader.lccRegistration(name: id) else {
                if bitmap != nil { throw CatalogExportFileIO.failure("Missing registration for an LCC bitmap.") }
                continue
            }
            guard !id.contains("/"), !id.utf8.contains(0) else { throw CatalogExportFileIO.failure("Invalid LCC key.") }
            if checked.insert(id + "\0" + (bitmap ?? "")).inserted {
                let profile = try CatalogExportProfiles.requiredFile(root: url.deletingLastPathComponent(),
                    path: "Adjustments/LCC/\(id).lcc", fileManager: .default)
                try CatalogExportProfiles.verifyProfile(at: profile, fileHash: registration.hash, bitmapHash: bitmap)
            }
        }
        guard try reader.fetchImageRows().count == graph.images.count,
              try reader.fetchVariantRows().count == graph.variants.count,
              layers.count == graph.layers.count,
              try reader.fetchVariantMetadataRows().count == graph.metadata.count,
              try reader.fetchSessionInfo()["ZDOCUMENTTYPE"] as? Int == 1 else {
            throw CatalogExportFileIO.failure("The prepared catalog did not reopen with its complete image graph.")
        }
    }
}
