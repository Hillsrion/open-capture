import XCTest
@testable import AppCoreShared

/// The measured CollectionContent surfaces (milestones 35/38): the
/// sort/refilter family, the owner-notification family and the
/// selection restore.
final class CollectionContentTests: XCTestCase {

    private func makeContent(
        owner: CollectionBase? = nil
    ) -> CollectionContent {
        CollectionContent(links: [], selectedVariantsRowIDs: [],
                          compareVariantsRowIDs: [], owner: owner)
    }

    func testTheSortBranchPicksOnTheOwnerSortOrder() {
        let manual = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        manual.sortOrder = "-"
        let content = makeContent(owner: manual)
        content.sortUsingImageLinkIndexes(nil, andVariantIndexes: nil)
        XCTAssertEqual(content.manualSortDemandCalls, 1,
                       "the '-' sort order rides the manual comparator branch (0x13a360)")
        XCTAssertEqual(content.typedSortDemandCalls, 0)
        let typed = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        typed.sortOrder = SortIDs.defaultSortID
        let content2 = makeContent(owner: typed)
        content2.sortUsingImageLinkIndexes(nil, andVariantIndexes: nil)
        XCTAssertEqual(content2.typedSortDemandCalls, 1,
                       "any other id rides the SortIDs descriptor branch (0x46d980)")
        XCTAssertEqual(content2.manualSortDemandCalls, 0)
    }

