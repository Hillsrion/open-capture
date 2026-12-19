import DataCore
import Darwin
import Foundation
import ImageCore

/// Reconstructed Collection implementations for AppCoreShared.
/// Manages the hierarchical organization of images and variants.

/// Measured MOImageInCollectionProperties (the classref 0x669bf8,
/// the entity-creation insert 0x123818): the per-image
/// collection-membership property row the m59 cluster reads and
/// writes. The entity machinery is unported - the protocol is the
/// stand-in surface the property-row cache stores; the fixture rows
/// adopt it.
public protocol ImagePropertiesBuilding: AnyObject {
    /// Measured image (0x44daa0)/setImage: (0x464e80) - the
    /// property row's owning image (the getOrCreate tail stores
    /// the argument image).
    var propertiesImage: BaseObject? { get set }

    /// Measured collection (0x443920)/setCollection: (0x462a00) -
    /// the property row's owning collection (the smart-album tail
    /// stores self; the link tail stores the LINK's collection).
    var propertiesCollection: BaseObject? { get set }

    /// Measured collapsed (0x4438e0)/setCollapsed: (0x4629c0) - the
    /// stack-collapse flag.
    var propertiesCollapsed: Bool { get set }

    /// Measured canBeDeletedBecauseValuesAreDefault (0x442360) -
    /// the default-value cleanup gate of setImage:collapsed:.
    var propertiesCanBeDeletedBecauseValuesAreDefault: Bool { get }

    /// Measured deleteFromManagedObjectContext (0x4472a0) - the
    /// managed-object deletion the cleanup branch sends.
    func propertiesDeleteFromManagedObjectContext()

    /// Measured manualSortIndexAsNSNumber (the getter the property
    /// rebuild reads) / setManualSortIndexAsNSNumber: (0x4671e0) -
    /// the manual-sort position the m69 rebuild walk clears (nil)
    /// then re-stores per the manualSortIndexes dictionary entry.
    var propertiesManualSortIndexAsNSNumber: NSNumber? { get set }
}

public class MOCollection: CollectionBase {
    
    public func deleteFromManagedObjectContext(keepImageSettings: Bool) {
        managedObjectContext?.addToDeleted(self)
    }

    /// Measured MOCollection isSelectedCollection (0x11f2f4):
    /// [[[self document] documentContent] selectedCollection] == self.
    /// The port reaches the document-content surface through the
    /// owning document (the catalog for the folder family).
    public var isSelectedCollection: Bool {
        (owningDocument as? SessionBase)?.selectedCollection === self
    }

    /// Measured setServedByCapturePilot: (0x46a0a0) - the Capture
    /// Pilot service flag the delete cascade clears and the
    /// MOProjectCollection creation setters read on the OLD
    /// collection before handing the new one to the image server
    /// manager (0x161344-family).
    public var servedByCapturePilot = false

    /// The recorded didBecomeSelectedCollection demand (the measured
    /// awake tails call it when the collection IS selected).
    public internal(set) var didBecomeSelectedCollectionCalls = 0
    public func didBecomeSelectedCollection() {
        didBecomeSelectedCollectionCalls += 1
    }

    /// The recorded willNoLongerBeSelectedCollection demand (the
    /// measured setSelectedCollection: 0x140684 sends it to the OLD
    /// collection before the store). The original's body (MOCollection
    /// 0x11f36c) cancels the image check queue's operations
    /// (cancelAllOperations), stops watching each image's filesystem
    /// (stopWatchingFilesystem/cancelProxyCheck/cancelStateCheck) and
    /// clears the observing flag; the MOFolderCollection override
    /// (0x141b8c) walks the folder collections at the absolute path
    /// and invalidates their metadata statistics. The watching and
    /// queue machinery is unported - the port records the call.
    public internal(set) var willNoLongerBeSelectedCollectionCalls = 0
    public func willNoLongerBeSelectedCollection() {
        willNoLongerBeSelectedCollectionCalls += 1
    }

    /// The measured search surface the base filter combines
    /// ([[self searchManager] predicate], MOCollection filter
    /// 0x12a260); the port keeps the contributing predicate as a
    /// stored surface (the search manager is unported).
    public var searchPredicate: NSPredicate?

    /// Measured MOCollection unfilter (0x12a0fc): nil for
    /// non-variant-based collections; variant-based collections build
    /// a project-scoped predicate (the kindOf-project branch over
    /// classref 0x669950) - the port substitutes the equivalent
    /// formatted predicate from the binary's own string table
    /// ("(isInsideCatalog == 1 && (isTrashed == 0 OR isTrashed ==
    /// NULL))", 0x5e7080).
    public func unfilter() -> NSPredicate? {
        guard isVariantBased else { return nil }
        return NSPredicate(
            format: "(isInsideCatalog == 1 && (isTrashed == 0 OR isTrashed == NULL))")
    }

    /// Measured MOCollection filter (0x12a260): the unfilter predicate
    /// AND-combines with the search manager's predicate; a nil
    /// contribution drops out of the compound.
    public func filter() -> NSPredicate? {
        let un = unfilter()
        if let search = searchPredicate {
            if let un = un {
                return NSCompoundPredicate(andPredicateWithSubpredicates: [un, search])
            }
            return search
        }
        return un
    }

    /// Measured MOCollection filterEffective (0x12a374): the search
    /// manager's effective filter ([[self searchManager]
    /// filterEffective] over the lazily-built _searchManager ivar +
    /// newSearchManager 0x457ca0) - the manager machinery is
    /// unported; the port answers nil.
    public var filterEffective: NSPredicate? { nil }

    // MARK: - The content surface and the variant delegation family

    /// The _content ivar (offset 120, ivar slot 0x66c080) stand-in.
    public internal(set) var rawBaseContent: NSObject?

    /// The recorded lazy-build demands of the content getter (the
    /// [[CollectionContent alloc] initWithCollection:self] build with
    /// its readPersistedImageLinks demand, then
    /// checkPrimaryAndCompareVariants).
    public internal(set) var baseContentBuildCalls = 0

    /// Measured MOCollection content (0x11f014): the main-thread
    /// assert ([NSThread isMainThread] over the POAssertionHandler
    /// failure path), then a nil _content lazily builds
    /// [[CollectionContent alloc] initWithCollection:self] (0x133d34,
    /// which rides [self readPersistedImageLinks]) and issues
    /// checkPrimaryAndCompareVariants; the stored ivar answers. The
    /// persisted-link read is unported - the port records the build
    /// demand and answers the stand-in store.
    public var content: NSObject? {
        get {
            if rawBaseContent == nil {
                baseContentBuildCalls += 1
            }
            return rawBaseContent
        }
        set { rawBaseContent = newValue }
    }

    /// Measured MOCollection includesChildContents (0x12a8b8): the
    /// constant NO.
    public var includesChildContents: Bool { false }

    /// Measured -[MOCollection allowsChildrenOfClass:] (0x12a8c0):
    /// the constant NO - the MOProjectCollection override
    /// (0x15b430) narrows it.
    public func allowsChildrenOfClass(_ cls: AnyClass) -> Bool {
        false
    }

    /// Measured -[MOCollection allowsChild:] (0x12a8c8): the
    /// constant NO - the MOProjectCollection override (0x15b284)
    /// narrows it.
    public func allowsChild(_ child: CollectionBase?) -> Bool {
        false
    }

    /// Measured -[MOCollection childrenOfClass:] (0x12a8d0): the
    /// walk over [self children] (the count re-read each
    /// iteration, 0x12a98c) appending the [child
    /// isMemberOfClass:] EXACT-class matches (the NSMutableArray
    /// array at 0x12a8f4); the single-threaded port renders the
    /// equivalent filter.
    public func childrenOfClass(_ cls: AnyClass) -> [CollectionBase] {
        children.filter { $0.isMember(of: cls) }
    }

    /// Measured -[MOCollection collectionNamed:class:] (0x12aefc):
    /// the walk over [self childrenOfClass:] comparing [[child
    /// valueForKey:@"name"] (the CFString 0x5d1f40)
    /// isEqualToString:name] - the FIRST match answers (the
    /// enumeration breaks at 0x12b010); a NIL name column never
    /// matches (the msgSend to nil answers NO), and a nil search
    /// name equally never matches (the isEqualToString: nil
    /// argument).
    public func collectionNamed(_ name: String?, class cls: AnyClass) -> CollectionBase? {
        for child in childrenOfClass(cls) {
            if let childName = child.name, let name, childName == name {
                return child
            }
        }
        return nil
    }

    /// Measured -[MOCollection isNameTaken:class:] (0x12b06c): the
    /// tail - [self collectionNamed:name class:] != nil.
    public func isNameTaken(_ name: String?, class cls: AnyClass) -> Bool {
        collectionNamed(name, class: cls) != nil
    }

    /// Measured -[MOCollection uniquifyCollectionName:class:]
    /// (0x12b0a0): a free name answers UNCHANGED (the cbz at
    /// 0x12b0fc); a taken one reformats the ORIGINAL name with the
    /// "%@ %d" counter walk (the CFString 0x5e7600, the counter
    /// starting at 1 - "Name 1", "Name 2"...) until [self
    /// collectionNamed:candidate class:] answers nil.
    public func uniquifyCollectionName(_ name: String, class cls: AnyClass) -> String {
        guard collectionNamed(name, class: cls) != nil else { return name }
        var counter = 1
        var candidate = String(format: "%@ %d", name, counter)
        while collectionNamed(candidate, class: cls) != nil {
            counter += 1
            candidate = String(format: "%@ %d", name, counter)
        }
        return candidate
    }

    // MARK: - The collection-creation class factories
    // (0x12b190/0x12b320)

    /// The recorded +entityName demand (the CoreObject class
    /// surface 0x212538, the msgSend stub 0x449260): the CD
    /// entity-name machinery is unported - the stand-in answers
    /// the class name, the demand records.
    public static var entityNameFetchCalls = 0
    public class var entityName: String {
        entityNameFetchCalls += 1
        return "MOCollection"
    }

    /// The creation stand-in of the measured factory's
    /// insertNewObjectForEntityNamed:asTransient: (0x451560): the
    /// CD insert machinery is unported; the injectable closure
    /// answers the class's instance (the default nil, the tests
    /// pose it).
    public static var insertNewObjectForEntityNamedAsTransient:
        (String, Bool, ObjectContext?) -> MOCollection? = { _, _, _ in nil }

    /// The recorded setUuid: demand of the uuid-carrying factory:
    /// the port's CollectionBase.uuid is a let (the immutable
    /// stand-in) - the measured [newObject setUuid:] (0x46bac0)
    /// cannot render, the demand records.
    public static var setUuidDemandCalls = 0

    /// Measured +[MOCollection collectionWithName:parent:
    /// transient:index:] (0x12b190): the NIL-NAME assert (the
    /// NSExceptionHandler handleFailureInMethod pass,
    /// MOCollection.m line 2627); the unique name - [parent
    /// uniquifyCollectionName:name class:[self class]]; the
    /// creation - [[parent managedObjectContext]
    /// insertNewObjectForEntityNamed:[self entityName]
    /// asTransient:transient] (the stand-in closure); [newObject
    /// setName:uniqueName] and [[parent children]
    /// insertObject:newObject atIndex:] (the out-of-range raise,
    /// the port's assertionFailure). A nil parent answers nil all
    /// the way down (the msgSend-to-nil chain).
    @discardableResult
    public static func collection(
        named name: String?, parent: MOCollection?, transient: Bool, index: Int
    ) -> MOCollection? {
        guard let name else {
            assertionFailure(
                "the nil-name assert (MOCollection.m:2627, the handleFailureInMethod pass)")
            return nil
        }
        guard let parent else { return nil }
        let uniqueName = parent.uniquifyCollectionName(name, class: self)
        let context = parent.managedObjectContext
        let newObject = insertNewObjectForEntityNamedAsTransient(entityName, transient, context)
        if let newObject {
            newObject.name = uniqueName
            guard index >= 0, index <= parent.children.count else {
                assertionFailure(
                    "the out-of-range insertion index (insertObject:atIndex:)")
                return newObject
            }
            parent.children.insert(newObject, at: index)
        }
        return newObject
    }

    /// Measured +[MOCollection collectionWithName:parent:
    /// transient:index:uuid:] (0x12b320): the same law with the
    /// NIL-NAME assert at MOCollection.m line 2647 and the
    /// [newObject setUuid:uuid] (0x46bac0) between the name store
    /// and the children insertion.
    @discardableResult
    public static func collection(
        named name: String?, parent: MOCollection?, transient: Bool, index: Int, uuid: String?
    ) -> MOCollection? {
        guard let name else {
            assertionFailure(
                "the nil-name assert (MOCollection.m:2647, the handleFailureInMethod pass)")
            return nil
        }
        guard let parent else { return nil }
        let uniqueName = parent.uniquifyCollectionName(name, class: self)
        let context = parent.managedObjectContext
        let newObject = insertNewObjectForEntityNamedAsTransient(entityName, transient, context)
        if let newObject {
            newObject.name = uniqueName
            setUuidDemandCalls += 1
            guard index >= 0, index <= parent.children.count else {
                assertionFailure(
                    "the out-of-range insertion index (insertObject:atIndex:)")
                return newObject
            }
            parent.children.insert(newObject, at: index)
        }
        return newObject
    }

    /// The _cachedVariantCount ivar (ivar slot 0x66c0e4) stand-in -
    /// the plain ivar getter 0x12bd24.
    public internal(set) var cachedVariantCount: NSNumber?

    /// Measured MOCollection variantCount (0x1259e0): a non-nil
    /// _content ivar answers the content path
    /// ([[content unfilteredVariants] count]); a nil content with
    /// includesChildContents YES and a non-variant-based collection
    /// answers the cached count stand-in, falling back to the
    /// readPersistedImageLinks enumeration (recorded, answers zero);
    /// a variant-based collection falls through to the content path.
    public func variantCount() -> Int {
        if rawBaseContent != nil || !includesChildContents || isVariantBased {
            return ((content as? CollectionContent)?
                .unfilteredVariantsAccessor?.variants.count ?? 0)
        }
        if let cached = cachedVariantCount {
            return cached.intValue
        }
        return 0
    }

    /// Measured MOCollection countOfVariants (0x125c28): the pure
    /// dynamic forward [self variantCount].
    public func countOfVariants() -> Int {
        variantCount()
    }

    /// Measured MOCollection unfilteredVariants (0x125d18): the chain
    /// [[self content] unfilteredVariants] - the content's unfiltered
    /// accessor.
    public func unfilteredVariants() -> CollectionContentVariants? {
        (content as? CollectionContent)?.unfilteredVariants
    }

    /// Measured MOCollection resultingVariants (0x125cd4): the chain
    /// [[self content] filteredVariants] - the content's filtered
    /// (with-selection) accessor.
    public func resultingVariants() -> CollectionContentVariants? {
        (content as? CollectionContent)?.filteredVariants
    }

    /// Measured MOCollection variants (0x125c2c): the chain
    /// [[[self content] unfilteredVariants] allVariants].
    public func variants() -> [Any]? {
        unfilteredVariants()?.allVariants()
    }

    /// Measured MOCollection filteredVariants (0x125c90): the chain
    /// [[self resultingVariants] allVariants].
    public func filteredVariants() -> [Any]? {
        resultingVariants()?.allVariants()
    }

    /// Measured MOCollection selectedVariants (0x125d5c): the chain
    /// [[self resultingVariants] selectedVariants].
    public func selectedVariants() -> [Any]? {
        (resultingVariants() as? CollectionContentVariantsWithSelection)?
            .selectedVariants()
    }

    /// Measured MOCollection compareVariants (0x125e00): the chain
    /// [[self resultingVariants] compareVariants].
    public func compareVariants() -> [Any]? {
        (resultingVariants() as? CollectionContentVariantsWithSelection)?
            .compareVariants()
    }

    /// Measured MOCollection imageLinks (0x126f60): the chain
    /// [[self content] imageLinks] - the content's imageLinks
    /// accessor.
    public func imageLinks() -> CollectionContentImageLinks? {
        (content as? CollectionContent)?.imageLinks
    }

    /// Measured MOCollection images (0x126e04): the chain
    /// [[self content] unfilteredVariants] images].
    public func images() -> [Any]? {
        unfilteredVariants()?.images().map { $0 }
    }

    /// Measured MOCollection filteredImages (0x126e48): the chain
    /// [[self resultingVariants] images].
    public func filteredImages() -> [Any]? {
        resultingVariants()?.images().map { $0 }
    }

    /// Measured MOCollection setSelectedVariants:withPrimaryVariant:
    /// (0x125fd0): the main-thread assert (the NSExceptionHandler
    /// handleFailureInMethod pass, MOCollection.m:1665); the
    /// per-variant walk (0x1260e0) - each variant's image takes
    /// [self linkForImage:] (the m58 law), a found link's IMAGE
    /// with [self isImageCollapsed:] (the m59 law) expands through
    /// [self setImage:collapsed:NO] (the LINK's image, not the
    /// variant's); the new
    /// primary is the ARGUMENT when [variants containsObject:]
    /// answers, else the array's firstObject; the
    /// willChangeValueForKey:@"selectedVariants" bracket
    /// (0x5e7120), the CONDITIONAL @"primaryVariant" bracket
    /// (0x5da800, only when the old primary differs), the context
    /// lock + disableChangeNotifications (the m50-era pair - the
    /// demand records), the REAL selection replace ([[self
    /// resultingVariants] setSelectedVariants:]), the raw
    /// _setPrimaryVariant: store, the _selectedVariantsChanged
    /// byte (the offset slot 0x66c07c), the enable pairs, the did
    /// brackets in the reverse order.
    public internal(set) var setSelectedVariantsCalls = 0
    public internal(set) var setSelectedVariantsLinkWalkCalls = 0
    public internal(set) var setSelectedVariantsContextLockCalls = 0
    public func setSelectedVariants(_ variants: [Any], withPrimaryVariant primary: Any?) {
        setSelectedVariantsCalls += 1
        for variant in variants {
            guard let variantImage =
                (variant as? CollectionContentItemBuilding)?.itemImage as? BaseObject
            else { continue }
            // The walk demand keeps the m56 observable (per
            // image-bearing variant); the link search and the
            // collapsed-restore are the real m58/m59 laws.
            setSelectedVariantsLinkWalkCalls += 1
            if let link = linkForImage(variantImage) {
                let linkImage =
                    (link as? CollectionContentItemBuilding)?.itemImage as? BaseObject
                if isImageCollapsed(linkImage) {
                    setImage(linkImage, collapsed: false)
                }
            }
        }
        let newPrimary: BaseObject?
        if let primary = primary as? BaseObject,
           variants.contains(where: { ($0 as? BaseObject) === primary })
        {
            newPrimary = primary
        } else {
            newPrimary = variants.first as? BaseObject
        }
        willChangeValue(forKey: "selectedVariants")
        let oldPrimary = primaryVariant
        let primaryChanged = oldPrimary !== newPrimary
        if primaryChanged {
            willChangeValue(forKey: "primaryVariant")
        }
        setSelectedVariantsContextLockCalls += 1
        (resultingVariants() as? CollectionContentVariantsWithSelection)?
            .setSelectedVariants(variants)
        _setPrimaryVariant(newPrimary)
        selectedVariantsChanged = true
        if primaryChanged {
            didChangeValue(forKey: "primaryVariant")
        }
        didChangeValue(forKey: "selectedVariants")
    }

    /// Measured MOCollection setSelectedVariants: (0x125da0): the
    /// thin forward keeping the current primary - [self
    /// setSelectedVariants:withPrimaryVariant:[self
    /// primaryVariant]].
    public func setSelectedVariants(_ variants: [Any]) {
        setSelectedVariants(variants, withPrimaryVariant: primaryVariant)
    }

    /// Measured MOCollection addVariants: (0x121978): a
    /// variant-based collection walks the variants creating the
    /// missing links ([self linkForVariant:] 0x455100,
    /// createNewLinkForVariant: 0x445680, addObject:); the
    /// non-variant-based walk collects the variants' images
    /// ([variant image] 0x44daa0). The link/image machinery is
    /// unported - the demand records.
    public internal(set) var addVariantsCalls = 0
    public func addVariants(_ variants: [Any]) {
        addVariantsCalls += 1
    }

    /// Measured MOCollection removeVariants: (0x12775c): collects the
    /// per-variant links ([self linkForVariant:]) and their images for
    /// the removal walk. The link machinery is unported - the demand
    /// records.
    public internal(set) var removeVariantsCalls = 0
    public func removeVariants(_ variants: [Any]) {
        removeVariantsCalls += 1
    }

    /// Measured MOCollection removeAllImages (0x12870c): the
    /// removeAllVariantAndImageLinks_keepImageSettings: demand
    /// (0x45d940); an includesChildContents collection also notifies
    /// the parent (childWillRemoveImageLinks: 0x4431a0) and clears
    /// the content's links ([[self content] removeImageLinks:]
    /// 0x45dae0); the analytics-reporter tail
    /// (analyticsReporterWithDocument: 0x43f9a0). The machinery is
    /// unported - the demand records.
    public internal(set) var removeAllImagesCalls = 0
    public func removeAllImages() {
        removeAllImagesCalls += 1
    }

    /// Measured MOCollection awakeFromInsert (0x11e8e4): tail-jumps to
    /// awakeFromInsertWithDocumentUUID:rootCollectionUUID: with nil/nil.
    public func awakeFromInsert() {
        awakeFromInsertWithDocumentUUID(nil, rootCollectionUUID: nil)
    }

    /// Measured MOCollection awakeFromInsertWithDocumentUUID:
    /// rootCollectionUUID: (0x11e8f0): the default sort id lands
    /// through the super setSortOrder: (selref 0x662110); the creation
    /// and modification dates take [NSDate date]; a selected collection
    /// becomes it.
    public func awakeFromInsertWithDocumentUUID(
        _ documentUUID: String?, rootCollectionUUID: String?
    ) {
        sortOrder = SortIDs.defaultSortID
        let now = Date()
        dateCreated = now
        dateModified = now
        if isSelectedCollection {
            didBecomeSelectedCollection()
        }
    }

    /// Measured MOCollection awakeFromFetch (0x11e9c0): unless the
    /// collection is a MOCatalogFolderCollection (classref 0x669ba0 -
    /// which sorts its children in loadChildren), the fetched children
    /// end sorted by collectionIndex (setSorting:withPrefix: with the
    /// empty prefix - the same law as loadChildren 0x11d358); a
    /// selected collection becomes it.
    public func awakeFromFetch() {
        if !(self is MOCatalogFolderCollection) {
            children.sort { $0.collectionIndex < $1.collectionIndex }
        }
        if isSelectedCollection {
            didBecomeSelectedCollection()
        }
    }

    // MARK: - The Protected category (milestone 50: 0x27b2ec..0x27b888)

    /// Measured -[MOCollection(Protected) compareVariantsRowIDs]
    /// (0x27b2ec): [[self resultingVariants]
    /// rowIDsAtIndexes:[[self resultingVariants]
    /// compareVariantsIndexes]] - both fetches ride the m35 chain;
    /// the MOSmartCollection override (0x162cb4, the stored rowIDs
    /// with the isSelectedCollection/detached nil gates) stays the
    /// smart class's own measured law.
    public func compareVariantsRowIDs() -> [Int64] {
        guard let variants = resultingVariants() as? CollectionContentVariantsWithSelection else {
            return []
        }
        return variants.rowIDs(at: variants.compareVariantsIndexes())
            .map { Int64(bitPattern: $0) }
    }

    /// The undo/lock machinery demands of the protected check: the
    /// [[self undoManager] disableUndoRegistration] pair (the
    /// BaseObject(Undo) getter 0x536fc over the context's
    /// undoManagerForContext:) and the context lock +
    /// disableChangeNotifications (0x43b98c/0x448180) - the
    /// machinery is unported; the demands record.
    public internal(set) var protectedUndoDemandCalls = 0
    public internal(set) var protectedContextLockCalls = 0

    /// Measured -[MOCollection(Protected)
    /// checkPrimaryAndCompareVariants] (0x27b480): the main-thread
    /// assert (m:64, the cstring 0x4e3524/file 0x4e3580); the undo
    /// disable, the context lock + disableChangeNotifications; the
    /// PRIMARY check - a nil [self primaryVariant], or a primary
    /// NOT found by [[self resultingVariants] indexOfVariant:],
    /// REPLACES with [[self resultingVariants]
    /// firstSelectedVariant:]; a FOUND primary SELECTS its index
    /// ([[self resultingVariants] selectVariantAtIndex:]); the
    /// enable pairs close. The compare surface is untouched by
    /// this body - the selector inventory carries no compare
    /// message (the name notwithstanding).
    public func checkPrimaryAndCompareVariants() {
        protectedUndoDemandCalls += 1
        protectedContextLockCalls += 1
        let variants = resultingVariants() as? CollectionContentVariantsWithSelection
        if let primary = primaryVariant {
            let idx = variants?.indexOfVariant(primary) ?? NSNotFound
            if idx == NSNotFound {
                setPrimaryVariant(variants?.firstSelectedVariant())
            } else {
                variants?.selectVariant(at: idx)
            }
        } else {
            setPrimaryVariant(variants?.firstSelectedVariant())
        }
    }

    /// The content-collection rowID surface: the measured
    /// contentCollectionRowIDs (0x27b6fc) is REAL - the fresh array
    /// takes [self rowid] first, then (an includesChildContents
    /// collection) every allDescendants rowid.
    public internal(set) var readPersistedImageLinksCalls = 0

    /// Measured -[MOCollection(Protected) readPersistedImageLinks]
    /// (0x27b888): [[self managedObjectContext]
    /// imageLinksForCollectionRowIDs:[self
    /// contentCollectionRowIDs]] - the context's persisted-link
    /// fetch is unported; the demand records and the empty array
    /// answers.
    public func readPersistedImageLinks() -> [BaseObject] {
        readPersistedImageLinksCalls += 1
        _ = contentCollectionRowIDs()
        return []
    }

    /// Measured -[MOCollection(Protected) readPersistedVariantLinks]
    /// (0x27b8fc): the variant-links twin - [[self
    /// managedObjectContext] variantLinksForCollectionRowIDs:[self
    /// contentCollectionRowIDs]] (0x44e...-family): the fetch is
    /// unported; the demand records and the empty array answers.
    public internal(set) var protectedReadPersistedVariantLinksCalls = 0
    public func readPersistedVariantLinks() -> [BaseObject] {
        protectedReadPersistedVariantLinksCalls += 1
        _ = contentCollectionRowIDs()
        return []
    }

