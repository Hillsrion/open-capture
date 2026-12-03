import Foundation

/// The content machinery measured onto the original's CollectionContent
/// class (class 0x671ae0, classref 0x66a3a8) and its three to-many
/// accessor objects (the __Collection_Content_Base__ family): the
/// imageLinks accessor __Collection_Content_ImageLinks__ (class
/// 0x671b08, classref 0x66a408), the unfiltered-variants accessor
/// __Collection_Content_Variants__ (class 0x671b30, classref 0x66a410)
/// and the filtered-variants accessor
/// __Collection_Content_Variants_With_Selection__ (class 0x671b58,
/// classref 0x66a418, a subclass of __Collection_Content_Variants__).
/// The original accessors are index-set-backed KVO to-many objects
/// delegating into the content's item store through their type and
/// map; the port carries the measured base-class state alongside
/// the array-carrying stand-in surfaces the m35 chains ride.

/// Measured CollectionContentItem (class 0x671a90, superclass
/// NSObject): the private item wrapper the CollectionContent items
/// store carries (classref 0x66a400). The measured ivar layout: the
/// inline data array (offset 8, size 32 - four 8-byte rowid slots:
/// the imageInCollection rowid at data[0], the image rowid at
/// data[1], the variant rowid at data[2] and the variant index at
/// data[3]) and the marks byte (offset 40). The measured method set:
/// entryOfType: (0x133074) answers data[type]; hasMarks: (0x133080)
/// tests the byte; isEqual: (0x133090) and hash (0x1330f8) ride
/// data[2] - the variant rowid is the item identity; description
/// (0x133100) prints the four slots with the measured format
/// "%p : imageInCollection=%llu, image=%llu, variant=%llu,
/// index=%llu" (0x5e7840).
public final class CollectionContentItem: NSObject {
    /// The four measured rowid slots (the size-32 data ivar at +8).
    public var data: [UInt64] = [0, 0, 0, 0]

    /// The measured marks byte at +0x28: the item build sets 0x80 on
    /// the collapsed-image items (the 0x133648 law).
    public var marks: UInt8 = 0

    /// Measured entryOfType: (0x133074): the raw slot load
    /// (self+8+8*type).
    public func entry(ofType type: Int) -> UInt64 {
        data[type]
    }

    /// Measured hasMarks: (0x133080): any bit of the mask set.
    public func hasMarks(_ mask: UInt8) -> Bool {
        marks & mask != 0
    }

    /// Measured isEqual: (0x133090): the other side must be a
    /// CollectionContentItem with the same data[2].
    override public func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? CollectionContentItem else { return false }
        return data[2] == other.data[2]
    }

    /// Measured hash (0x1330f8): the raw data[2] value.
    override public var hash: Int {
        Int(truncatingIfNeeded: data[2])
    }

    /// Measured description (0x133100): the measured format over
    /// the four slots.
    override public var description: String {
        String(format: "%p : imageInCollection=%llu, image=%llu, variant=%llu, index=%llu",
               self, data[0], data[1], data[2], data[3])
    }
}

/// The measured link/image/variant surfaces the item build rides on
/// the domain objects (the MOImageInCollection links, the MOImages
/// and the MOVariants - the classes are unported; the test fixtures
/// and the future ports adopt this): the link's image (0x44daa0),
/// the link's collection (0x443920), the rowid getter (0x45f680),
/// the image's variants (0x472ae0), the variant's index (0x44f240)
/// and the collection's isImageCollapsed: (0x452780).
public protocol CollectionContentItemBuilding: AnyObject {
    /// Measured rowid (0x45f680).
    var rowid: UInt64 { get }

    /// Measured image (0x44daa0) - the link's image.
    var itemImage: CollectionContentItemBuilding? { get }

    /// Measured collection (0x443920) - the link's collection.
    var itemCollection: CollectionContentItemBuilding? { get }

    /// Measured variants (0x472ae0) - the image's variants.
    var itemVariants: [CollectionContentItemBuilding] { get }

    /// Measured index (0x44f240) - the variant's index.
    var itemIndex: Int { get }

    /// Measured isImageCollapsed: (0x452780).
    func itemIsImageCollapsed(_ image: CollectionContentItemBuilding) -> Bool
}

public extension CollectionContentItemBuilding {
    var itemImage: CollectionContentItemBuilding? { nil }
    var itemCollection: CollectionContentItemBuilding? { nil }
    var itemVariants: [CollectionContentItemBuilding] { [] }
    var itemIndex: Int { 0 }
    func itemIsImageCollapsed(_ image: CollectionContentItemBuilding) -> Bool { false }
}

/// Measured __Collection_Content_Base__ (class 0x671ba8): the
/// superclass of the three to-many accessors. The measured ivar
/// layout: the content back-reference at +8, the NSMutableIndexSet
/// at +0x10 (built in initWithContent:type:), the type at +0x18,
/// the map C array at +0x20 (freed in dealloc) and its capacity at
/// +0x28.
public class CollectionContentBase: NSObject {
    /// Measured content (0x13bb94) - the owning CollectionContent
    /// (the +8 ivar).
    public let content: CollectionContent

