import Foundation

/// The measured SortIDs constants class (classref 0x66a398): the sort
/// identifiers the collection family orders by. The measured
/// defaultSortID (0x248598) branches on the
/// "BrowserDefaultCollectionSortAscending" user preference, returning
/// the default sorter's ascending or descending id; the port keeps
/// the preference branch with the sorter ids as its stand-in values.
public enum SortIDs {
    /// Measured +[SortIDs defaultSortID] (0x248598): the
    /// BrowserDefaultCollectionSortAscending preference chooses the
    /// default sorter's ascendingSortID or descendingSortID.
    public static var defaultSortID: String {
        let ascending = UserDefaults.standard.bool(
            forKey: "BrowserDefaultCollectionSortAscending")
        return ascending ? "ascending" : "descending"
    }
    /// The manual sorter's sort-order id. The original identifies it
    /// by type: -[MOCollection isSortingManually] (0x1244b8) holds
    /// [@"-" isEqualToString:[[SortIDs sorterForSortID:[self
    /// sortOrder]] sortingType]], and -[MOCollection setSortOrder:]
    /// (0x124078) recognizes the manual order through
    /// [[SortIDs sorterForType:@"-"] ascendingSortID] - the "-"-typed
    /// sorter's id. The sorter registry (built in +[SortIDs
    /// initialize] 0x2473b4 with the filename/date/rating sorters;
    /// the manual sorter registers from outside AppCoreShared) is
    /// unported, so like defaultSortID the port keeps a stand-in id
    /// standing for that sorter's ascendingSortID.
    public static let manualSortID = "manualSort"
}

/// The location record the corrupted-folder fix assigns. The original
/// builds it through the MOPathLocation class factory
/// (pathLocationForFolderPath:withDocument:asTransient:, receiver
/// classref 0x669f08); the port keeps the shape the family reads - the
/// folder path and the transient flag.
public final class MOPathLocation {
    public let folderPath: String
    public let isTransient: Bool

    public init(folderPath: String, isTransient: Bool) {
        self.folderPath = folderPath
        self.isTransient = isTransient
    }

    /// Measured pathLocationForFolderPath:withDocument:asTransient:
    /// (0x45a060): _checkCollectionPathLocations' fix calls it with NO.
    public static func pathLocationForFolderPath(
        _ folderPath: String, withDocument document: MOCatalog?, asTransient: Bool
    ) -> MOPathLocation {
        MOPathLocation(folderPath: folderPath, isTransient: asTransient)
    }
}

/// The measured MOCatalogFolderCollection (AppCoreShared 0x11cdd0..0x11e19c):
/// the catalog's folder collection - the link between a library folder and
/// the in-memory directory graph. The measured surface ported here: the
/// directory-node/children-loaded accessors, visibleParent, notifyParentOf,
/// setFolderPath: and the transient bookkeeping.
public class MOCatalogFolderCollection: MOFolderCollection {
    /// Measured collectionDirectoryNode (0x11e144)/setCollectionDirectoryNode:
    /// (0x11e154): the node of the PODirectoryTree this collection mirrors.
    public var collectionDirectoryNode: PODirectoryNode?
    /// Measured childrenLoaded (0x11e168)/setChildrenLoaded: (0x11e178) and
    /// loadingChildren (0x11e188)/setLoadingChildren: (0x11e198): the
    /// lazy-loading flags.
    public var childrenLoaded = false
    public var loadingChildren = false
    /// The absolute filesystem path of the folder. The original keeps this as
    /// a Core Data attribute (the selector has no setter in the binary - it
    /// is maintained through the generic machinery); the creation paths of
    /// the hierarchy family assign it the created folder's path.
    public var absolutePath: String?
    /// Measured setAddedByUser: (insertNode:into:transientOnly: 0x1ede88):
    /// set when a leaf collection stops being transient outside a
    /// transient-only graft.
    public var addedByUser = false
    /// The owning catalog. The original resolves sibling folder collections
    /// through its managed object context's PathLocation fetch
    /// (folderCollectionsForPath: 0x16dc24); the port keeps the catalog's
    /// own registry and reaches it through this back-reference.
    public weak var catalog: MOCatalog?
    /// The owning document. The original's folder collections reach the
    /// PODocument through their managed-object context ([self document],
    /// 0x448560); the port's catalog - a SessionBase - is the owning
    /// document surface they can reach.
    public var document: MOCatalog? { catalog }
    /// The folder's stored location record. Measured folderLocation
    /// (0x44b600)/setFolderLocation: (0x464480): the path-location check
    /// reads it per child and the corrupted-folder fix assigns one
    /// through the MOPathLocation factory.
    public var folderLocation: MOPathLocation?
    /// The directly contained images - the object form of the member image
    /// UUIDs. The original resolves them through its image links
    /// (directlyContainedImagesIncludingTrashed 0x11dc28 walks
    /// directlyContainedImageLinks); the port has no link machinery, so
    /// the add/remove membership paths keep the objects here.
    public internal(set) var directlyContainedImages: [ImageBase] = []
    /// The port-side call record for the measured
    /// recursivelyReinitializeContent (0x11f14c) - its cache clears hit
    /// surfaces the port does not model, so the record stands in for the
    /// observation.
    public private(set) var reinitializeContentCalls = 0
    /// Measured -[MOCatalogFolderCollection includesChildContents]
    /// (0x11d230): [[self documentContent]
    /// foldersIncludeSubfolderContents]; the MOCollection base returns
    /// NO (0x12a8b8). The document-content object is unported, so the
    /// port keeps the flag behind the raw store.
    public var rawIncludesChildContents = false
    public override var includesChildContents: Bool {
        get { rawIncludesChildContents }
        set { rawIncludesChildContents = newValue }
    }
    /// The session-folder-collection kind substitution: the original
    /// distinguishes MOSessionFolderCollection (classref 0x669960) and
    /// MOTempFolderCollection (0x669958) entity subclasses in the
    /// MODocumentContent find-family (0x141444/0x1416a8/0x141814); the
    /// port has neither entity, so this flag stands in for the
    /// session-folder kind (the temp kind is the port's transient
    /// flag).
    public var isSessionFolderCollection = false
    /// Measured -[MOCatalogFolderCollection supportsManualSorting]
    /// (0x11e0ec): a collection that includes child contents supports
    /// manual sorting only while it has NO children
    /// ([[self children] count] == 0); every other collection supports
    /// it (the MOCollection base returns YES, 0x124550).
    public var supportsManualSorting: Bool {
        includesChildContents ? children.isEmpty : true
    }
    /// Measured -[MOCollection isSortingManually] (0x1244b8):
    /// [@"-" isEqualToString:[[SortIDs sorterForSortID:[self
    /// sortOrder]] sortingType]] - the collection sorts manually when
    /// its sort-order id belongs to the "-"-typed (manual) sorter.
    public var isSortingManually: Bool {
        sortOrder == SortIDs.manualSortID
    }
    /// Measured -[MOCollection manualSortIndexes] (0x124380): the lazy
    /// ivar dictionary (offset 0x66c078) mapping each image's rowID to
    /// its manual sort index, asserted on the main thread ("Should be
    /// on main thread", POAssertionHandler, MOCollection.m:1403) and
    /// empty while the row is inserted, otherwise fetched
    /// ([[self class] fetchManualSortIndexesForCollection:self]). The
    /// port keeps the dictionary directly, keyed by image uuid (the
    /// rowID substitution); the lazy store fetch is unported
    /// machinery, so the dictionary starts empty.
    public var manualSortIndexes: [String: Int] = [:]
    /// The dictionary snapshot the measured undo block captures
    /// (prepareForChangingManualSortIndexes 0x124558; the block
    /// restores it into the ivar, 0x124678).
    public private(set) var manualSortIndexesBeforeLastChange: [String: Int] = [:]
    /// The recorded prepare/property-update demands of the manual-sort
    /// family: the undo manager (0x124558) and the property rows
    /// (0x11eaa4) are unported machinery - the calls stand in for the
    /// observable side effects.
    public internal(set) var prepareForChangingManualSortIndexesCalls = 0
    public internal(set) var updateImageInCollectionPropertiesWithManualSortIndexesCalls = 0
    /// The measured resort demand on the content object
    /// ([[self content] resort, 0x125940) - the content row is
    /// unported, so the resort lands as a recorded call.
    public internal(set) var contentResortCalls = 0
    /// Measured -[MOCollection lastResortTime] (0x12bd7c) /
    /// setLastResortTime: (0x12bd90): the stamp resort writes.
    public var lastResortTime: Date?
    /// Measured -[MOCollection pendingResortTimer] (0x12bda0) /
    /// setPendingResortTimer: (0x12bdc0): the debounce timer resort
    /// schedules (0x125780).
    public var pendingResortTimer: Timer?
    /// The recorded invalidateMetadataStatistics demand (the measured
    /// [[self metadataStatistics] invalidateStatistics], 0x27b230).
    public internal(set) var invalidateMetadataStatisticsCalls = 0
    /// The measured removeVariants: (0x12775c) notification surfaces -
    /// recorded calls standing in for the unported link/undo/project
    /// machinery: the parent's childWillRemoveImageLinks: (0x127e1c),
    /// the project's childDidRemoveVariantLinks: (0x1284fc), the
    /// collection's refilter (0x1284b8) and
    /// invalidateImagePropertiesCache (0x1284a4), and the removed
    /// variants' images' updateCloudSyncFlags (0x1285e8).
    public internal(set) var childWillRemoveImageLinksCalls = 0
    public internal(set) var childDidRemoveVariantLinksCalls = 0
    public internal(set) var refilterCalls = 0
    public internal(set) var invalidateImagePropertiesCacheCalls = 0
    public internal(set) var updateCloudSyncFlagsCalls = 0

