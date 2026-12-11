import DataCore
import Foundation

extension Notification.Name {
    /// Posted after a successful trash-state change (move to trash, restore,
    /// permanent delete). The native deletion controllers own the post-deletion
    /// notification - every deletion routes through POCatalogImageDeletionController
    /// or POSessionImageDeletionController, which surface ImageDeletionNotificationMessage
    /// through the InAppNotificationCenter - so the manager, not each caller,
    /// announces the change.
    public static let COTrashStateDidChange = Notification.Name("COTrashStateDidChangeNotification")
}

/// Reconstructed trash management engine (CORE-204).
///
/// Capture One uses a virtual trash collection for catalogs and moves originals into the
/// document's Trash folder for sessions. The original `POSessionImageDeletionController`
/// also retains source/destination pairs so the filesystem move can be undone.
public final class TrashManager {
    public enum TrashError: LocalizedError, Equatable {
        case missingImage(String)
        case missingTrashFolder
        case missingRestoreLocation(String)
        case sourceDoesNotExist(String)
        case fileOperationFailed(source: String, destination: String, description: String)
        case fileDeletionFailed(path: String, description: String)

        public var errorDescription: String? {
            switch self {
            case .missingImage(let variantUUID):
                return "Variant \(variantUUID) has no source image."
            case .missingTrashFolder:
                return "Session's trash folder could not be found."
            case .missingRestoreLocation(let imageUUID):
                return "No original location is known for image \(imageUUID)."
            case .sourceDoesNotExist(let path):
                return "Source file does not exist at \(path)."
            case .fileOperationFailed(let source, let destination, let description):
                return "Could not move \(source) to \(destination): \(description)"
            case .fileDeletionFailed(let path, let description):
                return "Could not delete \(path): \(description)"
            }
        }
    }

    /// The undo action name measured at POCatalogImageDeletionController 0x1d0b00:
    /// localizedStringForKey:@"Move To Trash" value:@"" table:nil on the main bundle,
    /// passed to setActionName: only while the document's undo manager both allows
    /// registration and can undo (isUndoRegistrationEnabled 0x1d0a40, canUndo
    /// 0x1d0a6c). The headless port has no localization bundle, so the key itself is
    /// the recorded string.
    private static let moveToTrashActionName = "Move To Trash"

    private struct MovedFile {
        let originalURL: URL
        let trashedURL: URL
        let namingStyle: SidecarNamingStyle
    }

    private enum SidecarNamingStyle {
        case primary
        case replacesExtension
        case appendsExtension
    }

    private struct TrashRecord {
        let files: [MovedFile]
        let collectionLinks: DCTrashCollectionLinks?
    }

    private struct TrashBatchSnapshot {
        let image: ImageBase
        let path: String
        let wasTrashed: Bool
        let variants: [VariantBase]
        let readOnlyStates: [Bool]
        let record: TrashRecord?
    }

    public static let shared = TrashManager()

    private let fileManager: FileManager
    private let recordsLock = NSLock()
    private var sessionRecords: [String: TrashRecord] = [:]

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    /// A directory rename moves both the restoration targets and any files already in Trash.
    func relocateFolderRecords(_ relocation: FolderPathRelocation) {
        recordsLock.lock()
        defer { recordsLock.unlock() }
        sessionRecords = sessionRecords.mapValues { record in
            TrashRecord(files: record.files.map { file in
                MovedFile(originalURL: relocation.relocate(file.originalURL) ?? file.originalURL,
                          trashedURL: relocation.relocate(file.trashedURL) ?? file.trashedURL,
                          namingStyle: file.namingStyle)
            }, collectionLinks: record.collectionLinks)
        }
    }

    /// Returns whether the model or its current filesystem location identifies the image as trashed.
    public func isTrashed(variant: VariantBase) -> Bool {
        guard let image = variant.image else { return false }
        if image.isTrashed { return true }

        let components = URL(fileURLWithPath: image.path).standardizedFileURL.pathComponents
        return components.contains { component in
            component.caseInsensitiveCompare(kDefaultTrashFolderName) == .orderedSame
                || component == ".Trash"
                || component == ".Trashes"
        }
    }

    /// Compatibility entry point. Use ``moveToTrashThrowing(variants:session:)`` when the caller
    /// needs to present a filesystem error to the user.
    public func moveToTrash(variants: [VariantBase], session: SessionBase) {
        do {
            try moveToTrashThrowing(variants: variants, session: session)
        } catch {
            print("[TrashManager] Could not trash selection: \(error.localizedDescription)")
        }
    }

