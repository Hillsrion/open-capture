import DataCore
import Darwin
import Foundation

/// LibraryInspectorTool _createUniqueFolderOrWarnUser: (0x100f9853c) uses
/// NSFileManager makeUniqueFilePath: (AppCoreShared 0x19134c) before creating a directory.
public final class FolderCreationManager {
    public enum CreationError: LocalizedError {
        case invalidName
        case unavailableParent
        case nameAlreadyTaken(String)
        case readOnlyDocument
        case differentDocument
        case sessionsOnly
        case rollbackFailed(operation: Error, rollback: Error, survivingFolder: URL)

        public var errorDescription: String? {
            switch self {
            case .invalidName: return "Enter a folder name inside the selected directory."
            case .unavailableParent: return "The selected parent folder does not exist or is not writable."
            case .nameAlreadyTaken(let name): return "A folder named \"\(name)\" already exists."
            case .readOnlyDocument: return "The document is read-only."
            case .differentDocument: return "The session does not belong to the open database."
            case .sessionsOnly: return "System folders are available only in sessions."
            case .rollbackFailed(let operation, let rollback, let survivingFolder):
                return "\(operation.localizedDescription) Folder cleanup failed: \(rollback.localizedDescription) "
                    + "The unassigned folder remains at \(survivingFolder.path)."
            }
        }
    }

    public static let shared = FolderCreationManager()
    private let fileManager: FileManager
    private let removeEmptyDirectory: (URL) throws -> Void