    /// Measured indexes (0x13bbac) - the mutable index set built in
    /// the measured initWithContent:type: (0x13ba2c, the fresh set
    /// over the +0x10 ivar).
    public internal(set) var indexes = IndexSet()

    /// The measured type ivar (initWithContent:type: 0x13ba2c): the
    /// imageLinks accessor passes 0 (the 0x13c934 trampoline), the
    /// variants accessors pass 2 (0x13d794/0x13df50).
    public let type: Int

    /// Measured updateMap (0x13bbb4): with the index set count equal
    /// to the content count the map frees to nil (the identity -
    /// no translation); otherwise the map is the index set
    /// materialized (the getIndexes:maxCount:inIndexRange: tail,
    /// 0x44c180) over the malloc'd buffer whose capacity rides the
    /// count..2*count reuse rule (the realloc dance at
    /// 0x13bc40..0x13bc74). The port renders the C array as the
    /// materialized Int list.
    public internal(set) var map: [Int]?

    /// The measured map capacity record (the +0x28 ivar).
    public internal(set) var mapCapacity = 0

    /// Measured initWithContent:type: (0x13ba2c): the nil-content
    /// assert (the NSAssertionHandler failure, MOCollectionContent.m
    /// line 1743), the fresh index set, the stored type.
    init(content: CollectionContent, type: Int) {
        self.content = content
        self.type = type
        super.init()
    }

    /// Measured updateMap (0x13bbb4): the identity free when the
    /// counts match, the materialization otherwise.
    public func updateMap() {
        let idxCount = indexes.count
        if idxCount == content.count() {
            map = nil
            mapCapacity = 0
            return
        }
        map = Array(indexes)
        mapCapacity = idxCount
    }

    /// Measured count (0x13be5c): the index set count.
    public func count() -> Int {
        indexes.count
    }
}

/// Measured __Collection_Content_ImageLinks__ (superclass
/// __Collection_Content_Base__): the accessor built into the
/// CollectionContent _imageLinks ivar (offset 0x50). The port carries
/// the links array alongside the measured base-class state.
public class CollectionContentImageLinks: CollectionContentBase {
    /// The links the accessor carries (the transient
    /// MOImageInCollection batch in the original).
    public internal(set) var links: [BaseObject] = []

    /// Measured initWithContent: (the 0x13c934 trampoline): [super
    /// initWithContent:content type:0].
    init(content: CollectionContent) {
        super.init(content: content, type: 0)
    }
}

/// Measured __Collection_Content_Variants__ (superclass
/// __Collection_Content_Base__): the accessor built into the
/// CollectionContent _unfilteredVariants ivar (offset 0x58); the
/// filtered accessor subclasses it. allVariants (0x13d95c) is the pure
/// forward [self allObjects] - the ordered-set contents.
public class CollectionContentVariants: CollectionContentBase {
    /// The variants the accessor carries (the item machinery builds
    /// them from the links in the original).
    public internal(set) var variants: [BaseObject] = []

    /// The images surface the MOCollection images/filteredImages
    /// chains ride ([list images], 0x44e5e0).
    public internal(set) var images: [BaseObject] = []

    /// Measured initWithContent: (the 0x13d794 trampoline): [super
    /// initWithContent:content type:2].
    init(content: CollectionContent) {
        super.init(content: content, type: 2)
    }

    /// Measured allVariants (0x13d95c): [self allObjects] - the
    /// ordered-set contents.
    public func allVariants() -> [Any] {
        variants.map { $0 }
    }
}

/// Measured __Collection_Content_Variants_With_Selection__
/// (0x671b58, a subclass of __Collection_Content_Variants__): the
/// accessor built into the CollectionContent _filteredVariants ivar
/// (offset 0x60). The selection surfaces: selectedIndexes 0x13f018,
/// compareVariantsIndexes 0x13f168, selectedVariants 0x13f38c - the
/// index machinery rides the same item store the port records.
public class CollectionContentVariantsWithSelection: CollectionContentVariants {
    /// The selected-variant index set (selectedIndexes 0x13f018 /
    /// selectedIndexesInternal 0x13f008).
    public internal(set) var selectedIndexes: IndexSet = []

    /// The compare-variant index set (compareVariantsIndexes 0x13f168).
    public internal(set) var compareVariantsIndexes: IndexSet = []

    /// Measured selectedVariants (0x13f38c): the variants at the
    /// selected indexes.
    public func selectedVariants() -> [Any] {
        selectedIndexes.compactMap { variants.indices.contains($0) ? variants[$0] : nil }
    }