    /// Measured MOCollection allDescendants (0x12a9cc): the fresh
    /// array; the enumeration over [self children] appends each
    /// child then addObjectsFromArray:[child allDescendants] - the
    /// RECURSIVE flattening over any child (the m34 port misplaced
    /// it on the catalog-folder subclass with a folder cast; the
    /// measured base law is the plain recursion).
    public func allDescendants() -> [CollectionBase] {
        var result: [CollectionBase] = []
        for child in children {
            result.append(child)
            if let collection = child as? MOCollection {
                result.append(contentsOf: collection.allDescendants())
            }
        }
        return result
    }

    /// Measured -[MOCollection(Protected) contentCollectionRowIDs]
    /// (0x27b6fc): the fresh array takes [self rowid] FIRST (the
    /// numberWithUnsignedLongLong: wrap), then an
    /// includesChildContents collection appends every
    /// allDescendants member's rowid.
    public func contentCollectionRowIDs() -> [UInt64] {
        var rowids: [UInt64] = [UInt64(bitPattern: databaseRowID ?? 0)]
        if includesChildContents {
            for descendant in allDescendants() {
                rowids.append(UInt64(bitPattern: descendant.databaseRowID ?? 0))
            }
        }
        return rowids
    }

    /// Measured -[MOCollection(Protected) selectedVariantRowIDs]
    /// (0x27b260): the compareVariantsRowIDs mirror over the
    /// SELECTION - [[self resultingVariants]
    /// rowIDsAtIndexes:[[self resultingVariants]
    /// selectedIndexes]]; the MOSmartCollection override (0x162cb4's
    /// selectedVariantRowIDs twin) stays the smart class's own
    /// stored law.
    public func selectedVariantRowIDs() -> [Int64] {
        guard let variants = resultingVariants() as? CollectionContentVariantsWithSelection else {
            return []
        }
        return variants.rowIDs(at: variants.selectedIndexes)
            .map { Int64(bitPattern: $0) }
    }

    /// Measured -[MOCollection(Protected) refilter] (0x27afbc): the
    /// undo-registration disable/enable wrapper around [[self
    /// content] refilter] (the content's own 0x133a40 law).
    public func refilter() {
        protectedUndoDemandCalls += 1
        (content as? CollectionContent)?.refilter()
    }

    /// The measured _metadataStatistics ivar (the lazy slot at
    /// 0x12a474): the getter 0x12a458 allocs the stats object and
    /// initWithSearchManager: caches it once.
    public private(set) var metadataStatisticsObject: MetadataStatistics?
    public func metadataStatistics() -> MetadataStatistics {
        if let metadataStatisticsObject = metadataStatisticsObject {
            return metadataStatisticsObject
        }
        // [self searchManager] (0x460440) rides the lazily-built
        // manager machinery (newSearchManager 0x457ca0) - unported,
        // nil answers.
        let stats = MetadataStatistics(searchManager: nil)
        metadataStatisticsObject = stats
        return stats
    }

    /// Measured -[MOCollection(Protected) invalidateMetadataStatistics]
    /// (0x27b230): [[self metadataStatistics] invalidateStatistics]
    /// (0x451960 over the stats object).
    public func invalidateMetadataStatistics() {
        metadataStatistics().invalidateStatistics()
    }

    /// The computed-metadata refresh demand (the per-variant
    /// [variant updateComputedMetadata] of the reload loop) and the
    /// context's propertyCountsForVariantRowIDs: engine demand -
    /// both unported; the demands record.
    public internal(set) var updateComputedMetadataCalls = 0
    public internal(set) var propertyCountsDemandCalls = 0

    /// Measured -[MOCollection(Protected) reloadMetadataStatistics]
    /// (0x27b030): the fast enumeration over [[self
    /// unfilteredVariants] allVariants] issues per-variant
    /// updateComputedMetadata; [self refilter]; [self
    /// checkPrimaryAndCompareVariants]; the unfiltered rowIDs
    /// (rowIDsAsIndexSet) feed the context's
    /// propertyCountsForVariantRowIDs: (the engine unported - the
    /// demand records and the empty dictionary answers);
    /// [[self metadataStatistics]
    /// reloadCountsFromPropertyCountsDictionary:theCounts].
    public func reloadMetadataStatistics() {
        for variant in (unfilteredVariants()?.allVariants() ?? []) {
            _ = variant
            updateComputedMetadataCalls += 1
        }
        refilter()
        checkPrimaryAndCompareVariants()
        propertyCountsDemandCalls += 1
        metadataStatistics().reloadCountsFromPropertyCountsDictionary([:])
    }

    /// The entity-creation machinery demands of the protected
    /// inserts ([[self managedObjectContext] entityName /
    /// isTransient / insertNewObjectForEntityNamed): the
    /// context machinery is unported; the demands record and nil
    /// answers.
    public internal(set) var protectedInsertNewImageLinkCalls = 0
    public internal(set) var protectedInsertNewVariantLinkCalls = 0

    /// Measured -[MOCollection(Protected) insertNewImageLink]
    /// (0x27b378): the context's entity-name machinery creates the
    /// transient link object - unported, nil answers.
    public func insertNewImageLink() -> BaseObject? {
        protectedInsertNewImageLinkCalls += 1
        return nil
    }

    /// Measured -[MOCollection(Protected) insertNewVariantLink]
    /// (0x27b3fc): the image-link twin - unported, nil answers.
    public func insertNewVariantLink() -> BaseObject? {
        protectedInsertNewVariantLinkCalls += 1
        return nil
    }

    // MARK: - The base content/init and state family (milestone 52:
    // 0x11f0fc..0x124004)

    /// Measured -[MOCollection initializeContentIncludingParents]
    /// (0x11f0fc): the [self content] touch (the object retained
    /// and released without use - the lazy build side effect is
    /// the observable) then [[self parent]
    /// initializeContentIncludingParents] - the walk climbs the
    /// whole parent chain.
    public func initializeContentIncludingParents() {
        _ = content
        (parent as? MOCollection)?.initializeContentIncludingParents()
    }

    /// The port-side call record for the measured law - the
    /// folder-era port introduced it as its stand-in's observable;
    /// the catalog tests assert it on the walked collections.
    public internal(set) var reinitializeContentCalls = 0

    /// Measured -[MOCollection recursivelyReinitializeContent]
    /// (0x11f14c): the "resultingVariants" KVO bracket (the
    /// CFString 0x5e7220) around the whole body; the walk over
    /// [self children] recurses first, then the _content ivar
    /// clears (the old object released, content = nil) and
    /// setCachedVariantCount:0 lands; the bracket closes and the
    /// invalidateMetadataStatistics + resetToAutomaticSortingIfNeeded
    /// pair finishes the reset. The m33-era catalog-folder port
    /// carried a partial stand-in of this law - the full body
    /// lives on the base now.
    public func recursivelyReinitializeContent() {
        reinitializeContentCalls += 1
        willChangeValue(forKey: "resultingVariants")
        for child in children {
            (child as? MOCollection)?.recursivelyReinitializeContent()
        }
        content = nil
        cachedVariantCount = NSNumber(value: 0)
        didChangeValue(forKey: "resultingVariants")
        invalidateMetadataStatistics()
        resetToAutomaticSortingIfNeeded()
    }

    /// Measured -[MOCollection resetToAutomaticSortingIfNeeded]
    /// (0x11f290): a collection that supports manual sorting keeps
    /// its order; an automatically-sorted one has nothing to do; a
    /// manually-sorted one without manual-sort support falls back
    /// to [SortIDs defaultSortID] through setSortOrder:. The m15
    /// port had placed this IMP on the catalog-folder subclass -
    /// the measured law is the MOCollection base, moved here (the
    /// subclass gates ride the supportsManualSorting override).
    public func resetToAutomaticSortingIfNeeded() {
        if supportsManualSorting { return }
        if !isSortingManually { return }
        sortOrder = SortIDs.defaultSortID
    }

    /// Measured -[MOCollection supportsManualSorting] (0x124550):
    /// the constant YES - the MOCatalogFolderCollection override
    /// (0x11e0ec) is the only narrowing.
    public var supportsManualSorting: Bool { true }

    /// Measured -[MOCollection isSortingManually] (0x1244b8):
    /// [@"-" isEqualToString:[[SortIDs sorterForSortID:[self
    /// sortOrder]] sortingType]] - the collection sorts manually
    /// when its sort-order id belongs to the @"-"-typed (manual)
    /// sorter.
    public var isSortingManually: Bool {
        sortOrder == SortIDs.manualSortID
    }

    // MARK: - The manual-sort family (milestone 69:
    // 0x124380..0x1251c4 + the property rebuild 0x11eaa4)

    /// The _manualSortIndexes ivar (the offset slot 0x66c078)
    /// stand-in - the lazy cache behind manualSortIndexes, keyed
    /// by the IMAGE rowid (the rowIDsOfPickedImages space).
    private var manualSortIndexesIvar: [UInt64: Int]?

    /// The recorded fetch demand of the lazy getter - the measured
    /// [self fetchManualSortIndexesForCollection:self] send
    /// (0x44a0a0): the row-store machinery is unported, the
    /// demand records and the empty dictionary answers.
    public internal(set) var fetchManualSortIndexesForCollectionCalls = 0

    /// The NSManagedObject isInserted stand-in (the branch at
    /// 0x124424): an inserted collection stores the fresh empty
    /// dictionary WITHOUT the fetch.
    public var isInserted = false

    /// Measured -[MOCollection manualSortIndexes] (0x124380): the
    /// main-thread assert ("Should be on main thread",
    /// POAssertionHandler, MOCollection.m:1403), then the lazy
    /// ivar - a cached dictionary answers; an INSERTED collection
    /// answers the fresh empty dictionary; otherwise the context
    /// fetch fills the ivar (unported here, the demand records).
    public func manualSortIndexes() -> [UInt64: Int] {
        if !Thread.isMainThread {
            assertionFailure("Should be on main thread (MOCollection.m:1403)")
        }
        if let cached = manualSortIndexesIvar {
            return cached
        }
        let fresh: [UInt64: Int] = isInserted ? [:] : {
            fetchManualSortIndexesForCollectionCalls += 1
            return [:]
        }()
        manualSortIndexesIvar = fresh
        return fresh
    }

    /// Measured -[MOCollection hasManualSorting] (0x124478):
    /// [[self manualSortIndexes] count] != 0.
    public var hasManualSorting: Bool {
        !manualSortIndexes().isEmpty
    }

    /// The recorded undo-registration demand of the prepare: the
    /// [[self undoManager] prepareWithInvocationTarget:self] +
    /// performBlock:onObjectWithUndoKey:[self undoKey] pair
    /// (0x124558) - the undo manager is unported machinery.
    public internal(set) var prepareForChangingManualSortIndexesCalls = 0

    /// The recorded property-rebuild demand (0x11eaa4).
    public internal(set) var updateImageInCollectionPropertiesWithManualSortIndexesCalls = 0

    /// The dictionary snapshot the measured undo block captures
    /// (the block 0x124678 restores it into the ivar at undo
    /// time, then [[collection content] resort] +
    /// updateImageInCollectionPropertiesWithManualSortIndexes) -
    /// the undo machinery is unported, the port keeps the
    /// snapshot.
    public private(set) var manualSortIndexesBeforeLastChange: [UInt64: Int] = [:]

    /// Measured -[MOCollection prepareForChangingManualSortIndexes]
    /// (0x124558): registers the undo block over the CURRENT
    /// dictionary, then the ivar takes the FRESH empty dictionary
    /// (the +0x78 store at 0x124644).
    public func prepareForChangingManualSortIndexes() {
        prepareForChangingManualSortIndexesCalls += 1
        manualSortIndexesBeforeLastChange = manualSortIndexes()
        manualSortIndexesIvar = [:]
    }

    /// The recorded per-entry image fetch of the property rebuild
    /// - the measured [[self managedObjectContext]
    /// objectForClass:MOImage withRowID:] (0x458960); the port
    /// answers the rowid-matched image from the link surfaces.
    public internal(set) var manualSortImageFetchCalls = 0

    /// The objectForClass:MOImage withRowID: stand-in: the link
    /// surfaces walk (the m58 linkForImage pattern) answering the
    /// image the rowid names.
    private func imageForRowID(_ rowid: UInt64) -> BaseObject? {
        for link in imageLinks()?.links ?? [] {
            if let image = (link as? CollectionContentItemBuilding)?.itemImage,
                image.rowid == rowid {
                return image as? BaseObject
            }
        }
        return nil
    }

    /// Measured -[MOCollection
    /// updateImageInCollectionPropertiesWithManualSortIndexes]
    /// (0x11eaa4): every cached property row's sort index clears
    /// ([[self imagePropertiesCache] allValues], each
    /// setManualSortIndexAsNSNumber:nil), then per dictionary
    /// entry the block fetches the image by the rowid key
    /// (objectForClass:MOImage withRowID:, protocolCast:), a NIL
    /// fetch SKIPS the entry (the cbz at 0x11eccc), and the
    /// surviving image's getOrCreatePropertiesForImage: row takes
    /// setManualSortIndexAsNSNumber: with the dictionary value.
    public func updateImageInCollectionPropertiesWithManualSortIndexes() {
        updateImageInCollectionPropertiesWithManualSortIndexesCalls += 1
        let current = manualSortIndexes()
        for property in imagePropertiesCache().values {
            (property as? ImagePropertiesBuilding)?.propertiesManualSortIndexAsNSNumber = nil
        }
        for (rowid, position) in current {
            manualSortImageFetchCalls += 1
            guard let image = imageForRowID(rowid) else { continue }
            let property = getOrCreateProperties(for: image)
            (property as? ImagePropertiesBuilding)?.propertiesManualSortIndexAsNSNumber =
                position as NSNumber
        }
    }

    /// Measured -[MOCollection resetManualSorting] (0x1246f0):
    /// prepareForChangingManualSortIndexes FIRST, then the
    /// 1-BASED positions over [[self imageLinks]
    /// rowIDsOfPickedImages] (the running counter starts at 1,
    /// incremented after each write, 0x124784..0x1247f8), then
    /// the property rebuild - NO content resort on this path.
    public func resetManualSorting() {
        prepareForChangingManualSortIndexes()
        var position = 1
        for rowid in imageLinks()?.rowIDsOfPickedImages() ?? [] {
            manualSortIndexesIvar?[rowid] = position
            position += 1
        }
        updateImageInCollectionPropertiesWithManualSortIndexes()
    }

    /// The recorded sharedLogger demands of the two
    /// manuallySortCollection: guards (the
    /// logObject:method:message: sends at 0x124b54/0x124b8c) -
    /// the logger is unported machinery.
    public internal(set) var manualSortCountMismatchLogCalls = 0
    public internal(set) var manualSortMissingLinkLogCalls = 0

    /// Measured -[MOCollection manuallySortCollection:]
    /// (0x124868): the manual-sort assert (MOCollection.m:1454),
    /// then the input count must equal [[self imageLinks]
    /// allImageLinks] count - a mismatch only LOGS and returns;
    /// per input image [self linkForImage:] must answer (a miss
    /// only logs and returns - the WHOLE sort aborts before the
    /// undo prepare); the link's
    /// [[self imageLinks] indexOfImageLink:] ordinal picks
    /// rowIDsOfPickedImages[ordinal] as the key and the 0-BASED
    /// input offset as the value; the fresh dictionary replaces
    /// the ivar AFTER the undo prepare, then the content resort
    /// (recorded as contentResortCalls) and the property rebuild.
    public func manuallySortCollection(_ images: [BaseObject]) {
        if !isSortingManually {
            assertionFailure("Collection must be in manual sorting mode (MOCollection.m:1454)")
        }
        let accessor = imageLinks()
        guard images.count == (accessor?.allImageLinks().count ?? 0) else {
            manualSortCountMismatchLogCalls += 1
            return
        }
        let rowids = accessor?.rowIDsOfPickedImages() ?? []
        var newIndexes: [UInt64: Int] = [:]
        for (offset, image) in images.enumerated() {
            guard let link = linkForImage(image) else {
                manualSortMissingLinkLogCalls += 1
                return
            }
            let ordinal = accessor?.indexOfImageLink(link) ?? NSNotFound
            guard ordinal != NSNotFound, ordinal < rowids.count else {
                assertionFailure(
                    "the rowid subscript is out of range (objectAtIndexedSubscript:)")
                return
            }
            newIndexes[rowids[ordinal]] = offset
        }
        prepareForChangingManualSortIndexes()
        manualSortIndexesIvar = newIndexes
        contentResortCalls += 1
        updateImageInCollectionPropertiesWithManualSortIndexes()
    }

    /// Measured -[MOCollection moveImageLinksAtIndexes:beforeIndex:]
    /// (0x124bf8): the manual-sort assert (MOCollection.m:1482),
    /// the work copy of the CURRENT dictionary (the abort
    /// restores it), the undo prepare, then the three-phase
    /// reassignment over the SURVIVOR set (the full
    /// {0..<accessor count} minus the at-indexes) - the survivors
    /// below the insertion point (range {0, beforeIndex}), the
    /// moved indexes, then the survivors at or above it (range
    /// {beforeIndex, rowids count - beforeIndex} - the unsigned
    /// length wraps, so the phase visits every survivor above) -
    /// each writing ivar[rowIDsOfPickedImages[index]] = the
    /// running counter (1-BASED, incremented after use). A block
    /// that meets an index at or beyond the rowid list stops its
    /// enumeration and clears the guard flag; the method then
    /// restores the work copy and answers NO. The success path
    /// sends the content resort, rebuilds the properties and
    /// answers the flag.
    public func moveImageLinks(at indexes: IndexSet, beforeIndex: Int) -> Bool {
        if !isSortingManually {
            assertionFailure("Collection must be in manual sorting mode (MOCollection.m:1482)")
        }
        let work = manualSortIndexes()
        prepareForChangingManualSortIndexes()
        let accessor = imageLinks()
        let rowids = accessor?.rowIDsOfPickedImages() ?? []
        let survivors = IndexSet(integersIn: 0..<(accessor?.count() ?? 0))
            .subtracting(indexes)
        var counter = 1
        var ok = true
        func assign(_ index: Int) -> Bool {
            guard index < rowids.count else { return false }
            manualSortIndexesIvar?[rowids[index]] = counter
            counter += 1
            return true
        }
        for index in survivors where index < beforeIndex {
            if !assign(index) { ok = false; break }
        }
        if ok {
            for index in indexes {
                if !assign(index) { ok = false; break }
            }
        }
        if ok {
            for index in survivors where index >= beforeIndex {
                if !assign(index) { ok = false; break }
            }
        }
        if !ok {
            manualSortIndexesIvar = work
            return false
        }
        contentResortCalls += 1
        updateImageInCollectionPropertiesWithManualSortIndexes()
        return true
    }

    /// Measured -[MOCollection
    /// sortAndMoveImageLinksAtIndexes:usingDescriptors:]
    /// (0x1251c4): the manual-sort assert (MOCollection.m:1539);
    /// fewer than 2 moved indexes silently return. The moved
    /// links ([[self imageLinks] imageLinksAtIndexes:]) sort
    /// through the descriptors (sortedArrayUsingDescriptors:) -
    /// the port's ImageBase is not KVC-visible, so the sort order
    /// arrives as a comparator standing in for the descriptors.
    /// The undo prepare runs, then the three-phase reassignment -
    /// the survivors below the FIRST moved index (range {0,
    /// firstIndex}), the SORTED links (each keyed by its OWN
    /// [[link image] rowid], not the rowid list), then the
    /// survivors at or above it - each taking the running counter
    /// (1-BASED; unlike moveImageLinksAtIndexes: these blocks
    /// hold no range guard - the out-of-range subscript raises).
    /// Then the content resort and the property rebuild.
    public func sortAndMoveImageLinks(
        at indexes: IndexSet, using comparator: (BaseObject, BaseObject) -> Bool
    ) {
        if !isSortingManually {
            assertionFailure("Collection must be in manual sorting mode (MOCollection.m:1539)")
        }
        guard indexes.count >= 2, let firstIndex = indexes.first else { return }
        let accessor = imageLinks()
        let moved = accessor?.imageLinks(at: indexes) ?? []
        let sortedMoved = moved.sorted(by: comparator)
        prepareForChangingManualSortIndexes()
        let rowids = accessor?.rowIDsOfPickedImages() ?? []
        let survivors = IndexSet(integersIn: 0..<(accessor?.count() ?? 0))
            .subtracting(indexes)
        var counter = 1
        for index in survivors where index < firstIndex {
            guard index < rowids.count else {
                assertionFailure(
                    "the rowid subscript is out of range (objectAtIndexedSubscript:)")
                return
            }
            manualSortIndexesIvar?[rowids[index]] = counter
            counter += 1
        }
        for link in sortedMoved {
            let rowid =
                (link as? CollectionContentItemBuilding)?.itemImage?.rowid ?? 0
            manualSortIndexesIvar?[rowid] = counter
            counter += 1
        }
        for index in survivors where index >= firstIndex {
            guard index < rowids.count else {
                assertionFailure(
                    "the rowid subscript is out of range (objectAtIndexedSubscript:)")
                return
            }
            manualSortIndexesIvar?[rowids[index]] = counter
            counter += 1
        }
        contentResortCalls += 1
        updateImageInCollectionPropertiesWithManualSortIndexes()
    }

    /// Measured -[MOCollection checkImages] (0x11f9dc): the
    /// enumeration over [self images] sends [image
    /// scheduleStateCheck] per image (the alive filtering rides the
    /// images chain) - the state-check machinery is unported; the
    /// demand records per image.
    public internal(set) var scheduleStateCheckCalls = 0
    public func checkImages() {
        for image in images() ?? [] {
            _ = image
            scheduleStateCheckCalls += 1
        }
    }

    /// Measured -[MOCollection scheduleProxyCheckForImages]
    /// (0x11fadc): the same walk with [image scheduleProxyCheck].
    public internal(set) var scheduleProxyCheckCalls = 0
    public func scheduleProxyCheckForImages() {
        for image in images() ?? [] {
            _ = image
            scheduleProxyCheckCalls += 1
        }
    }

    /// Measured -[MOCollection isAutoSelectPaused] (0x1217a4) /
    /// setIsAutoSelectPaused: (0x1217e4): the pause BYTE (the ivar
    /// slot 0x66c094) EXPIRES - the getter compares the
    /// generation-stamp ivar (the int slot 0x66c0a0) against the
    /// class's pause-generation counter (the global 0x68e0c0 - every
    /// unpausing and every auto-select-mode change bumps it); a
    /// stale stamp clears the byte and re-stamps; the setter is the
    /// plain byte store.
    private var _isAutoSelectPaused = false
    private var _autoSelectPauseGenerationStamp = 0
    public var isAutoSelectPaused: Bool {
        get {
            if _autoSelectPauseGenerationStamp != MOCollection.autoSelectPauseGeneration {
                _autoSelectPauseGenerationStamp = MOCollection.autoSelectPauseGeneration
                _isAutoSelectPaused = false
            }
            return _isAutoSelectPaused
        }
        set { _isAutoSelectPaused = newValue }
    }

    /// The hotFolderMode global byte (0x68e0a0) + the setter's
    /// UserDefaults write ("HotFolderMode", the CFString 0x5e71a0)
    /// - the class pair 0x1217f4/0x121800. The globals are
    /// statically zero-initialized (no load-time defaults read).
    private static var _hotFolderMode = false
    public class var hotFolderMode: Bool { _hotFolderMode }
    public class func setHotFolderMode(_ value: Bool) {
        _hotFolderMode = value
        UserDefaults.standard.set(value, forKey: "HotFolderMode")
    }

    /// The autoSelectsNewCapture MODE global (the int 0x68e0a4): 0
    /// off, 1 the immediate select, 2 the deferred when-ready - the
    /// class pair 0x12194c/0x1218ec; the setter writes the
    /// UserDefaults ("autoSelectsNewCapture", 0x5e71c0) and bumps
    /// the pause generation (the 0x68e0c0 counter - the mode change
    /// expires every paused collection).
    private static var _autoSelectsNewCapture = 0
    public class var autoSelectsNewCapture: Int { _autoSelectsNewCapture }
    public class func setAutoSelectsNewCapture(_ value: Int) {
        _autoSelectsNewCapture = value
        UserDefaults.standard.set(value, forKey: "autoSelectsNewCapture")
        _autoSelectPauseGeneration += 1
    }