    init(fileManager: FileManager = .default, removeEmptyDirectory: @escaping (URL) throws -> Void = { url in
        guard rmdir(url.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [
                NSLocalizedDescriptionKey: "The new directory could not be removed without deleting its contents."
            ])
        }
    }) {
        self.fileManager = fileManager
        self.removeEmptyDirectory = removeEmptyDirectory
    }

    /// Native naming sheets prefill a unique name, but reject a manually entered collision.
    public func suggestedName(inside parent: URL, baseName: String = "untitled folder") throws -> String {
        try validateParent(parent)
        let proposed = try proposedURL(inside: parent, named: baseName)
        return uniqueURL(for: proposed).lastPathComponent
    }

    @discardableResult
    public func createFolder(inside parent: URL, named name: String, in session: SessionBase) throws -> URL {
        try validateDocument(session)
        try validateParent(parent)
        let proposed = try proposedURL(inside: parent, named: name)
        guard !fileManager.fileExists(atPath: proposed.path) else { throw CreationError.nameAlreadyTaken(name) }
        let folder = try createUniqueDirectory(at: proposed)
        postFolderChange(folder, session: session)
        // Measured: the native catalog binds discovered subdirectories through a
        // directory-node graph - PODirectoryTree (_getOrMakeDirectoryNodeForDirectoryPath:
        // createMissingChildren:caseSensitive: 0x13438) feeds MOCatalog.createChildrenOfFolder:
        // usingPath: 0x1ed668 and _createDirectoryTrees: 0x1eeb54, with PODirectoryNode's
        // findNodeForPath:caseSensitive:/emplaceChild: maintaining the hierarchy. The port
        // has no per-catalog directory tree yet (the same document-ownership architecture
        // the per-document DataCore marker awaits), so physical creation stays without a
        // collection-graph binding: it must not import images or silently add a Session
        // Favorite - folder discovery/import owns image registration.
        return folder
    }

    /// Native New Capture/Selects/Output/Trash creates a sibling of the configured folder,
    /// assigns the role, adds a favorite, then starts inline renaming that favorite.
    @discardableResult
    public func createSystemFolder(type: SessionFolderType, in session: SessionBase) throws -> CollectionBase {
        guard !session.isCatalog else { throw CreationError.sessionsOnly }
        try validateDocument(session)
        let writer = DataCoreManager.shared.writer()
        do {
            try writer.requireIndependentTransaction()
        } catch let error as NSError where error.domain == "DataCore" && error.code == 29 {
            throw NSError(domain: "AppCoreShared", code: 29, userInfo: [
                NSLocalizedDescriptionKey: "Cannot create a system folder inside an existing database transaction."
            ])
        }
        guard let proposed = SessionFolderManager.shared.resolvePath(for: type, in: session) else {
            throw CreationError.unavailableParent
        }
        try validateParent(proposed.deletingLastPathComponent())
        let folder = try createUniqueDirectory(at: proposed)
        do {
            try SessionFolderManager.shared.setAsSystemFolder(url: folder, type: type, in: session,
                                                              ensureFavorite: true)
        } catch {
            let operationError = error
            do {
                // Never recursively delete files another process may have put in the new folder.
                guard try fileManager.contentsOfDirectory(atPath: folder.path).isEmpty else {
                    throw NSError(domain: "AppCoreShared", code: 28, userInfo: [
                        NSLocalizedDescriptionKey: "The new folder is no longer empty; its contents were preserved."
                    ])
                }
                // rmdir, unlike removeItem, is atomic and refuses a directory that becomes
                // nonempty between the inspection above and this compensation step.
                try removeEmptyDirectory(folder)
            } catch {
                throw CreationError.rollbackFailed(operation: operationError, rollback: error, survivingFolder: folder)
            }
            throw operationError
        }
        // setAsSystemFolder publishes this same favorite only after its database transaction commits.
        guard let favorite = session.arrangedUserFavouriteCollections.first(where: { $0.folderPath == folder.path }) else {
            throw NSError(domain: "AppCoreShared", code: 28, userInfo: [
                NSLocalizedDescriptionKey: "The folder was assigned, but its favorite could not be found in the library."
            ])
        }
        postFolderChange(folder, session: session)
        // Measured: session-folder creation registers NO undo - MOSession.
        // addPathsToSessionFolders:atIndex:withSettings:withParent: (0x15ed8)
        // delegates into addPathsToUserCollections:atIndex:...:entityName:
        // (0x15864), which runs the whole mutation inside
        // disableUndoRegistration/enableUndoRegistration on document.undoManager
        // (0x1587c/0x15bcc). Creation and role reassignment are deliberately kept
        // out of the document's undo history, so nothing is registered here.
        return favorite
    }

    private func validateDocument(_ session: SessionBase) throws {
        guard !session.readOnly else { throw CreationError.readOnlyDocument }
        let info = try DataCoreManager.shared.reader().fetchSessionInfo()
        guard DataCoreManager.shared.documentType == session.documentType,
              (info["ZDOCUMENTUUID"] as? String).map({ $0 == session.documentUUID }) != false else {
            throw CreationError.differentDocument
        }
    }

    private func validateParent(_ url: URL) throws {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
              fileManager.isWritableFile(atPath: url.path) else { throw CreationError.unavailableParent }
    }

    private func proposedURL(inside parent: URL, named name: String) throws -> URL {
        guard !name.isEmpty, !name.contains("\0") else { throw CreationError.invalidName }
        let folder = parent.appendingPathComponent(name, isDirectory: true).standardizedFileURL
        let components = folder.pathComponents
        let prefix = parent.standardizedFileURL.pathComponents
        guard components.starts(with: prefix), components.count > prefix.count else { throw CreationError.invalidName }
        return folder
    }

    private func uniqueURL(for proposed: URL) -> URL {
        var folder = proposed
        let stem = proposed.deletingPathExtension().lastPathComponent
        let ext = proposed.pathExtension
        var suffix = 1
        while fileManager.fileExists(atPath: folder.path) {
            folder = proposed.deletingLastPathComponent().appendingPathComponent("\(stem) \(suffix)", isDirectory: true)
            if !ext.isEmpty { folder.appendPathExtension(ext) }
            suffix += 1
        }
        return folder
    }

    private func createUniqueDirectory(at proposed: URL) throws -> URL {
        let folder = uniqueURL(for: proposed)
        try fileManager.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Reserve the leaf exclusively: a racing creator's directory is never ours to clean up.
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    private func postFolderChange(_ folder: URL, session: SessionBase) {
        NotificationCenter.default.post(name: .POFolderDidChange, object: session,
                                        userInfo: ["POFolderDidChangeNotifFoldersListKey": [folder.path]])
    }
}

extension Notification.Name {
    public static let POFolderDidChange = Notification.Name("POFolderDidChangeNotifName")
}
