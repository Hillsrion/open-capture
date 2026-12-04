import XCTest
@testable import AppCoreShared

/// The measured MOProjectCollection laws (milestone 32: the
/// awake/built-in family, the child gates, the content surface and
/// the stored-state tail).
final class MOProjectCollectionTests: XCTestCase {

    private func makeProject() -> MOProjectCollection {
        MOProjectCollection(uuid: UUID().uuidString, context: nil)
    }

    // MARK: - awakeFromFetch (0x15aba8)

    func testAwakeFromFetchClearsTheAttemptedFlagsAndTouchesContent() {
        let project = makeProject()
        project.attemptedTrashCollectionRead = true
        project.attemptedCaptureCollectionRead = true
        project.attemptedAllImagesCollectionRead = true
        project.attemptedLastCaptureCollectionRead = true
        project.attemptedLastImportCollectionRead = true
        project.attemptedMoveToCollectionRead = true
        project.attemptedProcessCollectionRead = true
        project.awakeFromFetch()
        XCTAssertEqual(project.awakeFromFetchCalls, 1,
                       "the awake records (0x15aba8)")
        XCTAssertFalse(project.attemptedTrashCollectionRead,
                      "the seven attempted-read flags clear (slots 0x66c2d4..0x66c2ec)")
        XCTAssertFalse(project.attemptedCaptureCollectionRead)
        XCTAssertFalse(project.attemptedAllImagesCollectionRead)
        XCTAssertFalse(project.attemptedLastCaptureCollectionRead)
        XCTAssertFalse(project.attemptedLastImportCollectionRead)
        XCTAssertFalse(project.attemptedMoveToCollectionRead)
        XCTAssertFalse(project.attemptedProcessCollectionRead)
        XCTAssertEqual(project.initContentCalls, 1,
                       "the content touch runs the lazy initContent demand")
    }

    // MARK: - The built-in getters (the mirror/flag/super law)

    func testBuiltinGettersAnswerTheMirrorThenAttemptOnce() {
        let project = makeProject()
        XCTAssertNil(project.trashCollection,
                    "the super fetch demand answers nil (the CD @dynamic machinery)")
        XCTAssertEqual(project.superBuiltinFetchCalls, 1)
        XCTAssertTrue(project.attemptedTrashCollectionRead,
                      "the first fetch marks the attempted flag (0x15ac50)")
        XCTAssertNil(project.trashCollection,
                     "the second read short-circuits on the flag")
        XCTAssertEqual(project.superBuiltinFetchCalls, 1,
                       "the flag prevents the repeat fetch")
        // The mirror answers without touching the flag or the super.
        let trash = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.mTrashCollection = trash
        XCTAssertEqual(project.trashCollection, trash,
                       "the mirror hit answers directly")
        // The six siblings carry the same law.
        XCTAssertNil(project.captureCollection)
        XCTAssertTrue(project.attemptedCaptureCollectionRead)
        XCTAssertNil(project.allImagesCollection)
        XCTAssertTrue(project.attemptedAllImagesCollectionRead)
        XCTAssertNil(project.lastCapturesCollection)
        XCTAssertTrue(project.attemptedLastCaptureCollectionRead)
        XCTAssertNil(project.lastImportsCollection)
        XCTAssertTrue(project.attemptedLastImportCollectionRead)
        XCTAssertNil(project.moveToCollection)
        XCTAssertTrue(project.attemptedMoveToCollectionRead)
        XCTAssertNil(project.processCollection)
        XCTAssertTrue(project.attemptedProcessCollectionRead)
        XCTAssertEqual(project.superBuiltinFetchCalls, 7,
                      "each built-in getter demanded its super fetch once")
        // awakeFromFetch resets the once-guards.
        project.awakeFromFetch()
        XCTAssertFalse(project.attemptedTrashCollectionRead)
    }

    // MARK: - The built-in setters (flag clear + super store)

    func testBuiltinSettersClearTheirFlagsAndStore() {
        let project = makeProject()
        let trash = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        trash.databaseRowID = 31
        _ = project.trashCollection  // mark the attempted flag
        XCTAssertTrue(project.attemptedTrashCollectionRead)
        project.setTrashCollection(trash)
        XCTAssertFalse(project.attemptedTrashCollectionRead,
                       "the setter clears its flag (0x15acec)")
        XCTAssertEqual(project.trashCollectionRowID, 31,
                       "the super store runs the base's real maintenance law")
        XCTAssertEqual(project.mTrashCollection, trash)
        let allImages = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.setAllImagesCollection(allImages)
        XCTAssertFalse(project.attemptedAllImagesCollectionRead)
        XCTAssertEqual(project.mAllImagesCollection, allImages,
                       "the super store updates the mirror the getter reads")
        XCTAssertEqual(project.superBuiltinStoreCalls, 1)
        let lastCaptures = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.setLastCapturesCollection(lastCaptures)
        XCTAssertEqual(project.mLastCapturesCollection, lastCaptures)
        let lastImports = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.setLastImportsCollection(lastImports)
        XCTAssertEqual(project.mLastImportsCollection, lastImports)
        let move = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.setMoveToCollection(move)
        XCTAssertEqual(project.mMoveToCollection, move)
    }

