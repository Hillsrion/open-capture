import XCTest
@testable import AppCoreShared

/// Pins the measured PODirectoryTree / PODirectoryNode / PODirectoryInfo
/// laws (AppCoreShared 0x132bc..0x13608, 0x242b94..0x243b90 and
/// 0x1ec838..0x1ece34): the root node at "/", the path walk that drops the
/// first component and accumulates from the root's path, the identity-based
/// child removal, the emplace/graft family, the case-(in)sensitive lookup
/// through the NSString(PathProperties) helpers, and the directory info's
/// factory/copy/equality laws.
final class PODirectoryTreeTests: XCTestCase {
    // MARK: - Root node (0x132bc / 0x242b94)

    func testInitSeedsTheRootNodeAtTheRootPath() {
        let tree = PODirectoryTree()
        XCTAssertEqual(tree.rootNode.path, "/")
        XCTAssertNil(tree.rootNode.parent)
        XCTAssertNotNil(tree.rootNode.directoryInfo)
        XCTAssertEqual(tree.rootNode.directoryInfo?.name, "/")
        XCTAssertEqual(tree.rootNode.directoryInfo?.path, "/")
        XCTAssertFalse(tree.rootNode.directoryInfo?.isSymlink ?? true)
        XCTAssertTrue(tree.rootNode.directoryInfo?.isReadable ?? false)
        XCTAssertTrue(tree.rootNode.directoryInfo?.isWritable ?? false)
        XCTAssertTrue(tree.rootNode.directoryInfo?.isExecutable ?? false)
        XCTAssertTrue(tree.rootNode.directoryInfo?.isUserVisible ?? false)
        XCTAssertFalse(tree.rootNode.directoryInfo?.childrenHaveBeenSynced ?? true)
        XCTAssertNil(tree.rootNode.directoryInfo?.icon)
    }

    // MARK: - The path walk (0x13328 / 0x13554 / 0x13560)

    func testGetOrMakeCreatesTheWholeChainFromTheRoot() {
        let tree = PODirectoryTree()
        let node = tree.getOrMakeDirectoryNode(forDirectoryPath: "/Users/foo/bar", caseSensitive: true)
        XCTAssertEqual(node?.path, "/Users/foo/bar")
        XCTAssertEqual(node?.parent?.path, "/Users/foo")
        XCTAssertEqual(node?.parent?.parent?.path, "/Users")
        XCTAssertEqual(node?.parent?.parent?.parent, tree.rootNode)
        XCTAssertEqual(
            tree.rootNode.pathHierarchy,
            ["/", "/Users", "/Users/foo", "/Users/foo/bar"],
            "the chain is created in walk order")
    }

    func testTheFirstPathComponentIsAlwaysDropped() {
        let tree = PODirectoryTree()
        // The walk drops the FIRST component of a relative path too - the
        // measured enumerator discards nextObject before the loop.
        let node = tree.getOrMakeDirectoryNode(forDirectoryPath: "Users/foo", caseSensitive: true)
        XCTAssertEqual(node?.path, "/foo", "the Users component never becomes a node")
        XCTAssertEqual(tree.rootNode.pathHierarchy, ["/", "/foo"])
    }

    func testGetRefusesToCreateAndFindAcceptsAnExistingChain() {
        let tree = PODirectoryTree()
        XCTAssertNil(tree.getDirectoryNode(forDirectoryPath: "/Users/foo", caseSensitive: true))
        XCTAssertTrue(tree.rootNode.children.isEmpty, "the plain lookup creates nothing")

        let created = tree.getOrMakeDirectoryNode(forDirectoryPath: "/Users/foo", caseSensitive: true)
        let found = tree.getDirectoryNode(forDirectoryPath: "/Users/foo", caseSensitive: true)
        XCTAssertTrue(found === created)
        XCTAssertEqual(found?.parent?.path, "/Users",
                       "the chain walks root -> /Users -> /Users/foo")
    }