    func testResortSkipsTheEmptySurfaces() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let content = makeContent(owner: owner)
        content.resort()
        XCTAssertEqual(content.resortCalls, 2,
                       "the init tail's resort (0x133a38) ran first; the explicit call records again")
        XCTAssertTrue(owner.atWillKeys.isEmpty,
                      "the empty imageLinks accessor count skips the whole body (0x13a5c0)")
        XCTAssertEqual(content.manualSortDemandCalls + content.typedSortDemandCalls, 0,
                       "the skip path never demands the sort")
    }

    func testResortNotifiesTheOwnerKeysWhenPopulated() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let content = makeContent(owner: owner)
        content.imageLinksAccessor?.indexes.insert(0)
        content.unfilteredVariantsAccessor?.indexes.insert(0)
        content.filteredVariantsAccessor?.indexes.insert(0)
        content.resort()
        XCTAssertEqual(owner.atWillKeys,
                       ["imageLinks", "unfilteredVariants", "resultingVariants"],
                       "the ownerWillChange triple rides the owner keys (0x459900)")
        XCTAssertEqual(content.manualSortDemandCalls + content.typedSortDemandCalls, 1,
                       "the sort demand records inside the bracket")
    }

    func testTheSelectionRestoreAndKeyNotifications() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        // The measured setSelectedVariantsWithRowIDs: (0x13f878)
        // rides the BASE indexOfRowID: over the accessor's own
        // index set - the real items resolve the rowID.
        built.content.setSelectedVariantsWithRowIDs([Int64(bitPattern: 310)])
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 1),
                       "the rowID set rebuilds the selected indexes (0x13f878)")
        XCTAssertEqual(owner.valueWillKeys, ["selectedVariants"],
                       "the rebuild rides setSelectedIndexes: - the will bracket fired")
        XCTAssertEqual(owner.valueDidKeys, ["selectedVariants"])
        built.content.selectedVariantsWillChange()
        built.content.selectedVariantsDidChange()
        built.content.compareVariantsWillChange()
        built.content.compareVariantsDidChange()
        XCTAssertEqual(owner.valueWillKeys,
                       ["selectedVariants", "selectedVariants", "compareVariants"],
                       "the selected/compare notifications ride the owner keys (0x1399c4/0x139b3c)")
        XCTAssertEqual(owner.valueDidKeys,
                       ["selectedVariants", "selectedVariants", "compareVariants"])
        // The notifications gate on ownerChangeNotificationsEnabled
        // (the measured 0x1397fc law).
        built.content.ownerChangeNotificationsEnabled = false
        built.content.selectedVariantsWillChange()
        XCTAssertEqual(owner.valueWillKeys.count, 3,
                       "a disabled gate swallows the notification")
    }

    func testRefilterRecordsTheOwnerDemands() {
        let owner = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let content = makeContent(owner: owner)
        content.refilter()
        XCTAssertEqual(content.refilterCalls, 2,
                       "the init tail's refilter (0x133a40) ran first; the explicit call records again")
        content.resort()
        XCTAssertEqual(content.resortCalls, 2,
                       "the init tail's resort plus the explicit call")
    }

    func testTheInitRestoresTheNotificationsFlag() {
        let content = makeContent()
        XCTAssertTrue(content.ownerChangeNotificationsEnabled,
                      "the designated init restores the notifications at the end (0x133a4c)")
    }

    // MARK: - The item build and the count/index family (milestone 39)

    /// The measured fixture shape: a link (rowid 101) whose image
    /// (rowid 201) carries two variants (rowids 301 and 302, the
    /// variant indexes 0 and 1) - the walk builds one item per
    /// variant.
    private func makeBuiltContent(
        owner: CollectionBase? = nil,
        collapsed: Bool = false,
        selected: Set<Int64> = [],
        compare: Set<Int64> = []
    ) -> (content: CollectionContent, link: FixtureContentLink,
          image: FixtureContentImage, variants: [FixtureContentVariant]) {
        let link = FixtureContentLink(rowid: 101)
        let image = FixtureContentImage(rowid: 201)
        let variantA = FixtureContentVariant(rowid: 301, index: 0)
        let variantB = FixtureContentVariant(rowid: 302, index: 1)
        image.itemVariants = [variantA, variantB]
        image.itemPick = variantA
        link.itemImage = image
        let holder: FixtureContentOwnerCollection? = collapsed
            ? FixtureContentOwnerCollection(uuid: UUID().uuidString, context: nil) : nil
        if let holder {
            holder.collapsedImages = [201]
            link.itemCollection = holder
        }
        let content = CollectionContent(
            links: [link], selectedVariantsRowIDs: selected,
            compareVariantsRowIDs: compare, owner: owner)
        return (content, link, image, [variantA, variantB])
    }

    func testTheBuildCreatesOneItemPerVariant() {
        let built = makeBuiltContent()
        XCTAssertEqual(built.content.items.count, 2,
                       "the per-link walk appends one item per variant (0x133668)")
        XCTAssertEqual(built.content.items[0].data,
                       [101, 201, 301, 0],
                       "data = the link rowid, the image rowid, the variant rowid, the variant index")
        XCTAssertEqual(built.content.items[1].data, [101, 201, 302, 1])
        XCTAssertEqual(built.content.imageLinkObjectsByRowID[101] as? FixtureContentLink,
                       built.link)
        XCTAssertEqual(built.content.imageObjectsByRowID[201] as? FixtureContentImage,
                       built.image)
        XCTAssertEqual(built.content.variantObjectsByRowID[302] as? FixtureContentVariant,
                       built.variants[1])
    }

    func testTheExpandedImageCarriesNoMarks() {
        let built = makeBuiltContent()
        XCTAssertEqual(built.content.items[0].marks, 0)
        XCTAssertEqual(built.content.items[1].marks, 0,
                       "an expanded image never takes the 0x80 mark")
    }

    func testTheCollapsedImageMarksTheLaterItems() {
        let built = makeBuiltContent(collapsed: true)
        XCTAssertEqual(built.content.items[0].marks, 0,
                       "the first item rides the still-set all-matched flag (0x133640)")
        XCTAssertEqual(built.content.items[1].marks, 0x80,
                       "the dropped flag (no filter context here) marks the later items 0x80")
        XCTAssertTrue(built.content.items[1].hasMarks(0x80))
    }

    func testTheSelectionAndCompareWalks() {
        let built = makeBuiltContent(
            selected: [302], compare: [301])
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 1),
                       "the selected rowID set rebuilds the item-index selection (0x13372c)")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.compareVariantsList
            .compactMap { ($0 as? FixtureContentVariant)?.rowid },
                       [301],
                       "the compare rowID set collects the variant objects (0x13378c)")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.setCompareVariantsCalls, 1,
                       "the init tail hands the list to setCompareVariants: (0x462be0)")
    }

    func testTheAccessorIndexesAndTheIdentityMap() {
        let built = makeBuiltContent()
        XCTAssertEqual(built.content.imageLinksAccessor?.indexes, IndexSet(integer: 0),
                       "the imageLinks accessor gains the first item index of the link (0x133570)")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<2),
                       "the tail unions the full item range onto the variants accessors")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<2))
        XCTAssertNil(built.content.unfilteredVariantsAccessor?.map,
                     "the full-range index set is the identity - updateMap frees the map (0x13bc10)")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.mapCapacity, 0)
    }

    func testUpdateMapMaterializesTheSparseIndexSet() {
        let built = makeBuiltContent()
        built.content.unfilteredVariantsAccessor?.indexes = IndexSet(integer: 1)
        built.content.unfilteredVariantsAccessor?.updateMap()
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.map, [1],
                       "the map is the index set materialized (getIndexes:, 0x44c180)")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.mapCapacity, 1)
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.count(), 1,
                       "the accessor count is its index-set count (0x13be5c)")
    }

    func testTheMissingVariantErrorPath() {
        let link = FixtureContentLink(rowid: 101)
        link.itemImage = FixtureContentImage(rowid: 201)
        let content = CollectionContent(
            links: [link], selectedVariantsRowIDs: [], compareVariantsRowIDs: [],
            owner: nil)
        XCTAssertEqual(content.missingVariantErrorCount, 1,
                       "a link whose image has no variants rides the error path (0x1337d8)")
        XCTAssertTrue(content.items.isEmpty)
        XCTAssertTrue(content.imageLinksAccessor?.indexes.isEmpty ?? false)
    }

    func testIndexOfRowIdFamily() {
        let built = makeBuiltContent()
        XCTAssertEqual(built.content.indexOfVariantWithRowId(302), 1,
                       "the type-2 search rides the prototype equality over data[2] (0x1343c4)")
        XCTAssertEqual(built.content.indexOfRowId(101, type: 0, indexes: nil), 0)
        XCTAssertEqual(built.content.indexOfRowId(201, type: 1, indexes: nil), 0,
                       "both items share the image rowid - the first hit answers")
        XCTAssertEqual(built.content.indexOfRowId(nil, type: 2, indexes: nil), NSNotFound,
                       "a nil rowid answers NSNotFound (0x134414)")
        XCTAssertEqual(built.content.indexOfRowId(999, type: 2, indexes: nil), NSNotFound)
        XCTAssertEqual(
            built.content.indexOfRowId(302, type: 2, indexes: IndexSet(integer: 0)),
            NSNotFound,
            "the index-set restriction intersects the found index (indexOfIndex:, 0x44f340)")
        XCTAssertEqual(
            built.content.indexOfRowId(302, type: 2, indexes: IndexSet(integer: 1)), 1)
        XCTAssertEqual(
            built.content.indexOfRowId(101, type: 0, indexes: IndexSet(integer: 1)), 1,
            "the non-2 types ride the block search over data[type] (0x13441c)")
    }

    func testTheCountAndRowIDSurfaces() {
        let built = makeBuiltContent()
        XCTAssertEqual(built.content.count(), 2)
        XCTAssertEqual(built.content.rowID(at: 1, type: 2, map: nil), 302)
        XCTAssertEqual(built.content.rowID(at: 0, type: 2, map: [1, 0]), 302,
                       "the map translates the sequence position (the raw C load, 0x134580)")
        XCTAssertNil(built.content.rowID(at: 5, type: 2, map: nil))
        XCTAssertEqual(built.content.rowIDs(at: IndexSet(integersIn: 0..<2), type: 2, map: nil),
                       [301, 302])
        XCTAssertTrue(
            built.content.rowIDs(at: IndexSet(integer: 5), type: 2, map: nil).isEmpty,
            "the out-of-range entries skip (the bounds check, 0x1346fc)")
    }

    func testTheObjectResolutionSurfaces() {
        let built = makeBuiltContent()
        XCTAssertEqual(built.content.object(at: 0, type: 2, map: nil) as? FixtureContentVariant,
                       built.variants[0])
        XCTAssertEqual(built.content.object(at: 1, type: 0, map: nil) as? FixtureContentLink,
                       built.link,
                       "the type-0 surface resolves the imageInCollection rowid")
        XCTAssertEqual(built.content.object(at: 1, type: 1, map: nil) as? FixtureContentImage,
                       built.image)
        XCTAssertNil(built.content.object(at: 5, type: 2, map: nil),
                     "the out-of-bounds check answers nil (0x1347c8)")
        XCTAssertEqual(built.content.objects(at: IndexSet(integersIn: 0..<2), type: 2, map: nil)
            .compactMap { ($0 as? FixtureContentVariant)?.rowid },
                       [301, 302])
        XCTAssertEqual(built.content.classTableLookups[2], 2,
                       "the class-table lookups record per resolution (0x68e0e0)")
    }

    func testTheFastEnumerationStateMachine() {
        let built = makeBuiltContent()
        let indexes = IndexSet(integersIn: 0..<5)
        var state = NSFastEnumerationState(
            state: 0, itemsPtr: nil, mutationsPtr: nil,
            extra: (0, 0, 0, 0, 0))
        let raw = UnsafeMutablePointer<AnyObject?>.allocate(capacity: 2)
        defer { raw.deallocate() }
        let buffer = AutoreleasingUnsafeMutablePointer<AnyObject?>(raw)
        let first = built.content.countByEnumerating(
            &state, objects: buffer, count: 2, indexes: indexes, type: 2)
        XCTAssertEqual(first, 2, "the first pass fills the capacity")
        XCTAssertEqual((buffer[0] as? FixtureContentVariant)?.rowid, 301)
        XCTAssertEqual((buffer[1] as? FixtureContentVariant)?.rowid, 302)
        XCTAssertEqual(state.state, 2)
        XCTAssertEqual(Int(state.extra.0), 2, "the resume point rides extra[0]")
        let second = built.content.countByEnumerating(
            &state, objects: buffer, count: 2, indexes: indexes, type: 2)
        XCTAssertEqual(second, 2, "the out-of-range indexes resolve to nil entries")
        XCTAssertNil(buffer[0])
        XCTAssertEqual(state.state, 4)
        let third = built.content.countByEnumerating(
            &state, objects: buffer, count: 2, indexes: indexes, type: 2)
        XCTAssertEqual(third, 1)
        XCTAssertEqual(state.state, 5, "state.state accumulates the returned totals")
        let done = built.content.countByEnumerating(
            &state, objects: buffer, count: 2, indexes: indexes, type: 2)
        XCTAssertEqual(done, 0, "the enumeration ends when state.state reaches the set count")
        let empty = built.content.countByEnumerating(
            &state, objects: buffer, count: 2, indexes: [], type: 2)
        XCTAssertEqual(empty, 0, "an empty index set answers 0 (0x1349b4)")
    }

    func testTheItemClassLaws() {
        let item = CollectionContentItem()
        item.data = [101, 201, 302, 1]
        item.marks = 0x80
        let twin = CollectionContentItem()
        twin.data = [999, 888, 302, 7]
        XCTAssertEqual(item, twin,
                       "isEqual: rides data[2] alone (0x133090)")
        XCTAssertEqual(item.hash, 302, "hash is the raw data[2] value (0x1330f8)")
        XCTAssertTrue(item.hasMarks(0x80))
        XCTAssertFalse(item.hasMarks(0x01))
        XCTAssertEqual(item.entry(ofType: 0), 101,
                       "entryOfType: answers the raw slot (0x133074)")
        XCTAssertTrue(item.description.contains("variant=302"),
                      "description prints the measured format (0x133100)")
        XCTAssertNotEqual(item, CollectionContentItem(),
                          "a different data[2] is not equal")
    }

    // MARK: - The add family (milestone 40)

    func testAddImageLinkIsTheSingleElementTrampoline() {
        let content = makeContent()
        content.addImageLink(nil)
        XCTAssertEqual(content.addImageLinksCalls, 0,
                       "a nil link is the no-op (0x134ac4)")
        let link = FixtureContentLink(rowid: 101)
        let image = FixtureContentImage(rowid: 201)
        let variant = FixtureContentVariant(rowid: 301, index: 0)
        image.itemVariants = [variant]
        link.itemImage = image
        content.addImageLink(link)
        XCTAssertEqual(content.addImageLinksCalls, 1,
                       "the single-element wrap forwards to addImageLinks: (0x134b10)")
    }

    func testAddImageLinksEarlyExitsOnTheEmptyBatch() {
        let content = makeContent()
        content.addImageLinks([])
        XCTAssertEqual(content.addImageLinksCalls, 1)
        XCTAssertTrue(content.items.isEmpty)
        XCTAssertEqual(content.mutations, 0,
                       "the empty batch never touches the mutation counter")
    }

    func testAddImageLinksBuildsAndRoutesTheNewItems() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeBuiltContent(owner: owner)
        XCTAssertEqual(built.content.mutations, 0)
        let link = FixtureContentLink(rowid: 102)
        let image = FixtureContentImage(rowid: 202)
        let variantA = FixtureContentVariant(rowid: 303, index: 0)
        let variantB = FixtureContentVariant(rowid: 304, index: 1)
        image.itemVariants = [variantA, variantB]
        link.itemImage = image
        built.content.addImageLinks([link])
        XCTAssertEqual(built.content.items.count, 4,
                       "the walk appends one item per variant")
        XCTAssertEqual(built.content.items[2].data, [102, 202, 303, 0])
        XCTAssertEqual(built.content.items[3].data, [102, 202, 304, 1])
        XCTAssertEqual(built.content.items[2].marks & 3, 0,
                       "the transient routing bits clear after the walk (0x135fa4)")
        XCTAssertEqual(built.content.mutations, 1,
                       "the insertion bumps the mutation counter (0x1357d4)")
        XCTAssertEqual(built.content.variantObjectsByRowID[303] as? FixtureContentVariant,
                       variantA)
        XCTAssertEqual(built.content.imageLinksAccessor?.indexes,
                       IndexSet([0, 2]),
                       "the imageLinks accessor gains the new group start")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<4),
                       "with no unfilter predicate every new item is an unfiltered variant (the alias)")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<4))
        XCTAssertNil(built.content.unfilteredVariantsAccessor?.map,
                     "the full-range identity keeps the map nil")
        XCTAssertEqual(owner.atWillKeys,
                       ["imageLinks", "unfilteredVariants", "resultingVariants"],
                       "the insertion brackets fire over the owner keys (change 2)")
        XCTAssertEqual(owner.atDidKeys,
                       ["resultingVariants", "unfilteredVariants", "imageLinks"],
                       "the did-brackets mirror in the reverse order (0x1359c4..0x1359e8)")
    }

    func testAddImageLinksInsertsSortedInTheMiddle() {
        let built = makeBuiltContent(selected: [302])
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 1))
        let link = FixtureContentLink(rowid: 102)
        let image = FixtureContentImage(rowid: 202)
        let variant = FixtureContentVariant(rowid: 299, index: 0)
        image.itemVariants = [variant]
        link.itemImage = image
        built.content.addImageLinks([link])
        XCTAssertEqual(built.content.items.map { $0.data[2] }, [299, 301, 302],
                       "the rowid-ascending search inserts before the higher rowids")
        XCTAssertEqual(built.content.imageLinksAccessor?.indexes,
                       IndexSet([0, 1]),
                       "the existing link start shifts to 1; the new group starts at 0")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3))
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 2),
                       "the internal selection shifts with the filtered insertion ranges (0x1361dc)")
    }

    func testAddImageLinksSkipsTheLinklessVariants() {
        let built = makeBuiltContent()
        let empty = FixtureContentLink(rowid: 109)
        empty.itemImage = FixtureContentImage(rowid: 209)
        let link = FixtureContentLink(rowid: 102)
        let image = FixtureContentImage(rowid: 202)
        let variant = FixtureContentVariant(rowid: 303, index: 0)
        image.itemVariants = [variant]
        link.itemImage = image
        built.content.addImageLinks([empty, link])
        XCTAssertEqual(built.content.items.count, 3,
                       "a link with no variants contributes no items")
        XCTAssertEqual(built.content.items[2].data[0], 102)
    }

    func testTheAddMarksLawOnCollapsedImages() {
        let built = makeBuiltContent(collapsed: true)
        let link = FixtureContentLink(rowid: 102)
        let image = FixtureContentImage(rowid: 202)
        let variantA = FixtureContentVariant(rowid: 303, index: 0)
        let variantB = FixtureContentVariant(rowid: 304, index: 1)
        image.itemVariants = [variantA, variantB]
        link.itemImage = image
        let holder = FixtureContentOwnerCollection(uuid: UUID().uuidString, context: nil)
        holder.collapsedImages = [202]
        link.itemCollection = holder
        built.content.addImageLinks([link])
        XCTAssertEqual(built.content.items[2].marks & 0x80, 0,
                       "the first item of the collapsed image rides the still-set flag")
        XCTAssertEqual(built.content.items[3].marks & 0x80, 0x80,
                       "the later items of the collapsed image take the 0x80 mark")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<4).subtracting(IndexSet(integer: 3)),
                       "the 0x80-marked item never routes to the filtered surface (the 0x81 test)")
    }

    func testBinarySearchingInsertionIndexSnapsToTheLinkStart() {
        let linkA = FixtureContentLink(rowid: 101)
        let imageA = FixtureContentImage(rowid: 201)
        imageA.itemVariants = [FixtureContentVariant(rowid: 300, index: 0),
                               FixtureContentVariant(rowid: 310, index: 1)]
        linkA.itemImage = imageA
        let linkB = FixtureContentLink(rowid: 102)
        let imageB = FixtureContentImage(rowid: 202)
        imageB.itemVariants = [FixtureContentVariant(rowid: 320, index: 0)]
        linkB.itemImage = imageB
        let content = CollectionContent(
            links: [linkA, linkB], selectedVariantsRowIDs: [], compareVariantsRowIDs: [],
            owner: nil)
        XCTAssertEqual(content.imageLinksAccessor.indexes, IndexSet([0, 2]))
        XCTAssertEqual(
            content.binarySearchingInsertionIndex(
                in: 0, length: 3, forVariantWithRowID: 305, usingSortDescriptors: nil),
            0,
            "a mid-group hit snaps DOWN to the enclosing link start (0x44f300)")
        XCTAssertEqual(
            content.binarySearchingInsertionIndex(
                in: 0, length: 3, forVariantWithRowID: 315, usingSortDescriptors: nil),
            2,
            "a hit past the group snaps to the next link start")
        XCTAssertEqual(
            content.binarySearchingInsertionIndex(
                in: 0, length: 3, forVariantWithRowID: 330, usingSortDescriptors: nil),
            3,
            "a hit at the end does not snap - the append case (the b.ls at 0x139ebc)")
        XCTAssertEqual(content.binarySearchDemandCalls, 3)
        XCTAssertEqual(content.compareVariantDemandCalls, 3,
                       "the metadata comparison demand records per search (0x444140)")
    }

    // MARK: - The remove family (milestone 40)

    /// The measured two-link fixture: linkA (rowid 101, image 201,
    /// variants 300/310) and linkB (rowid 102, image 202, variant
    /// 320) - the items [300, 310, 320] with the link starts {0, 2}.
    private func makeTwoLinkContent(
        owner: CollectionBase? = nil,
        selected: Set<Int64> = [],
        compare: Set<Int64> = []
    ) -> (content: CollectionContent, linkA: FixtureContentLink, linkB: FixtureContentLink,
          imageA: FixtureContentImage, imageB: FixtureContentImage) {
        let linkA = FixtureContentLink(rowid: 101)
        let imageA = FixtureContentImage(rowid: 201)
        let variantA1 = FixtureContentVariant(rowid: 300, index: 0)
        let variantA2 = FixtureContentVariant(rowid: 310, index: 1)
        imageA.itemVariants = [variantA1, variantA2]
        imageA.itemPick = variantA1
        linkA.itemImage = imageA
        let linkB = FixtureContentLink(rowid: 102)
        let imageB = FixtureContentImage(rowid: 202)
        let variantB1 = FixtureContentVariant(rowid: 320, index: 0)
        imageB.itemVariants = [variantB1]
        imageB.itemPick = variantB1
        linkB.itemImage = imageB
        let content = CollectionContent(
            links: [linkA, linkB], selectedVariantsRowIDs: selected,
            compareVariantsRowIDs: compare, owner: owner)
        return (content, linkA, linkB, imageA, imageB)
    }

    func testRemoveImageLinkIsTheTrampoline() {
        let built = makeBuiltContent()
        built.content.removeImageLink(nil)
        XCTAssertEqual(built.content.removeImageLinksCalls, 0,
                       "a nil link is the no-op (0x13627c)")
        XCTAssertEqual(built.content.items.count, 2)
        let mutationsBefore = built.content.mutations
        built.content.removeImageLink(built.link)
        XCTAssertEqual(built.content.removeImageLinksCalls, 1,
                       "the single-element array wraps and removeImageLinks: runs")
        XCTAssertTrue(built.content.items.isEmpty,
                       "the wrapped link removes its whole group")
        XCTAssertEqual(built.content.mutations, mutationsBefore + 1,
                       "the removal bumps the mutation counter")
    }

    func testRemoveImageLinksRemovesTheLastLinkGroup() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        XCTAssertEqual(built.content.imageLinksAccessor?.indexes, IndexSet([0, 2]))
        let mutationsBefore = built.content.mutations
        built.content.removeImageLinks([built.linkB])
        XCTAssertEqual(built.content.items.map { $0.data[2] }, [300, 310],
                       "the last group's items drop (removeObjectsAtIndexes:)")
        XCTAssertEqual(built.content.imageLinksAccessor?.indexes, IndexSet(integer: 0),
                       "the link start drops from the accessor (the sp+0x28 set)")
        XCTAssertEqual(built.content.imageLinksAccessor?.map, [0],
                       "the sparse accessor map materializes (count 1 against 2 items, 0x13bbb4)")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<2))
        XCTAssertNil(built.content.unfilteredVariantsAccessor?.map,
                     "the full-range identity keeps the unfiltered map nil")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<2))
        XCTAssertEqual(built.content.mutations, mutationsBefore + 1,
                       "the removal bumps the mutation counter")
        XCTAssertEqual(owner.atWillKeys,
                       ["imageLinks", "unfilteredVariants", "resultingVariants"],
                       "the removal brackets fire over the owner keys (change 3)")
        XCTAssertEqual(owner.atDidKeys,
                       ["resultingVariants", "unfilteredVariants", "imageLinks"],
                       "the did-brackets mirror in the reverse order")
        XCTAssertTrue(owner.valueWillKeys.isEmpty,
                      "an unchanged selection never issues the selected-variant notifications")
    }

    func testRemoveImageLinksShiftsTheSurvivorsAndTheSelection() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner, selected: [310])
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 1))
        built.content.removeImageLinks([built.linkA])
        XCTAssertEqual(built.content.items.map { $0.data[2] }, [320],
                       "the surviving group remains")
        XCTAssertEqual(built.content.imageLinksAccessor?.indexes, IndexSet(integer: 0),
                       "the survivor's link start shifts down by the removed width (the 0x136f78 block)")
        XCTAssertNil(built.content.imageLinksAccessor?.map,
                     "the equal counts free the map back to the identity")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes, IndexSet(integer: 0))
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes, IndexSet(),
                       "the selected variant left with its group - the recalculation drops it (0x43c140)")
        XCTAssertEqual(owner.valueWillKeys, ["selectedVariants"],
                       "the selection count drop issues selectedVariantsWillChange (0x460960)")
        XCTAssertEqual(owner.valueDidKeys, ["selectedVariants"],
                       "the replacement issues selectedVariantsDidChange (0x460940)")
    }

    func testTheCompareVariantsPruneOnRemoval() {
        let built = makeTwoLinkContent(compare: [300])
        let variantA1 = built.imageA.itemVariants[0] as? FixtureContentVariant
        variantA1?.itemImage = built.imageA
        XCTAssertEqual(built.content.filteredVariantsAccessor?.compareVariantsList.count, 1)
        let callsBefore = built.content.filteredVariantsAccessor?.setCompareVariantsCalls ?? 0
        built.content.removeImageLinks([built.linkA])
        XCTAssertTrue(built.content.filteredVariantsAccessor?.compareVariantsList.isEmpty ?? false,
                      "the removed image's variant leaves the compare list (the NSSet minus)")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.setCompareVariantsCalls,
                       callsBefore + 1,
                       "the pruned list hands back to setCompareVariants: (0x136ea8)")
    }

    func testRemoveAllImageLinksWipesTheSurfaces() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner, selected: [310], compare: [300])
        let variantA1 = built.imageA.itemVariants[0] as? FixtureContentVariant
        variantA1?.itemImage = built.imageA
        let mutationsBefore = built.content.mutations
        built.content.removeAllImageLinks()
        XCTAssertTrue(built.content.items.isEmpty,
                      "removeAllObjects empties the item store")
        XCTAssertEqual(built.content.mutations, mutationsBefore + 1)
        XCTAssertTrue(built.content.imageLinksAccessor?.indexes.isEmpty ?? false)
        XCTAssertTrue(built.content.unfilteredVariantsAccessor?.indexes.isEmpty ?? false)
        XCTAssertTrue(built.content.filteredVariantsAccessor?.indexes.isEmpty ?? false)
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes, IndexSet(),
                       "the internal selection wipes with the filtered accessor")
        XCTAssertTrue(built.content.filteredVariantsAccessor?.compareVariantsList.isEmpty ?? false,
                      "the compare list resets to the empty array literal (0x5b6ec8)")
        XCTAssertEqual(owner.atWillKeys,
                       ["imageLinks", "unfilteredVariants", "resultingVariants"],
                       "the three full-range removal brackets fire")
        XCTAssertEqual(owner.atDidKeys,
                       ["resultingVariants", "unfilteredVariants", "imageLinks"])
        XCTAssertEqual(owner.valueWillKeys, ["selectedVariants", "compareVariants"],
                       "the non-empty selection issues the change bracket before the wipe, "
                            + "then the compare reset brackets (the measured setCompareVariants: ride, 0x13735c)")
        XCTAssertEqual(owner.valueDidKeys, ["selectedVariants", "compareVariants"])
        // The empty-content early return (0x13709c).
        let emptyOwner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let empty = CollectionContent(links: [], selectedVariantsRowIDs: [],
                                      compareVariantsRowIDs: [], owner: emptyOwner)
        empty.removeAllImageLinks()
        XCTAssertTrue(emptyOwner.atWillKeys.isEmpty,
                      "empty items return before any bracket fires")
    }

    // MARK: - The expand/collapse pair (milestone 41)

    func testCollapseMarksTheGroupBehindTheFirstMatch() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        built.content.collapseImageLink(at: 0)
        XCTAssertEqual(built.content.items[0].marks & 0x80, 0,
                       "the first item stays visible - the still-set all-matched flag (0x137850)")
        XCTAssertEqual(built.content.items[1].marks & 0x80, 0x80,
                       "the flag dropped on the match - the later item collapses (0x137870)")
        XCTAssertEqual(built.content.items[2].marks & 0x80, 0,
                       "the other link's item never takes the mark")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes, IndexSet([0, 2]),
                       "the collapsed item leaves the filtered surface (the constant-false block)")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.map, [0, 2],
                       "the sparse map materializes")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "the unfiltered surface never changes in the collapse")
        XCTAssertEqual(owner.atWillKeys, ["resultingVariants"],
                       "the removal bracket rides the owner's filtered key (change 3)")
        XCTAssertEqual(owner.atDidKeys, ["resultingVariants"])
    }

    func testTheCollapseSelectionLaws() {
        // The selected variant itself collapses - the count-drop branch.
        let dropping = makeTwoLinkContent(selected: [310])
        XCTAssertEqual(dropping.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 1))
        let dropOwner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        // rebuild with the recorder to observe the notifications
        let withRecorder = makeTwoLinkContent(owner: dropOwner, selected: [310])
        withRecorder.content.collapseImageLink(at: 0)
        XCTAssertEqual(withRecorder.content.filteredVariantsAccessor?.selectedIndexes, IndexSet(),
                       "the selected member inside the removed range leaves the selection (the window drop)")
        XCTAssertEqual(dropOwner.valueDidKeys, ["selectedVariants"],
                       "the count drop issues selectedVariantsDidChange (0x13de48)")
        // A selected member ABOVE the removed range - the silent lastIndex branch.
        let above = makeTwoLinkContent(selected: [320])
        above.content.collapseImageLink(at: 0)
        XCTAssertEqual(above.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 1),
                       "the member above the removed rank shifts down silently (0x13df0c)")
        // A selected member BELOW the removed range - untouched.
        let below = makeTwoLinkContent(selected: [300])
        below.content.collapseImageLink(at: 0)
        XCTAssertEqual(below.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 0),
                       "the member below the removed range keeps its rank")
        _ = dropping
    }

    func testExpandRestoresTheGroupAndShiftsTheSelection() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner, selected: [320])
        built.content.collapseImageLink(at: 0)
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 1))
        built.content.expandImageLink(at: 0)
        XCTAssertEqual(built.content.items[1].marks, 0,
                       "the expand clears the 0x80 mark over the whole group (marks &= 0x7f)")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "the expanded item rejoins the filtered surface (the include block)")
        XCTAssertNil(built.content.filteredVariantsAccessor?.map,
                     "the full-range identity frees the map")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 2),
                       "the insertion shifts the selection up past the restored rank (0x13df34)")
        XCTAssertEqual(owner.atWillKeys,
                       ["resultingVariants", "resultingVariants"],
                       "the collapse removal then the expand insertion ride the filtered key")
        XCTAssertEqual(owner.atDidKeys,
                       ["resultingVariants", "resultingVariants"])
    }

    func testTheVariantsChangedEngineRankLaws() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        built.content.filteredVariantsAccessor?.indexes = IndexSet([0, 2])
        built.content.filteredVariantsAccessor?.updateMap()
        // The add path: the rank is the count of members strictly below.
        built.content.filteredVariantsAccessor?.variantsChanged(
            atItemIndexes: IndexSet(integer: 1), forKey: "resultingVariants",
            includeItemIndexInFilter: { _ in true })
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "the absent included index joins at its below-count rank (0x13d70c)")
        XCTAssertNil(built.content.filteredVariantsAccessor?.map)
        XCTAssertEqual(owner.atWillKeys, ["resultingVariants"],
                       "the insertion bracket fires (change 2)")
        // The remove path: the rank is the member's own position.
        built.content.filteredVariantsAccessor?.variantsChanged(
            atItemIndexes: IndexSet(integer: 1), forKey: "resultingVariants",
            includeItemIndexInFilter: { _ in false })
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes, IndexSet([0, 2]),
                       "the contained excluded index leaves (indexOfIndex: answers the rank)")
        XCTAssertEqual(owner.atWillKeys, ["resultingVariants", "resultingVariants"],
                       "the removal bracket fires over the same key")
        // The two no-op combinations change nothing.
        built.content.filteredVariantsAccessor?.variantsChanged(
            atItemIndexes: IndexSet(integer: 0), forKey: "resultingVariants",
            includeItemIndexInFilter: { _ in true })
        built.content.filteredVariantsAccessor?.variantsChanged(
            atItemIndexes: IndexSet(integer: 5), forKey: "resultingVariants",
            includeItemIndexInFilter: { _ in false })
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes, IndexSet([0, 2]))
        XCTAssertEqual(owner.atWillKeys.count, 2,
                       "the no-op combinations never bracket")
        // The empty atIndexes skip.
        built.content.filteredVariantsAccessor?.variantIndexesWillChange(
            .removal, atIndexes: IndexSet(), forKey: "resultingVariants")
        XCTAssertEqual(owner.atWillKeys.count, 2,
                       "an empty atIndexes never notifies (0x13d484)")
    }

    func testTheSingleItemGroupAndTheMapTranslation() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        built.content.collapseImageLink(at: 2)
        XCTAssertEqual(built.content.collapseImageLinkCalls, 1)
        XCTAssertEqual(built.content.items.reduce(0) { $0 | Int($1.marks) } & 0x80, 0,
                       "a single-item group returns before the marks walk (0x137768)")
        XCTAssertTrue(owner.atWillKeys.isEmpty,
                      "the early return never brackets")
        // The map translation: the filtered-space index routes to the item space.
        built.content.expandImageLink(at: 1, map: [0, 2])
        XCTAssertEqual(built.content.expandImageLinkCalls, 1)
        XCTAssertTrue(owner.atWillKeys.isEmpty,
                      "the translated single-item group still returns early")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "the filtered surface is untouched")
    }

    // MARK: - The enumerate/mapping family (milestone 42)

    func testEnumerateRowIDsTranslatesAndStops() {
        let built = makeTwoLinkContent()
        var collected: [UInt64] = []
        built.content.enumerateRowIDs(
            forType: 2, indexes: IndexSet(integersIn: 0..<3), map: nil) { rowid, _ in
            collected.append(rowid)
        }
        XCTAssertEqual(collected, [300, 310, 320],
                       "the data[type] slot answers per member (0x137998)")
        collected = []
        built.content.enumerateRowIDs(
            forType: 2, indexes: IndexSet([0, 1]), map: [0, 1]) { rowid, _ in
            collected.append(rowid)
        }
        XCTAssertEqual(collected, [300, 310],
                       "the map translates each member (map[index])")
        collected = []
        built.content.enumerateRowIDs(
            forType: 0, indexes: IndexSet(integersIn: 0..<3), map: nil) { rowid, stop in
            collected.append(rowid)
            stop = ObjCBool(true)
        }
        XCTAssertEqual(collected, [101],
                       "the stop flag ends the enumeration")
        collected = []
        built.content.enumerateRowIDs(
            forType: 2, indexes: IndexSet(integersIn: 0..<3), map: nil,
            withOptions: .reverse) { rowid, _ in
            collected.append(rowid)
        }
        XCTAssertEqual(collected, [320, 310, 300],
                       "the reverse option walks the members backwards")
    }

    func testTheImagesSurfacesDedupAndResolve() {
        let built = makeTwoLinkContent()
        let images = built.content.imagesForVariants(atIndexes: IndexSet(integersIn: 0..<2))
        XCTAssertEqual(images.count, 1,
                       "the consecutive variants of one image collapse to one image (the lastObject == rowid skip, 0x137b9c)")
        XCTAssertEqual((images.first as? FixtureContentImage)?.rowid, 201)
        let both = built.content.imagesForVariants(atIndexes: IndexSet(integersIn: 0..<3))
        XCTAssertEqual(both.compactMap { ($0 as? FixtureContentImage)?.rowid }, [201, 202],
                       "the two links resolve to their images through the registry (objectsForClass:withRowIDs:)")
        let twin = built.content.images(atIndexes: IndexSet(integersIn: 0..<3))
        XCTAssertEqual(twin.count, 2,
                       "imagesAtIndexes:map: is the identical twin (0x137c18)")
        XCTAssertEqual(built.content.imagesForVariantsCalls, 2)
        XCTAssertEqual(built.content.imagesAtIndexesCalls, 1)
    }

    func testImageLinksForVariantsResolvesTheTypeZeroSurface() {
        let built = makeTwoLinkContent()
        let links = built.content.imageLinksForVariants(atIndexes: IndexSet(integersIn: 0..<3))
        XCTAssertEqual(links.compactMap { ($0 as? FixtureContentLink)?.rowid }, [101, 102],
                       "the type-0 rowids resolve to the imageInCollection objects (0x137e10)")
        XCTAssertEqual(built.content.imageLinksForVariantsCalls, 1)
    }

    func testVariantsForImageLinkWalksBothWays() {
        let built = makeTwoLinkContent()
        let full = IndexSet(integersIn: 0..<3)
        // From the link start: the ascending walk collects the group.
        let fromStart = built.content.variantsForImageLink(at: 0, indexes: full)
        XCTAssertEqual(fromStart.compactMap { ($0 as? FixtureContentVariant)?.rowid },
                       [300, 310],
                       "the ascending walk collects the group's variants (0x138274)")
        // From the SECOND item: the descending walk collects backwards
        // then the reverse fixes the order.
        let fromMiddle = built.content.variantsForImageLink(at: 1, indexes: full)
        XCTAssertEqual(fromMiddle.compactMap { ($0 as? FixtureContentVariant)?.rowid },
                       [300, 310],
                       "the descending walk plus the in-place reverse restores the order (0x138230)")
        // The link-rowid boundary stops the walk at the next group.
        let fromLast = built.content.variantsForImageLink(at: 2, indexes: full)
        XCTAssertEqual(fromLast.compactMap { ($0 as? FixtureContentVariant)?.rowid },
                       [320],
                       "the boundary stops the walks at the next link's rowid")
        XCTAssertEqual(built.content.variantsForImageLinkCalls, 3)
    }

    func testVariantsForImageLinkStoresTheLinkObjectAndTranslates() {
        let built = makeTwoLinkContent()
        var link: BaseObject?
        let pointer = UnsafeMutablePointer<AnyObject?>.allocate(capacity: 1)
        pointer.initialize(to: nil)
        defer { pointer.deinitialize(count: 1); pointer.deallocate() }
        built.content.variantsForImageLink(
            at: 0, indexes: IndexSet(integersIn: 0..<3),
            imageInCollection: AutoreleasingUnsafeMutablePointer(pointer))
        link = pointer.pointee as? BaseObject
        XCTAssertEqual((link as? FixtureContentLink)?.rowid, 101,
                       "the out-param stores the resolved imageInCollection (0x1380e4)")
        // The map translation routes the index.
        let translated = built.content.variantsForImageLink(
            at: 1, indexes: IndexSet(integersIn: 0..<3), map: [0, 2])
        XCTAssertEqual(translated.compactMap { ($0 as? FixtureContentVariant)?.rowid },
                       [320],
                       "map[1] = 2 routes to the last link's group")
    }

    // MARK: - The delegation family (milestone 43)

    func testTheDelegationIndexOfRowID() {
        let built = makeTwoLinkContent()
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexOfRowID(310), 1,
                       "the variants accessor delegates with its own type and index set (0x13be64)")
        XCTAssertEqual(built.content.imageLinksAccessor?.indexOfRowID(102), 2,
                       "the links accessor delegates with the type 0")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexOfRowID(101), NSNotFound,
                       "a rowid of another type never hits")
        // The sparse-set intersection law.
        built.content.filteredVariantsAccessor?.indexes = IndexSet([0, 2])
        built.content.filteredVariantsAccessor?.updateMap()
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexOfRowID(310), NSNotFound,
                       "a found item index outside the accessor's set intersects to NSNotFound")
    }

    func testTheDelegationRowIDWalks() {
        let built = makeTwoLinkContent()
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.rowIDsAsIndexSet(),
                       IndexSet([300, 310, 320]),
                       "the rowids join an index set as members (0x13beb4)")
        XCTAssertEqual(built.content.imageLinksAccessor?.rowIDsAsIndexSet(),
                       IndexSet([101, 102]))
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.rowIDs(at: IndexSet([1, 2])),
                       [310, 320],
                       "the at-indexes walk rides the accessor's own map (0x13c0b8)")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.rowIDs(),
                       [300, 310, 320])
        // The sparse-map translation.
        built.content.filteredVariantsAccessor?.indexes = IndexSet([0, 2])
        built.content.filteredVariantsAccessor?.updateMap()
        XCTAssertEqual(built.content.filteredVariantsAccessor?.rowIDsAtIndexesAsIndexSet(
            IndexSet([0, 1])), IndexSet([300, 320]),
                       "the accessor's own map translates the at-indexes (0x13bf4c)")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.rowID(at: 1), 320,
                       "map[1] = 2 routes the rowid lookup (0x13c068)")
    }

    func testTheDelegationEnumerateQuirkAndObjects() {
        let built = makeTwoLinkContent()
        var collected: [UInt64] = []
        built.content.unfilteredVariantsAccessor?.enumerateRowIDs(
            atIndexes: IndexSet(integer: 0), withOptions: []) { rowid, _ in
            collected.append(rowid)
        }
        XCTAssertEqual(collected, [300, 310, 320],
                       "the measured quirk: the at-indexes parameter is IGNORED - the accessor's own set rides (0x13c2d0)")
        collected = []
        built.content.unfilteredVariantsAccessor?.enumerateRowIDs(withOptions: .reverse) { rowid, _ in
            collected.append(rowid)
        }
        XCTAssertEqual(collected, [320, 310, 300],
                       "the options walk rides the nil map (0x13c330)")
        let variants = built.content.unfilteredVariantsAccessor?.allObjects()
        XCTAssertEqual(variants?.compactMap { ($0 as? FixtureContentVariant)?.rowid },
                       [300, 310, 320],
                       "allObjects resolves over the accessor's set with the map nil (0x13c390)")
        let links = built.content.imageLinksAccessor?.allObjects()
        XCTAssertEqual(links?.compactMap { ($0 as? FixtureContentLink)?.rowid },
                       [101, 102])
        let atTwo = built.content.unfilteredVariantsAccessor?.objects(at: IndexSet([2]))
        XCTAssertEqual(atTwo?.compactMap { ($0 as? FixtureContentVariant)?.rowid }, [320],
                       "objectsAtIndexes: rides the accessor's own map (0x13c754)")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.object(at: 1)
            .flatMap { ($0 as? FixtureContentVariant)?.rowid }, 310,
                       "objectAtIndex: rides the accessor's own map (0x13c6fc)")
    }

    func testTheDelegationIndexOfObjectAndKVC() {
        let built = makeTwoLinkContent()
        let variantA2 = built.imageA.itemVariants[1] as? FixtureContentVariant
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexOfObject(variantA2), 1,
                       "the object's rowid answers the index (0x13c444)")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexOfObject(nil), NSNotFound,
                       "a nil object falls to the nil-rowid path")
        XCTAssertEqual(
            built.content.unfilteredVariantsAccessor?._valueForKey(
                "rating", ofObjectAtIndex: 1) as? Int,
            0,
            "the KVC get rides the object at the index (0x13c5bc)")
        let metadata = built.content.unfilteredVariantsAccessor?._valueForKeyPath(
            "basic_rating", ofObjectAtIndex: 0)
        XCTAssertNil(metadata,
                     "the basic_rating key path routes to the unported metadata engine (0x456c40)")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.metadataValueDemandCalls, 1,
                       "the metadata demand records")
        built.content.unfilteredVariantsAccessor?._setValue(
            7, forKeyPath: "rating", ofObjectAtIndex: 0)
        XCTAssertEqual(
            (built.content.unfilteredVariantsAccessor?._valueForKey(
                "rating", ofObjectAtIndex: 0) as? Int),
            7,
            "the KVC set lands on the object at the index (0x13c540)")
        XCTAssertTrue(
            built.content.unfilteredVariantsAccessor?.description.contains("3") ?? false,
            "the description carries the count (0x13c7bc)")
    }

    func testTheDelegationFastEnumeration() {
        let built = makeTwoLinkContent()
        let accessor = built.content.unfilteredVariantsAccessor
        let state = UnsafeMutablePointer<NSFastEnumerationState>.allocate(capacity: 1)
        state.initialize(to: NSFastEnumerationState(
            state: 0, itemsPtr: nil, mutationsPtr: nil, extra: (0, 0, 0, 0, 0)))
        let buffer = UnsafeMutablePointer<AnyObject?>.allocate(capacity: 4)
        buffer.initialize(repeating: nil, count: 4)
        defer {
            state.deinitialize(count: 1); state.deallocate()
            buffer.deinitialize(count: 4); buffer.deallocate()
        }
        let first = accessor?.countByEnumerating(
            state, objects: AutoreleasingUnsafeMutablePointer(buffer), count: 4)
        XCTAssertEqual(first, 3,
                       "the accessor-level fast enumeration fills the whole set (0x13c3dc)")
        let collected = (0..<3).compactMap { buffer[$0] as? FixtureContentVariant }.map { $0.rowid }
        XCTAssertEqual(collected, [300, 310, 320])
        let second = accessor?.countByEnumerating(
            state, objects: AutoreleasingUnsafeMutablePointer(buffer), count: 4)
        XCTAssertEqual(second, 0,
                       "the exhausted state answers 0")
    }

    // MARK: - The variant-change transaction (milestone 44)

    func testTheInsertionTransaction() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        let variantA3 = FixtureContentVariant(rowid: 330, index: 2)
        built.imageA.itemVariants.append(variantA3)
        built.content.variantsWillChange(
            .insertion, valuesAtIndexes: IndexSet(integer: 2), forImageLink: built.linkA)
        XCTAssertTrue(owner.atWillKeys.isEmpty,
                      "an insertion brackets nothing in the will (0x1385d0)")
        XCTAssertNotNil(built.content.changingVariantItemIndexes,
                        "the will stashes the shifted at-indexes")
        XCTAssertEqual(built.content.changingVariantItemIndexes, IndexSet(integer: 2),
                       "the pick-relative at-index shifts by the pick's item index")
        built.content.variantsDidChange(
            .insertion, valuesAtIndexes: IndexSet(integer: 2), forImageLink: built.linkA)
        XCTAssertEqual(built.content.items.map { $0.data[2] }, [300, 310, 330, 320],
                       "the new item lands at the stashed position (insertObjects:atIndexes:)")
        XCTAssertEqual(built.content.items[2].data, [101, 201, 330, 2],
                       "the built item rides the link/image/variant rowids and the variant index")
        XCTAssertEqual(built.content.imageLinksAccessor?.indexes, IndexSet([0, 3]),
                       "the link starts above the group shift up (0x13c840)")
        XCTAssertEqual(built.content.imageLinksAccessor?.map, [0, 3],
                       "the sparse link map materializes")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<4))
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<4))
        XCTAssertNil(built.content.filteredVariantsAccessor?.map,
                     "the full-range identity keeps the map nil")
        XCTAssertNil(built.content.changingVariantItemIndexes,
                     "the did clears the stash")
        XCTAssertEqual(owner.atWillKeys,
                       ["unfilteredVariants", "resultingVariants"],
                       "the insertion wills bracket the unfiltered then the filtered (0x139188/0x139210)")
        XCTAssertEqual(owner.atDidKeys,
                       ["resultingVariants", "unfilteredVariants"],
                       "the insertion dids bracket the filtered then the unfiltered (0x1392b8/0x139310)")
    }

    func testTheRemovalTransactionAndTheSelection() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner, selected: [310])
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 1))
        built.content.variantsWillChange(
            .removal, valuesAtIndexes: IndexSet(integer: 1), forImageLink: built.linkA)
        XCTAssertEqual(owner.atWillKeys,
                       ["unfilteredVariants", "resultingVariants"],
                       "a removal brackets both accessors in the will (the hard-coded change 3)")
        built.content.variantsDidChange(
            .removal, valuesAtIndexes: IndexSet(integer: 1), forImageLink: built.linkA)
        XCTAssertEqual(built.content.items.map { $0.data[2] }, [300, 320],
                       "the stashed item leaves (removeObjectsAtIndexes:)")
        XCTAssertEqual(built.content.imageLinksAccessor?.indexes, IndexSet([0, 1]),
                       "the link starts above the group shift down")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes, IndexSet([0, 1]))
        XCTAssertEqual(built.content.filteredVariantsAccessor?.selectedIndexes, IndexSet(),
                       "the selected member inside the removed range leaves the selection (the window drop)")
        XCTAssertEqual(owner.valueDidKeys, ["selectedVariants"],
                       "the count drop issues selectedVariantsDidChange (the did's rank bracket)")
        XCTAssertNil(built.content.changingVariantItemIndexes,
                     "the did clears the stash")
        XCTAssertEqual(owner.atDidKeys,
                       ["resultingVariants", "unfilteredVariants"])
    }

    func testTheEmptyDidChangeLeavesTheStash() {
        let built = makeTwoLinkContent()
        built.content.variantsWillChange(
            .insertion, valuesAtIndexes: IndexSet(integer: 0), forImageLink: built.linkA)
        XCTAssertNotNil(built.content.changingVariantItemIndexes)
        built.content.variantsDidChange(
            .insertion, valuesAtIndexes: IndexSet(), forImageLink: built.linkA)
        XCTAssertNotNil(built.content.changingVariantItemIndexes,
                       "the measured quirk: an EMPTY at-indexes did returns BEFORE the stash clear (0x138d1c)")
        XCTAssertEqual(built.content.items.count, 3,
                       "the empty did changes nothing")
        built.content.variantsDidChange(
            .insertion, valuesAtIndexes: IndexSet(integer: 0), forImageLink: built.linkA)
        XCTAssertNil(built.content.changingVariantItemIndexes,
                     "the real did clears the stash")
        XCTAssertEqual(built.content.items.map { $0.data[2] }, [300, 300, 310, 320],
                       "the re-issued did inserts at the stashed position")
    }

    func testTheCollapsedInsertionNeverJoinsTheFilteredSurface() {
        let linkA = FixtureContentLink(rowid: 101)
        let imageA = FixtureContentImage(rowid: 201)
        let variantA1 = FixtureContentVariant(rowid: 300, index: 0)
        let variantA2 = FixtureContentVariant(rowid: 310, index: 1)
        let variantA3 = FixtureContentVariant(rowid: 330, index: 2)
        imageA.itemVariants = [variantA1, variantA2]
        imageA.itemPick = variantA1
        linkA.itemImage = imageA
        let holder = FixtureContentOwnerCollection(uuid: UUID().uuidString, context: nil)
        holder.collapsedImages = [201]
        linkA.itemCollection = holder
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let content = CollectionContent(
            links: [linkA], selectedVariantsRowIDs: [], compareVariantsRowIDs: [],
            owner: owner)
        XCTAssertEqual(content.items.map { $0.data[2] }, [300, 310])
        imageA.itemVariants.append(variantA3)
        content.variantsWillChange(
            .insertion, valuesAtIndexes: IndexSet(integer: 2), forImageLink: linkA)
        content.variantsDidChange(
            .insertion, valuesAtIndexes: IndexSet(integer: 2), forImageLink: linkA)
        XCTAssertEqual(content.items.map { $0.data[2] }, [300, 310, 330])
        XCTAssertEqual(content.items[2].marks & 0x80, 0x80,
                       "a non-first variant of a collapsed image takes the 0x80 mark (0x1394b0)")
        XCTAssertEqual(content.unfilteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "the unfiltered include block never checks the marks (flag 0)")
        XCTAssertEqual(content.filteredVariantsAccessor?.indexes,
                       IndexSet([0, 1]),
                       "the filtered include block rejects the 0x80-marked item (flag 1, 0x139530)")
        XCTAssertEqual(content.filteredVariantsAccessor?.map, [0, 1],
                       "the sparse filtered map materializes")
        XCTAssertEqual(owner.atWillKeys, ["unfilteredVariants"],
                       "the filtered bracket never fires - the empty rank stash skips it")
        XCTAssertEqual(owner.atDidKeys, ["unfilteredVariants"])
    }

    // MARK: - The variant property change (milestone 44, step 2)

    func testVariantPropertyChangedWithAnAbsentVariantReturns() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        let stranger = FixtureContentVariant(rowid: 999, index: 0)
        built.content.variantPropertyChanged(stranger)
        XCTAssertEqual(built.content.variantPropertyChangedCalls, 1,
                       "the demand records before the search")
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "an absent variant changes nothing (the bare return, 0x1395e8)")
        built.content.variantPropertyChanged(BaseObject(managedObjectContext: nil))
        XCTAssertEqual(built.content.variantPropertyChangedCalls, 2,
                       "a non-item-building variant rides the nil-rowid NSNotFound path (0x134414)")
        XCTAssertTrue(owner.atWillKeys.isEmpty && owner.atDidKeys.isEmpty,
                      "the bare return never brackets")
    }

    func testVariantPropertyChangedJoinsTheFilteredSurface() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        built.content.filteredVariantsAccessor?.indexes = IndexSet([0, 1])
        built.content.filteredVariantsAccessor?.updateMap()
        let variantB1 = built.imageB.itemVariants[0] as! FixtureContentVariant
        built.content.variantPropertyChanged(variantB1)
        XCTAssertEqual(built.content.unfilteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "the contained unfiltered member with the benign include is the no-op")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "the absent member joins at its below-count rank (the engine ride, 0x139634)")
        XCTAssertNil(built.content.filteredVariantsAccessor?.map,
                     "the full-range identity frees the map")
        XCTAssertEqual(owner.atWillKeys, ["resultingVariants"],
                       "only the filtered insertion brackets (the unfiltered no-op stays silent)")
        XCTAssertEqual(owner.atDidKeys, ["resultingVariants"])
        XCTAssertEqual(built.content.filterEvaluationCalls, 0,
                       "a non-MOCollection owner never evaluates (the benign default)")
    }

    func testVariantPropertyChangedSkipsTheFilterEvaluationForTheCollapsedItem() {
        let owner = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        owner.searchPredicate = NSPredicate(value: true)
        let built = makeTwoLinkContent(owner: owner)
        built.content.filteredVariantsAccessor?.indexes = IndexSet([0, 1])
        built.content.filteredVariantsAccessor?.updateMap()
        let variantB1 = built.imageB.itemVariants[0] as! FixtureContentVariant
        built.content.variantPropertyChanged(variantB1)
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "the benign filter match joins the absent member")
        XCTAssertEqual(built.content.filterEvaluationCalls, 1,
                       "the owner's filter predicate evaluates (the search predicate surface)")
        XCTAssertEqual(built.content.unfilterEvaluationCalls, 0,
                       "a nil unfilter predicate never demands (the benign default)")
        built.content.filteredVariantsAccessor?.indexes = IndexSet([0, 1])
        built.content.filteredVariantsAccessor?.updateMap()
        built.content.items[2].marks |= 0x80
        built.content.variantPropertyChanged(variantB1)
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes, IndexSet([0, 1]),
                       "the 0x80-marked item never joins the filtered surface (w23 = 0, 0x139664)")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.map, [0, 1],
                       "the untouched sparse map survives the no-op")
        XCTAssertEqual(built.content.filterEvaluationCalls, 1,
                       "the collapsed item SKIPS the filter evaluation entirely")
        XCTAssertEqual(built.content.variantPropertyChangedCalls, 2)
        XCTAssertEqual(owner.atWillKeys, ["resultingVariants"],
                       "the collapsed no-op never brackets again (absent + false)")
    }

    // MARK: - The real filter family (milestone 45: 0x13b610..0x13b7c8)

    func testVariantCountForFilterAnswersTheNilBranchAndTheEngineRide() {
        let built = makeTwoLinkContent()
        XCTAssertEqual(built.content.variantCountForFilter(nil), 3,
                       "a nil filter answers [self count] directly (the cbz branch, 0x13b6c0)")
        XCTAssertEqual(built.content.variantFilterEvaluationCalls, 0,
                       "the nil branch never touches the metadata engine")
        XCTAssertEqual(built.content.variantCountForFilter(NSPredicate(value: true)), 3,
                       "the benign default answers the full item range (the engine is unported)")
        XCTAssertEqual(built.content.variantFilterEvaluationCalls, 1,
                       "the engine demand records over [self items] (0x449620)")
        XCTAssertEqual(built.content.variantCountForFilterCalls, 2)
    }

    func testVariantsForFilterRidesTheTypeTwoObjects() {
        let built = makeTwoLinkContent()
        let variants = built.content.variantsForFilter(NSPredicate(value: true))
            .compactMap { ($0 as? FixtureContentVariant)?.rowid }
        XCTAssertEqual(variants, [300, 310, 320],
                       "the engine's index set feeds objectsAtIndexes:type:2:map:nil (0x13b798)")
        XCTAssertEqual(built.content.variantsForFilterCalls, 1)
        XCTAssertEqual(built.content.variantFilterEvaluationCalls, 1,
                       "the same shared engine demand rides (NO nil branch in the measured body)")
    }

    func testImagesForVariantFilterDeduplicates() {
        let built = makeTwoLinkContent()
        let images = built.content.imagesForVariantFilter(NSPredicate(value: true))
        XCTAssertEqual(images.count, 2,
                       "the type-1 dedup collapses the two variants of imageA (0x13b870)")
        XCTAssertTrue(images.contains(where: { $0 === built.imageA as BaseObject }))
        XCTAssertTrue(images.contains(where: { $0 === built.imageB as BaseObject }))
        XCTAssertEqual(built.content.imagesForVariantFilterCalls, 1)
        XCTAssertEqual(built.content.variantFilterEvaluationCalls, 1)
    }

    // MARK: - The Variants variant-surface family (milestone 46: 0x13d7cc..0x13d9ac)

    func testTheVariantsSurfaceFamilyRidesTheBaseDelegation() {
        let built = makeTwoLinkContent()
        let accessor = built.content.unfilteredVariantsAccessor
        XCTAssertEqual((accessor?.firstVariant() as? FixtureContentVariant)?.rowid, 300,
                       "firstVariant answers the base objectAtIndex: at 0 (0x13d7ec)")
        XCTAssertEqual((accessor?.lastVariant() as? FixtureContentVariant)?.rowid, 320,
                       "lastVariant answers objectAtIndex: at count-1 (0x13d824)")
        XCTAssertEqual((accessor?.variant(at: 1) as? FixtureContentVariant)?.rowid, 310,
                       "variantAtIndex: is the rethinned base objectAtIndex: (0x13d844)")
        XCTAssertEqual(
            accessor?.variants(at: IndexSet([0, 2]))
                .compactMap { ($0 as? FixtureContentVariant)?.rowid }, [300, 320],
            "variantsAtIndexes: is the rethinned base objectsAtIndexes: (0x13d89c)")
        XCTAssertEqual(
            accessor?.variants(in: NSRange(location: 1, length: 2))
                .compactMap { ($0 as? FixtureContentVariant)?.rowid }, [310, 320],
            "variantsInRange: builds the index set from the range (0x13d91c)")
        let variantA2 = built.imageA.itemVariants[1] as? FixtureContentVariant
        XCTAssertEqual(accessor?.indexOfVariant(variantA2), 1,
                       "indexOfVariant: rides the rowid through the base (0x13d98c)")
        XCTAssertEqual(accessor?.indexOfVariant(nil), NSNotFound,
                       "a nil variant answers NSNotFound directly (0x13d990)")
        XCTAssertTrue(accessor?.containsVariant(variantA2) ?? false,
                      "containsVariant: is the NSNotFound compare (0x13d998)")
        XCTAssertFalse(accessor?.containsVariant(FixtureContentVariant(rowid: 999, index: 0)) ?? true,
                       "an absent variant does not contain")
        XCTAssertEqual(
            accessor?.allVariants().compactMap { ($0 as? FixtureContentVariant)?.rowid },
            [300, 310, 320],
            "allVariants is the pure tail-jump to allObjects over the index set (0x13d95c)")
        let empty = makeTwoLinkContent()
        empty.content.unfilteredVariantsAccessor?.indexes = IndexSet()
        XCTAssertNil(empty.content.unfilteredVariantsAccessor?.firstVariant(),
                     "the count guard answers nil (the cbz at 0x13d7e0)")
        XCTAssertNil(empty.content.unfilteredVariantsAccessor?.lastVariant(),
                     "the same count guard on the last")
    }

    // MARK: - The select/deselect family (milestone 47: 0x13dfe0..0x13f168)

    func testTheSingularSelectDeselectLawAndItsNoOps() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        let accessor = built.content.filteredVariantsAccessor!
        accessor.selectVariant(at: 1)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "the singular select lands (the addIndexes ride, 0x13e0f0)")
        XCTAssertEqual(owner.valueWillKeys, ["selectedVariants"],
                       "the content's selectedVariantsWillChange brackets the owner (0x1399c4)")
        XCTAssertEqual(owner.valueDidKeys, ["selectedVariants"],
                       "the content's selectedVariantsDidChange closes (0x139a00)")
        owner.valueWillKeys.removeAll()
        owner.valueDidKeys.removeAll()
        accessor.selectVariant(at: 1)
        XCTAssertTrue(owner.valueWillKeys.isEmpty && owner.valueDidKeys.isEmpty,
                      "the already-selected no-op never brackets (the containsIndex return)")
        accessor.deselectVariant(at: 1)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "the singular deselect removes (the removeIndexes ride, 0x13e280)")
        XCTAssertEqual(owner.valueWillKeys, ["selectedVariants"])
        owner.valueWillKeys.removeAll()
        owner.valueDidKeys.removeAll()
        accessor.deselectVariant(at: 1)
        XCTAssertTrue(owner.valueWillKeys.isEmpty && owner.valueDidKeys.isEmpty,
                      "the not-contained deselect no-op never brackets")
        accessor.selectVariants(at: IndexSet())
        accessor.deselectVariants(at: IndexSet())
        XCTAssertTrue(owner.valueWillKeys.isEmpty,
                      "the empty plural never brackets (the count guards)")
    }

    func testThePluralSelectDeselectAndTheSetterNoOp() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        let accessor = built.content.filteredVariantsAccessor!
        accessor.selectVariants(at: IndexSet([0, 2]))
        XCTAssertEqual(accessor.selectedIndexes, IndexSet([0, 2]),
                       "the plural select unions the at-indexes")
        owner.valueWillKeys.removeAll()
        owner.valueDidKeys.removeAll()
        accessor.setSelectedIndexes(IndexSet([0, 2]))
        XCTAssertTrue(owner.valueWillKeys.isEmpty && owner.valueDidKeys.isEmpty,
                      "an identical setSelectedIndexes never brackets (isEqualToIndexSet:, 0x13f0f0)")
        accessor.setSelectedIndexes(IndexSet(integer: 1))
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "the setter REPLACES the selection (removeAllIndexes + addIndexes)")
        XCTAssertEqual(owner.valueWillKeys, ["selectedVariants"])
        accessor.deselectVariants(at: IndexSet(integer: 1))
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "the plural deselect removes the members")
    }

    func testTheObjectLevelFamilyAndTheBulkSurfaces() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        let accessor = built.content.filteredVariantsAccessor!
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        let variantA2 = built.imageA.itemVariants[1] as! FixtureContentVariant
        let variantB1 = built.imageB.itemVariants[0] as! FixtureContentVariant
        accessor.selectVariant(variantA2)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "selectVariant: rides indexOfVariant: (0x13e398)")
        accessor.selectVariant(FixtureContentVariant(rowid: 999, index: 0))
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "the NSNotFound object returns bare")
        accessor.selectVariants([variantA1, variantB1, FixtureContentVariant(rowid: 998, index: 0)])
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integersIn: 0..<3),
                       "the collect loop skips the NSNotFound stranger (0x13e3d8)")
        accessor.deselectVariants([variantA1, variantB1])
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "the deselect collect removes the found members (0x13e5ac)")
        accessor.deselectVariant(variantA2)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet())
        owner.valueWillKeys.removeAll()
        owner.valueDidKeys.removeAll()
        accessor.deselectVariant(variantA2)
        accessor.deselectVariants([variantA1])
        XCTAssertTrue(owner.valueWillKeys.isEmpty && owner.valueDidKeys.isEmpty,
                      "the EMPTY-SELECTION early-out answers before any work (0x13e560/0x13e600)")
        accessor.selectVariants([variantA1, variantB1])
        XCTAssertEqual(accessor.selectedIndexes, IndexSet([0, 2]))
        accessor.invertSelection()
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "invertSelection deselects the current then selects the complement (0x13e7c8)")
        accessor.selectAll()
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integersIn: 0..<3),
                       "selectAll feeds the full range to setSelectedIndexes: (0x13e730)")
        accessor.deselectAll()
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "deselectAll feeds the empty class-method index set (0x13e784)")
    }

    // MARK: - The selection query and compare families (milestone 48)

    func testTheSelectionQueryFamily() {
        let built = makeTwoLinkContent()
        let accessor = built.content.filteredVariantsAccessor!
        let variantB1 = built.imageB.itemVariants[0] as! FixtureContentVariant
        accessor.selectVariants(at: IndexSet([0, 2]))
        XCTAssertTrue(accessor.isVariantAtIndexSelected(0),
                      "the raw containsIndex tail-jump (0x13eea0)")
        XCTAssertFalse(accessor.isVariantAtIndexSelected(1))
        XCTAssertTrue(accessor.isVariantSelected(variantB1),
                      "isVariantSelected rides indexOfVariant: (0x13eeb0)")
        XCTAssertFalse(accessor.isVariantSelected(FixtureContentVariant(rowid: 999, index: 0)))
        XCTAssertFalse(accessor.isVariantSelected(nil),
                       "the NSNotFound path answers false")
        XCTAssertEqual((accessor.firstSelectedVariant() as? FixtureContentVariant)?.rowid, 300,
                       "firstSelectedVariant rides variantAtIndex: at firstIndex (0x13eef4)")
        XCTAssertEqual((accessor.lastSelectedVariant() as? FixtureContentVariant)?.rowid, 320,
                       "lastSelectedVariant at lastIndex (0x13ef60)")
        XCTAssertEqual(accessor.countOfSelectedVariants(), 2,
                       "the selection count (0x13efcc)")
        XCTAssertEqual(accessor.selectedIndexesInternal(), accessor.selectedIndexes,
                       "the raw ivar getter pair are identical (0x13f008/0x13f018)")
        accessor.deselectAll()
        XCTAssertNil(accessor.firstSelectedVariant(),
                     "the empty selection answers nil")
        XCTAssertNil(accessor.lastSelectedVariant())
        XCTAssertEqual(accessor.countOfSelectedVariants(), 0)
    }

    func testTheCompareFamilyAndSelectedImages() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        let accessor = built.content.filteredVariantsAccessor!
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        let variantA2 = built.imageA.itemVariants[1] as! FixtureContentVariant
        let variantB1 = built.imageB.itemVariants[0] as! FixtureContentVariant
        accessor.setCompareVariants([variantA1, variantB1])
        XCTAssertEqual(accessor.compareFeatureDemandCalls, 1,
                       "the multi-compare feature demand records (0x44cda0)")
        XCTAssertEqual(accessor.compareVariantsList.count, 2,
                       "the benign-present feature keeps the two-member list (0x13f728)")
        XCTAssertEqual(owner.valueWillKeys, ["compareVariants"],
                       "the compare will bracket fires (0x139b3c)")
        XCTAssertEqual(owner.valueDidKeys, ["compareVariants"])
        owner.valueWillKeys.removeAll()
        owner.valueDidKeys.removeAll()
        accessor.setCompareVariants([variantA1, variantB1])
        XCTAssertTrue(owner.valueWillKeys.isEmpty,
                      "the isEqualToArray no-op never brackets")
        XCTAssertEqual(
            accessor.compareVariants().compactMap { ($0 as? FixtureContentVariant)?.rowid },
            [300, 320],
            "compareVariants answers the list (0x13f62c)")
        XCTAssertEqual(accessor.compareVariantsIndexes(), IndexSet([0, 2]),
                       "the DERIVED collect over the list (0x13f168)")
        accessor.setCompareVariantsIndexes(IndexSet(integer: 1))
        XCTAssertEqual(
            accessor.compareVariantsList.compactMap { ($0 as? FixtureContentVariant)?.rowid },
            [310],
            "the index-set setter CONVERTS over variantsAtIndexes: (0x13f298)")
        accessor.setCompareVariantsWithRowIDs([Int64(bitPattern: UInt64(300))])
        XCTAssertEqual(
            accessor.compareVariantsList.compactMap { ($0 as? FixtureContentVariant)?.rowid },
            [300],
            "the rowID collect rides the base indexOfRowID: (0x13f9d4)")
        accessor.selectAll()
        XCTAssertEqual(accessor.selectedImages().count, 2,
                       "a selection EQUAL to the count answers [self images] (0x13fb30)")
        accessor.selectVariants(at: IndexSet(integer: 1))
        XCTAssertEqual(accessor.selectedImages().count, 2,
                       "the union keeps the full selection - the counts-equal full surface answers")
        accessor.deselectAll()
        accessor.selectVariants(at: IndexSet(integer: 1))
        XCTAssertEqual(accessor.selectedImages(), [built.imageA as BaseObject],
                       "the sparse selection rides imagesForVariantsAtIndexes:map: (the dedup)")
        accessor.setSelectedVariants([variantA2, FixtureContentVariant(rowid: 997, index: 0)])
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "setSelectedVariants collects then rides setSelectedIndexes: (0x13f4d8)")
    }

    // MARK: - The metadata select family (milestone 49: 0x13e874..0x13ecec)

    func testTheMetadataSelectFamily() {
        let built = makeTwoLinkContent()
        let accessor = built.content.filteredVariantsAccessor!
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        let variantA2 = built.imageA.itemVariants[1] as! FixtureContentVariant
        let variantB1 = built.imageB.itemVariants[0] as! FixtureContentVariant
        variantA1.rating = 3
        variantA2.rating = 5
        variantB1.rating = 3
        variantA1.itemImage = built.imageA
        variantA2.itemImage = built.imageA
        variantB1.itemImage = built.imageB
        accessor.selectByRating(5)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "the rating compare selects the matching variant (0x13e9ec)")
        accessor.selectByRating(3)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet([0, 2]),
                       "the plain-attribute KVC ride answers the real values")
        accessor.selectByColorTag(0)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integersIn: 0..<3),
                       "the unported color-tag state answers nil - the 0-compare selects all (0x13e874)")
        XCTAssertEqual(accessor.colorTagEvaluationCalls, 3,
                       "the color-tag demand records per variant")
        accessor.selectByColorTag(5)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "a non-zero tag never matches the nil engine answer")
        XCTAssertEqual(accessor.colorTagEvaluationCalls, 6,
                       "the second call records again")
        accessor.selectBySameVariantPosition(NSNumber(value: 0))
        XCTAssertEqual(accessor.selectedIndexes, IndexSet([0, 2]),
                       "the image-variants position compare (0x13ecec)")
        accessor.selectBySameVariantPosition(NSNumber(value: 1))
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "the position-1 group answers")
        accessor.selectBySameSequenceID("seq")
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "the unported sequence-ID chain answers nil - nothing matches (0x13eb64)")
        XCTAssertEqual(accessor.sequenceIDEvaluationCalls, 3)
    }

    // MARK: - The Protected category (milestone 50: 0x27b2ec..0x27b888)

    func testTheProtectedCategoryTrio() {
        let owner = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        let accessor = built.content.filteredVariantsAccessor!
        let variantA2 = built.imageA.itemVariants[1] as! FixtureContentVariant
        // compareVariantsRowIDs: the chain over the derived compare
        // indexes riding the inherited base rowIDsAtIndexes:
        // (0x13c0b8 - the With_Selection carries NO override).
        accessor.setCompareVariants([variantA2])
        XCTAssertEqual(owner.compareVariantsRowIDs(), [Int64(bitPattern: 310)],
                       "the rowIDs ride the derived compare indexes over the content (0x27b2ec)")
        // checkPrimaryAndCompareVariants: the nil primary replaces
        // from the first selected variant.
        XCTAssertEqual(owner.protectedUndoDemandCalls, 0)
        owner.checkPrimaryAndCompareVariants()
        XCTAssertEqual(owner.protectedUndoDemandCalls, 1,
                       "the undo/lock machinery demands record (the unported engines)")
        XCTAssertEqual(owner.primaryVariantResortCalls, 1,
                       "the nil primary hands the (nil, empty-selection) firstSelectedVariant to the m55 setter law")
        XCTAssertEqual(owner.primaryVariantSetCalls, 0,
                       "the empty-selection nil path deselects without the raw store")
        // With a selection, the nil primary takes the first selected.
        accessor.selectVariants(at: IndexSet(integer: 1))
        owner.checkPrimaryAndCompareVariants()
        XCTAssertEqual((owner.primaryVariant as? FixtureContentVariant)?.rowid, 310,
                       "the nil primary takes the FIRST SELECTED variant (0x27b600)")
        // The found primary selects its index.
        owner.checkPrimaryAndCompareVariants()
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "the found primary SELECTS its index (0x27b674)")
        XCTAssertEqual(owner.protectedUndoDemandCalls, 3)
        // readPersistedImageLinks: the unported fetch demands record.
        XCTAssertTrue(owner.readPersistedImageLinks().isEmpty,
                      "the persisted-link fetch answers empty (0x27b888)")
        XCTAssertEqual(owner.readPersistedImageLinksCalls, 1)
        XCTAssertEqual(owner.contentCollectionRowIDs(),
                       [UInt64(bitPattern: owner.databaseRowID ?? 0)],
                       "the rowID collect takes the own rowid (0x27b6fc)")
    }

    // MARK: - The Protected category part 2 (milestone 51: 0x27afbc..0x27b8fc)

    func testTheProtectedCategorySecondHalf() {
        let owner = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        owner.databaseRowID = 55
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        let accessor = built.content.filteredVariantsAccessor!
        let child = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        child.databaseRowID = 77
        owner.children.append(child)
        // selectedVariantRowIDs: the selection chain (the compare mirror).
        accessor.selectVariants(at: IndexSet(integer: 1))
        XCTAssertEqual(owner.selectedVariantRowIDs(), [Int64(bitPattern: 310)],
                       "the selection rowIDs ride the inherited base law (0x27b260)")
        // refilter: the undo wrapper around the content's refilter.
        let refiltersBefore = built.content.refilterCalls
        owner.refilter()
        XCTAssertEqual(built.content.refilterCalls, refiltersBefore + 1,
                       "the owner wrapper forwards to [[self content] refilter] (0x27afbc)")
        XCTAssertEqual(owner.protectedUndoDemandCalls, 1)
        // contentCollectionRowIDs: the own rowid first, the descendants
        // only for an includesChildContents collection.
        XCTAssertEqual(owner.contentCollectionRowIDs(), [55],
                       "the plain collection answers its own rowid only (0x27b6fc)")
        // reloadMetadataStatistics: the chain over the real surfaces.
        owner.reloadMetadataStatistics()
        XCTAssertEqual(owner.updateComputedMetadataCalls, 3,
                       "the per-variant updateComputedMetadata demand records (0x27b030)")
        XCTAssertEqual(built.content.refilterCalls, refiltersBefore + 2,
                       "the reload chain refilters")
        XCTAssertEqual(owner.protectedUndoDemandCalls, 3,
                       "the refilter + the check rode inside the reload")
        XCTAssertEqual(owner.propertyCountsDemandCalls, 1,
                       "the context's propertyCounts engine demand records")
        XCTAssertEqual(owner.metadataStatistics().reloadCalls, 1,
                       "the stats object receives the counts reload")
        XCTAssertTrue(owner.metadataStatistics() === owner.metadataStatistics(),
                      "the stats object caches once (the lazy ivar 0x12a474)")
        // invalidateMetadataStatistics: the stats invalidation.
        owner.invalidateMetadataStatistics()
        XCTAssertEqual(owner.metadataStatistics().invalidateCalls, 1,
                       "the invalidation lands on the stats object (0x27b230)")
        // readPersistedVariantLinks: the fetch twin.
        XCTAssertTrue(owner.readPersistedVariantLinks().isEmpty,
                      "the variant-links fetch answers empty (0x27b8fc)")
        XCTAssertEqual(owner.protectedReadPersistedVariantLinksCalls, 1)
        // The entity-creation pair: unported, nil answers.
        XCTAssertNil(owner.insertNewImageLink(),
                     "the entity machinery answers nil (0x27b378)")
        XCTAssertEqual(owner.protectedInsertNewImageLinkCalls, 1)
        XCTAssertNil(owner.insertNewVariantLink())
        XCTAssertEqual(owner.protectedInsertNewVariantLinkCalls, 1)
    }

    // MARK: - The base content/init and state family (milestone 52:
    // 0x11f0fc..0x124004)

    func testTheBaseContentInitFamily() {
        // initializeContentIncludingParents: the content touch climbs
        // the parent chain (0x11f0fc).
        let parentCollection = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let child = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        child.parent = parentCollection
        child.initializeContentIncludingParents()
        XCTAssertEqual(child.baseContentBuildCalls, 1,
                       "the walk touches the child's content first (0x11f0fc)")
        XCTAssertEqual(parentCollection.baseContentBuildCalls, 1,
                       "the walk recurses into the parent")
        // checkImages / scheduleProxyCheckForImages: the per-image
        // demands over the content's images (the accessor carries
        // the images the m39 build rides).
        let owner = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        owner.isVariantBased = true
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        owner.checkImages()
        XCTAssertEqual(owner.scheduleStateCheckCalls, 2,
                       "the walk sends scheduleStateCheck per image (0x11f9dc)")
        owner.scheduleProxyCheckForImages()
        XCTAssertEqual(owner.scheduleProxyCheckCalls, 2,
                       "the proxy-check twin walks the same images (0x11fadc)")
        // collapseAllImages / expandAllImages (0x123e38/0x123f58):
        // the real m59 law - [self setImage:link.image
        // collapsed:flag]. The unported props insert answers nil,
        // so each collapse walk records the undo registration; the
        // expand takes the measured no-op guard (the images never
        // collapsed).
        owner.collapseAllImages()
        owner.expandAllImages()
        XCTAssertEqual(owner.collapseUndoRegistrationCalls, 2,
                       "the collapse walk sends setImage:collapsed: per link image")
        XCTAssertEqual(owner.collapseUndoActionNames,
                       ["Collapse Stack", "Collapse Stack"],
                       "the not-undoing registration state answers the collapse key")
        // initContent: the isVariantBased guard, the fresh
        // linkedVariantRowIDs, the fetch demand.
        owner.initContent()
        XCTAssertEqual(owner.linkedVariantRowIDs, [],
                       "the variant-based reset builds the fresh rowid array (0x122e40)")
        XCTAssertEqual(owner.protectedReadPersistedVariantLinksCalls, 1,
                       "the persisted-links fetch demand records")
        owner.isVariantBased = false
        owner.initContent()
        XCTAssertEqual(owner.protectedReadPersistedVariantLinksCalls, 1,
                       "a non-variant-based collection returns before the reset and the fetch")
        // isAutoSelectPaused: the raw ivar accessor pair.
        XCTAssertFalse(owner.isAutoSelectPaused,
                       "the stored flag starts NO (0x1217a4)")
        owner.isAutoSelectPaused = true
        XCTAssertTrue(owner.isAutoSelectPaused,
                      "the setter pair stores the flag (0x1217e4)")
        // recursivelyReinitializeContent: the full reset (0x11f14c).
        let childInTree = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        childInTree.content = NSObject()
        owner.children.append(childInTree)
        owner.recursivelyReinitializeContent()
        XCTAssertEqual(owner.valueWillKeys, ["resultingVariants"],
                       "the reset opens with the resultingVariants bracket (0x11f14c)")
        XCTAssertEqual(owner.valueDidKeys, ["resultingVariants"],
                       "the bracket closes after the clears")
        XCTAssertNil(owner.content,
                     "the _content ivar clears")
        XCTAssertNil(childInTree.content,
                     "the walk recurses down the children first")
        XCTAssertEqual(owner.cachedVariantCount, NSNumber(value: 0),
                       "setCachedVariantCount:0 lands")
        XCTAssertEqual(owner.metadataStatistics().invalidateCalls, 1,
                       "the reset finishes with the statistics invalidation")
        // The sort gate: the base supports manual sorting, so the
        // manual order survives (the folder override's fallback
        // stays covered by the hierarchy suite).
        owner.sortOrder = SortIDs.manualSortID
        owner.resetToAutomaticSortingIfNeeded()
        XCTAssertEqual(owner.sortOrder, SortIDs.manualSortID,
                       "a collection that supports manual sorting keeps its order (0x124550)")
    }

    // MARK: - The lifecycle family (milestone 53: 0x1224b0,
    // 0x1236e8, 0x123818, 0x126938..0x12b8f8)

    func testTheLifecycleFamily() {
        // imagePaths: the [image path] collect over [self images]
        // (0x126cc4).
        let owner = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        owner.isVariantBased = true
        // The m70 images() law answers the content's own images -
        // a link content with ImageBase-backed images carries the
        // paths the collect reads.
        let realImage = CloudOnlyImageFixture(
            imageUUID: "img-u", path: "/v/a.raw", context: nil)
        realImage.rowid = 201
        realImage.itemVariants = [FixtureContentVariant(rowid: 300, index: 0)]
        realImage.itemPick = realImage.itemVariants[0]
        let emptyImage = CloudOnlyImageFixture(
            imageUUID: "img-e", path: "", context: nil)
        emptyImage.rowid = 202
        emptyImage.itemVariants = [FixtureContentVariant(rowid: 320, index: 0)]
        emptyImage.itemPick = emptyImage.itemVariants[0]
        let realLink = FixtureContentLink(rowid: 101)
        realLink.itemImage = realImage
        let emptyLink = FixtureContentLink(rowid: 102)
        emptyLink.itemImage = emptyImage
        let pathContent = CollectionContent(
            links: [realLink, emptyLink], selectedVariantsRowIDs: [],
            compareVariantsRowIDs: [], owner: owner)
        owner.content = pathContent
        XCTAssertEqual(owner.imagePaths(), ["/v/a.raw"],
                       "the image paths collect; the nil-path stand-in never joins (0x126cc4)")
        // directlyContainedImageLinks: the [link collection]
        // compare (0x126fa4).
        let linkOwner = FixtureLinkOwnerCollection(uuid: UUID().uuidString, context: nil)
        let owned = makeTwoLinkContent(owner: linkOwner)
        linkOwner.content = owned.content
        owned.linkA.itemCollection = linkOwner
        XCTAssertEqual(linkOwner.directlyContainedImageLinks().count, 1,
                       "the link whose collection IS the receiver joins (0x126fa4)")
        XCTAssertTrue(linkOwner.directlyContainedImageLinks().first === owned.linkA)
        // The parent handler pair over a shared content: the
        // includesChildContents gate, the content remove/add, the
        // upward forward (0x128734/0x1224b0).
        let parent = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        parent.includesChildren = true
        parent.content = owned.content
        linkOwner.parent = parent
        let itemsBefore = owned.content.items.count
        linkOwner.detachChildContents()
        XCTAssertEqual(owned.content.items.count, itemsBefore - 2,
                       "the parent handler removed the child's links from the content (0x128734)")
        linkOwner.attachChildContents()
        XCTAssertEqual(owned.content.items.count, itemsBefore,
                       "the add mirror rebuilt the link's items (0x1224b0)")
        // stowAway + the cache invalidation recursion
        // (0x126938/0x1236e8).
        owner.parent = parent
        owner.stowAway()
        XCTAssertEqual(owner.linkStowAwayCalls, 2,
                       "the walk sends stowAway per link (0x126938)")
        XCTAssertEqual(owner.invalidateCacheCalls, 1,
                       "stowAway finishes with the cache invalidation")
        XCTAssertEqual(parent.invalidateCacheCalls, 1,
                       "the aggregating parent (the PARENT's includesChildContents gate) invalidates its own cache (0x1236e8)")
        let plain = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        owner.parent = plain
        owner.invalidateImagePropertiesCache()
        XCTAssertEqual(plain.invalidateCacheCalls, 0,
                       "a non-aggregating parent is never notified (the PARENT's gate)")
        XCTAssertEqual(owner.invalidateCacheCalls, 2)
        // project: the super column read, the root fallback
        // (0x126a94).
        XCTAssertNil(owner.project(),
                     "the unported column answers nil; a document-less collection has no root (0x126a94)")
        XCTAssertEqual(owner.projectFetchCalls, 1)
        // freeze: the depth counter (0x12b70c/0x12b750/0x12b794).
        let frozenChild = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        XCTAssertFalse(frozenChild.isFrozen)
        frozenChild.freeze()
        frozenChild.freeze()
        XCTAssertTrue(frozenChild.isFrozen)
        XCTAssertEqual(frozenChild.freezeCount, 2)
        frozenChild.unfreeze()
        XCTAssertTrue(frozenChild.isFrozen,
                      "the depth stays non-zero while frozen (0x12b794)")
        frozenChild.unfreeze()
        XCTAssertFalse(frozenChild.isFrozen)
        // hasFrozenChildren: the walk + the unloaded-folder abort
        // (0x12b7ac).
        let treeParent = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        let folder = MOCatalogFolderCollection(uuid: UUID().uuidString, context: nil)
        frozenChild.freeze()
        treeParent.children = [folder, frozenChild]
        XCTAssertFalse(treeParent.hasFrozenChildren(),
                       "the unloaded folder child aborts the walk with NO (0x12b7ac)")
        folder.childrenLoaded = true
        XCTAssertTrue(treeParent.hasFrozenChildren(),
                      "the loaded folder passes the gate; the frozen child answers")
        treeParent.children = [folder]
        XCTAssertFalse(treeParent.hasFrozenChildren(),
                       "an unfrozen subtree answers NO")
        // makePersistable: the super law, the wasTransient gate,
        // the relation-row cascade (0x12b8f8).
        let persisting = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        persisting.isVariantBased = true
        let persistedContent = makeTwoLinkContent(owner: persisting)
        persisting.content = persistedContent.content
        persisting.addStates(0x40)
        persisting.makePersistable()
        XCTAssertFalse(persisting.isTransient,
                       "the super law cleared the 0x40 bit")
        XCTAssertEqual(persisting.superMakePersistableCalls, 1)
        XCTAssertEqual(persisting.linkMakePersistableCalls, 2,
                       "the transient cascade walks every link (0x12b8f8)")
        XCTAssertEqual(persisting.propertyMakePersistableCalls, 0,
                       "the unported property fetch answers empty")
        XCTAssertEqual(persisting.imageInCollectionPropertiesCalls, 1,
                       "the property fetch demand records")
        persisting.makePersistable()
        XCTAssertEqual(persisting.superMakePersistableCalls, 2)
        XCTAssertEqual(persisting.linkMakePersistableCalls, 2,
                       "a non-transient collection skips the cascade")
        // pathLocations / insertNewImageProperties: the unported
        // context demands (0x12b6c0/0x123818).
        XCTAssertTrue(owner.pathLocations().isEmpty,
                      "the unported context fetch answers empty (0x12b6c0)")
        XCTAssertEqual(owner.pathLocationsForCollectionIDCalls, 1)
        XCTAssertNil(owner.insertNewImageProperties())
        XCTAssertEqual(owner.insertNewImagePropertiesCalls, 1)
    }

    // MARK: - The accessor tail and lifecycle basics (milestone 54:
    // 0x11e3cc..0x12bda0)

    func testTheAccessorTailAndLifecycleBasics() {
        let owner = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        owner.isVariantBased = true
        // description: the name format (0x11e3cc).
        owner.name = "My Album"
        XCTAssertTrue(owner.description.hasPrefix("RecordingMOCollection"),
                      "the format takes the class first (0x5e7100)")
        XCTAssertTrue(owner.description.hasSuffix(", name: \"My Album\""),
                      "the format renders the name")
        // The plain tail pairs (0x12bb8c..0x12bcec).
        XCTAssertFalse(owner.isImportCollection)
        owner.isImportCollection = true
        XCTAssertTrue(owner.isImportCollection)
        XCTAssertFalse(owner.canPublishRatingOrTagChangesToNotificationCenter)
        XCTAssertNil(owner.cloudStatus)
        XCTAssertNil(owner.cloudSessionUuid)
        XCTAssertFalse(owner.shouldHandlePrimaryLocked)
        XCTAssertFalse(owner.servedByLiveForStudio)
        XCTAssertFalse(owner.selectedVariantsChanged)
        XCTAssertNil(owner.previouslySelectedCount)
        XCTAssertNil(owner.delegate)
        XCTAssertNil(owner.lastResortTime)
        XCTAssertNil(owner.pendingResortTimer)
        // isSyncing / isHideable (0x11f9d0/0x12aef8).
        XCTAssertFalse(owner.isSyncing, "the constant NO (0x11f9d0)")
        XCTAssertFalse(owner.isHideable)
        owner.addStates(0x40)
        XCTAssertTrue(owner.isHideable,
                      "isHideable tails to isTransient (0x12aef8)")
        owner.removeStates(0x40)
        // isCapturing: the bracketed pair (0x12b664/0x12b674).
        XCTAssertFalse(owner.isCapturing)
        owner.isCapturing = true
        XCTAssertTrue(owner.isCapturing)
        XCTAssertEqual(owner.valueWillKeys, ["isCapturing"],
                       "the setter brackets the store with the isCapturing pair (0x5e7640)")
        XCTAssertEqual(owner.valueDidKeys, ["isCapturing"])
        // setObserving: the guard + the demand (0x11f6d0).
        owner.setObserving(true)
        XCTAssertTrue(owner.isObserving)
        XCTAssertEqual(owner.observingRegistrationCalls, 1)
        owner.setObserving(true)
        XCTAssertEqual(owner.observingRegistrationCalls, 1,
                       "the same-value guard is the no-op")
        owner.setObserving(false)
        XCTAssertEqual(owner.observingRegistrationCalls, 2)
        // cloudID: the format (0x12bacc).
        owner.databaseRowID = 42
        owner.dateCreated = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(owner.cloudID(), "42100.000000",
                       "the format concatenates the document uuid, the rowid and the creation time (0x5e7660)")
        // collectionAnalyticsReporter: the lazy demand (0x1287bc).
        XCTAssertNil(owner.collectionAnalyticsReporter())
        XCTAssertEqual(owner.analyticsReporterBuildCalls, 1)
        XCTAssertNil(owner.collectionAnalyticsReporter())
        XCTAssertEqual(owner.analyticsReporterBuildCalls, 2,
                       "the nil build never caches")
        // savingBlock: the snapshots + the demand (0x11ed20).
        XCTAssertNil(owner.savingBlock())
        XCTAssertEqual(owner.savingBlockCalls, 1)
        // projectForChildrenCollections: the project tail
        // (0x12a0f8).
        XCTAssertNil(owner.projectForChildrenCollections(),
                     "the base tails to project - nil without a document")
        XCTAssertEqual(owner.projectFetchCalls, 1)
        // setParent: the transitions (0x12ab10).
        let child = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        let newParent = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        child.parent = owner
        owner.includesChildren = true
        child.setParent(newParent)
        XCTAssertTrue(child.parent === newParent,
                      "the dance lands the new parent")
        child.setParent(newParent)
        XCTAssertTrue(child.parent === newParent,
                      "the same-parent guard is the no-op")
        child.setParent(nil)
        XCTAssertNil(child.parent,
                     "the nil transition takes the plain store path")
        // imagePropertiesCache: the lazy build + the invalidation
        // rebuild (0x12348c/0x1236e8).
        XCTAssertTrue(owner.imagePropertiesCache().isEmpty)
        XCTAssertEqual(owner.imageInCollectionPropertiesCalls, 1,
                       "the lazy build fetches the property rows")
        owner.invalidateImagePropertiesCache()
        XCTAssertFalse(owner.imagePropertiesCacheBuilt,
                       "the invalidation clears the built flag - the next read rebuilds")
        _ = owner.imagePropertiesCache()
        XCTAssertEqual(owner.imageInCollectionPropertiesCalls, 2,
                       "the rebuild re-fetches")
    }

    // MARK: - The primary-variant setter family (milestone 55:
    // 0x11fbdc..0x121960)

    func testThePrimaryVariantSetterFamily() {
        let owner = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        owner.isVariantBased = true
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        let accessor = built.content.filteredVariantsAccessor!
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        let variantA2 = built.imageA.itemVariants[1] as! FixtureContentVariant
        // The variants' owning image (the fixture poses it
        // manually - the save/pause laws read it).
        variantA1.itemImage = built.imageA
        variantA2.itemImage = built.imageA
        // The UNSELECTED path: the variant becomes the whole
        // selection; the raw primary store NEVER runs (0x11ff78).
        owner.setPrimaryVariant(variantA2)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "an unselected variant first becomes the whole selection")
        XCTAssertNil(owner.primaryVariant,
                     "the unselected path selects without the raw primary store")
        XCTAssertEqual(owner.primaryVariantWillChangeNotificationCalls, 1)
        XCTAssertEqual(owner.primaryVariantDidChangeNotificationCalls, 1)
        XCTAssertEqual(owner.primaryVariantUndoCalls, 0)
        XCTAssertEqual(owner.primaryVariantResortCalls, 1)
        // The SELECTED path: the raw setter with the undo and
        // analytics brackets (0x11fd64).
        owner.setPrimaryVariant(variantA2)
        XCTAssertTrue(owner.primaryVariant === variantA2,
                      "the selected variant takes the raw store")
        XCTAssertEqual(owner.primaryVariantUndoCalls, 1)
        XCTAssertEqual(owner.primaryVariantAnalyticsWillChangeCalls, 1)
        XCTAssertEqual(owner.primaryVariantAnalyticsDidChangeCalls, 1)
        XCTAssertEqual(owner.primaryVariantSetCalls, 1,
                       "the super store lands through the CollectionBase law")
        // A DIFFERENT unselected variant: the old primary's image
        // saves its settings; the selection replaces; the primary
        // KEEPS the old value (the measured law).
        owner.setPrimaryVariant(variantA1)
        XCTAssertEqual(owner.saveSettingsIfNeededCalls, 1,
                       "the old primary's image saves its settings")
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 0))
        XCTAssertTrue(owner.primaryVariant === variantA2,
                      "the unselected path leaves the primary untouched")
        // The NIL path: everything deselects, no notifications.
        owner.setPrimaryVariant(nil)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "the nil variant deselects everything")
        XCTAssertEqual(owner.primaryVariantWillChangeNotificationCalls, 3)
        XCTAssertEqual(owner.primaryVariantDidChangeNotificationCalls, 3)
        XCTAssertFalse(owner.isAutoSelectPaused)
        // setPrimaryWithRowID: the rowid search hands to the
        // setter; no match does nothing (0x11fbdc).
        owner.setPrimaryWithRowID(300)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 0),
                       "the rowid match lands through the setter")
        XCTAssertEqual(owner.primaryVariantResortCalls, 5)
        owner.setPrimaryWithRowID(9999)
        XCTAssertEqual(owner.primaryVariantResortCalls, 5,
                       "a rowid without a match does nothing")
        // The auto-select-pause maintenance (0x120290): the image
        // compare against the last auto-selected image.
        owner.lastAutoSelectedImage = built.imageA
        owner.setPrimaryVariant(variantA1)
        XCTAssertFalse(owner.isAutoSelectPaused,
                       "the matching image keeps the auto-select running")
        owner.lastAutoSelectedImage = built.imageB
        owner.setPrimaryVariant(variantA1)
        XCTAssertTrue(owner.isAutoSelectPaused,
                      "a differing image pauses the auto-select")
        // The same-pointer guard of the raw setter (0x11fd64).
        let undoBefore = owner.primaryVariantUndoCalls
        owner._setPrimaryVariant(owner.primaryVariant)
        XCTAssertEqual(owner.primaryVariantUndoCalls, undoBefore,
                       "the same-pointer guard is the no-op")
        // The primaryPath pair (0x11fd14/0x121960/0x121958).
        XCTAssertFalse(owner.hasRelativePathStyle,
                       "the constant NO (0x121958)")
        owner.setPrimaryPath("/x")
        XCTAssertEqual(owner.primaryPath, "/x")
        owner._releasePrimaryPath()
        XCTAssertNil(owner.primaryPath,
                     "the release clears the ivar (0x121960)")
    }

    func testThePrimaryVariantShiftFamily() {
        let owner = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        owner.isVariantBased = true
        let built = makeTwoLinkContent(owner: owner, selected: [300, 310, 320])
        owner.content = built.content
        let accessor = built.content.filteredVariantsAccessor!
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        let variantA2 = built.imageA.itemVariants[1] as! FixtureContentVariant
        let variantB1 = built.imageB.itemVariants[0] as! FixtureContentVariant
        variantA1.itemImage = built.imageA
        variantA2.itemImage = built.imageA
        variantB1.itemImage = built.imageB

        // indexOfNewPrimaryVariantAfterShift: the raw path with
        // fewer than two selected (0x1204bc).
        accessor.setSelectedVariants([variantA1])
        XCTAssertEqual(
            owner.indexOfNewPrimaryVariant(afterShift: true, by: 1, withCurrentIndex: 0), 1,
            "the single-selection path answers the raw index math")
        XCTAssertEqual(
            owner.indexOfNewPrimaryVariant(afterShift: false, by: 1, withCurrentIndex: 1), 0,
            "the backward sign flip answers the raw index math")
        XCTAssertEqual(
            owner.indexOfNewPrimaryVariant(afterShift: true, by: 2, withCurrentIndex: 1),
            NSNotFound, "an index past the count answers NSNotFound")
        XCTAssertEqual(
            owner.indexOfNewPrimaryVariant(afterShift: false, by: 1, withCurrentIndex: 0),
            NSNotFound, "a negative index answers NSNotFound")

        // The circular walk (0x120468) over the selected {0, 2}.
        accessor.setSelectedVariants([variantA1, variantB1])
        XCTAssertEqual(
            owner.indexOfNewPrimaryVariant(afterShift: true, by: 1, withCurrentIndex: 0), 2,
            "the walk skips the unselected index 1")
        XCTAssertEqual(
            owner.indexOfNewPrimaryVariant(afterShift: true, by: 1, withCurrentIndex: 2), 0,
            "forward past the last wraps to the FIRST selected index")
        XCTAssertEqual(
            owner.indexOfNewPrimaryVariant(afterShift: false, by: 1, withCurrentIndex: 0), 2,
            "backward past the first wraps to the LAST selected index")
        XCTAssertEqual(
            owner.indexOfNewPrimaryVariant(afterShift: true, by: 2, withCurrentIndex: 0), 2,
            "a two-step forward lands on the selected index 2")

        // shiftPrimaryVariantForward: the missing-primary and the
        // zero-by gates (0x120558/0x120588).
        XCTAssertNil(
            owner.shiftPrimaryVariantForward(
                true, by: 1, changeIt: true, alterSelection: true, selectLastIfNeeded: true),
            "a missing primary answers nil")
        owner._setPrimaryVariant(variantA1)
        XCTAssertTrue(
            owner.shiftPrimaryVariantForward(
                true, by: 0, changeIt: true, alterSelection: true, selectLastIfNeeded: true)
                === variantA1,
            "a zero by answers the current primary")
        // The not-in-resulting log (0x5e73a0).
        let stranger = FixtureContentVariant(rowid: 999, index: 0)
        owner._setPrimaryVariant(stranger)
        XCTAssertNil(
            owner.shiftPrimaryVariantForward(true, by: 1, changeIt: false, alterSelection: false),
            "a primary outside the resulting variants answers nil")
        XCTAssertEqual(owner.shiftPrimaryNotInResultingLogCalls, 1)

        // The unselected-primary log (0x5e73c0) and the
        // selectLastIfNeeded far-end law (0x120674).
        owner._setPrimaryVariant(variantA1)
        accessor.setSelectedVariants([variantA2])
        XCTAssertNil(
            owner.shiftPrimaryVariantForward(
                true, by: 5, changeIt: false, alterSelection: false, selectLastIfNeeded: false),
            "without selectLastIfNeeded the missing index answers nil")
        XCTAssertTrue(
            owner.shiftPrimaryVariantForward(
                true, by: 5, changeIt: false, alterSelection: false, selectLastIfNeeded: true)
                === variantB1,
            "the forward far end answers the LAST variant")
        XCTAssertEqual(
            owner.shiftPrimaryUnselectedLogCalls, 2,
            "the unselected primary logs and continues (once per call)")
        XCTAssertTrue(
            owner.shiftPrimaryVariantForward(
                false, by: 5, changeIt: false, alterSelection: false, selectLastIfNeeded: true)
                === variantA1,
            "the backward far end answers the FIRST variant (index 0)")

        // changeIt NO answers untouched (0x120784).
        owner._setPrimaryVariant(variantA1)
        accessor.setSelectedVariants([variantA1, variantA2])
        XCTAssertTrue(
            owner.shiftPrimaryVariantForward(true, by: 1, changeIt: false, alterSelection: true)
                === variantA2,
            "the walk answers the variant at the new index")
        XCTAssertTrue(owner.primaryVariant === variantA1,
                      "changeIt NO leaves the primary alone")

        // changeIt YES with alterSelection: the fresh primary and
        // the OLD index deselected (0x1206b4).
        owner._setPrimaryVariant(variantA1)
        let resortBefore = owner.primaryVariantResortCalls
        XCTAssertTrue(
            owner.shiftPrimaryVariantForward(true, by: 1, changeIt: true, alterSelection: true)
                === variantA2,
            "the fresh primary answers")
        XCTAssertTrue(owner.primaryVariant === variantA2)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "alterSelection deselects the old index")
        XCTAssertEqual(owner.primaryVariantResortCalls, resortBefore + 1,
                       "the change rides the measured setPrimaryVariant: law")

        // A selected target with !alterSelection keeps the pair.
        owner._setPrimaryVariant(variantA1)
        accessor.setSelectedVariants([variantA1, variantA2])
        _ = owner.shiftPrimaryVariantForward(true, by: 1, changeIt: true, alterSelection: false)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet([0, 1]),
                       "a selected target with !alterSelection keeps the old index selected")

        // nextPrimaryVariantExcludingIndexes (0x1207ac).
        var flag = true
        owner._setPrimaryVariant(variantA1)
        XCTAssertTrue(
            owner.nextPrimaryVariant(
                excludingIndexes: IndexSet(), isNextPrimaryVariantSelected: &flag)
                === variantA1,
            "an empty excluding set answers the current primary")
        XCTAssertTrue(flag)
        XCTAssertTrue(
            owner.nextPrimaryVariant(
                excludingIndexes: IndexSet(integer: 2), isNextPrimaryVariantSelected: &flag)
                === variantA1,
            "an excluding set without the primary answers the current primary")
        accessor.setSelectedVariants([variantA1, variantA2, variantB1])
        XCTAssertTrue(
            owner.nextPrimaryVariant(
                excludingIndexes: IndexSet(integer: 0), isNextPrimaryVariantSelected: &flag)
                === variantA2,
            "the forward candidate with the matching image answers")
        owner._setPrimaryVariant(variantA2)
        XCTAssertTrue(
            owner.nextPrimaryVariant(
                excludingIndexes: IndexSet(integer: 1), isNextPrimaryVariantSelected: &flag)
                === variantA1,
            "the backward candidate wins on the image match (imageA)")
        XCTAssertTrue(flag, "the selected-minus-excluded candidates keep the flag YES")
        // The full-range fallback (0x1208a0): every selected index
        // excluded.
        accessor.setSelectedVariants([variantA1])
        owner._setPrimaryVariant(variantA1)
        flag = true
        XCTAssertTrue(
            owner.nextPrimaryVariant(
                excludingIndexes: IndexSet(integer: 0), isNextPrimaryVariantSelected: &flag)
                === variantA2,
            "the fallback walks the full range minus the excluding set")
        XCTAssertFalse(flag, "the fallback answers the out-parameter NO")
        // No candidate at all.
        flag = true
        XCTAssertNil(
            owner.nextPrimaryVariant(
                excludingIndexes: IndexSet(integersIn: 0..<3),
                isNextPrimaryVariantSelected: &flag),
            "an empty candidate set answers nil")
        XCTAssertFalse(flag)
        // No forward candidate: the backward answers unchecked
        // (the cbz at 0x120a0c).
        accessor.setSelectedVariants([variantA1, variantA2])
        owner._setPrimaryVariant(variantB1)
        flag = true
        XCTAssertTrue(
            owner.nextPrimaryVariant(
                excludingIndexes: IndexSet(integer: 2), isNextPrimaryVariantSelected: &flag)
                === variantA2,
            "without a forward candidate the backward answers without the image check")

        // changeSelectionToNextSuitableVariants (0x120ab4): the
        // disjoint gate.
        owner._setPrimaryVariant(variantA1)
        accessor.setSelectedVariants([variantA1])
        let poBefore = owner.poFilterCalls
        let setBefore = owner.setSelectedVariantsCalls
        owner.changeSelectionToNextSuitableVariants([variantB1])
        XCTAssertEqual(owner.poFilterCalls, poBefore,
                       "a disjoint argument never reaches the filter")
        XCTAssertEqual(owner.setSelectedVariantsCalls, setBefore)

        // The partial replace: the survivors + the next primary.
        accessor.setSelectedVariants([variantA1, variantA2])
        owner._setPrimaryVariant(variantA1)
        owner.valueWillKeys.removeAll()
        owner.valueDidKeys.removeAll()
        owner.changeSelectionToNextSuitableVariants([variantA1])
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 1),
                       "the survivor becomes the selection")
        XCTAssertTrue(owner.primaryVariant === variantA2,
                      "the next primary rides the withPrimaryVariant pair")
        XCTAssertEqual(owner.setSelectedVariantsCalls, setBefore + 1)
        XCTAssertEqual(owner.valueWillKeys,
                       ["selectedVariants", "primaryVariant", "selectedVariants"],
                       "the explicit brackets wrap the content's own pair")
        XCTAssertEqual(owner.valueDidKeys,
                       ["selectedVariants", "primaryVariant", "selectedVariants"])
        XCTAssertEqual(owner.setSelectedVariantsLinkWalkCalls, 1,
                       "the image-bearing survivor records the link-walk demand")

        // The whole-selection replace: the fallback candidate and
        // the single-object forward.
        accessor.setSelectedVariants([variantA1, variantA2])
        owner._setPrimaryVariant(variantA1)
        owner.changeSelectionToNextSuitableVariants([variantA1, variantA2])
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 2),
                       "the whole selection replaces with the fallback candidate")
        XCTAssertTrue(owner.primaryVariant === variantB1,
                      "the thin forward's firstObject becomes the primary")
        XCTAssertTrue(owner.selectedVariantsChanged,
                      "the replace sets the measured byte (the offset slot 0x66c07c)")

        // The nil-next tail: everything excluded answers the empty
        // replace (the bind 0x5b6ec8).
        accessor.setSelectedVariants([variantA1, variantA2])
        owner._setPrimaryVariant(variantA1)
        owner.changeSelectionToNextSuitableVariants([variantA1, variantA2, variantB1])
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "the empty next takes the empty replace")
        XCTAssertNil(owner.primaryVariant,
                     "the empty array's firstObject stores nil")
    }

    func testTheCapturePresentationFamily() {
        MOCollection.resetCaptureSettingsForTesting()
        defer {
            MOCollection.resetCaptureSettingsForTesting()
            UserDefaults.standard.removeObject(forKey: "HotFolderMode")
            UserDefaults.standard.removeObject(forKey: "autoSelectsNewCapture")
            UserDefaults.standard.removeObject(forKey: "autoPauseNewCaptureSelection")
        }

        // The settings class cluster (0x1217f4..0x121954).
        XCTAssertFalse(MOCollection.hotFolderMode)
        MOCollection.setHotFolderMode(true)
        XCTAssertTrue(MOCollection.hotFolderMode)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "HotFolderMode"),
                      "the setter writes the defaults (the key 0x5e71a0)")
        XCTAssertEqual(MOCollection.autoSelectsNewCapture, 0,
                       "the globals start statically zero (0x121954)")
        XCTAssertEqual(MOCollection.autoSelectPauseGeneration, 0)

        // The pause expiry (0x1217a4): the generation bump clears.
        let owner = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        owner.isAutoSelectPaused = true
        XCTAssertTrue(owner.isAutoSelectPaused)
        MOCollection.setAutoSelectsNewCapture(1)
        XCTAssertEqual(MOCollection.autoSelectPauseGeneration, 1,
                       "the mode change bumps the generation (0x68e0c0)")
        XCTAssertFalse(owner.isAutoSelectPaused,
                       "the stale stamp expires the pause byte")
        // The pausing value skips the unpausing bump (the tbnz at
        // 0x121858).
        let generationBefore = MOCollection.autoSelectPauseGeneration
        MOCollection.setAutoPauseNewCaptureSelection(true)
        XCTAssertEqual(MOCollection.autoSelectPauseGeneration, generationBefore,
                       "a pausing value never bumps the generation")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "autoPauseNewCaptureSelection"),
                      "the public setter writes the defaults (0x5e71e0)")
        MOCollection.setAutoPauseNewCaptureSelection(false)
        XCTAssertEqual(MOCollection.autoSelectPauseGeneration, generationBefore + 1,
                       "the unpausing bumps")
        MOCollection.toggleAutoPauseNewCaptureSelection()
        XCTAssertTrue(MOCollection.autoPauseNewCaptureSelection,
                      "the toggle flips through the public setter (0x1218cc)")

        // The fixture: a session-selected owner (the
        // isSelectedCollection chain 0x11f2f4).
        let captureOwner = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        captureOwner.isVariantBased = true
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.selectedCollection = captureOwner
        captureOwner.owningDocument = session
        let built = makeTwoLinkContent(owner: captureOwner, selected: [])
        captureOwner.content = built.content
        let accessor = built.content.filteredVariantsAccessor!
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        let variantA2 = built.imageA.itemVariants[1] as! FixtureContentVariant
        let variantB1 = built.imageB.itemVariants[0] as! FixtureContentVariant
        variantA1.itemImage = built.imageA
        variantA2.itemImage = built.imageA
        variantB1.itemImage = built.imageB
        variantA1.itemVariantUUID = "uuid-300"
        variantA2.itemVariantUUID = "uuid-310"
        variantB1.itemVariantUUID = "uuid-320"
        built.imageA.itemPath = "/capture/a"
        built.imageB.itemPath = "/capture/b"
        XCTAssertEqual(accessor.selectedIndexes, IndexSet())

        // The gate: NOT the selected collection (0x120e3c).
        session.selectedCollection = nil
        captureOwner.possiblyGenerateProxyAndAutoSelect(image: built.imageA, isNewCapture: false)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "the unselected collection never auto-selects")
        XCTAssertEqual(captureOwner.primaryVariantSetCalls, 0)
        XCTAssertEqual(captureOwner.proxyGenerationDemandCalls, 0)

        // The gate: the paused collection (the stamp warms first -
        // the expiry law re-stamps on read).
        session.selectedCollection = captureOwner
        _ = captureOwner.isAutoSelectPaused
        captureOwner.isAutoSelectPaused = true
        captureOwner.possiblyGenerateProxyAndAutoSelect(image: built.imageA, isNewCapture: false)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "the paused collection skips the auto-select")
        captureOwner.isAutoSelectPaused = false

        // The gate: the uncontained first variant.
        let strangerImage = FixtureContentImage(rowid: 203)
        strangerImage.itemVariants = [FixtureContentVariant(rowid: 340, index: 0)]
        captureOwner.possiblyGenerateProxyAndAutoSelect(image: strangerImage, isNewCapture: false)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(),
                       "an image whose first variant is not contained skips")

        // MODE 1 (0x120f58): the immediate select.
        captureOwner.possiblyGenerateProxyAndAutoSelect(image: built.imageA, isNewCapture: false)
        XCTAssertEqual(captureOwner.primaryPath, "/capture/a",
                       "the image's path takes setPrimaryPath:")
        XCTAssertEqual(accessor.selectedIndexes, IndexSet([0, 1]),
                       "the image's variants become the whole selection")
        XCTAssertNil(captureOwner.primaryVariant,
                     "the unselected-pick dance never stores the raw primary")
        XCTAssertTrue(captureOwner.lastAutoSelectedImage === built.imageA,
                      "the image stores into the _lastAutoSelectedImage ivar (0x66c090)")
        XCTAssertEqual(captureOwner.proxyGenerationDemandCalls, 0,
                       "a non-new capture never runs the proxy machinery")

        // MODE 2 (0x121000): the deferred build + the proxy demand.
        MOCollection.setAutoSelectsNewCapture(2)
        captureOwner.possiblyGenerateProxyAndAutoSelect(image: built.imageB, isNewCapture: true)
        XCTAssertEqual(captureOwner.proxyGenerationDemandCalls, 1,
                       "a new capture runs the proxy-generation demand")
        XCTAssertEqual(captureOwner.deferredAutoSelectImages?.count, 1,
                       "mode 2 defers the image into the array ivar (0x66c098)")
        XCTAssertTrue(captureOwner.deferredAutoSelectImages?.first === built.imageB)

        // setPrimaryVariantAndProceedWithNextWhenReadyCapture:
        // (0x1215d8): the pair, the front pop, the UUID-matched
        // next, the document wait.
        captureOwner.deferredAutoSelectImages = [built.imageA, built.imageB]
        captureOwner.deferredAutoSelectUUIDs = ["uuid-320"]
        captureOwner.setPrimaryVariantAndProceedWithNextWhenReadyCapture(built.imageA)
        XCTAssertEqual(captureOwner.primaryPath, "/capture/a")
        XCTAssertEqual(accessor.selectedIndexes, IndexSet([0, 1]))
        XCTAssertTrue(captureOwner.primaryVariant === variantA1,
                      "the pair stores the pick (the m56 law)")
        XCTAssertEqual(captureOwner.deferredAutoSelectImages?.count, 1,
                       "the deferred front popped")
        XCTAssertTrue(captureOwner.deferredAutoSelectImages?.first === built.imageB)
        XCTAssertFalse(captureOwner.deferredAutoSelectUUIDs.contains("uuid-320"),
                       "the consumed UUID removes from the set (0x66c09c)")
        XCTAssertEqual(captureOwner.capturePresentationWaitCalls, 1,
                       "the single selected image takes the document wait (the count == 1)")

        // The direct recursion: the next image's variants span TWO
        // images -> selectedImages count 2 -> waitForBitmapRendering
        // NO -> the proceed recurses (0x1214c8).
        let crossImage = FixtureContentImage(rowid: 204)
        crossImage.itemVariants = [variantA1, variantB1]
        crossImage.itemPick = variantA1
        crossImage.itemPath = "/capture/x"
        captureOwner.deferredAutoSelectImages = [crossImage, built.imageB]
        captureOwner.deferredAutoSelectUUIDs = ["uuid-320"]
        captureOwner.setPrimaryVariantAndProceedWithNextWhenReadyCapture(crossImage)
        XCTAssertEqual(accessor.selectedIndexes, IndexSet(integer: 2),
                       "the recursion lands the next image's pair")
        XCTAssertEqual(captureOwner.primaryPath, "/capture/b",
                       "the recursed pair takes the next image's path")
        XCTAssertTrue(captureOwner.primaryVariant === variantB1)
        XCTAssertEqual(captureOwner.deferredAutoSelectImages?.count, 0,
                       "the recursion drains the deferred queue")
        XCTAssertEqual(captureOwner.capturePresentationWaitCalls, 1,
                       "the two-image selection takes the DIRECT path (no new wait)")
        XCTAssertEqual(captureOwner.setSelectedVariantsCalls, 3,
                       "the three pair calls (the first proceed + the two recursion legs)")
    }

    func testTheAddLinkFamily() {
        // The link-search fixture: an owner carrying the rowid the
        // link's collection compare reads (0x122b2c).
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        owner.rowid = 5001
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        // The links' collection surface points at the owner; the
        // image's inverse link list carries the own link.
        built.linkA.itemCollection = owner
        built.imageA.itemCollectionLinks = [built.linkA]

        // imageLinkRowidForImage: the direct search (0x122bf0).
        XCTAssertEqual(owner.imageLinkRowid(for: built.imageA), 101,
                       "the link whose collection rowid matches answers its rowid")
        XCTAssertTrue(owner.isImageInCollection(built.imageA),
                      "the predicate rides the rowid search (0x122da0)")
        let fetched = owner.linkForImage(built.imageA)
        XCTAssertTrue(fetched === built.linkA,
                      "the fetch stand-in walks the content's image links")
        XCTAssertEqual(owner.linkFetchDemandCalls, 1)
        // An image without an own link answers the sentinel.
        let strangerImage = FixtureContentImage(rowid: 203)
        XCTAssertNil(owner.imageLinkRowid(for: strangerImage))
        XCTAssertFalse(owner.isImageInCollection(strangerImage))
        XCTAssertNil(owner.linkForImage(strangerImage))
        // The child recursion (0x122c6c): the child's own rowid
        // matches the link's collection.
        owner.includesChildren = true
        let child = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        child.rowid = 5002
        owner.children.append(child)
        let childLink = FixtureContentLink(rowid: 103)
        childLink.itemCollection = child
        let otherImage = FixtureContentImage(rowid: 204)
        otherImage.itemCollectionLinks = [childLink]
        XCTAssertEqual(owner.imageLinkRowid(for: otherImage), 103,
                       "the includesChildContents recursion finds the child's link")
        XCTAssertEqual(child.imageLinkRowid(for: otherImage), 103)
        // Without the flag the recursion never runs.
        owner.includesChildren = false
        otherImage.itemCollectionLinks = []
        XCTAssertNil(owner.imageLinkRowid(for: otherImage))

        // The variant side (0x123198/0x12340c).
        let variantLink = FixtureContentLink(rowid: 301)
        variantLink.itemCollection = owner
        variantA1.itemCollectionLinks = [variantLink]
        XCTAssertEqual(owner.variantLinkRowid(for: variantA1), 301)
        XCTAssertTrue(owner.linkForVariant(variantA1) === variantLink)
        XCTAssertNil(owner.variantLinkRowid(for: strangerImage))

        // createNewLinkForVariant: the append is the real
        // observable (0x122fe0).
        owner.createNewLinkForVariant(variantA1)
        XCTAssertEqual(owner.insertNewVariantLinkDemandCalls, 1)
        XCTAssertEqual(owner.linkedVariantRowIDs, [300],
                       "the variant's rowid appends to the linked list")
        // removeLinkForVariant: the rowid removal (0x1230b4).
        owner.removeLinkForVariant(variantA1)
        XCTAssertEqual(owner.linkedVariantRowIDs, [],
                       "the found link removes the variant's rowid")
        XCTAssertEqual(owner.deleteLinkDemandCalls, 1)
        owner.removeLinkForVariant(strangerImage)
        XCTAssertEqual(owner.deleteLinkDemandCalls, 1,
                       "an unknown variant takes the nil-link early return")

        // createNewImageLinkForImage: the gates (0x122538).
        XCTAssertNil(owner.createNewImageLinkForImage(nil))
        XCTAssertEqual(owner.insertNewImageLinkDemandCalls, 0,
                       "the nil gate never reaches the insert")
        XCTAssertNil(owner.createNewImageLinkForImage(built.imageA))
        XCTAssertEqual(owner.insertNewImageLinkDemandCalls, 0,
                       "an image already in the collection never inserts")
        XCTAssertNil(owner.createNewImageLinkForImage(strangerImage))
        XCTAssertEqual(owner.insertNewImageLinkDemandCalls, 1,
                       "a new image records the unported insert demand")

        // insertImageLinkDeletingExisting (0x122788): the nil gate.
        owner.insertImageLinkDeletingExisting(nil)
        XCTAssertEqual(owner.deleteLinkDemandCalls, 1)
        // The full law: the existing link deletes, the new link
        // adds, the primary-path tail fires the m55 setter.
        built.imageA.itemPath = "/capture/a"
        owner.setPrimaryPath("/capture/a")
        let resortBefore = owner.primaryVariantResortCalls
        let newLink = FixtureContentLink(rowid: 104)
        newLink.itemImage = built.imageA
        owner.insertImageLinkDeletingExisting(newLink)
        XCTAssertEqual(owner.deleteLinkDemandCalls, 2,
                       "the existing link takes the DB delete demand")
        XCTAssertEqual(owner.deferredResortDemandCalls, 1,
                       "the primary-path match schedules the deferred tail")
        XCTAssertEqual(owner.primaryVariantResortCalls, resortBefore + 2,
                       "the primary-path tail AND the m64 resultingVariants-removal did-restore both ride the m55 setter law (the content's remove brackets fire the to-many pair on the owner, 0x129d68)")
        XCTAssertEqual(built.content.items.count, 3,
                       "the remove/add pair keeps the content's items")
    }

    // MARK: - The image-properties/collapsed cluster (milestone 59:
    // 0x123774..0x123e34)

    func testThePropertiesCollapseCluster() {
        // propertiesForImage (0x123774): the m54 cache read keyed
        // by the image's rowid.
        let owner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        owner.rowid = 5001
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        let propsA = FixtureImageProperties()
        owner.rawImagePropertiesCache = [built.imageA.rowid: propsA]
        owner.imagePropertiesCacheBuilt = true
        XCTAssertTrue(owner.propertiesForImage(built.imageA) === propsA,
                      "the cache row answers")
        XCTAssertNil(owner.propertiesForImage(built.imageB),
                     "a rowid without a cache entry answers nil")
        // isImageCollapsed (0x123aa8): the nil row answers NO, the
        // row reads the flag.
        XCTAssertFalse(owner.isImageCollapsed(built.imageB))
        propsA.propertiesCollapsed = true
        XCTAssertTrue(owner.isImageCollapsed(built.imageA))
        // isImageCollapsingSupported (0x123a90): the base law
        // answers ![filterEffective] - the filterless collection
        // is the collapsible one; the smart override stays NO.
        XCTAssertTrue(owner.isImageCollapsingSupported)
        XCTAssertFalse(
            MOSmartCollection(uuid: UUID().uuidString, context: nil)
                .isImageCollapsingSupported,
            "the smart override answers the constant NO (0x162824)")

        // getOrCreateProperties (0x12389c): the existing row
        // answers directly.
        XCTAssertTrue(owner.getOrCreateProperties(for: built.imageA) === propsA)
        XCTAssertEqual(owner.insertNewImagePropertiesCalls, 0)
        // The smart-album branch: the fresh row stores SELF and
        // the argument image, then the cache write.
        owner.isSmartAlbum = true
        let smartProps =
            owner.getOrCreateProperties(for: built.imageB) as! FixtureImageProperties
        XCTAssertEqual(owner.insertNewImagePropertiesCalls, 1)
        XCTAssertTrue(smartProps.propertiesCollection === owner,
                      "the smart album stores setCollection:self")
        XCTAssertTrue(smartProps.propertiesImage === built.imageB,
                      "the common tail stores the argument image")
        XCTAssertTrue(
            owner.rawImagePropertiesCache[built.imageB.rowid] === smartProps,
            "the tail writes the row into the cache")
        // The parent gate: the props' collection's PARENT
        // invalidates under the includesChildContents gate (the
        // m53 law).
        let grand = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        grand.includesChildren = true
        owner.parent = grand
        let gatedImage = FixtureContentImage(rowid: 203)
        let gatedProps =
            owner.getOrCreateProperties(for: gatedImage) as! FixtureImageProperties
        XCTAssertTrue(gatedProps.propertiesCollection === owner)
        XCTAssertEqual(grand.invalidateCacheCalls, 1,
                       "the aggregating parent invalidates")
        XCTAssertEqual(owner.invalidateCacheCalls, 0,
                       "the props' collection itself never invalidates here")

        // The link branch: the fresh row stores the LINK's
        // collection - a different object carrying the same rowid.
        let linkOwner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        linkOwner.rowid = 6001
        let linkBuilt = makeTwoLinkContent(owner: linkOwner)
        linkOwner.content = linkBuilt.content
        let linkCollection = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        linkCollection.rowid = 6001
        linkBuilt.linkA.itemCollection = linkCollection
        linkBuilt.imageA.itemCollectionLinks = [linkBuilt.linkA]
        let linkProps =
            linkOwner.getOrCreateProperties(for: linkBuilt.imageA) as! FixtureImageProperties
        XCTAssertEqual(linkOwner.insertNewImagePropertiesCalls, 1)
        XCTAssertTrue(linkProps.propertiesCollection === linkCollection,
                      "the link branch stores the LINK's collection, not self (0x123944)")
        XCTAssertTrue(linkProps.propertiesImage === linkBuilt.imageA)
        XCTAssertTrue(
            linkOwner.rawImagePropertiesCache[linkBuilt.imageA.rowid] === linkProps,
            "the store lands on SELF's cache")
        XCTAssertEqual(linkOwner.linkFetchDemandCalls, 1)

        // setImage:collapsed: (0x123af4) - the collapse through the
        // real link: the guard passes, the link fetch runs twice
        // (the direct fetch + the getOrCreate branch), the fresh
        // row stores the flag, the ancestor loop sends the
        // accessor-level collapse, the undo demands record.
        let collapseOwner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        collapseOwner.rowid = 7001
        let collapseBuilt = makeTwoLinkContent(owner: collapseOwner)
        collapseOwner.content = collapseBuilt.content
        collapseBuilt.linkA.itemCollection = collapseOwner
        collapseBuilt.imageA.itemCollectionLinks = [collapseBuilt.linkA]
        collapseOwner.setImage(collapseBuilt.imageA, collapsed: true)
        let collapseProps =
            collapseOwner.rawImagePropertiesCache[collapseBuilt.imageA.rowid]
                as! FixtureImageProperties
        XCTAssertTrue(collapseProps.propertiesCollapsed,
                      "the setCollapsed: store rides the fresh row")
        XCTAssertEqual(collapseBuilt.content.collapseImageLinkCalls, 1,
                       "the ancestor loop's accessor-level collapse forwards to the content's index-level law")
        XCTAssertEqual(collapseOwner.linkFetchDemandCalls, 2,
                       "the direct fetch + the getOrCreate branch")
        XCTAssertEqual(collapseOwner.collapseUndoRegistrationCalls, 1)
        XCTAssertEqual(collapseOwner.collapseUndoActionNames, ["Collapse Stack"])
        XCTAssertTrue(collapseOwner.isImageCollapsed(collapseBuilt.imageA))
        // The no-op guard: the equal state returns early
        // (0x123b30).
        collapseOwner.setImage(collapseBuilt.imageA, collapsed: true)
        XCTAssertEqual(collapseOwner.collapseUndoRegistrationCalls, 1,
                       "the equal state is the measured no-op")
        // The expand path: the cached row takes the
        // default-value cleanup branch - the delete demand, the
        // props' collection's invalidation, the accessor-level
        // expand, the "Expand Stack" name.
        collapseProps.propertiesCanBeDeletedBecauseValuesAreDefault = true
        collapseOwner.setImage(collapseBuilt.imageA, collapsed: false)
        XCTAssertFalse(collapseProps.propertiesCollapsed)
        XCTAssertEqual(collapseProps.propertiesDeleteCalls, 1,
                       "the default-valued row deletes (0x123ba8)")
        XCTAssertEqual(collapseOwner.invalidateCacheCalls, 1,
                       "the props' collection invalidates after the delete")
        XCTAssertEqual(collapseBuilt.content.expandImageLinkCalls, 1,
                       "the ancestor loop's accessor-level expand forwards to the content law")
        XCTAssertEqual(collapseOwner.collapseUndoRegistrationCalls, 2)
        XCTAssertEqual(collapseOwner.collapseUndoActionNames,
                       ["Collapse Stack", "Expand Stack"])
        XCTAssertFalse(collapseOwner.isImageCollapsed(collapseBuilt.imageA),
                       "the invalidation cleared the cached row")

        // The ancestor climb: the loop visits the props'
        // collection, then the aggregating parent's own link
        // surface (0x123bd4..0x123c48).
        let climbOwner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        climbOwner.rowid = 8001
        let climbBuilt = makeTwoLinkContent(owner: climbOwner)
        climbOwner.content = climbBuilt.content
        let climbParent = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        climbParent.includesChildren = true
        climbParent.content = makeTwoLinkContent(owner: climbParent).content
        climbOwner.parent = climbParent
        climbBuilt.linkA.itemCollection = climbOwner
        climbBuilt.imageA.itemCollectionLinks = [climbBuilt.linkA]
        climbOwner.setImage(climbBuilt.imageA, collapsed: true)
        XCTAssertEqual(climbBuilt.content.collapseImageLinkCalls, 1,
                       "the props' collection level forwards the collapse to its content")
        XCTAssertEqual(
            (climbParent.content as! CollectionContent).collapseImageLinkCalls, 1,
            "the aggregating parent's level forwards the collapse to its own content")
        XCTAssertEqual(climbParent.invalidateCacheCalls, 1,
                       "the getOrCreate parent gate fired on the way in")
        XCTAssertEqual(climbOwner.invalidateCacheCalls, 0)

        // The m56 walk rewire: setSelectedVariants restores a
        // collapsed linked image through the real m58/m59 laws -
        // the LINK's image, not the variant's
        // (0x1260e0..0x126190).
        let walkOwner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        walkOwner.rowid = 9001
        let walkBuilt = makeTwoLinkContent(owner: walkOwner)
        walkOwner.content = walkBuilt.content
        walkBuilt.linkA.itemCollection = walkOwner
        walkBuilt.imageA.itemCollectionLinks = [walkBuilt.linkA]
        let walkVariant = walkBuilt.imageA.itemVariants[0] as! FixtureContentVariant
        walkVariant.itemImage = walkBuilt.imageA
        let walkProps = FixtureImageProperties()
        walkProps.propertiesCollapsed = true
        walkProps.propertiesCollection = walkOwner
        walkOwner.rawImagePropertiesCache = [walkBuilt.imageA.rowid: walkProps]
        walkOwner.imagePropertiesCacheBuilt = true
        walkOwner.setSelectedVariants([walkVariant], withPrimaryVariant: walkVariant)
        XCTAssertFalse(walkProps.propertiesCollapsed,
                       "the walk expands the linked image")
        XCTAssertEqual(walkOwner.setSelectedVariantsLinkWalkCalls, 1)
        XCTAssertEqual(walkOwner.collapseUndoActionNames, ["Expand Stack"],
                       "the restore registers the expand action name")
        XCTAssertEqual(walkBuilt.content.expandImageLinkCalls, 1)
    }

    // MARK: - The imageLinks accessor family (milestone 68:
    // 0x13c96c..0x13cd54)

    func testTheImageLinksAccessorFamily() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        guard let accessor = built.content.imageLinksAccessor else {
            XCTFail("the content builds the links accessor")
            return
        }

        // firstImageLink/lastImageLink (0x13c96c/0x13c9a4): the
        // count guards - an empty accessor answers nil, else
        // imageLinkAtIndex: at the ends.
        XCTAssertTrue(accessor.firstImageLink() === built.linkA)
        XCTAssertTrue(accessor.lastImageLink() === built.linkB)
        accessor.indexes = IndexSet()
        XCTAssertNil(accessor.firstImageLink(),
                     "the empty accessor's count guard answers nil (0x13c980)")
        XCTAssertNil(accessor.lastImageLink())
        accessor.indexes = IndexSet([0, 2])

        // imageLinkAtIndex: (0x13c9e4): the rethinned base
        // objectAtIndex: - the RANK space rides the sparse map.
        XCTAssertTrue(accessor.imageLink(at: 0) === built.linkA)
        XCTAssertTrue(accessor.imageLink(at: 1) === built.linkB,
                      "rank 1 routes through the map to item 2")

        // indexOfImageLink: (0x13caa4): the two-level tail - the
        // base indexOfRowID: answers the ITEM POSITION, then the
        // rank within the index set answers the ACCESSOR ordinal.
        XCTAssertEqual(accessor.indexOfImageLink(built.linkA), 0)
        XCTAssertEqual(accessor.indexOfImageLink(built.linkB), 1,
                       "linkB's item position 2 ranks 1 within the accessor")
        XCTAssertEqual(accessor.indexOfImageLink(nil), NSNotFound,
                       "the nil link's zero rowid never joins the list")
        let foreignLink = FixtureContentLink(rowid: 999)
        XCTAssertEqual(accessor.indexOfImageLink(foreignLink), NSNotFound)

        // containsImageLink: (0x13cadc): the NSNotFound compare.
        XCTAssertTrue(accessor.containsImageLink(built.linkA))
        XCTAssertTrue(accessor.containsImageLink(built.linkB))
        XCTAssertFalse(accessor.containsImageLink(foreignLink))
        XCTAssertFalse(accessor.containsImageLink(nil))

        // allImageLinks (0x13cafc): the tail-jump to the base
        // allObjects.
        XCTAssertEqual(accessor.allImageLinks().count, 2)
        XCTAssertTrue(accessor.allImageLinks()[0] === built.linkA)
        XCTAssertTrue(accessor.allImageLinks()[1] === built.linkB)

        // images (0x13cb00): the content's imagesAtIndexes:map: over
        // the accessor's own index set with the map NIL.
        XCTAssertEqual(accessor.images().count, 2)
        XCTAssertTrue(accessor.images()[0] === built.imageA)
        XCTAssertTrue(accessor.images()[1] === built.imageB)

        // rowIDsOfPickedImages (0x13cb4c): the type-1 rowids over
        // the accessor's index set (the image rowids).
        XCTAssertEqual(accessor.rowIDsOfPickedImages(), [201, 202])

        // variants (0x13cb9c): the FRESH 0..<count index set covers
        // the WHOLE content - the full variant list, not the
        // accessor's slice.
        let variants = accessor.variants()
        XCTAssertEqual(variants.count, 3,
                       "the fresh index set spans the content's three items")
        XCTAssertTrue(variants[0] === built.imageA.itemVariants[0] as? BaseObject)
        XCTAssertTrue(variants[1] === built.imageA.itemVariants[1] as? BaseObject)
        XCTAssertTrue(variants[2] === built.imageB.itemVariants[0] as? BaseObject)

        // collapseImageLinkAtIndex: (0x13cc30): the content's
        // index-level law with the accessor's OWN map - rank 1
        // routes to item 2, the single-item linkB group returns
        // before the marks walk.
        accessor.collapseImageLink(at: 1)
        XCTAssertEqual(built.content.collapseImageLinkCalls, 1,
                       "the atIndex pair forwards to the content seam")
        XCTAssertEqual(built.content.items.reduce(0) { $0 | Int($1.marks) } & 0x80, 0,
                       "the single-item group returns before the marks walk")

        // expandImageLinkAtIndex: (0x13ccc4): the same own-map
        // forwarding.
        accessor.expandImageLink(at: 1)
        XCTAssertEqual(built.content.expandImageLinkCalls, 1,
                       "the atIndex pair forwards to the content seam")

        // collapseImageLink: (0x13cc74): the link's rowid takes the
        // base indexOfRowID: (the item position), then the
        // content's law with the map NIL - the real group walk.
        accessor.collapseImageLink(built.linkA)
        XCTAssertEqual(built.content.collapseImageLinkCalls, 2,
                       "the object pair forwards to the content seam")
        XCTAssertNotEqual(built.content.items[1].marks & 0x80, 0,
                          "the linkA group walk marks the collapsed items (the flag-drop law)")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet([0, 2]),
                       "the collapsed item leaves the filtered surface (the constant-false block)")

        // expandImageLink: (0x13cd08): the same position + NIL-map
        // law - the walk clears the marks and restores the
        // filtered surface.
        accessor.expandImageLink(built.linkA)
        XCTAssertEqual(built.content.expandImageLinkCalls, 2,
                       "the object pair forwards to the content seam")
        XCTAssertEqual(built.content.items.reduce(0) { $0 | Int($1.marks) } & 0x80, 0,
                       "the expand walk clears the 0x80 marks over the group")
        XCTAssertEqual(built.content.filteredVariantsAccessor?.indexes,
                       IndexSet(integersIn: 0..<3),
                       "the metadata-true block restores the collapsed item")
    }

    // MARK: - The manual-sort family (milestone 69:
    // 0x124380..0x1251c4 + the property rebuild 0x11eaa4)

    /// The four-link fixture the reorder laws ride: one variant per
    /// link, the item space 0..<4, the picked-image rowids
    /// [200, 201, 202, 203].
    private func makeFourLinkContent(
        owner: CollectionBase?
    ) -> (content: CollectionContent, links: [FixtureContentLink],
          images: [FixtureContentImage]) {
        var links: [FixtureContentLink] = []
        var images: [FixtureContentImage] = []
        for i in 0..<4 {
            let link = FixtureContentLink(rowid: UInt64(100 + i))
            let image = FixtureContentImage(rowid: UInt64(200 + i))
            let variant = FixtureContentVariant(rowid: UInt64(300 + i), index: 0)
            image.itemVariants = [variant]
            image.itemPick = variant
            link.itemImage = image
            links.append(link)
            images.append(image)
        }
        let content = CollectionContent(
            links: links, selectedVariantsRowIDs: [],
            compareVariantsRowIDs: [], owner: owner)
        return (content, links, images)
    }

    /// Wires an owner for the link searches (the m58 law): each
    /// link's collection + each image's links.
    private func wireManualSortOwner(
        _ owner: LinkSearchOwnerCollection,
        content: CollectionContent,
        links: [FixtureContentLink], images: [FixtureContentImage]
    ) {
        owner.content = content
        for (link, image) in zip(links, images) {
            link.itemCollection = owner
            image.itemCollectionLinks = [link]
        }
    }

    func testTheManualSortIndexCacheAndItsGates() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        // The lazy fetch: the demand records once, the ivar caches.
        XCTAssertTrue(owner.manualSortIndexes().isEmpty)
        XCTAssertEqual(owner.fetchManualSortIndexesForCollectionCalls, 1,
                       "the lazy getter fetches on the first read (0x124448)")
        XCTAssertTrue(owner.manualSortIndexes().isEmpty)
        XCTAssertEqual(owner.fetchManualSortIndexesForCollectionCalls, 1,
                       "the ivar caches the fetched dictionary")
        XCTAssertFalse(owner.hasManualSorting,
                       "an empty dictionary carries no manual sorting")
        // The inserted branch: the fresh empty WITHOUT the fetch.
        let inserted = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        inserted.isInserted = true
        XCTAssertTrue(inserted.manualSortIndexes().isEmpty)
        XCTAssertEqual(inserted.fetchManualSortIndexesForCollectionCalls, 0,
                       "an inserted collection answers the fresh empty (0x124424)")
        // The prepare: the undo snapshot + the fresh empty ivar.
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        owner.resetManualSorting()
        XCTAssertEqual(owner.manualSortIndexes(), [201: 1, 202: 2],
                       "the reset writes the 1-based positions over the picked rowids")
        owner.prepareForChangingManualSortIndexes()
        XCTAssertTrue(owner.manualSortIndexes().isEmpty,
                      "the prepare stores the fresh empty dictionary (0x124644)")
        XCTAssertEqual(owner.manualSortIndexesBeforeLastChange, [201: 1, 202: 2],
                       "the snapshot keeps what the undo block would restore")
        XCTAssertEqual(owner.prepareForChangingManualSortIndexesCalls, 2,
                       "the reset's prepare + this prepare")
        XCTAssertTrue(owner.hasManualSorting == false)
    }

    func testTheManualSortPropertyRebuildWalk() {
        let owner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        owner.rowid = 6901
        let built = makeTwoLinkContent(owner: owner)
        wireManualSortOwner(
            owner, content: built.content,
            links: [built.linkA, built.linkB], images: [built.imageA, built.imageB])
        // Two cached property rows - one carrying a stale position -
        // and a foreign row no dictionary entry names.
        let propsA = FixtureImageProperties()
        let propsB = FixtureImageProperties()
        propsB.propertiesManualSortIndexAsNSNumber = 42
        let foreignProps = FixtureImageProperties()
        foreignProps.propertiesManualSortIndexAsNSNumber = 9
        owner.rawImagePropertiesCache = [201: propsA, 202: propsB, 999: foreignProps]
        owner.imagePropertiesCacheBuilt = true

        owner.resetManualSorting()
        XCTAssertEqual(propsA.propertiesManualSortIndexAsNSNumber, 1,
                       "the walk stores the 1-based position on the image's row (0x11ecec)")
        XCTAssertEqual(propsB.propertiesManualSortIndexAsNSNumber, 2)
        XCTAssertNil(foreignProps.propertiesManualSortIndexAsNSNumber,
                    "the clear pass nils every cached row (0x11eb6c)")
        XCTAssertEqual(owner.manualSortImageFetchCalls, 2,
                       "one context fetch per dictionary entry (0x458960)")
        XCTAssertEqual(owner.updateImageInCollectionPropertiesWithManualSortIndexesCalls, 1)
        XCTAssertEqual(owner.manualSortIndexes(), [201: 1, 202: 2])
    }

    func testManuallySortCollectionReordersZeroBasedOverRowids() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        owner.rowid = 6902
        let built = makeFourLinkContent(owner: owner)
        wireManualSortOwner(
            owner, content: built.content, links: built.links, images: built.images)
        owner.sortOrder = SortIDs.manualSortID

        // The count guard: a partial input logs and returns.
        owner.manuallySortCollection([built.images[2]])
        XCTAssertEqual(owner.manualSortCountMismatchLogCalls, 1,
                       "the count mismatch only logs (0x124b54)")
        XCTAssertEqual(owner.prepareForChangingManualSortIndexesCalls, 0,
                       "the guards return before the undo prepare")
        // The missing-link guard: a foreign image aborts the sort.
        let foreign = FixtureContentImage(rowid: 999)
        owner.manuallySortCollection(
            [built.images[0], built.images[1], built.images[2], foreign])
        XCTAssertEqual(owner.manualSortMissingLinkLogCalls, 1,
                       "the missing link only logs (0x124b8c)")
        XCTAssertEqual(owner.prepareForChangingManualSortIndexesCalls, 0)
        XCTAssertTrue(owner.manualSortIndexes().isEmpty,
                      "the aborted sort never touches the dictionary")
        // The full request reorders 0-based over the asked order:
        // image D first, then A, B, C.
        owner.manuallySortCollection(
            [built.images[3], built.images[0], built.images[1], built.images[2]])
        XCTAssertEqual(owner.manualSortIndexes(),
                       [203: 0, 200: 1, 201: 2, 202: 3],
                       "the new order is 0-based over the requested sequence")
        XCTAssertEqual(owner.manualSortIndexesBeforeLastChange, [:],
                       "the undo prepare captured the pre-sort dictionary")
        XCTAssertEqual(owner.prepareForChangingManualSortIndexesCalls, 1)
        XCTAssertEqual(owner.contentResortCalls, 1,
                       "the tail sends the content resort")
        XCTAssertEqual(owner.updateImageInCollectionPropertiesWithManualSortIndexesCalls, 1)
    }

    func testMoveAndSortAndMoveImageLinksReassignTheRowidIndexes() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        owner.rowid = 6903
        let built = makeFourLinkContent(owner: owner)
        wireManualSortOwner(
            owner, content: built.content, links: built.links, images: built.images)
        owner.sortOrder = SortIDs.manualSortID

        // The move: the survivors below, the moved indexes, the
        // survivors above - 1-based positions.
        XCTAssertTrue(owner.moveImageLinks(at: IndexSet([2]), beforeIndex: 0))
        XCTAssertEqual(owner.manualSortIndexes(),
                       [202: 1, 200: 2, 201: 3, 203: 4],
                       "the moved link takes the first position; the rest follow")
        XCTAssertEqual(owner.manualSortIndexesBeforeLastChange, [:],
                       "the undo prepare captured the pre-move dictionary")
        XCTAssertEqual(owner.contentResortCalls, 1)

        XCTAssertTrue(owner.moveImageLinks(at: IndexSet([1, 3]), beforeIndex: 2))
        XCTAssertEqual(owner.manualSortIndexes(),
                       [200: 1, 201: 2, 203: 3, 202: 4],
                       "the moved links land before the insertion point")
        XCTAssertEqual(owner.contentResortCalls, 2)

        // An out-of-range moved index clears the guard: the work
        // copy is restored and the move answers NO.
        let before = owner.manualSortIndexes()
        XCTAssertFalse(owner.moveImageLinks(at: IndexSet([7]), beforeIndex: 0))
        XCTAssertEqual(owner.manualSortIndexes(), before,
                       "the failed move restores the pre-move dictionary (0x124ec0)")
        XCTAssertEqual(owner.contentResortCalls, 2,
                       "the abort never resorts")
        XCTAssertEqual(owner.prepareForChangingManualSortIndexesCalls, 3,
                       "the abort's prepare still ran (the flag answers NO)")

        // sortAndMove: fewer than 2 moved indexes silently return.
        owner.sortAndMoveImageLinks(at: IndexSet([1])) { _, _ in false }
        XCTAssertEqual(owner.prepareForChangingManualSortIndexesCalls, 3,
                       "the single-index early return runs before the prepare")
        // The sorted moved links take the positions from the first
        // moved index; the comparator stands in for the descriptors.
        // Links 1 and 3 move; the comparator puts link 3 first.
        owner.sortAndMoveImageLinks(at: IndexSet([1, 3])) { lhs, rhs in
            let left = (lhs as? CollectionContentItemBuilding)?.rowid ?? 0
            let right = (rhs as? CollectionContentItemBuilding)?.rowid ?? 0
            return left > right
        }
        XCTAssertEqual(owner.manualSortIndexes(),
                       [200: 1, 203: 2, 201: 3, 202: 4],
                       "the sorted moved links start at the first moved index")
        XCTAssertEqual(owner.contentResortCalls, 3)
        XCTAssertEqual(owner.updateImageInCollectionPropertiesWithManualSortIndexesCalls, 3)
    }

    // MARK: - The variants accessor's link/image views (milestone
    // 70: 0x13d9b8..0x13dac4)

    func testTheVariantsAccessorLinksAndImagesFamily() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        guard let accessor = built.content.unfilteredVariantsAccessor else {
            XCTFail("the content builds the unfiltered variants accessor")
            return
        }

        // imageLinkAtIndex: (0x13d9b8): the content's
        // objectAtIndex:type:map: with the LITERAL type 0 (the link
        // objects, not the accessor's own type 2) and the
        // accessor's OWN map - every item of a group names the
        // group's link.
        XCTAssertTrue(accessor.imageLink(at: 0) === built.linkA)
        XCTAssertTrue(accessor.imageLink(at: 1) === built.linkA,
                      "the second item of linkA's group names the same link")
        XCTAssertTrue(accessor.imageLink(at: 2) === built.linkB)

        // imageLinks (0x13da14): the content's
        // imageLinksForVariantsAtIndexes:map: over the accessor's
        // own index set with the map NIL - the dedup twin.
        XCTAssertEqual(accessor.imageLinks().count, 2)
        XCTAssertTrue(accessor.imageLinks()[0] === built.linkA)
        XCTAssertTrue(accessor.imageLinks()[1] === built.linkB)

        // images (0x13dac4): the content's imagesAtIndexes:map:
        // over the accessor's own index set with the map NIL.
        XCTAssertEqual(accessor.images().count, 2)
        XCTAssertTrue(accessor.images()[0] === built.imageA)
        XCTAssertTrue(accessor.images()[1] === built.imageB)

        // variantsForImageLinkAtIndex:imageLink: (0x13da60): the
        // content's both-ways walk threading the accessor's OWN
        // index set and map; the out-param stores the resolved
        // link.
        var resolvedLink: BaseObject?
        let variants = accessor.variantsForImageLink(at: 0, imageLink: &resolvedLink)
        XCTAssertEqual(
            variants.compactMap { ($0 as? FixtureContentVariant)?.rowid }, [300, 310],
            "the linkA group's variants walk both ways from the index")
        XCTAssertTrue(resolvedLink === built.linkA,
                      "the content resolves the link at the index and stores it (0x1380e4)")

        // A nil out-param still answers the variants.
        XCTAssertEqual(
            accessor.variantsForImageLink(at: 2, imageLink: nil)
                .compactMap { ($0 as? FixtureContentVariant)?.rowid },
            [320],
            "the nil out-param walks the boundary-stopped group")
    }

    // MARK: - The resort/leftover family (milestone 60: the resort
    // base 0x125780, the invalid pair 0x126ed0/0x126f18,
    // directlyContainedVariantLinks 0x12711c,
    // removeAllImageProperties 0x12757c)

    func testTheResortAndLeftoverFamily() {
        // resort (0x125780) - the base law moved from the m15 folder
        // placement: the gate reads the owning document and its
        // closed flag.
        let owner = RecordingMOCollection(uuid: UUID().uuidString, context: nil)
        owner.resort()
        XCTAssertEqual(owner.contentResortCalls, 0,
                       "a collection without an owning document never resorts")
        owner.owningDocument = NSObject()
        owner.resort()
        XCTAssertEqual(owner.contentResortCalls, 1,
                       "the immediate path records the content resort")
        XCTAssertNotNil(owner.lastResortTime,
                        "the immediate path stamps the resort time")
        owner.resort()
        XCTAssertEqual(owner.contentResortCalls, 1,
                       "the 0.5s throttle holds the second call")
        XCTAssertNotNil(owner.pendingResortTimer,
                        "the throttled call schedules the debounce timer")
        owner.pendingResortTimer?.invalidate()
        owner.pendingResortTimer = nil
        owner.owningDocumentWasClosed = true
        owner.lastResortTime = nil
        owner.resort()
        XCTAssertEqual(owner.contentResortCalls, 1,
                       "a closed owning document stops the resort (documentWasClosed)")
        owner.owningDocumentWasClosed = false

        // removeAllImageProperties (0x12757c): the two-phase walk -
        // only the rows whose collection == self delete; the tail
        // invalidates the cache (the m53 law).
        let propsOwner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        let other = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        let ownProps = FixtureImageProperties()
        ownProps.propertiesCollection = propsOwner
        let foreignProps = FixtureImageProperties()
        foreignProps.propertiesCollection = other
        propsOwner.posedPropertyRows = [ownProps, foreignProps]
        propsOwner.rawImagePropertiesCache = [201: ownProps]
        propsOwner.imagePropertiesCacheBuilt = true
        propsOwner.removeAllImageProperties()
        XCTAssertEqual(ownProps.propertiesDeleteCalls, 1,
                       "the own row deletes (deleteFromManagedObjectContext)")
        XCTAssertEqual(foreignProps.propertiesDeleteCalls, 0,
                       "a foreign row survives the collection filter")
        XCTAssertEqual(propsOwner.removeAllImagePropertiesCalls, 1)
        XCTAssertEqual(propsOwner.invalidateCacheCalls, 1,
                       "the tail invalidates the cache")

        // directlyContainedVariantLinks (0x12711c): the walk over
        // the content variants' collectionLinks keeps the links
        // whose collection == self.
        let linkOwner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        linkOwner.rowid = 9101
        let built = makeTwoLinkContent(owner: linkOwner)
        linkOwner.content = built.content
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        let ownLink = FixtureContentLink(rowid: 105)
        ownLink.itemCollection = linkOwner
        let foreignLink = FixtureContentLink(rowid: 106)
        foreignLink.itemCollection = other
        variantA1.itemCollectionLinks = [ownLink, foreignLink]
        let contained = linkOwner.directlyContainedVariantLinks()
        XCTAssertEqual(contained.count, 1)
        XCTAssertTrue(contained.first === ownLink,
                      "the variant link whose collection == self appends (0x12724c)")
    }

    // MARK: - The variant-change notification quadruplet
    // (milestone 61: 0x12883c..0x128ac8)

    func testTheVariantChangeNotificationQuadruplet() {
        // The will/did pair through the content law (the m44
        // transaction) + the includesChildContents parent climb.
        let owner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        let parentCollection = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        parentCollection.includesChildren = true
        let parentBuilt = makeTwoLinkContent(owner: parentCollection)
        parentCollection.content = parentBuilt.content
        owner.parent = parentCollection
        let variantA3 = FixtureContentVariant(rowid: 330, index: 2)
        built.imageA.itemVariants.append(variantA3)

        owner.variantsWillChange(
            .insertion, valuesAtIndexes: IndexSet(integer: 2),
            forImage: built.imageA, inImageLink: built.linkA)
        XCTAssertEqual(
            built.content.variantsWillChangeCalls, 1,
            "the content takes the will (the image argument drops, 0x1288a8)")
        XCTAssertEqual(built.content.changingVariantItemIndexes, IndexSet(integer: 2))
        XCTAssertEqual(
            parentBuilt.content.variantsWillChangeCalls, 1,
            "the includesChildContents parent climbs with the FULL form (0x128900)")
        owner.variantsDidChange(
            .insertion, valuesAtIndexes: IndexSet(integer: 2),
            forImage: built.imageA, inImageLink: built.linkA)
        XCTAssertEqual(built.content.variantsDidChangeCalls, 1)
        XCTAssertEqual(built.content.items.count, 4,
                       "the content's did half lands the item (the m44 law)")
        XCTAssertEqual(
            parentBuilt.content.variantsDidChangeCalls, 1,
            "the parent's content takes the did too")

        // The climb gate: a parent without includesChildContents
        // never recurses.
        parentCollection.includesChildren = false
        owner.variantsWillChange(
            .insertion, valuesAtIndexes: IndexSet(integer: 2),
            forImage: built.imageA, inImageLink: built.linkA)
        XCTAssertEqual(built.content.variantsWillChangeCalls, 2)
        XCTAssertEqual(
            parentBuilt.content.variantsWillChangeCalls, 1,
            "the climb gate stops the non-aggregating parent")

        // The atomic swap trampolines (0x128a34/0x128a84): the will
        // removes the link, the did adds it back.
        let swapOwner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        let swapBuilt = makeTwoLinkContent(owner: swapOwner)
        swapOwner.content = swapBuilt.content
        let itemsBefore = swapBuilt.content.items.count
        swapOwner.variantsWillChangeForImage(
            swapBuilt.imageA, inImageLink: swapBuilt.linkA)
        XCTAssertEqual(
            swapBuilt.content.items.count, itemsBefore - 2,
            "the will trampoline removes the link's whole group (removeImageLink:)")
        swapOwner.variantsDidChangeForImage(
            swapBuilt.imageA, inImageLink: swapBuilt.linkA)
        XCTAssertEqual(
            swapBuilt.content.items.count, itemsBefore,
            "the did trampoline adds the link back (addImageLink:)")
    }

    // MARK: - The variant property-change family (milestone 62:
    // 0x128ad4/0x128d10/0x12a524)

    func testTheVariantPropertyChangeFamily() {
        // The once-answered keys set rides the injectable registry
        // (the SortIDss/FilterKeys registries are unported).
        MOCollection.variantPropertyChangeKeysOverride =
            ["filename", "rating", "keywords", "basic_rating", "color_tag_index", "exp_date"]
        defer { MOCollection.variantPropertyChangeKeysOverride = nil }

        let owner = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        owner.owningDocument = NSObject()

        // _updateVariantPropertyInMetadataStatistics (0x12a524):
        // the single-value path - the old decrements, the new
        // increments.
        owner._updateVariantPropertyInMetadataStatistics(
            forKey: "rating", oldValue: 3 as AnyObject, newValue: 5 as AnyObject)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls.count, 2)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[0].amount, -1,
                       "the single-value path decrements the old value")
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[0].key, "rating")
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[0].value as? Int, 3)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[1].amount, 1)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[1].value as? Int, 5)
        // The FilterKeys gate: a rejected key never adjusts.
        owner.defaultKeysContainsPropertyKey = { $0 != "rejected" }
        owner._updateVariantPropertyInMetadataStatistics(
            forKey: "rejected", oldValue: nil, newValue: nil)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls.count, 2,
                       "the group gate stops the non-member key")
        owner.defaultKeysContainsPropertyKey = { _ in true }
        // The multi-value path: the added member increments.
        owner.metadataStatistics().adjustCountCalls.removeAll()
        owner._updateVariantPropertyInMetadataStatistics(
            forKey: "keywords",
            oldValue: NSArray(object: "red"),
            newValue: NSArray(objects: "red", "green"))
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls.count, 1,
                       "the surviving member never adjusts (the set difference)")
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[0].amount, 1)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[0].value as? String, "green")
        // The removed side: the leading nil increment when the new
        // set is empty, then the per-member decrement.
        owner.metadataStatistics().adjustCountCalls.removeAll()
        owner._updateVariantPropertyInMetadataStatistics(
            forKey: "keywords", oldValue: NSArray(object: "red"), newValue: nil)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls.count, 2)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[0].amount, 1)
        XCTAssertNil(owner.metadataStatistics().adjustCountCalls[0].value,
                     "the emptied new set takes the leading nil increment")
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[1].amount, -1)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls[1].value as? String, "red")

        // variantPropertyChanged:forKey:oldValue:newValue:
        // (0x128d10): the gates first.
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        variantA1.itemImage = built.imageA
        owner.metadataStatistics().adjustCountCalls.removeAll()
        variantA1.itemTemporaryStyleIsBeingApplied = true
        owner.variantPropertyChanged(variantA1, forKey: "filename", oldValue: nil, newValue: nil)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls.count, 0,
                       "the temporary-style gate is the early return")
        variantA1.itemTemporaryStyleIsBeingApplied = false
        owner.variantPropertyChanged(variantA1, forKey: "unknown_key", oldValue: nil, newValue: nil)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls.count, 0,
                       "the keys-set gate is the early return")
        // The full path: the stats update, the content demand, the
        // different-image resort branch.
        owner.willSortingAffectedByModelKey = { $0 == "filename" }
        owner.variantPropertyChanged(
            variantA1, forKey: "filename", oldValue: 1 as AnyObject, newValue: 2 as AnyObject)
        XCTAssertEqual(owner.metadataStatistics().adjustCountCalls.count, 2,
                       "the stats update runs under the pass-through gate")
        XCTAssertEqual(built.content.variantPropertyChangedCalls, 1,
                       "the content takes the m38 variantPropertyChanged demand")
        XCTAssertEqual(owner.contentResortCalls, 1,
                       "the changed image against the nil primary takes the resort")
        // The equal-primary branch: without selection the resort
        // (the fresh stamp keeps the m60 throttle out of the way).
        owner.lastResortTime = nil
        owner.mPrimaryVariant = variantA1
        owner.variantPropertyChanged(variantA1, forKey: "filename", oldValue: nil, newValue: nil)
        XCTAssertEqual(owner.contentResortCalls, 2,
                       "the equal primary without selection resorts")
        XCTAssertFalse(owner.isPrimaryLocked)
        // The selected branch: the _isPrimaryLocked byte.
        owner.lastResortTime = nil
        owner.selectedInDocument = NSObject()
        owner.variantPropertyChanged(variantA1, forKey: "filename", oldValue: nil, newValue: nil)
        XCTAssertTrue(owner.isPrimaryLocked,
                      "the selected collection sets the _isPrimaryLocked byte (0x66c08c)")
        XCTAssertEqual(owner.contentResortCalls, 2)
        // The shouldHandlePrimaryLocked branch: the byte too.
        owner.selectedInDocument = nil
        owner.shouldHandlePrimaryLocked = true
        owner.variantPropertyChanged(variantA1, forKey: "filename", oldValue: nil, newValue: nil)
        XCTAssertTrue(owner.isPrimaryLocked)
        XCTAssertEqual(owner.contentResortCalls, 2,
                       "the locked-primary handling never resorts")
        // The metadata-change delegate branch: the three keys.
        owner.canPublishRatingOrTagChangesToNotificationCenter = true
        owner.variantPropertyChanged(
            variantA1, forKey: "rating", oldValue: 0 as AnyObject, newValue: 5 as AnyObject)
        XCTAssertEqual(owner.variantMetadataDidChangeCalls.count, 0,
                       "a non-member key never reaches the delegate")
        owner.variantPropertyChanged(
            variantA1, forKey: "basic_rating", oldValue: 0 as AnyObject, newValue: 5 as AnyObject)
        XCTAssertEqual(owner.variantMetadataDidChangeCalls.count, 1)
        XCTAssertTrue(owner.variantMetadataDidChangeCalls[0].variant === variantA1)
        XCTAssertEqual(owner.variantMetadataDidChangeCalls[0].key, "basic_rating")
        // The parent recursion: the includesChildContents parent
        // takes the FULL form.
        let parentCollection = PropertiesOwnerCollection(uuid: UUID().uuidString, context: nil)
        parentCollection.includesChildren = true
        owner.parent = parentCollection
        owner.variantPropertyChanged(
            variantA1, forKey: "rating", oldValue: 1 as AnyObject, newValue: 2 as AnyObject)
        XCTAssertEqual(parentCollection.metadataStatistics().adjustCountCalls.count, 2,
                       "the gated parent recursion carries the full change")
    }

    // MARK: - The KVO to-one overrides (milestone 63:
    // 0x129010/0x1292e0)

    func testTheKVOValueForKeyOverrides() {
        let context = ObjectContext()
        let owner = KVOSuperRecordingCollection(uuid: UUID().uuidString, context: context)

        // willChangeValueForKey (0x129010): the selectedVariants
        // intercept - the guards and the undo demand (the intercept
        // never reaches the super; the will side has no observable
        // below, the asm documents it).
        owner.willChangeValue(forKey: "selectedVariants")
        XCTAssertEqual(owner.selectedVariantsUndoCalls, 1,
                       "the intercept records the undo-snapshot demand")
        owner.willChangeSelectedVariants = true
        owner.willChangeValue(forKey: "selectedVariants")
        XCTAssertEqual(owner.selectedVariantsUndoCalls, 1,
                       "the _willChangeSelectedVariants guard returns")
        owner.willChangeSelectedVariants = false
        owner.nextPrimaryVariant = FixtureContentVariant(rowid: 340, index: 0)
        owner.willChangeValue(forKey: "selectedVariants")
        XCTAssertEqual(owner.selectedVariantsUndoCalls, 1,
                       "a pending _nextPrimaryVariant guards the dance")
        owner.nextPrimaryVariant = nil

        // didChangeValueForKey (0x1292e0): the guard byte path
        // never reaches the super (the context stays clean).
        owner.willChangeSelectedVariants = true
        owner.didChangeValue(forKey: "selectedVariants")
        XCTAssertFalse(context.isModified(owner),
                       "the guard path never reaches the super")
        XCTAssertFalse(owner.selectedVariantsChanged,
                       "the guard path skips the tail")
        owner.willChangeSelectedVariants = false
        // The restore: the pending _nextPrimaryVariant spends
        // through the m55 raw store; the tail runs and the super
        // marks the context.
        let built = makeTwoLinkContent(owner: owner, selected: [300])
        owner.content = built.content
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        let variantA2 = built.imageA.itemVariants[1] as! FixtureContentVariant
        owner.nextPrimaryVariant = variantA2
        owner.didChangeValue(forKey: "selectedVariants")
        XCTAssertTrue(owner.primaryVariant === variantA2,
                      "the deferred primary lands through _setPrimaryVariant:")
        XCTAssertTrue(owner.selectedVariantsChanged,
                      "the tail sets the 0x66c07c byte")
        XCTAssertEqual(owner.previouslySelectedCount, NSNumber(value: 0),
                       "setPreviouslySelectedCount:0 clears the count")
        XCTAssertTrue(context.isModified(owner),
                      "the selectedVariants did tail reaches the super")
        // The not-selected fallback: a primary outside the
        // selection falls back to the first selected variant.
        owner.nextPrimaryVariant = nil
        let variantB1 = built.imageB.itemVariants[0] as! FixtureContentVariant
        owner._setPrimaryVariant(variantB1)
        owner.selectedVariantsChanged = false
        owner.didChangeValue(forKey: "selectedVariants")
        XCTAssertTrue(owner.primaryVariant === variantA1,
                      "the not-selected primary falls back to the first selected variant")
        XCTAssertTrue(owner.selectedVariantsChanged)
        // The includesChildContents tail: makePersistable.
        owner.addStates(0x40)
        owner.includesChildren = true
        owner.didChangeValue(forKey: "selectedVariants")
        XCTAssertFalse(owner.checkStates(0x40),
                       "the aggregating collection makes itself persistable")

        // The @"project" branch (0x129404): the children walk with
        // the posed project, then the super.
        let child = KVOSuperRecordingCollection(uuid: UUID().uuidString, context: nil)
        owner.children.append(child)
        let project = FixtureContentLink(rowid: 350)
        owner.posedProject = project
        owner.didChangeValue(forKey: "project")
        XCTAssertTrue(child.projectStore === project,
                      "each child takes _setProject: with the children project")
        // Any other key takes the plain super.
        owner.didChangeValue(forKey: "name")
        XCTAssertTrue(context.isModified(owner))
    }

    // MARK: - The KVO to-many overrides (milestone 64:
    // 0x129694/0x129ca4)

    func testTheKVOToManyResultingVariantsBranches() {
        let context = ObjectContext()
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: context)
        let built = makeTwoLinkContent(owner: owner, selected: [300])
        owner.content = built.content
        let variantA1 = built.imageA.itemVariants[0] as! FixtureContentVariant
        let variantA2 = built.imageA.itemVariants[1] as! FixtureContentVariant
        variantA1.itemImage = built.imageA
        variantA2.itemImage = built.imageA
        owner._setPrimaryVariant(variantA1)

        // The unselected-candidate removal (0x12974c): the m56 law
        // answers the next primary, the INVERTED out-parameter sets
        // the byte, the undo demand records (0x1297bc).
        owner.willChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "resultingVariants")
        XCTAssertTrue(owner.nextPrimaryVariant === variantA2,
                      "the next-primary candidate defers through the ivar (0x129798)")
        XCTAssertTrue(owner.willChangeSelectedVariants,
                      "the byte takes the inverted out-parameter (0x1297b4)")
        XCTAssertEqual(owner.selectedVariantsUndoCalls, 1,
                       "an UNSELECTED candidate registers the undo snapshot")
        // The restore (0x129d5c): the public setPrimaryVariant: law
        // spends the candidate, the slot nils.
        owner.didChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "resultingVariants")
        XCTAssertTrue(owner.primaryVariant === variantA2,
                      "the deferred candidate lands through setPrimaryVariant:")
        XCTAssertNil(owner.nextPrimaryVariant,
                     "the did-restore nils the slot (0x129d70)")
        XCTAssertFalse(owner.willChangeSelectedVariants)

        // The selected-candidate removal: the candidates survive
        // the excluding set, no undo registers (the tbnz 0x1297b8).
        let owner2 = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: context)
        let built2 = makeTwoLinkContent(owner: owner2, selected: [300, 310])
        owner2.content = built2.content
        let variant2A1 = built2.imageA.itemVariants[0] as! FixtureContentVariant
        let variant2A2 = built2.imageA.itemVariants[1] as! FixtureContentVariant
        variant2A1.itemImage = built2.imageA
        variant2A2.itemImage = built2.imageA
        owner2._setPrimaryVariant(variant2A1)
        owner2.willChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "resultingVariants")
        XCTAssertTrue(owner2.nextPrimaryVariant === variant2A2)
        XCTAssertFalse(owner2.willChangeSelectedVariants,
                       "a selected candidate keeps the byte clear")
        XCTAssertEqual(owner2.selectedVariantsUndoCalls, 0,
                       "a selected candidate never registers the undo")
        owner2.didChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "resultingVariants")
        XCTAssertTrue(owner2.primaryVariant === variant2A2)

        // The fallback (0x12a0a0): a nil candidate with the byte
        // set re-enters the to-one KVO machinery BELOW the override
        // - the manual cycle's super didChangeValueForKey reaches
        // BaseObject's context hook.
        let owner3 = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: context)
        let built3 = makeTwoLinkContent(owner: owner3, selected: [300])
        owner3.content = built3.content
        let variant3A1 = built3.imageA.itemVariants[0] as! FixtureContentVariant
        owner3._setPrimaryVariant(variant3A1)
        owner3.willChange(.removal, valuesAt: IndexSet(integersIn: 0..<3),
                          forKey: "resultingVariants")
        XCTAssertNil(owner3.nextPrimaryVariant,
                     "the empty candidate set answers nil")
        XCTAssertTrue(owner3.willChangeSelectedVariants)
        XCTAssertEqual(owner3.selectedVariantsUndoCalls, 1)
        XCTAssertFalse(context.isModified(owner3))
        owner3.didChange(.removal, valuesAt: IndexSet(integersIn: 0..<3),
                         forKey: "resultingVariants")
        XCTAssertNil(owner3.primaryVariant,
                     "the manual cycle stores the nil primary through _setPrimaryVariant:")
        XCTAssertFalse(owner3.willChangeSelectedVariants)
        XCTAssertTrue(context.isModified(owner3),
                      "the fallback's super didChangeValueForKey reaches the context hook")

        // The non-removal changes never enter the branch (the cmp
        // #3 at 0x129744).
        owner3.willChange(.insertion, valuesAt: IndexSet(integer: 0), forKey: "resultingVariants")
        XCTAssertNil(owner3.nextPrimaryVariant)
        XCTAssertFalse(owner3.willChangeSelectedVariants)
    }

    func testTheKVOToManyUnfilteredVariantsBranches() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner, selected: [], compare: [300])
        owner.content = built.content
        XCTAssertEqual((owner.compareVariants() ?? []).count, 1)

        // The removal branch (0x129940): the statistics invalidate,
        // the compare-variants prune records the demand.
        owner.willChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "unfilteredVariants")
        XCTAssertEqual(owner.metadataStatisticsObject?.invalidateCalls, 1,
                       "the removal invalidates the metadata statistics (0x12995c)")
        XCTAssertEqual(owner.setCompareVariantsDemand.count, 1,
                       "the pruned copy records the setCompareVariants: demand")
        XCTAssertTrue(owner.setCompareVariantsDemand[0].isEmpty,
                      "the removed variant leaves the compare copy empty")
        // A removal that prunes NOTHING still invalidates - the
        // count gate only guards the demand (0x1299f8).
        owner.willChange(.removal, valuesAt: IndexSet(integer: 2), forKey: "unfilteredVariants")
        XCTAssertEqual(owner.setCompareVariantsDemand.count, 1,
                       "an untouched compare list never re-records")
        XCTAssertEqual(owner.metadataStatisticsObject?.invalidateCalls, 2,
                       "every removal-will invalidates the statistics")
        // The insertion on the WILL side never enters the branch.
        owner.willChange(.insertion, valuesAt: IndexSet(integer: 0), forKey: "unfilteredVariants")
        XCTAssertEqual(owner.metadataStatisticsObject?.invalidateCalls, 2,
                       "the will side never runs the insertion branch")
        // The did insertion branch.
        owner.didChange(.insertion, valuesAt: IndexSet(integer: 0), forKey: "unfilteredVariants")
        XCTAssertEqual(owner.metadataStatisticsObject?.invalidateCalls, 3)
        // The did removal never enters the branch.
        owner.didChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "unfilteredVariants")
        XCTAssertEqual(owner.metadataStatisticsObject?.invalidateCalls, 3)
    }

    func testTheKVOToManyImageLinksBranches() {
        let owner = ProjectPosingCollection(uuid: UUID().uuidString, context: nil)
        let project = MOProjectCollection(uuid: UUID().uuidString, context: nil)
        owner.posedProject = project
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.selectedCollection = owner
        owner.owningDocument = session
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content

        // The will removal on the SELECTED collection (0x129a58):
        // the per-link image watch demands record.
        owner.willChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "imageLinks")
        XCTAssertEqual(owner.imageLinkStopWatchingFilesystemCalls, 1)
        XCTAssertEqual(owner.imageLinkCancelProxyCheckCalls, 1)
        XCTAssertEqual(owner.imageLinkCancelStateCheckCalls, 1,
                       "each affected link's image takes the three-stop family")
        XCTAssertEqual(project.kvoDeepNotificationCalls, 1,
                       "the project notification records (0x129b64)")
        // The will INSERTION still notifies - the receiver's own
        // removal gate (0x160754) denies the walk.
        owner.willChange(.insertion, valuesAt: IndexSet(integer: 0), forKey: "imageLinks")
        XCTAssertEqual(owner.imageLinkStopWatchingFilesystemCalls, 1,
                       "the will loop only runs for a removal")
        XCTAssertEqual(project.kvoDeepNotificationCalls, 1,
                       "the MOProjectCollection will receiver gates the insertion away")
        // The did insertion on the SELECTED collection: the
        // schedule family records, the receiver accepts.
        owner.didChange(.insertion, valuesAt: IndexSet(integer: 0), forKey: "imageLinks")
        XCTAssertEqual(owner.imageLinkScheduleStateCheckCalls, 1)
        XCTAssertEqual(owner.imageLinkScheduleProxyCheckCalls, 1)
        XCTAssertEqual(owner.imageLinkStartWatchingFilesystemCalls, 1)
        XCTAssertEqual(project.kvoDeepNotificationCalls, 2,
                       "the did notification records (0x129f18)")
        // The did REMOVAL notifies but the receiver gates it.
        owner.didChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "imageLinks")
        XCTAssertEqual(owner.imageLinkScheduleStateCheckCalls, 1,
                       "the did loop only runs for an insertion")
        XCTAssertEqual(project.kvoDeepNotificationCalls, 2,
                       "the MOProjectCollection did receiver gates the removal away")
        // An UNSELECTED collection never walks the links, the
        // notification still fires.
        session.selectedCollection = nil
        owner.willChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "imageLinks")
        XCTAssertEqual(owner.imageLinkStopWatchingFilesystemCalls, 1,
                       "the unselected collection skips the stop loop (0x129a60)")
        XCTAssertEqual(project.kvoDeepNotificationCalls, 3,
                       "the notification is unconditional over the selection state")
    }

    func testTheKVOToManyChildrenBranches() {
        let owner = KVOSuperRecordingCollection(uuid: UUID().uuidString, context: nil)
        let childA = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        let childB = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        owner.children = [childA, childB]
        let posedProject = FixtureContentLink(rowid: 360)
        owner.posedProject = posedProject

        // The did insertion (0x129fac): each child at the indexes
        // takes the children project.
        owner.didChange(.insertion, valuesAt: IndexSet(integer: 0), forKey: "children")
        XCTAssertTrue(childA.projectStore === posedProject,
                      "the inserted child takes _setProject: (0x12a054)")
        XCTAssertNil(childB.projectStore,
                     "the child outside the indexes is untouched")
        // The will removal (0x129b88): the child at the indexes
        // loses the project.
        owner.willChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "children")
        XCTAssertNil(childA.projectStore,
                     "the removed child's project clears (0x129c1c)")
        XCTAssertNil(childB.projectStore)
        // Non-matching changes never enter the branches.
        owner.didChange(.removal, valuesAt: IndexSet(integer: 0), forKey: "children")
        owner.willChange(.insertion, valuesAt: IndexSet(integer: 0), forKey: "children")
        XCTAssertNil(childA.projectStore)
        XCTAssertNil(childB.projectStore)
    }

    // MARK: - The child-gate and name-uniquifying family
    // (milestone 65: 0x12a8c0..0x12b320)

    func testTheChildGatesAndTheNameUniquifyingFamily() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)

        // The base constants (0x12a8c0/0x12a8c8).
        XCTAssertFalse(owner.allowsChildrenOfClass(MOCollection.self),
                       "the base gate answers the constant NO")
        XCTAssertFalse(owner.allowsChild(nil),
                       "the base child gate answers the constant NO")

        // childrenOfClass: (0x12a8d0): the EXACT-class filter over
        // the children (isMemberOfClass:).
        let plainA = MOCollection(uuid: UUID().uuidString, context: nil)
        let plainB = MOCollection(uuid: UUID().uuidString, context: nil)
        let temp = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let fixtureChild = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        owner.children = [plainA, temp, fixtureChild, plainB]
        XCTAssertEqual(owner.childrenOfClass(MOCollection.self).count, 2,
                       "the exact-class walk keeps the two plain collections")
        XCTAssertTrue(owner.childrenOfClass(MOCollection.self)[0] === plainA)
        XCTAssertTrue(owner.childrenOfClass(MOCollection.self)[1] === plainB)
        XCTAssertTrue(owner.childrenOfClass(MOTempFolderCollection.self)[0] === temp)
        XCTAssertTrue(owner.childrenOfClass(LinkSearchOwnerCollection.self)[0] === fixtureChild,
                      "a fixture subclass matches its own class")

        // collectionNamed:class: (0x12aefc): the class-filtered
        // name walk.
        plainA.name = "Project"
        fixtureChild.name = "Project"
        XCTAssertTrue(owner.collectionNamed("Project", class: MOCollection.self) === plainA,
                      "the first exact-class match answers")
        XCTAssertTrue(
            owner.collectionNamed("Project", class: LinkSearchOwnerCollection.self)
                === fixtureChild,
            "the class argument filters before the name compare")
        XCTAssertNil(owner.collectionNamed("Missing", class: MOCollection.self))
        XCTAssertNil(owner.collectionNamed(nil, class: MOTempFolderCollection.self),
                      "a nil search name never matches (0x12afd0)")
        temp.name = nil
        XCTAssertNil(owner.collectionNamed(nil, class: MOTempFolderCollection.self),
                     "a nil name column never matches a nil search name")

        // isNameTaken:class: (0x12b06c): the nil-check tail.
        XCTAssertTrue(owner.isNameTaken("Project", class: MOCollection.self))
        XCTAssertFalse(owner.isNameTaken("Missing", class: MOCollection.self))

        // uniquifyCollectionName:class: (0x12b0a0): the free name
        // answers unchanged, the taken one walks the counter.
        XCTAssertEqual(owner.uniquifyCollectionName("Fresh", class: MOCollection.self), "Fresh",
                       "a free name answers unchanged (the cbz at 0x12b0fc)")
        XCTAssertEqual(owner.uniquifyCollectionName("Project", class: MOCollection.self),
                       "Project 1",
                       "the taken name reformats with the counter")
        plainB.name = "Project 1"
        XCTAssertEqual(owner.uniquifyCollectionName("Project", class: MOCollection.self),
                       "Project 2",
                       "the walk keeps the ORIGINAL name and bumps the counter")

        // The class factory (0x12b190): the uniquify ride, the
        // setName and the children insertion.
        let createdParent = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        let namedChild = MOCollection(uuid: UUID().uuidString, context: nil)
        namedChild.name = "Alpha"
        createdParent.children = [namedChild]
        let entityFetchesBefore = MOCollection.entityNameFetchCalls
        // The default creation stand-in answers nil (the CD insert
        // machinery is unported).
        XCTAssertNil(
            MOCollection.collection(named: "Alpha", parent: createdParent, transient: false, index: 1),
            "the default creation stand-in answers nil")
        XCTAssertEqual(createdParent.children.count, 1,
                       "a nil creation never inserts")
        MOCollection.insertNewObjectForEntityNamedAsTransient = { _, _, context in
            MOCollection(uuid: UUID().uuidString, context: context)
        }
        defer {
            MOCollection.insertNewObjectForEntityNamedAsTransient = { _, _, _ in nil }
        }
        let created = MOCollection.collection(
            named: "Alpha", parent: createdParent, transient: false, index: 0)
        XCTAssertEqual(created?.name, "Alpha 1",
                       "the factory rides the uniquify law (0x12b254)")
        XCTAssertEqual(createdParent.children.count, 2)
        XCTAssertTrue(createdParent.children.first === created,
                      "the insertion lands at the index (0x12b2e8)")
        XCTAssertGreaterThan(MOCollection.entityNameFetchCalls, entityFetchesBefore,
                             "the entityName class surface records the fetch")

        // The uuid twin (0x12b320): the setUuid demand.
        let setUuidBefore = MOCollection.setUuidDemandCalls
        let created2 = MOCollection.collection(
            named: "Beta", parent: createdParent, transient: true, index: 1, uuid: "uuid-x")
        XCTAssertEqual(created2?.name, "Beta")
        XCTAssertEqual(MOCollection.setUuidDemandCalls, setUuidBefore + 1,
                       "the uuid twin records the setUuid: demand")
        XCTAssertEqual(createdParent.children.count, 3)
        XCTAssertTrue(createdParent.children[1] === created2)

        // A nil parent answers nil all the way down.
        XCTAssertNil(
            MOCollection.collection(named: "X", parent: nil, transient: false, index: 0),
            "a nil parent answers nil (the msgSend-to-nil chain)")
    }

    // MARK: - The search/cloud-sync and queue family (milestone 66:
    // 0x12a3b0/0x126684/0x11e33c/0x122234)

    func testTheSearchManagerLazyGetter() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        XCTAssertNil(owner.searchManager())
        XCTAssertEqual(owner.newSearchManagerCalls, 1,
                       "the fresh getter records the newSearchManager demand (0x457ca0)")
        XCTAssertEqual(owner.loadFromXMLSearchCriteriaCalls, 0,
                       "a nil manager never reaches the load demand")
        XCTAssertNil(owner.searchManager())
        XCTAssertEqual(owner.newSearchManagerCalls, 2,
                       "the nil stand-in never caches - every call re-attempts")
        MOCollection.newSearchManagerFactory = { NSObject() }
        defer { MOCollection.newSearchManagerFactory = { nil } }
        let posed = owner.searchManager()
        XCTAssertEqual(owner.newSearchManagerCalls, 3)
        XCTAssertEqual(owner.loadFromXMLSearchCriteriaCalls, 1,
                       "a landed manager takes the load demand (0x455320)")
        XCTAssertTrue(owner.searchManager() === posed,
                      "the landed manager caches in the ivar (0x12a3e8)")
        XCTAssertEqual(owner.newSearchManagerCalls, 3,
                       "the cached path never re-attempts")
    }

    func testCollectionSessionFolderFlagMasksTheBuiltIns() {
        let owner = ProjectPosingCollection(uuid: UUID().uuidString, context: nil)
        let project = BuiltInPosingProjectCollection(uuid: UUID().uuidString, context: nil)
        owner.posedProject = project
        XCTAssertEqual(owner.collectionSessionFolderFlag(), 0,
                       "a collection outside the built-ins answers zero")
        project.posedCapture = owner
        XCTAssertEqual(owner.collectionSessionFolderFlag(), 1,
                       "the capture collection raises bit 0 (0x1266f8)")
        project.posedMoveTo = owner
        XCTAssertEqual(owner.collectionSessionFolderFlag(), 3,
                       "the moveTo collection raises bit 1 (0x126708)")
        project.posedProcess = owner
        XCTAssertEqual(owner.collectionSessionFolderFlag(), 7,
                       "the process collection raises bit 2 (0x126744)")
        project.posedTrash = owner
        XCTAssertEqual(owner.collectionSessionFolderFlag(), 15,
                       "the trash collection raises bit 3 (0x126780)")
    }

    func testTheImageCheckQueueClassSurface() {
        XCTAssertEqual(MOCollection.imageCheckQueue.name, "imageCheckQueue",
                       "the dispatch_once block names the queue (0x5e70e0)")
        XCTAssertEqual(MOCollection.imageCheckQueue.maxConcurrentOperationCount, 1,
                       "the block sets the max concurrent operation count (0x467340)")
        XCTAssertTrue(MOCollection.imageCheckQueue === MOCollection.imageCheckQueue,
                     "the once-only global caches the queue")
    }

    func testUpdateCloudSyncStateClearsTheLinkImages() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        owner.owningDocument = session
        let link = FixtureContentLink(rowid: 101)
        let image = CloudOnlyImageFixture(
            imageUUID: "uuid-img", path: "/cloud/a", context: nil)
        image.isCloudOnly = true
        link.itemImage = image

        // The catalog-document gate: documentType != 0 returns.
        session.documentType = 1
        owner.updateCloudSyncState([link])
        XCTAssertTrue(image.isCloudOnly,
                      "a catalog document never runs the walk (0x122294)")
        // The deny: nothing matches.
        session.documentType = 0
        owner.updateCloudSyncState([link])
        XCTAssertTrue(image.isCloudOnly,
                      "a collection outside every gate keeps the flag")
        // The selected-collection flag path.
        session.selectedCollection = owner
        owner.updateCloudSyncState([link])
        XCTAssertFalse(image.isCloudOnly,
                       "the selected collection clears the link image's cloud-only flag (0x122428)")
        // The session-folder containment gate.
        image.isCloudOnly = true
        session.selectedCollection = nil
        // The tree is the source of truth: the session-folder gate
        // needs an MOSessionFolderCollection child of the root.
        let root = MOCollection(uuid: UUID().uuidString, context: nil)
        session.sessionRootCollection = root
        let sessionFolderOwner = MOSessionFolderCollection(uuid: UUID().uuidString, context: nil)
        sessionFolderOwner.owningDocument = session
        root.children.append(sessionFolderOwner)
        sessionFolderOwner.updateCloudSyncState([link])
        XCTAssertFalse(image.isCloudOnly,
                       "the arranged session-folder containment runs the walk (0x122388)")
        // The user-favourite containment gate: the exact
        // MOFolderCollection children.
        image.isCloudOnly = true
        let favouriteOwner = MOFolderCollection(uuid: UUID().uuidString, context: nil)
        favouriteOwner.owningDocument = session
        root.children = [favouriteOwner]
        favouriteOwner.updateCloudSyncState([link])
        XCTAssertFalse(image.isCloudOnly,
                       "the arranged user-favourite containment runs the walk (0x122374)")
        // The capture-collection flag path.
        image.isCloudOnly = true
        root.children = []
        session.captureCollection = owner
        owner.updateCloudSyncState([link])
        XCTAssertFalse(image.isCloudOnly,
                       "the capture collection flag runs the walk (0x1222fc)")
        // The process-collection flag path.
        image.isCloudOnly = true
        session.captureCollection = nil
        session.processCollection = owner
        owner.updateCloudSyncState([link])
        XCTAssertFalse(image.isCloudOnly,
                       "the process collection flag runs the walk (0x122330)")
    }

    // MARK: - The KVO observer callback (milestone 67: 0x126384)

    func testTheKVOObserverCallbackBranches() {
        let owner = LinkSearchOwnerCollection(uuid: UUID().uuidString, context: nil)
        let built = makeTwoLinkContent(owner: owner)
        owner.content = built.content
        // The image-check context (0x1265d0): checkImages.
        owner.observeValue(
            forKeyPath: nil, of: nil, change: nil,
            context: MOCollection.imageCheckObserverContext)
        XCTAssertEqual(owner.scheduleStateCheckCalls, 2,
                       "the image-check context rides checkImages (0x442fa0)")

        // The search-criteria context (0x126434): the setter
        // demands, then the old/new isEqual gate.
        owner.observeValue(
            forKeyPath: nil, of: nil, change: [.oldKey: "x", .newKey: "x"],
            context: MOCollection.searchCriteriaObserverContext)
        XCTAssertEqual(owner.searchCriteriaSetCalls, 1,
                       "the search-criteria setter demand records (0x469c80)")
        XCTAssertEqual(owner.filterCriteriaSetCalls, 1,
                       "the filter-criteria setter demand records (0x4641c0)")
        XCTAssertEqual(owner.protectedUndoDemandCalls, 0,
                       "an EQUAL old/new pair never refilters")
        // A DIFFERENT pair takes the @"filter" bracket + refilter.
        owner.observeValue(
            forKeyPath: nil, of: nil, change: [.oldKey: "x", .newKey: "y"],
            context: MOCollection.searchCriteriaObserverContext)
        XCTAssertEqual(owner.protectedUndoDemandCalls, 1,
                       "a DIFFERENT pair takes the filter bracket + refilter (0x45d2c0)")
        // A NIL change dictionary: the msgSend-to-nil isEqual
        // answers NO - the refilter runs.
        owner.observeValue(
            forKeyPath: nil, of: nil, change: nil,
            context: MOCollection.searchCriteriaObserverContext)
        XCTAssertEqual(owner.protectedUndoDemandCalls, 2,
                       "a nil old answers isEqual: NO - the refilter runs")
        // The includesChildContents tail: makePersistable.
        owner.addStates(0x40)
        owner.includesChildren = true
        owner.observeValue(
            forKeyPath: nil, of: nil, change: [.oldKey: "x", .newKey: "x"],
            context: MOCollection.searchCriteriaObserverContext)
        XCTAssertFalse(owner.checkStates(0x40),
                       "the aggregating collection makes itself persistable")
        XCTAssertEqual(owner.searchCriteriaSetCalls, 4)

        // The statistics context (0x126558): the isAlive gate + the demands.
        owner.observeValue(
            forKeyPath: nil, of: nil, change: nil,
            context: MOCollection.statisticsObserverContext)
        XCTAssertEqual(owner.serializedStatisticsFetchCalls, 1,
                       "the statistics block records the serializedStatistics fetch")
        XCTAssertEqual(owner.collectionSearchStatsSetCalls, 1,
                       "the statistics sink demand records (0x462ae0)")
        owner.isAlive = false
        owner.observeValue(
            forKeyPath: nil, of: nil, change: nil,
            context: MOCollection.statisticsObserverContext)
        XCTAssertEqual(owner.serializedStatisticsFetchCalls, 1,
                       "a dead collection never records the statistics demands")

        // Any other context takes the plain super - NSObject's
        // unhandled-observer raise (the measured msgSendSuper2 at
        // 0x12642c rides the same law); the tests never cross
        // raises, the branch falls through by construction.
    }
}