    /// The autoPauseNewCaptureSelection global byte (0x68e0a8) -
    /// the class family 0x1218e0/0x1218cc/0x12186c/0x12184c: the
    /// raw setter bumps the pause generation ONLY when unpausing
    /// (the tbnz at 0x121858 skips the bump for a pausing value);
    /// the public setter writes the UserDefaults
    /// ("autoPauseNewCaptureSelection", 0x5e71e0) FIRST, then the
    /// raw store; the toggle answers 1 & ~theByte (the bic at
    /// 0x1218d8) through the public setter.
    private static var _autoPauseNewCaptureSelection = false
    public class var autoPauseNewCaptureSelection: Bool {
        _autoPauseNewCaptureSelection
    }
    public class func _setAutoPauseNewCaptureSelection(_ value: Bool) {
        _autoPauseNewCaptureSelection = value
        if !value { _autoSelectPauseGeneration += 1 }
    }
    public class func setAutoPauseNewCaptureSelection(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: "autoPauseNewCaptureSelection")
        _setAutoPauseNewCaptureSelection(value)
    }
    public class func toggleAutoPauseNewCaptureSelection() {
        setAutoPauseNewCaptureSelection(!autoPauseNewCaptureSelection)
    }

    /// The pause-generation counter (the global 0x68e0c0).
    private static var _autoSelectPauseGeneration = 0
    public class var autoSelectPauseGeneration: Int { _autoSelectPauseGeneration }

    /// The capture settings are CLASS state - the pause
    /// generation survives individual fixtures and expires every
    /// stored pause; the test suites reset the cluster to keep the
    /// stored-pause laws measurable.
    public class func resetCaptureSettingsForTesting() {
        _autoSelectPauseGeneration = 0
        _hotFolderMode = false
        _autoSelectsNewCapture = 0
        _autoPauseNewCaptureSelection = false
    }

    /// Measured -[MOCollection collapseAllImages] (0x123e38): the
    /// enumeration over [self imageLinks] fetches [link image] per
    /// link and sends [SELF setImage:image collapsed:YES] (the
    /// receiver is the collection; setImage:collapsed: 0x464ea0,
    /// w3=1) - the m59 law is the real port.
    public func collapseAllImages() {
        for link in imageLinks()?.links ?? [] {
            let image = (link as? CollectionContentItemBuilding)?.itemImage as? BaseObject
            setImage(image, collapsed: true)
        }
    }

    /// Measured -[MOCollection expandAllImages] (0x123f58): the
    /// same walk with collapsed:NO (the w3=0 at 0x124000).
    public func expandAllImages() {
        for link in imageLinks()?.links ?? [] {
            let image = (link as? CollectionContentItemBuilding)?.itemImage as? BaseObject
            setImage(image, collapsed: false)
        }
    }

    /// The _linkedVariantRowIDs ivar (the accessor pair 0x12bd48 /
    /// 0x12bd58) stand-in.
    public internal(set) var linkedVariantRowIDs: [UInt64] = []

    /// Measured -[MOCollection initContent] (0x122e40): unless the
    /// collection is variant-based there is nothing to do; the
    /// linkedVariantRowIDs reset to a fresh array, then the walk
    /// over [self readPersistedVariantLinks] appends each [[link
    /// variant] rowid] (the numberWithUnsignedLongLong: wrap,
    /// re-reading [self linkedVariantRowIDs] per link) into the
    /// live array. The variant-links fetch is the unported
    /// machinery answering empty, so the walk has no work in the
    /// port.
    public func initContent() {
        guard isVariantBased else { return }
        linkedVariantRowIDs = []
        _ = readPersistedVariantLinks()
    }

    // MARK: - The lifecycle family (milestone 53: 0x1224b0,
    // 0x1236e8, 0x123818, 0x126938..0x12b8f8)

    /// Measured -[MOCollection childDidAddImageLinks:] (0x1224b0):
    /// unless the collection includes child contents the links
    /// come straight back; otherwise [[self content]
    /// addImageLinks:] runs FIRST, then [[self parent]
    /// childDidAddImageLinks:] forwards the same links up the
    /// chain. The tail returns the links.
    @discardableResult
    public func childDidAddImageLinks(_ links: [BaseObject]) -> [BaseObject] {
        if includesChildContents {
            (content as? CollectionContent)?.addImageLinks(links)
            (parent as? MOCollection)?.childDidAddImageLinks(links)
        }
        return links
    }

    /// Measured -[MOCollection childWillRemoveImageLinks:]
    /// (0x128734): the mirror - the includesChildContents gate, the
    /// parent forward FIRST, then [[self content]
    /// removeImageLinks:]; the tail returns the links.
    @discardableResult
    public func childWillRemoveImageLinks(_ links: [BaseObject]) -> [BaseObject] {
        if includesChildContents {
            (parent as? MOCollection)?.childWillRemoveImageLinks(links)
            (content as? CollectionContent)?.removeImageLinks(links)
        }
        return links
    }

    /// The _imagePropertiesCache ivar (the offset slot 0x66c0a4)
    /// stand-in - the raw storage behind the lazy getter (the
    /// m15-era updateImageInCollectionProperties law reads the
    /// dictionary through allValues).
    public internal(set) var rawImagePropertiesCache: [UInt64: BaseObject] = [:]
    public internal(set) var imagePropertiesCacheBuilt = false

    /// Measured -[MOCollection imagePropertiesCache] (0x12348c):
    /// the lazy dictionary build - a non-nil ivar answers
    /// directly; the fresh NSMutableDictionary keys each [property
    /// image]'s rowid (the numberWithUnsignedLongLong: wrap) to
    /// the property row over [self imageInCollectionProperties],
    /// then an includesChildContents collection merges every
    /// [child imagePropertiesCache] through
    /// addEntriesFromDictionary:. The property-row fetch is
    /// unported (the empty fetch builds the empty cache); the
    /// nil-vs-empty distinction rides the built flag.
    public func imagePropertiesCache() -> [UInt64: BaseObject] {
        if imagePropertiesCacheBuilt {
            return rawImagePropertiesCache
        }
        imagePropertiesCacheBuilt = true
        var cache: [UInt64: BaseObject] = [:]
        for property in imageInCollectionProperties() {
            if let image = (property as? CollectionContentItemBuilding)?.itemImage {
                cache[image.rowid] = property
            }
        }
        if includesChildContents {
            for child in children {
                for (rowid, property) in (child as? MOCollection)?.imagePropertiesCache() ?? [:] {
                    cache[rowid] = property
                }
            }
        }
        rawImagePropertiesCache = cache
        return cache
    }

    /// Measured -[MOCollection invalidateImagePropertiesCache]
    /// (0x1236e8): the _imagePropertiesCache ivar clears (the old
    /// object released - the next getter read rebuilds), then the
    /// parent fetch with the PARENT's includesChildContents gate -
    /// an aggregating parent invalidates its own cache (the
    /// recursion).
    public func invalidateImagePropertiesCache() {
        rawImagePropertiesCache = [:]
        imagePropertiesCacheBuilt = false
        if let parent = parent as? MOCollection, parent.includesChildContents {
            parent.invalidateImagePropertiesCache()
        }
    }

    /// Measured -[MOCollection insertNewImageProperties] (0x123818):
    /// [[self managedObjectContext]
    /// insertNewObjectForEntityNamed:[MOImageInCollectionProperties
    /// entityName] asTransient:[self isTransient]] (the classref
    /// 0x669bf8, 0x451560) - the entity-creation machinery is
    /// unported; the demand records and nil answers.
    public internal(set) var insertNewImagePropertiesCalls = 0
    public func insertNewImageProperties() -> BaseObject? {
        insertNewImagePropertiesCalls += 1
        return nil
    }

    /// The _lastAutoSelectedImage ivar (the offset slot 0x66c090)
    /// stand-in - the m55 auto-select-pause compare reads it (the
    /// port's stand-in carries the setter the tests ride; the
    /// binary keeps the ivar private).
    public var lastAutoSelectedImage: BaseObject?

    /// The _autoSelectImages ivar (the offset slot 0x66c098)
    /// stand-in - the auto-select image batch.
    public internal(set) var autoSelectImages: [BaseObject] = []

    /// Measured -[MOCollection stowAway] (0x126938): the [self
    /// content] touch (retained and released without use - the
    /// lazy build side effect is the observable), the walk over
    /// [[self content] imageLinks] sending [link stowAway] per
    /// link (0x46e580 - the link's own stow-away machinery,
    /// unported; the demand records), the _lastAutoSelectedImage
    /// and _autoSelectImages ivars clear, then [self
    /// invalidateImagePropertiesCache] finishes.
    public internal(set) var linkStowAwayCalls = 0
    public func stowAway() {
        _ = content
        for link in imageLinks()?.links ?? [] {
            linkStowAwayCalls += 1
        }
        lastAutoSelectedImage = nil
        autoSelectImages = []
        invalidateImagePropertiesCache()
    }

    /// Measured -[MOCollection project] (0x126a94): [super
    /// project] (the CollectionBase CD to-one column,
    /// objc_msgSendSuper2 over the classref 0x66aee8) answers when
    /// set; a nil column falls back to [[self documentContent]
    /// rootCollection]. The port's column stand-in answers nil
    /// (CollectionBase.project), so the owning document's root
    /// collection - the m25-era substitution - serves.
    public override func project() -> BaseObject? {
        if let project = super.project() {
            return project
        }
        return (owningDocument as? MOCatalog)?.documentContent.rootCollection
    }

    /// Measured -[MOCollection imagePaths] (0x126cc4): the fresh
    /// mutable set (the dyld-bound container class), the [self
    /// images] enumeration adding each [image path] (0x459f00) - a
    /// NIL path never joins; the set answers. The port's
    /// ImageBase.path is a non-optional String - the empty string
    /// stands in for the nil path.
    public func imagePaths() -> Set<String> {
        var paths: Set<String> = []
        for image in images() ?? [] {
            if let path = (image as? ImageBase)?.path, !path.isEmpty {
                paths.insert(path)
            }
        }
        return paths
    }

    /// Measured -[MOCollection directlyContainedImageLinks]
    /// (0x126fa4): the fresh mutable array; the walk over
    /// [[self content] imageLinks] allImageLinks] (the accessor's
    /// full link surface - the port's carried links stand in)
    /// keeps each link whose [link collection] IS the receiver
    /// (the pointer compare).
    public func directlyContainedImageLinks() -> [BaseObject] {
        var contained: [BaseObject] = []
        for link in imageLinks()?.links ?? [] {
            if (link as? CollectionContentItemBuilding)?.itemCollection === self {
                contained.append(link)
            }
        }
        return contained
    }

    /// Measured -[MOCollection detachChildContents] (0x12ac88):
    /// the [self children] walk recurses [child
    /// detachChildContents] first, then [[self parent]
    /// childWillRemoveImageLinks:[self
    /// directlyContainedImageLinks]] notifies the parent.
    public func detachChildContents() {
        for child in children {
            (child as? MOCollection)?.detachChildContents()
        }
        (parent as? MOCollection)?.childWillRemoveImageLinks(directlyContainedImageLinks())
    }

    /// Measured -[MOCollection attachChildContents] (0x12adc0):
    /// the mirror - the children recursion, then [[self parent]
    /// childDidAddImageLinks:[self directlyContainedImageLinks]].
    public func attachChildContents() {
        for child in children {
            (child as? MOCollection)?.attachChildContents()
        }
        (parent as? MOCollection)?.childDidAddImageLinks(directlyContainedImageLinks())
    }

    /// Measured -[MOCollection pathLocations] (0x12b6c0):
    /// [[self managedObjectContext]
    /// pathLocationsForCollectionID:self] (0x45a080) - the
    /// context's path-location machinery is unported; the demand
    /// records and the empty array answers.
    public internal(set) var pathLocationsForCollectionIDCalls = 0
    public func pathLocations() -> [BaseObject] {
        pathLocationsForCollectionIDCalls += 1
        return []
    }

    /// The _freezeCount ivar (the offset slot 0x66c0bc) stand-in -
    /// the depth counter.
    public internal(set) var freezeCount = 0

    /// Measured -[MOCollection freeze] (0x12b70c): the [self lock]
    /// bracket (0x43b98c - the unported context-lock machinery)
    /// around the _freezeCount increment; the tail returns self.
    @discardableResult
    public func freeze() -> Self {
        freezeCount += 1
        return self
    }

    /// Measured -[MOCollection unfreeze] (0x12b750): the mirror -
    /// the lock bracket around the decrement; the tail returns
    /// self.
    @discardableResult
    public func unfreeze() -> Self {
        freezeCount -= 1
        return self
    }

    /// Measured -[MOCollection isFrozen] (0x12b794): the raw
    /// _freezeCount read - the depth is non-zero while frozen.
    public var isFrozen: Bool { freezeCount != 0 }

    /// Measured -[MOCollection hasFrozenChildren] (0x12b7ac): the
    /// [self children] walk - an unloaded MOCatalogFolderCollection
    /// child (the classref 0x669ba0 compare) answers NO outright
    /// (the childrenLoaded gate); otherwise a frozen child or a
    /// child with frozen children answers YES.
    public func hasFrozenChildren() -> Bool {
        for child in children {
            if let folder = child as? MOCatalogFolderCollection, !folder.childrenLoaded {
                return false
            }
            guard let collection = child as? MOCollection else { continue }
            if collection.isFrozen { return true }
            if collection.hasFrozenChildren() { return true }
        }
        return false
    }

    /// Measured -[MOCollection makePersistable] (0x12b8f8): [super
    /// makePersistable] (the BaseObject 0x246c8 law - a transient
    /// object clears the 0x40 bit and registers with its
    /// context's inserted set) runs FIRST; a NON-transient
    /// collection is done (the isTransient sampled BEFORE the
    /// super call); the transient walk cascades [link
    /// makePersistable] over [[self imageLinks] allImageLinks]
    /// (the accessor's full link surface - the port's carried
    /// links stand in) then [property makePersistable] over [self
    /// imageInCollectionProperties] - the link/property row
    /// machinery is unported; the demands record. The m15-era
    /// catalog-folder port carried this law with a
    /// directlyContainedImages substitution - the measured base
    /// law replaces it (the cascade rides the RELATION rows, the
    /// image rows are separate machinery).
    public internal(set) var superMakePersistableCalls = 0
    public internal(set) var linkMakePersistableCalls = 0
    public internal(set) var propertyMakePersistableCalls = 0
    public override func makePersistable() {
        let wasTransient = isTransient
        super.makePersistable()
        superMakePersistableCalls += 1
        guard wasTransient else { return }
        for link in imageLinks()?.links ?? [] {
            linkMakePersistableCalls += 1
        }
        for property in imageInCollectionProperties() {
            propertyMakePersistableCalls += 1
        }
    }

    // MARK: - The accessor tail and lifecycle basics (milestone 54:
    // 0x11e3cc..0x12bda0)

    /// Measured -[MOCollection description] (0x11e3cc): [NSString
    /// stringWithFormat:@"%@, name: \"%@\"", [self class], [self
    /// name]] (the format 0x5e7100) plus the debug-defaults
    /// extensions - the standardUserDefaults flags (HotFolderMode
    /// 0x5e71a0, autoSelectsNewCapture 0x5e71c0,
    /// autoPauseNewCaptureSelection 0x5e71e0) gate the
    /// sortOrder/selectedVariants/arrangedSelectedVariants/
    /// variantCount/resultingVariants/filteredImages diagnostics
    /// over the mainBundle localizedStringForKey: labels
    /// (0x5e7120..0x5e7260). The debug-default machinery is
    /// unported; the port renders the name format.
    public override var description: String {
        String(format: "%@, name: \"%@\"",
               String(describing: type(of: self)), name ?? "")
    }

    /// Measured -[MOCollection dealloc] (0x11e7d0): the
    /// selected-collection assert (the POAssertionHandler failure
    /// at MOCollection.m:157 when [self isSelectedCollection] - it
    /// logs and continues), [self setObserving:NO], the
    /// pendingResortTimer invalidate, the
    /// cancelPreviousPerformRequestsWithTarget: pass, the
    /// metadataStatistics removeObserver:forKeyPath: pass, then
    /// the super dealloc. The port's deinit is the ARC analog; the
    /// perform/observer machinery is unported.
    deinit {
        if isSelectedCollection {
            assertionFailure(
                "deallocating a selected collection (MOCollection.m:157, 0x11e7f0)")
        }
        setObserving(false)
        pendingResortTimer?.invalidate()
    }

    /// Measured -[MOCollection savingBlock] (0x11ed20): the
    /// main-thread assert (MOCollection.m:234) then the block
    /// capturing the selected/compare variant rowID snapshots; the
    /// block runs the SelectedVariantsDatabaseHelper DB saves
    /// (saveSelectedVariantsForCollectionRowId:/
    /// saveCompareVariantsForCollectionRowId:/
    /// deleteMissingVariantsFromSelectedVariantsInDb:/
    /// deleteMissingVariantsFromCompareVariantsInDb:) over the
    /// context's db copy. The DB machinery is unported - the
    /// snapshots read through the real ported surfaces, the demand
    /// records, nil answers.
    public internal(set) var savingBlockCalls = 0
    public func savingBlock() -> (() -> Void)? {
        savingBlockCalls += 1
        _ = selectedVariantRowIDs()
        _ = compareVariantsRowIDs()
        return nil
    }

    /// Measured -[MOCollection setParent:] (0x12ab10): the
    /// same-parent guard; when BOTH the old and the new parent are
    /// non-nil and the old parent is NOT the documentContent's
    /// rootCollection: [self detachChildContents], [newParent
    /// initializeContentIncludingParents], the super setParent:
    /// store (the selref 0x661798), [self attachChildContents];
    /// otherwise the super store alone. The tail ALWAYS runs
    /// [[self parent] resetToAutomaticSortingIfNeeded] - the
    /// parent's sort state resets after the adoption.
    public func setParent(_ newParent: CollectionBase?) {
        let oldParent = parent
        if oldParent === newParent {
            (parent as? MOCollection)?.resetToAutomaticSortingIfNeeded()
            return
        }
        let root = (owningDocument as? MOCatalog)?.documentContent.rootCollection
        if oldParent != nil, newParent != nil, oldParent !== root {
            detachChildContents()
            (newParent as? MOCollection)?.initializeContentIncludingParents()
            parent = newParent
            attachChildContents()
        } else {
            parent = newParent
        }
        (parent as? MOCollection)?.resetToAutomaticSortingIfNeeded()
    }

    /// Measured -[MOCollection isSyncing] (0x11f9d0): the constant
    /// NO.
    public var isSyncing: Bool { false }

    /// Measured -[MOCollection isHideable] (0x12aef8): the tail to
    /// [self isTransient].
    public var isHideable: Bool { isTransient }

    /// Measured -[MOCollection projectForChildrenCollections]
    /// (0x12a0f8): the tail to [self project] - the
    /// MOProjectCollection override (0x1606fc, the bare
    /// self-answer) rides the same dispatch.
    public func projectForChildrenCollections() -> BaseObject? {
        project()
    }

    /// The _isCapturing ivar (the offset slot 0x66c0b8) stand-in.
    private var rawIsCapturing = false

    /// Measured -[MOCollection isCapturing] (0x12b664) /
    /// setIsCapturing: (0x12b674): the raw byte pair with the
    /// "isCapturing" KVO bracket (the CFString 0x5e7640) around
    /// the store.
    public var isCapturing: Bool {
        get { rawIsCapturing }
        set {
            willChangeValue(forKey: "isCapturing")
            rawIsCapturing = newValue
            didChangeValue(forKey: "isCapturing")
        }
    }

    /// Measured -[MOCollection cloudID] (0x12bacc): [NSString
    /// stringWithFormat:@"%@%llu%f"] (the format 0x5e7660) over
    /// [[self document] uuid], [self rowid], [[self dateCreated]
    /// timeIntervalSince1970].
    public func cloudID() -> String {
        let documentUuid =
            (owningDocument as? MOCatalog)?.documentContent.documentUUID ?? ""
        return String(
            format: "%@%llu%f",
            documentUuid,
            UInt64(bitPattern: databaseRowID ?? 0),
            dateCreated?.timeIntervalSince1970 ?? 0)
    }

    /// The _collectionAnalyticsReporter ivar (the offset slot
    /// 0x66c0a8) stand-in.
    public internal(set) var collectionAnalyticsReporterObject: BaseObject?

    /// Measured -[MOCollection collectionAnalyticsReporter]
    /// (0x1287bc): the lazy build - a non-nil ivar answers; nil
    /// builds through [[self document]
    /// analyticsReporterWithDocument:] (0x43f9a0, the reporter
    /// class 0x672bc0 unported) into the ivar cache. The demand
    /// records; the nil build never caches.
    public internal(set) var analyticsReporterBuildCalls = 0
    public func collectionAnalyticsReporter() -> BaseObject? {
        if let reporter = collectionAnalyticsReporterObject {
            return reporter
        }
        analyticsReporterBuildCalls += 1
        return nil
    }

    /// The _observing ivar (the offset slot 0x66c084) stand-in.
    public internal(set) var isObserving = false

    /// Measured -[MOCollection setObserving:] (0x11f6d0): the
    /// same-value no-op guard, the byte store, then the observer
    /// machinery - YES adds [self searchManager] addObserver (the
    /// "predicate" keypath, the CFString 0x5dc060, options 3) plus
    /// the sharedWorkspace notificationCenter and the
    /// UserDefaults observers; NO runs the remove passes. The
    /// observer machinery is unported; the demand records.
    public internal(set) var observingRegistrationCalls = 0
    public func setObserving(_ observing: Bool) {
        if isObserving == observing { return }
        isObserving = observing
        observingRegistrationCalls += 1
    }

    /// The _delegate ivar (the offset slot 0x66c0c0) stand-in - a
    /// weak reference (the objc_loadWeak getter 0x12bb8c).
    public weak var delegate: NSObject?

    /// The _previouslySelectedCount ivar (the offset slot
    /// 0x66c0c8) stand-in.
    public var previouslySelectedCount: NSNumber?

    /// The _isImportCollection ivar (the offset slot 0x66c0cc)
    /// stand-in.
    public var isImportCollection = false

    /// The _canPublishRatingOrTagChangesToNotificationCenter ivar
    /// (the offset slot 0x66c0d0) stand-in.
    public var canPublishRatingOrTagChangesToNotificationCenter = false

    /// The _cloudStatus ivar (the offset slot 0x66c0d4) stand-in.
    public var cloudStatus: NSNumber?

    /// The _cloudSessionUuid ivar (the offset slot 0x66c0d8)
    /// stand-in.
    public var cloudSessionUuid: String?

    /// The _shouldHandlePrimaryLocked ivar (the offset slot
    /// 0x66c0dc) stand-in.
    public var shouldHandlePrimaryLocked = false

    /// The _servedByLiveForStudio ivar (the offset slot 0x66c0e0)
    /// stand-in.
    public var servedByLiveForStudio = false

    /// The _selectedVariantsChanged ivar (the offset slot 0x66c07c)
    /// stand-in.
    public internal(set) var selectedVariantsChanged = false

    /// Measured -[MOCollection lastResortTime] (0x12bd6c) /
    /// setLastResortTime: (0x12bd7c): the weak NSDate stamp pair -
    /// the m15-era catalog-folder placement moved to the base (the
    /// Date value stands in for the weak NSDate).
    public var lastResortTime: Date?

    /// Measured -[MOCollection pendingResortTimer] (0x12bd90) /
    /// setPendingResortTimer: (0x12bda0): the resort debounce
    /// timer - the m15-era catalog-folder placement moved to the
    /// base.
    public var pendingResortTimer: Timer?

    // MARK: - The primary-variant setter family (milestone 55:
    // 0x11fbdc..0x121960)

    /// Measured -[MOCollection setPrimaryWithRowID:] (0x11fbdc):
    /// the [self resultingVariants] touch, then the walk over
    /// [[self resultingVariants] allVariants] finding the variant
    /// whose [variant rowid] equals the argument - the match hands
    /// to setPrimaryVariant:; no match does nothing.
    public func setPrimaryWithRowID(_ rowID: UInt64) {
        guard let variants = resultingVariants() else { return }
        for variant in variants.allVariants() {
            if (variant as? CollectionContentItemBuilding)?.rowid == rowID {
                setPrimaryVariant(variant as? BaseObject)
                return
            }
        }
    }

    /// The _primaryPath ivar (the offset slot 0x66c088) stand-in.
    public private(set) var primaryPath: String?

    /// Measured -[MOCollection setPrimaryPath:] (0x11fd14): the
    /// pointer-equality no-op guard, then the [arg copy] store
    /// (the old released - the value-type String substitution
    /// documents the copy).
    public func setPrimaryPath(_ path: String?) {
        if primaryPath == path { return }
        primaryPath = path
    }

    /// Measured -[MOCollection hasRelativePathStyle] (0x121958):
    /// the constant NO.
    public var hasRelativePathStyle: Bool { false }

    /// Measured -[MOCollection _releasePrimaryPath] (0x121960):
    /// the _primaryPath ivar clears (the old released).
    public func _releasePrimaryPath() {
        primaryPath = nil
    }

    /// Measured -[MOCollection _setPrimaryVariant:] (0x11fd64): the
    /// pointer-equality no-op guard; [[self
    /// collectionAnalyticsReporter]
    /// reportAnalyticsOnPrimaryVariantWillChange:[self
    /// primaryVariant]] (0x45e5a0); the undo registration -
    /// [[self undoManager] prepareWithInvocationTarget:self] with
    /// setValueWithUndoKey:andRegisterUndoForKey:
    /// @"primaryVariant" (the CFString 0x5da800)
    /// onObjectWithUndoKey: plus the action-name lookup (the
    /// global dictionary 0x68e098) through [undoManager
    /// setActionName:]; the super setPrimaryVariant: store (the
    /// selref 0x661920 - the CollectionBase law); [[self
    /// collectionAnalyticsReporter]
    /// reportAnalyticsOnPrimaryVariantDidChange:[self
    /// primaryVariant]]. The analytics/undo machinery is
    /// unported - the demands record; the super store is REAL.
    public internal(set) var primaryVariantUndoCalls = 0
    public internal(set) var primaryVariantAnalyticsWillChangeCalls = 0
    public internal(set) var primaryVariantAnalyticsDidChangeCalls = 0
    public func _setPrimaryVariant(_ variant: BaseObject?) {
        if primaryVariant === variant { return }
        _ = collectionAnalyticsReporter()
        primaryVariantAnalyticsWillChangeCalls += 1
        primaryVariantUndoCalls += 1
        super.setPrimaryVariant(variant)
        _ = collectionAnalyticsReporter()
        primaryVariantAnalyticsDidChangeCalls += 1
    }

    /// Measured -[MOCollection setPrimaryVariant:] (0x11ff78): the
    /// contains gate - a non-nil variant NOT in [self
    /// resultingVariants] raises "Attempt to set the primary
    /// variant to a variant (%@) which is not in the collection
    /// (%@)" (the CFString 0x5e7340); [self resort] (0x125780 -
    /// the base resort law, the m15-era catalog-folder placement
    /// still its port home; the call demand records here); the OLD
    /// primary's image saves its settings ([[old primary] image]
    /// saveSettingsIfNeeded, 0x45fbe0 - a failure logs
    /// "MOImage::saveSettingsIfNeeded failed." through the shared
    /// logger); a NIL argument deselects everything ([[self
    /// resultingVariants] deselectAll]) and ends with the
    /// auto-select pause cleared; otherwise the will-change
    /// notification (ICPackageManagerPrimaryVariantWillChange-
    /// Notification, the CFString 0x5dffe0) posts with the variant,
    /// the selected/unselected dance - an ALREADY-selected variant
    /// takes [self _setPrimaryVariant:] while an unselected one
    /// first becomes the whole selection ([[self
    /// resultingVariants] setSelectedVariants:[NSArray
    /// arrayWithObjects:count:1]]), then the did-change
    /// notification (ICPackageManagerPrimaryVariantDidChange-
    /// Notification, 0x5e0000) posts; the post-check asserts "The
    /// primary variant should always be selected"
    /// (MOCollection.m:526, 0x5e7380); the auto-select-pause
    /// maintenance - the global settings byte at 0x68e0a8 gates
    /// the region, a non-nil variant whose image differs from the
    /// _lastAutoSelectedImage pauses the auto-select, the nil path
    /// clears it; a selected collection finishes with the new
    /// variant's image scheduleStateCheck + scheduleProxyCheck
    /// (0x4602a0/0x460200 - the m52 demands).
    public internal(set) var primaryVariantResortCalls = 0
    public internal(set) var saveSettingsIfNeededCalls = 0
    public internal(set) var primaryVariantWillChangeNotificationCalls = 0
    public internal(set) var primaryVariantDidChangeNotificationCalls = 0
    override public func setPrimaryVariant(_ variant: BaseObject?) {
        if let variant = variant {
            guard let variants = resultingVariants() as? CollectionContentVariantsWithSelection,
                variants.containsVariant(variant)
            else {
                assertionFailure(
                    "the primary variant must be contained (0x11ffd4, the raise 0x5e7340)")
                return
            }
        }
        primaryVariantResortCalls += 1
        if let oldPrimary = primaryVariant,
           let oldImage = (oldPrimary as? CollectionContentItemBuilding)?.itemImage
        {
            saveSettingsIfNeededCalls += 1
        }
        guard let variant = variant,
              let variants = resultingVariants() as? CollectionContentVariantsWithSelection
        else {
            (resultingVariants() as? CollectionContentVariantsWithSelection)?.deselectAll()
            isAutoSelectPaused = false
            return
        }
        NotificationCenter.default.post(
            name: Notification.Name.ICPackageManagerPrimaryVariantWillChange,
            object: variant)
        primaryVariantWillChangeNotificationCalls += 1
        if variants.isVariantSelected(variant) {
            _setPrimaryVariant(variant)
        } else {
            variants.setSelectedVariants([variant])
        }
        NotificationCenter.default.post(
            name: Notification.Name.ICPackageManagerPrimaryVariantDidChange,
            object: variant)
        primaryVariantDidChangeNotificationCalls += 1
        if !variants.isVariantSelected(variant) {
            assertionFailure(
                "the primary variant should always be selected (MOCollection.m:526, 0x5e7380)")
        }
        if let image = (variant as? CollectionContentItemBuilding)?.itemImage,
           let lastAutoSelected = lastAutoSelectedImage
        {
            isAutoSelectPaused = image !== lastAutoSelected
        } else {
            isAutoSelectPaused = false
        }
        if isSelectedCollection {
            if (variant as? CollectionContentItemBuilding)?.itemImage != nil {
                scheduleStateCheckCalls += 1
                scheduleProxyCheckCalls += 1
            }
        }
    }

    /// Measured -[MOCollection
    /// indexOfNewPrimaryVariantAfterShift:by:withCurrentIndex:]
    /// (0x12037c): fewer than TWO selected variants answers the
    /// raw index math - currentIndex + the signed by (the sign
    /// flips on the forward flag), bounds-checked against
    /// [[self resultingVariants] count] (NSNotFound outside);
    /// two or more ride the CIRCULAR WALK - the probe starts at
    /// currentIndex + the signed delta and steps by the delta
    /// while the NEXT probe stays inside [firstIndex, lastIndex]
    /// of the selected indexes, the first SELECTED index answers;
    /// a walk off either end wraps - FORWARD wraps to firstIndex,
    /// BACKWARD to lastIndex.
    public func indexOfNewPrimaryVariant(
        afterShift forward: Bool, by: Int, withCurrentIndex currentIndex: Int
    ) -> Int {
        guard let variants = resultingVariants() as? CollectionContentVariantsWithSelection
        else { return NSNotFound }
        let delta = forward ? by : -by
        if variants.countOfSelectedVariants() < 2 {
            let newIndex = currentIndex + delta
            if newIndex < 0 || newIndex >= variants.count() { return NSNotFound }
            return newIndex
        }
        let selected = variants.selectedIndexes
        guard let first = selected.first, let last = selected.last else { return NSNotFound }
        func wrap() -> Int { return forward ? first : last }
        var probe = currentIndex + delta
        var next = probe + delta
        if probe < first || probe > last { return wrap() }
        while true {
            if variants.isVariantAtIndexSelected(probe) { return probe }
            if first > next { return wrap() }
            probe += delta
            next += delta
            if probe > last { return wrap() }
        }
    }

    /// Measured -[MOCollection
    /// shiftPrimaryVariantForward:by:changeIt:alterSelection:
    /// selectLastIfNeeded:] (0x120538): a ZERO by answers the
    /// current primary; a missing primary answers nil; the
    /// primary's indexOfVariant: - NSNotFound logs "!!!  The
    /// primary variant should be in the resulting variants"
    /// (0x5e73a0) and answers nil; an UNSELECTED primary logs
    /// "!!!! The primary variant should always be selected"
    /// (0x5e73c0) and continues; the index math rides
    /// indexOfNewPrimaryVariantAfterShift:by:withCurrentIndex:;
    /// NSNotFound with MORE than one selected answers nil, with
    /// selectLastIfNeeded and at most one selected the FAR END
    /// in the shift direction answers (forward the LAST index,
    /// backward index 0); changeIt NO answers variantAtIndex:
    /// untouched; changeIt YES takes the measured
    /// setPrimaryVariant: law, then - an UNSELECTED new index, OR
    /// alterSelection - deselects the OLD primary's index; the
    /// answer is the fresh primary.
    public internal(set) var shiftPrimaryNotInResultingLogCalls = 0
    public internal(set) var shiftPrimaryUnselectedLogCalls = 0
    @discardableResult
    public func shiftPrimaryVariantForward(
        _ forward: Bool, by: Int, changeIt: Bool, alterSelection: Bool,
        selectLastIfNeeded: Bool
    ) -> BaseObject? {
        guard by != 0 else { return primaryVariant }
        guard let primary = primaryVariant else { return nil }
        guard let variants = resultingVariants() as? CollectionContentVariantsWithSelection
        else { return nil }
        let currentIndex = variants.indexOfVariant(primary)
        guard currentIndex != NSNotFound else {
            shiftPrimaryNotInResultingLogCalls += 1
            return nil
        }
        if !variants.isVariantAtIndexSelected(currentIndex) {
            shiftPrimaryUnselectedLogCalls += 1
        }
        var newIndex = indexOfNewPrimaryVariant(
            afterShift: forward, by: by, withCurrentIndex: currentIndex)
        if newIndex == NSNotFound {
            guard selectLastIfNeeded, variants.countOfSelectedVariants() <= 1 else {
                return nil
            }
            newIndex = forward ? variants.count() - 1 : 0
        }
        guard changeIt else {
            return variants.variant(at: newIndex)
        }
        let wasSelected = variants.isVariantAtIndexSelected(newIndex)
        setPrimaryVariant(variants.variant(at: newIndex))
        if !wasSelected || alterSelection {
            variants.deselectVariant(at: currentIndex)
        }
        return primaryVariant
    }

    /// Measured -[MOCollection
    /// shiftPrimaryVariantForward:by:changeIt:alterSelection:]
    /// (0x1207a4): the four-argument tail - selectLastIfNeeded NO.
    @discardableResult
    public func shiftPrimaryVariantForward(
        _ forward: Bool, by: Int, changeIt: Bool, alterSelection: Bool
    ) -> BaseObject? {
        shiftPrimaryVariantForward(
            forward, by: by, changeIt: changeIt, alterSelection: alterSelection,
            selectLastIfNeeded: false)
    }

    /// Measured -[MOCollection
    /// nextPrimaryVariantExcludingIndexes:
    /// isNextPrimaryVariantSelected:] (0x1207ac): the
    /// out-parameter starts YES; an EMPTY excluding set - or one
    /// NOT containing the primary's indexOfVariant: - answers
    /// the current primary; the candidates start as the selected
    /// indexes minus the excluding set; an EMPTY candidate set
    /// falls back to the full [0, count) range minus the
    /// excluding set with the out-parameter NO; the walk prefers
    /// the SAME IMAGE - the first candidate index AFTER the
    /// primary's answers when its image equals [[self
    /// primaryVariant] image], else the first BEFORE checks the
    /// same way (a match answers, no forward answers the
    /// backward one UNCHECKED, a non-matching pair answers the
    /// FORWARD one, none answers nil).
    @discardableResult
    public func nextPrimaryVariant(
        excludingIndexes: IndexSet, isNextPrimaryVariantSelected: inout Bool
    ) -> BaseObject? {
        isNextPrimaryVariantSelected = true
        guard !excludingIndexes.isEmpty else { return primaryVariant }
        guard let variants = resultingVariants() as? CollectionContentVariantsWithSelection
        else { return primaryVariant }
        let primary = primaryVariant
        let primaryIndex = variants.indexOfVariant(primary)
        guard primaryIndex != NSNotFound, excludingIndexes.contains(primaryIndex) else {
            return primaryVariant
        }
        var candidates = variants.selectedIndexes
        candidates.subtract(excludingIndexes)
        if candidates.isEmpty {
            isNextPrimaryVariantSelected = false
            candidates = IndexSet(integersIn: 0..<variants.count())
            candidates.subtract(excludingIndexes)
        }
        let primaryImage = (primary as? CollectionContentItemBuilding)?.itemImage
        if let forwardIndex = candidates.integerGreaterThan(primaryIndex) {
            let forwardVariant = variants.variant(at: forwardIndex)
            let forwardImage = (forwardVariant as? CollectionContentItemBuilding)?.itemImage
            if forwardImage === primaryImage { return forwardVariant }
            if let backwardIndex = candidates.integerLessThan(primaryIndex) {
                let backwardVariant = variants.variant(at: backwardIndex)
                let backwardImage =
                    (backwardVariant as? CollectionContentItemBuilding)?.itemImage
                if backwardImage === primaryImage { return backwardVariant }
            }
            return forwardVariant
        }
        guard let backwardIndex = candidates.integerLessThan(primaryIndex) else {
            return nil
        }
        return variants.variant(at: backwardIndex)
    }

    /// Measured -[MOCollection
    /// changeSelectionToNextSuitableVariants:] (0x120ab4): the
    /// argument SET from the array (NSMutableSet setWithArray:,
    /// the Foundation bind 0x6699e0), the selected set the same
    /// way; a DISJOINT pair returns before any work; the
    /// survivors - [selectedVariants po_filter:] with the
    /// not-contains block (0x120de0, the captured argument set)
    /// - the po_filter category is unported, the demand records
    /// with the filter computed inline; an EQUAL pair builds the
    /// excluding set from the ready-made selectedIndexes, else
    /// the argument variants' indexOfVariant: walk (NSNotFound
    /// skips); the next primary rides
    /// nextPrimaryVariantExcludingIndexes: (the out-parameter
    /// NULL); NON-EMPTY survivors take
    /// setSelectedVariants:withPrimaryVariant:, an EMPTY set with
    /// a found next takes setSelectedVariants: with the
    /// single-object array, without one the same call with the
    /// EMPTY array (the Foundation bind 0x5b6ec8).
    public internal(set) var poFilterCalls = 0
    public func changeSelectionToNextSuitableVariants(_ variants: [Any]) {
        guard let selected = selectedVariants() else { return }
        let argumentIds = Set(
            variants.compactMap { ($0 as? BaseObject).map(ObjectIdentifier.init) })
        let selectedIds = Set(
            selected.compactMap { ($0 as? BaseObject).map(ObjectIdentifier.init) })
        guard !selectedIds.isDisjoint(with: argumentIds) else { return }
        poFilterCalls += 1
        let survivors = selected.filter {
            ($0 as? BaseObject).map(ObjectIdentifier.init).map { !argumentIds.contains($0) }
                ?? true
        }
        guard let variantsAccessor =
            resultingVariants() as? CollectionContentVariantsWithSelection
        else { return }
        let excluding: IndexSet
        if argumentIds == selectedIds {
            excluding = variantsAccessor.selectedIndexes
        } else {
            var collected = IndexSet()
            for variant in variants {
                let idx = variantsAccessor.indexOfVariant(variant as? BaseObject)
                if idx != NSNotFound { collected.insert(idx) }
            }
            excluding = collected
        }
        var nextSelected = true
        let next = nextPrimaryVariant(
            excludingIndexes: excluding, isNextPrimaryVariantSelected: &nextSelected)
        if !survivors.isEmpty {
            setSelectedVariants(survivors, withPrimaryVariant: next)
        } else if let next = next {
            setSelectedVariants([next])
        } else {
            setSelectedVariants([])
        }
    }

    /// Measured MOCollection selectedImages (0x126e8c): the chain
    /// [[self resultingVariants] selectedImages] - the m35 chain
    /// family's last unported member.
    public func selectedImages() -> [BaseObject]? {
        (resultingVariants() as? CollectionContentVariantsWithSelection)?
            .selectedImages().map { $0 }
    }

    /// The deferred auto-select array (the ivar slot 0x66c098)
    /// and the pick-UUID set (the ivar slot 0x66c09c): MODE 2 of
    /// the capture auto-select builds both as fresh mutables; the
    /// unported async completion (the block 0x1211c0) drains them.
    public var deferredAutoSelectImages: [BaseObject]?
    public var deferredAutoSelectUUIDs: Set<String> = []

    /// Measured -[MOCollection
    /// possiblyGenerateProxyAndAutoSelectImage:isNewCapture:]
    /// (0x120e00): the auto-select gate - a SELECTED collection
    /// whose resulting variants CONTAIN the image's first variant,
    /// with the auto-select NOT paused and the
    /// autoSelectsNewCapture mode NON-ZERO; a NEW capture runs
    /// the proxy-generation machinery first (the lazy static queue
    /// - the globals 0x68e0b0/0x68e0b8, the block chain
    /// 0x1210a0/0x121108/0x1211c0 over the proxy cache's
    /// checkOrCreateProxyForImage:cache: - unported, the demand
    /// records); MODE 1 performs the immediate select - the image
    /// weak-stores into the _lastAutoSelectedImage ivar (the slot
    /// 0x66c090), setPrimaryPath: takes the image's path,
    /// setPrimaryVariant: takes the image's pick (the m55 law),
    /// then [[self resultingVariants] setSelectedVariants:] takes
    /// the image's variants (the whole image becomes the
    /// selection); MODE 2 defers - the image appends to the
    /// deferred array.
    public internal(set) var proxyGenerationDemandCalls = 0
    public func possiblyGenerateProxyAndAutoSelect(
        image: BaseObject?, isNewCapture: Bool
    ) {
        let imageItem = image as? CollectionContentItemBuilding
        var shouldAutoSelect = false
        if isSelectedCollection,
           let firstVariant = imageItem?.itemVariants.first,
           let variants = resultingVariants() as? CollectionContentVariantsWithSelection,
           variants.containsVariant(firstVariant as? BaseObject),
           !isAutoSelectPaused,
           MOCollection.autoSelectsNewCapture != 0
        {
            shouldAutoSelect = true
        }
        if isNewCapture {
            proxyGenerationDemandCalls += 1
        }
        guard shouldAutoSelect else { return }
        switch MOCollection.autoSelectsNewCapture {
        case 1:
            lastAutoSelectedImage = image
            setPrimaryPath(imageItem?.itemPath)
            setPrimaryVariant(imageItem?.itemPick as? BaseObject)
            (resultingVariants() as? CollectionContentVariantsWithSelection)?
                .setSelectedVariants(imageItem?.itemVariants ?? [])
        case 2:
            if deferredAutoSelectImages == nil {
                deferredAutoSelectImages = []
            }
            if let image = image {
                deferredAutoSelectImages?.append(image)
            }
        default:
            break
        }
    }

    /// Measured -[MOCollection
    /// beginWhenReadyCapturePresentation:waitForBitmapRendering:]
    /// (0x121400): waitForBitmapRendering NO takes the direct
    /// proceed; YES registers the completion with the document
    /// ([[self document] didReceiveCapturedImage:
    /// withCompletionBlock:] - the block 0x121514 weak-loads self,
    /// re-dispatches to the main thread off-main, then proceeds;
    /// the document render-wait machinery is unported - the
    /// demand records).
    public internal(set) var capturePresentationWaitCalls = 0
    public func beginWhenReadyCapturePresentation(
        _ image: BaseObject?, waitForBitmapRendering: Bool
    ) {
        guard waitForBitmapRendering else {
            setPrimaryVariantAndProceedWithNextWhenReadyCapture(image)
            return
        }
        capturePresentationWaitCalls += 1
    }

    /// Measured -[MOCollection
    /// setPrimaryVariantAndProceedWithNextWhenReadyCapture:]
    /// (0x1215d8): setPrimaryPath: with the image's path, then the
    /// selection pair with the image's variants and the pick (the
    /// m56 law); when the image IS the FRONT of the deferred array,
    /// it pops (removeObjectAtIndex:0) and the NEXT front's pick
    /// UUID - when the UUID set contains it, the entry removes and
    /// the next image takes
    /// beginWhenReadyCapturePresentation: with
    /// waitForBitmapRendering YES only when exactly one image is
    /// selected ([[self selectedImages] count == 1]) - the direct
    /// path recurses down the deferred queue.
    public func setPrimaryVariantAndProceedWithNextWhenReadyCapture(_ image: BaseObject?) {
        let imageItem = image as? CollectionContentItemBuilding
        setPrimaryPath(imageItem?.itemPath)
        setSelectedVariants(
            imageItem?.itemVariants ?? [],
            withPrimaryVariant: imageItem?.itemPick as? BaseObject)
        guard let image = image,
              deferredAutoSelectImages?.first === image
        else { return }
        deferredAutoSelectImages?.removeFirst()
        guard let next = deferredAutoSelectImages?.first else { return }
        let nextPick =
            (next as? CollectionContentItemBuilding)?.itemPick as? BaseObject
        guard let nextUUID = (nextPick as? CollectionContentItemBuilding)?.itemVariantUUID,
              deferredAutoSelectUUIDs.contains(nextUUID)
        else { return }
        deferredAutoSelectUUIDs.remove(nextUUID)
        beginWhenReadyCapturePresentation(
            next, waitForBitmapRendering: selectedImages()?.count == 1)
    }

    // MARK: - The add/link family (milestone 58)

    /// Measured MOCollection addVariantsFetchArray: (0x1224ac):
    /// the 4-byte trampoline - the pure tail-jump to addVariants:
    /// (the m35-era demand law).
    public func addVariantsFetchArray(_ variants: [Any]) {
        addVariants(variants)
    }

    /// Measured -[MOCollection imageLinkRowidForImage:]
    /// (0x122b2c): a NON-DETACHED smart collection delegates to its
    /// project (the runtime isKindOfClass: pair against the
    /// classref 0x669950 = MOSmartCollection +
    /// ![self isDetachedFromProject] -> [[self project]
    /// imageLinkRowidForImage:]); else the DIRECT search - the
    /// image's collectionLinks walk comparing [[link collection]
    /// rowid] == [self rowid], the match answers [link rowid];
    /// without an own link and with [self includesChildContents]
    /// the CHILDREN recurse (the first found answer wins); the
    /// NSNotFound sentinel (INT64_MAX) answers otherwise.
    public func imageLinkRowid(for image: BaseObject?) -> UInt64? {
        guard let image = image else { return nil }
        if let smart = self as? MOSmartCollection, !smart.isDetachedFromProject {
            return (project() as? MOCollection)?.imageLinkRowid(for: image)
        }
        let ownRowid = (self as? CollectionContentItemBuilding)?.rowid
        for link in (image as? CollectionContentItemBuilding)?.itemCollectionLinks ?? [] {
            let collection = (link as? CollectionContentItemBuilding)?.itemCollection
            if (collection as? CollectionContentItemBuilding)?.rowid == ownRowid {
                return (link as? CollectionContentItemBuilding)?.rowid
            }
        }
        if includesChildContents {
            for child in children {
                if let rowid = (child as? MOCollection)?.imageLinkRowid(for: image) {
                    return rowid
                }
            }
        }
        return nil
    }

    /// Measured -[MOCollection isImageInCollection:] (0x122da0):
    /// the pure predicate - [self imageLinkRowidForImage:] !=
    /// NSNotFound.
    public func isImageInCollection(_ image: BaseObject?) -> Bool {
        imageLinkRowid(for: image) != nil
    }

    /// The unported DB-fetch demand - [[self managedObjectContext]
    /// objectForClass:withRowID:] (0x458960). The port answers the
    /// rowid-matched link from its own link surfaces (the same
    /// object the DB rowid names).
    public internal(set) var linkFetchDemandCalls = 0

    /// Measured -[MOCollection linkForImage:] (0x122dc0): the rowid
    /// search; the NSNotFound sentinel answers nil; else the
    /// context fetch - the port's stand-in walks the content's
    /// image links for the rowid match.
    public func linkForImage(_ image: BaseObject?) -> BaseObject? {
        guard let rowid = imageLinkRowid(for: image) else { return nil }
        linkFetchDemandCalls += 1
        for link in imageLinks()?.links ?? [] {
            if (link as? CollectionContentItemBuilding)?.rowid == rowid {
                return link
            }
        }
        return nil
    }

    /// Measured -[MOCollection variantLinkRowidForVariant:]
    /// (0x123198): the SAME search law over the variant's
    /// collectionLinks - the smart-collection project delegation
    /// (the classref 0x669950), the walk comparing [[link
    /// collection] rowid] == [self rowid], the children recursion
    /// under includesChildContents, the NSNotFound sentinel.
    public func variantLinkRowid(for variant: BaseObject?) -> UInt64? {
        guard let variant = variant else { return nil }
        if let smart = self as? MOSmartCollection, !smart.isDetachedFromProject {
            return (project() as? MOCollection)?.variantLinkRowid(for: variant)
        }
        let ownRowid = (self as? CollectionContentItemBuilding)?.rowid
        for link in (variant as? CollectionContentItemBuilding)?.itemCollectionLinks ?? [] {
            let collection = (link as? CollectionContentItemBuilding)?.itemCollection
            if (collection as? CollectionContentItemBuilding)?.rowid == ownRowid {
                return (link as? CollectionContentItemBuilding)?.rowid
            }
        }
        if includesChildContents {
            for child in children {
                if let rowid = (child as? MOCollection)?.variantLinkRowid(for: variant) {
                    return rowid
                }
            }
        }
        return nil
    }

    /// Measured -[MOCollection linkForVariant:] (0x12340c): the
    /// variant-side rowid search; the sentinel answers nil; else
    /// the context fetch - the port's stand-in walks the variant's
    /// own collection links for the rowid match.
    public func linkForVariant(_ variant: BaseObject?) -> BaseObject? {
        guard let variant = variant,
              let rowid = variantLinkRowid(for: variant)
        else { return nil }
        linkFetchDemandCalls += 1
        for link in (variant as? CollectionContentItemBuilding)?.itemCollectionLinks ?? [] {
            if (link as? CollectionContentItemBuilding)?.rowid == rowid {
                return link as? BaseObject
            }
        }
        return nil
    }

    /// Measured -[MOCollection createNewLinkForVariant:]
    /// (0x122fe0): a NIL variant answers nil; [self
    /// insertNewVariantLink] (the Protected DB insert - unported,
    /// the demand records) with [link setVariant:] + [link
    /// setCollection:] riding it; then the variant's rowid APPENDS
    /// to the linkedVariantRowIDs (the m52 ivar - the real
    /// observable).
    public internal(set) var insertNewVariantLinkDemandCalls = 0
    @discardableResult
    public func createNewLinkForVariant(_ variant: BaseObject?) -> BaseObject? {
        guard let variant = variant else { return nil }
        insertNewVariantLinkDemandCalls += 1
        linkedVariantRowIDs.append(
            (variant as? CollectionContentItemBuilding)?.rowid ?? 0)
        return nil
    }

    /// The unported DB-delete demand - [link
    /// prepareForDeletion] + invalidateUndoKeyBeforeDeletion +
    /// [[self managedObjectContext] deleteObject:].
    public internal(set) var deleteLinkDemandCalls = 0

    /// Measured -[MOCollection removeLinkForVariant:] (0x1230b4):
    /// linkForVariant: - a NIL link returns; else the variant's
    /// rowid REMOVES from linkedVariantRowIDs (removeObject: - all
    /// occurrences), then the DB delete demands.
    public func removeLinkForVariant(_ variant: BaseObject?) {
        guard let link = linkForVariant(variant) else { return }
        if let rowid = (variant as? CollectionContentItemBuilding)?.rowid {
            linkedVariantRowIDs.removeAll { $0 == rowid }
        }
        deleteLinkDemandCalls += 1
        _ = link
    }

    /// Measured -[MOCollection createNewImageLinkForImage:]
    /// (0x122538): a NIL image answers nil; an image ALREADY in
    /// the collection answers nil; hasRelativePathStyle sets the
    /// image location's isRelative (the location machinery
    /// unported - the demand records); [self insertNewImageLink]
    /// (the Protected DB insert - unported, the demand) with [link
    /// setImage:], the import-collection collapse dance ([self
    /// setImage:collapsed:![image skipMetadataCache]]), the
    /// link's-image assert (m:1053, the format 0x5e7400) and the
    /// transient-consistency assert (m:1054, 0x5e7420), then [link
    /// setCollection:self]. The unported insert answers nil.
    public internal(set) var insertNewImageLinkDemandCalls = 0
    public internal(set) var relativeLocationDemandCalls = 0
    @discardableResult
    public func createNewImageLinkForImage(_ image: BaseObject?) -> BaseObject? {
        guard let image = image else { return nil }
        guard !isImageInCollection(image) else { return nil }
        if hasRelativePathStyle {
            relativeLocationDemandCalls += 1
        }
        insertNewImageLinkDemandCalls += 1
        return nil
    }

    /// Measured -[MOCollection
    /// insertImageLinkDeletingExisting:] (0x122788): a NIL link
    /// returns; the link's image must exist (the assert m:1072, the
    /// format 0x5e7440); hasRelativePathStyle -> the location's
    /// isRelative (the demand); the EXISTING link = [self
    /// linkForImage:] - when found (its image must exist, the
    /// assert m:1084): the parent's childWillRemoveImageLinks:
    /// with the single-link array, [[self content]
    /// removeImageLink:] (the m40 law), the DB delete demands;
    /// then [link setCollection:self] (the link's collection
    /// store), [[self content] addImageLink:] (the m40 law), the
    /// parent's childDidAddImageLinks: (the m53 law); the
    /// primary-path tail - [[image path] isEqualToPathComponent:
    /// [self primaryPath]] -> [self setPrimaryVariant:[image
    /// pick]] (the m55 law) + the performSelector:afterDelay:1.0
    /// deferred tail (the selref 0x6553e8 - the demand records).
    public internal(set) var deferredResortDemandCalls = 0
    public func insertImageLinkDeletingExisting(_ link: BaseObject?) {
        guard let link = link else { return }
        guard let image = (link as? CollectionContentItemBuilding)?.itemImage else {
            assertionFailure(
                "the link's image must be set (MOCollection.m:1072, the format 0x5e7440)")
            return
        }
        if hasRelativePathStyle {
            relativeLocationDemandCalls += 1
        }
        if let existing = linkForImage(image as? BaseObject) {
            if (existing as? CollectionContentItemBuilding)?.itemImage == nil {
                assertionFailure(
                    "the existing link's image must be set (MOCollection.m:1084)")
            }
            _ = (parent as? MOCollection)?.childWillRemoveImageLinks([existing])
            (content as? CollectionContent)?.removeImageLink(existing)
            deleteLinkDemandCalls += 1
        }
        // [link setCollection:self] - the link's collection store
        // rides the fixture link's own surface.
        (content as? CollectionContent)?.addImageLink(link)
        _ = (parent as? MOCollection)?.childDidAddImageLinks([link])
        if let path = (image as? CollectionContentItemBuilding)?.itemPath,
           path == primaryPath
        {
            setPrimaryVariant(
                (image as? CollectionContentItemBuilding)?.itemPick as? BaseObject)
            deferredResortDemandCalls += 1
        }
    }

    // MARK: - The image-properties/collapsed cluster (milestone 59:
    // 0x123774..0x123e34)

    /// Measured -[MOCollection propertiesForImage:] (0x123774):
    /// [[self imagePropertiesCache] objectForKeyedSubscript:
    /// [NSNumber numberWithUnsignedLongLong:[image rowid]]] - the
    /// m54 lazy-cache read keyed by the image's rowid.
    public func propertiesForImage(_ image: BaseObject?) -> BaseObject? {
        guard let image = image as? CollectionContentItemBuilding else { return nil }
        return imagePropertiesCache()[image.rowid]
    }

    /// Measured -[MOCollection getOrCreatePropertiesForImage:]
    /// (0x12389c): [self propertiesForImage:] answers a non-nil
    /// row directly; the miss branches on [self isSmartAlbum] - a
    /// smart album stores insertNewImageProperties +
    /// setCollection:self, a regular collection takes [self
    /// linkForImage:] (the m58 law) and stores [link collection]
    /// (the LINK's collection, not self); the common tail stores
    /// the argument image (setImage:), writes the row into
    /// [[self imagePropertiesCache] setObject:forKeyedSubscript:]
    /// keyed by the image's rowid, then the parent gate -
    /// [[[props collection] parent] includesChildContents] answers
    /// the parent's invalidateImagePropertiesCache (the m53 law).
    public func getOrCreateProperties(for image: BaseObject?) -> BaseObject? {
        if let props = propertiesForImage(image) { return props }
        let props: BaseObject?
        if isSmartAlbum {
            props = insertNewImageProperties()
            (props as? ImagePropertiesBuilding)?.propertiesCollection = self
        } else {
            let link = linkForImage(image)
            let linkCollection =
                (link as? CollectionContentItemBuilding)?.itemCollection as? BaseObject
            props = insertNewImageProperties()
            (props as? ImagePropertiesBuilding)?.propertiesCollection = linkCollection
        }
        guard let building = props as? ImagePropertiesBuilding else {
            // The measured insertNewImageProperties answers a real
            // managed object; the port's unported entity-creation
            // demand answers nil - the tail never runs.
            return props
        }
        building.propertiesImage = image
        if let rowid = (image as? CollectionContentItemBuilding)?.rowid {
            _ = imagePropertiesCache()
            rawImagePropertiesCache[rowid] = props
        }
        let parent =
            (building.propertiesCollection as? MOCollection)?.parent as? MOCollection
        if let parent, parent.includesChildContents {
            parent.invalidateImagePropertiesCache()
        }
        return props
    }

    /// Measured -[MOCollection isImageCollapsingSupported]
    /// (0x123a90): ![self filterEffective] - the search-filter
    /// read's w0 inverted; the port's nil-predicate rendering
    /// (0x12a374) makes the filterless collection the collapsible
    /// one.
    public var isImageCollapsingSupported: Bool { filterEffective == nil }

    /// Measured -[MOCollection isImageCollapsed:] (0x123aa8):
    /// [self propertiesForImage:] - a nil row answers NO;
    /// otherwise [props collapsed].
    public func isImageCollapsed(_ image: BaseObject?) -> Bool {
        guard let props = propertiesForImage(image) else { return false }
        return (props as? ImagePropertiesBuilding)?.propertiesCollapsed ?? false
    }

    /// The undo-registration demands of setImage:collapsed: (the
    /// unported undoManager machinery - the m55-era convention:
    /// [[self undoManager] prepareWithInvocationTarget:self] +
    /// performBlock:onObjectWithUndoKey:[image undoKey]).
    public internal(set) var collapseUndoRegistrationCalls = 0
    /// The action-name selection per registration - the measured
    /// csel ([undoManager isUndoing] XOR collapsed) answers the
    /// "Collapse Stack" key (0x5e7460) or the "Expand Stack" key
    /// (0x5e7480), localized through [[NSBundle mainBundle]
    /// localizedStringForKey:value:@""(0x5d23a0) table:nil] +
    /// setActionName:; the port evaluates the XOR with the
    /// not-undoing registration state.
    public internal(set) var collapseUndoActionNames: [String] = []

    /// Measured -[MOCollection setImage:collapsed:] (0x123af4):
    /// the no-op guard ([self isImageCollapsed:] == the argument);
    /// the link fetch ([self linkForImage:]); collapsed answers
    /// getOrCreatePropertiesForImage:, the expand answers the
    /// plain propertiesForImage:; [props setCollapsed:]; the
    /// canBeDeletedBecauseValuesAreDefault cleanup branch
    /// (deleteFromManagedObjectContext + the props' collection's
    /// invalidateImagePropertiesCache); the ANCESTOR loop - the
    /// props' collection chain takes [[collection imageLinks]
    /// collapseImageLink:/expandImageLink:link] per level (the
    /// accessor-level messages; the m46 CONTENT laws are the
    /// index-level pair), the walk climbing only while [[[collection
    /// parent] includesChildContents]] answers; the undo
    /// registration (the block 0x123de4 casts the target through
    /// the protocol ref 0x669458 and re-sends setImage:collapsed:
    /// with the inverted flag) - the machinery is unported, the
    /// demands record.
    public func setImage(_ image: BaseObject?, collapsed: Bool) {
        if isImageCollapsed(image) == collapsed { return }
        let link = linkForImage(image)
        let props: BaseObject? = collapsed
            ? getOrCreateProperties(for: image)
            : propertiesForImage(image)
        let building = props as? ImagePropertiesBuilding
        building?.propertiesCollapsed = collapsed
        if let building, building.propertiesCanBeDeletedBecauseValuesAreDefault {
            let propsCollection = building.propertiesCollection
            building.propertiesDeleteFromManagedObjectContext()
            (propsCollection as? MOCollection)?.invalidateImagePropertiesCache()
        }
        var collection = building?.propertiesCollection
        while let level = collection {
            let links = (level as? MOCollection)?.imageLinks()
            if collapsed {
                links?.collapseImageLink(link)
            } else {
                links?.expandImageLink(link)
            }
            guard let parent = (level as? MOCollection)?.parent as? MOCollection,
                parent.includesChildContents
            else { break }
            collection = parent
        }
        collapseUndoRegistrationCalls += 1
        collapseUndoActionNames.append(collapsed ? "Collapse Stack" : "Expand Stack")
    }

    // MARK: - The resort family (milestone 60: the 0x125780 base
    // MOVE from the m15 folder port)

    /// The measured [[self content] resort] demand (0x125940) - the
    /// content row's resort lands as the recorded call (the m15-era
    /// rendering, moved from the folder placement).
    public internal(set) var contentResortCalls = 0

    /// Measured -[MOCollection resort] (0x125780): a collection
    /// without an owning document (or with a closed one - the
    /// [doc documentWasClosed] check, 0x448680) does nothing; with
    /// a resort already pending the timer does the work. Otherwise
    /// the last resort time gates the call: when less than 0.5s
    /// passed ([now laterDate:[lastResortTime
    /// dateByAddingTimeInterval:0.5]] differs from now), resort
    /// schedules an NSTimer 0.5s out
    /// (scheduledTimerWithTimeInterval:0.5 repeats:NO block:,
    /// stored through setPendingResortTimer:) - the block (0x1259a8)
    /// clears the pending timer and re-resorts with a weak self.
    /// The immediate path resorts the content ([[self content]
    /// resort, 0x125940 - recorded as contentResortCalls) and
    /// stamps [NSDate now] through setLastResortTime:. The m15
    /// port had placed this IMP on the catalog-folder subclass
    /// with the folder's `catalog` document gate - the measured law
    /// is the MOCollection base reading [self document] (0x448560 -
    /// the port's owningDocument), moved here.
    public func resort() {
        guard owningDocument != nil, !owningDocumentWasClosed else { return }
        let now = Date()
        if pendingResortTimer != nil { return }
        if let last = lastResortTime {
            let threshold = max(now, last.addingTimeInterval(0.5))
            if threshold != now {
                pendingResortTimer = Timer.scheduledTimer(
                    withTimeInterval: 0.5, repeats: false
                ) { [weak self] _ in
                    guard let self = self else { return }
                    self.pendingResortTimer = nil
                    self.resort()
                }
                return
            }
        }
        contentResortCalls += 1
        lastResortTime = now
    }

    // MARK: - The link/property leftovers (milestone 60:
    // 0x126ed0..0x12775c)

    /// Measured -[MOCollection invalidImageInCollectionLinks]
    /// (0x126ed0): the NSException raise (the name "EXT", the
    /// reason format "%s is invalid. Do NOT use!" - the CFString
    /// 0x5e7560 - with the selector cstring) - the abstract-method
    /// guard; the port raises the assertion.
    public func invalidImageInCollectionLinks() -> [BaseObject] {
        assertionFailure(
            "-[MOCollection invalidImageInCollectionLinks] is invalid. Do NOT use!"
        )
        return []
    }

    /// Measured -[MOCollection invalidVariantInCollectionLinks]
    /// (0x126f18): the same EXT raise for the variant side.
    public func invalidVariantInCollectionLinks() -> [BaseObject] {
        assertionFailure(
            "-[MOCollection invalidVariantInCollectionLinks] is invalid. Do NOT use!"
        )
        return []
    }

    /// Measured -[MOCollection directlyContainedVariantLinks]
    /// (0x12711c): the fresh NSMutableArray walk over [self
    /// variants] - each variant's collectionLinks, every link
    /// whose [link collection] == self (the pointer compare)
    /// appends.
    public func directlyContainedVariantLinks() -> [BaseObject] {
        var result: [BaseObject] = []
        for variant in variants() ?? [] {
            for link in (variant as? CollectionContentItemBuilding)?.itemCollectionLinks ?? [] {
                if let linkCollection = link.itemCollection,
                    (linkCollection as AnyObject) === (self as AnyObject),
                    let baseLink = link as? BaseObject
                {
                    result.append(baseLink)
                }
            }
        }
        return result
    }

    /// Measured -[MOCollection removeAllImageProperties]
    /// (0x12757c): the two-phase walk over [self
    /// imageInCollectionProperties] - the rows whose [property
    /// collection] == self collect first (the mutation-safe
    /// enumeration), then each collected row takes [property
    /// deleteFromManagedObjectContext]; the tail is [self
    /// invalidateImagePropertiesCache]. The m53-era delete cascade
    /// recorded the call as a demand - the real law replaces it.
    public internal(set) var removeAllImagePropertiesCalls = 0
    public func removeAllImageProperties() {
        removeAllImagePropertiesCalls += 1
        let ownRows = imageInCollectionProperties().filter {
            ($0 as? ImagePropertiesBuilding)?.propertiesCollection === self
        }
        for row in ownRows {
            (row as? ImagePropertiesBuilding)?.propertiesDeleteFromManagedObjectContext()
        }
        invalidateImagePropertiesCache()
    }

    // MARK: - The variant-change notification quadruplet
    // (milestone 61: 0x12883c..0x128ac8)

    /// Measured -[MOCollection variantsWillChange:valuesAtIndexes:
    /// forImage:inImageLink:] (0x12883c): the content law first -
    /// [[self content] variantsWillChange:valuesAtIndexes:
    /// forImageLink:] (the m44 transaction; the image argument
    /// DROPS at the content level) - then the parent climb: the
    /// [[self parent] includesChildContents] gate runs the
    /// FULL-form recursion on the parent (the image argument
    /// returns there).
    public func variantsWillChange(
        _ change: NSKeyValueChange, valuesAtIndexes indexes: IndexSet,
        forImage image: BaseObject?, inImageLink link: BaseObject
    ) {
        if let content = content as? CollectionContent {
            content.variantsWillChange(change, valuesAtIndexes: indexes, forImageLink: link)
        }
        if let parentCollection = parent as? MOCollection, parentCollection.includesChildContents {
            parentCollection.variantsWillChange(
                change, valuesAtIndexes: indexes, forImage: image, inImageLink: link)
        }
    }

    /// Measured -[MOCollection variantsDidChange:valuesAtIndexes:
    /// forImage:inImageLink:] (0x128938): the did twin - the
    /// content law then the gated parent recursion.
    public func variantsDidChange(
        _ change: NSKeyValueChange, valuesAtIndexes indexes: IndexSet,
        forImage image: BaseObject?, inImageLink link: BaseObject
    ) {
        if let content = content as? CollectionContent {
            content.variantsDidChange(change, valuesAtIndexes: indexes, forImageLink: link)
        }
        if let parentCollection = parent as? MOCollection, parentCollection.includesChildContents {
            parentCollection.variantsDidChange(
                change, valuesAtIndexes: indexes, forImage: image, inImageLink: link)
        }
    }

    /// Measured -[MOCollection variantsWillChangeForImage:
    /// inImageLink:] (0x128a34): the atomic swap's will half -
    /// [[self content] removeImageLink:] (the image argument is
    /// never read).
    public func variantsWillChangeForImage(_ image: BaseObject?, inImageLink link: BaseObject) {
        (content as? CollectionContent)?.removeImageLink(link)
    }

    /// Measured -[MOCollection variantsDidChangeForImage:
    /// inImageLink:] (0x128a84): the did half - [[self content]
    /// addImageLink:].
    public func variantsDidChangeForImage(_ image: BaseObject?, inImageLink link: BaseObject) {
        (content as? CollectionContent)?.addImageLink(link)
    }

    // MARK: - The variant property-change family (milestone 62:
    // 0x128ad4/0x128d10/0x12a524)

    /// Measured +[MOCollection variantPropertyChangeKeys]
    /// (0x128ad4): the dispatch_once static NSSet (the once token
    /// 0x68e0d0, the static slot 0x68e0c8) - the block (0x128b04)
    /// collects [SortIDs allSorters]' sort descriptors' keys
    /// (valueForKey:@"sortDescriptors" 0x5e75a0 then per-subarray
    /// valueForKey:@"key" 0x5e75c0) plus [FilterKeys defaultKeys]'
    /// allKeys' modelKeys (valueForKey:@"modelKey" 0x5e32c0), the
    /// immutable [[NSSet alloc] initWithSet:] copy. The SortIDs
    /// sorter registry and the FilterKeys key registry are
    /// unported - the port keeps the once-answered set injectable
    /// with the empty default.
    public static var variantPropertyChangeKeysOverride: Set<String>?
    public static var variantPropertyChangeKeys: Set<String> {
        variantPropertyChangeKeysOverride ?? []
    }

    /// The FilterKeys statistics-membership gate of
    /// _updateVariantPropertyInMetadataStatistics (0x12a524): the
    /// measured +[FilterKeys defaultKeysContainsPropertyKey:
    /// inGroup:@"kFilterKeysGroup_MetadataStatistics"] (the class
    /// 0x66fd30, the group CFString via the slot 0x5bb6d0) - the
    /// key registry is unported; the port keeps the membership test
    /// injectable with the permissive default.
    public var defaultKeysContainsPropertyKey: (String) -> Bool = { _ in true }

    /// Measured -[MOCollection
    /// _updateVariantPropertyInMetadataStatisticsForKey:oldValue:
    /// newValue:] (0x12a524): the FilterKeys gate first; the
    /// isKindOfClass:NSArray checks on the two values (the classref
    /// 0x669838) branch - the SINGLE-VALUE path (neither is an
    /// array) takes [[self metadataStatistics]
    /// decrementCountForKey:value:old] then [increment...:new]; the
    /// MULTI-VALUE path builds the two NSSets (a nil value is the
    /// empty set; a bare value wraps into the 1-element array),
    /// then the removed set (old minus new) decrements per member -
    /// with the leading [newSet count] == 0 incrementCount:nil -
    /// and the added set (new minus old) increments per member -
    /// with the leading [oldSet count] == 0 decrementCount:nil.
    public func _updateVariantPropertyInMetadataStatistics(
        forKey key: String?, oldValue: AnyObject?, newValue: AnyObject?
    ) {
        guard let key, defaultKeysContainsPropertyKey(key) else { return }
        let oldIsArray = oldValue is NSArray
        let newIsArray = newValue is NSArray
        let stats = metadataStatistics()
        if !oldIsArray && !newIsArray {
            stats.decrementCount(forKey: key, value: oldValue)
            stats.incrementCount(forKey: key, value: newValue)
            return
        }
        let oldSet = valueSet(oldValue, isArray: oldIsArray)
        let newSet = valueSet(newValue, isArray: newIsArray)
        let removed = oldSet.subtracting(newSet)
        let added = newSet.subtracting(oldSet)
        if !removed.isEmpty {
            if newSet.isEmpty {
                stats.incrementCount(forKey: key, value: nil)
            }
            for value in removed {
                stats.decrementCount(forKey: key, value: value as AnyObject?)
            }
        }
        if !added.isEmpty {
            if oldSet.isEmpty {
                stats.decrementCount(forKey: key, value: nil)
            }
            for value in added {
                stats.incrementCount(forKey: key, value: value as AnyObject?)
            }
        }
    }

    /// The nil/wrap/bare-value set construction of the multi-value
    /// path: a nil value is the empty set; an array value takes its
    /// contents; a bare value wraps into the 1-element set.
    private func valueSet(_ value: AnyObject?, isArray: Bool) -> Set<AnyHashable> {
        guard let value else { return [] }
        if isArray, let array = value as? [AnyHashable] {
            return Set(array)
        }
        if let hashable = value as? AnyHashable {
            return [hashable]
        }
        return []
    }

    /// The recorded delegate demand of the metadata-change branch
    /// (0x128e74): [[self delegate] variantMetadataDidChange:variant
    /// key:key] - the delegate machinery is unported; the demand
    /// records with the variant/key pair.
    public internal(set) var variantMetadataDidChangeCalls:
        [(variant: BaseObject?, key: String?)] = []

    /// The measured willSortingAffectedByModelKey: sorter gate
    /// (0x473840) - the sorter registry is unported; the port
    /// keeps the model-key test injectable with the inert default.
    public var willSortingAffectedByModelKey: (String) -> Bool = { _ in false }

    /// The measured selectedInDocument (0x460740) of the equal
    /// primary branch - the document-content machinery is
    /// unported; the port keeps the flag.
    public var selectedInDocument: AnyObject?

    /// The _isPrimaryLocked ivar byte (the offset slot 0x66c08c)
    /// stand-in - the equal-primary branch of the resort law sets
    /// it instead of resorting (NOT the _selectedVariantsChanged
    /// byte at 0x66c07c).
    public internal(set) var isPrimaryLocked = false

    /// Measured -[MOCollection variantPropertyChanged:forKey:
    /// oldValue:newValue:] (0x128d10): the [variant
    /// temporaryStyleIsBeingApplied] early return; the
    /// [[self class] variantPropertyChangeKeys] containsObject:
    /// gate; [self _updateVariantPropertyInMetadataStatistics...];
    /// [[self content] variantPropertyChanged:]; the
    /// canPublishRatingOrTagChangesToNotificationCenter branch -
    /// the key isEqualToString one of basic_rating (0x5bf278)/
    /// color_tag_index (0x5bf288)/exp_date (0x5bb008) sends
    /// [[self delegate] variantMetadataDidChange:variant key:]
    /// (the demand records); the willSortingAffectedByModelKey:
    /// branch - the changed [variant image] against the
    /// [[self primaryVariant] image]: DIFFERENT takes [self
    /// resort]; EQUAL takes the selectedInDocument/shouldHandle
    /// primaryLocked gate into the _isPrimaryLocked byte else
    /// [self resort]; the gated parent recursion with the FULL
    /// form.
    public func variantPropertyChanged(
        _ variant: BaseObject?, forKey key: String?, oldValue: Any?, newValue: Any?
    ) {
        if (variant as? CollectionContentItemBuilding)?.itemTemporaryStyleIsBeingApplied == true {
            return
        }
        guard let key, Self.variantPropertyChangeKeys.contains(key) else { return }
        _updateVariantPropertyInMetadataStatistics(
            forKey: key, oldValue: oldValue as AnyObject?, newValue: newValue as AnyObject?)
        if let variant, let content = content as? CollectionContent {
            content.variantPropertyChanged(variant)
        }
        if canPublishRatingOrTagChangesToNotificationCenter,
            key == "basic_rating" || key == "color_tag_index" || key == "exp_date"
        {
            variantMetadataDidChangeCalls.append((variant, key))
        }
        if willSortingAffectedByModelKey(key) {
            let changedImage =
                (variant as? CollectionContentItemBuilding)?.itemImage as? BaseObject
            let primaryImage =
                ((primaryVariant as? CollectionContentItemBuilding)?.itemImage)
                as? BaseObject
            if changedImage !== primaryImage {
                resort()
            } else if selectedInDocument != nil || shouldHandlePrimaryLocked {
                isPrimaryLocked = true
            } else {
                resort()
            }
        }
        if let parentCollection = parent as? MOCollection, parentCollection.includesChildContents {
            parentCollection.variantPropertyChanged(
                variant, forKey: key, oldValue: oldValue, newValue: newValue)
        }
    }

    // MARK: - The KVO to-one overrides (milestone 63:
    // 0x129010/0x1292e0)

    /// The _willChangeSelectedVariants ivar (the offset slot
    /// 0x66c0ac) stand-in - the re-entrancy guard of the
    /// selectedVariants will-change intercept.
    public var willChangeSelectedVariants = false

    /// The _nextPrimaryVariant ivar (the offset slot 0x66c0b0)
    /// stand-in - the deferred primary the did-change restore
    /// spends.
    public var nextPrimaryVariant: BaseObject?

    /// The recorded undo-registration demand of the
    /// selectedVariants will-change intercept (0x1290b4..0x1292d8):
    /// the [[self undoManager] isUndoing]/[isRedoing] gates, the
    /// main-thread assert (MOCollection.m:2203), the
    /// prepareWithInvocationTarget:self +
    /// setValue_arrayWithUndoKeys:[[self selectedVariants]
    /// arrayWithUndoKeysForArray:] andRegisterUndoForKey:
    /// @"selectedVariants"(0x5e7120) onObjectWithUndoKey:[self
    /// undoKey], the action-name lookup (the global dictionary
    /// 0x68e098) + setActionName: - the undo machinery is
    /// unported; the demand records. The m64 to-many removal dance
    /// (0x1297bc..0x129908, the resultingVariants branch with an
    /// UNSELECTED next-primary candidate) registers the SAME
    /// snapshot - the shared demand records both intercepts.
    public internal(set) var selectedVariantsUndoCalls = 0

    /// Measured -[MOCollection willChangeValueForKey:]
    /// (0x129010): the @"selectedVariants" intercept - the
    /// _willChangeSelectedVariants byte and a non-nil
    /// _nextPrimaryVariant return WITHOUT the super; the
    /// [undoManager isUndoing]/[isRedoing] gates return too (the
    /// port's unported undo machinery answers not-undoing, the
    /// dance records the demand); the intercept NEVER reaches the
    /// super. Any other key takes the plain super.
    override public func willChangeValue(forKey key: String) {
        guard key == "selectedVariants" else {
            super.willChangeValue(forKey: key)
            return
        }
        if willChangeSelectedVariants { return }
        if nextPrimaryVariant != nil { return }
        selectedVariantsUndoCalls += 1
    }

    /// The _project ivar stand-in - the measured _setProject: (the
    /// stub 0x43d5e0) the @"project" did-branch walks per child.
    public internal(set) var projectStore: BaseObject?
    public func _setProject(_ project: BaseObject?) {
        projectStore = project
    }

    /// Measured -[MOCollection didChangeValueForKey:]
    /// (0x1292e0): the @"selectedVariants" branch - the
    /// _willChangeSelectedVariants byte returns without the super
    /// and without the tail; the main-thread assert
    /// (MOCollection.m:2227); a non-nil _nextPrimaryVariant takes
    /// [self _setPrimaryVariant:] while the nil case asks
    /// [[self resultingVariants] isVariantSelected:[self
    /// primaryVariant]] and falls back to [variants
    /// firstSelectedVariant] when the primary is NOT selected; the
    /// tail: the _selectedVariantsChanged byte = 1 (the offset
    /// slot 0x66c07c), [self setPreviouslySelectedCount:0], the
    /// super, then the [self includesChildContents] ->
    /// makePersistable. The @"project" branch: [self
    /// projectForChildrenCollections] then [child
    /// _setProject:project] per child, then the super. Any other
    /// key takes the plain super.
    override public func didChangeValue(forKey key: String) {
        if key == "selectedVariants" {
            if willChangeSelectedVariants { return }
            if let next = nextPrimaryVariant {
                _setPrimaryVariant(next)
            } else {
                let variants =
                    resultingVariants() as? CollectionContentVariantsWithSelection
                if !(variants?.isVariantSelected(primaryVariant) ?? false) {
                    _setPrimaryVariant(variants?.firstSelectedVariant())
                }
            }
            selectedVariantsChanged = true
            previouslySelectedCount = NSNumber(value: 0)
            super.didChangeValue(forKey: key)
            if includesChildContents {
                makePersistable()
            }
            return
        }
        if key == "project" {
            let project = projectForChildrenCollections()
            for child in children {
                (child as? MOCollection)?._setProject(project)
            }
            super.didChangeValue(forKey: key)
            return
        }
        super.didChangeValue(forKey: key)
    }

    // MARK: - The KVO to-many overrides (milestone 64:
    // 0x129694/0x129ca4)

    /// The recorded setCompareVariants: demand of the
    /// unfilteredVariants will-branch (the send at 0x129a08): the
    /// pruned mutable copy - the count-changed gate passed - the
    /// collection hands the measured MOCollection
    /// setCompareVariants: (0x125e44: the main-thread assert, the
    /// @"compareVariants" KVO bracket, the context
    /// disableChangeNotifications pair around [[self
    /// resultingVariants] setCompareVariants:]); the method remains
    /// unported, the demand records the array.
    public internal(set) var setCompareVariantsDemand: [[Any]] = []

    /// The recorded per-image sends of the imageLinks will-branch
    /// (the removal loop 0x129a64..0x129b3c): each affected link's
    /// image takes stopWatchingFilesystem (0x46e560),
    /// cancelProxyCheck (0x442620) and cancelStateCheck (0x442680)
    /// - the watching machinery is unported, the demands record per
    /// enumerated link.
    public internal(set) var imageLinkStopWatchingFilesystemCalls = 0
    public internal(set) var imageLinkCancelProxyCheckCalls = 0
    public internal(set) var imageLinkCancelStateCheckCalls = 0

    /// The recorded per-image sends of the imageLinks did-branch
    /// (the insertion loop 0x129e18..0x129ef0): scheduleStateCheck
    /// (0x4602a0), scheduleProxyCheck (0x460200) and
    /// startWatchingFilesystem (0x46e2a0) per affected link's
    /// image.
    public internal(set) var imageLinkScheduleStateCheckCalls = 0
    public internal(set) var imageLinkScheduleProxyCheckCalls = 0
    public internal(set) var imageLinkStartWatchingFilesystemCalls = 0

    /// Measured -[MOCollection willChange:valuesAtIndexes:forKey:]
    /// (0x129694): the UNCONDITIONAL super FIRST (msgSendSuper2 at
    /// 0x12970c), then the four keyed branches. @\"resultingVariants\"
    /// (the selref 0x65f2a8) gates NSKeyValueChangeRemoval (the cmp
    /// #3 at 0x129744): a pending _nextPrimaryVariant raises
    /// \"Invalid use of change notifications\" (the NSException
    /// raise:format: at 0x129778, the CFString 0x5e75e0); else
    /// [self nextPrimaryVariantExcludingIndexes:isNextPrimaryVariant
    /// Selected:] (the m56 law) stores the candidate and the
    /// _willChangeSelectedVariants byte takes the INVERTED
    /// out-parameter; a SELECTED candidate exits (the tbnz at
    /// 0x1297b8), an UNSELECTED one registers the undo snapshot -
    /// the same selectedVariants dance as the m63 to-one intercept
    /// (the isUndoing/isRedoing gates, prepareWithInvocationTarget,
    /// setValue:arrayWithUndoKeys:andRegisterUndoForKey:
    /// @\"selectedVariants\" onObjectWithUndoKey:, the action-name
    /// dictionary 0x68e098) - the demand records.
    /// @\"unfilteredVariants\" (the selref 0x6639f8) gates removal:
    /// [[self metadataStatistics] invalidateStatistics], then the
    /// compare-variants prune - [[self unfilteredVariants]
    /// variantsAtIndexes:] leaves the mutable
    /// [[self compareVariants] mutableCopy] through
    /// removeObjectsInArray: and a COUNT CHANGE takes [self
    /// setCompareVariants:] (the demand records the pruned array).
    /// @\"imageLinks\" (the selref 0x65aed8): a removal on the
    /// SELECTED collection stops each affected link's image's
    /// filesystem watching and proxy/state checks (the demands
    /// record per link); every change then notifies [[self project]
    /// collection:self willChange:change imageLinksAtIndexes:]
    /// (the MOProjectCollection law 0x160700).
    /// @\"children\" (the CFString 0x5da6e0) gates removal: each
    /// child at the indexes takes [child _setProject:nil].
    override public func willChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        super.willChange(change, valuesAt: indexes, forKey: key)
        if key == "resultingVariants" {
            guard change == .removal else { return }
            if nextPrimaryVariant != nil {
                assertionFailure(
                    "Invalid use of change notifications (0x5e75e0)")
                return
            }
            var isNextSelected = false
            nextPrimaryVariant = nextPrimaryVariant(
                excludingIndexes: indexes, isNextPrimaryVariantSelected: &isNextSelected)
            willChangeSelectedVariants = !isNextSelected
            if !isNextSelected {
                selectedVariantsUndoCalls += 1
            }
            return
        }
        if key == "unfilteredVariants" {
            guard change == .removal else { return }
            metadataStatistics().invalidateStatistics()
            let removed = unfilteredVariants()?.variants(at: indexes) ?? []
            let current = compareVariants() ?? []
            let removedIds = Set(removed.map(ObjectIdentifier.init))
            let pruned = current.filter { variant in
                if let object = variant as? BaseObject {
                    return !removedIds.contains(ObjectIdentifier(object))
                }
                return true
            }
            if pruned.count != current.count {
                setCompareVariantsDemand.append(pruned)
            }
            return
        }
        if key == "imageLinks" {
            if change == .removal && isSelectedCollection {
                for link in imageLinks()?.imageLinks(at: indexes) ?? [] {
                    _ = (link as? CollectionContentItemBuilding)?.itemImage
                    imageLinkStopWatchingFilesystemCalls += 1
                    imageLinkCancelProxyCheckCalls += 1
                    imageLinkCancelStateCheckCalls += 1
                }
            }
            if let project = project() as? MOProjectCollection {
                project.collectionWillChangeImageLinks(
                    self, change: change, atIndexes: indexes)
            }
            return
        }
        if key == "children" {
            guard change == .removal else { return }
            for (position, child) in children.enumerated()
            where indexes.contains(position) {
                (child as? MOCollection)?._setProject(nil)
            }
        }
    }

    /// Measured -[MOCollection didChange:valuesAtIndexes:forKey:]
    /// (0x129ca4): the four keyed branches, then the UNCONDITIONAL
    /// super LAST (msgSendSuper2 at 0x129f24 - every path
    /// converges there). @\"resultingVariants\" (removal): the
    /// _willChangeSelectedVariants byte == 1 with a NIL
    /// _nextPrimaryVariant takes the FALLBACK (0x12a0a0) - the byte
    /// clears, then the manual to-one cycle super
    /// willChangeValueForKey:@\"selectedVariants\" (the selref
    /// 0x664498), [self _setPrimaryVariant:nil] (the raw m55 store)
    /// and super didChangeValueForKey:@\"selectedVariants\" (the
    /// selref 0x6595f0) re-enter the KVO machinery BELOW this
    /// override; every other state takes the RESTORE (0x129d5c) -
    /// the byte clears, [self setPrimaryVariant:] spends the
    /// pending _nextPrimaryVariant (the PUBLIC m55 law, 0x468920)
    /// and the slot nils. @\"unfilteredVariants\" (insertion, the
    /// cmp #2 at 0x129dac): [[self metadataStatistics]
    /// invalidateStatistics]. @\"imageLinks\": an insertion on the
    /// SELECTED collection schedules each affected link's image's
    /// state/proxy checks and starts its filesystem watching (the
    /// demands record per link); every change then notifies [[self
    /// project] collection:self didChange:change
    /// imageLinksAtIndexes:] (the MOProjectCollection law
    /// 0x160940). @\"children\" (insertion): each child at the
    /// indexes takes [child _setProject:[self
    /// projectForChildrenCollections]].
    override public func didChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        if key == "resultingVariants", change == .removal {
            if willChangeSelectedVariants && nextPrimaryVariant == nil {
                willChangeSelectedVariants = false
                super.willChangeValue(forKey: "selectedVariants")
                _setPrimaryVariant(nil)
                super.didChangeValue(forKey: "selectedVariants")
            } else {
                willChangeSelectedVariants = false
                setPrimaryVariant(nextPrimaryVariant)
                nextPrimaryVariant = nil
            }
        } else if key == "unfilteredVariants", change == .insertion {
            metadataStatistics().invalidateStatistics()
        } else if key == "imageLinks" {
            if change == .insertion && isSelectedCollection {
                for link in imageLinks()?.imageLinks(at: indexes) ?? [] {
                    _ = (link as? CollectionContentItemBuilding)?.itemImage
                    imageLinkScheduleStateCheckCalls += 1
                    imageLinkScheduleProxyCheckCalls += 1
                    imageLinkStartWatchingFilesystemCalls += 1
                }
            }
            if let project = project() as? MOProjectCollection {
                project.collectionDidChangeImageLinks(
                    self, change: change, atIndexes: indexes)
            }
        } else if key == "children", change == .insertion {
            let project = projectForChildrenCollections()
            for (position, child) in children.enumerated()
            where indexes.contains(position) {
                (child as? MOCollection)?._setProject(project)
            }
        }
        super.didChange(change, valuesAt: indexes, forKey: key)
    }

    // MARK: - The search/cloud-sync and queue family (milestone 66:
    // 0x12a3b0/0x126684/0x11e33c/0x122234)

    /// The _searchManager ivar (the offset slot 0x66c0b4) stand-in
    /// - the lazy searchManager getter's cache.
    public internal(set) var searchManagerObject: NSObject?

    /// The recorded [SearchManager newSearchManager] demand (the
    /// class 0x674bf0, the classref slot 0x66a3c0, the send
    /// 0x457ca0): the SearchManager class is unported; the
    /// injectable factory answers the manager (the default nil -
    /// the metadataStatistics getter's nil-manager convention
    /// rides the same machinery).
    public static var newSearchManagerFactory: () -> NSObject? = { nil }
    public internal(set) var newSearchManagerCalls = 0

    /// The recorded loadFromXMLStringSearchCriteria:
    /// FilterGroups:activeFilterToolFilterGroups: demand (0x455320)
    /// - the fresh manager takes [self searchCriteria] (0x4603e0)
    /// and [self filterCriteria] (0x44aa80); the criteria
    /// accessors live on the unported smart-collection family;
    /// the demand records.
    public internal(set) var loadFromXMLSearchCriteriaCalls = 0

    /// Measured -[MOCollection searchManager] (0x12a3b0): the lazy
    /// getter - a cached _searchManager answers (the cbnz at
    /// 0x12a3d4); the fresh [SearchManager newSearchManager]
    /// store (0x12a3e8) precedes the load demand; the ivar
    /// answers.
    public func searchManager() -> NSObject? {
        if let searchManagerObject = searchManagerObject {
            return searchManagerObject
        }
        newSearchManagerCalls += 1
        let manager = Self.newSearchManagerFactory()
        searchManagerObject = manager
        if manager != nil {
            loadFromXMLSearchCriteriaCalls += 1
        }
        return manager
    }

    /// Measured -[MOCollection collectionSessionFolderFlag]
    /// (0x126684): the four-bit mask over the owning project's
    /// built-ins - the law re-reads [self project] per built-in
    /// (four sends, 0x126698..0x12677c) and a match raises the
    /// bit: the captureCollection == 1, the moveToCollection == 2,
    /// the processCollection == 4, the trashCollection == 8.
    public func collectionSessionFolderFlag() -> Int {
        var flag = 0
        if (project() as? MOProjectCollection)?.captureCollection === self {
            flag |= 1
        }
        if (project() as? MOProjectCollection)?.moveToCollection === self {
            flag |= 2
        }
        if (project() as? MOProjectCollection)?.processCollection === self {
            flag |= 4
        }
        if (project() as? MOProjectCollection)?.trashCollection === self {
            flag |= 8
        }
        return flag
    }

    /// Measured +[MOCollection imageCheckQueue] (0x11e33c): the
    /// once-only lazy CLASS queue - the initialized-marker global
    /// (0x68e080) guards, the dispatch_once block
    /// (___31+[MOCollection imageCheckQueue]_block_invoke
    /// 0x11e36c) builds the NSOperationQueue (the dyld-bound
    /// classref 0x669ca8), stores it into the global 0x68e088,
    /// names it @"imageCheckQueue" (the CFString 0x5e70e0), sets
    /// the underlying queue (the global dispatch queue 0x5b67b0 -
    /// the port leaves the default underlying queue, the stand-in
    /// documented) and the max concurrent operation count 1.
    public static let imageCheckQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "imageCheckQueue"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    /// Measured -[MOCollection updateCloudSyncState:]
    /// (0x122234): the links-array walk clearing each link's
    /// image's cloud-only flag ([img setIsCloudOnly:NO],
    /// 0x465c00). The gates: [[self documentContent] documentType]
    /// != 0 returns (the session documents only, the cmp at
    /// 0x122294); a MOCloudCollection-kind receiver returns (the
    /// isKindOfClass: over the classref 0x669810 - the class is
    /// unported, no port collection passes, the gate renders
    /// vacuous); the flag - [[documentContent captureCollection]
    /// == self] or [[documentContent selectedCollection] == self]
    /// or [[documentContent processCollection] == self] or the
    /// MOAlbumCollection-kind bit (the classref 0x6698f0 - the
    /// class is unported, the bit answers false in the port); the
    /// run needs the flag OR [[documentContent
    /// arrangedSessionFolderCollections] containsObject:self] OR
    /// [[documentContent arrangedUserFavouriteCollections]
    /// containsObject:self] (the three-way gate at
    /// 0x1223ac..0x1223b4). The port renders the documentContent
    /// chain through the owning session (the SessionBase
    /// stand-ins).
    public func updateCloudSyncState(_ links: [BaseObject]) {
        guard let document = owningDocument as? SessionBase else { return }
        guard document.documentType == 0 else { return }
        var flag =
            document.captureCollection === self
            || document.selectedCollection === self
            || document.processCollection === self
        if !flag {
            let sessionFolderContains =
                document.arrangedSessionFolderCollections.contains { $0 === self }
            let userFavouriteContains =
                document.arrangedUserFavouriteCollections.contains { $0 === self }
            guard sessionFolderContains || userFavouriteContains else { return }
        }
        for link in links {
            if let image = (link as? CollectionContentItemBuilding)?.itemImage as? ImageBase {
                image.isCloudOnly = false
            }
        }
    }

    // MARK: - The KVO observer callback (milestone 67: 0x126384)

    /// The three observer-context static markers (the file-static
    /// void* globals 0x67f520/0x67f528/0x67f530 the unported
    /// registration sides pass and this callback compares).
    public static let searchCriteriaObserverContext =
        UnsafeMutableRawPointer(bitPattern: 0x67F520)!
    public static let imageCheckObserverContext =
        UnsafeMutableRawPointer(bitPattern: 0x67F528)!
    public static let statisticsObserverContext =
        UnsafeMutableRawPointer(bitPattern: 0x67F530)!

    /// The collection's aliveness stand-in (the measured [self
    /// isAlive] gate of the statistics branch, the CoreObject
    /// surface 0x451ac0).
    public var isAlive = true

    /// The recorded setSearchCriteria: demand of the
    /// search-criteria branch: the unported [[self searchManager]
    /// searchCriteriaFilterGroupsAsXMLString] (0x460420) feeds
    /// [self setSearchCriteria:] (0x469c80) - the smart-family
    /// setter is unported, the demand records.
    public internal(set) var searchCriteriaSetCalls = 0

    /// The recorded setFilterCriteria: demand: the unported
    /// [[self searchManager]
    /// activeFilterToolFilterGroupsAsXMLString] (0x43da80) feeds
    /// [self setFilterCriteria:] (0x4641c0).
    public internal(set) var filterCriteriaSetCalls = 0

    /// The recorded serializedStatistics fetch demand of the
    /// statistics branch's dispatch block (0x12660c):
    /// [[self metadataStatistics] serializedStatistics]
    /// (0x461260) is unported machinery.
    public internal(set) var serializedStatisticsFetchCalls = 0

    /// The recorded setCollectionSearchStats: demand (0x462ae0) -
    /// the statistics sink is unported.
    public internal(set) var collectionSearchStatsSetCalls = 0

    /// Measured -[MOCollection
    /// observeValueForKeyPath:ofObject:change:context:]
    /// (0x126384): the three context-keyed branches. The
    /// SEARCH-CRITERIA context (the static 0x67f520): the two
    /// criteria setter demands, then the change dictionary's
    /// NSKeyValueChangeOldKey/NewKey pair (the Foundation globals
    /// 0x5b62d0/0x5b62c0) - an EQUAL pair skips, a different pair
    /// takes the @"filter" bracket (the CFString 0x5e7520) around
    /// [self refilter] (0x45d2c0); the tail: [self
    /// includesChildContents] -> [self makePersistable]. The
    /// STATISTICS context (0x67f530): the [self isAlive] gate,
    /// then the dispatch_async block on the global queue - the
    /// queue machinery renders synchronously (the m62 convention),
    /// the block re-checks isAlive and records the
    /// serializedStatistics fetch into
    /// setCollectionSearchStats:. The IMAGE-CHECK context
    /// (0x67f528): [self checkImages] (0x442fa0). Any other
    /// context takes the plain super.
    override public func observeValue(
        forKeyPath keyPath: String?, of object: Any?,
        change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?
    ) {
        if context == Self.searchCriteriaObserverContext {
            _ = searchManager()
            _ = searchManager()
            searchCriteriaSetCalls += 1
            filterCriteriaSetCalls += 1
            let oldValue = change?[.oldKey] as? NSObject
            let newValue = change?[.newKey] as? NSObject
            // The measured [old isEqual:new] is a msgSend: a NIL
            // old receiver answers NO (the refilter runs) and a
            // nil new argument answers NO too - only a non-nil old
            // that isEqual the new skips.
            let oldIsEqual = oldValue.map { $0.isEqual(newValue) } ?? false
            if !oldIsEqual {
                willChangeValue(forKey: "filter")
                refilter()
                didChangeValue(forKey: "filter")
            }
            if includesChildContents {
                makePersistable()
            }
        } else if context == Self.statisticsObserverContext {
            guard isAlive else { return }
            serializedStatisticsFetchCalls += 1
            collectionSearchStatsSetCalls += 1
        } else if context == Self.imageCheckObserverContext {
            checkImages()
        } else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
        }
    }
}

