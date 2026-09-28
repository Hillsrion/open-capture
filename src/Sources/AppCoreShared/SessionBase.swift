import Foundation
import DataCore

/// Reconstructed Base class for Session/Catalog entities in AppCoreShared.
/// Represents the primary database and project management container.
/// Based on version 16.5.9.7 metadata.
public class SessionBase: BaseObject {
    
    // MARK: - Properties (Core Identity)
    public let documentUUID: String
    public var name: String?
    public var documentType: Int16 // 0 for Session, 1 for Catalog
    
    public var isCatalog: Bool {
        return documentType == 1
    }
    
    // MARK: - Folders & Paths
    public var rootFolder: String? {
        didSet { notifyChange() }
    }
    public var captureFolder: String? {
        didSet { notifyChange() }
    }
    public var selectsFolder: String? {
        didSet { notifyChange() }
    }
    public var outputFolder: String? {
        didSet { notifyChange() }
    }
    public var trashFolder: String? {
        didSet { notifyChange() }
    }
    
    @available(*, deprecated, renamed: "outputFolder")
    public var processPath: String? {
        get { outputFolder }
        set { outputFolder = newValue }
    }
    
    public var importFolder: String?
    
    // MARK: - State & Metadata
    public var dateCreated: Date?
    public var dateModified: Date?
    public var lastBackupDate: Date?
    public var isDirty: Bool
    public var readOnly: Bool
    
    // MARK: - Automation & Settings
    public var selectedRecipeName: String?
    public var captureNamingTokenBasedFormat: String?
    
    // MARK: - Relationships
    public var arrangedFixedCollections: [CollectionBase] = []
    @Published public var arrangedUserAlbumCollections: [CollectionBase] = []
    @Published public var arrangedUserFavouriteCollections: [CollectionBase] = []
    @Published public var arrangedUserCachedFolderCollections: [String] = []
    
    // MARK: - Initialization
    public init(documentUUID: String, type: Int16, context: ObjectContext?) {
        self.documentUUID = documentUUID
        self.documentType = type
        self.isDirty = false
        self.readOnly = false
        super.init(managedObjectContext: context)
    }
    
    /// Reconstructed logic for hydrating a session from database info.
    public init(dictionary: [String: Any], context: ObjectContext?) {
        self.documentUUID = dictionary["ZDOCUMENTUUID"] as? String ?? UUID().uuidString
        self.documentType = (dictionary["ZDOCUMENTTYPE"] as? NSNumber).map { Int16(truncating: $0) } ?? 0
        self.captureFolder = dictionary["ZCAPTUREFOLDER"] as? String
        self.selectsFolder = dictionary["ZSELECTSFOLDER"] as? String
        self.outputFolder = dictionary["ZOUTPUTFOLDER"] as? String
        self.trashFolder = dictionary["ZTRASHFOLDER"] as? String
        self.isDirty = false
        self.readOnly = false
        super.init(managedObjectContext: context)
    }
    
    // MARK: - Collection Management
    
    public func addUserAlbum(name: String, isSmart: Bool = false) {
        let newAlbum = CollectionBase(uuid: UUID().uuidString, context: managedObjectContext)
        newAlbum.name = name
        newAlbum.isSmartAlbum = isSmart
        newAlbum.isVariantBased = true
        arrangedUserAlbumCollections.append(newAlbum)
        isDirty = true
    }
    
    public func removeUserAlbum(uuid: String) {
        arrangedUserAlbumCollections.removeAll(where: { $0.uuid == uuid })
        isDirty = true
    }
    
    public func addUserFavourite(path: String) {
        // Avoid duplicates
        if arrangedUserFavouriteCollections.contains(where: { $0.folderPath == path }) { return }
        
        let newFav = CollectionBase(uuid: UUID().uuidString, context: managedObjectContext)
        newFav.name = (path as NSString).lastPathComponent
        newFav.folderPath = path
        arrangedUserFavouriteCollections.append(newFav)
        isDirty = true
    }
    
    public func removeUserFavourite(uuid: String) {
        arrangedUserFavouriteCollections.removeAll(where: { $0.uuid == uuid })
        isDirty = true
    }

    // MARK: - Document Operations
    
    public func backup(to location: URL) {
        BackupManager.shared.performBackup(for: self, to: location) { result in
            if case .failure(let error) = result {
                print("[Session] Backup failed: \(error.localizedDescription)")
            }
        }
    }
    
    public func close() {
        // TODO(original parity): coordinate dirty-document confirmation and window
        // teardown before closing the shared DataCore connection.
        DataCoreManager.shared.closeDatabase()
    }
    
    public func synchronizeCollections(images: [ImageBase]) throws {
        guard let databaseURL = DataCoreManager.shared.documentURL else { return }
        let graph = try CollectionGraphLoader.load(
            reader: DataCoreManager.shared.reader(),
            databaseURL: databaseURL,
            context: managedObjectContext,
            images: images
        )
        arrangedUserAlbumCollections = graph.albums
        arrangedUserFavouriteCollections = graph.favorites
    }

    public func synchronizeCollections() {
        guard let databaseURL = DataCoreManager.shared.documentURL else { return }
        do {
            let images = try DatabaseImageLoader.loadImages(
                reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
                context: managedObjectContext
            )
            try synchronizeCollections(images: images)
        } catch {
            print("[Session] Collection synchronization failed: \(error.localizedDescription)")
        }
    }
}