    /// Measured MOCatalogFolderCollection visibleParent (0x11ce48): with the
    /// ShowsFoldersHierarchy preference on, the immediate parent; otherwise
    /// the nearest ancestor that is NOT transient (possibly nil).
    public var visibleParent: CollectionBase? {
        guard let immediate = parent else { return nil }
        if UserDefaults.standard.bool(forKey: "ShowsFoldersHierarchy") {
            return immediate
        }
        var current: CollectionBase? = immediate
        while let stepping = current, stepping.isTransient {
            current = stepping.parent
        }
        return current
    }

    /// Measured MOCatalogFolderCollection notifyParentOf: (0x11cef0): a
    /// willChange/didChange pair on the visible parent's "children" key -
    /// the KVO pair announces the child list even though nothing changed
    /// between the calls.
    public func notifyParentOf() {
        guard let parent = visibleParent else { return }
        parent.willChangeValue(forKey: "children")
        parent.didChangeValue(forKey: "children")
    }

    /// Measured MOCatalogFolderCollection setFolderPath: (0x11d8dc): an
    /// unchanged path is a no-op; a path another folder collection already
    /// claims is logged as a conflict; an existing folder stops its
    /// filesystem observation first; the store then goes through the base
    /// setFolderPath:andClearImages:NO path.
    /// Measured MOCatalogFolderCollection setFolderPath: (0x11d8dc): an
    /// unchanged path is a no-op; the new path is fetched through the
    /// context (folderCollectionsForPath: allObjects filtered by a
    /// predicate block - its objc_opt_class/objc_opt_isKindOfClass pair
    /// tests the same class as self) and the first same-class hit logs
    /// the warning "!!! Changing a collection's folderPath to one for
    /// which a collection already exists" (format 0x5e7040, args self +
    /// the conflicting collection) through the shared logger; the move
    /// still proceeds. An existing folderPath first stops the FS
    /// observation, then the measured tail runs:
    /// setFolderPath:andClearImages:NO. (The port's registry lookup
    /// stands in for the context fetch; the startObservingFS the old
    /// port version did is NOT in the measured chain - the observation
    /// restart belongs to the FS-observation surface.)
    public func setFolderPath(_ newPath: String) {
        if folderPath == newPath { return }
        if let other = catalog?.folderCollections.first(where: {
            $0 !== self && $0.folderPath == newPath
        }) {
            // The measured original logs the duplicate through the shared
            // logger (0x11da04); the port mirrors it as a console line.
            print(
                "[MOCatalogFolderCollection] Folder path \(newPath) is already used by "
                    + "\(other.name ?? other.uuid)")
        }
        if folderPath != nil {
            stopObservingFS()
        }
        setFolderPath(newPath, andClearImages: false)
    }

    /// Measured MOFolderCollection setFolderPath:andClearImages:
    /// (0x142eb4): an unchanged path is a no-op; the "folderPath" KVO
    /// bracket (CFString 0x5d3820) wraps a rebuilt folder location -
    /// [MOPathLocation pathLocationForFolderPath:newPath
    /// withDocument:[self document] asTransient:[self isTransient]] -
    /// and setFolderLocation: (0x464480); with clearImages the
    /// collection then runs removeAllImages. The original's folderPath
    /// attribute derives from the location through Core Data; the port
    /// stores it (and absolutePath) directly.
    public func setFolderPath(_ folderPath: String, andClearImages clearImages: Bool) {
        guard self.folderPath != folderPath else { return }
        willChangeValue(forKey: "folderPath")
        folderLocation = MOPathLocation.pathLocationForFolderPath(
            folderPath, withDocument: document, asTransient: isTransient)
        self.folderPath = folderPath
        absolutePath = folderPath
        didChangeValue(forKey: "folderPath")
        if clearImages {
            removeAllImages()
        }
    }

    /// Measured MOCollection removeAllImages (0x12870c):
    /// removeAllVariantAndImageLinks_keepImageSettings:YES then a
    /// tail-jump to removeAllImageProperties. The port's membership
    /// model keeps image settings by construction (they live on the
    /// images, not the links).
    public override func removeAllImages() {
        removeAllVariantAndImageLinks(keepImageSettings: true)
        removeAllImageProperties()
    }

    /// The measured link surgery behind
    /// removeAllVariantAndImageLinks_keepImageSettings: (0x45d940's
    /// method): the port's membership model - the member UUID sets and
    /// the directly contained images - is the analog of the Core Data
    /// link rows; the image settings live on the images and are kept.
    private func removeAllVariantAndImageLinks(keepImageSettings: Bool) {
        memberImageUUIDs.removeAll()
        memberVariantUUIDs.removeAll()
        directlyContainedImages.removeAll()
    }

    /// The measured removeAllImageProperties tail (0x45d840's method):
    /// the port has no property surface beyond the membership model,
    /// so the clear rides the link reset above.
    private func removeAllImageProperties() {}

    /// Measured MOFolderCollection compare: (0x142140): a
    /// case-insensitive comparison of the two absolute paths (a nil
    /// path matches the original's nil-messaging: orderedSame).
    public func compare(_ other: MOCatalogFolderCollection) -> ComparisonResult {
        guard let mine = absolutePath, let theirs = other.absolutePath else {
            return .orderedSame
        }
        return mine.caseInsensitiveCompare(theirs)
    }

    /// Measured MOCollection allDescendants (0x12a9cc): the recursive
    /// flattening of the children tree - a pure computation whose only
    /// call site in this family (_initializeFoldersHierarchy: 0x1ef470)
    /// discards the result.
    public func allDescendants() -> [CollectionBase] {
        var result: [CollectionBase] = []
        for child in children {
            result.append(child)
            if let folder = child as? MOCatalogFolderCollection {
                result.append(contentsOf: folder.allDescendants())
            }
        }
        return result
    }

    /// Measured MOCollection removeVariants: (0x12775c) as this family
    /// calls it: the inverse of the membership adds - the variants'
    /// UUIDs leave the member set and an image whose variants are all
    /// gone leaves with them. The original's full Core Data link
    /// surgery is a separate support surface; the port implements the
    /// inverse on its UUID membership model.
    public func removeVariants(_ variants: [VariantBase]) {
        let variantUUIDs = Set(variants.map { $0.variantUUID })
        if variantUUIDs.isEmpty { return }
        memberVariantUUIDs.subtract(variantUUIDs)
        var droppedImages = 0
        for variant in variants {
            guard let image = variant.image else { continue }
            let remaining = image.variants.contains {
                memberVariantUUIDs.contains($0.variantUUID)
            }
            if !remaining {
                memberImageUUIDs.remove(image.imageUUID)
                directlyContainedImages.removeAll { $0 === image }
                droppedImages += 1
            }
        }
        // Measured: the PARENT receives childWillRemoveImageLinks: with
        // the removed image links before the surgery (0x127e1c, receiver
        // [self parent]); the images without remaining links are then
        // deleted (prepareForDeletion/invalidateUndoKeyBeforeDeletion/
        // deleteObject: after the undo invocation is prepared).
        (parent as? MOCatalogFolderCollection)?.childWillRemoveImageLinksCalls += 1
        if droppedImages != 0 {
            invalidateImagePropertiesCacheCalls += 1
        }
        // Measured tail: refilter when variants were removed
        // (0x1284b8), the PROJECT - when variant-based - receives
        // childDidRemoveVariantLinks: with them (0x1284fc; the project
        // surface is unported, recorded here), and each removed
        // variant's image gets updateCloudSyncFlags (0x1285e8).
        refilterCalls += 1
        childDidRemoveVariantLinksCalls += 1
        updateCloudSyncFlagsCalls += 1
    }

    /// Measured MOCollection recursivelyReinitializeContent (0x11f14c):
    /// a willChange/didChange pair on "resultingVariants" (CFString
    /// 0x5e7220) around the recursive walk of the children. The original
    /// additionally drops a cached contents array (ivar 0x66c80),
    /// zeroes the cached variant count, invalidates the metadata
    /// statistics and resets to automatic sorting - cache surfaces the
    /// port does not model; the call record stands in for the
    /// observation.
    public func recursivelyReinitializeContent() {
        reinitializeContentCalls += 1
        willChangeValue(forKey: "resultingVariants")
        for child in children {
            (child as? MOCatalogFolderCollection)?.recursivelyReinitializeContent()
        }
        didChangeValue(forKey: "resultingVariants")
        invalidateMetadataStatistics()
        resetToAutomaticSortingIfNeeded()
    }

