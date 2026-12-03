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
/// The original accessors are ordered-set-like KVO to-many objects;
/// the port renders them as array-carrying stand-ins with the
/// measured surfaces.

/// Measured __Collection_Content_ImageLinks__ (superclass
/// __Collection_Content_Base__): the accessor built into the
/// CollectionContent _imageLinks ivar (offset 0x50). The port carries
/// the links array.
public class CollectionContentImageLinks: NSObject {
    /// Measured initWithContent: (the accessor init, 0x1333cc-family
    /// trampolines in the designated initializer): the content
    /// back-reference.
    public let content: CollectionContent

    /// The links the accessor carries (the transient
    /// MOImageInCollection batch in the original).
    public internal(set) var links: [BaseObject] = []

    init(content: CollectionContent) {
        self.content = content
        super.init()
    }
}

/// Measured __Collection_Content_Variants__ (superclass
/// __Collection_Content_Base__): the accessor built into the
/// CollectionContent _unfilteredVariants ivar (offset 0x58); the
/// filtered accessor subclasses it. allVariants (0x13d95c) is the pure
/// forward [self allObjects] - the ordered-set contents.
public class CollectionContentVariants: NSObject {
    /// Measured initWithContent: - the content back-reference.
    public let content: CollectionContent

    /// The variants the accessor carries (the item machinery builds
    /// them from the links in the original).
    public internal(set) var variants: [BaseObject] = []

    /// The images surface the MOCollection images/filteredImages
    /// chains ride ([list images], 0x44e5e0).
    public internal(set) var images: [BaseObject] = []

    init(content: CollectionContent) {
        self.content = content
        super.init()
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

    /// Measured initWithImageLinks:selectedVariantsRowIDs:
    /// compareVariantsRowIDs:owner: (0x1331f4) - the designated
    /// initializer. The measured prologue: the main-thread assert;
    /// [self setOwnerChangeNotificationsEnabled:NO]; the items store
    /// [NSMutableOrderedSet initWithCapacity:[links count]] +
    /// setItems:; [self setOwner:]; the five owner-key registrations;
    /// the three accessor builds into the ivars; the [owner unfilter]
    /// demand; then the per-link enumeration builds the items (the
    /// variant machinery is unported - the port records the demand).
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
        if owner != nil {
            ownerUnfilterCalls += 1
        }
        linkEnumerationCalls += 1
        enumeratedLinkCount = links.count
        self.selectedVariantsRowIDs = selectedVariantsRowIDs
        self.compareVariantsRowIDs = compareVariantsRowIDs
        // The measured init restores the notifications at the end
        // (setOwnerChangeNotificationsEnabled: again at 0x133a4c).
        ownerChangeNotificationsEnabled = true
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

    /// Measured resort (0x13a598): the three surfaces' count checks
    /// (all empty -> the tail skips the work), the
    /// [NSDate timeIntervalSinceReferenceDate] clock probe, the three
    /// full-range index sets (indexSetWithIndexesInRange: 0x44f580),
    /// the ownerWillChange:valuesAtIndexes:forKey: triple over the
    /// owner keys, the mutation marking (addMarks:toIndexes:inItems:
    /// usingMap: 0x43e540) and the sort demand, then the ownerDidChange
    /// triple.
    public internal(set) var resortCalls = 0
    public func resort() {
        resortCalls += 1
        let linkCount = imageLinksAccessor?.links.count ?? 0
        let unfilteredCount = unfilteredVariantsAccessor?.variants.count ?? 0
        let filteredCount = filteredVariantsAccessor?.variants.count ?? 0
        if linkCount == 0 && unfilteredCount == 0 && filteredCount == 0 {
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