    /// Moves variants to the catalog's virtual trash or session's physical Trash folder.
    public func moveToTrashThrowing(variants: [VariantBase], session: SessionBase) throws {
        if !session.isCatalog && resolvedTrashFolder(for: session) == nil {
            throw TrashError.missingTrashFolder
        }
        var seenImages = Set<String>()
        var snapshots: [TrashBatchSnapshot] = []
        for variant in variants {
            guard let image = variant.image else { throw TrashError.missingImage(variant.variantUUID) }
            guard seenImages.insert(image.imageUUID).inserted else { continue }
            if !session.isCatalog {
                let source = URL(fileURLWithPath: image.path).standardizedFileURL
                guard fileManager.fileExists(atPath: source.path) else {
                    throw TrashError.sourceDoesNotExist(source.path)
                }
            }
            let imageVariants = variantsForImage(image, selected: variants)
            snapshots.append(TrashBatchSnapshot(
                image: image, path: image.path, wasTrashed: image.isTrashed,
                variants: imageVariants, readOnlyStates: imageVariants.map(\.isReadOnly),
                record: sessionRecord(for: image.imageUUID)
            ))
        }
        guard !snapshots.isEmpty else { return }
        let writer = DataCoreManager.shared.db == nil ? nil : DataCoreManager.shared.writer()
        try writer?.requireIndependentTransaction()

        if session.isCatalog {
            do {
                if let writer {
                    try writer.performTransaction { try moveCatalogVariantsToTrash(variants) }
                } else {
                    try moveCatalogVariantsToTrash(variants)
                }
            } catch {
                for snapshot in snapshots {
                    restoreModel(from: snapshot)
                    sessionRecord(for: snapshot.image.imageUUID, set: snapshot.record)
                }
                throw error
            }
            registerTrashUndo(variants: variants, session: session)
            if session.undoManager.isUndoRegistrationEnabled, session.undoManager.canUndo {
                session.undoManager.setActionName(Self.moveToTrashActionName)
            }
            notifyTrashStateDidChange(imageUUIDs: variants.compactMap { $0.image?.imageUUID })
            return
        }

        guard let trashFolder = resolvedTrashFolder(for: session) else {
            throw TrashError.missingTrashFolder
        }
        try fileManager.createDirectory(at: trashFolder, withIntermediateDirectories: true)

        var completed: [TrashBatchSnapshot] = []
        do {
            let move = {
                for snapshot in snapshots {
                    try self.moveSessionImageToTrash(snapshot.image, trashFolder: trashFolder)
                    self.mark(image: snapshot.image, variants: snapshot.variants, trashed: true)
                    completed.append(snapshot)
                }
            }
            if let writer {
                try writer.performTransaction(move)
            } else {
                try move()
            }
        } catch {
            var rollbackFailure: Error?
            for snapshot in completed.reversed() {
                if snapshot.image.path != snapshot.path,
                   let record = sessionRecord(for: snapshot.image.imageUUID) {
                    do {
                        try moveAtomically(record.files.reversed().map { ($0.trashedURL, $0.originalURL) })
                    } catch let moveError {
                        rollbackFailure = rollbackFailure ?? moveError
                        continue
                    }
                }
                restoreModel(from: snapshot)
                sessionRecord(for: snapshot.image.imageUUID, set: snapshot.record)
            }
            for snapshot in snapshots where !completed.contains(where: { $0.image === snapshot.image }) {
                // A failed filesystem rollback must keep the model pointing at the remaining file.
                if fileManager.fileExists(atPath: snapshot.path) {
                    restoreModel(from: snapshot)
                }
            }
            if let rollbackFailure {
                throw TrashError.fileOperationFailed(
                    source: trashFolder.path, destination: snapshots.first?.path ?? "",
                    description: "Trash failed: \(error.localizedDescription); rollback failed: \(rollbackFailure.localizedDescription)"
                )
            }
            throw error
        }
        // The session controller leaves the group unnamed (measured: no setActionName
        // in POSessionImageDeletionController.moveImagesToDocumentTrash 0x22fabc);
        // the in-app command layer owns the menu string there.
        registerTrashUndo(variants: variants, session: session)
        notifyTrashStateDidChange(imageUUIDs: variants.compactMap { $0.image?.imageUUID })
    }