    /// Measured MOCatalogFolderCollection loadChildren (0x11d358): the
    /// lazy population. Guards on childrenLoaded (ivar 0x90) and the
    /// directory node (ivar 0x98); sets loadingChildren around the work;
    /// a non-transient collection first runs
    /// _checkCollectionPathLocations and closes the document for
    /// re-verification when it fails; each child node becomes a folder
    /// through the catalog's addFolderAtPath:transient:YES (the
    /// documentContent cast to MOCatalogProtocol), keeps its node,
    /// re-parents onto this collection, and joins the children once;
    /// the children end sorted by collectionIndex
    /// (setSorting:withPrefix: with the empty prefix).
    public func loadChildren() {
        guard !childrenLoaded else { return }
        guard let directoryNode = collectionDirectoryNode else { return }
        loadingChildren = true
        if !isTransient, !checkCollectionPathLocations() {
            document?.closeAndMarkForVerification()
        }
        for node in directoryNode.children {
            guard let path = node.path, let catalog = catalog else { continue }
            let folder = catalog.addFolderAtPath(path, transient: true)
            folder.collectionDirectoryNode = node
            if folder.parent !== self {
                let oldParent = folder.parent
                folder.parent = nil
                oldParent?.children.removeAll { $0 === folder }
                folder.parent = self
            }
            if !children.contains(where: { $0 === folder }) {
                children.append(folder)
            }
        }
        children.sort { $0.collectionIndex < $1.collectionIndex }
        loadingChildren = false
        childrenLoaded = true
    }

    /// Measured MOCatalogFolderCollection FSDidChange:flags:
    /// (0x11de6c): the super implementation runs first
    /// (objc_msgSendSuper2 with the same selector), then a block goes
    /// to the MAIN queue (dispatch_async(dispatch_get_main_queue(),
    /// ...) capturing a weak self) that posts
    /// POCatalogFolderHasBeenUpdated (CFString 0x5e6f80), object nil,
    /// userInfo {"POCatalogFolderHasBeenUpdatedFolderNameKey"
    /// (0x5e6fa0): [self absolutePath]} - a dead weak self, a missing
    /// managed object context or a missing path skips the post.
    public override func fsDidChange(_ flags: Int) {
        super.fsDidChange(flags)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.managedObjectContext != nil,
                let path = self.absolutePath else { return }
            NotificationCenter.default.post(
                name: .poCatalogFolderHasBeenUpdated,
                object: nil,
                userInfo: [Notification.Name.poCatalogFolderHasBeenUpdatedFolderNameKey: path])
        }
    }

    /// Measured MOCatalogFolderCollection unfilter (0x11daf8):
    /// [NSPredicate predicateWithFormat:@"isTrashed == 0 OR isTrashed
    /// == NULL"] (CFString 0x5e7060).
    public override func unfilter() -> NSPredicate? {
        NSPredicate(format: "isTrashed == 0 OR isTrashed == NULL")
    }

    /// Measured MOCatalogFolderCollection filter (0x11db0c): the super
    /// filter ([super filter], selref 0x65a160 - the MOCollection
    /// 0x12a260 law) AND-combines with the unfilter predicate
    /// (NSCompoundPredicate andPredicateWithSubpredicates: over the
    /// two-element array); a nil super filter leaves the unfilter
    /// alone.
    public override func filter() -> NSPredicate? {
        guard let superFilter = super.filter() else { return unfilter() }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [superFilter, unfilter()!])
    }

    /// Measured MOCatalogFolderCollection syncWithFSPath (0x11d8d8):
    /// EMPTY - the catalog folder collection does not follow the
    /// watched descriptor's re-point; the base FSDidChange:flags:
    /// perform lands on this no-op override.
    public override func syncWithFSPath() {}

    /// Measured MOCollection makePersistable (0x12b8f8, ported on the
    /// folder collection - the family's membership home): the base
    /// implementation runs first (objc_msgSendSuper2 [super
    /// makePersistable] = the BaseObject 0x246c8 law: a transient
    /// object clears the 0x40 bit and registers with its context's
    /// inserted set); a collection that WAS transient then cascades
    /// persistence into its image links ([[self imageLinks]
    /// allImageLinks]) and its image-in-collection properties. The
    /// port has no link or property rows - the directly contained
    /// images are the membership analog and take the cascade.
    public override func makePersistable() {
        let wasTransient = isTransient
        super.makePersistable()
        if wasTransient {
            for image in directlyContainedImages {
                image.makePersistable()
            }
        }
    }

    /// Measured MOCatalogFolderCollection _checkCollectionPathLocations
    /// (0x11cf38): walks the loaded children; a child with a
    /// folderLocation, or without images, is fine. The first child that
    /// has images but no location decides the outcome: if any of its
    /// images has a location the check fails (loadChildren then closes
    /// the document); if none of them does, the check rebuilds the
    /// child's location at
    /// "<absolutePath>/__CorruptedFolder_ToBeRelocated__" (the measured
    /// "%@/%@" format 0x5e6fe0 with the constant 0x5e7000) through
    /// MOPathLocation pathLocationForFolderPath:withDocument:
    /// asTransient:NO and reports success. The port's
    /// directlyContainedImages/ImageBase.path stand in for the
    /// original's images/imageLocation accessors.
    public func checkCollectionPathLocations() -> Bool {
        for baseChild in children {
            guard let child = baseChild as? MOCatalogFolderCollection else { continue }
            if child.folderLocation != nil { continue }
            if child.directlyContainedImages.isEmpty { continue }
            if child.directlyContainedImages.contains(where: { !$0.path.isEmpty }) {
                return false
            }
            let corrupted = (child.absolutePath ?? "") + "/__CorruptedFolder_ToBeRelocated__"
            child.folderLocation = MOPathLocation.pathLocationForFolderPath(
                corrupted, withDocument: document, asTransient: false)
            return true
        }
        return true
    }

    /// Measured MOCollection resetToAutomaticSortingIfNeeded
    /// (0x11f290): a collection that supports manual sorting keeps its
    /// order; an automatically-sorted one has nothing to do; a
    /// manually-sorted one without manual-sort support falls back to
    /// [SortIDs defaultSortID] through setSortOrder:.
    public func resetToAutomaticSortingIfNeeded() {
        if supportsManualSorting { return }
        if !isSortingManually { return }
        sortOrder = SortIDs.defaultSortID
    }

    /// Measured -[MOCollection hasManualSorting] (0x124478):
    /// [[self manualSortIndexes] count] != 0.
    public var hasManualSorting: Bool {
        !manualSortIndexes.isEmpty
    }

    /// Measured -[MOCollection prepareForChangingManualSortIndexes]
    /// (0x124558): snapshots the current manualSortIndexes dictionary
    /// and clears it to a fresh empty one, so the change can be
    /// undone. The snapshot travels into an undo block
    /// (performBlock:onObjectWithUndoKey: with [self undoKey] on
    /// [self undoManager]); the undo block (0x124678) restores the
    /// captured dictionary into the ivar, then resorts the content
    /// and runs updateImageInCollectionPropertiesWithManualSortIndexes
    /// on the collection. The undo manager is unported machinery - the
    /// port records the prepare and keeps the snapshot in
    /// manualSortIndexesBeforeLastChange.
    public func prepareForChangingManualSortIndexes() {
        manualSortIndexesBeforeLastChange = manualSortIndexes
        manualSortIndexes = [:]
        prepareForChangingManualSortIndexesCalls += 1
    }

    /// Measured -[MOCollection resetManualSorting] (0x1246f0):
    /// prepareForChangingManualSortIndexes, then rebuild the indexes
    /// 1-based over the current link order - enumerating
    /// [[self imageLinks] rowIDsOfPickedImages] in order, the loop
    /// writes ivar[rowID] = i+1 - then
    /// updateImageInCollectionPropertiesWithManualSortIndexes. The
    /// port substitutes directlyContainedImages' order for the link
    /// order and the image uuid for the rowID.
    public func resetManualSorting() {
        prepareForChangingManualSortIndexes()
        for (offset, image) in directlyContainedImages.enumerated() {
            manualSortIndexes[image.imageUUID] = offset + 1
        }
        updateImageInCollectionPropertiesWithManualSortIndexes()
    }

    /// Measured -[MOCollection
    /// updateImageInCollectionPropertiesWithManualSortIndexes]
    /// (0x11eaa4): clears every image-in-collection property row's
    /// cached sort index ([[self imagePropertiesCache] allValues],
    /// each setManualSortIndexAsNSNumber:nil), then enumerates the
    /// manualSortIndexes dictionary: for each rowID/sort-index pair
    /// the block fetches the image ([[self managedObjectContext]
    /// objectForClass:MOImage withRowID:[key unsignedLongLongValue]],
    /// protocolCast: MOImageProtocol), gets-or-creates the
    /// per-image property row (getOrCreatePropertiesForImage:) and
    /// sets its sort index from the dictionary value. The
    /// property-row and object-context machinery is unported - the
    /// port records the call; manualSortIndexes is the port's full
    /// model of this state.
    public func updateImageInCollectionPropertiesWithManualSortIndexes() {
        updateImageInCollectionPropertiesWithManualSortIndexesCalls += 1
    }

    /// Measured -[MOCollection resort] (0x125780): a collection
    /// without an owning document (or with a closed one -
    /// documentWasClosed, unported here) does nothing; with a resort
    /// already pending the timer does the work. Otherwise the last
    /// resort time gates the call: when less than 0.5s passed
    /// ([now laterDate:[lastResortTime dateByAddingTimeInterval:0.5]]
    /// differs from now), resort schedules an NSTimer 0.5s out
    /// (scheduledTimerWithTimeInterval:0.5 repeats:NO block:, stored
    /// through setPendingResortTimer:) - the block (0x1259a8) clears
    /// the pending timer and re-resorts with a weak self. The
    /// immediate path resorts the content ([[self content] resort,
    /// 0x125940; the content row is unported, recorded as
    /// contentResortCalls) and stamps [NSDate now] through
    /// setLastResortTime:.
    public func resort() {
        guard document != nil else { return }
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

    /// Measured -[MOCollection manuallySortCollection:] (0x124868):
    /// asserts the collection sorts manually ("Collection must be in
    /// manual sorting mode", POAssertionHandler, MOCollection.m:1454),
    /// then requires the input to be exactly the collection's links -
    /// a count mismatch only LOGS ("Expected input with all the
    /// images in the collection", [POLogger sharedLogger]) and
    /// returns; each image must be contained - a missing link only
    /// logs ("Expected input with images which are contained in the
    /// collection") and returns. The surviving input builds a new
    /// dictionary 0-based over the requested order
    /// (newIndexes[rowIDs[[imageLinks indexOfImageLink:[self
    /// linkForImage:image]]]] = i), which replaces the dictionary
    /// after the undo prepare; then the content resort and the
    /// property rebuild. The port substitutes directlyContainedImages
    /// for the link array (image uuid for rowID) and the log guards
    /// as plain returns.
    public func manuallySortCollection(_ images: [ImageBase]) {
        precondition(isSortingManually, "Collection must be in manual sorting mode")
        guard images.count == directlyContainedImages.count else { return }
        var newIndexes: [String: Int] = [:]
        for (offset, image) in images.enumerated() {
            guard let linkIndex = directlyContainedImages.firstIndex(where: { $0 === image })
            else { return }
            newIndexes[directlyContainedImages[linkIndex].imageUUID] = offset
        }
        prepareForChangingManualSortIndexes()
        manualSortIndexes = newIndexes
        contentResortCalls += 1
        updateImageInCollectionPropertiesWithManualSortIndexes()
    }

    /// Measured -[MOCollection moveImageLinksAtIndexes:beforeIndex:]
    /// (0x124bf8): asserts the collection sorts manually
    /// (MOCollection.m:1482), snapshots the dictionary as the work
    /// copy, prepares the undo, then reassigns the indexes in three
    /// passes - the remaining links below the insertion point (the
    /// remaining index set enumerated over range (0, beforeIndex)),
    /// the moved indexes, then the remaining links at or above it
    /// (range (beforeIndex, count - beforeIndex)) - each writing
    /// ivar[rowIDs[idx]] = the running counter (1-based, incremented
    /// after use). A block that meets an index beyond the rowID list
    /// stops its enumeration and clears the guard flag; the method
    /// then restores the work copy and returns NO. The success path
    /// resorts the content, rebuilds the properties and returns YES.
    public func moveImageLinks(at indexes: Set<Int>, beforeIndex: Int) -> Bool {
        precondition(isSortingManually, "Collection must be in manual sorting mode")
        let work = manualSortIndexes
        prepareForChangingManualSortIndexes()
        let rowIDs = directlyContainedImages.map { $0.imageUUID }
        let remaining = Set(0..<rowIDs.count).subtracting(indexes)
        var counter = 1
        var ok = true
        func assign(_ index: Int) {
            if rowIDs.count <= index {
                ok = false
                return
            }
            manualSortIndexes[rowIDs[index]] = counter
            counter += 1
        }
        for index in remaining.sorted() where index < beforeIndex {
            assign(index)
        }
        guard ok else {
            manualSortIndexes = work
            return false
        }
        for index in indexes.sorted() {
            if !ok { break }
            assign(index)
        }
        guard ok else {
            manualSortIndexes = work
            return false
        }
        for index in remaining.sorted() where index >= beforeIndex {
            assign(index)
        }
        guard ok else {
            manualSortIndexes = work
            return false
        }
        contentResortCalls += 1
        updateImageInCollectionPropertiesWithManualSortIndexes()
        return true
    }

    /// Measured -[MOCollection
    /// sortAndMoveImageLinksAtIndexes:usingDescriptors:] (0x1251c4):
    /// asserts the collection sorts manually (MOCollection.m:1539);
    /// fewer than 2 moved indexes do nothing. The moved links sort
    /// through the descriptors (sortedArrayUsingDescriptors:), the
    /// dictionary is prepared, and the indexes reassign in three
    /// passes - the remaining links below the first moved index
    /// (block 0x125658), the sorted moved links (keyed by each
    /// link's own image rowID, the 0x1253f0 fast enumeration), then
    /// the remaining links at or above the first moved index (range
    /// (firstIndex, count - firstIndex), block 0x1256ec) - each
    /// taking the running counter (1-based; unlike
    /// moveImageLinksAtIndexes: these blocks hold no range guard).
    /// Then the content resort and the property rebuild. The
    /// original sorts the link objects through
    /// sortedArrayUsingDescriptors:; the port's ImageBase is not
    /// KVC-visible, so the sort order arrives as a comparator
    /// standing in for the descriptors.
    public func sortAndMoveImageLinks(
        at indexes: Set<Int>, using comparator: (ImageBase, ImageBase) -> Bool
    ) {
        precondition(isSortingManually, "Collection must be in manual sorting mode")
        guard indexes.count >= 2, let firstIndex = indexes.min() else { return }
        let moved = indexes.sorted().map { directlyContainedImages[$0] }
        let sortedMoved = moved.sorted(by: comparator)
        prepareForChangingManualSortIndexes()
        let rowIDs = directlyContainedImages.map { $0.imageUUID }
        let remaining = Set(0..<rowIDs.count).subtracting(indexes)
        var counter = 1
        for index in remaining.sorted() where index < firstIndex {
            manualSortIndexes[rowIDs[index]] = counter
            counter += 1
        }
        for image in sortedMoved {
            manualSortIndexes[image.imageUUID] = counter
            counter += 1
        }
        for index in remaining.sorted() where index >= firstIndex {
            manualSortIndexes[rowIDs[index]] = counter
            counter += 1
        }
        contentResortCalls += 1
        updateImageInCollectionPropertiesWithManualSortIndexes()
    }

    /// Measured MOCollection(Protected) invalidateMetadataStatistics
    /// (0x27b230): [[self metadataStatistics] invalidateStatistics].
    /// The port has no metadata-statistics object - the invalidation
    /// lands as a recorded call.
    public func invalidateMetadataStatistics() {
        invalidateMetadataStatisticsCalls += 1
    }

    /// Measured MOCatalogFolderCollection
    /// directlyContainedImagesIncludingTrashed (0x11dc28): walks the
    /// directly-contained image links and collects each link's image
    /// into a set (classref 0x669dc8 - the same image-set class
    /// removeVariants:' prologue builds), returning the set as an
    /// array; trashed images stay in. The port's directlyContainedImages
    /// is the identity-unique membership analog the add/remove paths
    /// maintain, so the measured getter resolves to it.
    public func directlyContainedImagesIncludingTrashed() -> [ImageBase] {
        directlyContainedImages
    }
}

