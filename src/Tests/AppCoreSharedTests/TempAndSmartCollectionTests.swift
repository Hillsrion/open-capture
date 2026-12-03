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