    func testCreationSettersReadThePilotFlagAndCheckTheStudioSharingMode() {
        let project = makeProject()
        let oldServed = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        oldServed.servedByCapturePilot = true
        project.mCaptureCollection = oldServed
        let newCollection = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.setCaptureCollection(newCollection)
        XCTAssertEqual(project.imageServerManagerSetCollectionCalls, 1,
                       "a pilot-serving old collection hands the new one to the image server manager (0x161344)")
        XCTAssertEqual(project.studioSharingModeChecks, 1,
                       "the studio sharing-mode demand records")
        XCTAssertEqual(project.mCaptureCollection, newCollection,
                       "the super store updates the mirror")
        XCTAssertFalse(project.attemptedCaptureCollectionRead)
        // A non-serving old collection skips the pilot demand.
        project.mCaptureCollection = newCollection
        project.setCaptureCollection(oldServed)
        XCTAssertEqual(project.imageServerManagerSetCollectionCalls, 1,
                       "the non-serving old collection skips the pilot path")
        // The process twin ends in the base's real maintenance law.
        let process = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        process.databaseRowID = 42
        project.setProcessCollection(process)
        XCTAssertEqual(project.processCollectionRowID, 42,
                       "the process creation setter stores through the base")
        XCTAssertEqual(project.studioSharingModeChecks, 3)
        // The catalog collection store is the plain ivar.
        let catalog = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.setCatalogCollection(catalog)
        XCTAssertEqual(project.storedCatalogCollection, catalog,
                       "setCatalogCollection: is the plain ivar store (0x1617c4)")
    }

    // MARK: - The flag getters

    func testFlagGettersCarryTheirMeasuredLaws() {
        let project = makeProject()
        XCTAssertFalse(project.isImageCollapsingSupported,
                       "the constant NO (0x15b194)")
        // The proxy-gated rowID getters (0x15b19c/0x15b210).
        XCTAssertNil(project.selectedVariantRowIDs,
                     "a nil proxy forwards to the unported super")
        project.setSelectedVariantRowIDs([5, 6])
        XCTAssertNil(project.selectedVariantRowIDs,
                     "the own rowIDs answer only with a proxy set")
        project.setContentOwnerProxy(MOSmartCollection())
        XCTAssertEqual(project.selectedVariantRowIDs, [5, 6],
                       "the proxy gate opens the own stored rowIDs (slot 0x66c2f0)")
        project.setCompareVariantsRowIDs([9])
        XCTAssertEqual(project.compareVariantsRowIDs, [9],
                       "the compare twin (slot 0x66c2f4)")
    }

    // MARK: - The child gates (0x15b284/0x15b430)

    func testAllowsChildCarriesTheRecursiveGateLaw() {
        let project = makeProject()
        let folder = MOCatalogFolderCollection(uuid: UUID().uuidString, context: nil)
        XCTAssertFalse(project.allowsChild(folder),
                       "an MOCatalogFolderCollection child is never allowed (classref 0x669ba0)")
        let nested = MOProjectCollection(uuid: UUID().uuidString, context: nil)
        XCTAssertFalse(project.allowsChild(nested),
                       "a non-root project rejects an MOProjectCollection child (classref 0x669da8)")
        let album = MOSmartCollection()
        XCTAssertTrue(project.allowsChild(album),
                       "an ordinary child with an empty subtree is allowed")
        // The subtree check: one disallowed grandchild denies the child.
        album.children = [MOCatalogFolderCollection(uuid: UUID().uuidString, context: nil)]
        XCTAssertFalse(project.allowsChild(album),
                       "any disallowed grandchild denies the whole child (the recursive walk)")
        album.children = [MOSmartCollection()]
        XCTAssertTrue(project.allowsChild(album),
                      "an all-allowed subtree passes")
        // The document-content root gate reads the catalog's
        // rootCollection (a folder-collection stand-in - the identity
        // check is false for a project, keeping the nested-project
        // rejection).
        let catalog = MOCatalog(documentUUID: UUID().uuidString, context: nil)
        project.owningDocument = catalog
        XCTAssertFalse(project.allowsChild(nested),
                       "a project that is not the document content's root still rejects nested projects")
    }

    func testAllowsChildrenOfClassCarriesTheParentChainLaw() {
        let project = makeProject()
        XCTAssertFalse(project.allowsChildrenOfClass(MOCatalogFolderCollection.self),
                       "MOCatalogFolderCollection children are never allowed (0x15b430)")
        // A parented project rejects MOProjectCollection children;
        // the parentless root allows them.
        let child = MOProjectCollection(uuid: UUID().uuidString, context: nil)
        child.parent = project
        XCTAssertFalse(child.allowsChildrenOfClass(MOProjectCollection.self),
                       "a project with a parent rejects MOProjectCollection children")
        let root = MOProjectCollection(uuid: UUID().uuidString, context: nil)
        XCTAssertTrue(root.allowsChildrenOfClass(MOProjectCollection.self),
                      "the parentless root allows everything")
        XCTAssertTrue(root.allowsChildrenOfClass(MOSmartCollection.self))
        child.parent = root
        XCTAssertTrue(child.allowsChildrenOfClass(MOSmartCollection.self),
                      "the deferral reaches the root")
    }

