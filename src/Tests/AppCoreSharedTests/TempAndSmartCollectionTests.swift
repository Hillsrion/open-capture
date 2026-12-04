import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

/// The MOTempFolderCollection surface (0x168680..0x168814) and the
/// MOSmartCollection selection surface (0x162d34).
final class TempAndSmartCollectionTests: XCTestCase {

    // MARK: - MOTempFolderCollection (0x168680..0x168814)

    func testTempFolderAwakeFetchSetsNeedsInitialSync() {
        let temp = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        XCTAssertFalse(temp.needsInitialSync)
        temp.awakeFromFetch()
        XCTAssertTrue(temp.needsInitialSync,
                      "the temp folder re-syncs its contents after a fetch (0x168680)")
    }

    func testTempFolderDescriptionIsSuperPlusPath() {
        let temp = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        XCTAssertTrue(temp.description.hasSuffix(": (null)"),
                      "a nil path prints as (null) (format 0x5e9640)")
        XCTAssertTrue(temp.description.contains("MOTempFolderCollection"))
        temp.folderPath = "/catalog/managed"
        XCTAssertTrue(temp.description.hasSuffix(": /catalog/managed"),
                      "description appends the folderPath (0x16876c)")
    }

    func testTempFolderSelectionPairReachesTheRecordedSurfaces() {
        let temp = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        temp.didBecomeSelectedCollection()
        XCTAssertEqual(temp.didBecomeSelectedCollectionCalls, 1,
                       "the pass-through reaches the recorded surface (0x168738)")
        temp.willNoLongerBeSelectedCollection()
        XCTAssertEqual(temp.willNoLongerBeSelectedCollectionCalls, 1,
                       "the super cancel-watch law runs first (0x1686c8)")
    }