/// The measured primary-variant notification names (the CFString
/// records 0x5dffe0/0x5e0000 the setPrimaryVariant: law posts).
public extension Notification.Name {
    /// ICPackageManagerPrimaryVariantWillChangeNotification
    /// (0x5dffe0).
    static let ICPackageManagerPrimaryVariantWillChange =
        Notification.Name("ICPackageManagerPrimaryVariantWillChangeNotification")
    /// ICPackageManagerPrimaryVariantDidChangeNotification
    /// (0x5e0000).
    static let ICPackageManagerPrimaryVariantDidChange =
        Notification.Name("ICPackageManagerPrimaryVariantDidChangeNotification")
}

/// Measured MetadataStatistics (class 0x672490, the classref slot
/// 0x66a3c8): the search-manager statistics object the collection's
/// metadataStatistics ivar caches (the lazy getter 0x12a458). The
/// full class family - the metadataQueue dispatch, the observer
/// registration, the count adjustments (setVariantCount:forKey:value:
/// 0x19a07c, adjustVariantCountBy: 0x19a2d8, incrementCountForKey
/// 0x19a55c), the serialized-cache load - is unported; the port
/// renders the three surfaces the collection rides with the demand
/// records.
public class MetadataStatistics: NSObject {
    /// Measured initWithSearchManager: (0x19970c): a NIL manager
    /// answers nil (the cbz at 0x199730); the [super init] (selref
    /// 0x65b000+0x490) else nil; then the measured storage setup -
    /// setSearchManager: (0x469cc0), the THREE fresh
    /// NSMutableDictionary (the classref 0x6697e0 - realityCounts/
    /// cachedCounts/existingFilters, 0x199768..0x1997bc), the
    /// serializedStatistics = [[NSString alloc] init] (the classref
    /// 0x6697c8 - an EMPTY string, 0x1997c8..0x1997e0), the
    /// metadataQueue = dispatch_queue_create("com.captureone.
    /// MetadataStatisticsQueue", NULL) (the cstring 0x4d4000+0xa3,
    /// 0x1997ec..0x199808), the changeObservers =
    /// [NSHashTable weakObjectsHashTable] (0x199814..0x199834) and
    /// the changeObserversLock = [[NSLock alloc] init] (the
    /// classref 0x669b90, 0x199840..0x199858). The nil-manager law
    /// is FLATTENED in the port: the search manager machinery is
    /// unported (the lazy getter's [self searchManager] 0x460440
    /// answers nil), and the demand records below keep the
    /// consumers working.
    public private(set) var searchManager: NSObject?

