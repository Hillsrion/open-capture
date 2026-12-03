import XCTest
@testable import AppCoreShared

/// The measured ProjectCollectionBase laws (AppCoreShared
/// 0x212ff0..0x215ed8): the row-backed translation base between
/// MOCollection and the project collections.
final class ProjectCollectionBaseTests: XCTestCase {

    /// Foundation KVO registration for the "name" key traps on this
    /// Swift rendering (the m30 gotcha); the brackets are verified by
    /// recording the willChangeValue/didChangeValue pairs directly.
    private final class BracketRecorder: ProjectCollectionBase {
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

    private func makeRecorder() -> BracketRecorder {
        BracketRecorder(uuid: UUID().uuidString, context: nil)
    }

    // MARK: - The scalar families (the short and int columns)

    func testShortColumnFamilyStoresTruncatesAndBrackets() {
        let base = makeRecorder()
        // Unset column: the pass-through reads 0, HasBeenSet is the
        // column-9 null test, AsNSNumber is nil (0x2134f8).
        XCTAssertEqual(base.captureCounterIncrement, 0,
                       "the unset column reads 0 (0x21347c)")
        XCTAssertFalse(base.captureCounterIncrementHasBeenSet,
                       "the null column has not been set (0x2134b8)")
        XCTAssertNil(base.captureCounterIncrementAsNSNumber,
                     "the null column's number is nil (0x2134f8)")
        base.setCaptureCounterIncrement(70000)
        XCTAssertEqual(base.rawCaptureCounterIncrement, 4464,
                       "the short column truncates to int16 (the sxth law)")
        XCTAssertEqual(base.captureCounterIncrement, 4464)
        XCTAssertTrue(base.captureCounterIncrementHasBeenSet)
        XCTAssertEqual(base.captureCounterIncrementAsNSNumber,
                       NSNumber(value: 4464))
        XCTAssertEqual(base.willKeys, ["captureCounterIncrement"],
                       "the store opens with willChangeValue (0x21358c)")
        XCTAssertEqual(base.didKeys, ["captureCounterIncrement"],
                       "and closes with didChangeValue (CFString 0x5db6a0)")
        // The measured no-op guard: an identical value on a set
        // column is a NO-OP (the bracket does not fire).
        base.setCaptureCounterIncrement(70000)
        XCTAssertEqual(base.willKeys.count, 1,
                       "the identical store is a no-op (0x21358c)")
        // An equal-but-null column still stores (the isNullCol
        // branch of the guard).
        base.rawCaptureCounterIncrement = nil
        base.setCaptureCounterIncrement(0)
        XCTAssertEqual(base.rawCaptureCounterIncrement, 0,
                       "an equal value on a null column stores")
        XCTAssertEqual(base.willKeys.count, 2)
        // The AsNSNumber setter: shortValue with the same guard.
        base.setCaptureCounterIncrementAsNSNumber(NSNumber(value: 300))
        XCTAssertEqual(base.rawCaptureCounterIncrement, 300,
                       "shortValue: stores (0x213668)")
        XCTAssertEqual(base.willKeys.count, 3)
        base.setCaptureCounterIncrementAsNSNumber(nil)
        XCTAssertNil(base.rawCaptureCounterIncrement,
                     "a nil clears the set column under the bracket")
        XCTAssertEqual(base.willKeys.count, 4)
        base.setCaptureCounterIncrementAsNSNumber(nil)
        XCTAssertEqual(base.willKeys.count, 4,
                       "clearing an already-null column is a no-op (0x2137c0)")
    }

    func testIntColumnFamilyCarriesTheSameLaws() {
        let base = makeRecorder()
        base.setCaptureCounter(-3)
        XCTAssertEqual(base.rawCaptureCounter, -3,
                       "the int column b stores (0x213c44)")
        XCTAssertEqual(base.captureCounter, -3)
        XCTAssertEqual(base.captureCounterAsNSNumber, NSNumber(value: -3))
        XCTAssertEqual(base.willKeys, ["captureCounter"],
                       "the int bracket fires (CFString 0x5db6e0)")
        base.setCaptureCounter(-3)
        XCTAssertEqual(base.willKeys.count, 1,
                       "the identical int store is a no-op")
        // The import counter carries NO +1 offset here - a pure row
        // pass-through (unlike MODocumentContent's law).
        base.setImportCounter(5)
        XCTAssertEqual(base.importCounter, 5,
                       "the project's own import counter has no +1 offset (0x214548)")
        XCTAssertEqual(base.importCounterAsNSNumber, NSNumber(value: 5))
        base.setOutputCounter(2)
        XCTAssertEqual(base.outputCounter, 2)
        XCTAssertTrue(base.outputCounterHasBeenSet)
        XCTAssertFalse(base.captureCounterIncrementHasBeenSet,
                      "the capture increment column stays untouched")
    }

