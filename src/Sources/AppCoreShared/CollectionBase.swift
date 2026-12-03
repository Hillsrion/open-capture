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