/// The measured MOCatalog folder-hierarchy family (AppCoreShared
/// 0x1ecff4..0x1ee2f4 and 0x1eea1c..0x1eec80): the catalog builds the
/// library's folder structure from filesystem paths, keeping every folder
/// collection linked to a PODirectoryTree node.
public class MOCatalog: SessionBase {
    /// The catalog's root collection; the measured
    /// loadCatalogFolderHierarchyForPath: (0x1ee0dc) matches it by an
    /// absolutePath of "/".
    public private(set) var rootCollection: MOCatalogFolderCollection
    /// The measured -[BaseObject documentContent] (0x23acc) walks
    /// [[self managedObjectContext] documentContent] - the context
    /// holds the document's content row (-[ObjectContext
    /// documentContent] 0x1768e8). The port's catalog IS the
    /// document, so its content row lives here directly (the measured
    /// MODocumentContent surface on it: the capture/import counter
    /// family 0x140a18..0x1419bc).
    public let documentContent = MODocumentContent(managedObjectContext: nil)
    /// Every folder collection of the catalog (the original's collections
    /// relationship, enumerated REVERSED by the load family).
    public private(set) var folderCollections: [MOCatalogFolderCollection] = []
    /// The measured import cache (addImagesToFolder: 0x1ecff4 reads the
    /// catalog's path-keyed image dictionary): images imported at a path,
    /// whose variants join the folder collection at that path.
    public var imagesForPath: [String: [ImageBase]] = [:]
    /// The measured volumes (ivar 0x66cb44, getter volumes 0x1ecfe4): the
    /// catalog's volume-level folder collections. setupFolders seeds a
    /// fresh array, setupVolumes: rebuilds it, and the load family and
    /// _initializeFoldersHierarchy: walk it REVERSED.
    public internal(set) var volumes: [MOCatalogFolderCollection] = []
    /// Measured shouldSkipFolderUpdates (setupFolders 0x1ef6c4 writes NO
    /// through setShouldSkipFolderUpdates: 0x46a480).
    public var shouldSkipFolderUpdates = false
    /// The notifications the measured setupFolders observers received.
    /// The four registrations are measured; the HANDLER BODIES are not -
    /// the port records the arrival until those surfaces are measured.
    public private(set) var receivedNotifications: [String] = []

    public init(documentUUID: String, context: ObjectContext?) {
        self.rootCollection = MOCatalogFolderCollection(
            uuid: UUID().uuidString, context: context)
        super.init(documentUUID: documentUUID, type: 1, context: context)
        rootCollection.catalog = self
        // The port's stand-in for the context's document resolution: the
        // owning document back-reference the isAlive law (0x24728) reads.
        rootCollection.owningDocument = self
        // The root collection's path invariant is the one the load family
        // measures: its absolutePath matches the tree root's "/".
        rootCollection.folderPath = "/"
        rootCollection.absolutePath = "/"
        folderCollections.append(rootCollection)
    }