    func testNilAndEmptyPathsReturnTheRootNode() {
        let tree = PODirectoryTree()
        XCTAssertTrue(tree.getOrMakeDirectoryNode(forDirectoryPath: nil, caseSensitive: true)
            === tree.rootNode)
        XCTAssertTrue(tree.getDirectoryNode(forDirectoryPath: "", caseSensitive: true)
            === tree.rootNode)
        XCTAssertTrue(tree.getOrMakeDirectoryNode(forDirectoryPath: "/", caseSensitive: true)
            === tree.rootNode)
    }

    func testCaseInsensitiveLookupMatchesTheSensitiveChain() {
        let tree = PODirectoryTree()
        _ = tree.getOrMakeDirectoryNode(forDirectoryPath: "/Users/foo", caseSensitive: true)

        let found = tree.getDirectoryNode(forDirectoryPath: "/users/FOO", caseSensitive: false)
        XCTAssertEqual(found?.path, "/Users/foo", "the walk matches case-insensitively")

        XCTAssertNil(tree.getDirectoryNode(forDirectoryPath: "/users/FOO", caseSensitive: true),
                     "the sensitive walk finds nothing under a different case")
    }

    // MARK: - findNodeForPath (0x2433e0)

    func testFindNodeForPathLaws() {
        let root = PODirectoryNode(path: "/", parent: nil, directoryInfo: nil)
        let users = root.emplaceChild("/Users", directoryInfo: nil)
        let foo = users.emplaceChild("/Users/foo", directoryInfo: nil)

        XCTAssertNil(root.findNodeForPath(nil, caseSensitive: true), "a nil search path finds nothing")
        let pathless = PODirectoryNode(path: nil, parent: nil, directoryInfo: nil)
        XCTAssertNil(pathless.findNodeForPath("/Users", caseSensitive: true),
                     "a node with a nil path prunes the search")
        XCTAssertTrue(root.findNodeForPath("/", caseSensitive: true) === root)
        XCTAssertTrue(root.findNodeForPath("/Users", caseSensitive: true) === users)
        XCTAssertTrue(root.findNodeForPath("/Users/foo", caseSensitive: true) === foo)
        XCTAssertNil(root.findNodeForPath("/Users/bar", caseSensitive: true),
                     "an unlisted sibling finds nothing")
        XCTAssertNil(root.findNodeForPath("/etc", caseSensitive: true),
                     "a search path outside the node finds nothing")
    }

    func testFindNodeForPathInsensitiveUsesThePathHelpers() {
        let root = PODirectoryNode(path: "/", parent: nil, directoryInfo: nil)
        let users = root.emplaceChild("/Users", directoryInfo: nil)

        XCTAssertNil(root.findNodeForPath("/users", caseSensitive: true),
                     "the sensitive branch is case-strict")
        XCTAssertTrue(root.findNodeForPath("/users", caseSensitive: false) === users)
        XCTAssertTrue(root.findNodeForPath("/USERS", caseSensitive: false) === users)
        XCTAssertNil(root.findNodeForPath("/usr", caseSensitive: false),
                     "a prefix alone is not a match")
    }

    // MARK: - Children (0x242e94 / 0x242f98 / 0x1356c)

    func testAddChildAppendsWithoutTouchingTheParentPointer() {
        let parent = PODirectoryNode(path: "/", parent: nil, directoryInfo: nil)
        let child = PODirectoryNode(path: "/a", parent: nil, directoryInfo: nil)
        parent.addChild(child)
        XCTAssertEqual(parent.children.count, 1)
        XCTAssertTrue(parent.children.first === child)
        XCTAssertNil(child.parent, "addChild: does not rewire the child's parent")
    }

    func testRemoveChildFiltersByIdentity() {
        let parent = PODirectoryNode(path: "/", parent: nil, directoryInfo: nil)
        let first = PODirectoryNode(path: "/a", parent: nil, directoryInfo: nil)
        let twin = PODirectoryNode(path: "/a", parent: nil, directoryInfo: nil)
        parent.addChild(first)
        parent.addChild(twin)

        parent.removeChild(first)
        XCTAssertEqual(parent.children.count, 1, "an equal-path twin survives")
        XCTAssertTrue(parent.children.first === twin)
    }