    /// Announces a completed trash-state change. The native deletion controllers
    /// own this step - every deletion routes through them, so no caller can
    /// bypass the document refresh the way direct manager calls used to.
    private func notifyTrashStateDidChange(imageUUIDs: [String]) {
        NotificationCenter.default.post(name: .COTrashStateDidChange, object: self,
                                        userInfo: ["imageUUIDs": imageUUIDs])
    }

    /// Records the batch's inverse on the document's undo manager - the port's analog of
    /// the swap closure the generic mover registers at 0x230c84 (registerUndoWithTarget:
    /// handler: with the source/destination arrays exchanged, so undo moves every file
    /// back). One closure per batch restores each trashed image once; during playback
    /// those restores re-register the re-trash onto the opposing stack, which is how
    /// the original builds its redo entry. The session is captured weakly: the manager
    /// lives on the session, so a live closure always has a live session.
    private func registerTrashUndo(variants: [VariantBase], session: SessionBase) {
        var representatives: [VariantBase] = []
        var seenImages = Set<String>()
        for variant in variants {
            guard let image = variant.image, seenImages.insert(image.imageUUID).inserted else { continue }
            representatives.append(variant)
        }
        guard !representatives.isEmpty else { return }
        session.undoManager.registerUndo(withTarget: self) { [weak session] manager in
            guard let session else { return }
            for variant in representatives {
                try manager.restoreThrowing(variant: variant, session: session)
            }
        }
    }

    private func restoreModel(from snapshot: TrashBatchSnapshot) {
        snapshot.image.path = snapshot.path
        snapshot.image.isTrashed = snapshot.wasTrashed
        for (variant, readOnly) in zip(snapshot.variants, snapshot.readOnlyStates) {
            variant.isReadOnly = readOnly
        }
    }

    /// Moves an image and adjacent Capture One sidecars to a regular session folder.
    public func moveToFolderThrowing(variant: VariantBase, folder: URL) throws {
        guard let image = variant.image else { throw TrashError.missingImage(variant.variantUUID) }
        let sourceURL = URL(fileURLWithPath: image.path).standardizedFileURL
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw TrashError.sourceDoesNotExist(sourceURL.path)
        }
        let destinationFolder = folder.standardizedFileURL
        if sourceURL.deletingLastPathComponent() == destinationFolder { return }
        let writer = DataCoreManager.shared.db == nil ? nil : DataCoreManager.shared.writer()
        try writer?.requireIndependentTransaction()

