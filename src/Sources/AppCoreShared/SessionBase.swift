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
    /// The measured MODocumentContent's moveToCollection - the
    /// arrangedFixedCollections valueForKey: key (0x5d3780), the
    /// Selects folder's collection row.
    public var moveToCollection: CollectionBase?

    /// The measured MODocumentContent's trashCollection - the
    /// arrangedFixedCollections valueForKey: key (0x5d37c0).
    public var trashCollection: CollectionBase?

    /// The session's root collection - the measured [self
    /// rootCollection] row the whole MOSession arranged family
    /// walks (the MODocumentContent row build 0x13fd40 inserts it
    /// with the @"root" name; the port's flattened session renders
    /// the row at the insert wake - MOCatalog subclasses keep their
    /// own typed rootCollection row, the measured NAME is taken
    /// there, so the session tree lives under this one).
    public var sessionRootCollection: MOCollection?

    /// Measured -[MOSession arrangedFixedCollections] (0x14a04):
    /// a fresh array (capacity 4) of the four valueForKey: keys -
    /// captureCollection (0x5d3760), moveToCollection (0x5d3780),
    /// processCollection (0x5d37a0), trashCollection (0x5d37c0) -
    /// each non-nil one appended in that order, the nil entries
    /// skipped.
    public var arrangedFixedCollections: [CollectionBase] {
        [captureCollection, moveToCollection, processCollection,
         trashCollection].compactMap { $0 }
    }

    /// Measured -[MOSession arrangedUserFavouriteCollections]
    /// (0x14bc8): [[self rootCollection]
    /// childrenOfClass:MOFolderCollection] - the EXACT-class
    /// children (the measured 0x12a8d0 isMemberOfClass filter).
    public var arrangedUserFavouriteCollections: [CollectionBase] {
        sessionRootCollection?.childrenOfClass(MOFolderCollection.self) ?? []
    }

    /// Measured -[MOSession arrangedUserAlbumCollections] (0x14c9c):
    /// [[self rootCollection] childrenOfClass:MOAlbumCollection]
    /// (mutableCopy) then addObjectsFromArray: the
    /// childrenOfClass:MOSmartCollection - albums and smart albums
    /// concatenated in that order.
    public var arrangedUserAlbumCollections: [CollectionBase] {
        (sessionRootCollection?.childrenOfClass(MOAlbumCollection.self) ?? [])
            + (sessionRootCollection?.childrenOfClass(MOSmartCollection.self) ?? [])
    }

    /// Root entries shown by the library, including the project and group containers
    /// that own nested albums. The tree order is also the persisted display order.
    public var libraryUserCollections: [CollectionBase] {
        (sessionRootCollection?.children ?? []).filter {
            !($0 is MOFolderCollection) && (1...4).contains($0.collectionType)
        }
    }

    public var recentImportsCollection: CollectionBase?

    /// Measured -[MOSession arrangedUserCachedFolderCollections]
    /// (0x14d64): [[self rootCollection]
    /// childrenOfClass:MOTempFolderCollection] - the EXACT-class
    /// cached folder rows (the port's earlier stand-in kept raw
    /// path strings; the measured surface answers collections).
    public var arrangedUserCachedFolderCollections: [CollectionBase] {
        sessionRootCollection?.childrenOfClass(MOTempFolderCollection.self) ?? []
    }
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

    /// Measured -[MOSession arrangedSessionFolderCollections]
    /// (0x14dbc): [self
    /// arrangedRecursiveSessionCollectionsOfParent:[self
    /// rootCollection]] - the recursive walk (the
    /// updateCloudSyncState: containment gate 0x122388 walks it).
    public var arrangedSessionFolderCollections: [CollectionBase] {
        guard let root = sessionRootCollection else { return [] }
        return arrangedRecursiveSessionCollectionsOfParent(root)
    }

    /// Measured -[MOSession sortedArrangedSessionFolderCollections]
    /// (0x14e0c): [self
    /// sortedArrangedRecursiveSessionCollectionsOfParent:[self
    /// rootCollection]].
    public var sortedArrangedSessionFolderCollections: [CollectionBase] {
        guard let root = sessionRootCollection else { return [] }
        return sortedArrangedRecursiveSessionCollectionsOfParent(root)
    }

    /// Measured -[MOSession arrangedUserCollections] (0x160c0):
    /// [[self rootCollection] children] - the root's RAW children.
    public var arrangedUserCollections: [CollectionBase] {
        sessionRootCollection?.children ?? []
    }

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
    /// MODocumentContent row build 0x13fd40 - the ROOT COLLECTION
    /// INSERT with the @"root" name + the date stamps + the
    /// arguments FORWARDED unchanged, so a given uuid re-stamps and
    /// a nil one generates) then [self setDocumentType:0] (0x463920 -
    /// the SESSION type; no setupFolders tail, unlike the catalog).
    /// The port renders the row build here (a constructed session
    /// carries no tree until the insert wake; the root stays across
    /// re-wakes like the catalog's constructed row).
    public func awakeFromInsertWithDocumentUUID(
        _ documentUUID: String?, rootCollectionUUID: String?
    ) {
        self.documentUUID = documentUUID ?? UUID().uuidString
        documentType = 0
        if sessionRootCollection == nil {
            let root = MOCollection(
                uuid: rootCollectionUUID ?? UUID().uuidString,
                context: managedObjectContext)
            root.name = "root"
            sessionRootCollection = root
        }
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

    /// The root-row invariant: a live document always carries the
    /// root collection (the MODocumentContent row build 0x13fd40
    /// inserts it) - the port's writers build it on first touch the
    /// way the awake does.
    @discardableResult
    public func ensureSessionRoot() -> MOCollection {
        if let sessionRootCollection { return sessionRootCollection }
        let root = MOCollection(uuid: UUID().uuidString, context: managedObjectContext)
        root.name = "root"
        sessionRootCollection = root
        return root
    }

    // MARK: - The session tree family (milestone 74:
    // 0x14b18..0x16100 - the arranged walks, the sort and the finds)

    /// Measured -[MOSession
    /// arrangedRecursiveSessionCollectionsOfParent:] (0x14e5c): a
    /// fresh mutable array; the PARENT itself is added when it is
    /// a MOSessionFolderCollection (the isKindOfClass: gate), then
    /// every child that is one gets its own recursive walk
    /// appended (the child lands through that walk's parent-add);
    /// children of other classes are skipped entirely.
    public func arrangedRecursiveSessionCollectionsOfParent(
        _ parent: CollectionBase
    ) -> [CollectionBase] {
        var result: [CollectionBase] = []
        if parent.isKind(of: MOSessionFolderCollection.self) {
            result.append(parent)
        }
        for child in parent.children
        where child.isKind(of: MOSessionFolderCollection.self) {
            result.append(
                contentsOf: arrangedRecursiveSessionCollectionsOfParent(child))
        }
        return result
    }

    /// Measured -[MOSession
    /// sortedArrangedRecursiveSessionCollectionsOfParent:] (0x14ff4):
    /// [self sortSessionCollectionsByRelativePath:[self
    /// arrangedRecursiveSessionCollectionsOfParent:parent]].
    public func sortedArrangedRecursiveSessionCollectionsOfParent(
        _ parent: CollectionBase
    ) -> [CollectionBase] {
        sortSessionCollectionsByRelativePath(
            arrangedRecursiveSessionCollectionsOfParent(parent))
    }

    /// Measured -[MOSession
    /// arrangedSessionCollectionsOfParent:] (0x15044): the fresh
    /// array of the parent's DIRECT MOSessionFolderCollection
    /// children - no parent-add, no recursion.
    public func arrangedSessionCollectionsOfParent(
        _ parent: CollectionBase
    ) -> [CollectionBase] {
        parent.children.filter {
            $0.isKind(of: MOSessionFolderCollection.self)
        }
    }

    /// Measured -[MOSession
    /// sortedArrangedSessionCollectionsOfParent:] (0x15194): the
    /// sort over the non-recursive walk.
    public func sortedArrangedSessionCollectionsOfParent(
        _ parent: CollectionBase
    ) -> [CollectionBase] {
        sortSessionCollectionsByRelativePath(
            arrangedSessionCollectionsOfParent(parent))
    }

    /// Measured -[MOSession
    /// sortSessionCollectionsByRelativePath:] (0x151e4):
    /// sortedArrayUsingComparator: with the block 0x151f4 - the
    /// getRelativePath of both, nil paths LAST (a nil vs non-nil
    /// answers +1, non-nil vs nil -1, both nil 0 - the csinv at
    /// 0x15258), otherwise the pathComponents walked index-by-index
    /// over the shorter count with localizedStandardCompare: (the
    /// Finder-like numeric compare), the first non-zero result
    /// answering; all common components equal - the shorter path
    /// first (the count tail). The port reads the folderPath as the
    /// relative-path surface (the measured getRelativePath 0x44c4a0
    /// is not yet ported; the flattening note).
    public func sortSessionCollectionsByRelativePath(
        _ collections: [CollectionBase]
    ) -> [CollectionBase] {
        collections.sorted { first, second in
            let firstPath = first.folderPath
            let secondPath = second.folderPath
            guard let firstPath, let secondPath else {
                if firstPath == nil && secondPath == nil { return false }
                // nil sorts LAST: a nil second moves down (first
                // stays before it), a nil first moves after.
                return secondPath == nil
            }
            let firstComponents =
                (firstPath as NSString).pathComponents
            let secondComponents =
                (secondPath as NSString).pathComponents
            let common = min(firstComponents.count, secondComponents.count)
            for index in 0..<common {
                let order = firstComponents[index].localizedStandardCompare(
                    secondComponents[index])
                if order != .orderedSame {
                    return order == .orderedAscending
                }
            }
            return firstComponents.count < secondComponents.count
        }
    }

    /// Measured -[MOSession fixedCollectionWithPath:] (0x14b18):
    /// the class-method find over arrangedFixedCollections.
    public func fixedCollectionWithPath(_ path: String?) -> CollectionBase? {
        Self.findCollectionWithPath(
            path, collections: arrangedFixedCollections)
    }

    /// Measured -[MOSession isFixedCollectionPath:] (0x14b94):
    /// the found collection is non-nil.
    public func isFixedCollectionPath(_ path: String?) -> Bool {
        fixedCollectionWithPath(path) != nil
    }

    /// Measured -[MOSession favouriteCollectionWithPath:] (0x14c20):
    /// the class-method find over arrangedUserFavouriteCollections.
    public func favouriteCollectionWithPath(
        _ path: String?
    ) -> CollectionBase? {
        Self.findCollectionWithPath(
            path, collections: arrangedUserFavouriteCollections)
    }

    /// Measured -[MOSession sessionFolderCollectionWithPath:]
    /// (0x153b4): the class-method find over
    /// arrangedSessionFolderCollections.
    public func sessionFolderCollectionWithPath(
        _ path: String?
    ) -> CollectionBase? {
        Self.findCollectionWithPath(
            path, collections: arrangedSessionFolderCollections)
    }

    /// Measured -[MOSession isSessionFolderCollectionPath:]
    /// (0x15430): the found collection is non-nil.
    public func isSessionFolderCollectionPath(_ path: String?) -> Bool {
        sessionFolderCollectionWithPath(path) != nil
    }

    /// Measured -[MOSession
    /// sessionFolderCollectionWithPath:withParent:] (0x15464): the
    /// DIRECT MOSessionFolderCollection children of the given
    /// parent, then the class-method find over that fresh array.
    public func sessionFolderCollectionWithPath(
        _ path: String?, withParent parent: CollectionBase
    ) -> CollectionBase? {
        Self.findCollectionWithPath(
            path, collections: arrangedSessionCollectionsOfParent(parent))
    }

    /// Measured -[MOSession
    /// isSessionFolderCollectionPath:withParent:] (0x155f4).
    public func isSessionFolderCollectionPath(
        _ path: String?, withParent parent: CollectionBase
    ) -> Bool {
        sessionFolderCollectionWithPath(path, withParent: parent) != nil
    }

    /// Measured -[MOSession cachedCollectionWithPath:] (0x15f20):
    /// the INLINE find walk over arrangedUserCachedFolderCollections
    /// (the folderPath then absolutePath
    /// isEqualToPathComponent: compare - the same law as the class
    /// method, no call).
    public func cachedCollectionWithPath(_ path: String?) -> CollectionBase? {
        Self.findCollectionWithPath(
            path, collections: arrangedUserCachedFolderCollections)
    }

    /// Measured -[MOSession indexOfUserCollectionWithClass:atPos:]
    /// (0x15628): the walk over arrangedUserCollections counting
    /// the [collection isMemberOfClass:cls] EXACT matches; the
    /// (atPos+1)-th match's index answers; never reached - the
    /// count (the append position); an empty list answers 0.
    public func indexOfUserCollectionWithClass(
        _ cls: AnyClass, atPos: Int
    ) -> Int {
        let userCollections = arrangedUserCollections
        guard !userCollections.isEmpty else { return 0 }
        var matches = -1
        for (index, collection) in userCollections.enumerated() {
            if collection.isMember(of: cls) {
                matches += 1
                if matches >= atPos {
                    return index
                }
            }
        }
        return userCollections.count
    }

    /// Measured -[MOSession indexOfUserFavouriteCollectionAtPos:]
    /// (0x156e4): the tail-jump with the MOFolderCollection class.
    public func indexOfUserFavouriteCollectionAtPos(_ pos: Int) -> Int {
        indexOfUserCollectionWithClass(MOFolderCollection.self, atPos: pos)
    }

    /// Measured -[MOSession indexOfUserAlbumCollectionAtPos:]
    /// (0x1571c): the tail-jump with the MOAlbumCollection class.
    public func indexOfUserAlbumCollectionAtPos(_ pos: Int) -> Int {
        indexOfUserCollectionWithClass(MOAlbumCollection.self, atPos: pos)
    }

    /// Measured -[MOSession isFavorite:] (0x15754): the class-method
    /// find over arrangedUserFavouriteCollections is non-nil.
    public func isFavorite(_ path: String?) -> Bool {
        favouriteCollectionWithPath(path) != nil
    }

    // MARK: - The addPaths family (milestone 75: 0x157e0..0x15f20)

    /// The creation stand-in of the measured
    /// [context insertNewObjectForEntityNamed:] (0x451540): the CD
    /// insert machinery is unported - the injectable closure answers
    /// the row (the default builds the measured class by entity
    /// name, the tests can pose it).
    public static var insertCollectionForEntityNamed:
        (String, ObjectContext?) -> MOCollection? = { entityName, context in
            switch entityName {
            case MOFolderCollection.entityName:
                return MOFolderCollection(
                    uuid: UUID().uuidString, context: context)
            case MOSessionFolderCollection.entityName:
                return MOSessionFolderCollection(
                    uuid: UUID().uuidString, context: context)
            case MOTempFolderCollection.entityName:
                return MOTempFolderCollection(
                    uuid: UUID().uuidString, context: context)
            default:
                return nil
            }
        }

    /// Measured -[MOSession
    /// addPathsToUserCollections:atIndex:withSettings:withParent:
    /// entityName:] (0x157e0): the engine behind the whole addPaths
    /// family. An EMPTY paths list answers nil BEFORE the undo
    /// window opens. The window:
    /// [[self undoManager] disableUndoRegistration] (0x1587c) runs
    /// the whole mutation. The FILTER loop collects the paths that
    /// [path isDirectoryPath] (the NSString(PathProperties)
    /// fileExists+isDir law) AND pass the dedup gates - the
    /// @"FolderCollection" entity skips the paths
    /// [self isFavorite:], the @"SessionFolderCollection" entity
    /// skips the [self isSessionFolderCollectionPath:] ones (the
    /// constants 0x5d37e0/0x5d3800). Nothing collected - the
    /// window closes and nil answers. The INSERT loop walks the
    /// collected paths: [context
    /// insertNewObjectForEntityNamed:entityName] (the stand-in
    /// factory), [new setValue:path forKey:@"folderPath"]
    /// (0x5d3820), the non-nil settings dictionary applies
    /// setValuesForKeysWithDictionary:, then the position law - a
    /// NEGATIVE index (the bit-63 marker) APPENDS to [parent
    /// children], otherwise [self
    /// indexOfUserFavouriteCollectionAtPos:position] computes the
    /// insert index and the position advances per inserted row;
    /// [new syncWithFSContents] (0x46f520) finishes each row. The
    /// created rows collect into the answer array; the exception
    /// path (the ObjC @try region) DELETES every created row
    /// through [context deleteObject:] before re-raising - the
    /// port's non-throwing sync surface renders the law as the
    /// documented flattening. enableUndoRegistration (0x15bcc)
    /// closes the window; the created array answers, nil when
    /// nothing was created.
    @discardableResult
    public func addPathsToUserCollections(
        _ paths: [String], at index: Int,
        withSettings settings: [String: Any?]?,
        withParent parent: CollectionBase,
        entityName: String
    ) -> [CollectionBase]? {
        guard !paths.isEmpty else { return nil }
        undoManager.disableUndoRegistration()
        defer { undoManager.enableUndoRegistration() }
        var directories: [String] = []
        for path in paths {
            guard path.isDirectoryPath else { continue }
            if entityName == MOFolderCollection.entityName,
               isFavorite(path) {
                continue
            }
            if entityName == MOSessionFolderCollection.entityName,
               isSessionFolderCollectionPath(path) {
                continue
            }
            directories.append(path)
        }
        guard !directories.isEmpty else { return nil }
        var created: [CollectionBase] = []
        var position = index
        for path in directories {
            guard let new = Self.insertCollectionForEntityNamed(
                entityName, managedObjectContext)
            else { continue }
            new.folderPath = path
            if let settings {
                // The setValuesForKeysWithDictionary: surface - the
                // port applies the known keys (the CD-attribute KVC
                // dictionary is the unported half).
                if let name = settings["name"] as? String { new.name = name }
            }
            if position < 0 {
                parent.children.append(new)
            } else {
                let insertIndex = indexOfUserFavouriteCollectionAtPos(position)
                guard insertIndex >= 0, insertIndex <= parent.children.count else {
                    assertionFailure(
                        "the out-of-range insertion index (insertObject:atIndex:)")
                    continue
                }
                parent.children.insert(new, at: insertIndex)
                position += 1
            }
            (new as? MOFolderCollection)?.syncWithFSContents()
            created.append(new)
        }
        return created.isEmpty ? nil : created
    }

    /// Measured -[MOSession addPathsToFavorites:atIndex:
    /// withSettings:] (0x15cf0): the engine call with the ROOT
    /// collection as the parent and [MOFolderCollection entityName]
    /// (the classref 0x669948 -> @"FolderCollection") as the
    /// entity.
    @discardableResult
    public func addPathsToFavorites(
        _ paths: [String], at index: Int,
        withSettings settings: [String: Any?]?
    ) -> [CollectionBase]? {
        addPathsToUserCollections(
            paths, at: index, withSettings: settings,
            withParent: ensureSessionRoot(),
            entityName: MOFolderCollection.entityName)
    }

    /// Measured -[MOSession addPathsToCachedFolders:atIndex:
    /// withSettings:] (0x15db4): the engine call with the ROOT
    /// collection as the parent and the @"TempFolderCollection"
    /// LITERAL (0x5d3840) as the entity - the literal, not the
    /// class message.
    @discardableResult
    public func addPathsToCachedFolders(
        _ paths: [String], at index: Int,
        withSettings settings: [String: Any?]?
    ) -> [CollectionBase]? {
        addPathsToUserCollections(
            paths, at: index, withSettings: settings,
            withParent: ensureSessionRoot(),
            entityName: "TempFolderCollection")
    }

    /// Measured -[MOSession addPathsToSessionFolders:atIndex:
    /// withSettings:withParent:] (0x15e5c): the engine call with the
    /// GIVEN parent and [MOSessionFolderCollection entityName]
    /// (the classref 0x669960 -> @"SessionFolderCollection") as the
    /// entity.
    @discardableResult
    public func addPathsToSessionFolders(
        _ paths: [String], at index: Int,
        withSettings settings: [String: Any?]?,
        withParent parent: CollectionBase
    ) -> [CollectionBase]? {
        addPathsToUserCollections(
            paths, at: index, withSettings: settings,
            withParent: parent,
            entityName: MOSessionFolderCollection.entityName)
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
            // The measured smart-album row: MOSmartCollection (the
            // entity-5 user collection; the SmartAlbum stand-in is
            // retired - the tree gates match the measured classes).
            let smart = MOSmartCollection(
                uuid: uuid, context: managedObjectContext)
            smart.loadAlbumCriteria(xml: "")
            smart.isSmartAlbum = true
            collection = smart
        } else if type == 1 || type == 4 {
            // The measured album rows: MOAlbumCollection - the
            // entity-2 albums and the entity-1 group containers
            // (the group-album flattening; the childrenOf gates and
            // the library's album list both carry groups).
            collection = MOAlbumCollection(uuid: uuid, context: managedObjectContext)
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
            // The tree is the source of truth: a parentless user
            // collection lands as a root child (the measured
            // arranged* walks read the root's children; the
            // root-row invariant builds the root on first touch).
            ensureSessionRoot().children.append(collection)
            objectWillChange.send()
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
        // The tree is the source of truth: the reorder lands on the
        // root's children (the arranged* walks read them).
        sessionRootCollection?.children = reorder(sessionRootCollection?.children ?? [])
        undoManager.enableUndoRegistration()
        objectWillChange.send()
        isDirty = true
    }

    public func removeUserAlbum(uuid: String) throws {
        guard let collection = findUserCollection(uuid: uuid) else { return }
        try DataCoreManager.shared.writer().deleteUserCollection(uuid: uuid)
        if let parent = collection.parent {
            parent.children.removeAll { $0.uuid == uuid }
        } else {
            sessionRootCollection?.children.removeAll { $0.uuid == uuid }
        }
        objectWillChange.send()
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
        return search(sessionRootCollection?.children ?? [])
    }

    public func addUserFavourite(path: String) throws {
        let normalizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        if arrangedUserFavouriteCollections.contains(where: { $0.folderPath == normalizedPath }) { return }
        let uuid = UUID().uuidString
        let name = (normalizedPath as NSString).lastPathComponent
        let rowID = try DataCoreManager.shared.writer().createFolderFavorite(
            uuid: uuid, name: name, path: normalizedPath
        )
        // The measured favourite row: an exact MOFolderCollection
        // (the childrenOfClass: gate of
        // arrangedUserFavouriteCollections).
        let newFav = MOFolderCollection(uuid: uuid, context: managedObjectContext)
        newFav.name = name
        newFav.folderPath = normalizedPath
        newFav.collectionType = 0
        newFav.databaseRowID = rowID
        ensureSessionRoot().children.append(newFav)
        objectWillChange.send()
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
        sessionRootCollection?.children.removeAll { $0.uuid == uuid }
        objectWillChange.send()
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
        try synchronizeCollections(images: images, reader: DataCoreManager.shared.reader(), databaseURL: databaseURL)
    }

    package func synchronizeCollections(images: [ImageBase], reader: DatabaseReader, databaseURL: URL) throws {
        let graph = try CollectionGraphLoader.load(
            reader: reader, databaseURL: databaseURL, context: managedObjectContext, images: images
        )
        // The tree is the source of truth and the sync is the DB
        // reload: the fresh graph rows replace the root's children.
        ensureSessionRoot().children = graph.albums + graph.favorites
        recentImportsCollection = graph.recentImports
        objectWillChange.send()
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