    /// Measured addImagesToFolder: (0x1ecff4): the folder's absolute path is
    /// looked up in the import cache and every cached image's variants join
    /// the collection.
    public func addImagesToFolder(_ collection: MOCatalogFolderCollection) {
        guard let path = collection.absolutePath else { return }
        let images = imagesForPath[path] ?? []
        guard !images.isEmpty else { return }
        collection.memberImageUUIDs.formUnion(images.map { $0.imageUUID })
        collection.memberVariantUUIDs.formUnion(
            images.flatMap { $0.variants.map { $0.variantUUID } })
        for image in images
        where !collection.directlyContainedImages.contains(where: { $0 === image }) {
            collection.directlyContainedImages.append(image)
        }
    }

    /// Measured notifyParentOf: (0x1ed404): the catalog forwards to the
    /// collection's own notification law.
    public func notifyParentOf(_ collection: MOCatalogFolderCollection) {
        collection.notifyParentOf()
    }

    /// Measured addFolderAtPath:transient: (0x1ed17c): finds the FIRST
    /// registered folder collection already claiming the path, or creates
    /// one named after the path's last component under the root collection
    /// (the factory's root insertion is then undone - the family re-parents
    /// explicitly); the new collection stores the path; a non-transient
    /// create is made persistable. NSParameterAssert(path) is line 79 of
    /// the original MOCatalog.m.
    @discardableResult
    public func addFolderAtPath(
        _ path: String, transient: Bool
    ) -> MOCatalogFolderCollection {
        // The original resolves the existing collection through the
        // context's folderCollectionsForPath: fetch (0x16dc24), which
        // only returns folder collections - the port's root IS one, so
        // the registry lookup skips it.
        if let existing = folderCollections.first(where: {
            $0 !== rootCollection && $0.folderPath == path
        }) {
            if !transient {
                existing.makePersistable()
            }
            return existing
        }
        return insertFolderCollection(atPath: path, transient: transient)
    }

    /// The creation tail the measured MODocumentContent findOrMake
    /// family (0x14138c/0x1415f0/0x141814) shares with
    /// addFolderAtPath:: the original's findOrMake inserts
    /// UNCONDITIONALLY (insertNewObjectForEntityNamed:) - a plain
    /// folder collection can coexist with a session folder collection
    /// at the same path, which the addFolderAtPath: dedupe would
    /// collapse.
    private func insertFolderCollection(
        atPath path: String, transient: Bool
    ) -> MOCatalogFolderCollection {
        let collection = MOCatalogFolderCollection(
            uuid: UUID().uuidString, context: managedObjectContext)
        collection.catalog = self
        collection.owningDocument = self
        collection.name = (path as NSString).lastPathComponent
        collection.collectionType = 0
        // The measured factory +[MOCatalogFolderCollection
        // collectionWithName:parent:transient:] adds the new collection to
        // the parent's children; addFolderAtPath: then removes it from the
        // root's children because the family re-parents explicitly.
        rootCollection.children = rootCollection.children.filter { $0 !== collection }
        collection.parent = rootCollection
        if transient {
            collection.addStates(0x40)
        }
        collection.setFolderPath(path)
        folderCollections.append(collection)
        if !transient {
            collection.makePersistable()
        }
        return collection
    }

    /// Measured createChildrenOfFolder:usingPath: (0x1ed450): walks the
    /// path's components under the folder collection - every component
    /// extends the current collection's absolute path and becomes a folder
    /// collection (TRANSIENT except for the last component), the current
    /// collection's children list absorbs it (identity-removed from its old
    /// parent when it was not already contained), the parent's directory
    /// tree gains the child node and the new collection stores it, the
    /// folder's images join, and only the LAST component notifies the
    /// parent.
    public func createChildrenOfFolder(
        _ folder: MOCatalogFolderCollection, usingPath path: String
    ) {
        let components = (path as NSString).pathComponents
        var current = folder
        for component in components {
            let isLast = component.isEqualToPathComponent(
                components.last ?? "")
            current.childrenLoaded = true
            let newPath = ((current.absolutePath ?? "")
                as NSString).appendingPathComponent(component)
            let newFolder = addFolderAtPath(newPath, transient: !isLast)
            newFolder.childrenLoaded = true
            current.childrenLoaded = true
            if !current.children.contains(where: { $0 === newFolder }) {
                newFolder.parent?.children.removeAll { $0 === newFolder }
                current.children.append(newFolder)
            }
            let directoryNode = current.collectionDirectoryNode
            _ = directoryNode?.emplaceChild(newPath, directoryInfo: nil)
            let foundNode = directoryNode?.findNodeForPath(newPath, caseSensitive: false)
            newFolder.collectionDirectoryNode = foundNode
            addImagesToFolder(newFolder)
            current.childrenLoaded = true
            newFolder.childrenLoaded = true
            if isLast {
                notifyParentOf(newFolder)
            }
            current = newFolder
        }
    }

    /// Measured findNode:inCollection: (0x1edaa8): the first DIRECT child
    /// whose absolute path equals the node's path case-insensitively.
    public func findNode(
        _ node: PODirectoryNode, inCollection collection: MOCatalogFolderCollection
    ) -> MOCatalogFolderCollection? {
        guard let nodePath = node.path else { return nil }
        for child in collection.children {
            guard let folder = child as? MOCatalogFolderCollection else { continue }
            if folder.absolutePath?.isEqualToPathComponent(nodePath) == true {
                return folder
            }
        }
        return nil
    }

    /// Measured createCollectionForNode:inCollection:transient:
    /// (0x1edc20): a folder collection for the node's path (the transient
    /// flag as passed), marked children-loaded, re-parented onto the given
    /// collection, linked to a fresh child node of the collection's
    /// directory tree, and fed its images.
    @discardableResult
    public func createCollectionForNode(
        _ node: PODirectoryNode,
        inCollection collection: MOCatalogFolderCollection,
        transient: Bool
    ) -> MOCatalogFolderCollection {
        let nodePath = node.path ?? ""
        let folder = addFolderAtPath(nodePath, transient: transient)
        folder.childrenLoaded = true
        // The measured setParent: (0x1edc8c) is the Core Data RELATIONSHIP
        // write, whose inverse keeps the parent's children consistent - the
        // port maintains that inverse explicitly.
        folder.parent = collection
        if !collection.children.contains(where: { $0 === folder }) {
            collection.children.append(folder)
        }
        if let directoryNode = collection.collectionDirectoryNode {
            let child = directoryNode.emplaceChild(nodePath, directoryInfo: nil)
            folder.collectionDirectoryNode = child
        }
        addImagesToFolder(folder)
        return folder
    }

    /// Measured insertNode:into:transientOnly: (0x1edd10): loads the
    /// collection's children, finds (or transiently creates) the folder
    /// collection for the node, then either persists a LEAF (a transient
    /// leaf outside a transient-only graft additionally becomes
    /// addedByUser and persistable) and feeds its images - returning YES -
    /// or recurses into every child node, ANDing the results.
    @discardableResult
    public func insertNode(
        _ node: PODirectoryNode,
        into collection: MOCatalogFolderCollection,
        transientOnly: Bool
    ) -> Bool {
        loadChildren(of: collection)
        var folder = findNode(node, inCollection: collection)
        if folder == nil {
            folder = createCollectionForNode(
                node, inCollection: collection, transient: true)
        }
        guard let folder = folder else { return false }
        let childNodes = node.children
        if childNodes.isEmpty {
            if folder.isTransient && !transientOnly {
                folder.addedByUser = true
                folder.makePersistable()
            }
            addImagesToFolder(folder)
            return true
        }
        var result = true
        for child in childNodes {
            result = result && insertNode(child, into: folder, transientOnly: transientOnly)
        }
        return result
    }

    /// Measured _loadCatalogFolderHierarchyForNode:collection:
    /// (0x1edf14): nil guards, then a childless node reports YES without
    /// touching anything; otherwise the node's own collection must exist
    /// among the collection's children (findNode:inCollection:) - a missing
    /// one reports NO - and every child node inserts into it, ANDed.
    public func loadCatalogFolderHierarchy(
        forNode node: PODirectoryNode?, collection: MOCatalogFolderCollection?
    ) -> Bool {
        guard let node = node, let collection = collection else { return false }
        loadChildren(of: collection)
        if node.children.isEmpty { return true }
        guard let own = findNode(node, inCollection: collection) else { return false }
        var result = true
        for child in node.children {
            result = result && insertNode(child, into: own, transientOnly: false)
        }
        return result
    }

    /// Measured _createDirectoryTrees: (0x1eea1c): one fresh directory tree
    /// gets every path (case-insensitive, creating); the /Volumes node is
    /// looked up and its child PRUNED from the root's children; the result
    /// is the ROOT node followed by the /Volumes node's children.
    public func createDirectoryTrees(_ paths: Set<String>) -> [PODirectoryNode] {
        let tree = PODirectoryTree()
        for path in paths {
            _ = tree.getOrMakeDirectoryNode(forDirectoryPath: path, caseSensitive: false)
        }
        let volumesNode = tree.getDirectoryNode(
            forDirectoryPath: "/Volumes", caseSensitive: false)
        let rootNode = tree.getDirectoryNode(forDirectoryPath: "/", caseSensitive: false)
        if let rootNode = rootNode,
           let volumesChild = rootNode.findNodeForPath("/Volumes", caseSensitive: false) {
            rootNode.removeChild(volumesChild)
        }
        var result: [PODirectoryNode] = []
        if let rootNode = rootNode {
            result.append(rootNode)
        }
        for volumeChild in volumesNode?.children ?? [] {
            result.append(volumeChild)
        }
        return result
    }

