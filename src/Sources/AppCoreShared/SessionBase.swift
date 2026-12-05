import Foundation
import DataCore

/// Reconstructed Base class for Session/Catalog entities in AppCoreShared.
/// Represents the primary database and project management container.
/// Based on version 16.5.9.7 metadata.
public class SessionBase: BaseObject {
    
    // MARK: - Properties (Core Identity)
    /// The measured documentUUID (DocumentContentBase 0x7486c) /
    /// setDocumentUUID: (0x748b0) - the row attribute is SETTABLE
    /// (the m72 catalog awake re-stamps it).
    public var documentUUID: String
    public var name: String?
    public var documentType: Int16 // 0 for Session, 1 for Catalog
    
    public var isCatalog: Bool {
        return documentType == 1
    }
    
    /// The document's undo manager (PODocument.undoManager in the original).
    /// The deletion controllers register their inverse closures here.
    public let undoManager = CODocumentUndoManager()

    /// Measured closeAndMarkForVerification: MOCatalogFolderCollection
    /// loadChildren (0x11d358) calls it on the document when
    /// _checkCollectionPathLocations (0x11cf38) finds a child folder
    /// whose images have locations while the folder itself does not.
    /// The port records the demand; the re-verification lifecycle it
    /// drives belongs to the session-open surface.
    public private(set) var closeAndMarkForVerificationCalls = 0
    public func closeAndMarkForVerification() {
        closeAndMarkForVerificationCalls += 1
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
    @Published public var recentImportsCollection: CollectionBase?
    @Published public var arrangedUserCachedFolderCollections: [String] = []
    /// The measured documentContent's selectedCollection (MOCollection
    /// isSelectedCollection 0x11f2f4 compares against it; the catalog -
    /// a SessionBase - is the document-content surface in the port).
    public var selectedCollection: CollectionBase?

    /// The measured documentContent's captureCollection (the
    /// updateCloudSyncState: flag compares against it, 0x1222e4) -
    /// the session's capture collection stand-in.
    public var captureCollection: CollectionBase?

    /// The measured documentContent's processCollection (the
    /// updateCloudSyncState: flag compares against it, 0x12231c) -
    /// the session's process collection stand-in.
    public var processCollection: CollectionBase?

    /// The measured documentContent's arrangedSessionFolderCollections
    /// (the updateCloudSyncState: containment gate walks it,
    /// 0x122388) - the session-folder collections stand-in.
    @Published public var arrangedSessionFolderCollections: [CollectionBase] = []

    /// Measured -[MODocumentContent setSelectedCollection:]
    /// (0x140684): asserted on the main thread ("%s should be on the
    /// main thread." 0x5d3440, MODocumentContent.m:147); a NO-OP when
    /// the new collection is already the selected one; otherwise a KVO
    /// bracket on @"selectedCollection" (0x5dbb40) around the
    /// transition - the context takes the LOCK (0x43b98c) and the
    /// notifications/undo registration disable first ([context
    /// disableChangeNotifications] 0x448180 + [[self undoManager]
    /// disableUndoRegistration] 0x448220), the OLD collection receives
    /// willNoLongerBeSelectedCollection, the store lands through the
    /// super accessor (selref 0x661e40), the NEW collection receives
    /// didBecomeSelectedCollection, and the enable pair
    /// (enableUndoRegistration 0x448c80/enableChangeNotifications
    /// 0x448bc0) + the UNLOCK (0x43b998) come back before the
    /// didChange. The undo manager then registers the change
    /// (prepareWithInvocationTarget:self +
    /// setValueWithUndoKey:[old undoKey]
    /// andRegisterUndoForKey:@"selectedCollection"
    /// onObjectWithUndoKey:[self undoKey], 0x46bb60) under the
    /// localized action name (@"Collection Choice", 0x5e7c40, the
    /// mainBundle lookup value:"" -> [undoManager setActionName:]).
    /// The receiver flattening: the measured MODocumentContent to-one
    /// row (DocumentContentBase selectedCollection 0x77718) is this
    /// class's stored property; the context LOCK pair and the undo
    /// machinery are unported - the demands record.
    public internal(set) var selectedCollectionTransitionDemands = 0
    public internal(set) var selectedCollectionUndoRegistrationCalls = 0
    public internal(set) var selectedCollectionActionNames: [String] = []

    public func setSelectedCollection(_ collection: CollectionBase?) {
        if !Thread.isMainThread {
            assertionFailure("%s should be on the main thread. (MODocumentContent.m:147)")
        }
        guard selectedCollection !== collection else { return }
        willChangeValue(forKey: "selectedCollection")
        selectedCollectionTransitionDemands += 1
        (selectedCollection as? MOFolderCollection)?.willNoLongerBeSelectedCollection()
        selectedCollection = collection
        (collection as? MOFolderCollection)?.didBecomeSelectedCollection()
        selectedCollectionTransitionDemands += 1
        didChangeValue(forKey: "selectedCollection")
        selectedCollectionUndoRegistrationCalls += 1
        selectedCollectionActionNames.append("Collection Choice")
    }
    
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
    
    @discardableResult
    public func addUserCollection(name: String, type: Int, parent: CollectionBase? = nil) throws -> CollectionBase {
        if parent != nil && parent?.databaseRowID == nil {
            throw NSError(domain: "AppCoreShared", code: 26,
                          userInfo: [NSLocalizedDescriptionKey: "Parent collection is not saved in the document."])
        }
        let uuid = UUID().uuidString
        let collection: CollectionBase
        if type == 2 {
            let smart = SmartAlbum(uuid: uuid, context: managedObjectContext)
            smart.predicate = COFilterPredicate()
            smart.smartCriteriaXML = ""
            collection = smart
        } else {
            collection = CollectionBase(uuid: uuid, context: managedObjectContext)
        }
        let entity: Int
        switch type {
        case 2: entity = 5 // SmartCollection
        case 3: entity = 7 // ProjectCollection
        case 4: entity = 1 // Collection container
        default: entity = 2 // AlbumCollection
        }
        let rowID = try DataCoreManager.shared.writer().createUserCollection(
            uuid: uuid, name: name, entity: entity,
            parentRowID: parent?.databaseRowID, criteriaXML: collection.smartCriteriaXML
        )
        collection.name = name
        collection.collectionType = type
        collection.databaseRowID = rowID
        collection.isVariantBased = type == 1 || type == 2
        collection.isComplete = true
        if let parent {
            collection.parent = parent
            parent.children.append(collection)
        } else {
            arrangedUserAlbumCollections.append(collection)
        }
        isDirty = true
        return collection
    }

    @discardableResult
    public func addUserAlbum(name: String, isSmart: Bool = false) throws -> CollectionBase {
        try addUserCollection(name: name, type: isSmart ? 2 : 1)
    }

    public func sortUserCollectionsByName(in collection: CollectionBase? = nil) throws {
        guard !readOnly else {
            throw NSError(domain: "AppCoreShared", code: 33, userInfo: [
                NSLocalizedDescriptionKey: "This document is read-only."
            ])
        }
        if isCatalog, let collection, findUserCollection(uuid: collection.uuid) !== collection {
            throw NSError(domain: "AppCoreShared", code: 33, userInfo: [
                NSLocalizedDescriptionKey: "The selected collection does not belong to this document."
            ])
        }
        let writer = DataCoreManager.shared.writer()
        do {
            try writer.requireIndependentTransaction()
        } catch let error as NSError where error.domain == "DataCore" && error.code == 29 {
            throw NSError(domain: "AppCoreShared", code: 33, userInfo: [
                NSLocalizedDescriptionKey: "Finish the current database transaction before sorting collections.",
                NSUnderlyingErrorKey: error
            ])
        }
        let orders = try writer.sortUserCollectionsByName(parentUUID: isCatalog ? collection?.uuid : nil)
        guard !orders.isEmpty else { return }
        let ranks = Dictionary(uniqueKeysWithValues: orders.values.flatMap { ids in
            ids.enumerated().map { ($0.element, $0.offset) }
        })
        func reorder(_ collections: [CollectionBase]) -> [CollectionBase] {
            let sorted = collections.sorted {
                ranks[$0.databaseRowID ?? -1, default: Int.max] < ranks[$1.databaseRowID ?? -1, default: Int.max]
            }
            for child in sorted {
                let descendants = reorder(child.children)
                if child.databaseRowID.map({ orders[$0] != nil }) == true { child.children = descendants }
            }
            return sorted
        }
        // Measured: MOSession.addPathsToUserCollections:atIndex:withSettings:withParent:
        // entityName: (0x15864) takes document.undoManager and runs the whole
        // collection mutation inside disableUndoRegistration/enableUndoRegistration
        // (0x1587c/0x15bcc) - collection-index changes are deliberately kept OUT of
        // the document's undo history. The sort reproduces that window, so the
        // reordered tree and rows register no undo here either.
        undoManager.disableUndoRegistration()
        arrangedUserAlbumCollections = reorder(arrangedUserAlbumCollections)
        arrangedUserFavouriteCollections = reorder(arrangedUserFavouriteCollections)
        undoManager.enableUndoRegistration()
        isDirty = true
    }
    
    public func removeUserAlbum(uuid: String) throws {
        guard let collection = findUserCollection(uuid: uuid) else { return }
        try DataCoreManager.shared.writer().deleteUserCollection(uuid: uuid)
        if let parent = collection.parent {
            parent.children.removeAll { $0.uuid == uuid }
        } else {
            arrangedUserAlbumCollections.removeAll { $0.uuid == uuid }
        }
        isDirty = true
    }

    private func findUserCollection(uuid: String) -> CollectionBase? {
        func search(_ collections: [CollectionBase]) -> CollectionBase? {
            for collection in collections {
                if collection.uuid == uuid { return collection }
                if let child = search(collection.children) { return child }
            }
            return nil
        }
        return search(arrangedUserAlbumCollections)
    }
    
    public func addUserFavourite(path: String) throws {
        let normalizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        if arrangedUserFavouriteCollections.contains(where: { $0.folderPath == normalizedPath }) { return }
        let uuid = UUID().uuidString
        let name = (normalizedPath as NSString).lastPathComponent
        let rowID = try DataCoreManager.shared.writer().createFolderFavorite(
            uuid: uuid, name: name, path: normalizedPath
        )
        let newFav = CollectionBase(uuid: uuid, context: managedObjectContext)
        newFav.name = name
        newFav.folderPath = normalizedPath
        newFav.collectionType = 0
        newFav.databaseRowID = rowID
        arrangedUserFavouriteCollections.append(newFav)
        isDirty = true
    }
    
    public func removeUserFavourite(uuid: String) throws {
        guard arrangedUserFavouriteCollections.contains(where: { $0.uuid == uuid }) else { return }
        try DataCoreManager.shared.writer().deleteUserCollection(uuid: uuid)
        // The ZPATHLOCATION reclaim is BLOCKED on measurement: the native's
        // location-row lifetime lives in the compiled Core Data model (the .mom
        // cascade rules, not statically recoverable), and MOSession's surface
        // (addPathsToFavorites:/addPathsToCachedFolders: at 0x15f64+) exposes no
        // reclaim path. Deleting favorite rows here leaves location rows alone,
        // which is also the safe behavior for references that survive.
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
        // The confirmation dialog and the window teardown belong to the command
        // layer (Main's document-window controller; its Swift symbols are stripped,
        // so the exact flow is not statically measurable). The engine-level law is
        // what runs here: closing the document tears down its DataCore connection.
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
        recentImportsCollection = graph.recentImports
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