    func testTheTreeRemovesANodeFromItsParent() {
        let tree = PODirectoryTree()
        let node = tree.getOrMakeDirectoryNode(forDirectoryPath: "/Users/foo", caseSensitive: true)
        let parent = node?.parent
        XCTAssertEqual(parent?.children.count, 1)

        tree.removeNode(node!, fromParent: parent!)
        XCTAssertTrue(parent?.children.isEmpty ?? false)
        XCTAssertNil(tree.getDirectoryNode(forDirectoryPath: "/Users/foo", caseSensitive: true))
    }

    // MARK: - Emplace family (0x242d70 / 0x2438c0 / 0x243b30)

    func testEmplaceChildBuildsAndAppendsWithSelfAsParent() {
        let parent = PODirectoryNode(path: "/Users", parent: nil, directoryInfo: nil)
        let info = PODirectoryInfo.directoryInfo(name: "foo", path: "/Users/foo", icon: nil)
        let node = parent.emplaceChild("/Users/foo", directoryInfo: info)
        XCTAssertEqual(node.path, "/Users/foo")
        XCTAssertTrue(node.parent === parent)
        XCTAssertTrue(node.directoryInfo === info)
        XCTAssertTrue(parent.children.first === node)
    }

    func testEmplaceNodeGraftsACopyAndMovesTheChildrenRecalculated() {
        let source = PODirectoryNode(path: "/old", parent: nil, directoryInfo: nil)
        _ = source.emplaceChild("/old/x", directoryInfo: nil)
        _ = source.children[0].emplaceChild("/old/x/y", directoryInfo: nil)

        let destination = PODirectoryNode(path: "/new", parent: nil, directoryInfo: nil)
        let copy = destination.emplaceNode(source)

        XCTAssertEqual(copy.path, "/new/old",
                       "the copy's path is the destination plus the last component")
        XCTAssertTrue(copy.parent === destination)
        XCTAssertNil(copy.directoryInfo, "the graft carries no directory info")
        XCTAssertTrue(destination.children.first === copy)
        XCTAssertEqual(copy.pathHierarchy, ["/new/old", "/new/old/x", "/new/old/x/y"],
                       "the children move with recalculated paths")
        XCTAssertEqual(source.pathHierarchy, ["/old", "/old/x", "/old/x/y"],
                       "the source keeps its own subtree")
    }

    func testEmplaceNodeWithoutRecalculationKeepsTheChildPaths() {
        let source = PODirectoryNode(path: "/old", parent: nil, directoryInfo: nil)
        _ = source.emplaceChild("/old/x", directoryInfo: nil)

        let destination = PODirectoryNode(path: "/new", parent: nil, directoryInfo: nil)
        let copy = destination.emplaceNode(source, recalculateChildPaths: false)

        XCTAssertEqual(copy.children.count, 1)
        XCTAssertEqual(copy.children[0].path, "/old/x",
                       "the non-recalculating graft keeps the original child path")
    }

    func testEmplaceNodeSkipsAChildIdenticalToTheDestination() {
        let destination = PODirectoryNode(path: "/new", parent: nil, directoryInfo: nil)
        let source = PODirectoryNode(path: "/g", parent: nil, directoryInfo: nil)
        source.addChild(destination)

        let copy = destination.emplaceNode(source)
        XCTAssertEqual(copy.path, "/new/g")
        XCTAssertTrue(copy.children.isEmpty, "the self-reference does not recurse")
    }

    // MARK: - Reset (0x243120)

