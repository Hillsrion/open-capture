import DataCore
import Foundation

/// LibraryInspectorTool renameItem:collection:newName: (0x100f971ac) moves the directory;
/// LibraryCopyMoveHelper recursivelyRelocate:withPath: (0x1010bfe58) rebases its descendants.
public final class FolderRenameManager {
    public enum RenameError: LocalizedError {
        case invalidName
        case unavailableFolder
        case nameAlreadyTaken(String)
        case openDocumentInsideFolder
        case readOnlyDocument
        case differentDocument
        case rollbackFailed(persistence: Error, rollback: Error, survivingFolder: URL)

        public var errorDescription: String? {
            switch self {
            case .invalidName: return "The name contains illegal characters. Please choose a different name."
            case .unavailableFolder: return "The selected folder does not exist or cannot be renamed."
            case .nameAlreadyTaken(let name): return "The name \"\(name)\" is already taken. Please choose a different name."
            case .openDocumentInsideFolder: return "Close documents inside this folder before renaming it."
            case .readOnlyDocument: return "The document is read-only."
            case .differentDocument: return "The session does not belong to the open database."
            case .rollbackFailed(let persistence, let rollback, let survivingFolder):
                return "\(persistence.localizedDescription) Filesystem rollback failed: \(rollback.localizedDescription) "
                    + "The folder remains at \(survivingFolder.path); its database paths could not be saved."
            }
        }
    }

    public static let shared = FolderRenameManager()
    private let fileManager: FileManager
    private let trashManager: TrashManager

    init(fileManager: FileManager = .default, trashManager: TrashManager = .shared) {
        self.fileManager = fileManager
        self.trashManager = trashManager
    }