    func testProcessAndCaptureCollectionOptionsCarryTheFamilyLaws() {
        let base = makeRecorder()
        base.setProcessCollectionOptions(9)
        XCTAssertEqual(base.processCollectionOptions, 9)
        XCTAssertTrue(base.processCollectionOptionsHasBeenSet)
        XCTAssertEqual(base.processCollectionOptionsAsNSNumber, NSNumber(value: 9))
        base.setCaptureCollectionOptions(-2)
        XCTAssertEqual(base.captureCollectionOptions, -2)
        XCTAssertEqual(base.captureCollectionOptionsAsNSNumber, NSNumber(value: -2))
        base.setImportCounterIncrement(3)
        XCTAssertEqual(base.importCounterIncrement, 3)
        XCTAssertEqual(base.outputCounterIncrement, 0,
                       "the untouched output increment reads 0")
        XCTAssertTrue(base.importCounterIncrementHasBeenSet)
        XCTAssertEqual(base.willKeys,
                       ["processCollectionOptions", "captureCollectionOptions",
                        "importCounterIncrement"],
                       "each family bracket fires around its store")
    }

    // MARK: - The string columns

    func testStringColumnsCarryThePointerEqualityNoOpLaw() {
        let base = makeRecorder()
        XCTAssertNil(base.selectedRecipeName,
                     "the unset string column reads nil (0x214f5c)")
        base.setSelectedRecipeName("High Contrast")
        XCTAssertEqual(base.selectedRecipeName, "High Contrast")
        XCTAssertEqual(base.willKeys, ["selectedRecipeName"],
                       "the string setter brackets its store (0x214fa0)")
        // The pointer-equality no-op rendered as value equality: an
        // identical string does not fire the bracket.
        base.setSelectedRecipeName("High Contrast")
        XCTAssertEqual(base.willKeys.count, 1)
        base.setCaptureNamingTokenBasedFormat("{name}_{counter}")
        XCTAssertEqual(base.captureNamingTokenBasedFormat, "{name}_{counter}")
        // setName: brackets the stored name (0x215188) - the same
        // law the flattened SmartCollectionBase carries (m30).
        base.setName("My Project")
        XCTAssertEqual(base.name, "My Project")
        XCTAssertEqual(base.willKeys.last, "name")
        XCTAssertEqual(base.didKeys.last, "name")
    }

    // MARK: - The to-many mirror arrays

    func testToManyFetchesCacheIntoTheMirror() {
        let base = makeRecorder()
        let folder = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        // setAllCollections: is the setArray: tail call (0x215454) -
        // a nil-messaging no-op while the mirror is nil.
        base.setAllCollections([folder])
        XCTAssertTrue(base.allCollectionsIsNil,
                      "the mirror starts nil (0x21543c) and the nil setArray: is a no-op")
        XCTAssertEqual(base.fetchAllCollectionsCalls, 0)
        // The first read fetches and materializes the mirror.
        XCTAssertTrue(base.allCollections.isEmpty,
                      "the unported fetch materializes an empty result (0x2152a4)")
        XCTAssertEqual(base.fetchAllCollectionsCalls, 1,
                       "the nil mirror fetches once")
        XCTAssertFalse(base.allCollectionsIsNil,
                       "the fetch materializes the mirror")
        XCTAssertFalse(base.allCollectionsHasBeenSet,
                       "an empty fetch is not set (the count test, 0x2153fc)")
        // The cached read: the non-nil mirror returns without fetching.
        _ = base.allCollections
        XCTAssertEqual(base.fetchAllCollectionsCalls, 1)
        // A materialized mirror replaces its content through setArray:.
        base.mAllCollections = [folder]
        XCTAssertTrue(base.allCollectionsHasBeenSet)
        base.setAllCollections([])
        XCTAssertEqual(base.allCollections.count, 0,
                       "a materialized mirror replaces its content")
        XCTAssertFalse(base.allCollectionsHasBeenSet)
        // enabledRecipes: the EnabledOutputRecipeBase fetch twin.
        // The count test reads through the getter - the fetch
        // materializes the mirror.
        XCTAssertTrue(base.enabledRecipesIsNil)
        XCTAssertFalse(base.enabledRecipesHasBeenSet)
        XCTAssertEqual(base.fetchEnabledRecipesCalls, 1,
                       "the HasBeenSet count test fetches (0x2155bc)")
        _ = base.enabledRecipes
        XCTAssertEqual(base.fetchEnabledRecipesCalls, 1,
                       "the materialized mirror returns without fetching")
        XCTAssertFalse(base.enabledRecipesIsNil)
    }

    // MARK: - The to-one relations

