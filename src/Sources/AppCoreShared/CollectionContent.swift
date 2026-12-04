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

    /// Measured pick (0x45a840) - the image's picked variant (the
    /// remove family locates the link through it).
    var itemPick: CollectionContentItemBuilding? { get }

    /// Measured isImageCollapsed: (0x452780).
    func itemIsImageCollapsed(_ image: CollectionContentItemBuilding) -> Bool

    /// Measured path (0x459f00) - the image's path; the capture
    /// laws feed it to setPrimaryPath:.
    var itemPath: String? { get }

    /// Measured variantUUID (0x472a60) - the variant's UUID; the
    /// deferred capture bookkeeping keys on the pick's UUID.
    var itemVariantUUID: String? { get }

    /// Measured collectionLinks (0x443a00) - the item's collection
    /// links (the image's / the variant's inverse relationship);
    /// the link-rowid searches walk it.
    var itemCollectionLinks: [CollectionContentItemBuilding] { get }

    /// Measured temporaryStyleIsBeingApplied (0x46f8e0) - the
    /// variant's transient-style flag the m62 property-change
    /// family gates on.
    var itemTemporaryStyleIsBeingApplied: Bool { get }
}

public extension CollectionContentItemBuilding {
    var itemImage: CollectionContentItemBuilding? { nil }
    var itemCollection: CollectionContentItemBuilding? { nil }
    var itemVariants: [CollectionContentItemBuilding] { [] }
    var itemIndex: Int { 0 }
    /// Measured pick (0x45a840) - the image's picked variant; the
    /// remove family locates the link through it.
    var itemPick: CollectionContentItemBuilding? { nil }
    func itemIsImageCollapsed(_ image: CollectionContentItemBuilding) -> Bool { false }
    /// Measured path (0x459f00) - the image's path; the capture
    /// laws feed it to setPrimaryPath: (the m55 setter).
    var itemPath: String? { nil }
    /// Measured variantUUID (0x472a60) - the variant's UUID; the
    /// deferred capture bookkeeping keys on the pick's UUID.
    var itemVariantUUID: String? { nil }
    /// Measured collectionLinks (0x443a00) - the item's collection
    /// links (the image's / the variant's inverse relationship).
    var itemCollectionLinks: [CollectionContentItemBuilding] { [] }
    /// Measured temporaryStyleIsBeingApplied (0x46f8e0) - the
    /// variant's transient-style flag the m62 property-change
    /// family gates on.
    var itemTemporaryStyleIsBeingApplied: Bool { false }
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

    /// Measured shiftIndexesStartingAtIndex:by: (0x46ce00) over the
    /// accessor's index set - the insertion/removal shift the
    /// add/remove family's range blocks ride (0x13613c-family
    /// blocks).
    public func shiftIndexes(startingAt index: Int, by delta: Int) {
        guard delta != 0 else { return }
        var shifted = IndexSet()
        for member in indexes {
            shifted.insert(member >= index ? member + delta : member)
        }
        indexes = shifted
    }

    // MARK: - The variants-changed engine (milestone 41: 0x13d548/0x13d644/0x13d448/0x13d4c8)

    /// Measured variantIndexesWillChange:atIndexes:forKey:
    /// (0x13d448) / variantIndexesDidChange:atIndexes:forKey:
    /// (0x13d4c8): an EMPTY atIndexes skips the whole body;
    /// otherwise the passthrough to the content's
    /// ownerWillChange/ownerDidChange (the accessor's +8 ivar).
    public func variantIndexesWillChange(
        _ change: NSKeyValueChange, atIndexes: IndexSet, forKey key: String
    ) {
        guard !atIndexes.isEmpty else { return }
        content.ownerWillChange(change, valuesAt: atIndexes, forKey: key)
    }

    public func variantIndexesDidChange(
        _ change: NSKeyValueChange, atIndexes: IndexSet, forKey key: String
    ) {
        guard !atIndexes.isEmpty else { return }
        content.ownerDidChange(change, valuesAt: atIndexes, forKey: key)
    }

    /// Measured
    /// variantsChangedAtItemIndexes:forKey:includeItemIndexInFilter:
    /// (0x13d548): the index-set enumeration with the wrapper block
    /// (0x13d600) that first calls the include block, then hands the
    /// item index and the resulting flag to
    /// variantChangedAtItemIndex:forKey:includeItemIndexInFilter:.
    public func variantsChanged(
        atItemIndexes: IndexSet, forKey key: String,
        includeItemIndexInFilter: (Int) -> Bool
    ) {
        for itemIndex in atItemIndexes {
            variantChanged(
                atItemIndex: itemIndex, forKey: key,
                includeItemIndexInFilter: includeItemIndexInFilter(itemIndex))
        }
    }

    /// Measured variantChangedAtItemIndex:forKey:
    /// includeItemIndexInFilter: (0x13d644): a CONTAINED item with
    /// the include flag CLEAR leaves the index set - the RANK
    /// (indexOfIndex:) answers the removal bracket (change 3),
    /// then removeIndex: + updateMap, then the did bracket; an
    /// ABSENT item with the include flag SET joins the index set -
    /// the insertion bracket (change 2) rides the count of members
    /// strictly below the item index (countOfIndexesInRange:{0,
    /// indexLessThanIndex:} + 1, 0 on the empty set or when
    /// firstIndex >= the item index), then addIndex: + updateMap,
    /// then the did bracket; the two other combinations change
    /// nothing.
    public func variantChanged(
        atItemIndex: Int, forKey key: String, includeItemIndexInFilter: Bool
    ) {
        let contained = indexes.contains(atItemIndex)
        if contained && !includeItemIndexInFilter {
            guard let rank = Self.rank(of: atItemIndex, in: indexes) else { return }
            variantIndexesWillChange(.removal, atIndexes: IndexSet(integer: rank), forKey: key)
            indexes.remove(atItemIndex)
            updateMap()
            variantIndexesDidChange(.removal, atIndexes: IndexSet(integer: rank), forKey: key)
        } else if !contained && includeItemIndexInFilter {
            let rank = Self.countOfIndexes(indexes, below: atItemIndex)
            variantIndexesWillChange(.insertion, atIndexes: IndexSet(integer: rank), forKey: key)
            indexes.insert(atItemIndex)
            updateMap()
            variantIndexesDidChange(.insertion, atIndexes: IndexSet(integer: rank), forKey: key)
        }
    }

    /// The NSIndexSet indexOfIndex: the variant-changed engine
    /// rides (the rank of a member; nil when absent).
    static func rank(of index: Int, in set: IndexSet) -> Int? {
        set.contains(index) ? countOfIndexes(set, below: index) : nil
    }

    /// The NSIndexSet countOfIndexesInRange:{0, position} the
    /// engine rides (0x4451e0) - rendered over the range view.
    static func countOfIndexes(_ set: IndexSet, below position: Int) -> Int {
        var count = 0
        for range in set.rangeView {
            if range.lowerBound >= position { break }
            count += min(range.upperBound, position) - range.lowerBound
        }
        return count
    }

    /// The NSIndexSet shift the selection machinery renders over
    /// (shiftIndexesStartingAtIndex:by: 0x46ce00 - the IMP is not
    /// statically present in the bundle, the law is inferred from
    /// the call sites): the members at and above the start shift
    /// by the delta; a NEGATIVE delta consumes the window
    /// [index+delta, index) - the members inside leave with the
    /// consumed range (the removal paths pre-empt the window via
    /// removeIndexes:, so the add/remove family never meets the
    /// drop; the selection stash does).
    static func shift(_ set: IndexSet, startingAt index: Int, by delta: Int) -> IndexSet {
        guard delta != 0 else { return set }
        var shifted = IndexSet()
        for member in set {
            if member >= index {
                shifted.insert(member + delta)
            } else if member >= index + delta {
                continue
            } else {
                shifted.insert(member)
            }
        }
        return shifted
    }

    // MARK: - The delegation family (milestone 43: 0x13be64..0x13c810)

    /// The delegation demand records.
    public internal(set) var metadataValueDemandCalls = 0

    /// Measured indexOfRowID: (0x13be64): the passthrough with the
    /// accessor's OWN type and index set.
    public func indexOfRowID(_ rowID: UInt64?) -> Int {
        content.indexOfRowId(rowID, type: type, indexes: indexes)
    }

    /// Measured rowIDsAsIndexSet (0x13beb4): the fresh mutable index
    /// set; the content-level
    /// enumerateRowIDsWithOptions:usingBlock: (0x13c330 - the
    /// type/indexes over nil map) fills it with addIndex: per rowid
    /// (the ROWIDS are the index-set members).
    public func rowIDsAsIndexSet() -> IndexSet {
        var result = IndexSet()
        content.enumerateRowIDs(forType: type, indexes: indexes, map: nil) { rowid, _ in
            result.insert(Int(rowid))
        }
        return result
    }

    /// Measured rowIDsAtIndexesAsIndexSet: (0x13bf4c): the fresh
    /// set; per at-indexes member the content's
    /// rowIDAtIndex:type:map: (the accessor's OWN map) answers the
    /// rowid that joins the set.
    public func rowIDsAtIndexesAsIndexSet(_ atIndexes: IndexSet) -> IndexSet {
        var result = IndexSet()
        for index in atIndexes {
            result.insert(Int(content.rowID(at: index, type: type, map: map) ?? 0))
        }
        return result
    }

    /// Measured rowIDAtIndex: (0x13c068): the content's
    /// rowIDAtIndex:type:map: with the accessor's OWN type and map
    /// (the ldp x3,x4,[+0x18] pair).
    public func rowID(at index: Int) -> UInt64? {
        content.rowID(at: index, type: type, map: map)
    }

    /// Measured rowIDsAtIndexes: (0x13c0b8): the array of the
    /// per-member rowIDAtIndex:type:map: values.
    public func rowIDs(at atIndexes: IndexSet) -> [UInt64] {
        var result: [UInt64] = []
        for index in atIndexes {
            result.append(content.rowID(at: index, type: type, map: map) ?? 0)
        }
        return result
    }

    /// Measured rowIDs (0x13c1fc): the array over the full
    /// enumerateRowIDsWithOptions: walk (the nil map).
    public func rowIDs() -> [UInt64] {
        var result: [UInt64] = []
        content.enumerateRowIDs(forType: type, indexes: indexes, map: nil) { rowid, _ in
            result.append(rowid)
        }
        return result
    }

    /// Measured enumerateRowIDsAtIndexes:withOptions:usingBlock:
    /// (0x13c2d0): the at-indexes PARAMETER IS NEVER SAVED - the
    /// measured body loads the accessor's OWN index set instead
    /// (the ldp x3,x2,[+0x10] overwrites the incoming x2) and rides
    /// the accessor's own map.
    public func enumerateRowIDs(
        atIndexes: IndexSet, withOptions options: NSEnumerationOptions,
        usingBlock block: (UInt64, inout ObjCBool) -> Void
    ) {
        content.enumerateRowIDs(
            forType: type, indexes: indexes, map: map,
            withOptions: options, usingBlock: block)
    }

    /// Measured enumerateRowIDsWithOptions:usingBlock: (0x13c330):
    /// the content's enumerateRowIDsForType: over the accessor's
    /// index set with the map NIL (the measured x4 = 0).
    public func enumerateRowIDs(
        withOptions options: NSEnumerationOptions,
        usingBlock block: (UInt64, inout ObjCBool) -> Void
    ) {
        content.enumerateRowIDs(
            forType: type, indexes: indexes, map: nil,
            withOptions: options, usingBlock: block)
    }

    /// Measured allObjects (0x13c390): the content's
    /// objectsAtIndexes:type:map: over the accessor's index set
    /// with the map NIL.
    public func allObjects() -> [BaseObject] {
        content.objects(at: indexes, type: type, map: nil)
    }

    /// Measured countByEnumeratingWithState:objects:count:
    /// (0x13c3dc): the content's fast enumeration with the
    /// accessor's index set and type.
    public func countByEnumerating(
        _ state: UnsafeMutablePointer<NSFastEnumerationState>,
        objects buffer: AutoreleasingUnsafeMutablePointer<AnyObject?>,
        count capacity: Int
    ) -> Int {
        content.countByEnumerating(
            state, objects: buffer, count: capacity, indexes: indexes, type: type)
    }

    /// Measured indexOfObject: (0x13c444): a nil object falls to
    /// the rowid path (the nil rowid answers NSNotFound); a
    /// non-nil object must pass the class check (the 0x669b30
    /// classref, the m:1863 assert) then [self indexOfRowID:[object
    /// rowid]] - the rowid surface rides the item-building protocol
    /// (the MO-level getter 0x45f680).
    public func indexOfObject(_ object: BaseObject?) -> Int {
        if let object, !(object is CollectionContentItemBuilding) {
            assertionFailure(
                "the object class is not the expected base (MOCollectionContent.m:1863, 0x5d3460)")
        }
        return indexOfRowID((object as? CollectionContentItemBuilding)?.rowid)
    }

    /// Measured _setValue:forKeyPath:ofObjectAtIndex: (0x13c540):
    /// the object at the index takes the KVC set.
    public func _setValue(
        _ value: Any?, forKeyPath keyPath: String, ofObjectAtIndex index: Int
    ) {
        object(at: index)?.setValue(value, forKeyPath: keyPath)
    }

    /// Measured _valueForKey:ofObjectAtIndex: (0x13c5bc): the KVC
    /// get on the object at the index.
    public func _valueForKey(_ key: String, ofObjectAtIndex index: Int) -> Any? {
        object(at: index)?.value(forKey: key)
    }