/// The link fixture: a BaseObject adopting the item-building protocol
/// with the measured link surfaces.
private final class FixtureContentLink: BaseObject, CollectionContentItemBuilding {
    var rowid: UInt64
    var itemImage: CollectionContentItemBuilding?
    var itemCollection: CollectionContentItemBuilding?
    init(rowid: UInt64) {
        self.rowid = rowid
        super.init(managedObjectContext: nil)
    }
}

/// The image fixture with the variants surface.
private final class FixtureContentImage: BaseObject, CollectionContentItemBuilding {
    var rowid: UInt64
    var itemVariants: [CollectionContentItemBuilding] = []
    /// The measured pick (0x45a840) the remove family rides.
    var itemPick: CollectionContentItemBuilding?
    /// The path surface the capture laws feed to setPrimaryPath:
    /// (0x459f00).
    var itemPath: String?
    /// The image's collection links (0x443a00) - the link-rowid
    /// searches walk it.
    var itemCollectionLinks: [CollectionContentItemBuilding] = []
    init(rowid: UInt64) {
        self.rowid = rowid
        super.init(managedObjectContext: nil)
    }
}

/// The variant fixture with the index surface.
private final class FixtureContentVariant: BaseObject, CollectionContentItemBuilding {
    var rowid: UInt64
    var itemIndex: Int
    /// The owning image the compare prune rides ([variant image]).
    var itemImage: CollectionContentItemBuilding?
    /// The UUID surface the deferred capture bookkeeping keys on
    /// (0x472a60).
    var itemVariantUUID: String?
    /// The variant's collection links (0x443a00) - the variant-side
    /// link searches walk it.
    var itemCollectionLinks: [CollectionContentItemBuilding] = []
    /// The transient-style flag (0x46f8e0) the m62 property-change
    /// family gates on.
    var itemTemporaryStyleIsBeingApplied = false
    /// The KVC surface the delegation tests ride (the @objc
    /// exposure makes it key-value coding compliant).
    @objc public var rating: Int = 0
    init(rowid: UInt64, index: Int) {
        self.rowid = rowid
        self.itemIndex = index
        super.init(managedObjectContext: nil)
    }
}

