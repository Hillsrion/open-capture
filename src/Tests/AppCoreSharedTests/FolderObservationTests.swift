import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class FolderObservationTests: XCTestCase {
    private var root: URL!
    private var folder: MOFolderCollection!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderObservationTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        folder = MOFolderCollection(uuid: UUID().uuidString, context: nil)
        folder.folderPath = root.path
    }

    override func tearDownWithError() throws {
        folder?.stopObservingFS()
        folder = nil
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor
    func testDirectoryEventsDiscoverAndRemoveFilesWithoutChangingExistingIdentifiers() throws {
        try write("first.nef")
        try folder.syncWithFSContentsThrowing()
        let first = try XCTUnwrap(folder.images.first)
        folder.startObservingFS()
        folder.startObservingFS()
        let added = expectation(forNotification: .COFolderCollectionDidSync, object: folder) { _ in
            self.folder.images.count == 2
        }
        try write("second.nef")
        wait(for: [added], timeout: 5)
        XCTAssertTrue(folder.images.first === first)
        XCTAssertEqual(folder.itemCount, 2)

        let removed = expectation(forNotification: .COFolderCollectionDidSync, object: folder) { _ in
            self.folder.images.count == 1
        }
        try FileManager.default.removeItem(at: root.appendingPathComponent("second.nef"))
        wait(for: [removed], timeout: 5)
        XCTAssertTrue(folder.images.first === first)
        XCTAssertEqual(folder.itemCount, 1)
    }

    @MainActor
    func testStopCancelsPendingRefreshAndFutureEvents() throws {
        folder.startObservingFS()
        let refreshed = expectation(forNotification: .COFolderCollectionDidSync, object: folder)
        refreshed.isInverted = true
        try write("pending.nef")
        // Deliver the vnode event but stop before its debounced scan executes.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        folder.stopObservingFS()
        try write("later.nef")
        wait(for: [refreshed], timeout: 0.5)
        XCTAssertTrue(folder.images.isEmpty)
    }

    @MainActor
    func testSwitchingFolderCancelsOldDirectoryEvents() throws {
        let old = root.appendingPathComponent("Old")
        let new = root.appendingPathComponent("New")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        folder.updateWithFolderPath(old.path, clear: true, synchronizeFS: true)
        folder.updateWithFolderPath(new.path, clear: true, synchronizeFS: true)
        let ignored = expectation(forNotification: .COFolderCollectionDidSync, object: folder)
        ignored.isInverted = true
        try Data("fixture".utf8).write(to: old.appendingPathComponent("old.nef"))
        wait(for: [ignored], timeout: 0.5)
        XCTAssertTrue(folder.images.isEmpty)
        let refreshed = expectation(forNotification: .COFolderCollectionDidSync, object: folder)
        try Data("fixture".utf8).write(to: new.appendingPathComponent("new.nef"))
        wait(for: [refreshed], timeout: 5)
        XCTAssertEqual(folder.images.map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path },
                       [new.appendingPathComponent("new.nef").resolvingSymlinksInPath().path])
    }

    @MainActor
    func testReopeningSameDatabaseInvalidatesOldObserverEvenWhenURLIsIdentical() throws {
        let database = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        folder.persistDiscoveredImages = true
        folder.startObservingFS()
        let generation = DataCoreManager.shared.databaseGeneration
        try DataCoreManager.shared.openDatabase(at: database)
        XCTAssertNotEqual(DataCoreManager.shared.databaseGeneration, generation)
        let ignored = expectation(forNotification: .COFolderCollectionDidSync, object: folder)
        ignored.isInverted = true
        try write("wrong-document.nef")
        wait(for: [ignored], timeout: 0.6)
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchImageRows().isEmpty)
        XCTAssertTrue(folder.images.isEmpty)
    }

    @MainActor
    func testUnavailableWatchedDirectoryReportsFailureAndKeepsLastSnapshot() throws {
        try write("first.nef")
        try folder.syncWithFSContentsThrowing()
        let first = try XCTUnwrap(folder.images.first)
        folder.startObservingFS()
        let failed = expectation(forNotification: .COFolderCollectionSyncDidFail, object: folder) { notification in
            notification.userInfo?["message"] as? String != nil
        }
        try FileManager.default.removeItem(at: root)
        wait(for: [failed], timeout: 5)
        XCTAssertTrue(folder.images.first === first)
    }

    @MainActor
    func testObserverDoesNotRetainFolderCollection() throws {
        weak var weakFolder = folder
        folder.startObservingFS()
        folder = nil
        XCTAssertNil(weakFolder)
        try write("after-deinit.nef")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    private func write(_ name: String) throws {
        try Data("fixture".utf8).write(to: root.appendingPathComponent(name))
    }
}
