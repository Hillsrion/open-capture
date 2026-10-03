import DataCore
import Foundation

/// Reconstructed Collection implementations for AppCoreShared.
/// Manages the hierarchical organization of images and variants.

public class MOCollection: CollectionBase {
    
    public func deleteFromManagedObjectContext(keepImageSettings: Bool) {
        managedObjectContext?.addToDeleted(self)
    }
}

public class MOFolderCollection: MOCollection {
    
    public private(set) var images: [ImageBase] = []
    /// Session folder discovery creates durable image/variant rows; catalog browsing does not import.
    public var persistDiscoveredImages = false
    public var discoveredImagesAreTrashed = false
    private var observation: FolderFileSystemObservation?
    private var observedPath: String?
    
    // MARK: - File System Synchronization
    
    public func startObservingFS() {
        guard let folderPath else { return }
        let url = URL(fileURLWithPath: folderPath).standardizedFileURL
        if observedPath == url.path, observation?.isActive == true { return }
        stopObservingFS()
        let database = DataCoreManager.shared.db
        let documentURL = DataCoreManager.shared.documentURL
        let databaseGeneration = DataCoreManager.shared.databaseGeneration
        do {
            observation = try FolderFileSystemObservation(url: url) { [weak self] in
                guard let self else { return }
                guard DataCoreManager.shared.db == database,
                      DataCoreManager.shared.documentURL == documentURL,
                      DataCoreManager.shared.databaseGeneration == databaseGeneration else {
                    // A pending event from an old document must never import into its successor.
                    self.stopObservingFS()
                    return
                }
                do {
                    try self.syncWithFSContentsThrowing()
                    NotificationCenter.default.post(name: .COFolderCollectionDidSync, object: self)
                } catch {
                    NotificationCenter.default.post(name: .COFolderCollectionSyncDidFail, object: self,
                                                    userInfo: ["message": error.localizedDescription])
                }
            }
            observedPath = url.path
        } catch {
            NotificationCenter.default.post(name: .COFolderCollectionSyncDidFail, object: self,
                                            userInfo: ["message": error.localizedDescription])
        }
        // TODO(original parity): follow externally renamed roots and schedule C1's prioritized sync jobs;
        // vnode events currently rescan this folder on the model queue, not sidecar contents.
    }
    
    public func stopObservingFS() {
        observation?.stop()
        observation = nil
        observedPath = nil
    }
    
    /// Logic recovery: Perform a local-only scan of the folder.
    public func syncWithFSContents() {
        do {
            try syncWithFSContentsThrowing()
        } catch {
            print("[System] Folder scanning error: \(error.localizedDescription)")
        }
    }