    @MainActor
    func testTempFolderDeselectionStopsObservationAndSync() throws {
        DataCoreManager.shared.closeDatabase()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TempAndSmartCollectionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            DataCoreManager.shared.closeDatabase()
        }
        let temp = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        temp.folderPath = root.path
        temp.startObservingFS()
        temp.willNoLongerBeSelectedCollection()
        XCTAssertEqual(temp.willNoLongerBeSelectedCollectionCalls, 1)
        // The observation stopped: writing into the folder posts NO
        // sync notification (the 0.2s debounce window passes unused).
        let synced = expectation(forNotification: .COFolderCollectionDidSync, object: temp)
        synced.isInverted = true
        try "nef".write(to: root.appendingPathComponent("late.nef"),
                       atomically: true, encoding: .utf8)
        wait(for: [synced], timeout: 1.0)
    }

    // MARK: - MOSmartCollection's creation, awake and fetch family
    // (0x1625dc..0x162b70)

    private final class RecordingSearchManager: NSObject {
        var removedKeyPaths: [String] = []
        var removedContexts: [UnsafeMutableRawPointer?] = []
        override func removeObserver(
            _ observer: NSObject, forKeyPath keyPath: String,
            context: UnsafeMutableRawPointer?
        ) {
            removedKeyPaths.append(keyPath)
            removedContexts.append(context)
        }
    }

    func testInitAndInitWithPredicateStoreTheFilter() {
        let plain = MOSmartCollection()
        // NSPredicate renders NULL as nil in predicateFormat, so the
        // value comparison against a freshly parsed predicate is the
        // honest check.
        XCTAssertEqual(
            plain.initFilter,
            NSPredicate(format: "isTrashed == 0 OR isTrashed == NULL"),
            "the default init uses the untrashed predicate (0x5e7060)")
        let custom = NSPredicate(format: "name == 'My Smart'")
        let smart = MOSmartCollection(predicate: custom)
        XCTAssertTrue(smart.initFilter === custom,
                      "initWithPredicate: stores the predicate (0x162634)")
    }

    func testSetupCloudSyncAllImagesFilterGatesOnDocumentType() {
        let original = NSPredicate(format: "name == 'My Smart'")
        let smart = MOSmartCollection(predicate: original)
        smart.documentType = 3
        smart.setupCloudSyncAllImagesFilter()
        XCTAssertTrue(smart.initFilter === original,
                      "a non-zero document type leaves the filter alone")
        smart.documentType = 0
        smart.setupCloudSyncAllImagesFilter()
        XCTAssertFalse(smart.initFilter === original)
        XCTAssertEqual(
            smart.initFilter,
            NSPredicate(
                format: "(isTrashed == 0 OR isTrashed == NULL) AND (isCloudOnly == 0 OR isCloudOnly == NULL)"),
            "the cloud filter excludes cloud-only variants (0x5e95a0)")
    }

    func testAwakeInsertAndFetchPathsRecordTheirDemands() {
        let smart = MOSmartCollection()
        smart.awakeFromInsert()
        XCTAssertNotNil(smart.initFilter,
                        "setupCloudSyncAllImagesFilter ran first (documentType 0)")
        XCTAssertEqual(smart.sortOrder, SortIDs.defaultSortID,
                       "the super chain reaches the MOCollection 0x11e8f0 law")
        XCTAssertNotNil(smart.dateCreated)
        XCTAssertEqual(smart.dateCreated, smart.dateModified)
        smart.awakeFromFetch()
        XCTAssertEqual(smart.fetchSelectedVariantRowIdsCalls, 1)
        XCTAssertEqual(smart.fetchCompareVariantRowIdsCalls, 1)
        XCTAssertNil(smart.fetchedSelectedVariantRowIDs,
                     "the unported fetch reports empty")
        XCTAssertNil(smart.fetchedCompareVariantRowIDs)
    }

    func testBooleanSurfacesAndProjectDelegation() {
        let smart = MOSmartCollection()
        XCTAssertFalse(smart.isImageCollapsingSupported,
                       "a smart collection never collapses (0x162824)")
        XCTAssertFalse(smart.projectIsVariantBased,
                       "without an owning project the answer is NO")
        let catalog = MOCatalog(documentUUID: UUID().uuidString, context: nil)
        catalog.documentContent.awakeFromInsertWithDocumentUUID(
            "DOC-1", rootCollectionUUID: "ROOT-1")
        catalog.documentContent.rootCollection?.isVariantBased = true
        smart.owningDocument = catalog
        XCTAssertTrue(smart.projectIsVariantBased,
                      "the answer IS the project collection's (0x16282c)")
        catalog.documentContent.rootCollection?.isVariantBased = false
        XCTAssertFalse(smart.projectIsVariantBased,
                       "the delegation follows the project's answer")
    }

    func testDeinitRemovesThePredicateObservation() {
        let manager = RecordingSearchManager()
        var smart: MOSmartCollection? = MOSmartCollection()
        smart?.smartSearchManager = manager
        smart = nil
        XCTAssertEqual(manager.removedKeyPaths, ["predicate"],
                       "dealloc removes the observation (0x1627c0)")
        XCTAssertEqual(
            manager.removedContexts,
            [MOSmartCollection.smartManagerObservationContext],
            "the removal carries the measured 0x67fc88 context")
    }

    // MARK: - MOSmartCollection's criteria/filter family
    // (0x162e68..0x163504)

    func testSetSmartCriteriaNoOpsOnIdenticalAndNotifiesWhenSelected() throws {
        let catalog = MOCatalog(documentUUID: UUID().uuidString, context: nil)
        let smart = MOSmartCollection()
        smart.owningDocument = catalog
        smart.setSmartCriteria("<criteria/>")
        XCTAssertEqual(smart.loadSearchCriteriaCalls, 1)
        XCTAssertEqual(smart.smartCriteria, "<criteria/>")
        // Unselected: the change notification does nothing (the
        // 0x163184 isSelectedCollection gate).
        XCTAssertEqual(smart.refilterCalls, 0)
        XCTAssertEqual(smart.invalidateMetadataStatisticsCalls, 0)
        // Identical criteria: the measured no-op (isEqualToString:).
        smart.setSmartCriteria("<criteria/>")
        XCTAssertEqual(smart.loadSearchCriteriaCalls, 1,
                       "identical XML is a no-op")
        // Selected: the change notification refilters.
        catalog.setSelectedCollection(smart)
        smart.setSmartCriteria("<criteria2/>")
        XCTAssertEqual(smart.loadSearchCriteriaCalls, 2)
        XCTAssertEqual(smart.refilterCalls, 1,
                       "a selected collection refilters on a criteria change")
        XCTAssertEqual(smart.invalidateMetadataStatisticsCalls, 1)
    }

    func testSmartUnfilterAndFilterCompounds() throws {
        let smart = MOSmartCollection()
        smart.criteriaPredicate = NSPredicate(format: "rating >= 3")
        let compound = try XCTUnwrap(smart.unfilter() as? NSCompoundPredicate)
        XCTAssertEqual(compound.compoundPredicateType, .and)
        XCTAssertEqual(compound.subpredicates.count, 2,
                       "initFilter AND the criteria predicate (0x1631ac)")
        // The base filter's unfilter call dispatches virtually to the
        // SMART compound, so with no search predicate the base returns
        // the compound alone and the smart filter ANDs it with itself -
        // the measured doubling quirk (0x12a260's msgSend$unfilter on
        // self, then 0x1632e0's AND with [self unfilter] again).
        let filtered = try XCTUnwrap(smart.filter() as? NSCompoundPredicate)
        XCTAssertEqual(filtered.compoundPredicateType, .and)
        XCTAssertEqual(filtered.subpredicates.count, 2)
        XCTAssertEqual(filtered.subpredicates.first as? NSCompoundPredicate, compound)
        XCTAssertEqual(filtered.subpredicates.last as? NSCompoundPredicate, compound,
                       "the smart unfilter rides into the compound twice")
        // With a search predicate the base compound ANDs it, and the
        // smart filter ANDs that with the smart unfilter (0x1632e0).
        smart.searchPredicate = NSPredicate(format: "name CONTAINS 'x'")
        let both = try XCTUnwrap(smart.filter() as? NSCompoundPredicate)
        XCTAssertEqual(both.compoundPredicateType, .and)
        XCTAssertEqual(both.subpredicates.count, 2)
        let baseCompound = try XCTUnwrap(both.subpredicates.first as? NSCompoundPredicate)
        XCTAssertEqual(baseCompound.subpredicates.count, 2,
                       "the super compound holds the smart unfilter and the search predicate")
        XCTAssertEqual(both.subpredicates.last as? NSCompoundPredicate, compound)
    }

    func testManagerDelegationSurfacesRecordTheirDemands() {
        let smart = MOSmartCollection()
        XCTAssertNil(smart.filterGroups())
        XCTAssertEqual(smart.filterGroupsReadCalls, 1)
        smart.setFilterGroups([])
        XCTAssertEqual(smart.setFilterGroupsCalls, 1)
        XCTAssertNil(smart.filterGroupOperator())
        XCTAssertEqual(smart.filterGroupOperatorReadCalls, 1)
        smart.setFilterGroupOperator(NSNumber(value: 2))
        XCTAssertEqual(smart.setFilterGroupOperatorCalls, 1)
    }

    func testObservationArrivalWithTheMeasuredContextNotifies() {
        let catalog = MOCatalog(documentUUID: UUID().uuidString, context: nil)
        let smart = MOSmartCollection()
        smart.owningDocument = catalog
        catalog.setSelectedCollection(smart)
        smart.observeValue(
            forKeyPath: "predicate", of: NSObject(), change: nil,
            context: MOSmartCollection.smartManagerObservationContext)
        XCTAssertEqual(smart.searchCriteriaFilterGroupsAsXMLStringCalls, 1,
                       "the KVO round-trip serializes the groups back (0x163058)")
        XCTAssertEqual(smart.refilterCalls, 1,
                       "the round-trip ends in the change notification")
    }

    // MARK: - MOSmartCollection's variants cluster
    // (0x1635a8..0x16376c)

    func testProjectVariantForwardingRecordsTheSuperDemand() {
        let smart = MOSmartCollection()
        // Detached: the forwarding records the super demand (the
        // non-detached path trips the measured "Sanity check" assert
        // and is crash-by-design - untested).
        smart.detachFromProject()
        smart.projectAddVariants([])
        smart.projectRemoveVariants([])
        XCTAssertEqual(smart.projectAddVariantsCalls, 1)
        XCTAssertEqual(smart.projectRemoveVariantsCalls, 1)
    }

    func testAddVariantsAndRemoveAllImagesAreTheMeasuredStubs() {
        let smart = MOSmartCollection()
        smart.addVariants([])
        smart.removeAllImages()
        XCTAssertEqual(smart.projectAddVariantsCalls, 0,
                       "the addVariants: stub is a plain no-op (0x163768)")
        XCTAssertEqual(smart.projectRemoveVariantsCalls, 0,
                       "the removeAllImages stub is a plain no-op (0x16376c)")
    }

    // MARK: - MOSmartCollection's content getters and the
    // selection restore (0x162ecc, 0x1639e0..0x163f34)

    func testRowIDGettersFollowTheSelectedDetachedGate() {
        let smart = MOSmartCollection()
        smart.selectedVariantRowIDs = [11]
        smart.compareVariantsRowIDs = [13]
        smart.fetchedSelectedVariantRowIDs = [12]
        XCTAssertEqual(smart.selectedVariantRowIDs, [11],
                       "the snapped snapshot wins over the fetched cache (0x162c34)")
        smart.selectedVariantRowIDs = nil
        XCTAssertEqual(smart.selectedVariantRowIDs, [12],
                       "the fetched cache is the fallback")
        // Selected: the base getter answers (the live rowIDs -
        // unported, empty in the port).
        let catalog = MOCatalog(documentUUID: UUID().uuidString, context: nil)
        smart.owningDocument = catalog
        catalog.setSelectedCollection(smart)
        XCTAssertNil(smart.selectedVariantRowIDs,
                     "a selected collection asks the base getter (the 0x162c4c tbnz)")
        XCTAssertNil(smart.compareVariantsRowIDs)
    }

    func testContentGetterWarnsAndAnswersNilWhenUnselected() {
        let smart = MOSmartCollection()
        XCTAssertNil(smart.content,
                     "an unselected, un-detached collection logs the !!! warning and answers nil (0x163a50)")
        smart.detachFromProject()
        XCTAssertNotNil(smart.content,
                        "a detached collection serves its own slot (the 0x163a0c cbz path)")
    }

    func testDidBecomeReEstablishesAnAttachedCollection() {
        let smart = MOSmartCollection()
        smart.fetchedSelectedVariantRowIDs = [11]
        smart.didBecomeSelectedCollection()
        XCTAssertEqual(smart.didBecomeSelectedCollectionCalls, 1,
                       "the super pass-through closes (selref 0x6595d0)")
        XCTAssertEqual(smart.setSmartCollectionAsContentOwnerProxyCalls, 1,
                       "the project takes the collection as the content-owner proxy (0x162f04)")
        XCTAssertEqual(smart.didBecomeSelectedContentResortCalls, 1)
        XCTAssertEqual(smart.refilterCalls, 1)
        XCTAssertEqual(smart.restoreVariantRowIDsCalls, 1)
        XCTAssertEqual(smart.checkPrimaryAndCompareVariantsCalls, 1,
                       "a held fetched cache triggers the check (the 0x162fb8 cbnz)")
        // A detached collection skips the re-establishment.
        smart.detachFromProject()
        smart.didBecomeSelectedCollection()
        XCTAssertEqual(smart.didBecomeSelectedCollectionCalls, 2)
        XCTAssertEqual(smart.setSmartCollectionAsContentOwnerProxyCalls, 1,
                       "a detached collection skips the proxy (the 0x162ee8 tbnz)")
        XCTAssertEqual(smart.didBecomeSelectedContentResortCalls, 1)
        XCTAssertEqual(smart.restoreVariantRowIDsCalls, 1)
    }

    func testCountVariantAndAlbumSurfaces() {
        let smart = MOSmartCollection()
        XCTAssertTrue(smart.isSmartAlbum,
                      "the measured constant-YES getter renders as the creation-set flag (0x163f34)")
        XCTAssertEqual(smart.variantCount(), 0,
                       "the variantCount stub answers nil/zero (0x163a70)")
        XCTAssertEqual(smart.countOfVariants(), 0,
                       "the count rides the unported content machinery and reports zero (0x163a78)")
        XCTAssertEqual(smart.countOfVariantsCalls, 1)
        smart.stowAway()
    }

    // MARK: - MOSmartCollection's delete cascade and list getters
    // (0x163770, 0x163968, 0x163b3c..0x163e9c)

    func testDetachedDeleteSuperDeletesAndUndetaches() {
        let context = ObjectContext()
        let smart = MOSmartCollection(uuid: UUID().uuidString, context: context)
        smart.detachFromProject()
        smart.deleteFromManagedObjectContext(keepImageSettings: true)
        XCTAssertEqual(smart.undetachCollectionContentCalls, 1,
                       "the project un-detaches the deleted collection (0x1637e8)")
        XCTAssertFalse(smart.isDeletingAndNotDetached,
                       "the detached path skips the cascade")
        XCTAssertTrue(context.isDeleted(smart),
                      "the super delete reached the context's deleted set")
    }

    func testAttachedDeleteRunsTheMeasuredCascade() {
        let context = ObjectContext()
        let smart = MOSmartCollection(uuid: UUID().uuidString, context: context)
        let child = MOSmartCollection(uuid: UUID().uuidString, context: context)
        smart.children.append(child)
        let grandChild = MOSmartCollection(uuid: UUID().uuidString, context: context)
        child.children.append(grandChild)
        smart.deleteFromManagedObjectContext(keepImageSettings: false)
        XCTAssertTrue(smart.isDeletingAndNotDetached,
                       "the attached path sets the flag (0x1637fc)")
        XCTAssertEqual(smart.servedByCapturePilotClearedCalls, 1)
        XCTAssertEqual(smart.primaryVariantClearedCalls, 1)
        XCTAssertNil(smart.parent, "setParent:nil (0x163814)")
        XCTAssertEqual(smart.removeAllImagePropertiesCalls, 1)
        XCTAssertEqual(smart.invalidateUndoKeyBeforeDeletionCalls, 1)
        XCTAssertTrue(context.isDeleted(smart),
                      "the context's deleteObject: lands (0x16391c)")
        // The cascade recurses through the children.
        XCTAssertTrue(smart.isDeletingAndNotDetached)
        XCTAssertTrue(child.isDeletingAndNotDetached,
                      "each child deletes with the same message (0x1638c0)")
        XCTAssertTrue(grandChild.isDeletingAndNotDetached,
                      "the recursion is depth-first over the whole subtree")
        XCTAssertTrue(context.isDeleted(child))
        XCTAssertTrue(context.isDeleted(grandChild))
        XCTAssertEqual(smart.undetachCollectionContentCalls, 0,
                       "an attached delete does not un-detach")
    }

    func testRowInsertAndListGettersRecordTheirDemands() {
        let smart = MOSmartCollection()
        XCTAssertNil(smart.insertNewImageLink())
        XCTAssertEqual(smart.insertNewImageLinkCalls, 1,
                       "the transient MOImageInCollection insert is recorded (0x163968)")
        XCTAssertNil(smart.variants())
        XCTAssertNil(smart.filteredVariants())
        XCTAssertNil(smart.images())
        XCTAssertNil(smart.filteredImages())
        XCTAssertNil(smart.compareVariants())
        XCTAssertEqual(smart.variantsCalls, 1)
        XCTAssertEqual(smart.filteredVariantsCalls, 1)
        XCTAssertEqual(smart.imagesCalls, 1)
        XCTAssertEqual(smart.filteredImagesCalls, 1)
        XCTAssertEqual(smart.compareVariantsCalls, 1)
    }

    // MARK: - The flattened bases' laws
    // (SmartCollectionBase 0x244614..0x244a38, TempFolderCollectionBase
    // 0x252ffc..0x253298)

    // Foundation KVO registration for the "name" key on this Swift
    // rendering traps (the @Published storage is invisible to the
    // ObjC runtime); the bracket is verified by recording the
    // willChangeValue/didChangeValue pairs directly.
    private final class BracketRecorder: MOSmartCollection {
        var willKeys: [String] = []
        var didKeys: [String] = []
        override func willChangeValue(forKey key: String) {
            willKeys.append(key)
            super.willChangeValue(forKey: key)
        }
        override func didChangeValue(forKey key: String) {
            didKeys.append(key)
            super.didChangeValue(forKey: key)
        }
    }

    func testSettersBracketTheirStoresWithKVO() {
        let smart = BracketRecorder()
        smart.setSmartCriteria("<criteria/>")
        XCTAssertEqual(smart.willKeys, ["smartCriteria"],
                       "the flattened base's willChangeValue opens the store bracket (0x244944)")
        XCTAssertEqual(smart.didKeys, ["smartCriteria"],
                       "didChangeValue closes it (CFString 0x5f9000)")
        smart.setName("My Smart Album")
        XCTAssertEqual(smart.willKeys, ["smartCriteria", "name"],
                       "setName: brackets the name store (0x244a38)")
        XCTAssertEqual(smart.didKeys, ["smartCriteria", "name"],
                       "the \"name\" KVO pair fires in order (CFString 0x5d1f40)")
        XCTAssertEqual(smart.name, "My Smart Album")
        // The measured no-op guards: nothing fires for identical
        // values.
        smart.setSmartCriteria("<criteria/>")
        smart.setName("My Smart Album")
        XCTAssertEqual(smart.willKeys.count, 2,
                       "identical stores are no-ops")
        XCTAssertEqual(smart.didKeys.count, 2)
    }

    func testResetRecordsTheTranslatedSettersWalk() {
        let smart = MOSmartCollection()
        smart.reset()
        XCTAssertEqual(smart.resetCalls, 1,
                       "the SmartCollectionBase reset walk is recorded (0x24467c)")
        let temp = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        temp.reset()
        XCTAssertEqual(temp.resetCalls, 1,
                       "the TempFolderCollectionBase reset walk is recorded (0x253064)")
    }

    // MARK: - MOSmartCollection's willNoLongerBeSelectedCollection (0x162d34)

    func testSmartCollectionDeselectionClearsFetchedCachesAndRecordsDemands() {
        let smart = MOSmartCollection(uuid: UUID().uuidString, context: nil)
        smart.fetchedSelectedVariantRowIDs = [11, 12]
        smart.fetchedCompareVariantRowIDs = [13]
        smart.willNoLongerBeSelectedCollection()
        XCTAssertEqual(smart.willNoLongerBeSelectedCollectionCalls, 1,
                       "the super law runs first")
        XCTAssertNil(smart.fetchedSelectedVariantRowIDs,
                     "the fetched caches clear (slots 0x66c328/0x66c32c)")
        XCTAssertNil(smart.fetchedCompareVariantRowIDs)
        XCTAssertEqual(smart.snapshotVariantRowIDsCalls, 1,
                       "the selected/compare snapshots are demanded (slots 0x66c334/0x66c338)")
        XCTAssertEqual(smart.unsetSmartCollectionAsContentOwnerProxyCalls, 1,
                       "the project's unset proxy demand runs (0x471060)")
    }

    func testDetachedSmartCollectionSkipsTheSnapshotAndUnsetWork() {
        let smart = MOSmartCollection(uuid: UUID().uuidString, context: nil)
        smart.fetchedSelectedVariantRowIDs = [11]
        smart.detachFromProject()
        XCTAssertTrue(smart.isDetachedFromProject,
                      "the detach fills the _content slot (0x162b74; nm-decoded ivar)")
        XCTAssertNotNil(smart.content)
        XCTAssertEqual(smart.detachCollectionContentCalls, 1)
        XCTAssertEqual(smart.checkPrimaryAndCompareVariantsCalls, 1)
        XCTAssertNil(smart.fetchedSelectedVariantRowIDs,
                     "the detach clears the fetched caches")
        smart.willNoLongerBeSelectedCollection()
        XCTAssertEqual(smart.snapshotVariantRowIDsCalls, 0,
                       "a detached collection skips the snapshot work (the 0x162d94 tbnz)")
        XCTAssertEqual(smart.unsetSmartCollectionAsContentOwnerProxyCalls, 0)
        // A second detach is a no-op - the _content slot holds an
        // object (the 0x162b90 cbz).
        smart.detachFromProject()
        XCTAssertEqual(smart.detachCollectionContentCalls, 1,
                       "an already-detached collection stays put")
        XCTAssertEqual(smart.checkPrimaryAndCompareVariantsCalls, 1)
    }
}