    /// The compare-variants hand-off the designated init's tail
    /// issues (setCompareVariants: 0x462be0 over the collected
    /// array, 0x133934). The full selector law (0x13f728) lands
    /// with the selection family; the port stores the list and
    /// records the demand.
    public internal(set) var compareVariantsList: [BaseObject] = []
    public internal(set) var setCompareVariantsCalls = 0
    public func setCompareVariants(_ variants: [BaseObject]) {
        setCompareVariantsCalls += 1
        compareVariantsList = variants
    }

    /// The compare-variants surface the MOCollection compareVariants
    /// chain rides: the variants at the compare indexes.
    public func compareVariants() -> [Any] {
        compareVariantsIndexes.compactMap { variants.indices.contains($0) ? variants[$0] : nil }
    }

    /// The rowID snapshot surface the initContent walk rides
    /// ([rv rowIDsAtIndexes:], 0x45f5a0): the rowIDs of the variants
    /// at the given indexes.
    public func rowIDs(at indexes: IndexSet) -> [Int64] {
        indexes.compactMap { idx -> Int64? in
            guard variants.indices.contains(idx) else { return nil }
            return (variants[idx] as? CollectionBase)?.databaseRowID
        }
    }

    /// Measured setSelectedVariantsWithRowIDs: (0x13f878): the rowID
    /// set maps to the variant indexes - the selection rebuilds from
    /// the rowIDs.
    public func setSelectedVariantsWithRowIDs(_ rowIDs: [Int64]) {
        var indexes = IndexSet()
        for (idx, variant) in variants.enumerated() {
            if let rowID = (variant as? CollectionBase)?.databaseRowID,
               rowIDs.contains(rowID) {
                indexes.insert(idx)
            }
        }
        selectedIndexes = indexes
    }
}

/// Measured CollectionContent (class 0x671ae0, superclass NSObject):
/// the owner's content object. The designated initializer
/// initWithImageLinks:selectedVariantsRowIDs:compareVariantsRowIDs:
/// owner: (0x1331f4); initWithImageLinks:forCollection: (0x133ad4)
/// loads the selected/compare rowIDs through the
/// SelectedVariantsDatabaseHelper then forwards; initWithCollection:
/// (0x133d34) rides [collection readPersistedImageLinks] then the
/// same forward. The item-store/variant build machinery is unported -
/// the port records its demands and carries the measured surface
/// laws.
public class CollectionContent: NSObject {
    /// Measured setOwnerChangeNotificationsEnabled: (0x4681c0): the
    /// designated init turns the owner notifications OFF for the
    /// build; the getter surface renders the stored flag.
    public internal(set) var ownerChangeNotificationsEnabled = true

    /// Measured setOwner: (0x4681a0) - the owning collection.
    public internal(set) var owner: CollectionBase?

    /// The items store demand: the designated init builds
    /// [NSMutableOrderedSet alloc] initWithCapacity:[links count]
    /// (classref 0x669dc8) and setItems: (0x4662c0) - the item
    /// machinery is unported; the demand records with the capacity.
    public internal(set) var itemsInitCalls = 0
    public internal(set) var itemsInitCapacity = 0

    /// The per-link build demand: the designated init enumerates the
    /// links (countByEnumeratingWithState) resolving each link's
    /// variants into the items store - the variant machinery is
    /// unported; the enumerated count records.
    public internal(set) var linkEnumerationCalls = 0
    public internal(set) var enumeratedLinkCount = 0

    /// The [owner unfilter] demand (0x470c60) the designated init
    /// issues before the link enumeration.
    public internal(set) var ownerUnfilterCalls = 0

    /// The five owner KVO-key registrations the designated init
    /// issues (the keys are the selectors' own names:
    /// setOwnerUnfilteredVariantsKey: 0x4682c0 over selref 0x6639f8,
    /// setOwnerFilteredVariantsKey: 0x468220 over 0x65f2a8,
    /// setOwnerSelectedVariantsKey: 0x468280 over 0x65f920,
    /// setOwnerCompareVariantsKey: 0x468200 over 0x658730,
    /// setOwnerImageLinksKey: 0x468240 over 0x65aed8).
    public let ownerUnfilteredVariantsKey = "unfilteredVariants"
    public let ownerFilteredVariantsKey = "resultingVariants"
    public let ownerSelectedVariantsKey = "selectedVariants"
    public let ownerCompareVariantsKey = "compareVariants"
    public let ownerImageLinksKey = "imageLinks"

    /// The three to-many accessors the designated init builds into
    /// the ivars: _imageLinks 0x50 (__Collection_Content_ImageLinks__,
    /// classref 0x66a408), _unfilteredVariants 0x58
    /// (__Collection_Content_Variants__, classref 0x66a410) and
    /// _filteredVariants 0x60
    /// (__Collection_Content_Variants_With_Selection__, classref
    /// 0x66a418).
    public private(set) var imageLinksAccessor: CollectionContentImageLinks!
    public private(set) var unfilteredVariantsAccessor: CollectionContentVariants!
    public private(set) var filteredVariantsAccessor: CollectionContentVariantsWithSelection!

