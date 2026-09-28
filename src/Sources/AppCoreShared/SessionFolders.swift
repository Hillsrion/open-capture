import Foundation
import DataCore

// MARK: - Constants (Discovered from AppCoreShared symbols)
public let kDefaultCaptureFolderName = "Capture"
public let kDefaultMoveToFolderName = "Selects"
public let kDefaultOutputFolderName = "Output"
public let kDefaultTrashFolderName = "Trash"

/// Reconstructed enum for Session System Folder types.
public enum SessionFolderType: Int, CaseIterable {
    case capture = 0
    case selects = 1
    case output = 2
    case trash = 3
    
    public var defaultName: String {
        switch self {
        case .capture: return kDefaultCaptureFolderName
        case .selects: return kDefaultMoveToFolderName
        case .output: return kDefaultOutputFolderName
        case .trash: return kDefaultTrashFolderName
        }
    }
}

/// Reconstructed logic for managing Session System Folders (CORE-008).
public class SessionFolderManager {
    public static let shared = SessionFolderManager()
    
    public init() {}
    
    /// Ensures that all default session folders exist on disk.
    public func createDefaultFolders(at session: SessionBase) throws {
        guard let root = session.rootFolder else { return }
        let rootURL = URL(fileURLWithPath: root)
        
        for type in SessionFolderType.allCases {
            let folderURL = resolvePath(for: type, in: session) ?? rootURL.appendingPathComponent(type.defaultName)
            if !FileManager.default.fileExists(atPath: folderURL.path) {
                try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            }
        }
    }
    
    /// Resolves the physical path for a session system folder.
    public func resolvePath(for type: SessionFolderType, in session: SessionBase) -> URL? {
        // In original, the specific path is often stored in the Session record.
        // We fallback to default if not set.
        let path: String?
        switch type {
        case .capture: path = session.captureFolder
        case .selects: path = session.selectsFolder
        case .output: path = session.outputFolder
        case .trash: path = session.trashFolder
        }
        
        if let explicitPath = path {
            if (explicitPath as NSString).isAbsolutePath {
                return URL(fileURLWithPath: explicitPath).standardizedFileURL
            }
            guard let root = session.rootFolder else { return nil }
            return URL(fileURLWithPath: root).appendingPathComponent(explicitPath).standardizedFileURL
        }
        
        guard let root = session.rootFolder else { return nil }
        let rootURL = URL(fileURLWithPath: root)
        
        return rootURL.appendingPathComponent(type.defaultName)
    }
    
    /// Reconstructed routing logic: Physically move file and update DB.
    public func move(variant: VariantBase, to type: SessionFolderType, in session: SessionBase) throws {
        if type == .trash {
            try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
            return
        }
        guard let image = variant.image else { return }
        guard let targetFolder = resolvePath(for: type, in: session) else { return }
        
        let sourceURL = URL(fileURLWithPath: image.path)
        let destinationURL = targetFolder.appendingPathComponent(sourceURL.lastPathComponent)
        
        // 1. Physical Move
        if !FileManager.default.fileExists(atPath: targetFolder.path) {
            try FileManager.default.createDirectory(at: targetFolder, withIntermediateDirectories: true)
        }
        
        if sourceURL != destinationURL {
            try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
        }
        
        // 2. Update In-Memory Model
        image.path = destinationURL.path
        if type == .trash {
            image.isTrashed = true
        }
        
        // 3. Update Database
        let writer = DataCoreManager.shared.writer()
        try writer.updateImagePath(imageUUID: image.imageUUID, newPath: destinationURL.path)
        
        print("[SessionFolders] Moved \(sourceURL.lastPathComponent) to \(type)")
    }
    