    // MARK: - The content surface (0x15d8b4)

    func testContentIsLazyAndRunsThePendingResetFlow() {
        let project = makeProject()
        XCTAssertNotNil(project.content,
                       "the lazy initContent builds a real content (0x15d5e8)")
        XCTAssertEqual(project.initContentCalls, 1,
                       "the successful build satisfies the lazy read")
        _ = project.content
        XCTAssertEqual(project.initContentCalls, 1,
                       "a non-nil content does not re-attempt (only a nil build re-runs, CFString 0x5e94a0)")
        let stored = NSObject()
        project.setContent(stored)
        XCTAssertEqual(project.content, stored,
                        "the plain ivar store (0x161808)")
        // The pending-reset flow: pending + nil proxy -> resort +
        // refilter + setSelectedVariants, and the flag clears. A
        // non-nil proxy skips the flow.
        project.setContentOwnerProxy(MOSmartCollection())
        project.contentResetPending = true
        XCTAssertEqual(project.content, stored)
        XCTAssertTrue(project.contentResetPending,
                      "a non-nil proxy skips the reset flow")
        XCTAssertEqual(project.contentResetResortCalls, 0)
        project.setContentOwnerProxy(nil)
        XCTAssertEqual(project.content, stored)
        XCTAssertFalse(project.contentResetPending,
                       "the pending flag clears in the reset flow (0x15d924)")
        XCTAssertEqual(project.contentResetResortCalls, 1,
                       "[content resort] records (0x45ee40)")
        XCTAssertEqual(project.contentRefilterCalls, 1,
                       "[content refilter] records (0x45d2c0)")
        XCTAssertEqual(project.contentSetSelectedVariantsCalls, 1,
                       "[content setSelectedVariantsWithRowIDs:] records (0x469fa0)")
    }

    func testContentOwnerProxyForKeyAnswersOnlyTheFourForwardingKeys() {
        let project = makeProject()
        let proxy = MOSmartCollection()
        project.setContentOwnerProxy(proxy)
        XCTAssertEqual(project.contentOwnerProxy, proxy,
                       "the plain ivar pair (0x16183c/0x16185c)")
        for key in ["imageLinksForCollectionRowIDs:", "unfreeze",
                    "resumeProcessingCountsAndResetStartTime:",
                    "selectedVariantsWillChange"] {
            XCTAssertEqual(project.contentOwnerProxyForKey(key), proxy,
                           "the forwarding key \(key) answers the proxy (0x15f008)")
        }
        XCTAssertNil(project.contentOwnerProxyForKey("anythingElse"),
                     "every other key gets nil")
    }

    func testProjectForChildrenCollectionsAnswersSelf() {
        let project = makeProject()
        XCTAssertTrue(project.projectForChildrenCollections() === project,
                      "the bare ret answers the receiver (0x1606fc)")
    }

    // MARK: - The stored-state tail

    func testTheStoredStateTailCarriesThePlainIvarLaws() {
        let project = makeProject()
        let count = NSNumber(value: 12)
        project.allImagesVariantCount = count
        XCTAssertEqual(project.allImagesVariantCount, count,
                       "the plain ivar load (0x1617d8)")
        project.insideCatalogVariantCount = count
        project.trashVariantCount = count
        let detached = NSMutableSet()
        project.setDetachedSmartCollections(detached)
        XCTAssertEqual(project.detachedSmartCollections, detached,
                       "the plain ivar pair (0x161898/0x1618a8)")
    }

    // MARK: - The smart-collection detach pair (0x15cdec/0x15d278)

    func testDetachBuildsTheDetachedSetAndReturnsTheContent() {
        let project = makeProject()
        let smart = MOSmartCollection()
        XCTAssertNil(project.detachedSmartCollections,
                     "the detached set starts nil")
        let content = project.detachCollectionContentForSmartCollection(smart)
        XCTAssertNotNil(content,
                        "the detached CollectionContent builds and returns (0x4502a0)")
        XCTAssertEqual(project.detachedContentBuildCalls, 1)
        XCTAssertNotNil(project.detachedSmartCollections,
                        "the nil set materializes through the measured path")
        XCTAssertTrue(project.detachedSmartCollections!.contains(smart),
                      "the smart joins the detached set (addObject:)")
        XCTAssertEqual(project.transientImageLinkInsertCalls, 1,
                       "the transient MOImageInCollection batch insert records")
        // The proxy-at-the-smart clear rides the identity gate: a
        // proxied smart's FIRST detach clears the proxy (0x15d148).
        let second = MOSmartCollection()
        project.setContentOwnerProxy(second)
        let content2 = project.detachCollectionContentForSmartCollection(second)
        XCTAssertNotNil(content2)
        XCTAssertNil(project.contentOwnerProxy,
                     "a proxy pointing at the detaching smart clears (0x15d148)")
        // The undetach: the triple-gated remove.
        project.undetachCollectionContentForSmartCollection(second)
        XCTAssertFalse(project.detachedSmartCollections!.contains(second),
                      "the contained smart leaves the set (0x15d278)")
    }