    /// The rowID sets the designated init receives (the
    /// initWithImageLinks:forCollection: path builds them with
    /// [NSSet setWithArray:] - classref 0x6699e0 - over the
    /// SelectedVariantsDatabaseHelper loads).
    public internal(set) var selectedVariantsRowIDs: Set<Int64> = []
    public internal(set) var compareVariantsRowIDs: Set<Int64> = []

    /// The SelectedVariantsDatabaseHelper demand record
    /// (loadSelectedVariantRowIdsForCollection:db:error: 0x455580 and
    /// loadCompareVariantRowIdsForCollection:db:error: 0x455280,
    /// classref 0x66a3a0 - the db machinery is unported).
    public internal(set) var selectedRowIdsLoadCalls = 0
    public internal(set) var compareRowIdsLoadCalls = 0

    /// The measured items store: the designated init builds the
    /// NSMutableOrderedSet (initWithCapacity: over the link count,
    /// setItems: 0x4662c0) and the per-link walk appends one
    /// CollectionContentItem per variant (addObject:, 0x43e5e0).
    /// The m35 demand records below stay; this is the real store
    /// the count/index family rides.
    public internal(set) var items: [CollectionContentItem] = []

    /// The port's substitution for the managed-object context's
    /// objectForClass:withRowID: cache (0x458960): the item build
    /// registers the walked objects per type surface. The
    /// +initialize class table (0x13316c, stored at 0x68e0e0) maps
    /// type 0 to MOImageInCollection, 1 to MOImage and 2 to
    /// MOVariant - the classes are unported, the lookups record in
    /// classTableLookups.
    public internal(set) var imageLinkObjectsByRowID: [UInt64: BaseObject] = [:]
    public internal(set) var imageObjectsByRowID: [UInt64: BaseObject] = [:]
    public internal(set) var variantObjectsByRowID: [UInt64: BaseObject] = [:]
    public internal(set) var classTableLookups: [Int: Int] = [:]

    /// The filter-evaluation demand record: the build's
    /// evaluatePredicate:withMetadataOfVariantWithRowID: calls
    /// (0x449640) when the owner's unfilter predicate is non-nil -
    /// the metadata machinery is unported; the benign default keeps
    /// every variant matched.
    public internal(set) var unfilterEvaluationCalls = 0

    /// The missing-variant error path demand record: a link whose
    /// image has no variants rides the sharedLogger log + the error
    /// dialog (0x1337d8 - the dialog machinery is unported).
    public internal(set) var missingVariantErrorCount = 0

    /// The mutation-counter storage the enumeration state's
    /// mutationsPtr points at (the original points at its own +0x10
    /// ivar; the mutators land with the add/remove link family).
    private let mutationsStorage = UnsafeMutablePointer<UInt>.allocate(capacity: 1)

    deinit {
        mutationsStorage.deallocate()
    }

    /// Measured initWithImageLinks:selectedVariantsRowIDs:
    /// compareVariantsRowIDs:owner: (0x1331f4) - the designated
    /// initializer. The measured prologue: the main-thread assert;
    /// [self setOwnerChangeNotificationsEnabled:NO]; the items store
    /// [NSMutableOrderedSet initWithCapacity:[links count]] +
    /// setItems:; [self setOwner:]; the five owner-key registrations;
    /// the three accessor builds into the ivars; the [owner unfilter]
    /// demand; then the per-link enumeration builds the items (the
    /// buildItems walk below) and the measured tail runs: the
    /// compare-variants hand-off, the updateMap pass, the full-range
    /// index-set unions on the variants accessors, [self resort]
    /// (0x133a38) and [self refilter] (0x133a40) - all behind the
    /// still-disabled notification gate - then the restore.
    public init(links: [BaseObject], selectedVariantsRowIDs: Set<Int64>,
                compareVariantsRowIDs: Set<Int64>, owner: CollectionBase?) {
        super.init()
        ownerChangeNotificationsEnabled = false
        itemsInitCalls += 1
        itemsInitCapacity = links.count
        self.owner = owner
        imageLinksAccessor = CollectionContentImageLinks(content: self)
        imageLinksAccessor.links = links
        unfilteredVariantsAccessor = CollectionContentVariants(content: self)
        filteredVariantsAccessor = CollectionContentVariantsWithSelection(content: self)
        var unfilterPredicate: NSPredicate?
        if let moCollection = owner as? MOCollection {
            ownerUnfilterCalls += 1
            unfilterPredicate = moCollection.unfilter()
        }
        linkEnumerationCalls += 1
        enumeratedLinkCount = links.count
        self.selectedVariantsRowIDs = selectedVariantsRowIDs
        self.compareVariantsRowIDs = compareVariantsRowIDs
        let compareList = buildItems(from: links, unfilterPredicate: unfilterPredicate)
        // The measured tail (0x133920..0x133a4c).
        filteredVariantsAccessor.setCompareVariants(compareList)
        imageLinksAccessor.updateMap()
        unfilteredVariantsAccessor.indexes.formUnion(IndexSet(integersIn: 0..<items.count))
        unfilteredVariantsAccessor.updateMap()
        filteredVariantsAccessor.indexes.formUnion(IndexSet(integersIn: 0..<items.count))
        filteredVariantsAccessor.updateMap()
        resort()
        refilter()
        // The measured init restores the notifications at the end
        // (setOwnerChangeNotificationsEnabled: again at 0x133a4c).
        ownerChangeNotificationsEnabled = true
    }