/// The owner-collection fixture with the collapse surface.
private final class FixtureContentOwnerCollection: CollectionBase, CollectionContentItemBuilding {
    var rowid: UInt64 = 0
    var collapsedImages: Set<UInt64> = []
    func itemIsImageCollapsed(_ image: CollectionContentItemBuilding) -> Bool {
        collapsedImages.contains(image.rowid)
    }
}

/// The owner-side notification recorder (the recording-only pattern).
private final class NotificationRecorderCollection: CollectionBase {
    var valueWillKeys: [String] = []
    var valueDidKeys: [String] = []
    var atWillKeys: [String] = []
    var atDidKeys: [String] = []
    override func willChangeValue(forKey key: String) {
        valueWillKeys.append(key)
    }
    override func didChangeValue(forKey key: String) {
        valueDidKeys.append(key)
    }
    override func willChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        atWillKeys.append(key)
    }
    override func didChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        atDidKeys.append(key)
    }
}

/// The MOCollection recorder: the notification-recording owner
/// with the real filter surface (the search predicate reaches the
/// variantPropertyChanged evaluation demands).
private final class RecordingMOCollection: MOCollection {
    var atWillKeys: [String] = []
    var atDidKeys: [String] = []
    var valueWillKeys: [String] = []
    var valueDidKeys: [String] = []
    /// The m53 lifecycle surfaces: the includesChildContents gate
    /// and the cache-invalidation counter.
    var includesChildren = false
    var invalidateCacheCalls = 0
    override var includesChildContents: Bool { includesChildren }
    override func invalidateImagePropertiesCache() {
        invalidateCacheCalls += 1
        super.invalidateImagePropertiesCache()
    }
    override func willChangeValue(forKey key: String) {
        valueWillKeys.append(key)
    }
    override func didChangeValue(forKey key: String) {
        valueDidKeys.append(key)
    }
    override func willChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        atWillKeys.append(key)
    }
    override func didChange(
        _ change: NSKeyValueChange, valuesAt indexes: IndexSet, forKey key: String
    ) {
        atDidKeys.append(key)
    }
}

