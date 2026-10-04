import Combine
import DataCore
import SwiftUI
import XCTest
@testable import AppCoreShared
@testable import CaptureOneUI

final class SystemFolderOutlineTests: XCTestCase {
    @MainActor
    func testOutlineRestoresExpansionAndNormalCollapseKeepsDescendantState() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("outline-restore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Child"), withIntermediateDirectories: true)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        let persistence = LibraryOutlinePersistence(documentUUID: session.documentUUID, autosaveName: "Library")
        let node = FileSystemNode(path: root.path)
        let row = SystemFolderNodeView(node: node, session: session, selectedPath: .constant(nil),
                                       dropActiveUUID: .constant(nil), onDrop: { _, _, _, _, _ in false })
        let childID = LibraryOutlinePersistence.directoryID(rootPath: root.path,
                                                           path: root.appendingPathComponent("Child").path)
        defer {
            node.suspendMonitoring()
            clearDefaults(session.documentUUID)
            try? FileManager.default.removeItem(at: root)
        }
        persistence.persist(row.persistenceID)
        persistence.persist(childID)
        row.restoreOutlineState()
        XCTAssertTrue(node.isExpanded)
        row.setExpanded(false)
        XCTAssertFalse(persistence.contains(row.persistenceID))
        XCTAssertTrue(persistence.contains(childID))
        row.setExpanded(true)
        XCTAssertTrue(persistence.contains(row.persistenceID))
        let other = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        let otherNode = FileSystemNode(path: root.path)
        defer { otherNode.suspendMonitoring(); clearDefaults(other.documentUUID) }
        let otherRow = SystemFolderNodeView(node: otherNode, session: other, selectedPath: .constant(nil),
                                            dropActiveUUID: .constant(nil), onDrop: { _, _, _, _, _ in false })
        otherRow.restoreOutlineState()
        XCTAssertFalse(otherNode.isExpanded)
    }

    @MainActor
    func testRenameCommandUpdatesCollapsedOutlineEntriesOnlyAfterSuccessfulTransaction() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("outline-rename-\(UUID().uuidString)")
        let capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture.appendingPathComponent("Hidden"), withIntermediateDirectories: true)
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        try session.addUserFavourite(path: capture.path)
        let commands = AppCommandCenter.shared
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        let persistence = LibraryOutlinePersistence(documentUUID: session.documentUUID, autosaveName: "Library")
        let id = LibraryOutlinePersistence.directoryID(rootPath: root.path, path: capture.appendingPathComponent("Hidden").path)
        persistence.persist(id)
        defer {
            commands.session = nil
            commands.browser.dataSource = []
            commands.notice = nil
            clearDefaults(session.documentUUID)
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER fail_rename BEFORE UPDATE OF ZRELATIVEPATH ON ZPATHLOCATION
            BEGIN SELECT RAISE(ABORT, 'injected outline rename failure'); END;
            """)
        XCTAssertThrowsError(try commands.renameFolder(at: capture, to: "Shoot"))
        XCTAssertEqual(persistence.expandedIDs, [id])
        try DataCoreManager.shared.execute(query: "DROP TRIGGER fail_rename;")
        let renamed = try commands.renameFolder(at: capture, to: "Shoot")
        XCTAssertEqual(persistence.expandedIDs, [LibraryOutlinePersistence.directoryID(
            rootPath: root.path, path: renamed.appendingPathComponent("Hidden").path
        )])
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.appendingPathComponent("Hidden").path))
    }

    @MainActor
    func testVisibleCollapsedLeafObservesNewChildrenAndReexpansionKeepsNodeIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("outline-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let node = FileSystemNode(path: root.path)
        defer {
            node.suspendMonitoring()
            try? FileManager.default.removeItem(at: root)
        }
        let initial = observe(node, description: "Visible empty folder indexed") { $0.isEmpty }
        node.observeChildren()
        wait(for: [initial.0], timeout: 5)
        initial.1.cancel()
        XCTAssertFalse(node.isExpandable)
        let added = observe(node, description: "Leaf becomes expandable") { $0.map(\.name) == ["First"] }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("First"), withIntermediateDirectories: false)
        wait(for: [added.0], timeout: 5)
        added.1.cancel()
        XCTAssertTrue(node.isExpandable)
        XCTAssertFalse(node.isExpanded)
        let child = try XCTUnwrap(node.children?.first)
        node.isExpanded = true
        node.isExpanded = false
        let changed = observe(node, description: "Collapsed row stays observed") { $0.map(\.name) == ["First", "Second"] }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Second"), withIntermediateDirectories: false)
        wait(for: [changed.0], timeout: 5)
        changed.1.cancel()
        XCTAssertTrue(node.children?.contains { $0 === child } == true)
        node.suspendMonitoring()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Third"), withIntermediateDirectories: false)
        let resumed = observe(node, description: "Reopened row refreshes its cache") { $0.count == 3 }
        node.isExpanded = true
        wait(for: [resumed.0], timeout: 5)
        resumed.1.cancel()
        XCTAssertTrue(node.children?.contains { $0 === child } == true)
    }

    private func clearDefaults(_ documentUUID: String) {
        let key = "ExpandedItems_\(documentUUID)_Library"
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: key + "_version")
    }

    @MainActor
    private func observe(_ node: FileSystemNode, description: String,
                         predicate: @escaping ([FileSystemNode]) -> Bool) -> (XCTestExpectation, AnyCancellable) {
        let ready = expectation(description: description)
        var fulfilled = false
        let subscription = node.$children.sink { children in
            if let children, !fulfilled, predicate(children) {
                fulfilled = true
                ready.fulfill()
            }
        }
        return (ready, subscription)
    }
}