    /// The three counts dictionaries (the fresh NSMutableDictionary
    /// ivars; the FILTER-typed keys ride the unported Filter cluster
    /// - the m77 port).
    public internal(set) var realityCountsForFilters: [AnyHashable: Any] = [:]
    public internal(set) var cachedCountsForFilters: [AnyHashable: Any] = [:]
    public internal(set) var existingFiltersForModelKeys: [AnyHashable: Any] = [:]

    /// The serialized statistics cache (the empty [[NSString alloc]
    /// init] at construction).
    public private(set) var serializedStatistics = ""

    /// The recalculation flag (the BOOL ivar; invalidateStatistics
    /// sets it YES on the queue, the reload block clears it).
    public internal(set) var statisticsNeedRecalculation = false

    /// The measured GCD queue (the
    /// dispatch_queue_create("com.captureone.MetadataStatistics-
    /// Queue") at 0x1997ec; the port renders the queue's dispatch
    /// blocks synchronously - the single-threaded flattening).
    public let metadataQueue = DispatchQueue(
        label: "com.captureone.MetadataStatisticsQueue")

    /// The change observers (the weak NSHashTable) and the lock
    /// guarding them.
    public let changeObservers = NSHashTable<AnyObject>.weakObjects()
    public let changeObserversLock = NSLock()