    /// The measured per-link item build (the 0x1334ac..0x133920
    /// walk): for each link, the image's variants each build a
    /// CollectionContentItem - data[0] = the link's rowid, data[1] =
    /// the image's rowid, data[2] = the variant's rowid and data[3]
    /// = the sign-extended variant index (0x44f240, the sxtw at
    /// 0x133638). The imageLinks accessor's index set gains the
    /// running item index per link (the addIndex: at 0x133570). The
    /// marks law (0x133640): a collapsed image (isImageCollapsed:
    /// 0x452780 on the link's collection) marks 0x80 once the
    /// all-matched flag has dropped - the flag clears when there is
    /// no filter context (the nil unfilter predicate, 0x133678) or
    /// when the context's evaluation rejects a variant
    /// (evaluatePredicate:withMetadataOfVariantWithRowID:
    /// 0x449640; the metadata machinery is unported, the benign
    /// default matches). The rowid membership walks rebuild the
    /// selection (the selectedIndexesInternal addIndex: at the
    /// running item index, 0x13372c) and collect the compare list
    /// (0x13378c). A link whose image has no variants rides the
    /// missing-variant error path (0x1337d8).
    private func buildItems(
        from links: [BaseObject], unfilterPredicate: NSPredicate?
    ) -> [BaseObject] {
        var compareList: [BaseObject] = []
        var itemIndex = 0
        for link in links {
            let source = link as? CollectionContentItemBuilding
            guard let image = source?.itemImage, !image.itemVariants.isEmpty else {
                missingVariantErrorCount += 1
                continue
            }
            let collapsed = source?.itemCollection?.itemIsImageCollapsed(image) ?? false
            imageLinksAccessor.indexes.insert(itemIndex)
            if let rowid = source?.rowid {
                imageLinkObjectsByRowID[rowid] = link
            }
            if let imageObject = image as? BaseObject {
                imageObjectsByRowID[image.rowid] = imageObject
            }
            var allMatched = true
            for variant in image.itemVariants {
                let item = CollectionContentItem()
                item.data[0] = source?.rowid ?? 0
                item.data[1] = image.rowid
                item.data[2] = variant.rowid
                item.data[3] = UInt64(bitPattern: Int64(variant.itemIndex))
                if collapsed && !allMatched {
                    item.marks = 0x80
                }
                items.append(item)
                if let variantObject = variant as? BaseObject {
                    variantObjectsByRowID[variant.rowid] = variantObject
                }
                if unfilterPredicate != nil {
                    unfilterEvaluationCalls += 1
                } else {
                    allMatched = false
                }
                let key = Int64(bitPattern: variant.rowid)
                if selectedVariantsRowIDs.contains(key) {
                    filteredVariantsAccessor.selectedIndexes.insert(itemIndex)
                }
                if compareVariantsRowIDs.contains(key),
                   let variantObject = variant as? BaseObject {
                    compareList.append(variantObject)
                }
                itemIndex += 1
            }
        }
        return compareList
    }

    /// Measured initWithImageLinks:forCollection: (0x133ad4): the
    /// collection's rowid and managed-object-context feed the
    /// SelectedVariantsDatabaseHelper loads
    /// (loadSelectedVariantRowIdsForCollection:db:error: with the
    /// logAtFile:andLine: m:343 + closeDueToError: failure path, then
    /// loadCompareVariantRowIdsForCollection:db:error: m:354); the
    /// loaded arrays become [NSSet setWithArray:] sets and the
    /// designated initializer runs. The db machinery is unported -
    /// the loads record and answer empty.
    public convenience init(links: [BaseObject], forCollection collection: CollectionBase) {
        self.init(links: links, selectedVariantsRowIDs: [],
                  compareVariantsRowIDs: [], owner: collection)
        selectedRowIdsLoadCalls += 1
        compareRowIdsLoadCalls += 1
    }

    /// Measured imageLinks (0x1383e4): the main-thread assert
    /// ([NSThread isMainThread], the POAssertionHandler failure
    /// m:1175 over the MOCollectionContent.m file string 0x4ccd85)
    /// then the plain _imageLinks ivar answer (offset 0x50).
    public var imageLinks: CollectionContentImageLinks? {
        imageLinksAccessor
    }

    /// Measured unfilteredVariants (0x138488): the same main-thread
    /// assert (m:1180) then the _unfilteredVariants ivar answer
    /// (offset 0x58).
    public var unfilteredVariants: CollectionContentVariants? {
        unfilteredVariantsAccessor
    }