    /// Measured loadCatalogFolderHierarchyForPath: (0x1ee0dc): the
    /// directory tree of the single path (the first of the created trees)
    /// is loaded into the catalog's VOLUME whose absolute path equals
    /// the tree root's path case-insensitively - the volumes are walked
    /// REVERSED (ivar 0x66cb44) and the first match takes the tree
    /// root's FIRST CHILD.
    public func loadCatalogFolderHierarchy(forPath path: String) -> Bool {
        let trees = createDirectoryTrees([path])
        guard let treeRoot = trees.first, let rootPath = treeRoot.path else {
            return false
        }
        let rootPathLower = rootPath.lowercased()
        for volume in volumes.reversed() {
            if volume.absolutePath?.lowercased() == rootPathLower {
                guard let firstChild = treeRoot.children.first else { return false }
                return loadCatalogFolderHierarchy(forNode: firstChild, collection: volume)
            }
        }
        return false
    }

    /// Measured insertPath:into: (0x1ed764): the path is made relative to
    /// the collection's absolute path (a path with the "/" prefix must
    /// carry the collection's path as its prefix; a relative path must
    /// start with the collection's last path component); an EMPTY relative
    /// remainder persists the collection itself and feeds its images; a
    /// real remainder first recurses into every child collection (the
    /// first hit wins) and falls back to createChildrenOfFolder - with
    /// unloaded children the family creates directly.
    @discardableResult
    public func insertPath(_ path: String, into collection: MOCatalogFolderCollection) -> Bool {
        guard let absolutePath = collection.absolutePath else { return false }
        var remainder: String
        if path.hasPathPrefix("/") {
            guard path.hasPathPrefix(absolutePath) else { return false }
            remainder = String(path.dropFirst(absolutePath.count))
        } else {
            let pathComponents = (path as NSString).pathComponents
            guard let first = pathComponents.first else { return false }
            let absoluteComponents = (absolutePath as NSString).pathComponents
            guard let last = absoluteComponents.last,
                  first.isEqualToPathComponent(last) else { return false }
            remainder = String(path.dropFirst((absolutePath as NSString).lastPathComponent.count))
        }
        if !remainder.isEmpty && remainder.first == "/" {
            remainder = String(remainder.dropFirst())
        }
        if remainder.isEmpty {
            if collection.isTransient {
                collection.makePersistable()
            }
            addImagesToFolder(collection)
            notifyParentOf(collection)
            return true
        }
        if collection.childrenLoaded {
            for child in collection.children {
                if let folder = child as? MOCatalogFolderCollection,
                   insertPath(remainder, into: folder) {
                    return true
                }
            }
            createChildrenOfFolder(collection, usingPath: remainder)
            return true
        }
        createChildrenOfFolder(collection, usingPath: remainder)
        return true
    }

    // MARK: - Measured volumes family (0x1ecfe4, 0x1ee314, 0x1ee644,
    // 0x1bc440, 0x1ef260, 0x1ef50c, 0x1efb80, 0x1ef6ac)

    /// Measured volumesFromPaths: (0x1ee314): the volume paths for a set
    /// of folder paths. A path under an already-registered volume is
    /// skipped (the "%@/"-formatted prefix match is the case-insensitive
    /// hasPathPrefix:); a lowercase "/volumes" volume is REPLACED when
    /// a properly-cased "/Volumes" path arrives; "/Volumes/<name>/..."
    /// paths contribute their first THREE components; every other path
    /// contributes the root "/" (CFString 0x5d4760).
    public func volumesFromPaths(_ paths: Set<String>) -> Set<String> {
        var result = Set<String>()
        for path in paths {
            var matched: String? = nil
            for volumePath in result {
                if path.hasPathPrefix("\(volumePath)/") {
                    matched = volumePath
                    break
                }
            }
            if let existing = matched {
                // The measured case-normalization: only a lowercase
                // "/volumes" registration is replaced by a proper-case
                // "/Volumes" path (hasPrefix: is the case-SENSITIVE
                // NSString compare here).
                if existing.hasPrefix("/volumes") && path.hasPrefix("/Volumes") {
                    result.remove(existing)
                } else {
                    continue
                }
            }
            if path.hasPathPrefix("/Volumes/") || path.hasPathPrefix("/volumes/") {
                let components = (path as NSString).pathComponents
                if components.count >= 3 {
                    result.insert(
                        NSString.path(withComponents: Array(components.prefix(3))))
                }
            } else {
                result.insert("/")
            }
        }
        return result
    }

    /// Measured setupVolumes: (0x1ee644): the still-alive existing
    /// volumes are kept; every volume path from volumesFromPaths: not
    /// already covered (an isEqualToPathComponent: match against an
    /// alive volume's absolutePath) becomes a TRANSIENT folder
    /// collection; the list is ordered through sortMountedVolumes and -
    /// only when it differs (isEqualToArray:) - replaces the volumes
    /// array inside a willChange/didChange pair on the "volumes" key
    /// (CFString 0x5f5340).
    public func setupVolumes(_ paths: Set<String>) {
        var alive: [MOCatalogFolderCollection] = []
        for volume in volumes where volume.objectIsAlive() {
            alive.append(volume)
        }
        for path in volumesFromPaths(paths) {
            let covered = alive.contains {
                $0.absolutePath?.isEqualToPathComponent(path) == true
            }
            if !covered {
                let created = addFolderAtPath(path, transient: true)
                alive.append(created)
            }
        }
        let sorted = sortMountedVolumes(alive)
        if volumes != sorted {
            willChangeValue(forKey: "volumes")
            volumes.removeAll()
            volumes.append(contentsOf: sorted)
            didChangeValue(forKey: "volumes")
        }
    }