    /// Reconstructed logic for changing a system folder (e.g. "Set as Capture Folder").
    public func setAsSystemFolder(url: URL, type: SessionFolderType, in session: SessionBase) throws {
        guard !session.isCatalog else {
            throw NSError(domain: "AppCoreShared", code: 28,
                          userInfo: [NSLocalizedDescriptionKey: "System folders are available only in sessions."])
        }
        let path = url.standardizedFileURL.path
        if resolvePath(for: type, in: session)?.standardizedFileURL.path == path { return }
        guard FileManager.default.fileExists(atPath: path) else {
            throw NSError(domain: "AppCoreShared", code: 28,
                          userInfo: [NSLocalizedDescriptionKey: "The selected folder does not exist."])
        }
        let newUUID = UUID().uuidString
        let existingID = try existingFolderCollectionRowID(at: path)
        let role: DCSystemFolderRole
        switch type {
        case .capture: role = .capture
        case .selects: role = .selects
        case .output: role = .output
        case .trash: role = .trash
        }
        let rowID = try DataCoreManager.shared.writer().setSystemFolder(
            role: role, path: path, existingCollectionRowID: existingID,
            newCollectionUUID: newUUID
        )
        if existingID == nil {
            let favorite = CollectionBase(uuid: newUUID, context: session.managedObjectContext)
            favorite.name = url.lastPathComponent
            favorite.folderPath = path
            favorite.databaseRowID = rowID
            favorite.collectionType = 0
            favorite.isComplete = true
            session.arrangedUserFavouriteCollections.append(favorite)
        }
        switch type {
        case .capture: session.captureFolder = path
        case .selects: session.selectsFolder = path
        case .output: session.outputFolder = path
        case .trash: session.trashFolder = path
        }
        
        session.isDirty = true
        print("[SessionFolders] \(type) folder set to: \(path)")
    }

    private func existingFolderCollectionRowID(at path: String) throws -> Int64? {
        let reader = DataCoreManager.shared.reader()
        let root = DataCoreManager.shared.documentURL?.deletingLastPathComponent()
        guard let root else { return nil }
        let locations = Dictionary(uniqueKeysWithValues: try reader.fetchPathLocationRows().compactMap {
            row -> (Int, String)? in
            guard let id = row["Z_PK"] as? Int,
                  let location = DatabaseImageLoader.resolveLocation(row, relativeTo: root) else { return nil }
            return (id, location.standardizedFileURL.path)
        })
        return try reader.fetchCollectionRows().first { row in
            guard [3, 4, 8, 36].contains(row["Z_ENT"] as? Int ?? -1),
                  let locationID = row["ZFOLDERLOCATION"] as? Int else { return false }
            return locations[locationID] == path
        }.flatMap { ($0["Z_PK"] as? Int).map(Int64.init) }
    }

    /// Adds a variant to a user album (GAP-402).
    public func addToAlbum(variant: VariantBase, album: CollectionBase) throws {
        let writer = DataCoreManager.shared.writer()
        let inserted = try writer.addVariantToCollection(
            variantUUID: variant.variantUUID, collectionUUID: album.uuid
        )
        if inserted {
            var hierarchy: [CollectionBase] = [album]
            var parent = album.parent
            while let current = parent {
                hierarchy.append(current)
                parent = current.parent
            }
            album.memberVariantUUIDs.insert(variant.variantUUID)
            if let databaseURL = DataCoreManager.shared.documentURL,
               let images = try? DatabaseImageLoader.loadImages(
                   reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
                   context: album.managedObjectContext
               ) {
                for collection in hierarchy {
                    collection.itemCount = images.filter {
                        !$0.isTrashed && CollectionGraphLoader.contains($0, in: collection)
                    }.count
                }
            } else {
                // The persistent link succeeded; retain a useful count if reloading fails.
                album.itemCount += 1
            }
        }
        print("[SessionFolders] Added variant \(variant.variantUUID) to album \(album.name ?? "")")
    }

    /// Physically move an image to a favorite folder.
    public func moveToFavorite(variant: VariantBase, favorite: CollectionBase) throws {
        guard let image = variant.image, let targetPath = favorite.folderPath else { return }
        let targetFolder = URL(fileURLWithPath: targetPath)
        
        let sourceURL = URL(fileURLWithPath: image.path)
        let destinationURL = targetFolder.appendingPathComponent(sourceURL.lastPathComponent)
        
        if sourceURL != destinationURL {
            try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
            
            // Update models
            image.path = destinationURL.path
            
            // Update database
            let writer = DataCoreManager.shared.writer()
            try writer.updateImagePath(imageUUID: image.imageUUID, newPath: destinationURL.path)
            
            print("[SessionFolders] Moved \(sourceURL.lastPathComponent) to favorite folder \(favorite.name ?? "")")
        }
    }
}