    // MARK: - The content owner proxy pair (0x15d408/0x15d578)

    func testProxySetSnapshotsPendingGatesOnDetachedAndUnsetGates() {
        let project = makeProject()
        let smart = MOSmartCollection()
        project.setSmartCollectionAsContentOwnerProxy(smart)
        XCTAssertEqual(project.selectedIndexesSnapshotCalls, 1,
                       "the selected-variants rowID snapshot records (0x15d408)")
        XCTAssertTrue(project.contentResetPending,
                       "the snapshot sets the pending flag")
        XCTAssertEqual(project.contentOwnerProxy, smart,
                       "an attached smart becomes the proxy")
        // A second set is a no-op for the snapshot (pending already) -
        // the proxy must be unset first (the Sanity assert gates a
        // set over a set proxy).
        project.unsetSmartCollectionAsContentOwnerProxy(smart)
        let second = MOSmartCollection()
        project.setSmartCollectionAsContentOwnerProxy(second)
        XCTAssertEqual(project.selectedIndexesSnapshotCalls, 1,
                       "the pending gate skips the repeat snapshot")
        // The pending flag CLEARED by the content read's reset flow
        // (pending + a nil proxy) - then the next set snapshots again.
        project.setContent(NSObject())
        project.unsetSmartCollectionAsContentOwnerProxy(second)
        _ = project.content
        XCTAssertFalse(project.contentResetPending,
                       "the content read ran the pending-reset flow")
        project.setSmartCollectionAsContentOwnerProxy(second)
        XCTAssertEqual(project.selectedIndexesSnapshotCalls, 2)
        // A detached smart does NOT become the proxy.
        let detached = MOSmartCollection()
        detached.detachFromProject()
        XCTAssertTrue(detached.isDetachedFromProject)
        project.contentOwnerProxy = nil
        project.setSmartCollectionAsContentOwnerProxy(detached)
        XCTAssertNil(project.contentOwnerProxy,
                     "a detached smart never becomes the proxy (the 0x15d54c gate)")
        // The unset identity gate.
        project.contentOwnerProxy = smart
        project.unsetSmartCollectionAsContentOwnerProxy(second)
        XCTAssertEqual(project.contentOwnerProxy, smart,
                       "the unset of a non-matching proxy is a no-op (0x15d578)")
        project.unsetSmartCollectionAsContentOwnerProxy(smart)
        XCTAssertNil(project.contentOwnerProxy,
                     "the matching proxy clears")
    }

    // MARK: - The link inserts and the persisted links

    func testLinkInsertsAndPersistedLinksRecordTheirDemands() {
        let project = makeProject()
        project.readPersistedVariantLinks()
        XCTAssertEqual(project.readPersistedVariantLinksCalls, 1,
                       "the variantLinksForUserProject: query records (0x15d1b4)")
        project.insertNewVariantLink()
        XCTAssertEqual(project.insertNewVariantLinkCalls, 1,
                       "the MOVariantInCollection transient insert records (0x15d200)")
        project.insertNewImageLink()
        XCTAssertEqual(project.insertNewImageLinkCalls, 1,
                       "the MOImageInCollection transient insert records (0x15c2d0)")
    }

    // MARK: - The proxy-forwarding filter family (0x15eec0/0x15ef64)

    func testFilterFamilyForwardsToTheProxyElseTheSuperCompound() {
        let project = makeProject()
        // No proxy: the MOCollection super laws answer (the m26 family).
        project.isVariantBased = false
        XCTAssertNil(project.unfilter(),
                     "a non-variant-based collection's unfilter is nil (the super law)")
        XCTAssertNil(project.filter(),
                     "the nil search predicate leaves the filter nil")
        // A proxy: the SMART's own m26 laws forward verbatim.
        let smart = MOSmartCollection()
        smart.searchPredicate = NSPredicate(format: "isTrashed == 0")
        project.setSmartCollectionAsContentOwnerProxy(smart)
        XCTAssertEqual(project.unfilter(), smart.unfilter(),
                       "the proxy's own unfilter answers (0x15eec0)")
        XCTAssertEqual(project.filter(), smart.filter(),
                       "the proxy's own filter answers (0x15ef64)")
        XCTAssertNotNil(project.filter(),
                       "the forwarded filter is the smart's own m26 compound")
    }

    // MARK: - The user-collections walks (milestone 34)