    func testResetNodeEmptiesTheChildrenAndClearsTheSyncFlag() {
        let info = PODirectoryInfo.directoryInfo(name: "a", path: "/a", icon: nil)
        let node = PODirectoryNode(path: "/a", parent: nil, directoryInfo: info)
        info.childrenHaveBeenSynced = true
        node.emplaceChild("/a/b", directoryInfo: nil)

        node.resetNode()
        XCTAssertTrue(node.children.isEmpty)
        XCTAssertFalse(info.childrenHaveBeenSynced)

        // A nil info is tolerated.
        let bare = PODirectoryNode(path: "/b", parent: nil, directoryInfo: nil)
        bare.resetNode()
        XCTAssertTrue(bare.children.isEmpty)
    }

    // MARK: - Descriptions (0x243168 / 0x243220 / 0x2435fc)

    func testDescriptionCarriesTheMarkerAndThePath() {
        let withInfo = PODirectoryNode(
            path: "/Users/foo",
            parent: nil,
            directoryInfo: PODirectoryInfo.directoryInfo(name: "foo", path: "/Users/foo", icon: nil))
        XCTAssertTrue(withInfo.description.hasPrefix("+ 0x"))
        XCTAssertTrue(withInfo.description.hasSuffix(" /Users/foo"))

        let bare = PODirectoryNode(path: "/Users/bar", parent: nil, directoryInfo: nil)
        XCTAssertTrue(bare.description.hasPrefix("- 0x"))
        XCTAssertTrue(bare.description.hasSuffix(" /Users/bar"))
    }

    func testDescriptionVerboseJoinsSelfAndChildrenByNewlines() {
        let root = PODirectoryNode(path: "/", parent: nil, directoryInfo: nil)
        let child = root.emplaceChild("/Users", directoryInfo: nil)
        _ = child.emplaceChild("/Users/foo", directoryInfo: nil)

        let lines = root.descriptionVerbose.split(separator: "\n")
        XCTAssertEqual(lines.count, 3, "self plus every descendant, in order")
        XCTAssertTrue(lines[0].hasSuffix(" /"))
        XCTAssertTrue(lines[1].hasSuffix(" /Users"))
        XCTAssertTrue(lines[2].hasSuffix(" /Users/foo"))
    }

    func testPathHierarchyListsPreOrder() {
        let root = PODirectoryNode(path: "/", parent: nil, directoryInfo: nil)
        let a = root.emplaceChild("/a", directoryInfo: nil)
        _ = a.emplaceChild("/a/x", directoryInfo: nil)
        _ = root.emplaceChild("/b", directoryInfo: nil)

        XCTAssertEqual(root.pathHierarchy, ["/", "/a", "/a/x", "/b"])
    }

    // MARK: - The NSString(PathProperties) helpers (0x1a7cc4 / 0x1a7ce0)

    func testHasPathPrefixLaws() {
        XCTAssertTrue("/Users/foo".hasPathPrefix(""), "an empty prefix always matches")
        XCTAssertTrue("/Users/foo".hasPathPrefix("/users"), "the compare is case-insensitive")
        XCTAssertTrue("/USERS/foo".hasPathPrefix("/Users"))
        XCTAssertFalse("/Users".hasPathPrefix("/Users/foo"), "a shorter receiver never matches")
        XCTAssertFalse("/Users/foo".hasPathPrefix("/Users/bar"))
        XCTAssertFalse("/Users/foo".hasPathPrefix("foo/"), "the compare is anchored at the start")
    }

    func testIsEqualToPathComponentIsCaseInsensitive() {
        XCTAssertTrue("/Users/foo".isEqualToPathComponent("/USERS/FOO"))
        XCTAssertFalse("/Users/foo".isEqualToPathComponent("/Users/foo/"))
        XCTAssertFalse("/Users/foo".isEqualToPathComponent("/Users"))
    }

    // MARK: - PODirectoryInfo (0x1ec838..0x1ece34)

    func testThePlainFactorySeedsTheDefaultFlags() {
        let icon = NSObject()
        let info = PODirectoryInfo.directoryInfo(name: "foo", path: "/foo", icon: icon)
        XCTAssertEqual(info.name, "foo")
        XCTAssertEqual(info.path, "/foo")
        XCTAssertTrue(info.icon === icon)
        XCTAssertFalse(info.isSymlink)
        XCTAssertTrue(info.isReadable)
        XCTAssertTrue(info.isWritable)
        XCTAssertTrue(info.isExecutable)
        XCTAssertTrue(info.isUserVisible)
        XCTAssertFalse(info.childrenHaveBeenSynced)
    }