    func testTrashCollectionCarriesTheRowidRelationLaws() {
        let base = makeRecorder()
        XCTAssertFalse(base.trashCollectionHasBeenSet,
                       "the null column reads 0 (0x2159d4)")
        XCTAssertTrue(base.trashCollectionIsNil,
                     "the mirror starts nil (0x215a14)")
        XCTAssertNil(base.trashCollection,
                     "the fetch stand-in answers the nil mirror")
        XCTAssertEqual(base.fetchTrashCollectionCalls, 1)
        // The rowid-equality no-op: a nil value on a null column
        // compares 0 == 0 and is a NO-OP (0x215b28).
        base.setTrashCollection(nil)
        XCTAssertEqual(base.willKeys.count, 0,
                       "the nil-nil relation store is a no-op")
        XCTAssertEqual(base.relationshipMaintenanceRemoveCalls, 0)
        let trash = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        trash.databaseRowID = 77
        base.setTrashCollection(trash)
        XCTAssertEqual(base.trashCollectionRowID, 77,
                       "the column stores the value's rowid")
        XCTAssertTrue(base.trashCollectionHasBeenSet)
        XCTAssertFalse(base.trashCollectionIsNil)
        XCTAssertEqual(base.trashCollection, trash,
                       "the mirror is the fetch stand-in")
        XCTAssertEqual(base.relationshipMaintenanceAddCalls, 1,
                       "the new object's add-maintenance records")
        XCTAssertEqual(base.willKeys, ["trashCollection"],
                       "the relation bracket fires (CFString 0x5d37c0)")
        // An identical rowid is a no-op.
        let sameRowID = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        sameRowID.databaseRowID = 77
        base.setTrashCollection(sameRowID)
        XCTAssertEqual(base.relationshipMaintenanceRemoveCalls, 0,
                       "the rowid-equal store is a no-op")
        XCTAssertEqual(base.relationshipMaintenanceAddCalls, 1)
        XCTAssertEqual(base.willKeys.count, 1)
        // The clear: the old object's remove-maintenance records.
        base.setTrashCollection(nil)
        XCTAssertEqual(base.relationshipMaintenanceRemoveCalls, 1,
                       "the old object's remove-maintenance records")
        XCTAssertFalse(base.trashCollectionHasBeenSet)
        XCTAssertTrue(base.trashCollectionIsNil)
        XCTAssertEqual(base.willKeys.count, 2,
                       "the clear runs under the bracket")
        // The maintenance-free fast path (0x215cd0).
        base.setTrashCollection_rowid(9)
        XCTAssertEqual(base.trashCollectionRowID, 9)
        XCTAssertTrue(base.trashCollectionHasBeenSet)
        XCTAssertEqual(base.relationshipMaintenanceAddCalls, 1,
                       "the _rowid fast path does no maintenance")
        XCTAssertNil(base.trashCollection,
                     "the fast path leaves the mirror untouched")
        XCTAssertEqual(base.willKeys.last, "trashCollection",
                       "the fast path brackets the row store")
        XCTAssertEqual(base.didKeys.last, "trashCollection")
    }

    func testProcessAndDestinationRelationsFollowTheTwinLaws() {
        let base = makeRecorder()
        let process = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
        process.databaseRowID = 55
        base.setProcessCollection(process)
        XCTAssertEqual(base.processCollectionRowID, 55)
        XCTAssertTrue(base.processCollectionHasBeenSet)
        XCTAssertFalse(base.processCollectionIsNil)
        XCTAssertEqual(base.processCollection, process)
        XCTAssertEqual(base.fetchProcessCollectionCalls, 1,
                       "the processCollection fetch demand records (0x215dfc)")
        XCTAssertEqual(base.relationshipMaintenanceAddCalls, 1,
                       "the process set's add-maintenance records")
        XCTAssertEqual(base.willKeys, ["processCollection"],
                       "the process bracket fires (CFString 0x5d37a0)")
        let location = MOPathLocation(folderPath: "/Volumes/Photos", isTransient: false)
        base.setCaptureDestinationLocation(location)
        XCTAssertTrue(base.captureDestinationLocation === location,
                       "the mirror is the fetch stand-in (0x21569c)")
        XCTAssertTrue(base.captureDestinationLocationHasBeenSet)
        XCTAssertFalse(base.captureDestinationLocationIsNil)
        XCTAssertEqual(base.fetchCaptureDestinationLocationCalls, 1)
        // The maintenance counters are shared across the relation
        // setters (the process set already counted one add).
        XCTAssertEqual(base.relationshipMaintenanceAddCalls, 2)
        // The pointer-identical store is a no-op (the rowid compare's
        // rendering for the rowid-less location class).
        base.setCaptureDestinationLocation(location)
        XCTAssertEqual(base.relationshipMaintenanceAddCalls, 2)
        XCTAssertEqual(base.relationshipMaintenanceRemoveCalls, 0)
        XCTAssertEqual(base.willKeys.count, 2,
                       "the identical destination store is a no-op (0x215778)")
        // The nil store clears the mirror.
        base.setCaptureDestinationLocation(nil)
        XCTAssertTrue(base.captureDestinationLocationIsNil,
                     "the nil store clears the mirror")
        XCTAssertEqual(base.relationshipMaintenanceRemoveCalls, 1,
                      "the destination's old-object remove-maintenance records")
        // The recorded rowid fast path (0x215920).
        base.setCaptureDestinationLocation_rowid(12)
        XCTAssertEqual(base.setCaptureDestinationLocationRowIDCalls, 1,
                       "the rowid fast path records")
    }

    // MARK: - reset

    func testResetRecordsTheTranslatedSettersWalk() {
        let base = makeRecorder()
        base.reset()
        XCTAssertEqual(base.resetCalls, 1,
                       "the main-thread-bracketed translated-setters walk records (0x21309c)")
    }
}