    func testUserCollectionsWalkSkipsTheBuiltInsAndTheirChildren() {
        let project = makeProject()
        let smart = MOSmartCollection()
        let folder = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let catalogFolder = MOCatalogFolderCollection(uuid: UUID().uuidString, context: nil)
        let lastCaptures = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.mLastCapturesCollection = lastCaptures
        let captureChild = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        captureChild.parent = lastCaptures
        let trashChild = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.mTrashCollection = trashChild
        project.children = [smart, folder, catalogFolder, captureChild, trashChild]
        let users = project.userCollections
        XCTAssertEqual(users.count, 2,
                       "the walk keeps the user collections (0x15ba00): the catalog-kind, the lastCaptures child, the trash child and the built-ins skip")
        XCTAssertTrue(users[0] === smart && users[1] === folder,
                      "the survivors are the smart album and the plain folder")
    }

    func testFolderCollectionsWalkAppliesTheTransientGate() {
        let project = makeProject()
        let kept = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let transient = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        transient.addStates(0x40)  // the BaseObject transient bit
        let trashEntry = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.mTrashCollection = trashEntry
        project.mAllCollections = [trashEntry, kept, transient]
        let including = project.folderCollectionsIncludingTransient(true)
        XCTAssertTrue(including.count == 2
                      && including[0] === kept && including[1] === transient,
                      "including YES skips only the seven built-ins (0x15bf68)")
        let excluding = project.folderCollectionsIncludingTransient(false)
        XCTAssertEqual(excluding.count, 1)
        XCTAssertTrue(excluding[0] === kept,
                      "including NO additionally filters the transient entries")
        XCTAssertTrue(project.allFolderCollections.count == 2,
                      "the all tail call passes YES (0x15c2c0)")
        XCTAssertTrue(project.nonTransientFolderCollections.count == 1,
                      "the non-transient tail call passes NO (0x15c2c8)")
    }

    func testInsertFamilyBracketsAndRecordsTheFactoryDemands() {
        let project = BracketRecorderProject(uuid: UUID().uuidString, context: nil)
        XCTAssertNil(project.insertUserCollectionNamed("My Album", class: MOSmartCollection.self),
                     "the CD class factory is unported - nil answers (0x15b554)")
        XCTAssertEqual(project.willKeys, ["userCollections"],
                       "the insert brackets the userCollections key (CFString 0x5e92e0)")
        XCTAssertEqual(project.didKeys, ["userCollections"])
        XCTAssertEqual(project.collectionWithNameParentCalls, 1)
        XCTAssertNil(project.insertUserCollectionNamed("My Album", class: MOSmartCollection.self, at: 5))
        XCTAssertEqual(project.collectionWithNameParentTransientIndexCalls, 1,
                       "the out-of-range index resolves to the children count (0x15b5d0)")
        XCTAssertEqual(project.willKeys.count, 2)
        XCTAssertNil(project.insertFolderCollectionNamed("My Folder", class: MOTempFolderCollection.self))
        XCTAssertEqual(project.willKeys.last, "foldersCollections",
                       "the folder insert brackets the original's own plural key (CFString 0x5e9320)")
        XCTAssertEqual(project.collectionWithNameParentCalls, 2)
    }

    func testCatalogCollectionAnswersSelfForNonRootProjects() {
        let project = makeProject()
        XCTAssertEqual(project.catalogCollection, project,
                       "a non-root project's block answers ITSELF (0x15b980)")
        XCTAssertEqual(project.catalogCollectionBlockCalls, 1,
                       "the main-thread block demand records (0x15b6f8)")
        XCTAssertEqual(project.catalogCollectionFetchOrCreateCalls, 0,
                       "the fetch-or-create path only runs for the catalog root")
        XCTAssertTrue(project.cloudCollections.isEmpty,
                      "the unported MOCloudCollection kind test admits nothing (0x15bd54)")
    }

    func testFetchImagesDispatchesOnTheDocumentType() {
        let project = makeProject()
        XCTAssertTrue(project.fetchImages().isEmpty,
                      "the unported object machinery answers empty (0x15cd18)")
        XCTAssertEqual(project.fetchImagesCalls, 1)
        XCTAssertEqual(project.imageIDsToFetchForSessionCalls, 1,
                       "a documentless project fetches the session way")
        XCTAssertEqual(project.imageIDsToFetchForCatalogCalls, 0)
        let catalog = MOCatalog(documentUUID: UUID().uuidString, context: nil)
        project.owningDocument = catalog
        XCTAssertTrue(project.fetchImages().isEmpty)
        XCTAssertEqual(project.imageIDsToFetchForCatalogCalls, 1,
                       "a catalog document dispatches to the catalog fetch")
        XCTAssertEqual(project.imageIDsToFetchForSessionCalls, 1)
    }

    // MARK: - The content getters (milestone 35)