    /// Measured filteredVariants (0x13852c): the same main-thread
    /// assert (m:1185) then the _filteredVariants ivar answer
    /// (offset 0x60).
    public var filteredVariants: CollectionContentVariantsWithSelection? {
        filteredVariantsAccessor
    }

    // MARK: - The count/index family (milestone 39: 0x134388..0x134a9c)

    /// Measured indexOfRowId:type:indexes: (0x134388): a nil rowid
    /// answers NSNotFound (0x134414). Type 2 builds the prototype
    /// CollectionContentItem with data[2] = the rowid (the +0x18
    /// store at 0x1343d4) and rides indexOfObject: - the
    /// isEqual:/hash identity is data[2]; a non-nil index set then
    /// intersects the found index (indexOfIndex:, 0x44f340). The
    /// other types ride the block-enumeration searches over
    /// data[type]
    /// (indexOfObject(AtIndexes):options:passingTest:, the blocks
    /// at 0x1344e4/0x134500).
    public func indexOfRowId(_ rowId: UInt64?, type: Int, indexes: IndexSet?) -> Int {
        guard let rowId else { return NSNotFound }
        if type == 2 {
            let prototype = CollectionContentItem()
            prototype.data[2] = rowId
            guard let found = items.firstIndex(of: prototype) else { return NSNotFound }
            if let indexes {
                return indexes.contains(found) ? found : NSNotFound
            }
            return found
        }
        if let indexes {
            for idx in indexes where items.indices.contains(idx) {
                if items[idx].data[type] == rowId { return idx }
            }
            return NSNotFound
        }
        return items.firstIndex { $0.data[type] == rowId } ?? NSNotFound
    }

    /// Measured indexOfVariantWithRowId: (0x13451c): the type-2
    /// trampoline over indexOfRowId:type:indexes:.
    public func indexOfVariantWithRowId(_ rowId: UInt64?) -> Int {
        indexOfRowId(rowId, type: 2, indexes: nil)
    }

    /// Measured count (0x134528): [self items] count.
    public func count() -> Int {
        items.count
    }

    /// The map translation the family rides: the raw C-array load
    /// at 0x134580/0x1346d4 (map[index]) - the port answers the
    /// identity for an index outside the materialized list (the
    /// original reads out of the malloc'd buffer).
    private static func resolve(_ index: Int, map: [Int]?) -> Int {
        if let map, map.indices.contains(index) {
            return map[index]
        }
        return index
    }

    /// Measured rowIDAtIndex:type:map: (0x134564): the map
    /// translation then the item's data[type]. The original rides
    /// NSMutableArray's objectAtIndexedSubscript: (an out-of-range
    /// index raises); the port follows the family's benign
    /// convention and answers nil.
    public func rowID(at index: Int, type: Int, map: [Int]?) -> UInt64? {
        let resolved = Self.resolve(index, map: map)
        guard items.indices.contains(resolved) else { return nil }
        return items[resolved].data[type]
    }

    /// Measured rowIDsAtIndexes:type:map: (0x1345d4): the result
    /// array (arrayWithCapacity: over the index count) collects
    /// data[type] per index through the map translation; the
    /// bounds check SKIPS the out-of-range entries (the count
    /// compare at 0x1346fc).
    public func rowIDs(at indexes: IndexSet, type: Int, map: [Int]?) -> [UInt64] {
        var result: [UInt64] = []
        result.reserveCapacity(indexes.count)
        for idx in indexes {
            let resolved = Self.resolve(idx, map: map)
            guard items.indices.contains(resolved) else { continue }
            result.append(items[resolved].data[type])
        }
        return result
    }

    /// Measured objectAtIndex:type:map: (0x134794): the map
    /// translation, the out-of-bounds check answers nil (0x1347c8),
    /// then the item's data[type] rowid resolves through the
    /// owner's context (objectForClass:withRowID: 0x458960) over the
    /// +initialize class table (type 0 = MOImageInCollection, 1 =
    /// MOImage, 2 = MOVariant). The context cache is unported - the
    /// build's registries substitute.
    public func object(at index: Int, type: Int, map: [Int]?) -> BaseObject? {
        let resolved = Self.resolve(index, map: map)
        guard items.indices.contains(resolved) else { return nil }
        classTableLookups[type, default: 0] += 1
        let rowid = items[resolved].data[type]
        switch type {
        case 0: return imageLinkObjectsByRowID[rowid]
        case 1: return imageObjectsByRowID[rowid]
        case 2: return variantObjectsByRowID[rowid]
        default: return nil
        }
    }