    public init(searchManager: NSObject?) {
        self.searchManager = searchManager
        super.init()
    }

    /// Measured registerAsObserver: (0x1998f4):
    /// [[self changeObserversLock] lock]; [[self changeObservers]
    /// addObject:observer]; unlock.
    public func registerAsObserver(_ observer: AnyObject) {
        changeObserversLock.lock()
        changeObservers.add(observer)
        changeObserversLock.unlock()
    }

    /// Measured unregisterAsObserver: (0x19998c): the same pair with
    /// removeObject:.
    public func unregisterAsObserver(_ observer: AnyObject) {
        changeObserversLock.lock()
        changeObservers.remove(observer)
        changeObserversLock.unlock()
    }

    /// Measured clearStatistics (0x199c04): the three
    /// removeAllObjects - realityCountsForFilters,
    /// cachedCountsForFilters, existingFiltersForModelKeys - then
    /// [self _didReloadStatistics] (0x43caa0) and [self
    /// _updateSerializedStringAfterDelay] (0x43d7e0); the two tails
    /// ride the observer-notification and serialized-string
    /// machinery (the next decode; the demand records).
    public internal(set) var clearCalls = 0
    public func clearStatistics() {
        clearCalls += 1
        realityCountsForFilters.removeAll()
        cachedCountsForFilters.removeAll()
        existingFiltersForModelKeys.removeAll()
    }

    /// Measured invalidateStatistics (0x199c88): [[self
    /// metadataQueue] dispatch_async: block] - the block (0x199cfc)
    /// is ONLY [self setStatisticsNeedRecalculation:YES] (0x46ab40).
    /// The port renders the dispatch synchronously (the
    /// single-threaded flattening); the demand stays for the
    /// existing consumers.
    public internal(set) var invalidateCalls = 0
    public func invalidateStatistics() {
        invalidateCalls += 1
        statisticsNeedRecalculation = true
    }

    /// Measured reloadCountsFromPropertyCountsDictionary:
    /// (0x199a24): the metadataQueue dispatch block (0x199ad0) runs
    /// _countsForFiltersFromPropertyCountsDictionary: into
    /// realityCountsForFilters, rebuilds existingFiltersForModelKeys
    /// (the enumerateKeysAndObjectsUsingBlock: 0x199bb8),
    /// _realityCheckCache (0x199bc8), then [self
    /// setStatisticsNeedRecalculation:NO] (0x199bd4) and [self
    /// _didReloadStatistics] (0x199bdc). The counts rebuild rides
    /// the unported Filter cluster (the m77 port); the synchronous
    /// flattening resets the flag, the demand records the call.
    public internal(set) var reloadCalls = 0
    public func reloadCountsFromPropertyCountsDictionary(_ dictionary: [String: Any]) {
        reloadCalls += 1
        statisticsNeedRecalculation = false
    }

    /// Measured incrementCountForKey:value: (0x19a55c)/
    /// decrementCountForKey:value: (0x19a578): the tail-jumps to
    /// adjustVariantCountBy:+1/-1 forKey:value: (0x19a2d8 - the
    /// [self metadataQueue] dispatch_async with the adjusting
    /// block, the amount captured from the first argument); the
    /// adjusting block rides the unported Filter machinery - the
    /// demands record the amount/key/value.
    public internal(set) var adjustCountCalls:
        [(amount: Int, key: String, value: AnyObject?)] = []
    public func incrementCount(forKey key: String, value: AnyObject?) {
        adjustCountCalls.append((1, key, value))
    }

    public func decrementCount(forKey key: String, value: AnyObject?) {
        adjustCountCalls.append((-1, key, value))
    }
}

public class MOFolderCollection: MOCollection {

    /// The measured entity name (the +[MOFolderCollection
    /// entityName] msgSend 0x449260 through the classref 0x669948 -
    /// the addPathsToFavorites wrapper passes it):
    /// "FolderCollection".
    public override class var entityName: String {
        MOCollection.entityNameFetchCalls += 1
        return "FolderCollection"
    }

    public private(set) var images: [ImageBase] = []
    /// Session folder discovery creates durable image/variant rows; catalog browsing does not import.
    public var persistDiscoveredImages = false
    public var discoveredImagesAreTrashed = false
    private var observation: FolderFileSystemObservation?
    private var observedPath: String?
    