    func testInitContentBuildsTheContentAndSnapshotsTheRowIDs() {
        let project = makeProject()
        project.setContent(nil)
        project.initContent()
        XCTAssertEqual(project.initContentCalls, 1)
        XCTAssertEqual(project.transientImageLinkInsertCalls, 1,
                      "the transient MOImageInCollection batch demand records")
        let content = project.content as? CollectionContent
        XCTAssertNotNil(content,
                        "initContent builds a real CollectionContent (initWithImageLinks:forCollection: 0x450280)")
        XCTAssertEqual(content?.selectedRowIdsLoadCalls, 1,
                       "the SelectedVariantsDatabaseHelper selected load records (0x455580)")
        XCTAssertEqual(content?.compareRowIdsLoadCalls, 1,
                       "the compare load records (0x455280)")
        XCTAssertEqual(project.checkPrimaryAndCompareVariantsCalls, 1,
                      "the checkPrimaryAndCompareVariants demand records (0x443060)")
        XCTAssertEqual(project.selectedVariantRowIDsStore, [],
                       "the selected rowID snapshot stores (0x15d7cc)")
        XCTAssertEqual(project.compareVariantsRowIDsStore, [],
                       "the compare rowID snapshot stores (0x15d848)")
        // The proxy save/clear/restore bracket: a proxy set during
        // initContent survives the walk.
        let smart = MOSmartCollection()
        project.setSmartCollectionAsContentOwnerProxy(smart)
        project.setContent(nil)
        project.initContent()
        XCTAssertEqual(project.contentOwnerProxy, smart,
                      "the saved proxy restores after the build (0x15d87c)")
    }

    func testContentGettersAnswerTheAccessorsChains() {
        let project = makeProject()
        let content = project.content as! CollectionContent
        XCTAssertTrue(project.imageLinks() === content.imageLinksAccessor,
                      "imageLinks answers the content's imageLinks accessor (0x15da34 -> 0x126f60)")
        XCTAssertTrue(project.unfilteredVariants() === content.unfilteredVariantsAccessor,
                      "unfilteredVariants answers the unfiltered accessor (0x15db08)")
        XCTAssertTrue(project.resultingVariants() === content.filteredVariantsAccessor,
                      "resultingVariants answers the with-selection accessor (0x15dbdc)")
        XCTAssertTrue(project.unfilteredVariants()?.allVariants().isEmpty ?? false,
                      "the variants chain rides allVariants (0x13d95c)")
        XCTAssertTrue(project.selectedVariants()?.isEmpty ?? false,
                      "selectedVariants rides the selection indexes (0x13f38c)")
        XCTAssertTrue(project.compareVariants()?.isEmpty ?? false,
                      "compareVariants rides the compare indexes")
        XCTAssertTrue(project.images()?.isEmpty ?? false,
                      "images rides the unfiltered accessor's images surface (0x126e04)")
        XCTAssertTrue(project.filteredImages()?.isEmpty ?? false,
                      "filteredImages rides the resulting accessor (0x126e48)")
        XCTAssertEqual(project.variantCount(), 0,
                       "the project's own variantCount is the constant zero (0x15e004)")
        XCTAssertEqual(project.countOfVariants(), 0,
                      "countOfVariants rides variantCountForFilter (0x15e00c)")
        XCTAssertEqual(content.variantCountForFilterCalls, 1)
    }

    func testPrimaryVariantFamilyForwardsToTheProxyElseTheBase() {
        let project = makeProject()
        XCTAssertNil(project.primaryVariant,
                     "the nil-proxy branch rides the CollectionBase rowid getter (0x61c38)")
        XCTAssertEqual(project.primaryVariantFetchCalls, 1)
        // The m55 setter law sits in the project's super chain
        // (msgSendSuper2 searches ProjectCollectionBase, then the
        // MOCollection 0x11ff78 law before the CollectionBase
        // store): the NIL variant rides the law's deselect path -
        // the resort demand proves the forward.
        project.setPrimaryVariant(nil)
        XCTAssertEqual(project.primaryVariantResortCalls, 1,
                       "the nil-proxy branch forwards into the MOCollection setter law")
        XCTAssertEqual(project.primaryVariantSetCalls, 0,
                       "the nil path deselects without the raw store")
        // The raw store poses the project's primary (the
        // CollectionBase mirror the proxy branch reads).
        let variant = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project._setPrimaryVariant(variant)
        XCTAssertEqual(project.primaryVariantSetCalls, 1,
                       "the raw store lands through the CollectionBase setter (0x61d14)")
        XCTAssertTrue(project.primaryVariant === variant,
                      "the mirror store answers")
        // A proxy: the proxy's own surfaces answer (0x15ddf8/0x15de9c).
        let smart = MOSmartCollection()
        smart._setPrimaryVariant(variant)
        project.setSmartCollectionAsContentOwnerProxy(smart)
        XCTAssertTrue(project.primaryVariant === variant,
                      "the proxy's own primaryVariant answers")
        XCTAssertEqual(project.primaryVariantSetCalls, 1,
                       "the proxy branch does not touch the project's base setter")
        project.setSelectedVariants([], withPrimaryVariant: nil)
        XCTAssertEqual(smart.setSelectedVariantsCalls, 1,
                       "the pair forwards to the proxy (the smart inherits the MOCollection base 0x125fd0)")
    }