    /// Measured objectsAtIndexes:type:map: (0x134884): the class
    /// table demand, the rowIDs collect (the same-family walk) then
    /// the context's objectsForClass:withRowIDs: batch resolve
    /// (0x458b60) - the registries substitute.
    public func objects(at indexes: IndexSet, type: Int, map: [Int]?) -> [BaseObject] {
        classTableLookups[type, default: 0] += 1
        return rowIDs(at: indexes, type: type, map: map).compactMap { rowid in
            switch type {
            case 0: return imageLinkObjectsByRowID[rowid]
            case 1: return imageObjectsByRowID[rowid]
            case 2: return variantObjectsByRowID[rowid]
            default: return nil
            }
        }
    }

    /// Measured
    /// countByEnumeratingWithState:objects:count:indexes:type:
    /// (0x134974): the type-specific fast enumeration. The state
    /// machine: an empty index set answers 0; the enumeration ends
    /// when state.state reaches the set count (0x1349bc); the
    /// resume point rides state.extra[0] (the first call seeds it
    /// from firstIndex, 0x1349e0); each pass resolves
    /// objectAtIndex:type:map:nil into the buffer until the
    /// capacity fills or the set runs out; state.state accumulates
    /// the returned totals (0x134a6c).
    public func countByEnumerating(
        _ state: UnsafeMutablePointer<NSFastEnumerationState>,
        objects buffer: AutoreleasingUnsafeMutablePointer<AnyObject?>,
        count capacity: Int,
        indexes: IndexSet,
        type: Int
    ) -> Int {
        let idxCount = indexes.count
        if idxCount == 0 { return 0 }
        if state.pointee.state == UInt(idxCount) { return 0 }
        state.pointee.itemsPtr = buffer
        state.pointee.mutationsPtr = mutationsStorage
        let last = indexes.last ?? NSNotFound
        var current: Int
        if state.pointee.state == 0 {
            current = indexes.first ?? NSNotFound
        } else {
            current = Int(state.pointee.extra.0)
        }
        var filled = 0
        if current != NSNotFound, current <= last, capacity > 0 {
            while true {
                buffer.advanced(by: filled).pointee =
                    object(at: current, type: type, map: nil)
                current = indexes.integerGreaterThan(current) ?? NSNotFound
                filled += 1
                if current == NSNotFound { break }
                if current > last { break }
                if filled >= capacity { break }
            }
        }
        state.pointee.extra.0 = UInt(bitPattern: current)
        state.pointee.state += UInt(filled)
        return filled
    }

    /// Measured variantCountForFilter: (0x472640 target): the count
    /// of the variants matching the filter - the filter machinery is
    /// unported; the demand records and the carried unfiltered count
    /// answers.
    public internal(set) var variantCountForFilterCalls = 0
    public func variantCountForFilter(_ filter: Any?) -> Int {
        variantCountForFilterCalls += 1
        return unfilteredVariantsAccessor?.variants.count ?? 0
    }

    /// Measured variantsForFilter: (0x472c20 target): the variants
    /// matching the filter - the filter machinery is unported; the
    /// demand records and the carried unfiltered variants answer.
    public internal(set) var variantsForFilterCalls = 0
    public func variantsForFilter(_ filter: Any?) -> [Any] {
        variantsForFilterCalls += 1
        return unfilteredVariantsAccessor?.variants.map { $0 } ?? []
    }

    /// Measured imagesForVariantFilter: (0x44e660 target): the images
    /// of the variants matching the filter - the filter machinery is
    /// unported; the demand records and the carried images answer.
    public internal(set) var imagesForVariantFilterCalls = 0
    public func imagesForVariantFilter(_ filter: Any?) -> [BaseObject] {
        imagesForVariantFilterCalls += 1
        return unfilteredVariantsAccessor?.images ?? []
    }

    // MARK: - The sort/refilter family (milestone 38: 0x13a360..0x13b7c8)

    /// Measured sortUsingImageLinkIndexes:andVariantIndexes:
    /// (0x13a360): the owner's sortOrder picks the branch - the "-"
    /// manual id sorts [self items] with
    /// newManualSortComparatorForManualSortIndexes:[[owner]
    /// manualSortIndexes] (0x457c80, sortUsingComparator: 0x46db00);
    /// any other id builds [SortIDs sortDescriptorsForSortID:
    /// withPrefix:nil] (0x46d980) plus the
    /// imageLinkToVariantForImageLinkIndexes:variantIndexes:andItems:
    /// mapping (0x44dfe0) and lets the owner's context sort the items
    /// (sortItemsInSet:withOptions:usingSortDescriptors:
    /// imageLinkToVariant: 0x46da80). The item store is the recorded
    /// stand-in - the branch demands record.
    public internal(set) var manualSortDemandCalls = 0
    public internal(set) var typedSortDemandCalls = 0
    public func sortUsingImageLinkIndexes(
        _ imageLinkIndexes: Any?, andVariantIndexes variantIndexes: Any?
    ) {
        if owner?.sortOrder == "-" {
            manualSortDemandCalls += 1
        } else {
            typedSortDemandCalls += 1
        }
    }