    func testTheAttributesFactoryReadsTheCustomKeys() {
        let attributes: [String: Any] = [
            FileAttributeKey.type.rawValue: FileAttributeType.typeSymbolicLink.rawValue,
            "isReadable": true,
            "isWritable": false,
            "isExecutable": true,
            "isUserVisible": true,
        ]
        let info = PODirectoryInfo.directoryInfo(
            name: "foo", path: "/foo", attributes: attributes, icon: nil)
        XCTAssertTrue(info.isSymlink, "the symbolic-link type is compared as a string")
        XCTAssertTrue(info.isReadable)
        XCTAssertFalse(info.isWritable)
        XCTAssertTrue(info.isExecutable)
        XCTAssertTrue(info.isUserVisible)

        let partial = PODirectoryInfo.directoryInfo(
            name: "foo", path: "/foo", attributes: ["isReadable": true], icon: nil)
        XCTAssertFalse(partial.isSymlink, "a missing type key is not a symlink")
        XCTAssertFalse(partial.isWritable, "missing keys read as false")

        let regular = PODirectoryInfo.directoryInfo(
            name: "foo", path: "/foo",
            attributes: [FileAttributeKey.type.rawValue: FileAttributeType.typeRegular.rawValue],
            icon: nil)
        XCTAssertFalse(regular.isSymlink)
    }

    func testCopyCopiesEveryField() {
        let info = PODirectoryInfo.directoryInfo(name: "foo", path: "/foo", icon: nil)
        info.isSymlink = true
        info.isWritable = false
        info.childrenHaveBeenSynced = true
        info.icon = NSObject()

        let copy = info.copy() as? PODirectoryInfo
        XCTAssertNotNil(copy)
        XCTAssertEqual(copy?.name, "foo")
        XCTAssertEqual(copy?.path, "/foo")
        XCTAssertTrue(copy?.isSymlink ?? false)
        XCTAssertFalse(copy?.isWritable ?? true)
        XCTAssertTrue(copy?.isReadable ?? false)
        XCTAssertTrue(copy?.isExecutable ?? false)
        XCTAssertTrue(copy?.isUserVisible ?? false)
        XCTAssertTrue(copy?.childrenHaveBeenSynced ?? false)
        XCTAssertTrue(copy?.icon === info.icon)
    }

    func testIsEqualComparesTheFlagsAndThePathButNotTheName() {
        let info = PODirectoryInfo.directoryInfo(name: "foo", path: "/foo", icon: nil)
        let twin = PODirectoryInfo.directoryInfo(name: "bar", path: "/foo", icon: NSObject())
        XCTAssertTrue(info.isEqual(twin), "the name and the icon are not compared")

        let otherPath = PODirectoryInfo.directoryInfo(name: "foo", path: "/bar", icon: nil)
        XCTAssertFalse(info.isEqual(otherPath))

        let otherFlag = PODirectoryInfo.directoryInfo(name: "foo", path: "/foo", icon: nil)
        otherFlag.isWritable = false
        XCTAssertFalse(info.isEqual(otherFlag))

        otherFlag.isWritable = true
        otherFlag.childrenHaveBeenSynced = true
        XCTAssertFalse(info.isEqual(otherFlag))

        XCTAssertFalse(info.isEqual("not an info"), "a foreign class is never equal")
    }

    func testIsEqualWithNilPathsIsNeverEqual() {
        let info = PODirectoryInfo.directoryInfo(name: "foo", path: nil, icon: nil)
        let twin = PODirectoryInfo.directoryInfo(name: "foo", path: nil, icon: nil)
        XCTAssertFalse(info.isEqual(twin),
                       "isEqualToString: on a nil path reports no match - the measured law")
    }
}
