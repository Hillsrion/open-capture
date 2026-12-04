import Foundation

/// Reconstructed Base class for Collection entities in AppCoreShared.
/// Based on version 16.5.9.7 metadata.
public class CollectionBase: BaseObject {
    
    // MARK: - Properties (Core Identity)
    public let uuid: String
    @Published public var name: String?
    @Published public var itemCount: Int = 0
    public var folderPath: String?
    public var databaseRowID: Int64?
    public var memberImageUUIDs: Set<String> = []
    public var memberVariantUUIDs: Set<String> = []
    /// Preserved even when the original XML criteria exceed our current predicate vocabulary.
    public var smartCriteriaXML: String?
    
    // MARK: - State & Metadata
    public var isVariantBased: Bool
    public var isSmartAlbum: Bool = false
    public var isComplete: Bool
    public var isCloud: Bool
    public var isCloudOnly: Bool
    
    // Type mapping: 0 = Folder, 1 = Album, 2 = Smart Album, 3 = Project, 4 = Group
    public var collectionType: Int = 1 
    /// The sort key the measured setSorting:withPrefix: orders loaded
    /// children by (MOCatalogFolderCollection loadChildren 0x11d358:
    /// "collectionIndex", CFString 0x5da400, empty prefix 0x5d23a0).
    public var collectionIndex = 0
    /// The collection's sort-order id - the surface the measured
    /// awakeFromInsert (0x11e8f0, through the super setSortOrder:) and
    /// resetToAutomaticSortingIfNeeded (0x11f290) write.
    public var sortOrder: String?
    /// The creation/modification stamps the measured awakeFromInsert
    /// assigns (setDateCreated:/setDateModified: with [NSDate date],
    /// 0x11e968).
    public var dateCreated: Date?
    public var dateModified: Date?
    
    // MARK: - Relationships
    public weak var parent: CollectionBase?
    @Published public var children: [CollectionBase] = []

    // MARK: - The primary variant (the rowid-backed to-one)

    /// The _m_primaryVariant ivar (offset 40, ivar slot 0x66b970)
    /// stand-in.
    public internal(set) var mPrimaryVariant: BaseObject?

    /// The recorded to-one fetch demand of the primaryVariant getter.
    public internal(set) var primaryVariantFetchCalls = 0

    /// Measured CollectionBase primaryVariant (0x61c38): the
    /// rowid-backed to-one getter - a non-nil mirror answers
    /// directly; a nil mirror fetches through the context
    /// ([[self row] primaryVariant] feeding
    /// objectForClass:withRowID: 0x458960 over classref 0x669840)
    /// under the [self lock] and caches the answer into the mirror.
    /// The row/context machinery is unported - the port records the
    /// fetch demand and answers the mirror.
    public var primaryVariant: BaseObject? {
        if let stored = mPrimaryVariant { return stored }
        primaryVariantFetchCalls += 1
        return nil
    }

    /// Measured CollectionBase primaryVariantHasBeenSet (0x61bc0):
    /// the mirror's non-nil test.
    public var primaryVariantHasBeenSet: Bool { mPrimaryVariant != nil }

    /// Measured CollectionBase primaryVariantIsNil (0x61c00): the
    /// mirror's nil test.
    public var primaryVariantIsNil: Bool { mPrimaryVariant == nil }

    /// Measured CollectionBase setPrimaryVariant: (0x61d14): the
    /// rowid-equality no-op law - the stored relation equals
    /// ([arg rowid] == [[self row] primaryVariant]) skips the store;
    /// otherwise the KVO-bracketed store with the reverse-relation
    /// maintenance. The row machinery is unported - the port keeps
    /// the plain mirror store and records the demand.
    public internal(set) var primaryVariantSetCalls = 0
    public func setPrimaryVariant(_ value: BaseObject?) {
        primaryVariantSetCalls += 1
        mPrimaryVariant = value
    }

    /// Measured -[CollectionBase project] (the CD to-one column
    /// getter, the projectHasBeenSet/projectIsNil twins ride the
    /// standard family): the row-backed fetch - the row machinery
    /// is unported; the nil stand-in answers (MOCollection's
    /// fallback law rides the nil).
    public internal(set) var projectFetchCalls = 0
    public func project() -> BaseObject? {
        projectFetchCalls += 1
        return nil
    }

    /// Measured -[CollectionBase imageInCollectionProperties] (the
    /// CD to-many accessor, the imageInCollectionPropertiesHasBeenSet/
    /// IsNil twins ride the standard family): the row-backed
    /// fetch - the row machinery is unported; the demand records
    /// and the empty array answers.
    public internal(set) var imageInCollectionPropertiesCalls = 0
    public func imageInCollectionProperties() -> [BaseObject] {
        imageInCollectionPropertiesCalls += 1
        return []
    }

    
    // MARK: - Initialization
    public init(uuid: String, context: ObjectContext?) {
        self.uuid = uuid
        self.isVariantBased = false
        self.isComplete = false
        self.isCloud = false
        self.isCloudOnly = false
        super.init(managedObjectContext: context)
    }
}
