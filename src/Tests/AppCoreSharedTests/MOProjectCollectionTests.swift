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
        project.setContentOwnerProxy(NSObject())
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
        XCTAssertNil(project.content,
                     "the nil content warns and answers nil (CFString 0x5e94a0)")
        XCTAssertEqual(project.initContentCalls, 1,
                       "the lazy initContent demand records (0x15d5e8 - the m33 target)")
        _ = project.content
        XCTAssertEqual(project.initContentCalls, 2,
                       "every nil read demands initContent again (the original re-attempts each read)")
        let stored = NSObject()
        project.setContent(stored)
        XCTAssertEqual(project.content, stored,
                        "the plain ivar store (0x161808)")
        // The pending-reset flow: pending + nil proxy -> resort +
        // refilter + setSelectedVariants, and the flag clears. A
        // non-nil proxy skips the flow.
        project.setContentOwnerProxy(NSObject())
        project.contentResetPending = true
        XCTAssertEqual(project.content, stored)
        XCTAssertTrue(project.contentResetPending,
                      "a non-nil proxy skips the reset flow")
        XCTAssertEqual(project.contentResortCalls, 0)
        project.setContentOwnerProxy(nil)
        XCTAssertEqual(project.content, stored)
        XCTAssertFalse(project.contentResetPending,
                       "the pending flag clears in the reset flow (0x15d924)")
        XCTAssertEqual(project.contentResortCalls, 1,
                       "[content resort] records (0x45ee40)")
        XCTAssertEqual(project.contentRefilterCalls, 1,
                       "[content refilter] records (0x45d2c0)")
        XCTAssertEqual(project.contentSetSelectedVariantsCalls, 1,
                       "[content setSelectedVariantsWithRowIDs:] records (0x469fa0)")
    }

    func testContentOwnerProxyForKeyAnswersOnlyTheFourForwardingKeys() {
        let project = makeProject()
        let proxy = NSObject()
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
        XCTAssertEqual(project.projectForChildrenCollections, project,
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
        let detached = NSObject()
        project.setDetachedSmartCollections(detached)
        XCTAssertEqual(project.detachedSmartCollections, detached,
                       "the plain ivar pair (0x161898/0x1618a8)")
    }
}