    /// The mounted-gate check of the measured
    /// NSMutableArray(LibraryAdditions) sortMountedVolumes (0x1bc440):
    /// the original asks the volume's URL for the bound Foundation NSURL
    /// volume key and boolValue's the result. The bind is RESOLVED: the
    /// chained-fixup import ordinal 1336 of the AppCoreShared GOT maps
    /// to _NSURLVolumeIsRemovableKey (dyld_info imports table of the
    /// original arm64 slice) - the gate treats REMOVABLE volumes as
    /// mounted, so non-removable internal volumes join the front group
    /// alongside the missing paths.
    private func mountedGate(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.volumeIsRemovableKey])
        return values?.volumeIsRemovable == true
    }

    /// Measured sortMountedVolumes (0x1bc440): the list is sorted with
    /// compare: (case-insensitive absolutePath, MOFolderCollection
    /// 0x142140) and REVERSED; walking the reversed list from its end
    /// (= forward compare order), a volume whose path is missing on
    /// disk - or whose mounted-gate value is false - joins the front
    /// group first and leaves the scan; the remaining volumes follow
    /// REVERSED; the FIRST volume whose path is the home directory
    /// (the bind at stub 0x43aa5c resolves NSHomeDirectory - its other
    /// call sites, ApplicationPathUtilities iccLibraryPath 0x20aa0 and
    /// RecipesManager loadExpressRecipe 0x22bbd4, build home-relative
    /// paths) moves to the END and the loop stops.
    public func sortMountedVolumes(
        _ list: [MOCatalogFolderCollection]
    ) -> [MOCatalogFolderCollection] {
        var scan = list
        scan.sort { $0.compare($1) == .orderedAscending }
        scan.reverse()
        var keep: [MOCatalogFolderCollection] = []
        let fileManager = FileManager.default
        let home = NSHomeDirectory()
        var index = scan.count - 1
        while index >= 0 {
            let volume = scan[index]
            let path = volume.folderPath ?? ""
            var mounted = fileManager.fileExists(atPath: path)
            if mounted {
                mounted = mountedGate(URL(fileURLWithPath: path))
            }
            if !mounted {
                if !keep.contains(where: { $0 === volume }) {
                    keep.append(volume)
                }
                scan.remove(at: index)
            }
            index -= 1
        }
        index = scan.count - 1
        while index >= 0 {
            let volume = scan[index]
            if !keep.contains(where: { $0 === volume }) {
                keep.append(volume)
            }
            scan.remove(at: index)
            index -= 1
        }
        for (position, volume) in keep.enumerated() {
            if (volume.folderPath ?? "") == home {
                keep.remove(at: position)
                keep.append(volume)
                break
            }
        }
        return keep
    }

    /// The root's non-transient folder collections for the hierarchy
    /// build. The original asks the root MOProjectCollection through
    /// nonTransientFolderCollections (0x15c2c8 ->
    /// folderCollectionsIncludingTransient: 0x15bf68): every
    /// MOCatalogFolderCollection among its collections, excluding the
    /// trash/capture/all-images system collections and - with the flag
    /// NO - the transient ones. The port walks the root's descendants
    /// (the port's root is itself a folder collection, so the walk
    /// skips it the way the original's kind filter did; the registry
    /// holds only folder collections, so the system-collection
    /// exclusions have no port equivalents).
    private func nonTransientFolderCollectionsOfRoot() -> [MOCatalogFolderCollection] {
        var result: [MOCatalogFolderCollection] = []
        var queue: [CollectionBase] = [rootCollection]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            for child in current.children {
                if let folder = child as? MOCatalogFolderCollection,
                   folder !== rootCollection, !folder.isTransient {
                    result.append(folder)
                }
                queue.append(child)
            }
        }
        return result
    }

    /// Measured initializeFoldersHierarchy (0x1ef50c): a fresh path set,
    /// the volumes cleared, then every non-transient folder path of the
    /// root joins the set before _initializeFoldersHierarchy: rebuilds
    /// the volume list and links the trees.
    public func initializeFoldersHierarchy() {
        var paths = Set<String>()
        volumes.removeAll()
        for collection in nonTransientFolderCollectionsOfRoot() {
            if let path = collection.folderPath {
                paths.insert(path)
            }
        }
        _initializeFoldersHierarchy(paths)
    }

    /// Measured _initializeFoldersHierarchy: (0x1ef260): setupVolumes:
    /// rebuilds the volume list, _createDirectoryTrees: builds the
    /// trees, and every UNLINKED volume (walked REVERSED) whose
    /// absolutePath matches a tree's path case-insensitively
    /// (lowercaseString isEqualToString:) takes that tree's node; the
    /// allDescendants call on the volume has its result discarded.
    public func _initializeFoldersHierarchy(_ paths: Set<String>) {
        setupVolumes(paths)
        let trees = createDirectoryTrees(paths)
        for volume in volumes.reversed() {
            if volume.collectionDirectoryNode != nil { continue }
            for tree in trees {
                guard let treePath = tree.path else { continue }
                if treePath.lowercased() == (volume.absolutePath ?? "").lowercased() {
                    volume.collectionDirectoryNode = tree
                    _ = volume.allDescendants()
                    break
                }
            }
        }
    }

    /// Measured insertCollectionIntoRootCollection: (0x1efb80): the
    /// single setParent: onto the root collection; the port maintains
    /// the Core Data relationship's inverse (the root's children)
    /// explicitly, as the graft family does.
    public func insertCollectionIntoRootCollection(
        _ collection: MOCatalogFolderCollection
    ) {
        collection.parent = rootCollection
        if !rootCollection.children.contains(where: { $0 === collection }) {
            rootCollection.children.append(collection)
        }
    }

    /// Measured setupFolders (0x1ef6ac): clears the folder-update skip
    /// flag (setShouldSkipFolderUpdates: NO), fetches the root's
    /// catalog collection (0x442ca0) and discards the result - the
    /// port's root has no catalog collection, so the discarded fetch is
    /// recorded - reseeds the import cache (ivar 0x66cb48) and the
    /// volumes array (ivar 0x66cb44), rebuilds the hierarchy, and
    /// registers the four import/capture notifications on the default
    /// center with observer self and object nil.
    public func setupFolders() {
        shouldSkipFolderUpdates = false
        imagesForPath = [:]
        volumes = []
        initializeFoldersHierarchy()
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(imageImported(_:)),
            name: .poImporterAddedImage, object: nil)
        center.addObserver(
            self, selector: #selector(importSucceeded(_:)),
            name: .poImporterSucceeded, object: nil)
        center.addObserver(
            self, selector: #selector(imageCaptured(_:)),
            name: .imagesCapturedIntoFolder, object: nil)
        center.addObserver(
            self, selector: #selector(imageRelocated(_:)),
            name: .poImageRelocated, object: nil)
    }

    /// The four notification handlers setupFolders registers
    /// (selectors imageImported: selref 0x65aea0, importSucceeded:
    /// 0x6555a0, imageCaptured: 0x6555a8, imageRelocated: 0x6555b0;
    /// names POImporterAddedImageNotifName 0x5f5360, POImporter-
    /// SucceededNotifName 0x5f5380, ImagesCapturedIntoFolderNotifName
    /// 0x5f53a0, POImageRelocatedNotifName 0x5f53c0). The port keeps
    /// the arrival log alongside the measured bodies.
    ///
    /// Measured imageImported: (0x1f0298): the notification's document
    /// (userInfo key "document", CFString 0x5f5440) must share the
    /// catalog's context; the update then runs with
    /// shouldSkipFolderUpdates bracketed YES..NO and the DOCUMENT's
    /// undo manager's registration disabled; the new images come from
    /// the userInfo's "importedImages" (CFString 0x5f5460).
    @objc public func imageImported(_ note: Notification?) {
        receivedNotifications.append("imageImported:")
        guard let note = note,
              let document = note.userInfo?["document"] as? SessionBase,
              document.managedObjectContext == managedObjectContext else { return }
        shouldSkipFolderUpdates = true
        document.undoManager.disableUndoRegistration()
        let images = note.userInfo?["importedImages"] as? [ImageBase] ?? []
        updateFoldersForDocument(document, withNewImages: images)
        document.undoManager.enableUndoRegistration()
        shouldSkipFolderUpdates = false
    }

    /// Measured importSucceeded: (0x1f04b4): a tail-call of
    /// notifyFoldersBatchChange:.
    @objc public func importSucceeded(_ note: Notification?) {
        receivedNotifications.append("importSucceeded:")
        notifyFoldersBatchChange(note)
    }

    /// Measured imageCaptured: (0x1f04b8): imageImported: then the batch
    /// change notification.
    @objc public func imageCaptured(_ note: Notification?) {
        receivedNotifications.append("imageCaptured:")
        imageImported(note)
        notifyFoldersBatchChange(note)
    }

    /// Measured notifyFoldersBatchChange: (0x1f03ec): the notification's
    /// document (userInfo key "document") must share the catalog's
    /// context; "FoldersBatchChangeDidEnd" (CFString 0x5f5420) is then
    /// posted with NO object.
    @objc public func notifyFoldersBatchChange(_ note: Notification?) {
        guard let document = note?.userInfo?["document"] as? SessionBase,
              document.managedObjectContext == managedObjectContext else { return }
        NotificationCenter.default.post(name: .foldersBatchChangeDidEnd, object: nil)
    }

    /// Measured imageRelocated: (0x1eff20): the notification OBJECT (not
    /// userInfo) is the document; the userInfo arrays "images" (CFString
    /// 0x5e92c0), "origPaths" (0x5f53e0) and "newPaths" (0x5f5400) must
    /// be present and equally sized; every relocated image's variants
    /// leave the folder collection of the OLD directory; the update
    /// engine and the folder rebuild follow; the skip flag brackets
    /// YES..NO and the batch change notification ends the handling.
    @objc public func imageRelocated(_ note: Notification?) {
        receivedNotifications.append("imageRelocated:")
        guard let note = note,
              let document = note.object as? SessionBase,
              document.managedObjectContext == managedObjectContext else { return }
        guard let images = note.userInfo?["images"] as? [ImageBase],
              let origPaths = note.userInfo?["origPaths"] as? [String],
              let newPaths = note.userInfo?["newPaths"] as? [String],
              !images.isEmpty,
              images.count == origPaths.count,
              images.count == newPaths.count else { return }
        shouldSkipFolderUpdates = true
        for index in images.indices {
            let directory = (origPaths[index] as NSString).deletingLastPathComponent
            if let folder = findFolderCollectionForPath(directory) {
                folder.removeVariants(images[index].variants)
            }
        }
        updateFoldersForDocument(document, withNewImages: images)
        rebuildFoldersFromRelocatedImages(from: origPaths, to: newPaths)
        shouldSkipFolderUpdates = false
        NotificationCenter.default.post(name: .foldersBatchChangeDidEnd, object: nil)
    }

    /// Measured MODocumentContent findFolderCollectionForPath: (0x1411fc,
    /// inherited by MOCatalog): the context's folderCollectionsForPath:
    /// fetch walked for the first collection that is NOT a
    /// MOTempFolderCollection, IS an MOFolderCollection and isAlive.
    /// The port substitutes the registry (the original's fetch never
    /// returns the root MOProjectCollection - the port's root IS a
    /// folder collection and is skipped; the port has no temp
    /// collections).
    public func findFolderCollectionForPath(_ path: String) -> MOCatalogFolderCollection? {
        for collection in folderCollections {
            guard collection !== rootCollection else { continue }
            if collection.folderPath == path && collection.objectIsAlive() {
                return collection
            }
        }
        return nil
    }

    /// Measured -[MODocumentContent findFolderCollectionExcludingSessionFoldersForPath:]
    /// (0x141444): the context's folderCollectionsForPath: fetch walked
    /// for the first collection that is NOT a MOTempFolderCollection
    /// (classref 0x669958), NOT a MOSessionFolderCollection
    /// (classref 0x669960), IS an MOFolderCollection (classref
    /// 0x669948) and isAlive. The port keeps the registry
    /// substitution of findFolderCollectionForPath: and drops the
    /// session folders through the kind flag.
    public func findFolderCollectionExcludingSessionFolders(
        forPath path: String
    ) -> MOCatalogFolderCollection? {
        for collection in folderCollections {
            guard collection !== rootCollection else { continue }
            if collection.isSessionFolderCollection { continue }
            if collection.folderPath == path && collection.objectIsAlive() {
                return collection
            }
        }
        return nil
    }

    /// Measured -[MODocumentContent findSessionFolderCollectionForPath:]
    /// (0x1416a8): the context's folderCollectionsForPath: fetch
    /// walked for the first collection that IS a
    /// MOSessionFolderCollection (classref 0x669960) and isAlive.
    public func findSessionFolderCollection(
        forPath path: String
    ) -> MOCatalogFolderCollection? {
        for collection in folderCollections {
            guard collection !== rootCollection else { continue }
            if collection.isSessionFolderCollection
                && collection.folderPath == path
                && collection.objectIsAlive() {
                return collection
            }
        }
        return nil
    }

    /// Measured -[MODocumentContent findOrMakeFolderCollectionForPath:]
    /// (0x14138c): findFolderCollectionForPath:, and when nothing is
    /// found a fresh MOFolderCollection row is inserted
    /// (insertNewObjectForEntityNamed:[[MOFolderCollection class]
    /// entityName], classref 0x669948) and given the path through
    /// setFolderPath:. The port substitutes addFolderAtPath: - the
    /// port's creation route that seeds the registry.
    public func findOrMakeFolderCollection(
        forPath path: String
    ) -> MOCatalogFolderCollection {
        if let found = findFolderCollectionForPath(path) {
            return found
        }
        return insertFolderCollection(atPath: path, transient: false)
    }

    /// Measured -[MODocumentContent
    /// findOrMakeFolderCollectionExcludingSessionFoldersForPath:]
    /// (0x1415f0): findFolderCollectionExcludingSessionFoldersForPath:,
    /// and when nothing is found the same MOFolderCollection
    /// insertion + setFolderPath: as the plain findOrMake.
    public func findOrMakeFolderCollectionExcludingSessionFolders(
        forPath path: String
    ) -> MOCatalogFolderCollection {
        if let found = findFolderCollectionExcludingSessionFolders(forPath: path) {
            return found
        }
        return insertFolderCollection(atPath: path, transient: false)
    }

    /// Measured -[MODocumentContent
    /// findOrMakeSessionFolderCollectionForPath:] (0x141814):
    /// findSessionFolderCollectionForPath:, and when nothing is found
    /// a MOSessionFolderCollection row is inserted
    /// (insertNewObjectForEntityNamed:[[MOSessionFolderCollection
    /// class] entityName], classref 0x669960) and given the path
    /// through setFolderPath:. The port creates through
    /// addFolderAtPath: and marks the kind flag.
    public func findOrMakeSessionFolderCollection(
        forPath path: String
    ) -> MOCatalogFolderCollection {
        if let found = findSessionFolderCollection(forPath: path) {
            return found
        }
        let collection = insertFolderCollection(atPath: path, transient: false)
        collection.isSessionFolderCollection = true
        return collection
    }

    /// Measured updateFoldersForDocument:withNewImages: (0x1ef948): the
    /// import cache (ivar 0x66cb48) is cleared and rebuilt keyed by
    /// every new image's location (the port's ImageBase.path stands in
    /// for the original's imageLocation/fullPath chain); every image
    /// path OUTSIDE the document's rootFolder also joins the update
    /// path set; the update engine runs on it; the cache is cleared
    /// again - a one-shot communication channel.
    public func updateFoldersForDocument(
        _ document: SessionBase?, withNewImages images: [ImageBase]
    ) {
        var paths = Set<String>()
        imagesForPath = [:]
        for image in images {
            let path = image.path
            if path.isEmpty { continue }
            if let rootFolder = document?.rootFolder, path.hasPathPrefix(rootFolder) {
                // inside the document root
            } else {
                paths.insert(path)
            }
            imagesForPath[path, default: []].append(image)
        }
        updateFoldersHierarchy(paths)
        imagesForPath = [:]
    }

    /// Measured updateFoldersHierarchy: (0x1eed0c): the one-arg call is
    /// transientOnly NO.
    public func updateFoldersHierarchy(_ paths: Set<String>) {
        updateFoldersHierarchy(paths, transientOnly: false)
    }

    /// Measured updateFoldersHierarchy:transientOnly: (0x1eed14): the
    /// folder-update engine. An empty path set is a no-op. The root's
    /// non-transient folder collections are snapshotted; setupVolumes:
    /// rebuilds the volumes; _createDirectoryTrees: builds the trees;
    /// every volume (walked REVERSED) whose absolute path matches a
    /// tree's path case-insensitively takes that tree: an unlinked
    /// volume gets a fresh PODirectoryNode
    /// (+directoryNodeWithPath:parent:directoryInfo:, classref
    /// 0x675050), a volume whose tree is a LEAF and whose own path has
    /// imported images is re-parented onto the root, made persistable
    /// and fed its images, and every tree child is inserted into the
    /// volume; when the root's folder collections changed, a
    /// willChange/didChange pair on "foldersCollections" (CFString
    /// 0x5e9320) brackets the end.
    public func updateFoldersHierarchy(_ paths: Set<String>, transientOnly: Bool) {
        if paths.isEmpty { return }
        let snapshot = nonTransientFolderCollectionsOfRoot()
        setupVolumes(paths)
        let trees = createDirectoryTrees(paths)
        for volume in volumes.reversed() {
            var matchedTree: PODirectoryNode? = nil
            for tree in trees {
                guard let treePath = tree.path else { continue }
                if treePath.lowercased() == (volume.absolutePath ?? "").lowercased() {
                    matchedTree = tree
                    break
                }
            }
            guard let tree = matchedTree else { continue }
            if volume.collectionDirectoryNode == nil {
                volume.collectionDirectoryNode = PODirectoryNode.directoryNode(
                    path: volume.absolutePath, parent: nil, directoryInfo: nil)
            }
            if tree.children.isEmpty {
                // the matching tree is a leaf: a volume with imported
                // images at its own path is promoted onto the root
                if let volumePath = volume.absolutePath,
                   imagesForPath[volumePath] != nil {
                    volume.parent = rootCollection
                    if !rootCollection.children.contains(where: { $0 === volume }) {
                        rootCollection.children.append(volume)
                    }
                    volume.makePersistable()
                    addImagesToFolder(volume)
                }
            }
            for child in tree.children {
                _ = insertNode(child, into: volume, transientOnly: transientOnly)
            }
        }
        let after = nonTransientFolderCollectionsOfRoot()
        if snapshot != after {
            rootCollection.willChangeValue(forKey: "foldersCollections")
            rootCollection.didChangeValue(forKey: "foldersCollections")
        }
    }

    /// Measured rebuildFoldersFromRelocatedImagesFrom:to: (0x1efbd4):
    /// mismatched array sizes are a no-op; paired old/new paths only
    /// cross folder boundaries; for each such pair the root's folder
    /// collections are walked for the one of the OLD directory and its
    /// directly contained images whose path equals the NEW path - their
    /// variants leave that collection.
    public func rebuildFoldersFromRelocatedImages(
        from fromPaths: [String], to toPaths: [String]
    ) {
        guard fromPaths.count == toPaths.count, !fromPaths.isEmpty else { return }
        for index in fromPaths.indices {
            let fromDir = (fromPaths[index] as NSString).deletingLastPathComponent
            let toDir = (toPaths[index] as NSString).deletingLastPathComponent
            if fromDir.isEqualToPathComponent(toDir) { continue }
            for folder in nonTransientFolderCollectionsOfRoot() {
                guard folder.folderPath?.isEqualToPathComponent(fromDir) == true
                else { continue }
                for image in folder.directlyContainedImagesIncludingTrashed() {
                    if image.path.isEqualToPathComponent(toPaths[index]) {
                        folder.removeVariants(image.variants)
                    }
                }
            }
        }
    }

    /// The folders-include-subfolder-contents flag - the original's
    /// Core Data attribute through MODocumentContent's setter.
    public var foldersIncludeSubfolderContents = false

    /// Measured setFoldersIncludeSubfolderContents: (0x1ef834): the
    /// superclass setter (objc_msgSendSuper2 into MODocumentContent -
    /// the port's stored property) then every volume's
    /// recursivelyReinitializeContent.
    public func setFoldersIncludeSubfolderContents(_ include: Bool) {
        foldersIncludeSubfolderContents = include
        for volume in volumes {
            volume.recursivelyReinitializeContent()
        }
    }

    /// The measured children lazy-load hook: the original's children
    /// getter (0x11d674) calls loadChildren (0x11d358) when the
    /// collection is not loaded and has a directory node; the port's
    /// catalog-side entry points reach the same instance method.
    private func loadChildren(of collection: MOCatalogFolderCollection) {
        collection.loadChildren()
    }
}

