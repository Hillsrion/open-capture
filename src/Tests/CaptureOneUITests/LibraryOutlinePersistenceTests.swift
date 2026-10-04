import Foundation
import DataCore
import XCTest
@testable import CaptureOneUI

final class LibraryOutlinePersistenceTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private let key = "ExpandedItems_document_Library"

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "LibraryOutlinePersistenceTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        try super.tearDownWithError()
    }

    private func manager(document: String = "document", autosave: String = "Library") -> LibraryOutlinePersistence {
        LibraryOutlinePersistence(documentUUID: document, autosaveName: autosave, defaults: defaults)
    }

    private func seed(_ ids: [String], version: Int = 2) {
        defaults.set(ids, forKey: key)
        defaults.set(version, forKey: key + "_version")
    }

    func testNativeAutosaveAndKeys() {
        XCTAssertEqual(LibraryOutlinePersistence.nativeAutosaveName, "Library")
        let persistence = manager()
        XCTAssertEqual(persistence.expandedIDs, [])
        XCTAssertEqual(defaults.stringArray(forKey: key), [])
        XCTAssertEqual(defaults.integer(forKey: key + "_version"), 2)
        persistence.persist("FavoriteItem:/Capture")
        XCTAssertEqual(defaults.stringArray(forKey: key), ["FavoriteItem:/Capture"])
    }

    func testNativeDirectoryIDsRepeatTheTopmostDirectoryAndAreScopedToTheirRoot() {
        XCTAssertEqual(LibraryOutlinePersistence.directoryID(rootPath: "/", path: "/"),
                       "LibraryDirectoryItem:/||||||LibraryDirectoryItem:/")
        XCTAssertEqual(LibraryOutlinePersistence.directoryID(rootPath: "/", path: "/Photos/Capture"),
                       "LibraryDirectoryItem:/||||||LibraryDirectoryItem:/Photos/Capture")
        XCTAssertNotEqual(LibraryOutlinePersistence.directoryID(rootPath: "/", path: "/Photos/Capture"),
                          LibraryOutlinePersistence.directoryID(rootPath: "/Photos", path: "/Photos/Capture"))
    }

    func testRelocatesHiddenDirectoryDescendantsAndRepeatedRootsWithoutTouchingSiblingOrOtherKinds() {
        let persistence = manager()
        let paths = [
            LibraryOutlinePersistence.directoryID(rootPath: "/", path: "/Photos/Capture/Hidden"),
            LibraryOutlinePersistence.directoryID(rootPath: "/Photos/Capture", path: "/Photos/Capture"),
            LibraryOutlinePersistence.directoryID(rootPath: "/Photos/Capture", path: "/Photos/Capture/Hidden"),
            LibraryOutlinePersistence.directoryID(rootPath: "/", path: "/Photos/Capture-sibling"),
            "FavoritesGroup:Session Favorites||||||FavoriteItem:/Photos/Capture",
            "FolderCatalogItem:/Photos/Capture", "unknown"
        ]
        paths.forEach(persistence.persist)
        persistence.relocateDirectories(FolderPathRelocation(source: URL(fileURLWithPath: "/Photos/Capture"),
                                                             destination: URL(fileURLWithPath: "/Photos/Shoot")))
        XCTAssertEqual(persistence.expandedIDs, [
            LibraryOutlinePersistence.directoryID(rootPath: "/", path: "/Photos/Shoot/Hidden"),
            LibraryOutlinePersistence.directoryID(rootPath: "/Photos/Shoot", path: "/Photos/Shoot"),
            LibraryOutlinePersistence.directoryID(rootPath: "/Photos/Shoot", path: "/Photos/Shoot/Hidden")
        ] + paths.dropFirst(3))
    }

    func testPersistsAcrossInstancesWithoutCachingAndKeepsInsertionOrder() {
        let first = manager()
        let second = manager()
        first.persist("one")
        second.persist("two")
        first.persist("one")
        XCTAssertEqual(manager().expandedIDs, ["one", "two"])
        second.unpersist("one")
        XCTAssertEqual(first.expandedIDs, ["two"])
    }

    func testDocumentsAndAutosavesAreIsolated() {
        let library = manager()
        let otherDocument = manager(document: "other-document")
        let otherAutosave = manager(autosave: "Other")
        library.persist("library")
        otherDocument.persist("other-document")
        otherAutosave.persist("other-autosave")
        library.unpersist("library", descendants: true)
        XCTAssertEqual(otherDocument.expandedIDs, ["other-document"])
        XCTAssertEqual(otherAutosave.expandedIDs, ["other-autosave"])
        XCTAssertEqual(defaults.integer(forKey: "ExpandedItems_other-document_Library_version"), 2)
        XCTAssertEqual(defaults.integer(forKey: "ExpandedItems_document_Other_version"), 2)
    }

    func testCurrentVersionKeepsExistingIDsIncludingDuplicates() {
        seed(["one", "one", "two"])
        XCTAssertEqual(manager().expandedIDs, ["one", "one", "two"])
    }

    func testMissingAndIncompatibleVersionsClearOnlyTheirScope() {
        let other = manager(document: "other-document")
        other.persist("keep")
        for version in [nil, 0, 1, 3, -1] as [Int?] {
            defaults.set(["legacy"], forKey: key)
            if let version {
                defaults.set(version, forKey: key + "_version")
            } else {
                defaults.removeObject(forKey: key + "_version")
            }
            XCTAssertEqual(manager().expandedIDs, [])
            XCTAssertEqual(defaults.integer(forKey: key + "_version"), 2)
            XCTAssertEqual(other.expandedIDs, ["keep"])
        }
    }

    func testMissingListAtCurrentVersionReadsEmptyAndCanPersist() {
        defaults.set(2, forKey: key + "_version")
        let persistence = manager()
        XCTAssertEqual(persistence.expandedIDs, [])
        persistence.persist("new")
        XCTAssertEqual(persistence.expandedIDs, ["new"])
    }

    func testContainsAndPersistUseExactCaseSensitiveIDsWithoutNormalizingPaths() {
        let persistence = manager()
        persistence.persist("FavoriteItem:/Capture")
        XCTAssertTrue(persistence.contains("FavoriteItem:/Capture"))
        XCTAssertFalse(persistence.contains("FavoriteItem:/capture"))
        XCTAssertFalse(persistence.contains("FavoriteItem:/Capture/"))
        XCTAssertFalse(persistence.contains("FavoriteItem:/Other/../Capture"))
        persistence.persist("FavoriteItem:/capture")
        XCTAssertEqual(persistence.expandedIDs.count, 2)
    }

    func testUnpersistWithoutDescendantsRemovesOnlyFirstExactMatch() {
        seed(["group", "group", "group||||||child", "group-other"])
        let persistence = manager()
        persistence.unpersist("group")
        XCTAssertEqual(persistence.expandedIDs, ["group", "group||||||child", "group-other"])
        persistence.unpersist("missing")
        XCTAssertEqual(persistence.expandedIDs, ["group", "group||||||child", "group-other"])
    }

    func testHierarchyDescendantsRespectSeparatorAndScopeBoundaries() {
        let root = "FavoritesGroup:Session Favorites||||||FavoriteItem:/Capture"
        let child = root + "||||||child"
        let untouched = [root + " 2||||||child", root + "/child", "other||||||" + root, root.lowercased() + "||||||child"]
        seed([root, child, child + "||||||grandchild"] + untouched)
        let persistence = manager()
        persistence.unpersist(root, descendants: true)
        XCTAssertEqual(persistence.expandedIDs, untouched)
    }

    func testDirectoryDescendantsUseSlashEvenWhenTheIDContainsHierarchySeparator() {
        let root = "LibraryDirectoryItem:/Capture||||||LibraryDirectoryItem:/Capture/Sub"
        let untouched = [root + " 2", root + "||||||child", "LibraryDirectoryItem:/Other/Sub"]
        seed([root, root + "/child", root + "/child/grandchild"] + untouched)
        let persistence = manager()
        persistence.unpersist(root, descendants: true)
        XCTAssertEqual(persistence.expandedIDs, untouched)
    }

    func testUnpersistDescendantsWorksWhenParentIsNotExpanded() {
        seed(["group||||||child", "group2||||||child"])
        let persistence = manager()
        persistence.unpersist("group", descendants: true)
        XCTAssertEqual(persistence.expandedIDs, ["group2||||||child"])
    }

    func testRenameHierarchyRemapsOnlyExactItemAndItsDescendantsInPlace() {
        seed(["before", "group", "group||||||child", "group||||||child||||||grandchild", "group2", "group/child"])
        let persistence = manager()
        persistence.replaceID("group", with: "renamed")
        XCTAssertEqual(persistence.expandedIDs, ["before", "renamed", "renamed||||||child", "renamed||||||child||||||grandchild", "group2", "group/child"])
    }

    func testRenameDirectoryRespectsPathComponentBoundary() {
        let source = "LibraryDirectoryItem:/Root||||||LibraryDirectoryItem:/Root/Sub"
        let destination = "LibraryDirectoryItem:/Root||||||LibraryDirectoryItem:/Root/New"
        seed([source, source + "/child", source + "marine", source + "||||||child"])
        let persistence = manager()
        persistence.replaceID(source, with: destination)
        XCTAssertEqual(persistence.expandedIDs, [destination, destination + "/child", source + "marine", source + "||||||child"])
    }

    func testRenameCollapsedParentStillRemapsChildrenAndPreservesCollisions() {
        seed(["group||||||child", "renamed||||||child"])
        let persistence = manager()
        persistence.replaceID("group", with: "renamed")
        XCTAssertEqual(persistence.expandedIDs, ["renamed||||||child", "renamed||||||child"])
        persistence.replaceID("missing", with: "unused")
        XCTAssertEqual(persistence.expandedIDs.count, 2)
    }

    func testRenameExactDuplicateOnlyChangesFirstMatchAndSelfRenameIsStable() {
        seed(["source", "source", "destination"])
        let persistence = manager()
        persistence.replaceID("source", with: "destination")
        XCTAssertEqual(persistence.expandedIDs, ["destination", "source", "destination"])
        persistence.replaceID("destination", with: "destination")
        XCTAssertEqual(persistence.expandedIDs, ["destination", "source", "destination"])
    }

    func testCatalogRenameRewritesRepeatedAncestorOnlyInMatchingDescendants() {
        let source = "group||||||FolderCatalogItem:/Root"
        let destination = "group||||||FolderCatalogItem:/New"
        let child = source + "||||||FolderCatalogItem:/Root/Sub"
        let unrelated = "other||||||FolderCatalogItem:/Root/Sub"
        seed([source, child, source + "2||||||child", unrelated])
        let persistence = manager()
        persistence.replaceID(source, with: destination)
        XCTAssertEqual(persistence.expandedIDs, [destination, destination + "||||||FolderCatalogItem:/New/Sub", source + "2||||||child", unrelated])
    }

    func testRenameUsesNSStringUTF16RangesForNonASCIIIDs() {
        let source = "group:\u{1F4F7}||||||FolderCatalogItem:/\u{00E9}t\u{00E9}"
        let destination = "group:\u{1F4F7}||||||FolderCatalogItem:/New"
        seed([source + "||||||FolderCatalogItem:/\u{00E9}t\u{00E9}/child"])
        let persistence = manager()
        persistence.replaceID(source, with: destination)
        XCTAssertEqual(persistence.expandedIDs, [destination + "||||||FolderCatalogItem:/New/child"])
    }
}