    // MARK: - File System Synchronization
    
    public func startObservingFS() {
        guard let folderPath else { return }
        let url = URL(fileURLWithPath: folderPath).standardizedFileURL
        if observedPath == url.path, observation?.isActive == true { return }
        stopObservingFS()
        let database = DataCoreManager.shared.db
        let documentURL = DataCoreManager.shared.documentURL
        let databaseGeneration = DataCoreManager.shared.databaseGeneration
        do {
            observation = try FolderFileSystemObservation(url: url) { [weak self] in
                guard let self else { return }
                guard DataCoreManager.shared.db == database,
                      DataCoreManager.shared.documentURL == documentURL,
                      DataCoreManager.shared.databaseGeneration == databaseGeneration else {
                    // A pending event from an old document must never import into its successor.
                    self.stopObservingFS()
                    return
                }
                do {
                    try self.syncWithFSContentsThrowing()
                    NotificationCenter.default.post(name: .COFolderCollectionDidSync, object: self)
                } catch {
                    NotificationCenter.default.post(name: .COFolderCollectionSyncDidFail, object: self,
                                                    userInfo: ["message": error.localizedDescription])
                }
            }
            observedPath = url.path
        } catch {
            NotificationCenter.default.post(name: .COFolderCollectionSyncDidFail, object: self,
                                            userInfo: ["message": error.localizedDescription])
        }
        // Measured FolderCollectionSync surface (AppCoreShared): the native scheduler
        // queues work through startSyncForFolderCollection:priority: (0x2fec0 - an
        // explicit priority argument; the method validates the collection is alive
        // and the folder's absolutePath exists before enqueueing), keeps a deferred
        // queue for files still being written (delayedFiles / processDelayedFiles /
        // isBeingWritten:), and gates individual paths (disableSyncForFolderPath: /
        // enableSyncForFolderPath: / isDisabledForPath:). No rename-specific selector
        // exists in the measured surface - external-rename tracking rides the
        // Main-side event flow, which is stripped - so the port's vnode rescan stays
        // the faithful measurable approximation of the scheduling surface.
    }
    
    public func stopObservingFS() {
        observation?.stop()
        observation = nil
        observedPath = nil
    }

    /// Measured MOFolderCollection FSDidChange:flags: (0x142cac): the
    /// event is dropped without a managed object context; a flags bit
    /// of 0x20 cancels any pending syncWithFSContents perform
    /// (cancelPreviousPerformRequestsWithTarget:selector:object:) and
    /// performs syncWithFSPath on the main thread
    /// (performSelectorOnMainThread:withObject:waitUntilDone:NO); the
    /// 0xA mask performs FSContentsDidChange on the main thread (the
    /// tail). The port maps the main-thread performs onto the main
    /// queue; the pending-perform cancellation keeps the measured
    /// selector pairing.
    @objc public func fsDidChange(_ flags: Int) {
        guard managedObjectContext != nil else { return }
        if flags & 0x20 != 0 {
            NSObject.cancelPreviousPerformRequests(
                withTarget: self, selector: #selector(syncWithFSContents), object: nil)
            DispatchQueue.main.async { [weak self] in
                self?.syncWithFSPath()
            }
        }
        if flags & 0xA != 0 {
            DispatchQueue.main.async { [weak self] in
                self?.fsContentsDidChange()
            }
        }
    }

    /// The stored file descriptor the measured syncWithFSPath
    /// (0x142924) resolves: the collection keeps the watched folder's
    /// fd and asks the kernel where it NOW points (fcntl F_GETPATH) -
    /// the rename-following law (the ivar offset slot 0x66c1d4).
    public var watchedFileDescriptor: Int32?
    /// The measured syncWithFSPath (performed on the main thread by
    /// FSDidChange:flags:'s 0x20 bit, selref 0x655410); the call
    /// record for the observation.
    public private(set) var syncWithFSPathCalls = 0
    /// The measured FSContentsDidChange (performed on the main thread
    /// by the 0xA mask, selref 0x656740); the call record for the
    /// observation.
    public private(set) var fsContentsDidChangeCalls = 0

    /// The measured pathIsInSystemTrash: gate (0x459fc0's method): the
    /// port approximates the system-trash test with the macOS trash
    /// locations - a path under a .Trash component is system trash.
    public func pathIsInSystemTrash(_ path: String) -> Bool {
        path.hasPrefix(NSHomeDirectory() + "/.Trash") || path.contains("/.Trash/")
    }

    /// Measured MOFolderCollection syncWithFSPath (0x142924): without a
    /// managed object context nothing runs; a 4096-byte buffer takes
    /// the stored file descriptor's CURRENT path (fcntl(fd, F_GETPATH
    /// = 50)), and - unless the path is in the system trash - the
    /// folder moves there through setFolderPath:andClearImages:NO.
    /// (The measured body calls the MOFolderCollection-level
    /// setFolderPath:andClearImages:; the port's location rebuild
    /// lives on MOCatalogFolderCollection - milestone 5's documented
    /// placement - so the move dispatches there for the catalog
    /// family and falls back to the raw path write otherwise.)
    public func syncWithFSPath() {
        syncWithFSPathCalls += 1
        guard managedObjectContext != nil, let fd = watchedFileDescriptor else { return }
        var buffer = [CChar](repeating: 0, count: 4096)
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else { return }
        let path = String(cString: buffer)
        guard !pathIsInSystemTrash(path) else { return }
        if let catalogFolder = self as? MOCatalogFolderCollection {
            catalogFolder.setFolderPath(path, andClearImages: false)
        } else {
            folderPath = path
        }
    }

    /// Measured MOFolderCollection FSFolderDidChange: (0x142d54): the
    /// note's userInfo folders list
    /// (POFolderDidChangeNotifFoldersListKey, CFString 0x5e7d40)
    /// decides - when it contains the collection's absolutePath, the
    /// contents-change reaction runs (FSContentsDidChange). (The
    /// measured absolutePath 0x142e2c and folderPath 0x142de8 BOTH
    /// derive from [[self folderLocation] fullPath]; the port's base
    /// compares against the stored folderPath - the same value by the
    /// derivation law - and the catalog family's stored absolutePath
    /// takes precedence for it.)
    public func fsFolderDidChange(_ note: Notification) {
        let paths = note.userInfo?["POFolderDidChangeNotifFoldersListKey"] as? [Any] ?? []
        let mine = (self as? MOCatalogFolderCollection)?.absolutePath ?? folderPath
        if paths.contains(where: { ($0 as? String) == mine }) {
            fsContentsDidChange()
        }
    }

    /// Measured MOFolderCollection FSContentsDidChange (0x142b2c):
    /// without a managed object context nothing runs; a running
    /// activity of type 6 ([[ActivityMonitor sharedInstance]
    /// allActivities], any [activity type] == 6) syncs IMMEDIATELY
    /// (0x142c68); otherwise any pending syncWithFSContents perform
    /// cancels and a new one goes out with a 1.0-second delay - the
    /// debounce (0x142c30-0x142c60).
    public func fsContentsDidChange() {
        fsContentsDidChangeCalls += 1
        guard managedObjectContext != nil else { return }
        if ActivityMonitor.shared.allActivities.contains(where: { $0.type == 6 }) {
            syncWithFSContents()
            return
        }
        NSObject.cancelPreviousPerformRequests(
            withTarget: self, selector: #selector(syncWithFSContents), object: nil)
        perform(#selector(syncWithFSContents), with: nil, afterDelay: 1.0)
    }
    
    /// Logic recovery: Perform a local-only scan of the folder.
    @objc public func syncWithFSContents() {
        do {
            try syncWithFSContentsThrowing()
        } catch {
            print("[System] Folder scanning error: \(error.localizedDescription)")
        }
    }

    /// Reuses existing settings and identifiers, creating the native variant graph for discoveries.
    /// The original FolderCollectionSync calls imageWithPath:... and addVariants: for session images.
    public func syncWithFSContentsThrowing() throws {
        guard let path = folderPath else { return }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let extensions = ImportSourceScanner.rawExtensions
            .union(ImportSourceScanner.jpegExtensions)
            .union(ImportSourceScanner.tiffExtensions)
            .union(ImportSourceScanner.eipExtensions)
            .union(PhotoshopImageDocument.filenameExtensions)
            .union(["iiq", "phaseone"])
        let regularFiles = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles
        ).filter {
            return try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
        let files = regularFiles.filter { file in
            let ext = file.pathExtension.lowercased()
            guard extensions.contains(ext) else { return false }
            if ext == "eip" { return EIPManager.shared.isEIP(at: file) }
            if PhotoshopImageDocument.matchesExtension(file) { return PhotoshopImageDocument.hasComposite(at: file) }
            return true
        }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var known = images
        if persistDiscoveredImages {
            guard DataCoreManager.shared.documentType == 0,
                  let databaseURL = DataCoreManager.shared.documentURL else {
                throw NSError(domain: "AppCoreShared", code: 32,
                              userInfo: [NSLocalizedDescriptionKey: "Open a session before saving discovered images."])
            }
            let reader = DataCoreManager.shared.reader()
            let existing = try DatabaseImageLoader.loadImages(
                reader: reader, databaseURL: databaseURL, context: managedObjectContext
            )
            let byPath = Dictionary(existing.map { (URL(fileURLWithPath: $0.path).standardizedFileURL.path, $0) },
                                    uniquingKeysWith: { first, _ in first })
            let rowIDs = Dictionary(uniqueKeysWithValues: try reader.fetchImageRows().compactMap { row -> (String, Int)? in
                guard let uuid = row["ZIMAGEUUID"] as? String, let id = row["Z_PK"] as? Int else { return nil }
                return (uuid, id)
            })
            let writer = DataCoreManager.shared.writer()
            try writer.requireIndependentTransaction()
            try writer.performTransaction {
                // Preserve registered originals outside the discovery filter.
                var presentUUIDs = Set(regularFiles.compactMap { byPath[$0.standardizedFileURL.path]?.imageUUID })
                for file in files {
                    let imageID: Int
                    let imageUUID: String
                    if let image = byPath[file.standardizedFileURL.path] {
                        imageUUID = image.imageUUID
                        if image.isTrashed != discoveredImagesAreTrashed {
                            try writer.updateImageLocation(
                                imageUUID: image.imageUUID, path: file.path,
                                isTrashed: discoveredImagesAreTrashed
                            )
                        }
                        guard image.variants.isEmpty, let id = rowIDs[image.imageUUID] else { continue }
                        imageID = id
                    } else {
                        imageUUID = UUID().uuidString
                        imageID = try writer.registerImportedImage(
                            uuid: imageUUID, path: file.path, fileName: file.lastPathComponent, copyIntoCatalog: false
                        )
                        if discoveredImagesAreTrashed {
                            try writer.updateImageLocation(imageUUID: imageUUID, path: file.path, isTrashed: true)
                        }
                    }
                    presentUUIDs.insert(imageUUID)
                    let xmp = XMPManager.shared
                    let metadata = xmp.readOriginalMetadata(at: file)
                    let restored = try NativeImageSettings.createVariants(
                        from: try? NativeImageSettings.read(for: file), imagePK: imageID, writer: writer, reader: reader,
                        original: file, metadata: metadata
                    )
                    try MetadataSynchronizer(database: DataCoreManager.shared.db).initializeOriginalMetadata(
                        imageUUID: imageUUID, original: metadata, originalURL: file,
                        sidecarURL: xmp.xmpURL(for: file.path), preferSidecar: xmp.prefersSidecarMetadata,
                        containedOriginalDate: xmp.containedOriginalModificationDate(at: file)
                    )
                    for variant in restored {
                        if let source = variant.source, !source.metadata.isEmpty {
                            try writer.applyVariantMetadataOverrides(variantUUID: variant.uuid, metadata: source.metadata)
                        }
                    }
                }
                try writer.synchronizePhysicalFolderContents(path: url.path, presentImageUUIDs: presentUUIDs)
            }
            known = try DatabaseImageLoader.loadImages(
                reader: reader, databaseURL: databaseURL, context: managedObjectContext
            )
        }
        let byPath = Dictionary(known.map { (URL(fileURLWithPath: $0.path).standardizedFileURL.path, $0) },
                                uniquingKeysWith: { first, _ in first })
        let scanned = files.map { file -> ImageBase in
            if let existing = byPath[file.standardizedFileURL.path] { return existing }
            let image = ImageBase(imageUUID: UUID().uuidString, path: file.path, context: managedObjectContext)
            image.isInsideCatalog = false
            image.isPacked = file.pathExtension.lowercased() == "eip"
            image.isTrashed = discoveredImagesAreTrashed
            let primary = VariantBase(variantUUID: UUID().uuidString, image: image, context: managedObjectContext)
            primary.isReadOnly = image.isTrashed || image.isViewOnlyPhotoshop
            primary.mcVariant = MCVariant(dictionary: [:])
            image.variants = [primary]
            return image
        }
        objectWillChange.send()
        images = scanned
        collectionType = 0
        isComplete = true
        memberImageUUIDs = Set(scanned.map(\.imageUUID))
        itemCount = scanned.count
    }
    
    public func updateWithFolderPath(_ path: String, clear: Bool, synchronizeFS: Bool) {
        self.folderPath = path
        if clear {
            self.images = []
        }
        if synchronizeFS {
            syncWithFSContents()
        }
        startObservingFS()
    }
}

// MARK: - The MOTempFolderCollection surface (0x168680..0x168814)

/// The measured MOTempFolderCollection (AppCoreShared class object
/// 0x672080): the entity subclass behind the catalog's managed temp
/// folder. The original's class list is exactly four methods -
/// awakeFromFetch, the willNoLongerBeSelectedCollection override,
/// the didBecomeSelectedCollection pass-through and description.
/// The port flattens the original's TempFolderCollectionBase
/// intermediate class (0x675870: init/dealloc/reset and the KVC
/// pair, 0x252ffc..0x253298 - the BaseObject-style machinery,
/// unported) so the subclass sits directly on MOFolderCollection.
public class MOTempFolderCollection: MOFolderCollection {

    /// The measured entity name ("TempFolderCollection" - the
    /// addPathsToCachedFolders wrapper passes the LITERAL, the
    /// entity the loader's type-0 rows share).
    public override class var entityName: String {
        MOCollection.entityNameFetchCalls += 1
        return "TempFolderCollection"
    }

    /// The setNeedsInitialSync: state awakeFromFetch sets (0x168694)
    /// - the folder's filesystem contents must be re-synced after a
    /// fetch from the store.
    public var needsInitialSync = false

    /// Measured MOTempFolderCollection awakeFromFetch (0x168680):
    /// setNeedsInitialSync:YES BEFORE the super call, then super
    /// awakeFromFetch (selref 0x6579b0 - the MOCollection 0x11e9c0
    /// law: children sorted by collectionIndex, a selected
    /// collection becomes it).
    public override func awakeFromFetch() {
        needsInitialSync = true
        super.awakeFromFetch()
    }

    /// Measured MOTempFolderCollection willNoLongerBeSelectedCollection
    /// (0x1686c8): the super call first (selref 0x6644a8 - the
    /// MOCollection 0x11f36c cancel-watch law), then stopObservingFS,
    /// then [[FolderCollectionSync sharedInstance]
    /// stopSyncOfFolderCollection:self] (0x46e500) - a deselected temp
    /// folder stops both its own observation and the coordinator's
    /// sync of it. The original sends both messages; the port's
    /// FolderCollectionSync.stopSyncOfFolderCollection forwards to
    /// stopObservingFS as well, so the stop runs twice - idempotent.
    public override func willNoLongerBeSelectedCollection() {
        super.willNoLongerBeSelectedCollection()
        stopObservingFS()
        FolderCollectionSync.sharedInstance.stopSyncOfFolderCollection(self)
    }

    /// Measured MOTempFolderCollection didBecomeSelectedCollection
    /// (0x168738): a pure super pass-through (the selref 0x6595d0
    /// call) - the surface exists so the subclass takes part in the
    /// selection pair.
    public override func didBecomeSelectedCollection() {
        super.didBecomeSelectedCollection()
    }

    /// The record of the reset demand: the flattened
    /// TempFolderCollectionBase reset (0x253064) walks its
    /// translated setters under the main-thread bracket, calling
    /// each with nil - the KVC translation tables are unported, so
    /// the port records the walk.
    public internal(set) var resetCalls = 0

    /// Measured TempFolderCollectionBase reset (0x253064): every
    /// translated setter answers nil. Recorded - the tables are
    /// unported.
    public func reset() {
        resetCalls += 1
    }

    /// Measured MOTempFolderCollection description (0x16876c):
    /// [NSString stringWithFormat:@"%@: %@", [super description],
    /// [self valueForKeyPath:@"folderPath"]] (format 0x5e9640, key
    /// path 0x5d3820) - the class default plus the folder's path; a
    /// nil path prints as (null) like %@ does.
    public override var description: String {
        String(format: "%@: %@", super.description, folderPath ?? "(null)")
    }
}

// MARK: - The MOSmartCollection selection surface (0x162d34)

/// The measured MOSmartCollection selection surface (AppCoreShared
/// class object 0x671f40): the smart-collection entity subclass (44
/// methods in the original; the variant-row and criteria machinery
/// is unported). The port flattens the original's SmartCollectionBase
/// intermediate class (0x6750f0: init/dealloc/reset, the KVC pair
/// and the smartCriteria/name accessors, 0x244614..0x244a38) so the
/// subclass sits directly on MOCollection, and ports the
/// willNoLongerBeSelectedCollection override's shape.
/// Measured MOAlbumCollection (the classref slot 0x6698f0 ->
/// struct 0x671608 - the session tree's album rows; the measured
/// parent AlbumCollectionBase 0x66d7b0 flattens away like
/// FolderCollectionBase did). The EXACT class the MOSession
/// childrenOfClass: gates match (the measured 0x12a8d0
/// isMemberOfClass filter).
public class MOAlbumCollection: MOCollection {}

/// Measured MOSessionFolderCollection (the classref slot 0x669960 ->
/// struct 0x672da0 - the session tree's folder rows; the measured
/// parent SessionFolderCollectionBase 0x6749c0 : MOFolderCollection
/// flattens away). The EXACT class the arranged-recursive walk
/// gates (0x14e5c/0x15044) and the sessionFolder finds match.
public class MOSessionFolderCollection: MOFolderCollection {
    /// The measured entity name (the +[MOSessionFolderCollection
    /// entityName] msgSend 0x449260 through the classref 0x669960 -
    /// the addPathsToSessionFolders wrapper passes it):
    /// "SessionFolderCollection".
    public override class var entityName: String {
        MOCollection.entityNameFetchCalls += 1
        return "SessionFolderCollection"
    }
}

public class MOSmartCollection: MOCollection {

    /// The fetched row-ID caches (ivars
    /// _fetchedSelectedVariantRowIDs/_fetchedCompareVariantRowIDs,
    /// offset slots 0x66c328/0x66c32c) - cleared when the collection
    /// stops being the selected one.
    public var fetchedSelectedVariantRowIDs: [Int64]?
    public var fetchedCompareVariantRowIDs: [Int64]?

    /// The raw snapshot storage (ivar slots 0x66c334/0x66c338) -
    /// written by the deselection snapshot demand and read through
    /// the measured getters below.
    private var rawSelectedVariantRowIDs: [Int64]?
    private var rawCompareVariantRowIDs: [Int64]?

    /// Measured -[MOSmartCollection selectedVariantRowIDs]
    /// (0x162c34): a SELECTED or DETACHED collection asks the base
    /// getter (selref 0x65f918) - the LIVE rowIDs off the content;
    /// the base answer rides the unported variant-row machinery and
    /// reports empty in the port. Otherwise the snapped snapshot,
    /// falling back to the fetched cache.
    public var selectedVariantRowIDs: [Int64]? {
        get {
            if isSelectedCollection || isDetachedFromProject { return nil }
            return rawSelectedVariantRowIDs ?? fetchedSelectedVariantRowIDs
        }
        set { rawSelectedVariantRowIDs = newValue }
    }

    /// Measured -[MOSmartCollection compareVariantsRowIDs]
    /// (0x162cb4): the selectedVariantRowIDs twin (super selref
    /// 0x658748; slots 0x66c338/0x66c32c).
    public var compareVariantsRowIDs: [Int64]? {
        get {
            if isSelectedCollection || isDetachedFromProject { return nil }
            return rawCompareVariantRowIDs ?? fetchedCompareVariantRowIDs
        }
        set { rawCompareVariantRowIDs = newValue }
    }

    // MARK: - The creation, awake and fetch family
    // (0x1625dc..0x162b70)

    /// The init filter (ivar _initFilter, offset slot 0x66c320):
    /// the predicate the collection was created with, or the
    /// cloud-sync filter setupCloudSyncAllImagesFilter installs.
    public var initFilter: NSPredicate?

    public private(set) var albumCriteria: SmartAlbumCriteria?
    private var legacyPredicate: COFilterPredicate?

    public var predicate: COFilterPredicate? {
        get { legacyPredicate }
        set {
            legacyPredicate = newValue
            albumCriteria = nil
            criteriaPredicate = nil
        }
    }

    public func loadAlbumCriteria(xml: String?) {
        smartCriteriaXML = xml
        smartCriteria = xml
        albumCriteria = CaptureOneSmartCriteriaParser.criteria(from: xml)
        legacyPredicate = albumCriteria.flatMap(CaptureOneSmartCriteriaParser.legacyPredicate(from:))
        criteriaPredicate = albumCriteria?.makePredicate()
        isComplete = albumCriteria != nil
    }

    func matches(_ variant: VariantBase, in image: ImageBase) -> Bool {
        guard albumCriteria != nil else {
            return legacyPredicate.map { CollectionGraphLoader.matches(variant, in: image, predicate: $0) } ?? false
        }
        return matches(rating: variant.rating, colorTag: variant.colorTag.rawValue, name: image.displayName, iso: image.iso)
    }

    private func matches(rating: Int, colorTag: Int, name: String, iso: Int) -> Bool {
        guard let criteriaPredicate else { return true }
        let values: [String: Any] = [
            SmartAlbumCriteria.Field.rating.rawValue: rating,
            SmartAlbumCriteria.Field.colorTag.rawValue: colorTag,
            SmartAlbumCriteria.Field.imageName.rawValue: name,
            SmartAlbumCriteria.Field.iso.rawValue: iso,
        ]
        return criteriaPredicate.evaluate(with: values)
    }

    public func fetchVariants() throws -> [String] {
        let reader = DatabaseReader(database: DataCoreManager.shared.db)
        if albumCriteria != nil {
            return try reader.fetchSmartAlbumVariantRows().compactMap { row in
                let tag = VariantBase.ColorTag(rawValue: row["ZCOLOR_TAG_INDEX"] as? Int ?? 0) ?? .none
                guard matches(rating: row["ZBASIC_RATING"] as? Int ?? 0, colorTag: tag.rawValue,
                              name: row["ZDISPLAYNAME"] as? String ?? row["ZIMAGEFILENAME"] as? String ?? "",
                              iso: row["ZISO"] as? Int ?? 0) else { return nil }
                return row["ZVARIANTUUID"] as? String
            }
        }
        guard let predicate else { return [] }
        return try reader.fetchVariants(with: predicate)
    }

    /// The document-type gate input of
    /// setupCloudSyncAllImagesFilter (0x162738): the measured body
    /// reads [[self documentContent] documentType] (the context's
    /// document-content row - DocumentContentBase.documentType
    /// 0x741b4) and installs the cloud-sync filter only when it
    /// reads 0. The port has no document-content row surface, so
    /// the type stands as this stored input with the measured
    /// default 0 (a fresh context's unset row).
    public var documentType = 0

    /// The smart search manager (ivar _smartSearchManager, offset
    /// slot 0x66c324) - the observed object whose "predicate" key
    /// path drives the collection's refetch (the observing
    /// registration rides the unported search machinery;
    /// dealloc's removal is the ported half of the pair).
    public var smartSearchManager: NSObject?

    /// Measured MOSmartCollection init (0x1625dc): the convenience
    /// creator - [NSPredicate predicateWithFormat:@"isTrashed == 0
    /// OR isTrashed == NULL"] (format 0x5e7060) then
    /// initWithPredicate:.
    public convenience init() {
        self.init(predicate: NSPredicate(
            format: "isTrashed == 0 OR isTrashed == NULL"))
    }

    /// Measured MOSmartCollection initWithPredicate: (0x162634):
    /// the nil-predicate assert (POAssertionHandler
    /// handleFailureInMethod:object:file:lineNumber:description:,
    /// MOSmartCollection.m:80, "Invalid parameter not satisfying:
    /// %s" with the cstring "predicate") is the non-optional
    /// parameter type in the port; then super init (selref
    /// 0x65b490) and _initFilter = predicate.
    public convenience init(predicate: NSPredicate) {
        self.init(uuid: UUID().uuidString, context: nil)
        initFilter = predicate
        // The measured isSmartAlbum getter (0x163f34) answers a
        // constant YES; the port sets the base flag at creation.
        isSmartAlbum = true
    }

    /// Measured MOSmartCollection setupCloudSyncAllImagesFilter
    /// (0x162738): with [[self documentContent] documentType]
    /// reading 0, replaces _initFilter with
    /// [NSPredicate predicateWithFormat:@"(isTrashed == 0 OR
    /// isTrashed == NULL) AND (isCloudOnly == 0 OR isCloudOnly ==
    /// NULL)"] (format 0x5e95a0) - the all-images filter for the
    /// cloud-sync document excludes cloud-only variants; any other
    /// document type returns without touching the filter.
    public func setupCloudSyncAllImagesFilter() {
        guard documentType == 0 else { return }
        initFilter = NSPredicate(
            format: "(isTrashed == 0 OR isTrashed == NULL) AND (isCloudOnly == 0 OR isCloudOnly == NULL)")
    }

    /// Measured MOSmartCollection isImageCollapsingSupported
    /// (0x162824): NO - a smart collection's rows never collapse
    /// (the base law 0x123a90 answers ![filterEffective]).
    public override var isImageCollapsingSupported: Bool { false }

    /// Measured MOSmartCollection isVariantBased (0x16282c):
    /// [[self project] isVariantBased] - the answer IS the project
    /// collection's. The port's project stand-in is the owning
    /// document's root collection (the MOProjectCollection root
    /// the MODocumentContent awake family creates, typed
    /// MOCatalogFolderCollection in the port) reached through the
    /// owning document's documentContent; without an owning
    /// document or root the port reports NO.
    public var projectIsVariantBased: Bool {
        (owningDocument as? MOCatalog)?.documentContent
            .rootCollection?.isVariantBased ?? false
    }

    /// The records of the fetch demands (0x162868/0x16295c): the
    /// SelectedVariantsDatabaseHelper query surface
    /// (loadSelectedVariantRowIdsForCollection:db:error: /
    /// loadCompareVariantRowIdsForCollection:db:error: over the
    /// [[self managedObjectContext] db] handle) is unported, so
    /// each fetch records its demand and reports the empty result;
    /// the error leg ([error logAtFile:MOSmartCollection.m
    /// andLine:117/131 withMessage:nil] + [[self document]
    /// closeDueToError:error]) rides the same machinery.
    public internal(set) var fetchSelectedVariantRowIdsCalls = 0
    public internal(set) var fetchCompareVariantRowIdsCalls = 0

    /// Measured MOSmartCollection fetchSelectedVariants
    /// (0x162868): [SelectedVariantsDatabaseHelper
    /// loadSelectedVariantRowIdsForCollection:[self rowid]
    /// db:[[self managedObjectContext] db] error:&error] with the
    /// error leg closing the document. The database helper is
    /// unported; the port records the demand.
    public func fetchSelectedVariants() -> [Int64]? {
        fetchSelectedVariantRowIdsCalls += 1
        return nil
    }

    /// Measured MOSmartCollection fetchCompareVariants
    /// (0x16295c): the fetchSelectedVariants twin over
    /// loadCompareVariantRowIdsForCollection:db:error: (the log
    /// line 131). Unported; the port records the demand.
    public func fetchCompareVariants() -> [Int64]? {
        fetchCompareVariantRowIdsCalls += 1
        return nil
    }

    /// Measured MOSmartCollection awakeFromFetch (0x162a50):
    /// setupCloudSyncAllImagesFilter FIRST, then the two fetched
    /// caches fill from the fetches, then super awakeFromFetch
    /// (the MOCollection 0x11e9c0 law).
    public override func awakeFromFetch() {
        setupCloudSyncAllImagesFilter()
        fetchedSelectedVariantRowIDs = fetchSelectedVariants()
        fetchedCompareVariantRowIDs = fetchCompareVariants()
        super.awakeFromFetch()
    }

    /// Measured MOSmartCollection awakeFromInsert (0x162ae4):
    /// the nil/nil tail.
    public override func awakeFromInsert() {
        awakeFromInsertWithDocumentUUID(nil, rootCollectionUUID: nil)
    }

    /// Measured MOSmartCollection
    /// awakeFromInsertWithDocumentUUID:rootCollectionUUID:
    /// (0x162af0): setupCloudSyncAllImagesFilter first, then the
    /// super call (selref 0x6579c0) with the two uuid arguments -
    /// the flattened SmartCollectionBase has no override, so the
    /// chain reaches the MOCollection 0x11e8f0 law (the default
    /// sort id and the date stamps).
    public override func awakeFromInsertWithDocumentUUID(
        _ documentUUID: String?, rootCollectionUUID: String?
    ) {
        setupCloudSyncAllImagesFilter()
        super.awakeFromInsertWithDocumentUUID(
            documentUUID, rootCollectionUUID: rootCollectionUUID)
    }

    /// The raw detached-content slot (ivar _content, offset slot
    /// 0x66c330): the object the project's
    /// detachCollectionContentForSmartCollection: hands the
    /// collection on detachFromProject. The collection is detached
    /// exactly while it holds one. The content machinery itself is
    /// unported, so the port fills the slot with a placeholder
    /// object - the detach state machine is what the measured law
    /// preserves.
    private var rawContent: NSObject?

    /// Measured -[MOSmartCollection content] (0x1639e0): a SELECTED
    /// or DETACHED collection serves its own slot, falling back to
    /// the project's content ([[self project] content] - unported,
    /// reports empty); any other collection logs the warning
    /// "!!! MOSmartCollection content !_isDeletingAndNotDetached"
    /// (CFString 0x5e95c0) and returns nil.
    public override var content: NSObject? {
        get {
            if isSelectedCollection || isDetachedFromProject {
                return rawContent
            }
            return nil
        }
        set { rawContent = newValue }
    }

    /// Measured MOSmartCollection isDetachedFromProject (0x162c1c):
    /// the _content slot is non-nil - a detached collection is one
    /// that HOLDS its detached content.
    public var isDetachedFromProject: Bool { rawContent != nil }

    /// The record of the paired row-ID snapshot demand and of
    /// [[self project] unsetSmartCollectionAsContentOwnerProxy:self]
    /// (0x471060) - the machinery behind both is unported.
    public internal(set) var snapshotVariantRowIDsCalls = 0
    public internal(set) var unsetSmartCollectionAsContentOwnerProxyCalls = 0

    /// The records of the detach demands (0x162b74): the project's
    /// detachCollectionContentForSmartCollection: (0x447980) and
    /// checkPrimaryAndCompareVariants (0x443060) - both ride the
    /// unported content machinery.
    public internal(set) var detachCollectionContentCalls = 0
    public internal(set) var checkPrimaryAndCompareVariantsCalls = 0

    /// Measured MOSmartCollection detachFromProject (0x162b74): a
    /// NO-OP when the _content slot already holds an object (an
    /// already-detached collection stays put); otherwise the project
    /// hands the collection a detached content
    /// ([[self project] detachCollectionContentForSmartCollection:
    /// self], 0x447980) which lands in the slot,
    /// checkPrimaryAndCompareVariants runs, and both fetched
    /// row-ID caches clear so the next read refetches against the
    /// detached content. The port fills the slot with a placeholder
    /// and records the demands.
    public func detachFromProject() {
        guard content == nil else { return }
        detachCollectionContentCalls += 1
        content = NSObject()
        checkPrimaryAndCompareVariantsCalls += 1
        fetchedSelectedVariantRowIDs = nil
        fetchedCompareVariantRowIDs = nil
    }

    // MARK: - The content getters and the selection restore
    // (0x162ecc, 0x1639e0..0x163f34)

    /// The records of the didBecomeSelectedCollection demands
    /// (0x162ecc): the project's
    /// setSmartCollectionAsContentOwnerProxy: (0x46a780), the
    /// content resort ([[self content] resort], 0x45ee40 - renamed
    /// from contentResortCalls when the m60 base resort law took
    /// the name) and the
    /// paired row-ID restores into resultingVariants
    /// (setSelectedVariantsWithRowIDs: 0x469fa0 /
    /// setCompareVariantsWithRowIDs: 0x462c40) - all ride the
    /// unported project/content machinery.
    public internal(set) var setSmartCollectionAsContentOwnerProxyCalls = 0
    public internal(set) var didBecomeSelectedContentResortCalls = 0
    public internal(set) var restoreVariantRowIDsCalls = 0
    public internal(set) var countOfVariantsCalls = 0

    /// Measured MOSmartCollection didBecomeSelectedCollection
    /// (0x162ecc): an ATTACHED collection re-establishes itself -
    /// the project takes it as the content-owner proxy, its content
    /// resorts, it refilters, and the selected/compare row-ID
    /// snapshots (each falling back to its fetched cache) restore
    /// into the resulting variants; when the fetched selected cache
    /// holds a value, checkPrimaryAndCompareVariants runs. A
    /// DETACHED collection skips all of it. Either way the super
    /// didBecomeSelectedCollection (selref 0x6595d0) closes.
    public override func didBecomeSelectedCollection() {
        if !isDetachedFromProject {
            setSmartCollectionAsContentOwnerProxyCalls += 1
            didBecomeSelectedContentResortCalls += 1
            refilterCalls += 1
            restoreVariantRowIDsCalls += 1
            if fetchedSelectedVariantRowIDs != nil {
                checkPrimaryAndCompareVariantsCalls += 1
            }
        }
        super.didBecomeSelectedCollection()
    }

    /// Measured MOSmartCollection countOfVariants (0x163a78): a
    /// SELECTED or DETACHED collection asks the base count (selref
    /// 0x658b68); otherwise the project's content counts the
    /// variants matching the smart unfilter
    /// (variantCountForFilter:). Both branches ride the unported
    /// content machinery - the port records the demand and reports
    /// zero.
    public override func countOfVariants() -> Int {
        countOfVariantsCalls += 1
        return 0
    }

    /// Measured MOSmartCollection variantCount (0x163a70): an EMPTY
    /// stub - the selector declares an object return and the body
    /// answers nil (x0 = 0); in the count contexts the nil reads as
    /// zero.
    public override func variantCount() -> Int { 0 }

    /// The record of the reset demand: the flattened
    /// SmartCollectionBase reset (0x24467c) walks
    /// [self.translatedSetters allValues] under the main-thread
    /// invariant bracket and calls each translated setter with nil -
    /// the KVC translation tables are unported, so the port
    /// records the walk.
    public internal(set) var resetCalls = 0

    /// Measured SmartCollectionBase reset (0x24467c): every
    /// translated setter answers nil. Recorded - the tables are
    /// unported.
    public func reset() {
        resetCalls += 1
    }

    /// Measured MOSmartCollection isSmartAlbum (0x163f34): a
    /// constant YES getter. The port cannot override the base's
    /// mutable stored flag with a read-only property (Swift forbids
    /// it), so the constant renders as the creation paths setting
    /// the base flag - every measured init lands isSmartAlbum
    /// true.
    ///
    /// Measured MOSmartCollection stowAway (0x163f30): an EMPTY
    /// stub - the override of the m53 base law.
    public override func stowAway() {}

    // MARK: - The criteria/filter family (0x162e68..0x163504)

    /// The smart criteria (the CD attribute behind the flattened
    /// SmartCollectionBase getter 0x244900/setter 0x244944): the
    /// XML string form of the search criteria filter groups.
    public var smartCriteria: String?

    /// The search manager's predicate - the contribution
    /// [[smartSearchManager predicate] adds to the smart unfilter
    /// compound. The SearchManager factory
    /// ([SearchManager newSearchManagerWithOptions:1], classref
    /// 0x66a3c0) and the criteria parsing
    /// (loadSearchCriteriaFilterGroupsFromXMLString:) are unported;
    /// the port keeps the predicate as the injectable stand-in for
    /// the parsed criteria.
    public var criteriaPredicate: NSPredicate?

    /// The observation context of the smart search manager's
    /// "predicate" key path - the binary's 0x67fc88 constant. The
    /// port keeps the measured VALUE as its token (never
    /// dereferenced); both the registration (the lazy manager
    /// getter 0x163504) and the removal (dealloc 0x1627c0) use it.
    static let smartManagerObservationContext =
        UnsafeMutableRawPointer(bitPattern: 0x67fc88)!

    /// The record of the criteria-parse demand: both
    /// setSmartCriteria: (0x1630b4) and the KVO round-trip
    /// (0x162ffc) push XML into the search manager through
    /// loadSearchCriteriaFilterGroupsFromXMLString: (0x455560).
    public internal(set) var loadSearchCriteriaCalls = 0

    /// The records of the _smartCriteriaChanged demands (0x163170):
    /// the selected-collection gate sends refilter (0x1284b8) and
    /// invalidateMetadataStatistics - both ride the unported
    /// MOCollection-level content machinery, so the port records
    /// them.
    public internal(set) var refilterCalls = 0
    public internal(set) var invalidateMetadataStatisticsCalls = 0

    /// The records of the search-manager delegation demands: the
    /// lazy manager getter (0x163504: [SearchManager
    /// newSearchManagerWithOptions:1], the criteria load, the
    /// "predicate" registration), filterGroups (0x1633fc:
    /// searchCriteriaFilterGroups), setFilterGroups: (0x163440:
    /// setSearchCriteriaFilterGroups:), filterGroupOperator
    /// (0x163490: filterOperator) and setFilterGroupOperator:
    /// (0x1634cc: setFilterOperator:). The SearchManager class is
    /// unported; the smartSearchManager slot stays the injection
    /// point for the observation surface.
    public internal(set) var filterGroupsReadCalls = 0
    public internal(set) var setFilterGroupsCalls = 0
    public internal(set) var filterGroupOperatorReadCalls = 0
    public internal(set) var setFilterGroupOperatorCalls = 0
    public internal(set) var searchCriteriaFilterGroupsAsXMLStringCalls = 0

    /// Measured MOSmartCollection setSmartCriteria: (0x1630b4): a
    /// NO-OP when the new XML equals the current smartCriteria
    /// (isEqualToString:); otherwise the search manager parses the
    /// XML, the super store (SmartCollectionBase 0x244944) keeps
    /// it, and _smartCriteriaChanged runs.
    public func setSmartCriteria(_ criteria: String?) {
        let identical = criteria != nil && criteria == smartCriteria
        guard !identical else { return }
        loadSearchCriteriaCalls += 1
        // The flattened SmartCollectionBase setter (0x244944)
        // brackets the row store with the "smartCriteria" KVO pair
        // (CFString 0x5f9000) on its own pointer-equality no-op
        // guard; the port keeps the subclass's value-equality guard
        // and adds the bracket around the store.
        willChangeValue(forKey: "smartCriteria")
        smartCriteria = criteria
        didChangeValue(forKey: "smartCriteria")
        _smartCriteriaChanged()
    }

    /// Measured SmartCollectionBase setName: (0x244a38) - the
    /// flattened base's row pass-through: a NO-OP when the new name
    /// equals the current one (the original compares the row
    /// objects' pointers; the port's value equality is the stored-
    /// property rendering); otherwise the "name" KVO bracket
    /// (CFString 0x5d1f40) around the store - the port's stored
    /// name property is the row stand-in.
    public func setName(_ newName: String?) {
        guard name != newName else { return }
        willChangeValue(forKey: "name")
        name = newName
        didChangeValue(forKey: "name")
    }

    /// Measured MOSmartCollection _smartCriteriaChanged
    /// (0x163170): only a selected collection reacts - refilter +
    /// invalidateMetadataStatistics; an unselected one does
    /// nothing.
    public func _smartCriteriaChanged() {
        guard isSelectedCollection else { return }
        refilterCalls += 1
        invalidateMetadataStatisticsCalls += 1
    }

    /// Measured MOSmartCollection unfilter (0x1631ac): the AND
    /// compound starting from _initFilter, plus the super unfilter
    /// when the collection is variant-based (the isVariantBased
    /// call dispatches to the 0x16282c project delegation), plus
    /// the search manager's predicate when non-nil. The port
    /// renders the compound nil-safely (the original's
    /// arrayWithObject: assumes _initFilter is always set).
    public override func unfilter() -> NSPredicate? {
        var subpredicates: [NSPredicate] = []
        if let initFilter {
            subpredicates.append(initFilter)
        }
        if projectIsVariantBased, let base = super.unfilter() {
            subpredicates.append(base)
        }
        if let criteriaPredicate {
            subpredicates.append(criteriaPredicate)
        }
        return subpredicates.isEmpty
            ? nil
            : NSCompoundPredicate(andPredicateWithSubpredicates: subpredicates)
    }

    /// Measured MOSmartCollection filter (0x1632e0): the super
    /// filter (the MOCollection 0x12a260 law - the base unfilter
    /// AND the search predicate); when that compound is nil the
    /// smart unfilter alone returns, otherwise the AND of the
    /// super compound and the smart unfilter.
    public override func filter() -> NSPredicate? {
        guard let base = super.filter() else { return unfilter() }
        guard let smart = unfilter() else { return base }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [base, smart])
    }

    /// Measured MOSmartCollection filterGroups (0x1633fc):
    /// [[self smartSearchManager] searchCriteriaFilterGroups] -
    /// the manager machinery is unported; the port records the
    /// read and reports empty.
    public func filterGroups() -> [Any]? {
        filterGroupsReadCalls += 1
        return nil
    }

    /// Measured MOSmartCollection setFilterGroups: (0x163440):
    /// forwards to [[self smartSearchManager]
    /// setSearchCriteriaFilterGroups:] - recorded.
    public func setFilterGroups(_ groups: [Any]?) {
        setFilterGroupsCalls += 1
    }

    /// Measured MOSmartCollection filterGroupOperator (0x163490):
    /// [[self smartSearchManager] filterOperator] - the manager
    /// machinery is unported; the port records the read and
    /// reports the empty operator.
    public func filterGroupOperator() -> NSNumber? {
        filterGroupOperatorReadCalls += 1
        return nil
    }

    /// Measured MOSmartCollection setFilterGroupOperator:
    /// (0x1634cc): forwards to [[self smartSearchManager]
    /// setFilterOperator:] - recorded.
    public func setFilterGroupOperator(_ operatorValue: NSNumber) {
        setFilterGroupOperatorCalls += 1
    }

    /// Measured MOSmartCollection
    /// observeValueForKeyPath:ofObject:change:context: (0x162ffc):
    /// with the smart-manager context (0x67fc88) the manager's
    /// filter groups serialize back to XML
    /// (searchCriteriaFilterGroupsAsXMLString), the super
    /// setSmartCriteria: (0x6620c0) stores the XML, and
    /// _smartCriteriaChanged runs; any other context goes to the
    /// super handler. The serialization is unported, so the
    /// round-trip stands as the recorded demand plus the change
    /// notification.
    public override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        if context == Self.smartManagerObservationContext {
            searchCriteriaFilterGroupsAsXMLStringCalls += 1
            _smartCriteriaChanged()
        } else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
        }
    }