    /// Reuses existing settings and identifiers, creating the native variant graph for discoveries.
    /// The original FolderCollectionSync calls imageWithPath:... and addVariants: for session images.
    public func syncWithFSContentsThrowing() throws {
        guard let path = folderPath else { return }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let extensions = ImportSourceScanner.rawExtensions
            .union(ImportSourceScanner.jpegExtensions)
            .union(ImportSourceScanner.tiffExtensions)
            .union(["iiq", "phaseone"])
        let regularFiles = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles
        ).filter {
            return try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
        let files = regularFiles.filter { extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var known = images
        if persistDiscoveredImages {
            guard DataCoreManager.shared.documentType == 0,
                  let databaseURL = DataCoreManager.shared.documentURL else {
                throw NSError(domain: "AppCoreShared", code: 32,
                              userInfo: [NSLocalizedDescriptionKey: "Open a session before saving discovered images."])
            }
            let reader = DataCoreManager.shared.reader()
            let existing = try DatabaseImageLoader.loadImages(
                reader: reader, databaseURL: databaseURL, context: managedObjectContext
            )
            let byPath = Dictionary(existing.map { (URL(fileURLWithPath: $0.path).standardizedFileURL.path, $0) },
                                    uniquingKeysWith: { first, _ in first })
            let rowIDs = Dictionary(uniqueKeysWithValues: try reader.fetchImageRows().compactMap { row -> (String, Int)? in
                guard let uuid = row["ZIMAGEUUID"] as? String, let id = row["Z_PK"] as? Int else { return nil }
                return (uuid, id)
            })
            let writer = DataCoreManager.shared.writer()
            try writer.requireIndependentTransaction()
            try writer.performTransaction {
                // Keep known originals whose packaged format is not yet discoverable (e.g. EIP).
                var presentUUIDs = Set(regularFiles.compactMap { byPath[$0.standardizedFileURL.path]?.imageUUID })
                for file in files {
                    let imageID: Int
                    if let image = byPath[file.standardizedFileURL.path] {
                        presentUUIDs.insert(image.imageUUID)
                        if image.isTrashed != discoveredImagesAreTrashed {
                            try writer.updateImageLocation(
                                imageUUID: image.imageUUID, path: file.path,
                                isTrashed: discoveredImagesAreTrashed
                            )
                        }
                        guard image.variants.isEmpty, let id = rowIDs[image.imageUUID] else { continue }
                        imageID = id
                    } else {
                        let uuid = UUID().uuidString
                        presentUUIDs.insert(uuid)
                        imageID = try writer.registerImportedImage(
                            uuid: uuid, path: file.path, fileName: file.lastPathComponent, copyIntoCatalog: false
                        )
                        if discoveredImagesAreTrashed {
                            try writer.updateImageLocation(imageUUID: uuid, path: file.path, isTrashed: true)
                        }
                    }
                    try writer.createVariant(uuid: UUID().uuidString, imagePK: imageID)
                }
                try writer.synchronizePhysicalFolderContents(path: url.path, presentImageUUIDs: presentUUIDs)
            }
            known = try DatabaseImageLoader.loadImages(
                reader: reader, databaseURL: databaseURL, context: managedObjectContext
            )
        }
        let byPath = Dictionary(known.map { (URL(fileURLWithPath: $0.path).standardizedFileURL.path, $0) },
                                uniquingKeysWith: { first, _ in first })
        let scanned = files.map { file -> ImageBase in
            if let existing = byPath[file.standardizedFileURL.path] { return existing }
            let image = ImageBase(imageUUID: UUID().uuidString, path: file.path, context: managedObjectContext)
            image.isInsideCatalog = false
            image.isTrashed = discoveredImagesAreTrashed
            let primary = VariantBase(variantUUID: UUID().uuidString, image: image, context: managedObjectContext)
            primary.isReadOnly = image.isTrashed
            primary.mcVariant = MCVariant(dictionary: [:])
            image.variants = [primary]
            return image
        }
        objectWillChange.send()
        images = scanned
        collectionType = 0
        isComplete = true
        memberImageUUIDs = Set(scanned.map(\.imageUUID))
        itemCount = scanned.count
        // TODO(original parity): decode C1's settings/mask sidecars when discovering an image;
        // new rows currently use the native default layer graph, without replacing existing edits.
        // EIP discovery also needs the same packaged-original resolver used by import.
    }
    
    public func updateWithFolderPath(_ path: String, clear: Bool, synchronizeFS: Bool) {
        self.folderPath = path
        if clear {
            self.images = []
        }
        if synchronizeFS {
            syncWithFSContents()
        }
        startObservingFS()
    }
}

extension Notification.Name {
    public static let COFolderCollectionDidSync = Notification.Name("COFolderCollectionDidSync")
    public static let COFolderCollectionSyncDidFail = Notification.Name("COFolderCollectionSyncDidFail")
}

/// Reconstructed singleton for coordinating folder sync.
public class FolderCollectionSync: NSObject {
    public static let sharedInstance = FolderCollectionSync()
    
    private override init() {
        super.init()
    }
    
    public func stopSyncOfFolderCollection(_ collection: MOFolderCollection) {
        collection.stopObservingFS()
    }
}