    func testVariantSurfacesDispatchOnTheProxy() {
        let project = makeProject()
        let content = project.content as! CollectionContent
        XCTAssertTrue(project.variants()?.isEmpty ?? false,
                      "the nil-proxy branch rides the MOCollection chain (0x15e094)")
        XCTAssertEqual(content.variantsForFilterCalls, 0)
        let smart = MOSmartCollection()
        project.setSmartCollectionAsContentOwnerProxy(smart)
        _ = project.variants()
        XCTAssertEqual(content.variantsForFilterCalls, 1,
                       "the proxy branch answers [content variantsForFilter:[super unfilter]]")
        _ = project.filteredVariants()
        XCTAssertEqual(content.variantsForFilterCalls, 2,
                       "filteredVariants rides the super FILTER compound (0x15e170)")
        _ = project.images()
        XCTAssertEqual(content.imagesForVariantFilterCalls, 1,
                       "images rides imagesForVariantFilter with the super unfilter (0x15e24c)")
        _ = project.filteredImages()
        XCTAssertEqual(content.imagesForVariantFilterCalls, 2,
                       "filteredImages rides the super filter (0x15e328)")
    }

    // MARK: - The mutators (milestone 36)

    /// The measured detach sequence: the smart fills its content
    /// slot (detachFromProject 0x162b74) and the project's detach
    /// joins it into the detached set.
    private func detach(_ smart: MOSmartCollection, of project: MOProjectCollection) {
        smart.detachFromProject()
        project.detachCollectionContentForSmartCollection(smart)
    }

    func testAddVariantsForwardsThenWalksTheDetachedSmarts() {
        let project = makeProject()
        let smart = MOSmartCollection()
        detach(smart, of: project)
        project.addVariants([])
        XCTAssertEqual(project.addVariantsCalls, 1,
                       "the [super addVariants:] forward records the base demand (0x121978)")
        XCTAssertEqual(smart.projectAddVariantsCalls, 1,
                       "the detached smart joins the walk (projectAddVariants: 0x45bd00)")
        XCTAssertEqual(project.keywordAccumulationCalls, 1,
                       "the keyword accumulation demand records (the mutable-set walk)")
    }

    func testRemoveVariantsWalksTheDetachedSmartsThenForwards() {
        let project = makeProject()
        let smart = MOSmartCollection()
        detach(smart, of: project)
        project.removeVariants([])
        XCTAssertEqual(smart.projectRemoveVariantsCalls, 1,
                       "the detached walk precedes the super forward (0x15e800)")
        XCTAssertEqual(project.removeVariantsCalls, 1,
                       "the [super removeVariants:] forward records (0x12775c)")
    }

    func testTheDeleteCascadeAndRemoveAllImagesRideTheDetachedCopy() {
        let project = makeProject()
        let smart = MOSmartCollection()
        detach(smart, of: project)
        project.removeAllImages()
        XCTAssertEqual(project.removeAllImagesCalls, 1,
                       "the [super removeAllImages] forward records (0x12870c)")
        project.deleteFromManagedObjectContext(keepImageSettings: true)
        XCTAssertEqual(smart.undetachCollectionContentCalls, 1,
                       "the cascade rides the detached COPY - the smart deletes itself (the 0x163770 detached branch)")
        project.childDidRemoveVariantLinks([])
        XCTAssertEqual(project.childDidRemoveVariantLinksCalls, 1,
                       "the link/variant machinery demand records (0x15e938)")
    }

    // MARK: - The KVO override family (milestone 37)

    func testTheValueForKeyPairForwardsThroughTheProxyOrTheSuper() {
        let project = BracketRecorderProject(uuid: UUID().uuidString, context: nil)
        project.willChangeValue(forKey: "userCollections")
        XCTAssertEqual(project.willKeys, ["userCollections"],
                       "an unforwarded key rides the super notification (0x15f1ec)")
        // A proxy for the key: the branch forwards the notification
        // TO THE PROXY and ends.
        let smart = BracketRecorderSmart()
        project.setContentOwnerProxy(smart)
        project.willChangeValue(forKey: "unfreeze")
        XCTAssertEqual(smart.keys, ["unfreeze"],
                      "the four-key proxy branch forwards to the proxy (contentOwnerProxyForKey:)")
        project.didChangeValue(forKey: "unfreeze")
        XCTAssertEqual(smart.didKeys, ["unfreeze"],
                      "the did twin forwards the same way (0x15f4b8)")
        XCTAssertEqual(project.kvoDeepNotificationCalls, 0,
                       "the proxy branch never rides the deep trash branch")
        project.setContentOwnerProxy(nil)
        project.didKeys.removeAll()
        project.didChangeValue(forKey: "userCollections")
        XCTAssertEqual(project.didKeys, ["userCollections"])
    }