        let imageVariants = variantsForImage(image, selected: [variant])
        let snapshot = TrashBatchSnapshot(
            image: image, path: image.path, wasTrashed: image.isTrashed,
            variants: imageVariants, readOnlyStates: imageVariants.map(\.isReadOnly),
            record: sessionRecord(for: image.imageUUID)
        )
        let movedFiles = relocationPlan(for: sourceURL, to: destinationFolder)
        try moveAtomically(movedFiles.map { ($0.originalURL, $0.trashedURL) })
        image.path = movedFiles[0].trashedURL.path
        mark(image: image, variants: imageVariants, trashed: false)
        do {
            if let writer {
                try writer.performTransaction {
                    try persist(image: image)
                    if snapshot.wasTrashed {
                        try writer.restoreImageCollectionLinks(uuid: image.imageUUID, links: nil)
                    }
                }
            }
            sessionRecord(for: image.imageUUID, set: nil)
        } catch {
            try rollbackRelocation(
                movedFiles.reversed().map { ($0.trashedURL, $0.originalURL) },
                snapshot: snapshot, operationError: error
            )
            throw error
        }
    }

    /// Renames an original and its adjacent sidecars, committing the database row last.
    public func renameImageThrowing(_ image: ImageBase, baseName: String) throws -> URL {
        let sourceURL = URL(fileURLWithPath: image.path).standardizedFileURL
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw TrashError.sourceDoesNotExist(sourceURL.path)
        }
        var destinationURL = sourceURL.deletingLastPathComponent().appendingPathComponent(baseName)
        if !sourceURL.pathExtension.isEmpty {
            destinationURL.appendPathExtension(sourceURL.pathExtension)
        }
        let companions = companionFiles(for: sourceURL)
        let movedFiles = [MovedFile(originalURL: sourceURL, trashedURL: destinationURL,
                                    namingStyle: .primary)] + companions.map { companion in
            MovedFile(
                originalURL: companion.url,
                trashedURL: sidecarURL(for: destinationURL,
                                       extension: companion.url.pathExtension, style: companion.style),
                namingStyle: companion.style
            )
        }
        let changesPath = destinationURL != sourceURL
        if changesPath {
            guard movedFiles.allSatisfy({ !fileManager.fileExists(atPath: $0.trashedURL.path) }) else {
                throw TrashError.fileOperationFailed(
                    source: sourceURL.path, destination: destinationURL.path,
                    description: "The target filename or sidecar already exists."
                )
            }
            try moveAtomically(movedFiles.map { ($0.originalURL, $0.trashedURL) })
        }
        do {
            if DataCoreManager.shared.db != nil {
                try DataCoreManager.shared.writer().updateImageName(
                    uuid: image.imageUUID, displayName: baseName,
                    fileName: destinationURL.lastPathComponent, path: destinationURL.path
                )
            }
        } catch {
            if changesPath {
                do {
                    try moveAtomically(movedFiles.reversed().map { ($0.trashedURL, $0.originalURL) })
                } catch let rollbackError {
                    throw TrashError.fileOperationFailed(
                        source: destinationURL.path, destination: sourceURL.path,
                        description: "Database update failed: \(error.localizedDescription); rollback failed: \(rollbackError.localizedDescription)"
                    )
                }
            }
            throw error
        }
        return destinationURL
    }

    /// Compatibility entry point. Use ``deleteFromDiskThrowing(variants:)`` to observe failures.
    public func deleteFromDisk(variants: [VariantBase]) {
        do {
            try deleteFromDiskThrowing(variants: variants)
        } catch {
            print("[TrashManager] Could not permanently delete selection: \(error.localizedDescription)")
        }
    }

    /// Permanently removes originals and adjacent Capture One sidecars, then marks their models deleted.
    public func deleteFromDiskThrowing(variants: [VariantBase]) throws {
        if DataCoreManager.shared.db != nil {
            try DataCoreManager.shared.writer().requireIndependentTransaction()
        }
        var images: [ImageBase] = []
        var handledImages = Set<String>()
        for variant in variants {
            guard let image = variant.image else {
                throw TrashError.missingImage(variant.variantUUID)
            }
            guard handledImages.insert(image.imageUUID).inserted else { continue }
            let sourceURL = URL(fileURLWithPath: image.path).standardizedFileURL
            guard fileManager.fileExists(atPath: sourceURL.path) else {
                throw TrashError.sourceDoesNotExist(sourceURL.path)
            }
            images.append(image)
        }

        // Same-directory staging keeps originals recoverable until the database commit succeeds.
        // Measured divergence: the original has no staging step — POFileManager deletePath:
        // (0x1d9a3c) collects identically-named siblings plus auxilliariesForFileAtPath: and
        // removes them directly with removeItemAtPath:. Staging is a deliberate port-side
        // safety mechanism, so interrupted-directory recovery has no native counterpart to
        // reproduce; it stays a port robustness concern, not a parity item.
        var stagedFiles: [(source: URL, staged: URL)] = []
        var stagingDirectories: [URL] = []
        do {
            for image in images {
                let sourceURL = URL(fileURLWithPath: image.path).standardizedFileURL
                let stagingDirectory = sourceURL.deletingLastPathComponent()
                    .appendingPathComponent(".capture-one-delete-\(UUID().uuidString)", isDirectory: true)
                try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: false)
                stagingDirectories.append(stagingDirectory)
                let files = companionFiles(for: sourceURL).map(\.url) + [sourceURL]
                for fileURL in files {
                    let stagedURL = stagingDirectory.appendingPathComponent(fileURL.lastPathComponent)
                    try fileManager.moveItem(at: fileURL, to: stagedURL)
                    stagedFiles.append((fileURL, stagedURL))
                }
            }
            if DataCoreManager.shared.db != nil {
                let writer = DataCoreManager.shared.writer()
                try writer.performTransaction {
                    for image in images { try writer.deleteImageGraph(uuid: image.imageUUID) }
                }
            }
        } catch {
            do {
                for pair in stagedFiles.reversed() {
                    try fileManager.moveItem(at: pair.staged, to: pair.source)
                }
                for directory in stagingDirectories.reversed() {
                    try fileManager.removeItem(at: directory)
                }
            } catch let rollbackError {
                throw TrashError.fileOperationFailed(
                    source: stagedFiles.last?.staged.path ?? "", destination: stagedFiles.last?.source.path ?? "",
                    description: "Deletion failed: \(error.localizedDescription); rollback failed: \(rollbackError.localizedDescription)"
                )
            }
            throw error
        }

        for image in images {
            sessionRecord(for: image.imageUUID, set: nil)
            let relatedVariants = variantsForImage(image, selected: variants)
            let context = image.managedObjectContext ?? relatedVariants.first?.managedObjectContext
            context?.addToDeleted(image)
            for variant in relatedVariants {
                (variant.managedObjectContext ?? context)?.addToDeleted(variant)
            }
        }
        for directory in stagingDirectories {
            do {
                try fileManager.removeItem(at: directory)
            } catch {
                throw TrashError.fileDeletionFailed(
                    path: directory.path,
                    description: "Database deletion succeeded, but staged files remain for recovery: \(error.localizedDescription)"
                )
            }
        }
        notifyTrashStateDidChange(imageUUIDs: images.map(\.imageUUID))

        // BLOCKED(original parity): the native auxiliary groups beyond sidecars are
        // document-bundle assets computed through ImagePathUtilities, not directory
        // siblings: +[POFileManager initialize] (0x1d6e0c) enables all seven groups
        // (sideCars, proxies, settings, masks, LCCs, ICCs, thumbnails) by default, and
        // _auxilliariesForFileAtPath:useSettingsFolder: (0x1dc03c) resolves them via
        // catalogProxyPathForImagePath:forWriting:inDocument: / proxyPathForImagePath:forWriting:,
        // catalogFocusMaskPathForImagePath:forWriting:inDocument: / focusMaskPathForImagePath:forWriting:,
        // imageSettingsPathForImagePath:settingsFolderName:forWriting:,
        // LAMaskPathForImagePath:inSettingsFolder:forWriting: /
        // CatalogLAMaskPathForImagePath:inDocument:forWriting:. The port's session model has
        // no document bundle (no Proxies/Settings/Masks folders to resolve), so these groups
        // cannot be located; deleting them blindly would eat unrelated user files.
    }

    /// Compatibility entry point. Use ``restoreThrowing(variant:session:)`` to observe failures.
    public func restore(variant: VariantBase, session: SessionBase) {
        do {
            try restoreThrowing(variant: variant, session: session)
        } catch {
            print("[TrashManager] Could not restore variant: \(error.localizedDescription)")
        }
    }

    /// Restores a catalog item virtually, or reverses a session filesystem move.
    public func restoreThrowing(variant: VariantBase, session: SessionBase) throws {
        guard let image = variant.image else {
            throw TrashError.missingImage(variant.variantUUID)
        }

        if session.isCatalog {
            let imageVariants = variantsForImage(image, selected: [variant])
            let oldReadOnly = imageVariants.map(\.isReadOnly)
            let wasTrashed = image.isTrashed
            let record = sessionRecord(for: image.imageUUID)
            mark(image: image, variants: imageVariants, trashed: false)
            do {
                if DataCoreManager.shared.db != nil {
                    let writer = DataCoreManager.shared.writer()
                    try writer.requireIndependentTransaction()
                    try writer.performTransaction {
                        try persist(image: image)
                        try writer.restoreImageCollectionLinks(uuid: image.imageUUID, links: record?.collectionLinks)
                    }
                }
                sessionRecord(for: image.imageUUID, set: nil)
            } catch {
                image.isTrashed = wasTrashed
                for (imageVariant, oldValue) in zip(imageVariants, oldReadOnly) {
                    imageVariant.isReadOnly = oldValue
                }
                throw error
            }
            // The inverse machinery registers the re-trash for whatever the restore
            // changed (the undoKey model at 0x1d3070 registers every inverse the same
            // way), so undoing an explicit catalog restore trashes the image again.
            session.undoManager.registerUndo(withTarget: self) { [weak session] manager in
                guard let session else { return }
                try manager.moveToTrashThrowing(variants: [variant], session: session)
            }
            return
        }

        guard let record = sessionRecord(for: image.imageUUID) else {
            throw TrashError.missingRestoreLocation(image.imageUUID)
        }

        let primary = record.files.first { $0.namingStyle == .primary }
        guard let primary else {
            throw TrashError.missingRestoreLocation(image.imageUUID)
        }
        guard fileManager.fileExists(atPath: primary.trashedURL.path) else {
            throw TrashError.sourceDoesNotExist(primary.trashedURL.path)
        }
        let writer = DataCoreManager.shared.db == nil ? nil : DataCoreManager.shared.writer()
        try writer?.requireIndependentTransaction()
        let imageVariants = variantsForImage(image, selected: [variant])
        let snapshot = TrashBatchSnapshot(
            image: image, path: image.path, wasTrashed: image.isTrashed,
            variants: imageVariants, readOnlyStates: imageVariants.map(\.isReadOnly), record: record
        )

        let restoredPrimaryURL = uniqueImageURL(
            proposedURL: primary.originalURL,
            companions: record.files.filter { $0.namingStyle != .primary }
        )
        let restorePairs = record.files.map { file -> (source: URL, destination: URL) in
            let destination: URL
            switch file.namingStyle {
            case .primary:
                destination = restoredPrimaryURL
            case .replacesExtension:
                destination = restoredPrimaryURL.deletingPathExtension()
                    .appendingPathExtension(file.originalURL.pathExtension)
            case .appendsExtension:
                destination = restoredPrimaryURL.appendingPathExtension(file.originalURL.pathExtension)
            }
            return (file.trashedURL, destination)
        }

        let existingRestorePairs = restorePairs.filter { fileManager.fileExists(atPath: $0.source.path) }
        try moveAtomically(existingRestorePairs)

        image.path = restoredPrimaryURL.path
        mark(image: image, variants: imageVariants, trashed: false)
        do {
            if let writer {
                try writer.performTransaction {
                    try persist(image: image)
                    try writer.restoreImageCollectionLinks(uuid: image.imageUUID, links: record.collectionLinks)
                }
            }
            sessionRecord(for: image.imageUUID, set: nil)
        } catch {
            try rollbackRelocation(
                existingRestorePairs.reversed().map { ($0.destination, $0.source) },
                snapshot: snapshot, operationError: error
            )
            throw error
        }

        // Measured at POSessionImageDeletionController.moveSourcePaths:toDestinationPaths:
        // 0x230c84: the generic mover always registers its inverse on the document's
        // undo manager (registerUndoWithTarget:handler: with the two path arrays
        // exchanged), runs the copy itself with setRegisterUndo:NO and synchronous
        // matching self.synchronous || isUndoing || isRedoing, drops pairs whose source
        // file no longer exists, and uniquifies destination collisions through
        // makeUniqueImageFilePath: (the restore's uniquification above). The session
        // record this port keeps is the same in-process state the native's swap
        // closure captures, so undoing a restore moves the files back into the trash
        // folder and re-marks the image trashed.
        session.undoManager.registerUndo(withTarget: self) { [weak session] manager in
            guard let session else { return }
            try manager.moveToTrashThrowing(variants: [variant], session: session)
        }
        notifyTrashStateDidChange(imageUUIDs: [image.imageUUID])
    }

    private func moveCatalogVariantsToTrash(_ variants: [VariantBase]) throws {
        var handledImages = Set<String>()
        for variant in variants {
            guard let image = variant.image else {
                throw TrashError.missingImage(variant.variantUUID)
            }
            let imageVariants = variantsForImage(image, selected: variants)
            let previousReadOnlyStates = imageVariants.map(\.isReadOnly)
            let wasTrashed = image.isTrashed
            mark(image: image, variants: imageVariants, trashed: true)
            if handledImages.insert(image.imageUUID).inserted {
                do {
                    try persist(image: image)
                    if !wasTrashed, DataCoreManager.shared.db != nil {
                        let links = try DataCoreManager.shared.writer()
                            .moveImageToTrashCollections(uuid: image.imageUUID, userCollectionsOnly: true)
                        sessionRecord(for: image.imageUUID,
                                      set: TrashRecord(files: [], collectionLinks: links))
                    }
                } catch {
                    image.isTrashed = wasTrashed
                    for (imageVariant, wasReadOnly) in zip(imageVariants, previousReadOnlyStates) {
                        imageVariant.isReadOnly = wasReadOnly
                    }
                    throw error
                }
            }
        }

        // Measured at POCatalogImageDeletionController.moveVariantsToDocumentTrash 0x1d08c8:
        // the collection's selection changes to the next suitable variants (with the
        // original selection, before the move) when the command asks for it, and after the
        // move the document's undo manager gets setActionName:@"Move To Trash" (localized,
        // gated on isUndoRegistrationEnabled 0x1d0a40 and canUndo 0x1d0a6c). The selection
        // step belongs to the UI layer - this headless engine has no selection service -
        // and the action name is applied by the caller above.
    }

    private func moveSessionImageToTrash(_ image: ImageBase, trashFolder: URL) throws {
        let sourceURL = URL(fileURLWithPath: image.path).standardizedFileURL
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw TrashError.sourceDoesNotExist(sourceURL.path)
        }

        if sourceURL.deletingLastPathComponent().standardizedFileURL == trashFolder.standardizedFileURL {
            let wasTrashed = image.isTrashed
            image.isTrashed = true
            do {
                try persist(image: image)
            } catch {
                image.isTrashed = wasTrashed
                throw error
            }
            return
        }

        let snapshot = TrashBatchSnapshot(
            image: image, path: image.path, wasTrashed: image.isTrashed,
            variants: image.variants, readOnlyStates: image.variants.map(\.isReadOnly),
            record: sessionRecord(for: image.imageUUID)
        )
        let movedFiles = relocationPlan(for: sourceURL, to: trashFolder)
        let destinationURL = movedFiles[0].trashedURL

        try moveAtomically(movedFiles.map { ($0.originalURL, $0.trashedURL) })

        image.path = destinationURL.path
        image.isTrashed = true
        do {
            try persist(image: image)
            let links = DataCoreManager.shared.db == nil ? nil
                : try DataCoreManager.shared.writer().moveImageToTrashCollections(
                    uuid: image.imageUUID, userCollectionsOnly: true
                )
            sessionRecord(for: image.imageUUID,
                          set: TrashRecord(files: movedFiles, collectionLinks: links))
        } catch {
            try rollbackRelocation(
                movedFiles.reversed().map { ($0.trashedURL, $0.originalURL) },
                snapshot: snapshot, operationError: error
            )
            throw error
        }
    }

    private func rollbackRelocation(
        _ pairs: [(URL, URL)], snapshot: TrashBatchSnapshot, operationError: Error
    ) throws {
        let movedPath = snapshot.image.path
        do {
            try moveAtomically(pairs)
        } catch {
            // Do not point the live model at a missing original when filesystem rollback fails.
            if fileManager.fileExists(atPath: snapshot.path),
               !fileManager.fileExists(atPath: movedPath) {
                restoreModel(from: snapshot)
            }
            // NOT statically measurable: the native restore flow that would reconcile the
            // database after a failed filesystem rollback lives in stripped Main-side code;
            // the port reports both failures instead of guessing a source of truth.
            throw TrashError.fileOperationFailed(
                source: movedPath, destination: snapshot.path,
                description: "Database update failed: \(operationError.localizedDescription); rollback failed: \(error.localizedDescription)"
            )
        }
        restoreModel(from: snapshot)
    }

    private func relocationPlan(for sourceURL: URL, to folder: URL) -> [MovedFile] {
        let companions = companionFiles(for: sourceURL)
        let destinationURL = uniqueImageURL(
            proposedURL: folder.appendingPathComponent(sourceURL.lastPathComponent),
            companions: companions.map {
                MovedFile(originalURL: $0.url, trashedURL: $0.url, namingStyle: $0.style)
            }
        )
        return [MovedFile(
            originalURL: sourceURL,
            trashedURL: destinationURL,
            namingStyle: .primary
        )] + companions.map { companion in
            MovedFile(
                originalURL: companion.url,
                trashedURL: sidecarURL(
                    for: destinationURL,
                    extension: companion.url.pathExtension,
                    style: companion.style
                ),
                namingStyle: companion.style
            )
        }
    }

    private func moveAtomically<S: Sequence>(_ pairs: S) throws where S.Element == (URL, URL) {
        var completed: [(source: URL, destination: URL)] = []
        var current: (source: URL, destination: URL)?
        do {
            for (source, destination) in pairs {
                current = (source, destination)
                try fileManager.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try fileManager.moveItem(at: source, to: destination)
                completed.append((source, destination))
            }
        } catch {
            var rollbackFailure: Error?
            for pair in completed.reversed() {
                do {
                    try fileManager.moveItem(at: pair.destination, to: pair.source)
                } catch let moveError {
                    rollbackFailure = rollbackFailure ?? moveError
                }
            }
            throw TrashError.fileOperationFailed(
                source: current?.source.path ?? "",
                destination: current?.destination.path ?? "",
                description: rollbackFailure.map {
                    "\(error.localizedDescription); rollback failed: \($0.localizedDescription)"
                } ?? error.localizedDescription
            )
        }
    }

    private func uniqueImageURL(proposedURL: URL, companions: [MovedFile]) -> URL {
        let directory = proposedURL.deletingLastPathComponent()
        let basename = proposedURL.deletingPathExtension().lastPathComponent
        let pathExtension = proposedURL.pathExtension
        var suffix = 0

        while true {
            let candidateName = suffix == 0 ? basename : "\(basename) \(suffix)"
            var candidate = directory.appendingPathComponent(candidateName)
            if !pathExtension.isEmpty { candidate.appendPathExtension(pathExtension) }

            let sidecarCandidates = companions.map {
                sidecarURL(for: candidate, extension: $0.originalURL.pathExtension, style: $0.namingStyle)
            }
            if !fileManager.fileExists(atPath: candidate.path)
                && sidecarCandidates.allSatisfy({ !fileManager.fileExists(atPath: $0.path) }) {
                return candidate
            }
            suffix += 1
        }
    }

    private func companionFiles(for imageURL: URL) -> [(url: URL, style: SidecarNamingStyle)] {
        // Measured native law (POFileManager _auxilliariesForFileAtPath:useSettingsFolder:,
        // 0x1dc03c): the includesSideCars group enumerates the directory and takes only
        // same-basename siblings whose lowercased extension is in the constant array
        // stored at _ICtoMCFileFormatDictionary.dict+0x400 by +[POFileManager initialize]
        // (0x1d6e0c) — a single-element array: ["xmp"]. Entries with a different basename
        // are skipped without any append-style check (0x1dc21c falls through to nextObject).
        // The other asset groups (settings .cos, masks .comask, LCCs, ICCs, proxies,
        // thumbnails) are document-bundle paths computed through ImagePathUtilities, not
        // directory siblings; the port has no document bundle to compute them from.
        let directory = imageURL.deletingLastPathComponent()
        let basename = imageURL.deletingPathExtension().lastPathComponent.lowercased()

        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return contents.compactMap { candidate in
            guard candidate != imageURL,
                  candidate.pathExtension.lowercased() == "xmp",
                  candidate.deletingPathExtension().lastPathComponent.lowercased() == basename else {
                return nil
            }
            return (candidate, .replacesExtension)
        }.sorted { $0.url.path < $1.url.path }
    }

    private func sidecarURL(for imageURL: URL, extension: String, style: SidecarNamingStyle) -> URL {
        switch style {
        case .primary:
            return imageURL
        case .replacesExtension:
            return imageURL.deletingPathExtension().appendingPathExtension(`extension`)
        case .appendsExtension:
            return imageURL.appendingPathExtension(`extension`)
        }
    }

    private func resolvedTrashFolder(for session: SessionBase) -> URL? {
        SessionFolderManager.shared.resolvePath(for: .trash, in: session)
    }

    private func variantsForImage(_ image: ImageBase, selected: [VariantBase]) -> [VariantBase] {
        let allVariants = image.variants + selected.filter { $0.image === image }
        var seen = Set<String>()
        return allVariants.filter { seen.insert($0.variantUUID).inserted }
    }

    private func mark(image: ImageBase, variants: [VariantBase], trashed: Bool) {
        image.isTrashed = trashed
        for variant in variants {
            variant.isReadOnly = trashed || image.isViewOnlyPhotoshop
        }
    }

    private func persist(image: ImageBase) throws {
        guard DataCoreManager.shared.db != nil else { return }
        try DataCoreManager.shared.writer().updateImageLocation(
            imageUUID: image.imageUUID, path: image.path, isTrashed: image.isTrashed
        )
    }

    private func sessionRecord(for imageUUID: String) -> TrashRecord? {
        recordsLock.lock()
        defer { recordsLock.unlock() }
        return sessionRecords[imageUUID]
    }

    private func sessionRecord(for imageUUID: String, set record: TrashRecord?) {
        recordsLock.lock()
        defer { recordsLock.unlock() }
        sessionRecords[imageUUID] = record
    }
}