/// The link-owner fixture (m53): a MOCollection conforming to the
/// item-building protocol so the [link collection] === receiver
/// compare of directlyContainedImageLinks resolves.
private final class FixtureLinkOwnerCollection: MOTempFolderCollection,
    CollectionContentItemBuilding
{
    var rowid: UInt64 = 0
    func itemIsImageCollapsed(_ image: CollectionContentItemBuilding) -> Bool { false }
}

/// The link-search fixture (m58): a MOCollection carrying the rowid
/// the link's collection compare reads, with the child-recursion
/// flag for the link-rowid searches.
private class LinkSearchOwnerCollection: MOCollection,
    CollectionContentItemBuilding
{
    var rowid: UInt64 = 0
    var includesChildren = false
    override var includesChildContents: Bool { includesChildren }
}

/// The m59 cluster fixture: a link-search owner answering the
/// property-row entity-creation demand with the stand-in row and
/// counting the cache invalidation.
private final class PropertiesOwnerCollection: LinkSearchOwnerCollection {
    var invalidateCacheCalls = 0
    var insertedProps: [FixtureImageProperties] = []
    /// The m60 removeAllImageProperties fixture: the property rows
    /// the m53 fetch stand-in answers.
    var posedPropertyRows: [BaseObject] = []
    override func imageInCollectionProperties() -> [BaseObject] {
        _ = super.imageInCollectionProperties()
        return posedPropertyRows
    }
    override func insertNewImageProperties() -> BaseObject? {
        _ = super.insertNewImageProperties()
        let props = FixtureImageProperties()
        insertedProps.append(props)
        return props
    }
    override func invalidateImagePropertiesCache() {
        invalidateCacheCalls += 1
        super.invalidateImagePropertiesCache()
    }
}