    @discardableResult
    public func rename(
        folder: URL, to proposedName: String, in session: SessionBase,
        liveImages: [ImageBase] = [], openDocumentURLs: [URL] = []
    ) throws -> URL {
        guard !session.readOnly else { throw RenameError.readOnlyDocument }
        let source = folder.standardizedFileURL
        // NSString(PathProperties) stringByEscapingSlashes replaces '/' with ':';
        // this is a single folder name, not a destination path.
        let name = proposedName.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: ":")
        guard !name.isEmpty, name != ".", name != "..", !name.contains("|"), !name.contains("\0") else {
            throw RenameError.invalidName
        }
        var isDirectory: ObjCBool = false
        guard source.path != "/", fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { throw RenameError.unavailableFolder }
        let destination = source.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        if source.path == destination.path { return destination }
        let relocation = FolderPathRelocation(source: source, destination: destination)
        let canonical = FolderPathRelocation(source: canonicalURL(source), destination: destination)
        let documents = openDocumentURLs + [DataCoreManager.shared.documentURL].compactMap { $0 }
        guard !documents.contains(where: {
            relocation.relocate($0) != nil || canonical.relocate(canonicalURL($0)) != nil
        }) else { throw RenameError.openDocumentInsideFolder }
        if fileManager.fileExists(atPath: destination.path) {
            let oldAttributes = try fileManager.attributesOfItem(atPath: source.path)
            let newAttributes = try fileManager.attributesOfItem(atPath: destination.path)
            let sameFile = (oldAttributes[.systemFileNumber] as? NSNumber) == (newAttributes[.systemFileNumber] as? NSNumber)
                && (oldAttributes[.systemNumber] as? NSNumber) == (newAttributes[.systemNumber] as? NSNumber)
            guard sameFile, source.path.compare(destination.path, options: .caseInsensitive) == .orderedSame else {
                throw RenameError.nameAlreadyTaken(name)
            }
        }
        let writer = DataCoreManager.shared.writer()
        do {
            try writer.requireIndependentTransaction()
        } catch let error as NSError where error.domain == "DataCore" && error.code == 29 {
            throw NSError(domain: "AppCoreShared", code: 29, userInfo: [
                NSLocalizedDescriptionKey: "Cannot rename a folder inside an existing database transaction."
            ])
        }
        let documentInfo = try DataCoreManager.shared.reader().fetchSessionInfo()
        guard DataCoreManager.shared.documentType == session.documentType,
              (documentInfo["ZDOCUMENTUUID"] as? String).map({ $0 == session.documentUUID }) != false else {
            throw RenameError.differentDocument
        }
        try fileManager.moveItem(at: source, to: destination)
        do {
            try writer.relocateFolderPaths(from: source, to: destination)
        } catch {
            let persistenceError = error
            do {
                try fileManager.moveItem(at: destination, to: source)
            } catch {
                // Do not point live objects back to files that no longer exist. The database
                // transaction was rolled back; explicitly report that repair is still needed.
                updateLivePaths(relocation, in: session, images: liveImages)
                throw RenameError.rollbackFailed(persistence: persistenceError, rollback: error,
                                                 survivingFolder: destination)
            }
            throw persistenceError
        }
        updateLivePaths(relocation, in: session, images: liveImages)
        // Measured: no engine-level folder rename registers undo anywhere in
        // AppCoreShared - RecipesManager.renameFolder:toName: (0x22d074) delegates to
        // the recipes store with no undoManager call, and the session-folder relocation
        // here is filesystem plus database work with no native engine counterpart that
        // registers an inverse. The undo entry the app shows around a folder rename
        // belongs to its command layer, which is not statically measurable (Main's
        // Swift symbols are stripped); this engine registers nothing, matching it.
        return destination
    }

    private func updateLivePaths(_ relocation: FolderPathRelocation, in session: SessionBase, images: [ImageBase]) {
        let root = session.rootFolder.map { URL(fileURLWithPath: $0) }
        // Snapshot fallbacks before publishing: unset native system-folder properties still
        // resolve to Capture/Selects/Output/Trash and must follow their physical rename.
        let systemPaths = SessionFolderType.allCases.map {
            SessionFolderManager.shared.resolvePath(for: $0, in: session).flatMap(relocation.relocate)
        }
        if let path = systemPaths[0] { session.captureFolder = path.path }
        if let path = systemPaths[1] { session.selectsFolder = path.path }
        if let path = systemPaths[2] { session.outputFolder = path.path }
        if let path = systemPaths[3] { session.trashFolder = path.path }
        if let path = session.importFolder,
           let updated = relocation.relocateStoredPath(path, relativeTo: root) { session.importFolder = updated }
        var visited = Set<ObjectIdentifier>()
        func update(_ collection: CollectionBase) {
            guard visited.insert(ObjectIdentifier(collection)).inserted else { return }
            if let path = collection.folderPath,
               let updated = relocation.relocateStoredPath(path, relativeTo: root) {
                let old = (path as NSString).isAbsolutePath ? URL(fileURLWithPath: path) : root?.appendingPathComponent(path)
                collection.folderPath = updated
                if old?.standardizedFileURL.path == relocation.source.path {
                    collection.name = relocation.destination.lastPathComponent
                }
            }
            collection.children.forEach(update)
        }
        (session.arrangedFixedCollections + session.arrangedUserAlbumCollections
            + session.arrangedUserFavouriteCollections + [session.recentImportsCollection].compactMap { $0 }).forEach(update)
        // The cached folders are the measured MOTempFolderCollection
        // rows now - the stored-path map became the tree walk.
        for cached in session.arrangedUserCachedFolderCollections {
            if let path = cached.folderPath,
               let updated = relocation.relocateStoredPath(path, relativeTo: root) {
                cached.folderPath = updated
            }
        }
        var updatedImages = Set<ObjectIdentifier>()
        for image in images where updatedImages.insert(ObjectIdentifier(image)).inserted {
            if let path = relocation.relocateStoredPath(image.path, relativeTo: root) { image.path = path }
            if let sidecar = image.mcImage?.settings["ZSIDECARPATH"] as? String,
               let path = relocation.relocateStoredPath(sidecar, relativeTo: root) {
                image.mcImage?.settings["ZSIDECARPATH"] = path
            }
        }
        trashManager.relocateFolderRecords(relocation)
        session.isDirty = true
        session.objectWillChange.send()
    }

    private func canonicalURL(_ url: URL) -> URL {
        // Foundation may leave a nonexistent leaf unresolved, although an existing parent
        // is a symlink. Protect open document paths through that parent as well.
        var ancestor = url.standardizedFileURL
        var tail: [String] = []
        while !fileManager.fileExists(atPath: ancestor.path), ancestor.path != "/" {
            tail.insert(ancestor.lastPathComponent, at: 0)
            ancestor.deleteLastPathComponent()
        }
        return tail.reduce(ancestor.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }
    }
}

extension Notification.Name {
    public static let COFolderPathsDidRelocate = Notification.Name("COFolderPathsDidRelocate")
}