    /// Measured resort (0x13a598): the imageLinks accessor's count
    /// gates the whole body (the [self->_imageLinks count] check at
    /// 0x13a5c0 - zero skips to the tail), the
    /// [NSDate timeIntervalSinceReferenceDate] clock probe, the
    /// three full-range index sets over the three accessor counts
    /// (indexSetWithIndexesInRange: 0x44f580), the
    /// ownerWillChange:valuesAtIndexes:forKey: triple over the
    /// owner keys, the mutation marking (addMarks:toIndexes:inItems:
    /// usingMap: 0x43e540) and the sort demand, then the ownerDidChange
    /// triple.
    public internal(set) var resortCalls = 0
    public func resort() {
        resortCalls += 1
        let linkCount = imageLinksAccessor?.count() ?? 0
        let unfilteredCount = unfilteredVariantsAccessor?.count() ?? 0
        let filteredCount = filteredVariantsAccessor?.count() ?? 0
        if linkCount == 0 {
            return
        }
        ownerWillChange(.replacement, valuesAt: IndexSet(integersIn: 0..<linkCount),
                        forKey: ownerImageLinksKey)
        ownerWillChange(.replacement, valuesAt: IndexSet(integersIn: 0..<unfilteredCount),
                        forKey: ownerUnfilteredVariantsKey)
        ownerWillChange(.replacement, valuesAt: IndexSet(integersIn: 0..<filteredCount),
                        forKey: ownerFilteredVariantsKey)
        sortUsingImageLinkIndexes(nil, andVariantIndexes: nil)
        ownerDidChange(.replacement, valuesAt: IndexSet(integersIn: 0..<linkCount),
                       forKey: ownerImageLinksKey)
        ownerDidChange(.replacement, valuesAt: IndexSet(integersIn: 0..<unfilteredCount),
                       forKey: ownerUnfilteredVariantsKey)
        ownerDidChange(.replacement, valuesAt: IndexSet(integersIn: 0..<filteredCount),
                       forKey: ownerFilteredVariantsKey)
    }

    /// Measured refilter (0x13acf4): the owner demands - [owner
    /// filter] (0x44aa20), [owner unfilter] (0x470c60), [owner
    /// filterEffective] (0x44aac0), [owner managedObjectContext] -
    /// then the context's
    /// evaluatePredicate:andItemPredicate:toMetadataOfVariantsInItems:
    /// (0x449620) over [self items]; the evaluation machinery is
    /// unported - the demands record.
    public internal(set) var refilterCalls = 0
    public func refilter() {
        refilterCalls += 1
        if let owner = owner as? MOCollection {
            _ = owner.filter()
            _ = owner.unfilter()
            _ = owner.filterEffective
        }
    }

    /// Measured ownerWillChangeValueForKey: (0x1397fc) /
    /// ownerDidChangeValueForKey: (0x139858): the
    /// ownerChangeNotificationsEnabled gate, then the owner's own
    /// notification.
    public func ownerWillChangeValue(forKey key: String) {
        if ownerChangeNotificationsEnabled {
            owner?.willChangeValue(forKey: key)
        }
    }

    public func ownerDidChangeValue(forKey key: String) {
        if ownerChangeNotificationsEnabled {
            owner?.didChangeValue(forKey: key)
        }
    }

    /// Measured ownerWillChange:valuesAtIndexes:forKey: (0x1398b4) /
    /// ownerDidChange:valuesAtIndexes:forKey: (0x13993c): the same
    /// gate over the at-indexes notifications.
    public func ownerWillChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        if ownerChangeNotificationsEnabled {
            owner?.willChange(change, valuesAt: indexes, forKey: key)
        }
    }

    public func ownerDidChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        if ownerChangeNotificationsEnabled {
            owner?.didChange(change, valuesAt: indexes, forKey: key)
        }
    }

    /// Measured selectedVariantsWillChange (0x1399c4) /
    /// selectedVariantsDidChange (0x139a00): the
    /// ownerSelectedVariantsKey notification.
    public func selectedVariantsWillChange() {
        ownerWillChangeValue(forKey: ownerSelectedVariantsKey)
    }

    public func selectedVariantsDidChange() {
        ownerDidChangeValue(forKey: ownerSelectedVariantsKey)
    }

    /// Measured compareVariantsWillChange (0x139b3c) /
    /// compareVariantsDidChange (0x139b78): the
    /// ownerCompareVariantsKey notification.
    public func compareVariantsWillChange() {
        ownerWillChangeValue(forKey: ownerCompareVariantsKey)
    }

    public func compareVariantsDidChange() {
        ownerDidChangeValue(forKey: ownerCompareVariantsKey)
    }

    /// Measured setSelectedVariantsWithRowIDs: (the m32 pending-reset
    /// flow's demand, 0x469fa0): the message lands on the with-selection
    /// accessor (IMP 0x13f878) - the port routes through the filtered
    /// accessor.
    public func setSelectedVariantsWithRowIDs(_ rowIDs: [Int64]) {
        filteredVariantsAccessor?.setSelectedVariantsWithRowIDs(rowIDs)
    }
}