    func testTheAtIndexesPairGatesOnReplacementAndTheKey() {
        let project = makeProject()
        project.willChange(.insertion, valuesAt: IndexSet(integer: 0), forKey: "imageLinks")
        XCTAssertEqual(project.variantCountWillChangeBracketCalls, 0,
                       "only a REPLACEMENT change rides the extra law (0x15f7a4)")
        project.willChange(.replacement, valuesAt: IndexSet(integer: 0), forKey: "imageLinks")
        XCTAssertEqual(project.variantCountWillChangeBracketCalls, 0,
                       "a non-root project skips the variantCount bracket")
        let kept = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let transient = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        transient.addStates(0x40)
        project.mAllCollections = [kept, transient]
        project.willChange(.replacement, valuesAt: IndexSet(integer: 1), forKey: "allCollections")
        XCTAssertEqual(project.collectionWillChangeImageLinksBracketCalls, 0,
                       "a transient collection fails the shouldUpdate gate")
        project.willChange(.replacement, valuesAt: IndexSet(integer: 0), forKey: "allCollections")
        XCTAssertEqual(project.collectionWillChangeImageLinksBracketCalls, 1,
                       "a plain folder passes the gate and rides the collection bracket")
        project.didChange(.replacement, valuesAt: IndexSet(integer: 0), forKey: "allCollections")
        XCTAssertEqual(project.collectionDidChangeImageLinksBracketCalls, 1,
                       "the did twin gates the same way (0x15fc74)")
    }

    func testVariantsCountChangedAppliesTheCounterLaws() {
        let project = makeProject()
        let image = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        project.imageTrashFlags[image] = true
        project.variantsCountChangedForImage(image, by: 2)
        XCTAssertEqual(project.trashVariantCount, NSNumber(value: 2),
                       "a trashed image adds the delta to the trash counter (slot 0x66c300)")
        XCTAssertNil(project.allImagesVariantCount,
                     "the trashed branch leaves the allImages counter untouched")
        project.imageTrashFlags[image] = false
        project.imageInsideCatalogFlags[image] = true
        project.variantsCountChangedForImage(image, by: 3)
        XCTAssertEqual(project.allImagesVariantCount, NSNumber(value: 3),
                       "a non-trashed image adds the delta to the allImages counter (slot 0x66c2fc)")
        XCTAssertEqual(project.insideCatalogVariantCount, NSNumber(value: 3),
                       "an inside-catalog image additionally adds to the catalog counter (slot 0x66c304)")
    }

    func testShouldUpdateGatesAndTheCollectionPair() {
        let project = makeProject()
        let smart = MOSmartCollection()
        let kept = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        let transient = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        transient.addStates(0x40)
        XCTAssertFalse(project.shouldUpdateOnImageInCollectionChanges(smart, changeKind: 3),
                       "a smart album answers NO (the isSmartAlbum branch, 0x161304)")
        XCTAssertTrue(project.shouldUpdateOnImageInCollectionChanges(kept, changeKind: 3))
        XCTAssertFalse(project.shouldUpdateOnImageInCollectionChanges(transient, changeKind: 3),
                      "a transient collection answers NO (the isTransient answer)")
        project.collectionWillChangeImageLinks(smart, change: .removal, atIndexes: IndexSet(integer: 0))
        XCTAssertEqual(project.kvoDeepNotificationCalls, 0,
                       "the gate denies the smart album walk (0x160700)")
        project.collectionWillChangeImageLinks(kept, change: .removal, atIndexes: IndexSet(integer: 0))
        XCTAssertEqual(project.kvoDeepNotificationCalls, 1,
                       "the gate passes and the affected-links walk records")
        project.collectionDidChangeImageLinks(kept, change: .insertion, atIndexes: IndexSet(integer: 0))
        XCTAssertEqual(project.kvoDeepNotificationCalls, 2,
                       "the did twin records the same way (0x160940)")
        let image = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        XCTAssertEqual(project.countOfCollectionsInContainingImage(image), 0,
                       "the unported collectionLinks walk answers zero (0x160c84)")
        XCTAssertEqual(project.countOfCollectionsInContainingImageCalls, 1)
        project.variantsWillChange(.insertion, valuesAtIndexes: IndexSet(integer: 0),
                                   forImage: image, inImageLink: image)
        XCTAssertEqual(project.kvoDeepNotificationCalls, 3,
                       "the variantsWillChange forward records (0x160154)")
        project.variantsDidChange(.insertion, valuesAtIndexes: IndexSet(integer: 0),
                                  forImage: image, inImageLink: image)
        XCTAssertEqual(project.kvoDeepNotificationCalls, 4,
                       "the variantsDidChange super forward records (0x160188)")
        XCTAssertEqual(project.variantCountWillChangeBracketCalls, 0,
                       "a non-root project skips the variantCount bracket")
        project.variantPropertyChanged(image, forKey: "rating", oldValue: nil, newValue: nil)
        XCTAssertEqual(project.kvoDeepNotificationCalls, 5,
                       "the variantPropertyChanged walk records (0x1603b4)")
    }
}

/// The KVO bracket recorder for the insertion family (the m30 gotcha:
/// Foundation KVO registration traps on the @Published name key).
private final class BracketRecorderProject: MOProjectCollection {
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

/// The proxy-side notification recorder (the same recording-only
/// pattern as BracketRecorderProject).
private final class BracketRecorderSmart: MOSmartCollection {
    var keys: [String] = []
    var didKeys: [String] = []
    override func willChangeValue(forKey key: String) {
        keys.append(key)
    }
    override func didChangeValue(forKey key: String) {
        didKeys.append(key)
    }
}