/// The property-row fixture (the MOImageInCollectionProperties
/// stand-in the m59 cluster stores in the cache).
private final class FixtureImageProperties: BaseObject, ImagePropertiesBuilding {
    var propertiesImage: BaseObject?
    var propertiesCollection: BaseObject?
    var propertiesCollapsed = false
    var propertiesCanBeDeletedBecauseValuesAreDefault = false
    var propertiesDeleteCalls = 0
    var propertiesManualSortIndexAsNSNumber: NSNumber?
    func propertiesDeleteFromManagedObjectContext() {
        propertiesDeleteCalls += 1
    }
    init() {
        super.init(managedObjectContext: nil)
    }
}

/// The m63 KVO fixture: the posed project serves the @"project"
/// did-branch walk (the super forwarding is observed through the
/// context's modified set - BaseObject's didChangeValue side
/// effect).
private final class KVOSuperRecordingCollection: LinkSearchOwnerCollection {
    /// The posed project the @"project" did-branch walks.
    var posedProject: BaseObject?
    override public func projectForChildrenCollections() -> BaseObject? {
        posedProject
    }
}

/// The m64 imageLinks-branch fixture: the posed project answers the
/// [self project] send the collection:willChange:imageLinksAtIndexes:
/// notifications ride (the MOProjectCollection receiver records).
private final class ProjectPosingCollection: LinkSearchOwnerCollection {
    var posedProject: BaseObject?
    override public func project() -> BaseObject? {
        posedProject
    }
}

/// The m66 built-in posing fixture: the four built-in getters answer
/// the posed collections (the flag law reads them per bit).
private final class BuiltInPosingProjectCollection: MOProjectCollection {
    var posedCapture: CollectionBase?
    var posedMoveTo: CollectionBase?
    var posedProcess: CollectionBase?
    var posedTrash: CollectionBase?
    override public var captureCollection: MOCollection? {
        posedCapture as? MOCollection
    }
    override public var moveToCollection: MOCollection? {
        posedMoveTo as? MOCollection
    }
    override public var processCollection: MOCollection? {
        posedProcess as? MOCollection
    }
    override public var trashCollection: MOCollection? {
        posedTrash as? MOCollection
    }
}

/// The m66 cloud-only image fixture: an ImageBase-backed link image
/// carrying the cloud-only flag the updateCloudSyncState: walk clears.
private final class CloudOnlyImageFixture: ImageBase, CollectionContentItemBuilding {
    var rowid: UInt64 = 0
    var itemVariants: [CollectionContentItemBuilding] = []
    var itemPick: CollectionContentItemBuilding?
    override init(imageUUID: String, path: String, context: ObjectContext?) {
        super.init(imageUUID: imageUUID, path: path, context: context)
    }
}
