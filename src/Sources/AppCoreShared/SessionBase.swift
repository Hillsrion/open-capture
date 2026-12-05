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

    // MARK: - The session awake pair (milestone 73: 0x147b8..0x14858)

    /// Measured -[MOSession awakeFromInsert] (0x147b8): the nil/nil
    /// tail-jump to awakeFromInsertWithDocumentUUID:
    /// rootCollectionUUID:.
    public func awakeFromInsert() {
        awakeFromInsertWithDocumentUUID(nil, rootCollectionUUID: nil)
    }

    /// Measured -[MOSession awakeFromInsertWithDocumentUUID:
    /// rootCollectionUUID:] (0x1480c): the SUPER call (the
    /// MODocumentContent row build 0x13fd40 - the arguments are
    /// FORWARDED unchanged, so a given uuid re-stamps and a nil one
    /// generates; the port renders the row build at init, the awake
    /// re-render re-stamps) then [self setDocumentType:0] (0x463920 -
    /// the SESSION type; no setupFolders tail, unlike the catalog).
    public func awakeFromInsertWithDocumentUUID(
        _ documentUUID: String?, rootCollectionUUID: String?
    ) {
        self.documentUUID = documentUUID ?? UUID().uuidString
        documentType = 0
    }

    /// Measured -[MOSession foldersIncludeSubfolderContents]
    /// (0x149fc): mov w0, #0; ret - the session unconditionally
    /// answers NO, overriding the base document-content alias (the
    /// getter only; the base setter 0x140254 stays inherited). The
    /// catalog subclass restores the base alias law through its
    /// override (MOCatalogFolderHierarchy).
    public var foldersIncludeSubfolderContents: Bool { false }

    /// Measured +[MOSession findCollectionWithPath:collections:]
    /// (0x14864): the walk over `collections` answering the FIRST
    /// collection whose folderPath OR absolutePath
    /// isEqualToPathComponent: the given path (the folderPath match
    /// short-circuits the absolutePath compare); nil when none
    /// matches. A nil path never matches (the msgSend-to-nil law);
    /// the absolutePath surface falls back to the folderPath when
    /// the element is not a catalog folder collection.
    public static func findCollectionWithPath(
        _ path: String?, collections: [CollectionBase]
    ) -> CollectionBase? {
        guard let path else { return nil }
        for collection in collections {
            if collection.folderPath?.isEqualToPathComponent(path) == true {
                return collection
            }
            let absolutePath =
                (collection as? MOCatalogFolderCollection)?.absolutePath
                ?? collection.folderPath
            if absolutePath?.isEqualToPathComponent(path) == true {
                return collection
            }
        }
        return nil
    }

    // MARK: - The session import options/destinations family
    // (milestone 73: 0x16104..0x1698c - the SESSION'S defaults-backed
    // overrides, the _SESSION key family at the globals
    // 0x5bac40..0x5bac98)

    private static let importCollectionOptionsKey = "IMPORT_COLLECTION_OPTIONS_SESSION"
    private static let importDestinationBackupTypeKey =
        "IMPORT_DESTINATION_BACKUP_TYPE_SESSION"
    private static let importDestinationFolderTypeKey =
        "IMPORT_DESTINATION_FOLDER_TYPE_SESSION"
    private static let importDestinationBackupCustomPathKey =
        "IMPORT_DESTINATION_BACKUP_CUSTOM_PATH_SESSION"
    private static let importDestinationCapturePathKey =
        "IMPORT_DESTINATION_CAPTURE_PATH_SESSION"
    private static let importDestinationCustomPathKey =
        "IMPORT_DESTINATION_CUSTOM_PATH_SESSION"
    private static let importDestinationSessionPathKey =
        "IMPORT_DESTINATION_SESSION_PATH_SESSION"
    private static let importDestinationSubfolderTokensKey =
        "IMPORT_DESTINATION_SUBFOLDER_TOKENS_SESSION"

    /// Measured -[MOSession importCollectionOptions] (0x16104):
    /// [[[NSUserDefaults standardUserDefaults] objectForKey:KEY]
    /// shortValue] - a nil object answers 0.
    public var importCollectionOptions: Int {
        Int((UserDefaults.standard.object(
            forKey: Self.importCollectionOptionsKey) as? NSNumber)?.int16Value ?? 0)
    }

    /// Measured importCollectionOptionsAsNSNumber (0x16174): the
    /// RAW defaults object (nil when unset).
    public var importCollectionOptionsAsNSNumber: NSNumber? {
        UserDefaults.standard.object(
            forKey: Self.importCollectionOptionsKey) as? NSNumber
    }

    /// Measured setImportCollectionOptions: (0x161cc): the KVO
    /// bracket on @"importCollectionOptions" (0x5d3860) around
    /// [defaults setValue:[NSNumber numberWithShort:value]
    /// forKey:KEY].
    public func setImportCollectionOptions(_ value: Int) {
        willChangeValue(forKey: "importCollectionOptions")
        UserDefaults.standard.set(
            NSNumber(value: Int16(truncatingIfNeeded: value)),
            forKey: Self.importCollectionOptionsKey)
        didChangeValue(forKey: "importCollectionOptions")
    }

    /// Measured setImportCollectionOptionsAsNSNumber: (0x16268):
    /// [value shortValue] forwards to the int setter.
    public func setImportCollectionOptionsAsNSNumber(_ value: NSNumber?) {
        setImportCollectionOptions(Int(value?.int16Value ?? 0))
    }

    /// Measured importDestinationBackupType (0x16294): the
    /// shortValue of the defaults object.
    public var importDestinationBackupType: Int {
        Int((UserDefaults.standard.object(
            forKey: Self.importDestinationBackupTypeKey) as? NSNumber)?.int16Value ?? 0)
    }

    public var importDestinationBackupTypeAsNSNumber: NSNumber? {
        UserDefaults.standard.object(
            forKey: Self.importDestinationBackupTypeKey) as? NSNumber
    }

    public func setImportDestinationBackupType(_ value: Int) {
        willChangeValue(forKey: "importDestinationBackupType")
        UserDefaults.standard.set(
            NSNumber(value: Int16(truncatingIfNeeded: value)),
            forKey: Self.importDestinationBackupTypeKey)
        didChangeValue(forKey: "importDestinationBackupType")
    }

    public func setImportDestinationBackupTypeAsNSNumber(_ value: NSNumber?) {
        setImportDestinationBackupType(Int(value?.int16Value ?? 0))
    }

    /// Measured importDestinationFolderType (0x16424): the
    /// shortValue of the defaults object.
    public var importDestinationFolderType: Int {
        Int((UserDefaults.standard.object(
            forKey: Self.importDestinationFolderTypeKey) as? NSNumber)?.int16Value ?? 0)
    }

    public var importDestinationFolderTypeAsNSNumber: NSNumber? {
        UserDefaults.standard.object(
            forKey: Self.importDestinationFolderTypeKey) as? NSNumber
    }

    public func setImportDestinationFolderType(_ value: Int) {
        willChangeValue(forKey: "importDestinationFolderType")
        UserDefaults.standard.set(
            NSNumber(value: Int16(truncatingIfNeeded: value)),
            forKey: Self.importDestinationFolderTypeKey)
        didChangeValue(forKey: "importDestinationFolderType")
    }

    public func setImportDestinationFolderTypeAsNSNumber(_ value: NSNumber?) {
        setImportDestinationFolderType(Int(value?.int16Value ?? 0))
    }

    /// Measured importDestinationBackupCustomPath (0x165b4): the
    /// [defaults stringForKey:] read.
    public var importDestinationBackupCustomPath: String? {
        UserDefaults.standard.string(
            forKey: Self.importDestinationBackupCustomPathKey)
    }

    /// Measured setImportDestinationBackupCustomPath: (0x1660c):
    /// the KVO bracket on @"importDestinationBackupCustomPath"
    /// (0x5d38c0) around [defaults setObject:value forKey:KEY] - a
    /// nil object REMOVES the entry.
    public func setImportDestinationBackupCustomPath(_ value: String?) {
        willChangeValue(forKey: "importDestinationBackupCustomPath")
        if let value {
            UserDefaults.standard.set(
                value, forKey: Self.importDestinationBackupCustomPathKey)
        } else {
            UserDefaults.standard.removeObject(
                forKey: Self.importDestinationBackupCustomPathKey)
        }
        didChangeValue(forKey: "importDestinationBackupCustomPath")
    }

    /// Measured importDestinationCapturePath (0x16694) / the
    /// setter (0x166ec): the stringForKey: read + the KVO bracket
    /// around the setObject: store (0x5d38e0).
    public var importDestinationCapturePath: String? {
        UserDefaults.standard.string(forKey: Self.importDestinationCapturePathKey)
    }

    public func setImportDestinationCapturePath(_ value: String?) {
        willChangeValue(forKey: "importDestinationCapturePath")
        if let value {
            UserDefaults.standard.set(
                value, forKey: Self.importDestinationCapturePathKey)
        } else {
            UserDefaults.standard.removeObject(
                forKey: Self.importDestinationCapturePathKey)
        }
        didChangeValue(forKey: "importDestinationCapturePath")
    }

    /// Measured importDestinationCustomPath (0x16774) / the
    /// setter (0x167cc): the same string pair (0x5d3900).
    public var importDestinationCustomPath: String? {
        UserDefaults.standard.string(forKey: Self.importDestinationCustomPathKey)
    }

    public func setImportDestinationCustomPath(_ value: String?) {
        willChangeValue(forKey: "importDestinationCustomPath")
        if let value {
            UserDefaults.standard.set(
                value, forKey: Self.importDestinationCustomPathKey)
        } else {
            UserDefaults.standard.removeObject(
                forKey: Self.importDestinationCustomPathKey)
        }
        didChangeValue(forKey: "importDestinationCustomPath")
    }

    /// Measured importDestinationSessionPath (0x16854) / the
    /// setter (0x168ac): the same string pair (0x5d3920).
    public var importDestinationSessionPath: String? {
        UserDefaults.standard.string(forKey: Self.importDestinationSessionPathKey)
    }

    public func setImportDestinationSessionPath(_ value: String?) {
        willChangeValue(forKey: "importDestinationSessionPath")
        if let value {
            UserDefaults.standard.set(
                value, forKey: Self.importDestinationSessionPathKey)
        } else {
            UserDefaults.standard.removeObject(
                forKey: Self.importDestinationSessionPathKey)
        }
        didChangeValue(forKey: "importDestinationSessionPath")
    }

    /// Measured -[MOSession importDestinationSubfolderTokens]
    /// (0x16934): the PLAIN [defaults arrayForKey:KEY] read - the
    /// session has NO folder-type 3/4 branch and NO empty-array
    /// constant, unlike the catalog override (0x1f0d2c).
    public var importDestinationSubfolderTokens: [String]? {
        UserDefaults.standard.stringArray(
            forKey: Self.importDestinationSubfolderTokensKey)
    }

    /// Measured setImportDestinationSubfolderTokens: (0x1698c):
    /// the KVO bracket on @"importDestinationSubfolderTokens"
    /// (0x5d3940) around [defaults setObject:tokens forKey:KEY] -
    /// NO skip branch.
    public func setImportDestinationSubfolderTokens(_ tokens: [String]?) {
        willChangeValue(forKey: "importDestinationSubfolderTokens")
        if let tokens {
            UserDefaults.standard.set(
                tokens, forKey: Self.importDestinationSubfolderTokensKey)
        } else {
            UserDefaults.standard.removeObject(
                forKey: Self.importDestinationSubfolderTokensKey)
        }
        didChangeValue(forKey: "importDestinationSubfolderTokens")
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