/// The measured notification names setupFolders registers (CFString
/// records in AppCoreShared).
public extension Notification.Name {
    /// POImporterAddedImageNotifName (0x5f5360).
    static let poImporterAddedImage = Notification.Name("POImporterAddedImageNotifName")
    /// POImporterSucceededNotifName (0x5f5380).
    static let poImporterSucceeded = Notification.Name("POImporterSucceededNotifName")
    /// ImagesCapturedIntoFolderNotifName (0x5f53a0).
    static let imagesCapturedIntoFolder = Notification.Name("ImagesCapturedIntoFolderNotifName")
    /// POImageRelocatedNotifName (0x5f53c0).
    static let poImageRelocated = Notification.Name("POImageRelocatedNotifName")
    /// FoldersBatchChangeDidEnd (0x5f5420).
    static let foldersBatchChangeDidEnd = Notification.Name("FoldersBatchChangeDidEnd")
    /// POCatalogFolderHasBeenUpdated (0x5e6f80), posted on the main
    /// queue by MOCatalogFolderCollection FSDidChange:flags:'s block.
    static let poCatalogFolderHasBeenUpdated = Notification.Name("POCatalogFolderHasBeenUpdated")
    /// The userInfo key of the post (0x5e6fa0), carrying the folder's
    /// absolutePath.
    static let poCatalogFolderHasBeenUpdatedFolderNameKey = "POCatalogFolderHasBeenUpdatedFolderNameKey"
    /// The folders-list key FSFolderDidChange:'s note carries
    /// (CFString 0x5e7d40).
    static let poFolderDidChangeNotifFoldersListKey = "POFolderDidChangeNotifFoldersListKey"
}
