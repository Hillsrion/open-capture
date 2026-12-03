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
        XCTAssertEqual(content.resortCalls, 1)
        XCTAssertTrue(owner.atWillKeys.isEmpty,
                      "the all-empty surfaces skip the notification work (0x13a598's count checks)")
        XCTAssertEqual(content.manualSortDemandCalls + content.typedSortDemandCalls, 0,
                       "the skip path never demands the sort")
    }

    func testResortNotifiesTheOwnerKeysWhenPopulated() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let link = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let content = makeContent(owner: owner)
        content.imageLinksAccessor?.links = [link]
        content.unfilteredVariantsAccessor?.variants = [link]
        content.filteredVariantsAccessor?.variants = [link]
        content.resort()
        XCTAssertEqual(owner.atWillKeys,
                       ["imageLinks", "unfilteredVariants", "resultingVariants"],
                       "the ownerWillChange triple rides the owner keys (0x459900)")
        XCTAssertEqual(content.manualSortDemandCalls + content.typedSortDemandCalls, 1,
                       "the sort demand records inside the bracket")
    }

    func testTheSelectionRestoreAndKeyNotifications() {
        let owner = NotificationRecorderCollection(uuid: UUID().uuidString, context: nil)
        let content = makeContent(owner: owner)
        let variant = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        variant.databaseRowID = 7
        content.filteredVariantsAccessor?.variants = [variant]
        content.setSelectedVariantsWithRowIDs([7])
        XCTAssertEqual(content.filteredVariantsAccessor?.selectedIndexes,
                       IndexSet(integer: 0),
                       "the rowID set rebuilds the selected indexes (0x13f878)")
        content.selectedVariantsWillChange()
        content.selectedVariantsDidChange()
        content.compareVariantsWillChange()
        content.compareVariantsDidChange()
        XCTAssertEqual(owner.valueWillKeys, ["selectedVariants", "compareVariants"],
                       "the selected/compare notifications ride the owner keys (0x1399c4/0x139b3c)")
        XCTAssertEqual(owner.valueDidKeys, ["selectedVariants", "compareVariants"])
        // The notifications gate on ownerChangeNotificationsEnabled
        // (the measured 0x1397fc law).
        content.ownerChangeNotificationsEnabled = false
        content.selectedVariantsWillChange()
        XCTAssertEqual(owner.valueWillKeys.count, 2,
                       "a disabled gate swallows the notification")
    }

    func testRefilterRecordsTheOwnerDemands() {
        let owner = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let content = makeContent(owner: owner)
        content.refilter()
        XCTAssertEqual(content.refilterCalls, 1,
                       "the four owner-predicate demands record (0x13acf4)")
        content.resort()
        XCTAssertEqual(content.resortCalls, 1)
    }

    func testTheInitRestoresTheNotificationsFlag() {
        let content = makeContent()
        XCTAssertTrue(content.ownerChangeNotificationsEnabled,
                      "the designated init restores the notifications at the end (0x133a4c)")
    }
}

/// The owner-side notification recorder (the recording-only pattern).
private final class NotificationRecorderCollection: CollectionBase {
    var valueWillKeys: [String] = []
    var valueDidKeys: [String] = []
    var atWillKeys: [String] = []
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
}
