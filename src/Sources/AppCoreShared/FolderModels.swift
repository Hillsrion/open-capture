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
    
    // MARK: - File System Synchronization
    
    public func startObservingFS() {
        // TODO(original parity): start C1's folder watcher and enqueue debounced sync jobs;
        // callers currently request scans explicitly when opening/refreshing a folder.
    }
    
    public func stopObservingFS() {
        // TODO(original parity): cancel the watcher and outstanding FolderCollectionSync jobs.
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
        let files = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles
        ).filter {
            guard extensions.contains($0.pathExtension.lowercased()) else { return false }
            return try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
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
                for file in files {
                    let imageID: Int
                    if let image = byPath[file.standardizedFileURL.path] {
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
                        imageID = try writer.registerImportedImage(
                            uuid: uuid, path: file.path, fileName: file.lastPathComponent, copyIntoCatalog: false
                        )
                        if discoveredImagesAreTrashed {
                            try writer.updateImageLocation(imageUUID: uuid, path: file.path, isTrashed: true)
                        }
                    }
                    try writer.createVariant(uuid: UUID().uuidString, imagePK: imageID)
                }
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