    /// Measured _valueForKeyPath:ofObjectAtIndex: (0x13c630): the
    /// "basic_rating" key path routes to the owner context's
    /// metadataValueForVariantWithRowID:forKey: (0x456c40 - the
    /// metadata engine is unported, the demand records and nil
    /// answers); any other key path rides the plain KVC.
    public func _valueForKeyPath(_ keyPath: String, ofObjectAtIndex index: Int) -> Any? {
        let isMetadata = keyPath == "basic_rating"
        let target = object(at: index)
        if isMetadata {
            metadataValueDemandCalls += 1
            return nil
        }
        return target?.value(forKeyPath: keyPath)
    }

    /// Measured objectAtIndex: (0x13c6fc): the content's
    /// objectAtIndex:type:map: with the accessor's OWN map.
    public func object(at index: Int) -> BaseObject? {
        content.object(at: index, type: type, map: map)
    }

    /// Measured objectsAtIndexes: (0x13c754): the content's
    /// objectsAtIndexes:type:map: with the accessor's OWN map.
    public func objects(at atIndexes: IndexSet) -> [BaseObject] {
        content.objects(at: atIndexes, type: type, map: map)
    }

    /// Measured description (0x13c7bc): the count over the format
    /// string at 0x5eb00.
    override public var description: String {
        "<\(type): \(count()) entries>"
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

    /// Measured variantsDidChange:atItemIndexes:
    /// forImageLinkAtIndex: (0x13c840): the next link start
    /// (indexGreaterThanIndex: over the link set, NSNotFound
    /// returns) shifts by the at-indexes count - POSITIVE for an
    /// insertion, NEGATIVE for a removal - then updateMap; the other
    /// changes raise.
    public func variantsDidChange(
        _ change: NSKeyValueChange, atItemIndexes: IndexSet, forImageLinkAtIndex linkIndex: Int
    ) {
        guard let next = indexes.integerGreaterThan(linkIndex) else { return }
        switch change {
        case .insertion:
            shiftIndexes(startingAt: next, by: atItemIndexes.count)
        case .removal:
            shiftIndexes(startingAt: next, by: -atItemIndexes.count)
        default:
            assertionFailure(
                "the change is not insertion/removal (0x13c8f0)")
            return
        }
        updateMap()
    }

    /// Measured firstImageLink (0x13c96c): the [self count] guard
    /// - an empty accessor answers nil; else imageLinkAtIndex: at
    /// 0 (the same law the variants accessor renders:
    /// firstVariant 0x13d7cc).
    public func firstImageLink() -> BaseObject? {
        count() == 0 ? nil : imageLink(at: 0)
    }

    /// Measured lastImageLink (0x13c9a4): the same count guard;
    /// imageLinkAtIndex: at count - 1 (lastVariant 0x13d804).
    public func lastImageLink() -> BaseObject? {
        let total = count()
        return total == 0 ? nil : imageLink(at: total - 1)
    }

    /// Measured imageLinkAtIndex: (0x13c9e4): the rethinned base
    /// objectAtIndex: - [[self content] objectAtIndex:index
    /// type:self.type map:self.map] (the ldp x3,x4,[+0x18] pair;
    /// variantAtIndex: 0x13d844 is the same rethin).
    public func imageLink(at index: Int) -> BaseObject? {
        object(at: index)
    }

    /// Measured imageLinksAtIndexes: (0x13ca3c): the rethinned base
    /// objectsAtIndexes: - [[self content] objectsAtIndexes:indexes
    /// type:self.type map:self.map], the same law the variants
    /// accessor renders (variantsAtIndexes: 0x13d89c).
    public func imageLinks(at indexes: IndexSet) -> [BaseObject] {
        objects(at: indexes)
    }

    /// Measured indexOfImageLink: (0x13caa4): NO nil guard (the
    /// nil link's rowid msgSend answers 0, a rowid never in the
    /// list) - the link's rowid takes the base indexOfRowID:
    /// (the POSITION in the content's item list, scoped to the
    /// accessor's own type and index set), then the two-level
    /// tail ranks that position within the accessor's index set
    /// ([[self indexes] indexOfIndex:], 0x44f340) - the answer is
    /// the ACCESSOR's ordinal, not the item position.
    public func indexOfImageLink(_ link: BaseObject?) -> Int {
        let position = indexOfRowID((link as? CollectionContentItemBuilding)?.rowid)
        return Self.rank(of: position, in: indexes) ?? NSNotFound
    }

    /// Measured containsImageLink: (0x13cadc): the indexOfImageLink:
    /// answer compared against NSNotFound (the cset ne).
    public func containsImageLink(_ link: BaseObject?) -> Bool {
        indexOfImageLink(link) != NSNotFound
    }

    /// Measured allImageLinks (0x13cafc): the pure tail-jump to the
    /// base allObjects (0x13c390) - the ordered-set contents.
    public func allImageLinks() -> [BaseObject] {
        allObjects()
    }

    /// Measured images (0x13cb00): the content's
    /// imagesAtIndexes:map: over the accessor's OWN index set with
    /// the map NIL (the literal 0 at 0x13cb20 - NOT the
    /// accessor's map).
    public func images() -> [BaseObject] {
        content.images(atIndexes: indexes, map: nil)
    }

    /// Measured rowIDsOfPickedImages (0x13cb4c): the content's
    /// rowIDsAtIndexes:type:map: over the accessor's own index set
    /// with the type 1 (the image rowids, data[1]) and the map
    /// NIL - the seam the m69 manual-sort family rides.
    public func rowIDsOfPickedImages() -> [UInt64] {
        content.rowIDs(at: indexes, type: 1, map: nil)
    }

    /// Measured variants (0x13cb9c): the FRESH
    /// indexSetWithIndexesInRange:{0, [content count]} (the
    /// classref 0x669920) covers the WHOLE content - the type-2
    /// objectsAtIndexes:type:map: with the map nil answers the
    /// content's FULL variant list, not the accessor's slice.
    public func variants() -> [BaseObject] {
        content.objects(at: IndexSet(integersIn: 0..<content.count()), type: 2, map: nil)
    }

    /// Measured collapseImageLinkAtIndex: (0x13cc30): the content's
    /// collapseImageLinkAtIndex:map: with the accessor's OWN map
    /// (the +0x20 ivar load) - the m41 index-level law.
    public func collapseImageLink(at index: Int) {
        content.collapseImageLink(at: index, map: map)
    }

    /// Measured collapseImageLink: (0x13cc74): the link's rowid
    /// takes the base indexOfRowID: (the item position), then the
    /// content's collapseImageLinkAtIndex:map: with the map NIL
    /// (the literal 0 at 0x13ccac - unlike the atIndex pair) - the
    /// m59 ancestor loop of setImage:collapsed: sends this per
    /// collection level.
    public func collapseImageLink(_ link: BaseObject?) {
        let position = indexOfRowID((link as? CollectionContentItemBuilding)?.rowid)
        content.collapseImageLink(at: position, map: nil)
    }

    /// Measured expandImageLinkAtIndex: (0x13ccc4): the content's
    /// expandImageLinkAtIndex:map: with the accessor's OWN map.
    public func expandImageLink(at index: Int) {
        content.expandImageLink(at: index, map: map)
    }

    /// Measured expandImageLink: (0x13cd08): the same
    /// rowid-position + NIL-map law as collapseImageLink: - the
    /// m59 ancestor loop's expand per collection level.
    public func expandImageLink(_ link: BaseObject?) {
        let position = indexOfRowID((link as? CollectionContentItemBuilding)?.rowid)
        content.expandImageLink(at: position, map: nil)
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
    /// chains ride ([list images], 0x44e5e0) - the measured law
    /// (0x13dac4) forwards to the content seam below.
    public func images() -> [BaseObject] {
        content.images(atIndexes: indexes, map: nil)
    }

    /// Measured imageLinkAtIndex: (0x13d9b8): the content's
    /// objectAtIndex:type:map: with the LITERAL type 0 (the link
    /// objects, NOT the accessor's own type 2) and the accessor's
    /// OWN map.
    public func imageLink(at index: Int) -> BaseObject? {
        content.object(at: index, type: 0, map: map)
    }

    /// Measured imageLinks (0x13da14): the content's
    /// imageLinksForVariantsAtIndexes:map: over the accessor's own
    /// index set with the map NIL (the literal 0 at 0x13da34 - the
    /// dedup twin of the m59 images family).
    public func imageLinks() -> [BaseObject] {
        content.imageLinksForVariants(atIndexes: indexes, map: nil)
    }

    /// Measured variantsForImageLinkAtIndex:imageLink:
    /// (0x13da60): the content's
    /// variantsForImageLinkAtIndex:indexes:map:imageInCollection:
    /// threading the accessor's OWN index set and map with the
    /// caller's out-param - the content resolves the link at the
    /// index and stores it when the pointer is non-nil.
    public func variantsForImageLink(
        at index: Int, imageLink out: AutoreleasingUnsafeMutablePointer<BaseObject?>?
    ) -> [BaseObject] {
        content.variantsForImageLink(
            at: index, indexes: indexes, map: map, imageInCollection: out)
    }

    /// Measured initWithContent: (the 0x13d794 trampoline): [super
    /// initWithContent:content type:2].
    init(content: CollectionContent) {
        super.init(content: content, type: 2)
    }

    /// Measured allVariants (0x13d95c): the pure tail-jump to the
    /// base allObjects - the content's objectsAtIndexes:type:map:
    /// over the accessor's index set with the nil map.
    public func allVariants() -> [Any] {
        allObjects()
    }

    /// Measured firstVariant (0x13d7cc): the [self count] guard - an
    /// empty accessor answers nil; else the base objectAtIndex: at
    /// 0 (0x13d7ec).
    public func firstVariant() -> BaseObject? {
        count() == 0 ? nil : object(at: 0)
    }

    /// Measured lastVariant (0x13d804): the same count guard; the
    /// base objectAtIndex: at count - 1 (0x13d824).
    public func lastVariant() -> BaseObject? {
        let total = count()
        return total == 0 ? nil : object(at: total - 1)
    }

    /// Measured variantAtIndex: (0x13d844): the rethinned base
    /// objectAtIndex: - [[self content] objectAtIndex:index
    /// type:self.type map:self.map].
    public func variant(at index: Int) -> BaseObject? {
        object(at: index)
    }

    /// Measured variantsAtIndexes: (0x13d89c): the rethinned base
    /// objectsAtIndexes: - [[self content] objectsAtIndexes:indexes
    /// type:self.type map:self.map].
    public func variants(at indexes: IndexSet) -> [BaseObject] {
        objects(at: indexes)
    }

    /// Measured variantsInRange: (0x13d904): the fresh
    /// indexSetWithIndexesInRange: (classref 0x669920) feeds
    /// variantsAtIndexes:.
    public func variants(in range: NSRange) -> [BaseObject] {
        variants(at: NSIndexSet(indexesIn: range) as IndexSet)
    }

    /// Measured indexOfVariant: (0x13d960): a NIL variant answers
    /// NSNotFound directly (the 0x7fffffffffffffff mov at
    /// 0x13d990); else the variant's rowid feeds the tail-jump to
    /// the base indexOfRowID: (NO class check - unlike
    /// indexOfObject:).
    public func indexOfVariant(_ variant: BaseObject?) -> Int {
        guard let variant else { return NSNotFound }
        return indexOfRowID((variant as? CollectionContentItemBuilding)?.rowid)
    }

    /// Measured containsVariant: (0x13d998): the indexOfVariant:
    /// answer compared against NSNotFound (the cset ne).
    public func containsVariant(_ variant: BaseObject?) -> Bool {
        indexOfVariant(variant) != NSNotFound
    }

    // MARK: - The variant-change engine (milestone 44: 0x13cd58/0x13d208)

    /// The measured _changingFilteredItemIndexes ivar (offset 48):
    /// the item-space stash of the changing members.
    public private(set) var changingFilteredItemIndexes: IndexSet?

    /// The measured _changingFilteredIndexes ivar (offset 56): the
    /// rank-space translation riding the owner bracket.
    public private(set) var changingFilteredIndexes: IndexSet?

    /// Measured variantsWillChange:atItemIndexes:forKey:
    /// forImageLinkAtIndex:includeItemIndexInFilter: (0x13cd58): a
    /// non-nil item stash trips the m:2001 assert; an EMPTY
    /// at-indexes returns before any work; both stashes are fresh;
    /// an INSERTION fills the item stash through the include block
    /// (a nil block includes EVERY index); a REMOVAL fills it with
    /// the CONTAINED members only; the RANK TRANSLATION interleaves
    /// the changing members with the existing set - the boundary
    /// starts at the first existing member at/after the link index
    /// (indexGreaterThanOrEqualToIndex:), the rank at the count of
    /// members below it, each changing member past the boundary
    /// advances the boundary consuming a rank, each member lands at
    /// the running rank; then the base
    /// variantIndexesWillChange:atIndexes:forKey: bracket fires over
    /// the RANK stash (the With_Selection override intercepts).
    public func variantsWillChange(
        _ change: NSKeyValueChange, atItemIndexes: IndexSet, forKey key: String,
        forImageLinkAtIndex linkIndex: Int,
        includeItemIndexInFilter: ((Int, inout ObjCBool) -> Bool)?
    ) {
        if changingFilteredItemIndexes != nil {
            assertionFailure(
                "the changing filtered stash is already set (MOCollectionContent.m:2001, 0x5d4fe0)")
        }
        guard !atItemIndexes.isEmpty else { return }
        var itemStash = IndexSet()
        switch change {
        case .insertion:
            for index in atItemIndexes {
                var stop = ObjCBool(false)
                if let include = includeItemIndexInFilter, !include(index, &stop) {
                    continue
                }
                itemStash.insert(index)
            }
        case .removal:
            for index in atItemIndexes where indexes.contains(index) {
                itemStash.insert(index)
            }
        default:
            assertionFailure(
                "the change is not insertion/removal (0x13d04c)")
        }
        var rankStash = IndexSet()
        if !itemStash.isEmpty {
            // A NSNotFound boundary (no existing member at/after the
            // link index) lands every member at the running rank -
            // the append case.
            let start = indexes.integerGreaterThanOrEqualTo(linkIndex) ?? NSNotFound
            var boundary = start
            var rank = Self.countOfIndexes(indexes, below: start)
            for member in itemStash {
                while member > boundary {
                    boundary = indexes.integerGreaterThan(boundary) ?? NSNotFound
                    rank += 1
                }
                rankStash.insert(rank)
                rank += 1
            }
        }
        changingFilteredItemIndexes = itemStash
        changingFilteredIndexes = rankStash
        variantIndexesWillChange(change, atIndexes: rankStash, forKey: key)
    }

    /// Measured variantsDidChange:atItemIndexes:forKey:
    /// forImageLinkAtIndex:includeItemIndexInFilter: (0x13d208): an
    /// EMPTY at-indexes returns; the item stash must be set (the
    /// m:2079 assert) with the rank stash; an INSERTION
    /// forward-shifts the index set over the item-stash ranges
    /// (ascending) then unions the stash; a REMOVAL subtracts the
    /// stash then inverse-shifts over the ranges (descending); then
    /// updateMap; the base variantIndexesDidChange:atIndexes:
    /// forKey: bracket fires over the RANK stash (the With_Selection
    /// override intercepts); both stashes clear.
    public func variantsDidChange(
        _ change: NSKeyValueChange, atItemIndexes: IndexSet, forKey key: String,
        forImageLinkAtIndex linkIndex: Int,
        includeItemIndexInFilter: ((Int, inout ObjCBool) -> Bool)?
    ) {
        guard !atItemIndexes.isEmpty else { return }
        guard let itemStash = changingFilteredItemIndexes,
              let rankStash = changingFilteredIndexes else {
            assertionFailure(
                "the changing stashes are missing (MOCollectionContent.m:2079, 0x5d4fe0)")
            return
        }
        switch change {
        case .insertion:
            for range in itemStash.rangeView {
                shiftIndexes(startingAt: range.lowerBound, by: range.count)
            }
            indexes.formUnion(itemStash)
        case .removal:
            indexes.subtract(itemStash)
            for range in itemStash.rangeView.reversed() {
                shiftIndexes(startingAt: range.upperBound, by: -range.count)
            }
        default:
            assertionFailure(
                "the change is not insertion/removal (0x13d398)")
        }
        updateMap()
        variantIndexesDidChange(change, atIndexes: rankStash, forKey: key)
        changingFilteredItemIndexes = nil
        changingFilteredIndexes = nil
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
    /// selectedIndexesInternal 0x13f008 - the measured pair are the
    /// SAME raw-ivar getter).
    public internal(set) var selectedIndexes: IndexSet = []

    /// The measured _compareVariants ivar store (the offset-0x1c0
    /// slot): the compare LIST is the store - the compare INDEXES
    /// DERIVE (compareVariantsIndexes 0x13f168 builds the fresh set
    /// per call).
    public internal(set) var compareVariantsList: [BaseObject] = []
    public internal(set) var setCompareVariantsCalls = 0

    /// The CapabilitiesManager multi-compare feature demand
    /// ([[CapabilitiesManager shared] hasFeature:0x67657243], the
    /// classref 0x669848 + selrefs 0x46c9a0/0x44cda0): the manager
    /// is unported - the demand records and the benign default
    /// answers PRESENT (a multi-compare list survives).
    public internal(set) var compareFeatureDemandCalls = 0
    private var compareFeaturePresent: Bool {
        compareFeatureDemandCalls += 1
        return true
    }

    /// Measured selectedVariants (0x13f38c): the LAST-INDEX range
    /// raise over the selection (the bounds family, the cstring
    /// 0x4cd79f), then [self variantsAtIndexes:[self
    /// selectedIndexes]] - the m46 type-2 ride.
    public func selectedVariants() -> [Any] {
        if let last = selectedIndexes.last, last >= count() {
            raiseBounds(
                "-[__Collection_Content_Variants_With_Selection__ selectedVariants]",
                indexes: selectedIndexes, count: count())
        }
        return variants(at: selectedIndexes)
    }

    /// Measured setSelectedVariants: (0x13f4d8): the collect loop
    /// (per object indexOfVariant:, NSNotFound skips) into the
    /// fresh mutable index set, then the forward to
    /// setSelectedIndexes:.
    public func setSelectedVariants(_ variants: [Any]) {
        var collected = IndexSet()
        for variant in variants {
            let idx = indexOfVariant(variant as? BaseObject)
            if idx != NSNotFound {
                collected.insert(idx)
            }
        }
        setSelectedIndexes(collected)
    }

    /// Measured compareVariants (0x13f62c): a compare list of TWO
    /// OR MORE without the multi-compare feature collapses to the
    /// FIRST OBJECT ONLY (the firstObject single-element array);
    /// else the raw list.
    public func compareVariants() -> [Any] {
        if compareVariantsList.count >= 2 && !compareFeaturePresent {
            return Array(compareVariantsList.prefix(1))
        }
        return compareVariantsList.map { $0 }
    }

    /// Measured setCompareVariants: (0x13f728): a list of TWO OR
    /// MORE without the multi-compare feature COLLAPSES to the
    /// first object (arrayWithObjects:count:1); the isEqualToArray:
    /// NO-OP (an identical list never brackets); else the
    /// content's compareVariantsWillChange, the store, the
    /// compareVariantsDidChange.
    public func setCompareVariants(_ variants: [BaseObject]) {
        setCompareVariantsCalls += 1
        var effective = variants
        if variants.count >= 2 && !compareFeaturePresent {
            effective = Array(variants.prefix(1))
        }
        if compareVariantsList == effective { return }
        content.compareVariantsWillChange()
        compareVariantsList = effective
        content.compareVariantsDidChange()
    }

    /// Measured compareVariantsIndexes (0x13f168): the DERIVED
    /// getter - the collect loop over [self compareVariants] (per
    /// object indexOfVariant:, NSNotFound skips) into the fresh
    /// mutable index set.
    public func compareVariantsIndexes() -> IndexSet {
        var collected = IndexSet()
        for variant in compareVariantsList {
            let idx = indexOfVariant(variant)
            if idx != NSNotFound {
                collected.insert(idx)
            }
        }
        return collected
    }

    /// Measured setCompareVariantsIndexes: (0x13f298): the
    /// LAST-INDEX range raise, then the index set CONVERTS to the
    /// object list over variantsAtIndexes: and rides
    /// setCompareVariants:.
    public func setCompareVariantsIndexes(_ indexes: IndexSet) {
        if let last = indexes.last, last >= count() {
            raiseBounds(
                "-[__Collection_Content_Variants_With_Selection__ setCompareVariantsIndexes:]",
                indexes: indexes, count: count())
            return
        }
        setCompareVariants(variants(at: indexes))
    }

    /// Measured setCompareVariantsWithRowIDs: (0x13f9d4): the fast
    /// enumeration over the rowID array (per NSNumber
    /// unsignedLongLongValue -> the base indexOfRowID:, NSNotFound
    /// skips) into the fresh index set, then the forward to
    /// setCompareVariantsIndexes:.
    public func setCompareVariantsWithRowIDs(_ rowIDs: [Int64]) {
        var collected = IndexSet()
        for rowID in rowIDs {
            let idx = indexOfRowID(UInt64(bitPattern: rowID))
            if idx != NSNotFound {
                collected.insert(idx)
            }
        }
        setCompareVariantsIndexes(collected)
    }

    /// Measured selectedImages (0x13fb30): the selection count
    /// EQUALS the accessor count -> [self images] (the full
    /// surface); the SPARSE selection -> [[self content]
    /// imagesForVariantsAtIndexes:[self selectedIndexes]
    /// map:[self map]] (the type-1 dedup).
    public func selectedImages() -> [BaseObject] {
        if selectedIndexes.count == count() {
            return images()
        }
        return content.imagesForVariants(atIndexes: selectedIndexes, map: map)
    }

    /// Measured shiftIndexesStartingAtIndex:by: over the internal
    /// selection (the selectedIndexesInternal shift block
    /// 0x1361dc): the add family shifts the selection with the
    /// filtered-space insertion ranges.
    public func shiftSelectedIndexes(startingAt index: Int, by delta: Int) {
        guard delta != 0 else { return }
        var shifted = IndexSet()
        for member in selectedIndexes {
            shifted.insert(member >= index ? member + delta : member)
        }
        selectedIndexes = shifted
    }

    // MARK: - The variant-index change overrides (milestone 41: 0x13db50/0x13dd60)

    /// The measured _nextSelectedIndexes ivar (offset 0x48): the
    /// pending-selection stash the removal will-bracket copies.
    public private(set) var nextSelectedIndexes: IndexSet?

    /// Measured override variantIndexesWillChange:atIndexes:forKey:
    /// (0x13db50): a non-nil pending stash trips the m:2235 assert;
    /// an EMPTY atIndexes returns before the super call; the super
    /// runs first, then an INSERTION returns - only the
    /// removal/replace changes stash the mutable copy of the
    /// selection and reverse-shift the stash over the at-indexes
    /// ranges (enumerateRangesWithOptions:2, the block 0x13dd44:
    /// shift (loc+len) by -len). The invalid changes raise.
    override public func variantIndexesWillChange(
        _ change: NSKeyValueChange, atIndexes: IndexSet, forKey key: String
    ) {
        if nextSelectedIndexes != nil {
            assertionFailure(
                "the pending selection is already stashed (MOCollectionContent.m:2235, 0x5eb40)")
        }
        guard !atIndexes.isEmpty else { return }
        super.variantIndexesWillChange(change, atIndexes: atIndexes, forKey: key)
        switch change {
        case .insertion:
            return
        case .removal, .replacement:
            var next = selectedIndexes
            for range in atIndexes.rangeView.reversed() {
                next = Self.shift(next, startingAt: range.upperBound, by: -range.count)
            }
            nextSelectedIndexes = next
        default:
            assertionFailure(
                "the variant-index change is not insertion/removal/replace (0x13dcec)")
        }
    }

    /// Measured override variantIndexesDidChange:atIndexes:forKey:
    /// (0x13dd60): an EMPTY atIndexes returns before the super
    /// call; the work runs BEFORE the super and the pending-stash
    /// clear - an INSERTION forward-shifts the selection over the
    /// at-indexes ranges (enumerateRangesUsingBlock:, the block
    /// 0x13df34: shift loc by len); a removal/replace replaces the
    /// selection with the stash when the stash count dropped
    /// (with the selectedVariantsDidChange) or when the stash's
    /// lastIndex is below the selection's (silently); the invalid
    /// changes raise.
    override public func variantIndexesDidChange(
        _ change: NSKeyValueChange, atIndexes: IndexSet, forKey key: String
    ) {
        guard !atIndexes.isEmpty else { return }
        switch change {
        case .insertion:
            for range in atIndexes.rangeView {
                selectedIndexes = Self.shift(
                    selectedIndexes, startingAt: range.lowerBound, by: range.count)
            }
        case .removal, .replacement:
            let selectedLast = selectedIndexes.last
            if let next = nextSelectedIndexes {
                if next.count < selectedIndexes.count {
                    selectedIndexes = next
                    content.selectedVariantsDidChange()
                } else if (next.last ?? -1) < (selectedLast ?? -1) {
                    selectedIndexes = next
                }
            }
        default:
            assertionFailure(
                "the variant-index change is not insertion/removal/replace (0x13de78)")
        }
        nextSelectedIndexes = nil
        super.variantIndexesDidChange(change, atIndexes: atIndexes, forKey: key)
    }

    /// The compare-variants surface the MOCollection compareVariants
    /// chain rides: the measured list getter with the feature gate
    /// (0x13f62c, ported above). The m35-era [Int64] rowIDs(at:)
    /// shadow over the carried variants array is REMOVED - the
    /// With_Selection class carries NO rowIDsAtIndexes: override in
    /// the binary (the class dump lists none between 0x13db50 and
    /// 0x13fbf0), so the BASE's measured law 0x13c0b8 (the per-member
    /// content rowIDAtIndex:type:map: values) inherits.

    /// Measured setSelectedVariantsWithRowIDs: (0x13f878): the
    /// rowID fast enumeration (per NSNumber unsignedLongLongValue
    /// -> the BASE indexOfRowID: over the accessor's own type and
    /// index set, NSNotFound skips) into the fresh index set, then
    /// the forward to setSelectedIndexes: - the m32 stand-in
    /// scanned the carried variants array instead.
    public func setSelectedVariantsWithRowIDs(_ rowIDs: [Int64]) {
        var collected = IndexSet()
        for rowID in rowIDs {
            let idx = indexOfRowID(UInt64(bitPattern: rowID))
            if idx != NSNotFound {
                collected.insert(idx)
            }
        }
        setSelectedIndexes(collected)
    }

    // MARK: - The select/deselect family (milestone 47: 0x13dfe0..0x13f168)

    /// The measured range-raise laws: the original raises
    /// NSRangeException with the NSArray bounds messages ("%s index
    /// %ld beyond bounds for empty array" 0x5d4e80 / "%s index %ld
    /// beyond bounds [0..%lu]" 0x5d4ea0 over the method cstring
    /// 0x4cd62d; the index-set flavors 0x5d4f00/0x5d4f20 over
    /// 0x4cd6bf/0x4cd70c) - the port documents the trap with the
    /// measured message.
    private func raiseBounds(_ method: String, index: Int, count: Int) {
        if count == 0 {
            assertionFailure(
                "\(method) index \(index) beyond bounds for empty array")
        } else {
            assertionFailure(
                "\(method) index \(index) beyond bounds [0..\(count - 1)]")
        }
    }

    private func raiseBounds(_ method: String, indexes: IndexSet, count: Int) {
        if count == 0 {
            assertionFailure(
                "\(method) indexes \(indexes) beyond bounds for empty array")
        } else {
            assertionFailure(
                "\(method) indexes \(indexes) beyond bounds [0..\(count - 1)]")
        }
    }

    /// Measured selectVariantAtIndex: (0x13dfe0): the range raise
    /// (index >= [self count]), then the ALREADY-SELECTED no-op,
    /// then the indexSetWithIndex: forward to
    /// selectVariantsAtIndexes:.
    public func selectVariant(at index: Int) {
        if index >= count() {
            raiseBounds(
                "-[__Collection_Content_Variants_With_Selection__ selectVariantAtIndex:]",
                index: index, count: count())
            return
        }
        if selectedIndexes.contains(index) { return }
        selectVariants(at: IndexSet(integer: index))
    }

    /// Measured selectVariantsAtIndexes: (0x13e0f0): an EMPTY
    /// at-indexes returns before any bracket; else the content's
    /// selectedVariantsWillChange, the in-place addIndexes: over
    /// the _selectedIndexes ivar, then selectedVariantsDidChange.
    public func selectVariants(at indexes: IndexSet) {
        guard !indexes.isEmpty else { return }
        content.selectedVariantsWillChange()
        selectedIndexes.formUnion(indexes)
        content.selectedVariantsDidChange()
    }

    /// Measured deselectVariantAtIndex: (0x13e170): the range raise,
    /// then the NOT-CONTAINED no-op (the mirror of the select), then
    /// the indexSetWithIndex: forward to
    /// deselectVariantsAtIndexes:.
    public func deselectVariant(at index: Int) {
        if index >= count() {
            raiseBounds(
                "-[__Collection_Content_Variants_With_Selection__ deselectVariantAtIndex:]",
                index: index, count: count())
            return
        }
        if !selectedIndexes.contains(index) { return }
        deselectVariants(at: IndexSet(integer: index))
    }

    /// Measured deselectVariantsAtIndexes: (0x13e280): an EMPTY
    /// at-indexes returns before any work; the whole-set LAST-INDEX
    /// range raise ([atIndexes lastIndex] >= [self count]); else
    /// the will bracket, the in-place removeIndexes:, the did
    /// bracket.
    public func deselectVariants(at indexes: IndexSet) {
        guard !indexes.isEmpty else { return }
        if let last = indexes.last, last >= count() {
            raiseBounds(
                "-[__Collection_Content_Variants_With_Selection__ deselectVariantsAtIndexes:]",
                indexes: indexes, count: count())
            return
        }
        content.selectedVariantsWillChange()
        selectedIndexes.subtract(indexes)
        content.selectedVariantsDidChange()
    }

    /// Measured selectVariant: (0x13e398): the indexOfVariant:
    /// answer; NSNotFound returns; else the tail-jump to
    /// selectVariantAtIndex:.
    public func selectVariant(_ variant: BaseObject?) {
        let idx = indexOfVariant(variant)
        guard idx != NSNotFound else { return }
        selectVariant(at: idx)
    }

    /// Measured selectVariants: (0x13e3d8): the fast enumeration
    /// collects every object's indexOfVariant: answer (NSNotFound
    /// skips) into a fresh mutable index set, then the forward to
    /// selectVariantsAtIndexes:.
    public func selectVariants(_ variants: [Any]) {
        var collected = IndexSet()
        for variant in variants {
            let idx = indexOfVariant(variant as? BaseObject)
            if idx != NSNotFound {
                collected.insert(idx)
            }
        }
        selectVariants(at: collected)
    }

    /// Measured deselectVariant: (0x13e52c): the EMPTY-SELECTION
    /// early-out (a nothing-selected content has nothing to
    /// deselect), then the indexOfVariant: answer (NSNotFound
    /// returns), then the forward to deselectVariantAtIndex:.
    public func deselectVariant(_ variant: BaseObject?) {
        guard !selectedIndexes.isEmpty else { return }
        let idx = indexOfVariant(variant)
        guard idx != NSNotFound else { return }
        deselectVariant(at: idx)
    }

    /// Measured deselectVariants: (0x13e5ac): the same
    /// EMPTY-SELECTION early-out, then the collect loop, then the
    /// forward to deselectVariantsAtIndexes:.
    public func deselectVariants(_ variants: [Any]) {
        guard !selectedIndexes.isEmpty else { return }
        var collected = IndexSet()
        for variant in variants {
            let idx = indexOfVariant(variant as? BaseObject)
            if idx != NSNotFound {
                collected.insert(idx)
            }
        }
        deselectVariants(at: collected)
    }

    /// Measured selectAll (0x13e730): the fresh
    /// indexSetWithIndexesInRange:{0, count} feeds
    /// setSelectedIndexes:.
    public func selectAll() {
        setSelectedIndexes(IndexSet(integersIn: 0..<count()))
    }

    /// Measured deselectAll (0x13e784): the empty class-method index
    /// set feeds setSelectedIndexes:.
    public func deselectAll() {
        setSelectedIndexes(IndexSet())
    }

    /// Measured invertSelection (0x13e7c8): the full-range index set
    /// MINUS the current selection (removeIndexes: over the
    /// retained copy); the CURRENT selection deselects FIRST, then
    /// the complement selects.
    public func invertSelection() {
        var complement = IndexSet(integersIn: 0..<count())
        complement.subtract(selectedIndexes)
        deselectVariants(at: selectedIndexes)
        selectVariants(at: complement)
    }

    /// Measured setSelectedIndexes: (0x13f028): the whole-set
    /// LAST-INDEX range raise, then the isEqualToIndexSet: NO-OP
    /// (an identical selection never brackets), else the will
    /// bracket, the in-place removeAllIndexes + addIndexes:, the
    /// did bracket.
    public func setSelectedIndexes(_ indexes: IndexSet) {
        if let last = indexes.last, last >= count() {
            raiseBounds(
                "-[__Collection_Content_Variants_With_Selection__ setSelectedIndexes:]",
                indexes: indexes, count: count())
            return
        }
        if selectedIndexes == indexes { return }
        content.selectedVariantsWillChange()
        selectedIndexes = indexes
        content.selectedVariantsDidChange()
    }

    // MARK: - The selection query family (milestone 48: 0x13eea0..0x13f008)

    /// Measured isVariantAtIndexSelected: (0x13eea0): the single
    /// tail-jump - [_selectedIndexes containsIndex:].
    public func isVariantAtIndexSelected(_ index: Int) -> Bool {
        selectedIndexes.contains(index)
    }

    /// Measured isVariantSelected: (0x13eeb0): the indexOfVariant:
    /// answer; NSNotFound answers false; else the tail-jump to
    /// isVariantAtIndexSelected:.
    public func isVariantSelected(_ variant: BaseObject?) -> Bool {
        let idx = indexOfVariant(variant)
        guard idx != NSNotFound else { return false }
        return isVariantAtIndexSelected(idx)
    }

    /// Measured firstSelectedVariant (0x13eef4): [selectedIndexes
    /// firstIndex]; NSNotFound answers nil; else variantAtIndex:.
    public func firstSelectedVariant() -> BaseObject? {
        guard let first = selectedIndexes.first else { return nil }
        return variant(at: first)
    }

    /// Measured lastSelectedVariant (0x13ef60): [selectedIndexes
    /// lastIndex]; NSNotFound answers nil; else variantAtIndex:.
    public func lastSelectedVariant() -> BaseObject? {
        guard let last = selectedIndexes.last else { return nil }
        return variant(at: last)
    }

    /// Measured countOfSelectedVariants (0x13efcc): the retained
    /// selection's count.
    public func countOfSelectedVariants() -> Int {
        selectedIndexes.count
    }

    /// Measured selectedIndexesInternal (0x13f008): the raw ivar
    /// return - the SAME getter as selectedIndexes (0x13f018, the
    /// identical ldrsw/ldr/objc_retain tail pair).
    public func selectedIndexesInternal() -> IndexSet {
        selectedIndexes
    }

    // MARK: - The metadata select family (milestone 49: 0x13e874..0x13ecec)

    /// The color-tag state evaluation demand
    /// (MOVariant(State) color_tag_index 0xf1d40 over the
    /// layerObjectForKey: state store 0x4545e0): the layer-object
    /// machinery is unported - the demand records and nil answers,
    /// so the integerValue compare sees 0 (a tag-0 argument
    /// selects every variant, any other tag selects none).
    public internal(set) var colorTagEvaluationCalls = 0

    /// The sequence-ID state evaluation demand (MOImage(State)
    /// multishot_sequenceid 0x69fdc over the immutableImage chain):
    /// the chain is unported - the demand records and nil answers,
    /// so the isEqualToString: compare never matches.
    public internal(set) var sequenceIDEvaluationCalls = 0

    /// Measured selectByColorTag: (0x13e874): the fresh index set
    /// collects over [self allVariants] - per variant the
    /// color-tag state value's integerValue compares with the tag
    /// argument; the matches' indexOfVariant: answers join; the
    /// collected set REPLACES the selection over
    /// setSelectedIndexes:.
    public func selectByColorTag(_ tagIndex: Int) {
        var collected = IndexSet()
        for variant in allVariants() {
            colorTagEvaluationCalls += 1
            if 0 == tagIndex {
                let idx = indexOfVariant(variant as? BaseObject)
                if idx != NSNotFound {
                    collected.insert(idx)
                }
            }
        }
        setSelectedIndexes(collected)
    }

    /// Measured selectByRating: (0x13e9ec): the same collect loop
    /// with the variant's RATING (the plain attribute - the
    /// selector ride renders over the KVC get) integerValue
    /// compared with the argument.
    public func selectByRating(_ rating: Int) {
        var collected = IndexSet()
        for variant in allVariants() {
            let value: Int
            if let object = variant as? NSObject,
               object.responds(to: NSSelectorFromString("rating")) {
                value = (object.value(forKey: "rating") as? NSNumber)?.intValue ?? 0
            } else {
                value = 0
            }
            if value == rating {
                let idx = indexOfVariant(variant as? BaseObject)
                if idx != NSNotFound {
                    collected.insert(idx)
                }
            }
        }
        setSelectedIndexes(collected)
    }

    /// Measured selectBySameSequenceID: (0x13eb64): the collect
    /// loop with the variant's multishot_sequenceid compared
    /// isEqualToString: against the string argument - the state
    /// chain answers nil, so nothing joins.
    public func selectBySameSequenceID(_ sequenceID: String) {
        var collected = IndexSet()
        for variant in allVariants() {
            sequenceIDEvaluationCalls += 1
            let sequenceValue: String? = nil
            if sequenceValue == sequenceID {
                let idx = indexOfVariant(variant as? BaseObject)
                if idx != NSNotFound {
                    collected.insert(idx)
                }
            }
        }
        setSelectedIndexes(collected)
    }

    /// Measured selectBySameVariantPosition: (0x13ecec): the
    /// collect loop - per variant the IMAGE's variants list
    /// answers the position ([image variants]
    /// indexOfObject:variant), compared with the argument's
    /// unsignedIntegerValue.
    public func selectBySameVariantPosition(_ position: NSNumber) {
        var collected = IndexSet()
        let wanted = position.uintValue
        for variant in allVariants() {
            guard let item = variant as? CollectionContentItemBuilding else { continue }
            guard let positionInImage =
                item.itemImage?.itemVariants.firstIndex(where: { $0 === item }) else {
                continue
            }
            if positionInImage == wanted {
                let idx = indexOfVariant(variant as? BaseObject)
                if idx != NSNotFound {
                    collected.insert(idx)
                }
            }
        }
        setSelectedIndexes(collected)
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
    /// when the context's evaluation MATCHES the variant (the
    /// evaluatePredicate:withMetadataOfVariantWithRowID: result
    /// non-zero, 0x449640 - the marks check runs before the same
    /// variant's evaluation, so the first item of a collapsed image
    /// is never marked; the metadata machinery is unported, the
    /// benign default matches). The rowid membership walks rebuild
    /// the selection (the selectedIndexesInternal addIndex: at the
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
                    // The benign default matches - the flag drops
                    // (the 0x1336d4 law).
                    allMatched = false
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

    // MARK: - The add family (milestone 40: 0x134aa0/0x134b4c/0x139de4)

    /// The measured mutation counter (the +0x10 ivar the fast
    /// enumeration's mutationsPtr points at; mutations 0x4578c0 /
    /// setMutations: 0x467760). The add family bumps it per
    /// insertion.
    public var mutations: UInt {
        get { mutationsStorage[0] }
        set { mutationsStorage[0] = newValue }
    }

    /// The add-family demand records (the sort/comparison/cloud
    /// machinery is unported).
    public internal(set) var addImageLinksCalls = 0
    public internal(set) var addManualSortDemandCalls = 0
    public internal(set) var addTypedSortDemandCalls = 0
    public internal(set) var filterEvaluationCalls = 0
    public internal(set) var cloudSyncDemandCalls = 0
    public internal(set) var compareVariantDemandCalls = 0
    public internal(set) var binarySearchDemandCalls = 0

    /// Measured addImageLink: (0x134aa0): a nil link is the no-op;
    /// otherwise the single-element NSArray (arrayWithObjects:count:)
    /// wraps and addImageLinks: runs.
    public func addImageLink(_ link: BaseObject?) {
        guard let link else { return }
        addImageLinks([link])
    }

    /// Measured addImageLinks: (0x134b4c): the main-thread assert
    /// (m:548); the empty batch early-exits (0x135ae8). The two
    /// owner predicates load ([owner unfilter] 0x470c60, [owner
    /// filter] 0x44aa20). The per-link walk (0x134da4..0x1352a8): a
    /// deleted link trips the m:579 assert; each of the image's
    /// variants builds a CollectionContentItem (the same four data
    /// slots as the init build) and the duplicate guard rides
    /// [items containsObject:] (the m:594 assert - the data[2]
    /// identity); the marks law matches the init (0x80 on the
    /// collapsed image once the all-matched flag dropped) plus the
    /// TRANSIENT routing bits: 0x2 when the variant matches the
    /// unfilter predicate (or there is none), 0x1 when it matches
    /// the filter predicate (or there is none) - the bits clear
    /// after the routing walk (marks &= ~3, 0x135fa4); the first
    /// filter-matching variant's rowid becomes the link's primary
    /// variant (the fallback is the image's first variant,
    /// 0x135150) recorded in the per-link dictionary; the cloud
    /// gate (conformsToProtocol: 0x669470, isCloud/isCloudOnly,
    /// updateCloudSyncFlags 0x4711a0) records. An empty batch trips
    /// the m:633 assert. The batch sort (0x135324): the "-" sort
    /// order rides the manual comparator (sortWithOptions:1,
    /// 0x46db60); otherwise the SortIDs descriptors plus the
    /// context's sortItemsInArray:withOptions:usingSortDescriptors:
    /// imageLinkToVariant: (0x46da40) over the primary-variant
    /// dictionary - the sort machinery is unported, the demands
    /// record. The boundary scan (0x135460, only with at least two
    /// links and two items): the positions where the link rowid
    /// changes, plus the end sentinel. The per-boundary walk (the
    /// 0x135b50 block): the group's insertion position comes from
    /// the manual binary search (indexOfObject:inSortedRange:
    /// options 0x400) or
    /// binarySearchingInsertionIndexInRange:forVariantWithRowID:
    /// over the primary variant, translated to the final coordinate
    /// by adding the batch-relative group start (the previous
    /// groups' widths); the same-variant guard skips a group whose
    /// position already holds the same variant rowid (0x135d40 -
    /// the running group start does NOT advance); the routing walk
    /// fills the per-surface index sets (the item positions, the
    /// unfiltered/filtered item positions and their accessor-space
    /// positions - with no unfilter predicate the unfiltered sets
    /// alias the item set, 0x134d0c). The tail: the ownerWillChange
    /// insertion brackets (change 2) over the three owner keys (the
    /// unfiltered/filtered brackets only when non-empty),
    /// insertObjects:atIndexes: over the items, the mutation bump,
    /// the shiftIndexesStartingAtIndex:by: pass over the three
    /// accessor index sets and the with-selection's internal
    /// selection (the blocks 0x13613c/0x13618c/0x1361dc/0x13622c),
    /// the accessor unions plus updateMap, then the ownerDidChange
    /// brackets.
    public func addImageLinks(_ links: [BaseObject]) {
        addImageLinksCalls += 1
        guard !links.isEmpty else { return }
        let moOwner = owner as? MOCollection
        let unfilterPredicate = moOwner?.unfilter()
        let filterPredicate = moOwner?.filter()

        var newItems: [CollectionContentItem] = []
        var primaryVariantByLinkRowID: [UInt64: UInt64] = [:]

        for link in links {
            if link.isDeleted {
                assertionFailure(
                    "adding a deleted image link (MOCollectionContent.m:579, 0x5e7900)")
            }
            let source = link as? CollectionContentItemBuilding
            guard let image = source?.itemImage, !image.itemVariants.isEmpty else {
                continue
            }
            let collapsed = source?.itemCollection?.itemIsImageCollapsed(image) ?? false
            if let rowid = source?.rowid {
                imageLinkObjectsByRowID[rowid] = link
            }
            if let imageObject = image as? BaseObject {
                imageObjectsByRowID[image.rowid] = imageObject
            }
            var firstFilterMatch: UInt64?
            var allMatched = true
            for variant in image.itemVariants {
                let item = CollectionContentItem()
                item.data[0] = source?.rowid ?? 0
                item.data[1] = image.rowid
                item.data[2] = variant.rowid
                item.data[3] = UInt64(bitPattern: Int64(variant.itemIndex))
                if items.contains(item) {
                    assertionFailure(
                        "adding a variant that is already in the content (MOCollectionContent.m:594, 0x5e7920)")
                }
                if collapsed && !allMatched {
                    item.marks = 0x80
                }
                allMatched = false
                if unfilterPredicate != nil {
                    unfilterEvaluationCalls += 1
                }
                item.marks |= 0x2
                if filterPredicate != nil {
                    filterEvaluationCalls += 1
                    if firstFilterMatch == nil {
                        firstFilterMatch = variant.rowid
                    }
                }
                item.marks |= 0x1
                if let variantObject = variant as? BaseObject {
                    variantObjectsByRowID[variant.rowid] = variantObject
                }
                newItems.append(item)
            }
            let primary = firstFilterMatch ?? image.itemVariants.first?.rowid ?? 0
            cloudSyncDemandCalls += 1
            primaryVariantByLinkRowID[source?.rowid ?? 0] = primary
        }

        guard !newItems.isEmpty else {
            assertionFailure(
                "adding image links produced no items (MOCollectionContent.m:633, 0x5e7940)")
            return
        }

        let manualSort = owner?.sortOrder == "-"
        if manualSort {
            addManualSortDemandCalls += 1
        } else {
            addTypedSortDemandCalls += 1
        }

        var boundaries: [Int] = []
        if links.count >= 2 && newItems.count >= 2 {
            for i in 1..<newItems.count where newItems[i].data[0] != newItems[i - 1].data[0] {
                boundaries.append(i)
            }
        }
        boundaries.append(newItems.count)

        var itemInsertionIndexes = IndexSet()
        var linkGroupStartIndexes = IndexSet()
        var unfilteredItemIndexes = IndexSet()
        var filteredItemIndexes = IndexSet()
        var kvoLinkIndexes = IndexSet()
        var kvoUnfilteredIndexes = IndexSet()
        var kvoFilteredIndexes = IndexSet()
        var groupStart = 0
        for boundary in boundaries {
            let width = boundary - groupStart
            let firstItem = newItems[groupStart]
            let linkRowid = firstItem.data[0]
            let prevLast = linkGroupStartIndexes.last ?? 0
            var insertion: Int
            if prevLast <= items.count {
                if manualSort {
                    insertion = insertionIndex(
                        in: prevLast..<items.count, forRowID: firstItem.data[2])
                } else {
                    let primary = primaryVariantByLinkRowID[linkRowid] ?? 0
                    insertion = binarySearchingInsertionIndex(
                        in: prevLast, length: items.count - prevLast,
                        forVariantWithRowID: primary, usingSortDescriptors: nil)
                }
            } else {
                insertion = (itemInsertionIndexes.last ?? -1) + 1
            }
            let position = groupStart + insertion
            if position < items.count, items[position].data[2] == firstItem.data[2] {
                // The same-variant guard (0x135d40): the group skips
                // without advancing the running group start.
                continue
            }
            linkGroupStartIndexes.insert(position)
            let existingLinksBelow =
                Self.countOfIndexes(imageLinksAccessor.indexes, below: position)
            kvoLinkIndexes.insert(kvoLinkIndexes.count + existingLinksBelow)
            let existingUnfilteredBelow =
                Self.countOfIndexes(unfilteredVariantsAccessor.indexes, below: position)
            let existingFilteredBelow =
                Self.countOfIndexes(filteredVariantsAccessor.indexes, below: position)
            var itemPosition = position
            var unfilteredPosition =
                kvoUnfilteredIndexes.count + existingUnfilteredBelow
            var filteredPosition =
                kvoFilteredIndexes.count + existingFilteredBelow
            for j in groupStart..<boundary {
                let item = newItems[j]
                if unfilterPredicate == nil {
                    // The measured alias (0x134d0c): with no unfilter
                    // predicate every item is an unfiltered variant -
                    // the unfiltered sets are the item set.
                    unfilteredItemIndexes.insert(itemPosition)
                    kvoUnfilteredIndexes.insert(itemPosition)
                } else if item.marks & 0x2 != 0 {
                    kvoUnfilteredIndexes.insert(unfilteredPosition)
                    unfilteredItemIndexes.insert(itemPosition)
                    unfilteredPosition += 1
                }
                if item.marks & 0x81 == 1 {
                    kvoFilteredIndexes.insert(filteredPosition)
                    filteredItemIndexes.insert(itemPosition)
                    filteredPosition += 1
                }
                item.marks &= ~3
                itemPosition += 1
            }
            itemInsertionIndexes.insert(integersIn: position..<(position + width))
            groupStart = boundary
        }

        // The will-brackets (change 2 = insertion).
        ownerWillChange(.insertion, valuesAt: kvoLinkIndexes, forKey: ownerImageLinksKey)
        if !kvoUnfilteredIndexes.isEmpty {
            ownerWillChange(.insertion, valuesAt: kvoUnfilteredIndexes,
                            forKey: ownerUnfilteredVariantsKey)
        }
        if !kvoFilteredIndexes.isEmpty {
            ownerWillChange(.insertion, valuesAt: kvoFilteredIndexes,
                            forKey: ownerFilteredVariantsKey)
        }

        // insertObjects:atIndexes: - the item set holds the final
        // positions (the x28 = groupStart + oldPosition law).
        let positions = itemInsertionIndexes.sorted()
        var merged: [CollectionContentItem] = []
        var p = 0
        for old in items {
            while p < positions.count, positions[p] == merged.count {
                merged.append(newItems[p])
                p += 1
            }
            merged.append(old)
        }
        while p < positions.count {
            merged.append(newItems[p])
            p += 1
        }
        items = merged
        mutations += 1

        // The shift pass over the item insertion ranges.
        for range in itemInsertionIndexes.rangeView {
            imageLinksAccessor.shiftIndexes(startingAt: range.lowerBound, by: range.count)
        }
        imageLinksAccessor.indexes.formUnion(linkGroupStartIndexes)
        imageLinksAccessor.updateMap()
        for range in itemInsertionIndexes.rangeView {
            filteredVariantsAccessor.shiftIndexes(startingAt: range.lowerBound, by: range.count)
        }
        filteredVariantsAccessor.indexes.formUnion(filteredItemIndexes)
        filteredVariantsAccessor.updateMap()
        for range in kvoFilteredIndexes.rangeView {
            filteredVariantsAccessor.shiftSelectedIndexes(
                startingAt: range.lowerBound, by: range.count)
        }
        for range in itemInsertionIndexes.rangeView {
            unfilteredVariantsAccessor.shiftIndexes(startingAt: range.lowerBound, by: range.count)
        }
        unfilteredVariantsAccessor.indexes.formUnion(unfilteredItemIndexes)
        unfilteredVariantsAccessor.updateMap()

        // The did-brackets.
        if !kvoFilteredIndexes.isEmpty {
            ownerDidChange(.insertion, valuesAt: kvoFilteredIndexes,
                           forKey: ownerFilteredVariantsKey)
        }
        if !kvoUnfilteredIndexes.isEmpty {
            ownerDidChange(.insertion, valuesAt: kvoUnfilteredIndexes,
                           forKey: ownerUnfilteredVariantsKey)
        }
        ownerDidChange(.insertion, valuesAt: kvoLinkIndexes, forKey: ownerImageLinksKey)
    }

    /// The NSIndexSet countOfIndexesInRange:{0, position} the
    /// routing walk rides (0x4451e0) - rendered over the range view.
    private static func countOfIndexes(_ set: IndexSet, below position: Int) -> Int {
        var count = 0
        for range in set.rangeView {
            if range.lowerBound >= position { break }
            count += min(range.upperBound, position) - range.lowerBound
        }
        return count
    }

    /// The NSIndexSet indexLessThanOrEqualToIndex: the binary
    /// search snap rides (0x44f300).
    private static func indexLessThanOrEqual(_ set: IndexSet, to index: Int) -> Int? {
        var result: Int?
        for member in set {
            if member <= index {
                result = member
            } else {
                break
            }
        }
        return result
    }

    /// The manual-branch insertion search (the
    /// indexOfObject:inSortedRange:options:0x400 call at 0x135c44):
    /// the manual comparator machinery is unported - the port's
    /// benign default searches by the variant rowid ascending, the
    /// same law the typed branch's binary search renders.
    private func insertionIndex(in range: Range<Int>, forRowID rowID: UInt64) -> Int {
        binarySearchDemandCalls += 1
        var lo = range.lowerBound
        var hi = range.upperBound
        while lo < hi {
            let mid = (lo + hi) / 2
            if items[mid].data[2] < rowID {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    /// Measured
    /// binarySearchingInsertionIndexInRange:forVariantWithRowID:
    /// usingSortDescriptors: (0x139de4): the C++ __BSearch over the
    /// items in the range with the block comparator (0x139f90) that
    /// resolves the item's variant rowid (data[2]) through the
    /// owner's context
    /// (compareVariantWithRowID:withVariantWithRowID:
    /// usingSortDescriptors:, 0x444140) - the metadata machinery is
    /// unported; the port records the demand and searches by the
    /// variant rowid ascending. The found index then SNAPS DOWN to
    /// the nearest link-start in the imageLinks accessor's index
    /// set (indexLessThanOrEqualToIndex:, 0x44f300; a NSNotFound
    /// snap trips the m:1469 assert).
    public func binarySearchingInsertionIndex(
        in location: Int, length: Int, forVariantWithRowID rowID: UInt64,
        usingSortDescriptors descriptors: [Any]?
    ) -> Int {
        binarySearchDemandCalls += 1
        compareVariantDemandCalls += 1
        var lo = location
        var hi = location + length
        while lo < hi {
            let mid = (lo + hi) / 2
            if items[mid].data[2] < rowID {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        var found = lo
        if !imageLinksAccessor.indexes.isEmpty, found < items.count {
            if let snapped = Self.indexLessThanOrEqual(imageLinksAccessor.indexes, to: found) {
                found = snapped
            } else {
                assertionFailure(
                    "the insertion index snap found no link start (MOCollectionContent.m:1469, 0x5e7ae0)")
                found = NSNotFound
            }
        }
        return found
    }

    // MARK: - The remove family (milestone 40: 0x13627c/0x1363dc/0x137068)

    /// The remove-family demand records.
    public internal(set) var removeImageLinksCalls = 0
    public internal(set) var removeAllImageLinksCalls = 0

    /// Measured removeImageLink: (0x13627c): a nil link is the
    /// no-op; otherwise the single-element array wraps and
    /// removeImageLinks: runs.
    public func removeImageLink(_ link: BaseObject?) {
        guard let link else { return }
        removeImageLinks([link])
    }

    /// Measured removeImageLinks: (0x1363dc): the main-thread assert
    /// (m:840) - an EMPTY batch still walks the tail (no early
    /// exit; the brackets fire over the empty sets). The per-link
    /// walk (0x13645c..0x1369b0): a deleted link trips the m:851
    /// assert; the located variant is [image pick] (0x45a840) by
    /// rowid (the m:853 assert when NSNotFound); the imageLinks
    /// accessor must contain the found index (m:854, containsIndex:)
    /// and its RANK rides indexOfIndex: (the m:859 assert); the
    /// link-start set (sp+0x28) collects the found index, the link
    /// KVO space (sp+0x30) its rank; the removed item range is
    /// {index, min(next, items.count) - index} with next the
    /// accessor's indexGreaterThanIndex: (or items.count); the
    /// unfiltered (+0x58) and filtered (+0x60) KVO spaces each add
    /// the countOfIndexesInRange: over the removed item range,
    /// offset by the count below the range start; the removed
    /// image rowids collect in the NSMutableSet (0x6697c0). The
    /// tail (0x1369b8): the removal brackets (change 3) over the
    /// three owner keys (imageLinks ALWAYS; the others only when
    /// non-empty); the filtered bracket recalculates the selection
    /// through CalculateVariantsIndexesAfterRemovalOf:
    /// currentVariants: (0x43c140 - the survivors shift down by
    /// the removed positions below them) with the
    /// selectedVariantsWillChange when the count drops;
    /// removeObjectsAtIndexes: over the items, the mutation bump;
    /// the imageLinks accessor drops the link starts, the INVERSE
    /// shifts (enumerateRangesWithOptions:2 over the removed item
    /// ranges - the block 0x136f78 shifts by -count) and updateMap;
    /// the filtered and unfiltered accessors drop the removed ITEM
    /// positions with the same inverse shifts and updateMap; the
    /// selection replacement (removeAllIndexes + addIndexes:) with
    /// the selectedVariantsDidChange; the compare-variants prune
    /// (the removed images' variants leave the compare list through
    /// the NSSet minus - object identity), then the did-brackets
    /// (filtered, unfiltered, imageLinks).
    public func removeImageLinks(_ links: [BaseObject]) {
        removeImageLinksCalls += 1
        var removedLinkStartIndexes = IndexSet()
        var removedItemIndexes = IndexSet()
        var kvoLinkIndexes = IndexSet()
        var kvoUnfilteredIndexes = IndexSet()
        var kvoFilteredIndexes = IndexSet()
        var removedImageRowIDs = Set<UInt64>()

        for link in links {
            if link.isDeleted {
                assertionFailure(
                    "removing a deleted image link (MOCollectionContent.m:851, 0x5e79a0)")
            }
            let source = link as? CollectionContentItemBuilding
            let image = source?.itemImage
            let pickRowID = image?.itemPick?.rowid ?? 0
            let variantIndex = indexOfVariantWithRowId(pickRowID)
            if variantIndex == NSNotFound {
                assertionFailure(
                    "the picked variant is not in the content (MOCollectionContent.m:853, 0x5e79c0)")
                continue
            }
            if !imageLinksAccessor.indexes.contains(variantIndex) {
                assertionFailure(
                    "the imageLinks accessor is missing the link start (MOCollectionContent.m:854, 0x5e79e0)")
                continue
            }
            guard let linkPosition = Self.rank(of: variantIndex, in: imageLinksAccessor.indexes) else {
                assertionFailure(
                    "the link index has no rank (MOCollectionContent.m:859, 0x5e7a00)")
                continue
            }
            removedLinkStartIndexes.insert(variantIndex)
            kvoLinkIndexes.insert(linkPosition)
            let next = imageLinksAccessor.indexes.integerGreaterThan(variantIndex) ?? items.count
            let span = min(next, items.count) - variantIndex
            if span > 0 {
                removedItemIndexes.insert(integersIn: variantIndex..<(variantIndex + span))
            }
            let removedRange = variantIndex..<(variantIndex + max(span, 0))
            let unfilteredCount = Self.countOfIndexes(
                unfilteredVariantsAccessor.indexes, in: removedRange)
            if unfilteredCount > 0 {
                let below = Self.countOfIndexes(
                    unfilteredVariantsAccessor.indexes, below: variantIndex)
                kvoUnfilteredIndexes.insert(integersIn: below..<(below + unfilteredCount))
            }
            let filteredCount = Self.countOfIndexes(
                filteredVariantsAccessor.indexes, in: removedRange)
            if filteredCount > 0 {
                let below = Self.countOfIndexes(
                    filteredVariantsAccessor.indexes, below: variantIndex)
                kvoFilteredIndexes.insert(integersIn: below..<(below + filteredCount))
            }
            if let image {
                removedImageRowIDs.insert(image.rowid)
            }
        }

        // The will-brackets (change 3 = removal).
        ownerWillChange(.removal, valuesAt: kvoLinkIndexes, forKey: ownerImageLinksKey)
        if !kvoUnfilteredIndexes.isEmpty {
            ownerWillChange(.removal, valuesAt: kvoUnfilteredIndexes,
                            forKey: ownerUnfilteredVariantsKey)
        }
        var selectionChanged = false
        var newSelectedIndexes = IndexSet()
        if !kvoFilteredIndexes.isEmpty {
            ownerWillChange(.removal, valuesAt: kvoFilteredIndexes,
                            forKey: ownerFilteredVariantsKey)
            newSelectedIndexes = Self.calculateIndexesAfterRemoval(
                of: kvoFilteredIndexes,
                current: filteredVariantsAccessor.selectedIndexes)
            if newSelectedIndexes.count < filteredVariantsAccessor.selectedIndexes.count {
                selectedVariantsWillChange()
                selectionChanged = true
            }
        }

        // removeObjectsAtIndexes: - the members drop in descending
        // order.
        for index in removedItemIndexes.reversed() {
            items.remove(at: index)
        }
        mutations += 1

        // The imageLinks pass: the link starts drop, then the
        // inverse shifts over the removed item ranges.
        imageLinksAccessor.indexes.subtract(removedLinkStartIndexes)
        for range in removedItemIndexes.rangeView.reversed() {
            imageLinksAccessor.shiftIndexes(startingAt: range.upperBound, by: -range.count)
        }
        imageLinksAccessor.updateMap()
        // The filtered pass.
        filteredVariantsAccessor.indexes.subtract(removedItemIndexes)
        for range in removedItemIndexes.rangeView.reversed() {
            filteredVariantsAccessor.shiftIndexes(startingAt: range.upperBound, by: -range.count)
        }
        filteredVariantsAccessor.updateMap()
        // The unfiltered pass.
        unfilteredVariantsAccessor.indexes.subtract(removedItemIndexes)
        for range in removedItemIndexes.rangeView.reversed() {
            unfilteredVariantsAccessor.shiftIndexes(startingAt: range.upperBound, by: -range.count)
        }
        unfilteredVariantsAccessor.updateMap()

        // The selection replacement (removeAllIndexes + addIndexes:).
        if !kvoFilteredIndexes.isEmpty {
            filteredVariantsAccessor.selectedIndexes = newSelectedIndexes
            if selectionChanged {
                selectedVariantsDidChange()
            }
            ownerDidChange(.removal, valuesAt: kvoFilteredIndexes,
                           forKey: ownerFilteredVariantsKey)
        }
        if !kvoUnfilteredIndexes.isEmpty {
            ownerDidChange(.removal, valuesAt: kvoUnfilteredIndexes,
                           forKey: ownerUnfilteredVariantsKey)
        }

        // The compare-variants prune: the removed images' variants
        // leave the compare list (the NSSet minus is object
        // identity).
        let removedCompareVariants = filteredVariantsAccessor.compareVariantsList.filter {
            guard let imageRowID = ($0 as? CollectionContentItemBuilding)?.itemImage?.rowid else {
                return false
            }
            return removedImageRowIDs.contains(imageRowID)
        }
        let removedCompareIDs = Set(removedCompareVariants.map(ObjectIdentifier.init))
        filteredVariantsAccessor.setCompareVariants(
            filteredVariantsAccessor.compareVariantsList.filter {
                !removedCompareIDs.contains(ObjectIdentifier($0))
            })
        ownerDidChange(.removal, valuesAt: kvoLinkIndexes, forKey: ownerImageLinksKey)
    }

    /// Measured removeAllImageLinks (0x137068): the main-thread
    /// assert (m:959); EMPTY items return early (0x13709c). The
    /// three full-range sets (the accessor counts); the removal
    /// brackets over the three owner keys (imageLinks ALWAYS, the
    /// others only when non-empty); the non-empty selection issues
    /// selectedVariantsWillChange; removeAllObjects over the items
    /// with the mutation bump; each accessor wipes its index set
    /// (the filtered accessor also wipes the internal selection)
    /// with updateMap; the selectedVariantsDidChange when the
    /// selection was non-empty; the compare-variants list resets
    /// (setCompareVariants:@[]); the did-brackets (filtered,
    /// unfiltered, imageLinks).
    public func removeAllImageLinks() {
        removeAllImageLinksCalls += 1
        guard !items.isEmpty else { return }
        let fullLinkIndexes = IndexSet(integersIn: 0..<imageLinksAccessor.count())
        let fullUnfilteredIndexes = IndexSet(integersIn: 0..<unfilteredVariantsAccessor.count())
        let fullFilteredIndexes = IndexSet(integersIn: 0..<filteredVariantsAccessor.count())
        ownerWillChange(.removal, valuesAt: fullLinkIndexes, forKey: ownerImageLinksKey)
        if !fullUnfilteredIndexes.isEmpty {
            ownerWillChange(.removal, valuesAt: fullUnfilteredIndexes,
                            forKey: ownerUnfilteredVariantsKey)
        }
        if !fullFilteredIndexes.isEmpty {
            ownerWillChange(.removal, valuesAt: fullFilteredIndexes,
                            forKey: ownerFilteredVariantsKey)
        }
        let hadSelection = !filteredVariantsAccessor.selectedIndexes.isEmpty
        if hadSelection {
            selectedVariantsWillChange()
        }
        items.removeAll()
        mutations += 1
        imageLinksAccessor.indexes.removeAll()
        imageLinksAccessor.updateMap()
        filteredVariantsAccessor.indexes.removeAll()
        filteredVariantsAccessor.selectedIndexes.removeAll()
        filteredVariantsAccessor.updateMap()
        unfilteredVariantsAccessor.indexes.removeAll()
        unfilteredVariantsAccessor.updateMap()
        if hadSelection {
            selectedVariantsDidChange()
        }
        filteredVariantsAccessor.setCompareVariants([])
        if !fullFilteredIndexes.isEmpty {
            ownerDidChange(.removal, valuesAt: fullFilteredIndexes,
                           forKey: ownerFilteredVariantsKey)
        }
        if !fullUnfilteredIndexes.isEmpty {
            ownerDidChange(.removal, valuesAt: fullUnfilteredIndexes,
                           forKey: ownerUnfilteredVariantsKey)
        }
        ownerDidChange(.removal, valuesAt: fullLinkIndexes, forKey: ownerImageLinksKey)
    }

    // MARK: - The expand/collapse pair (milestone 41: 0x137444/0x1376b8)

    /// The expand/collapse demand records.
    public internal(set) var expandImageLinkCalls = 0
    public internal(set) var collapseImageLinkCalls = 0

    /// Measured expandImageLinkAtIndex:map: (0x137444): the map
    /// translates the index (map[index], the raw C-array load); the
    /// link start snaps down (indexLessThanOrEqualToIndex: over
    /// the imageLinks accessor's index set); the next link start
    /// (indexGreaterThanIndex:) or the items count bounds the
    /// group; a single-item group (start == next-1) returns; every
    /// group item's marks byte clears the 0x80 collapse bit
    /// (marks &= 0x7f); the whole group range then rides the
    /// filtered accessor's
    /// variantsChangedAtItemIndexes:forKey:
    /// includeItemIndexInFilter: with the per-item metadata
    /// evaluation block (0x1375f4: the variant rowid through
    /// rowIDAtIndex:type:map:nil, then the owner context's
    /// evaluatePredicate:withMetadataOfVariantWithRowID: over the
    /// owner's filter - the metadata engine is unported, the
    /// demand records and the benign default answers true, the
    /// no-filter alias).
    public func expandImageLink(at index: Int, map: [Int]? = nil) {
        expandImageLinkCalls += 1
        let itemIndex = map?[index] ?? index
        guard let linkStart = imageLinksAccessor.indexes.last(where: { $0 <= itemIndex }) else {
            return
        }
        let next = imageLinksAccessor.indexes.integerGreaterThan(itemIndex) ?? items.count
        if linkStart == next - 1 { return }
        var groupIndexes = IndexSet()
        for i in linkStart..<next {
            items[i].marks &= 0x7f
            groupIndexes.insert(i)
        }
        filteredVariantsAccessor.variantsChanged(
            atItemIndexes: groupIndexes, forKey: ownerFilteredVariantsKey,
            includeItemIndexInFilter: { [weak self] _ in
                guard let self else { return false }
                filterEvaluationCalls += 1
                return true
            })
    }

    /// Measured collapseImageLinkAtIndex:map: (0x1376b8): the same
    /// map/snap/bound law with the end clamped to the items count
    /// (min(next, count)); a single-item group returns; the owner's
    /// unfilter predicate loads once; the all-matched flag starts
    /// up and DROPS on a MATCH (the flag law 0x137850/0x137870,
    /// the same law as the init build); an item takes the 0x80
    /// mark and joins the changed set when it failed the unfilter
    /// OR the flag already dropped (with no predicate every item
    /// matches - the first stays visible, the rest collapse); the
    /// CHANGED set (not the whole group) rides the filtered
    /// accessor's variantsChangedAtItemIndexes:forKey:
    /// includeItemIndexInFilter: with the CONSTANT-FALSE block
    /// (0x1378ec) - the collapsed items always leave the filtered
    /// surface.
    public func collapseImageLink(at index: Int, map: [Int]? = nil) {
        collapseImageLinkCalls += 1
        let itemIndex = map?[index] ?? index
        guard let linkStart = imageLinksAccessor.indexes.last(where: { $0 <= itemIndex }) else {
            return
        }
        let end = min(
            imageLinksAccessor.indexes.integerGreaterThan(itemIndex) ?? items.count,
            items.count)
        if linkStart == end - 1 { return }
        let moOwner = owner as? MOCollection
        let unfilterPredicate = moOwner?.unfilter()
        var changedIndexes = IndexSet()
        var allMatched = true
        for i in linkStart..<end {
            let matched: Bool
            if unfilterPredicate != nil {
                unfilterEvaluationCalls += 1
                matched = true
            } else {
                matched = true
            }
            if !(matched && allMatched) {
                changedIndexes.insert(i)
                items[i].marks |= 0x80
            }
            allMatched = matched ? false : allMatched
        }
        filteredVariantsAccessor.variantsChanged(
            atItemIndexes: changedIndexes, forKey: ownerFilteredVariantsKey,
            includeItemIndexInFilter: { _ in false })
    }

    // MARK: - The variant-change transaction (milestone 44: 0x1385d0/0x138af0)

    /// The demand records of the variant-change transaction.
    public internal(set) var variantsWillChangeCalls = 0
    public internal(set) var variantsDidChangeCalls = 0

    /// The measured _changingVariantItemIndexes ivar (the slot
    /// 0x66c198): the stash of the in-flight at-item indexes.
    public internal(set) var changingVariantItemIndexes: IndexSet?

    /// Measured variantsWillChange:valuesAtIndexes:forImageLink:
    /// (0x1385d0): the main-thread assert (m:1190); the empty
    /// content asserts (m:1191); a deleted link asserts (m:1192);
    /// the change rides the NSKeyValueChange kinds (the measured
    /// range test accepts 1..4); a non-nil stash raises; an EMPTY
    /// at-indexes is the bare return; the located variant is the
    /// image's pick (the m:1208 assert on NSNotFound or a link-rowid
    /// mismatch); a REMOVAL wider than the group asserts
    /// (m:1214); the stash is the caller's at-indexes (the
    /// PICK-RELATIVE variant-list positions) mutable-copied then
    /// SHIFTED by the pick's item index (the item-absolute
    /// translation); the removal/replace changes bracket the
    /// unfiltered then the filtered accessor's
    /// variantsWillChange:atItemIndexes:forKey:forImageLinkAtIndex:
    /// with the HARD-CODED removal change and a nil include block;
    /// the insertion/setting changes bracket nothing here.
    public func variantsWillChange(
        _ change: NSKeyValueChange, valuesAtIndexes: IndexSet, forImageLink link: BaseObject
    ) {
        variantsWillChangeCalls += 1
        guard !items.isEmpty else {
            assertionFailure("the empty content (MOCollectionContent.m:1191, 0x5d4fe0)")
            return
        }
        if link.isDeleted {
            assertionFailure("the deleted image link (MOCollectionContent.m:1192, 0x5e8a00)")
        }
        if changingVariantItemIndexes != nil {
            assertionFailure("the changing stash is already set (0x5ea40)")
        }
        guard !valuesAtIndexes.isEmpty else { return }
        guard let source = link as? CollectionContentItemBuilding,
              let image = source.itemImage,
              let pick = image.itemPick else {
            assertionFailure("the picked variant is not in the content (MOCollectionContent.m:1208, 0x5e8a60)")
            return
        }
        let pickIndex = indexOfVariantWithRowId(pick.rowid)
        guard pickIndex != NSNotFound,
              items.indices.contains(pickIndex),
              items[pickIndex].data[0] == source.rowid else {
            assertionFailure("the picked variant is not in the content (MOCollectionContent.m:1208, 0x5e8a60)")
            return
        }
        let next = imageLinksAccessor.indexes.integerGreaterThan(pickIndex) ?? items.count
        if change == .removal {
            let width = min(next, items.count) - pickIndex
            if width <= valuesAtIndexes.count {
                // The measured branch algebra (cmp width, count; b.hi
                // skips the assert): the assert fires when the
                // removal is NOT a partial one (the whole-group
                // removal goes through the remove family).
                assertionFailure(
                    "the removal is not partial (MOCollectionContent.m:1214, 0x5e8a80)")
            }
        }
        // The stash shift (shiftIndexesStartingAtIndex:0 by:pickIndex -
        // every member lands at +pickIndex, the item-absolute
        // translation of the pick-relative at-indexes).
        var stash = IndexSet(valuesAtIndexes.map { $0 + pickIndex })
        changingVariantItemIndexes = stash
        if change == .removal || change == .replacement {
            unfilteredVariantsAccessor.variantsWillChange(
                .removal, atItemIndexes: stash, forKey: ownerUnfilteredVariantsKey,
                forImageLinkAtIndex: pickIndex, includeItemIndexInFilter: nil)
            filteredVariantsAccessor.variantsWillChange(
                .removal, atItemIndexes: stash, forKey: ownerFilteredVariantsKey,
                forImageLinkAtIndex: pickIndex, includeItemIndexInFilter: nil)
        }
    }

    /// Measured variantsDidChange:valuesAtIndexes:forImageLink:
    /// (0x138af0): the main-thread assert (m:1236), the empty
    /// content, the deleted link (m:1238), the stash REQUIRED (a
    /// nil stash raises - the inverted guard from the will); an
    /// EMPTY at-indexes returns WITHOUT the stash clear (the
    /// measured quirk); the group start is the stash's first index
    /// or the link-set member below it (the m:1208-family asserts
    /// on NSNotFound or a rowid mismatch); a REMOVAL removes the
    /// stashed items then brackets the imageLinks accessor's
    /// variantsDidChange:atItemIndexes:forImageLinkAtIndex:, the
    /// filtered and the unfiltered accessor's
    /// variantsDidChange:atItemIndexes:forKey:... with the
    /// hard-coded removal change and nil include blocks; an
    /// INSERTION builds one item per at-index over the image's
    /// variant list (data[0] the link rowid, data[1] the variant's
    /// image rowid, data[2] the variant rowid, data[3] the variant
    /// index; the 0x80 mark when the image is collapsed and the
    /// at-index is not the first), brackets the unfiltered then
    /// the filtered accessor's will (the include blocks evaluate
    /// the predicates - the metadata engine is unported, the
    /// demands record and the benign default answers true; the
    /// FILTERED block also rejects the 0x80-marked items),
    /// insertObjects:atIndexes: over the stash, then the imageLinks
    /// did and the filtered/unfiltered dids (nil blocks); a
    /// REPLACEMENT runs the removal then the insertion; every path
    /// clears the stash except the empty-at-indexes return.
    public func variantsDidChange(
        _ change: NSKeyValueChange, valuesAtIndexes: IndexSet, forImageLink link: BaseObject
    ) {
        variantsDidChangeCalls += 1
        guard !items.isEmpty else {
            assertionFailure("the empty content (0x138bd8)")
            return
        }
        if link.isDeleted {
            assertionFailure("the deleted image link (MOCollectionContent.m:1238, 0x5e8aa0)")
        }
        guard let stash = changingVariantItemIndexes else {
            assertionFailure("the changing stash is missing (0x5ea40)")
            return
        }
        guard !valuesAtIndexes.isEmpty else { return }
        guard let source = link as? CollectionContentItemBuilding else { return }
        let groupStart: Int
        if valuesAtIndexes.first != 0 {
            groupStart = imageLinksAccessor.indexes.integerLessThan(stash.first ?? 0) ?? NSNotFound
        } else {
            groupStart = stash.first ?? NSNotFound
        }
        guard groupStart != NSNotFound, items.indices.contains(groupStart),
              items[groupStart].data[0] == source.rowid else {
            assertionFailure("the group start does not match the link (0x138df4)")
            return
        }
        if change == .removal || change == .replacement {
            for index in stash.reversed() {
                items.remove(at: index)
            }
            imageLinksAccessor.variantsDidChange(
                .removal, atItemIndexes: stash, forImageLinkAtIndex: groupStart)
            filteredVariantsAccessor.variantsDidChange(
                .removal, atItemIndexes: stash, forKey: ownerFilteredVariantsKey,
                forImageLinkAtIndex: groupStart, includeItemIndexInFilter: nil)
            unfilteredVariantsAccessor.variantsDidChange(
                .removal, atItemIndexes: stash, forKey: ownerUnfilteredVariantsKey,
                forImageLinkAtIndex: groupStart, includeItemIndexInFilter: nil)
        }
        if change == .insertion || change == .replacement {
            let collection = source.itemCollection
            let image = source.itemImage
            let collapsed = collection?.itemIsImageCollapsed(image ?? source) ?? false
            let variants = image?.itemVariants ?? []
            var newItems: [CollectionContentItem] = []
            for variantIndex in valuesAtIndexes {
                guard variants.indices.contains(variantIndex),
                      let variant = variants[variantIndex] as? CollectionContentItemBuilding else {
                    continue
                }
                let item = CollectionContentItem()
                item.data[0] = source.rowid
                item.data[1] = variant.itemImage?.rowid ?? image?.rowid ?? 0
                item.data[2] = variant.rowid
                item.data[3] = UInt64(bitPattern: Int64(variant.itemIndex))
                if collapsed && variantIndex != 0 {
                    item.marks |= 0x80
                }
                newItems.append(item)
            }
            let moOwner = owner as? MOCollection
            // The include blocks (0x1395b0/0x1395c4 trampolines over
            // the shared eval block 0x1394e8): the measured block
            // reads the NEW-ITEMS array at the ABSOLUTE item index
            // (in-bounds only for the contiguous store-start
            // insertion) - the port renders the semantic law: the
            // k-th changing member evaluates the k-th built item.
            // The unfiltered call (flag 0) never checks the marks;
            // the filtered call (flag 1) rejects the 0x80-marked
            // items before the predicate evaluation (the metadata
            // engine is unported, the demands record and the
            // benign default answers true).
            let unfilterEval: (Int, inout ObjCBool) -> Bool = { [weak self] itemIndex, _ in
                guard let self else { return false }
                let ordinal = Self.countOfIndexes(stash, below: itemIndex)
                guard newItems.indices.contains(ordinal) else { return false }
                if moOwner?.unfilter() != nil {
                    self.unfilterEvaluationCalls += 1
                }
                return true
            }
            let filterEval: (Int, inout ObjCBool) -> Bool = { [weak self] itemIndex, _ in
                guard let self else { return false }
                let ordinal = Self.countOfIndexes(stash, below: itemIndex)
                guard newItems.indices.contains(ordinal) else { return false }
                if newItems[ordinal].marks & 0x80 != 0 {
                    return false
                }
                if moOwner?.filter() != nil {
                    self.filterEvaluationCalls += 1
                }
                return true
            }
            unfilteredVariantsAccessor.variantsWillChange(
                .insertion, atItemIndexes: stash, forKey: ownerUnfilteredVariantsKey,
                forImageLinkAtIndex: groupStart, includeItemIndexInFilter: unfilterEval)
            filteredVariantsAccessor.variantsWillChange(
                .insertion, atItemIndexes: stash, forKey: ownerFilteredVariantsKey,
                forImageLinkAtIndex: groupStart, includeItemIndexInFilter: filterEval)
            // insertObjects:atIndexes: - the stash holds the final
            // positions.
            let positions = stash.sorted()
            var merged: [CollectionContentItem] = []
            var p = 0
            for old in items {
                while p < positions.count, positions[p] == merged.count {
                    merged.append(newItems[p])
                    p += 1
                }
                merged.append(old)
            }
            while p < positions.count {
                merged.append(newItems[p])
                p += 1
            }
            items = merged
            imageLinksAccessor.variantsDidChange(
                .insertion, atItemIndexes: stash, forImageLinkAtIndex: groupStart)
            filteredVariantsAccessor.variantsDidChange(
                .insertion, atItemIndexes: stash, forKey: ownerFilteredVariantsKey,
                forImageLinkAtIndex: groupStart, includeItemIndexInFilter: nil)
            unfilteredVariantsAccessor.variantsDidChange(
                .insertion, atItemIndexes: stash, forKey: ownerUnfilteredVariantsKey,
                forImageLinkAtIndex: groupStart, includeItemIndexInFilter: nil)
        }
        changingVariantItemIndexes = nil
    }

    /// Measured variantPropertyChanged: (0x1395d8): the variant's
    /// item index answers through indexOfVariantWithRowId: (an
    /// absent variant returns); the item's variant rowid
    /// re-evaluates against the owner's unfilter predicate (the
    /// metadata engine is unported - the demand records and the
    /// benign default answers true); a 0x80-MARKED item skips the
    /// filter evaluation entirely and never joins the filtered
    /// surface (the measured w23 = 0); then the variants-changed
    /// engine rides the unfiltered then the filtered accessor with
    /// the evaluation results as the include flags.
    public func variantPropertyChanged(_ variant: BaseObject) {
        variantPropertyChangedCalls += 1
        let idx = indexOfVariantWithRowId((variant as? CollectionContentItemBuilding)?.rowid)
        guard idx != NSNotFound, items.indices.contains(idx) else { return }
        let collapsed = items[idx].marks & 0x80 != 0
        let moOwner = owner as? MOCollection
        if moOwner?.unfilter() != nil {
            unfilterEvaluationCalls += 1
        }
        let unfilterMatch = true
        let filterMatch: Bool
        if collapsed {
            filterMatch = false
        } else {
            if moOwner?.filter() != nil {
                filterEvaluationCalls += 1
            }
            filterMatch = true
        }
        unfilteredVariantsAccessor.variantChanged(
            atItemIndex: idx, forKey: ownerUnfilteredVariantsKey,
            includeItemIndexInFilter: unfilterMatch)
        filteredVariantsAccessor.variantChanged(
            atItemIndex: idx, forKey: ownerFilteredVariantsKey,
            includeItemIndexInFilter: filterMatch)
    }

    /// The variantPropertyChanged demand record.
    public internal(set) var variantPropertyChangedCalls = 0

    // MARK: - The enumerate/mapping family (milestone 42: 0x1378f4..0x13838c)

    /// The enumerate/mapping demand records.
    public internal(set) var enumerateRowIDsCalls = 0
    public internal(set) var imagesForVariantsCalls = 0
    public internal(set) var imagesAtIndexesCalls = 0
    public internal(set) var imageLinksForVariantsCalls = 0
    public internal(set) var variantsForImageLinkCalls = 0

    /// Measured enumerateRowIDsForType:indexes:map:withOptions:
    /// usingBlock: (0x1378f4): the index-set enumeration
    /// (enumerateIndexesWithOptions:) with the wrapper block
    /// (0x137998): the map translates each member (map[index], the
    /// raw C-array load), the item's data[type] slot answers the
    /// rowid, the caller's block receives (rowid, stop).
    public func enumerateRowIDs(
        forType type: Int, indexes: IndexSet, map: [Int]?,
        withOptions options: NSEnumerationOptions = [],
        usingBlock block: (UInt64, inout ObjCBool) -> Void
    ) {
        enumerateRowIDsCalls += 1
        let members: [Int] = options.contains(.reverse) ? indexes.reversed() : Array(indexes)
        for index in members {
            let itemIndex = map?[index] ?? index
            guard items.indices.contains(itemIndex) else { continue }
            var stop = ObjCBool(false)
            block(items[itemIndex].data[type], &stop)
            if stop.boolValue { break }
        }
    }

    /// Measured imagesForVariantsAtIndexes:map: (0x137a20): the
    /// type-1 rowid enumeration with the DEDUP block (0x137b9c - the
    /// array's lastObject == rowid skip, so the consecutive
    /// variants of one image collapse to one image), then the owner
    /// context's objectsForClass:withRowIDs: over the class table's
    /// entry 1 (MOImage) resolves the images - the registries
    /// substitute the context cache.
    public func imagesForVariants(atIndexes indexes: IndexSet, map: [Int]? = nil) -> [BaseObject] {
        imagesForVariantsCalls += 1
        var rowids: [UInt64] = []
        enumerateRowIDs(forType: 1, indexes: indexes, map: map) { rowid, _ in
            if rowids.last != rowid {
                rowids.append(rowid)
            }
        }
        return rowids.compactMap { imageObjectsByRowID[$0] }
    }

    /// Measured imagesAtIndexes:map: (0x137c18): the identical twin
    /// of imagesForVariantsAtIndexes:map: (the same type-1
    /// enumeration, the same dedup block, the same class-table
    /// resolution).
    public func images(atIndexes indexes: IndexSet, map: [Int]? = nil) -> [BaseObject] {
        imagesAtIndexesCalls += 1
        var rowids: [UInt64] = []
        enumerateRowIDs(forType: 1, indexes: indexes, map: map) { rowid, _ in
            if rowids.last != rowid {
                rowids.append(rowid)
            }
        }
        return rowids.compactMap { imageObjectsByRowID[$0] }
    }

    /// Measured imageLinksForVariantsAtIndexes:map: (0x137e10): the
    /// type-0 twin (the imageInCollection rowids, the same dedup
    /// block, the class table's entry 0 - MOImageInCollection).
    public func imageLinksForVariants(atIndexes indexes: IndexSet, map: [Int]? = nil) -> [BaseObject] {
        imageLinksForVariantsCalls += 1
        var rowids: [UInt64] = []
        enumerateRowIDs(forType: 0, indexes: indexes, map: map) { rowid, _ in
            if rowids.last != rowid {
                rowids.append(rowid)
            }
        }
        return rowids.compactMap { imageLinkObjectsByRowID[$0] }
    }

    /// Measured variantsForImageLinkAtIndex:indexes:map:
    /// imageInCollection: (0x138008): the map translates the index;
    /// the item's data[0] resolves the link object through the
    /// owner context (objectForClass:MOImageInCollection
    /// withRowID: - the registry substitutes; the out-param stores
    /// it when non-nil); the variants collect from data[2] of the
    /// item at the index, then the DESCENDING walk over the
    /// indexes-set members below (indexLessThanIndex:, stopping at
    /// the link-rowid boundary) collects them BACKWARDS, the
    /// in-place reverse (exchangeObjectAtIndex:withObjectAtIndex:)
    /// fixes the order, the ASCENDING walk above the index
    /// (indexGreaterThanIndex:, the same boundary) collects them
    /// forwards; the owner context's objectsForClass:MOVariant
    /// withRowIDs: resolves the return.
    public func variantsForImageLink(
        at index: Int, indexes: IndexSet, map: [Int]? = nil,
        imageInCollection: AutoreleasingUnsafeMutablePointer<BaseObject?>? = nil
    ) -> [BaseObject] {
        variantsForImageLinkCalls += 1
        let itemIndex = map?[index] ?? index
        guard items.indices.contains(itemIndex) else { return [] }
        let item = items[itemIndex]
        let linkObject = imageLinkObjectsByRowID[item.data[0]]
        if let imageInCollection {
            imageInCollection.pointee = linkObject
        }
        var rowids: [UInt64] = [item.data[2]]
        var below = indexes.integerLessThan(itemIndex)
        while let lt = below {
            let previous = items[lt]
            if previous.data[0] != item.data[0] { break }
            rowids.append(previous.data[2])
            below = indexes.integerLessThan(lt)
        }
        rowids.reverse()
        var above = indexes.integerGreaterThan(itemIndex)
        while let gt = above {
            let next = items[gt]
            if next.data[0] != item.data[0] { break }
            rowids.append(next.data[2])
            above = indexes.integerGreaterThan(gt)
        }
        return rowids.compactMap { variantObjectsByRowID[$0] }
    }

    /// The NSIndexSet indexOfIndex: the remove walk rides (the rank
    /// of a member; nil when absent).
    private static func rank(of index: Int, in set: IndexSet) -> Int? {
        set.contains(index) ? countOfIndexes(set, below: index) : nil
    }

    /// The NSIndexSet countOfIndexesInRange: the remove walk rides
    /// (0x4452a0) - rendered over the range view.
    private static func countOfIndexes(_ set: IndexSet, in range: Range<Int>) -> Int {
        var count = 0
        for r in set.rangeView {
            let lower = max(r.lowerBound, range.lowerBound)
            let upper = min(r.upperBound, range.upperBound)
            if upper > lower {
                count += upper - lower
            }
        }
        return count
    }

    /// The C helper CalculateVariantsIndexesAfterRemovalOf:
    /// currentVariants: (0x43c140) the selection recalculation
    /// rides: each surviving index shifts down by the removed
    /// positions below it.
    private static func calculateIndexesAfterRemoval(
        of removed: IndexSet, current: IndexSet) -> IndexSet {
        var result = IndexSet()
        for member in current where !removed.contains(member) {
            result.insert(member - countOfIndexes(removed, below: member))
        }
        return result
    }

    /// Measured variantCountForFilter: (0x13b610): a NIL filter
    /// answers [self count] directly (the cbz branch at 0x13b634);
    /// a non-nil filter rides the owner context's metadata engine
    /// evaluatePredicate:andItemPredicate:
    /// toMetadataOfVariantsInItems: over [self items] with the nil
    /// item predicate (0x449620) and answers the matching index
    /// set's count - the metadata engine is unported; the demand
    /// records and the benign default answers the full item range.
    public internal(set) var variantCountForFilterCalls = 0
    public func variantCountForFilter(_ filter: Any?) -> Int {
        variantCountForFilterCalls += 1
        guard let filter else { return count() }
        return variantFilterIndexes(filter).count
    }

    /// The owner-context metadata-engine demand the three filter
    /// surfaces share (evaluatePredicate:andItemPredicate:
    /// toMetadataOfVariantsInItems:, 0x449620): the engine answers
    /// the matching item index set - the metadata engine is
    /// unported; the demand records and the benign default answers
    /// the full item range (every item matches).
    public internal(set) var variantFilterEvaluationCalls = 0
    private func variantFilterIndexes(_ filter: Any?) -> IndexSet {
        variantFilterEvaluationCalls += 1
        return IndexSet(integersIn: 0..<items.count)
    }

    /// Measured variantsForFilter: (0x13b6ec): NO nil branch - the
    /// engine's matching index set feeds the type-2
    /// objectsAtIndexes:type:map: with the nil map (0x13b798).
    public internal(set) var variantsForFilterCalls = 0
    public func variantsForFilter(_ filter: Any?) -> [Any] {
        variantsForFilterCalls += 1
        return objects(at: variantFilterIndexes(filter), type: 2, map: nil)
    }

    /// Measured imagesForVariantFilter: (0x13b7c8): the same engine
    /// ride then imagesForVariantsAtIndexes:map: with the nil map
    /// (0x13b870 - the type-1 dedup law applies over the matching
    /// index set).
    public internal(set) var imagesForVariantFilterCalls = 0
    public func imagesForVariantFilter(_ filter: Any?) -> [BaseObject] {
        imagesForVariantFilterCalls += 1
        return imagesForVariants(atIndexes: variantFilterIndexes(filter), map: nil)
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

    /// Measured selectedVariantsWillChange (0x1399c4): the
    /// ownerSelectedVariantsKey notification.
    public func selectedVariantsWillChange() {
        ownerWillChangeValue(forKey: ownerSelectedVariantsKey)
    }

    /// Measured selectedVariantsDidChange (0x139a00): the
    /// RANGE-CONSISTENCY RAISE first - an EMPTY filtered selection
    /// skips the check; a non-empty selection whose LAST INDEX
    /// reaches past the filtered accessor's count raises
    /// NSRangeException ("%s indexes %@ beyond bounds [0..%lu]"
    /// 0x5d4f20 over the method cstring 0x4cd299); the surviving
    /// path issues the ownerSelectedVariantsKey notification.
    public func selectedVariantsDidChange() {
        if let last = filteredVariantsAccessor.selectedIndexes.last,
           last >= filteredVariantsAccessor.count() {
            assertionFailure(
                "-[CollectionContent selectedVariantsDidChange] indexes "
                    + "\(filteredVariantsAccessor.selectedIndexes) beyond bounds [0.."
                    + "\(filteredVariantsAccessor.count() - 1)]")
        }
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