    // MARK: - The variants cluster (0x1635a8..0x16376c)

    /// The records of the project-variant forwarding demands: the
    /// original's super calls (selrefs 0x6571b0/0x65ef98 - addVariants:
    /// / removeVariants: up the flattened-base chain) reach the
    /// unported MOCollection variant machinery.
    public internal(set) var projectAddVariantsCalls = 0
    public internal(set) var projectRemoveVariantsCalls = 0

    /// Measured MOSmartCollection projectAddVariants: (0x1635a8):
    /// a smart collection accepts variants only while DETACHED - an
    /// attached one trips the "Sanity check" POAssertionHandler
    /// failure (MOSmartCollection.m:294, format 0x5d4fe0); then the
    /// super addVariants: (selref 0x6571b0) runs. The port renders
    /// the assert with assertionFailure and records the super
    /// demand.
    public func projectAddVariants(_ variants: [Any]) {
        guard isDetachedFromProject else {
            assertionFailure("Sanity check (MOSmartCollection.m:294, 0x5d4fe0)")
            return
        }
        projectAddVariantsCalls += 1
    }

    /// Measured MOSmartCollection projectRemoveVariants:
    /// (0x163688): the projectAddVariants: twin - the same detached
    /// "Sanity check" assert (MOSmartCollection.m:299) and the super
    /// removeVariants: (selref 0x65ef98).
    public func projectRemoveVariants(_ variants: [Any]) {
        guard isDetachedFromProject else {
            assertionFailure("Sanity check (MOSmartCollection.m:299, 0x5d4fe0)")
            return
        }
        projectRemoveVariantsCalls += 1
    }

    /// Measured MOSmartCollection addVariants: (0x163768): an EMPTY
    /// stub - the variant-row machinery the projectAddVariants:
    /// forwarding targets lives up the base chain, and the smart
    /// collection's own surface is a no-op.
    public override func addVariants(_ variants: [Any]) {}

    /// Measured MOSmartCollection removeAllImages (0x16376c): an
    /// EMPTY stub like addVariants:.
    public override func removeAllImages() {}

    // MARK: - The delete cascade, the row insert and the list
    // getters (0x163770, 0x163968, 0x163b3c..0x163e9c)

    /// The deleting-and-not-detached flag (ivar
    /// _isDeletingAndNotDetached, offset slot 0x66c33c, nm-decoded)
    /// - the attached delete cascade sets it; the content getter's
    /// "!!!" warning string names it.
    public internal(set) var isDeletingAndNotDetached = false

    /// The records of the cascade demands (0x163770):
    /// setServedByCapturePilot: (0x46a0a0), setPrimaryVariant:
    /// (0x468920), removeAllImageProperties (the m60 base law
    /// 0x12757c - the counter inherited from the base),
    /// invalidateUndoKeyBeforeDeletion (0x451980) and the project's
    /// undetachCollectionContentForSmartCollection: (0x470b40) -
    /// the undo machinery is unported.
    public internal(set) var servedByCapturePilotClearedCalls = 0
    public internal(set) var primaryVariantClearedCalls = 0
    public internal(set) var invalidateUndoKeyBeforeDeletionCalls = 0
    public internal(set) var undetachCollectionContentCalls = 0
    /// The records of the list demands: insertNewImageLink
    /// (0x163968), variants (0x163b3c), filteredVariants
    /// (0x163c14), images (0x163cec), filteredImages (0x163dc4)
    /// and compareVariants (0x163e9c).
    public internal(set) var insertNewImageLinkCalls = 0
    public internal(set) var variantsCalls = 0
    public internal(set) var filteredVariantsCalls = 0
    public internal(set) var imagesCalls = 0
    public internal(set) var filteredImagesCalls = 0
    public internal(set) var compareVariantsCalls = 0

    /// Measured MOSmartCollection
    /// deleteFromManagedObjectContext:keepImageSettings:
    /// (0x163770): a DETACHED collection super-deletes (selref
    /// 0x659388) and the project un-detaches it
    /// (undetachCollectionContentForSmartCollection:, 0x470b40);
    /// an ATTACHED one marks itself deleting-and-not-detached,
    /// clears setServedByCapturePilot: and setPrimaryVariant:,
    /// nils its parent, recursively deletes every child with the
    /// same message (0x4472c0), then removeAllImageProperties +
    /// invalidateUndoKeyBeforeDeletion + the context's
    /// deleteObject: (the port's addToDeleted). The body is
    /// bracketed by the main-thread invariant check (the 0x5b6788
    /// slot sampled at entry and compared at exit).
    public override func deleteFromManagedObjectContext(
        keepImageSettings: Bool) {
        if isDetachedFromProject {
            super.deleteFromManagedObjectContext(keepImageSettings: keepImageSettings)
            undetachCollectionContentCalls += 1
            return
        }
        isDeletingAndNotDetached = true
        servedByCapturePilotClearedCalls += 1
        primaryVariantClearedCalls += 1
        parent = nil
        for child in children {
            (child as? MOCollection)?
                .deleteFromManagedObjectContext(keepImageSettings: keepImageSettings)
        }
        removeAllImageProperties()
        invalidateUndoKeyBeforeDeletionCalls += 1
        managedObjectContext?.addToDeleted(self)
    }

    /// Measured MOSmartCollection insertNewImageLink (0x163968):
    /// [[self managedObjectContext]
    /// insertNewObjectForEntityNamed:[MOImageInCollection entityName]
    /// asTransient:YES] (classref 0x6697f0) - a transient
    /// image-in-collection row insert. The row machinery is
    /// unported; the port records the demand and reports empty.
    public override func insertNewImageLink() -> BaseObject? {
        insertNewImageLinkCalls += 1
        return nil
    }

    /// Measured MOSmartCollection variants (0x163b3c): the
    /// selected/detached gate answers the base getter (selref
    /// 0x664190); otherwise [[[self project] content]
    /// variantsForFilter:[self unfilter]] (0x472c20). The content
    /// query is unported; the port records the demand and reports
    /// empty.
    public override func variants() -> [Any]? {
        variantsCalls += 1
        return nil
    }

    /// Measured MOSmartCollection filteredVariants (0x163c14):
    /// the variants twin over [self FILTER] (the full compound, not
    /// the unfilter) - variantsForFilter: with the smart filter.
    public override func filteredVariants() -> [Any]? {
        filteredVariantsCalls += 1
        return nil
    }

    /// Measured MOSmartCollection images (0x163cec): the gate then
    /// [[[self project] content] imagesForVariantFilter:[self
    /// unfilter]].
    public override func images() -> [Any]? {
        imagesCalls += 1
        return nil
    }

    /// Measured MOSmartCollection filteredImages (0x163dc4): the
    /// images twin over [self FILTER].
    public override func filteredImages() -> [Any]? {
        filteredImagesCalls += 1
        return nil
    }

    /// Measured MOSmartCollection compareVariants (0x163e9c): the
    /// gate then [[self project] compareVariants] - the project's
    /// own compare surface.
    public override func compareVariants() -> [Any]? {
        compareVariantsCalls += 1
        return nil
    }

    /// Measured MOSmartCollection willNoLongerBeSelectedCollection
    /// (0x162d34): the super call first (the MOCollection 0x11f36c
    /// cancel-watch law - SmartCollectionBase has no override), the
    /// two fetched caches nil'd, then unless isDetachedFromProject:
    /// _selectedVariantRowIDs = [resultingVariants rowIDsAtIndexes:
    /// [resultingVariants selectedIndexes]], _compareVariantRowIDs
    /// likewise over compareVariantsIndexes, and the project's
    /// unsetSmartCollectionAsContentOwnerProxy:.
    public override func willNoLongerBeSelectedCollection() {
        super.willNoLongerBeSelectedCollection()
        fetchedSelectedVariantRowIDs = nil
        fetchedCompareVariantRowIDs = nil
        guard !isDetachedFromProject else { return }
        snapshotVariantRowIDsCalls += 1
        unsetSmartCollectionAsContentOwnerProxyCalls += 1
    }

    /// Measured MOSmartCollection dealloc (0x1627c0): removes self
    /// as the observer of the smart search manager's "predicate"
    /// key path (CFString 0x5dc060, context pointer 0x67fc88),
    /// then super dealloc. The port's deinit is the ARC analog; the
    /// context-free removal is the documented substitution.
    deinit {
        smartSearchManager?.removeObserver(
            self, forKeyPath: "predicate",
            context: Self.smartManagerObservationContext)
    }
}

extension Notification.Name {
    public static let COFolderCollectionDidSync = Notification.Name("COFolderCollectionDidSync")
    public static let COFolderCollectionSyncDidFail = Notification.Name("COFolderCollectionSyncDidFail")
}

/// Reconstructed singleton for coordinating folder sync.
public class FolderCollectionSync: NSObject {
    public static let sharedInstance = FolderCollectionSync()
    
    private override init() {
        super.init()
    }
    
    public func stopSyncOfFolderCollection(_ collection: MOFolderCollection) {
        collection.stopObservingFS()
    }
}
