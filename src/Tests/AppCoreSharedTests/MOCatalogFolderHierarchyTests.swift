import XCTest
@testable import AppCoreShared

/// Pins the measured MOCatalog folder-hierarchy family (AppCoreShared
/// 0x1ecff4..0x1ee2f4, 0x1eea1c..0x1eec80, 0x11cdd0..0x11e19c,
/// 0x246c0/0x246c8): the BaseObject transient flag, the folder collection's
/// directory-node links and visibleParent, and the catalog's
/// find-or-create/graft/insert/load laws over the PODirectoryTree.
final class MOCatalogFolderHierarchyTests: XCTestCase {
    private var context: ObjectContext!
    private var catalog: MOCatalog!

    override func setUpWithError() throws {
        context = ObjectContext()
        catalog = MOCatalog(documentUUID: UUID().uuidString, context: context)
    }

    private func makeImage(_ path: String) -> ImageBase {
        let image = ImageBase(imageUUID: UUID().uuidString, path: path, context: context)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: context)
        image.variants = [variant]
        return image
    }

    // MARK: - BaseObject transient law (0x246c0 / 0x246c8)

    func testTheTransientFlagAndMakePersistable() {
        let collection = catalog.addFolderAtPath("/tmp", transient: true)
        XCTAssertTrue(collection.isTransient, "the transient creation sets the 0x40 bit")

        collection.makePersistable()
        XCTAssertFalse(collection.isTransient, "makePersistable clears the 0x40 bit")
        collection.makePersistable()
        XCTAssertFalse(collection.isTransient, "a second call is a no-op")
    }

    func testNonTransientCreationIsImmediatelyPersistable() {
        let collection = catalog.addFolderAtPath("/tmp", transient: false)
        XCTAssertFalse(collection.isTransient)
    }

    // MARK: - addFolderAtPath: (0x1ed17c)

    func testAddFolderAtPathCreatesThenFinds() {
        let created = catalog.addFolderAtPath("/Users/foo", transient: false)
        XCTAssertEqual(created.name, "foo", "the name is the last path component")
        XCTAssertEqual(created.folderPath, "/Users/foo")
        XCTAssertEqual(created.absolutePath, "/Users/foo")
        XCTAssertTrue(created.parent === catalog.rootCollection)

        let found = catalog.addFolderAtPath("/Users/foo", transient: true)
        XCTAssertTrue(found === created, "an existing folder collection is reused")
        XCTAssertEqual(catalog.folderCollections.count, 2, "root plus the one folder")
    }

    // MARK: - addImagesToFolder: (0x1ecff4)

    func testAddImagesToFolderReadsThePathCache() {
        let folder = catalog.addFolderAtPath("/Users/foo", transient: false)
        let image = makeImage("/Users/foo/a.raw")
        catalog.imagesForPath["/Users/foo"] = [image]

        catalog.addImagesToFolder(folder)
        XCTAssertTrue(folder.memberImageUUIDs.contains(image.imageUUID))
        XCTAssertTrue(folder.memberVariantUUIDs.contains(image.variants[0].variantUUID))
    }

    // MARK: - findNode:inCollection: (0x1edaa8)

    func testFindNodeMatchesDirectChildrenCaseInsensitively() {
        let users = catalog.addFolderAtPath("/Users", transient: false)
        let tree = PODirectoryTree()
        let node = tree.getOrMakeDirectoryNode(forDirectoryPath: "/users", caseSensitive: true)

        XCTAssertNil(catalog.findNode(node!, inCollection: catalog.rootCollection),
                     "an unlinked child is not found")
        XCTAssertNil(catalog.findNode(node!, inCollection: users),
                     "the collection itself is not its own child")
        users.parent = catalog.rootCollection
        catalog.rootCollection.children.append(users)
        let direct = catalog.findNode(node!, inCollection: catalog.rootCollection)
        XCTAssertTrue(direct === users, "the child with a case-insensitive path wins")
    }

    // MARK: - createCollectionForNode (0x1edc20)

    func testCreateCollectionForNodeLinksTheDirectoryTree() {
        let tree = PODirectoryTree()
        let node = tree.getOrMakeDirectoryNode(forDirectoryPath: "/Users", caseSensitive: true)!
        let rootDirectoryNode = tree.rootNode
        catalog.rootCollection.collectionDirectoryNode = rootDirectoryNode

        let created = catalog.createCollectionForNode(
            node, inCollection: catalog.rootCollection, transient: true)
        XCTAssertEqual(created.folderPath, "/Users")
        XCTAssertTrue(created.parent === catalog.rootCollection)
        XCTAssertTrue(created.isTransient, "the graft creates transient collections")
        XCTAssertTrue(created.childrenLoaded)
        XCTAssertEqual(created.collectionDirectoryNode?.path, "/Users")
        XCTAssertNotNil(
            rootDirectoryNode.children.first { $0.path == "/Users" },
            "the node is emplaced in the parent's directory tree")
    }

    // MARK: - insertNode (0x1edd10)

    func testInsertNodePersistsATransientLeaf() {
        let tree = PODirectoryTree()
        let leaf = tree.getOrMakeDirectoryNode(forDirectoryPath: "/Users/foo", caseSensitive: true)!
        catalog.rootCollection.collectionDirectoryNode = tree.rootNode

        XCTAssertTrue(catalog.insertNode(leaf, into: catalog.rootCollection, transientOnly: false))
        let folder = catalog.folderCollections.first { $0.folderPath == "/Users/foo" }
        XCTAssertNotNil(folder)
        XCTAssertFalse(folder!.isTransient, "a leaf graft outside transient-only persists")
        XCTAssertTrue(folder!.addedByUser, "the persisted leaf is marked addedByUser")
        XCTAssertTrue(folder!.parent === catalog.rootCollection)
    }

    func testInsertNodeTransientOnlyKeepsTheLeafTransient() {
        let tree = PODirectoryTree()
        let leaf = tree.getOrMakeDirectoryNode(forDirectoryPath: "/Users/foo", caseSensitive: true)!
        catalog.rootCollection.collectionDirectoryNode = tree.rootNode

        XCTAssertTrue(catalog.insertNode(leaf, into: catalog.rootCollection, transientOnly: true))
        let folder = catalog.folderCollections.first { $0.folderPath == "/Users/foo" }
        XCTAssertNotNil(folder)
        XCTAssertTrue(folder!.isTransient, "the transient-only graft leaves the flag set")
        XCTAssertFalse(folder!.addedByUser)
    }

    func testInsertNodeDescendsBranchesAndAndsTheResults() {
        let tree = PODirectoryTree()
        let branch = tree.getOrMakeDirectoryNode(
            forDirectoryPath: "/Users/foo/bar/baz", caseSensitive: true)!
        let fooNode = branch.parent
        XCTAssertNotNil(fooNode)
        catalog.rootCollection.collectionDirectoryNode = tree.rootNode

        XCTAssertTrue(catalog.insertNode(fooNode!, into: catalog.rootCollection, transientOnly: false))
        let bar = catalog.folderCollections.first { $0.folderPath == "/Users/foo/bar" }
        let baz = catalog.folderCollections.first { $0.folderPath == "/Users/foo/bar/baz" }
        XCTAssertNotNil(bar)
        XCTAssertNotNil(baz)
        XCTAssertTrue(bar!.isTransient, "a grafted BRANCH stays transient")
        XCTAssertFalse(baz!.isTransient, "the deep leaf is persisted too")
        XCTAssertTrue(baz!.parent === bar, "the recursion nests the collections")
        XCTAssertTrue(bar!.children.contains { ($0 as? MOCatalogFolderCollection)?.uuid == baz!.uuid })
    }

    // MARK: - _loadCatalogFolderHierarchyForNode (0x1edf14)

    func testLoadHierarchyGuardsAndGatesOnTheOwnCollection() {
        let tree = PODirectoryTree()
        _ = tree.getOrMakeDirectoryNode(
            forDirectoryPath: "/Users/foo/bar", caseSensitive: true)
        let usersNode = tree.rootNode.children.first { $0.path == "/Users" }
        XCTAssertNotNil(usersNode)
        XCTAssertFalse(usersNode!.children.isEmpty, "the /Users node carries the foo child")

        XCTAssertFalse(catalog.loadCatalogFolderHierarchy(forNode: nil, collection: nil))
        XCTAssertFalse(
            catalog.loadCatalogFolderHierarchy(forNode: usersNode, collection: nil))
        XCTAssertFalse(
            catalog.loadCatalogFolderHierarchy(forNode: nil, collection: catalog.rootCollection))

        let childless = PODirectoryNode(path: "/alone", parent: nil, directoryInfo: nil)
        XCTAssertTrue(
            catalog.loadCatalogFolderHierarchy(forNode: childless, collection: catalog.rootCollection),
            "a childless node reports YES without touching the collection")

        XCTAssertFalse(
            catalog.loadCatalogFolderHierarchy(forNode: usersNode, collection: catalog.rootCollection),
            "a missing own collection reports NO")
    }

    // MARK: - _createDirectoryTrees: (0x1eea1c)

    func testCreateDirectoryTreesPrunesVolumesAndListsTheRootFirst() {
        let trees = catalog.createDirectoryTrees(["/Users/foo", "/Volumes/Ext/photos"])
        XCTAssertEqual(trees.count, 2, "the root plus each volume child")
        XCTAssertEqual(trees[0].path, "/")
        XCTAssertEqual(trees[1].path, "/Volumes/Ext")
        XCTAssertTrue(
            trees[0].children.contains { $0.path == "/Users" })
        XCTAssertFalse(
            trees[0].children.contains { $0.path == "/Volumes" },
            "the /Volumes child is pruned from the root")
    }

    // MARK: - loadCatalogFolderHierarchyForPath: (0x1ee0dc)

    func testLoadCatalogFolderHierarchyForPathMatchesTheRootCollection() {
        let users = catalog.addFolderAtPath("/Users", transient: false)
        users.parent = catalog.rootCollection
        catalog.rootCollection.children.append(users)
        catalog.rootCollection.collectionDirectoryNode = nil

        let ok = catalog.loadCatalogFolderHierarchy(forPath: "/Users/foo")
        XCTAssertTrue(ok)
        let foo = catalog.folderCollections.first { $0.folderPath == "/Users/foo" }
        XCTAssertNotNil(foo, "the first child of the tree root loads into the root collection")
        XCTAssertFalse(foo!.isTransient)
        XCTAssertTrue(
            users.children.contains { ($0 as? MOCatalogFolderCollection)?.uuid == foo!.uuid })
    }

    // MARK: - createChildrenOfFolder (0x1ed450)

    func testCreateChildrenWalksRelativePathsCreatingTransientFolders() {
        let users = catalog.addFolderAtPath("/Users", transient: false)
        users.absolutePath = "/Users"
        catalog.rootCollection.children.append(users)
        let tree = PODirectoryTree()
        users.collectionDirectoryNode = tree.getOrMakeDirectoryNode(
            forDirectoryPath: "/Users", caseSensitive: true)

        catalog.createChildrenOfFolder(users, usingPath: "foo/bar")
        let foo = catalog.folderCollections.first { $0.folderPath == "/Users/foo" }
        let bar = catalog.folderCollections.first { $0.folderPath == "/Users/foo/bar" }
        XCTAssertNotNil(foo)
        XCTAssertNotNil(bar)
        XCTAssertTrue(foo!.isTransient, "intermediate components stay transient")
        XCTAssertFalse(bar!.isTransient, "the last component is persisted")
        // The measured surgery only maintains the CHILDREN LISTS; the parent
        // pointer stays the factory's root assignment (no setParent: in
        // createChildrenOfFolder:usingPath:).
        XCTAssertTrue(foo!.parent === catalog.rootCollection)
        XCTAssertTrue(bar!.parent === catalog.rootCollection)
        XCTAssertTrue(users.children.contains { ($0 as? MOCatalogFolderCollection)?.uuid == foo!.uuid })
        XCTAssertEqual(bar!.collectionDirectoryNode?.path, "/Users/foo/bar")
    }

    // MARK: - insertPath:into: (0x1ed764)

    func testInsertPathRefusesPathsOutsideTheCollection() {
        let users = catalog.addFolderAtPath("/Users", transient: false)
        XCTAssertFalse(catalog.insertPath("/etc/hosts", into: users),
                       "an absolute path without the collection prefix is refused")
        XCTAssertFalse(catalog.insertPath("etc/hosts", into: users),
                       "a relative path must start with the collection's last component")
    }

    func testInsertPathWithAnEmptyRemainderPersistsTheCollectionItself() {
        let users = catalog.addFolderAtPath("/Users", transient: true)
        catalog.imagesForPath["/Users"] = [makeImage("/Users/a.raw")]

        XCTAssertTrue(catalog.insertPath("/Users", into: users))
        XCTAssertFalse(users.isTransient, "the empty remainder persists a transient collection")
        XCTAssertTrue(users.memberImageUUIDs.contains(
            catalog.imagesForPath["/Users"]![0].imageUUID))
    }

    func testInsertPathCreatesTheChainWhenChildrenAreNotLoaded() {
        let users = catalog.addFolderAtPath("/Users", transient: false)
        XCTAssertFalse(users.childrenLoaded)

        XCTAssertTrue(catalog.insertPath("/Users/foo/bar", into: users))
        XCTAssertEqual(
            catalog.folderCollections.filter { $0.folderPath == "/Users/foo" }.count, 1)
        let bar = catalog.folderCollections.first { $0.folderPath == "/Users/foo/bar" }
        XCTAssertNotNil(bar)
        XCTAssertFalse(bar!.isTransient)
        XCTAssertTrue(users.childrenLoaded, "the walk marks the collections loaded")
    }

    func testInsertPathRecursesIntoLoadedChildrenBeforeCreating() {
        let users = catalog.addFolderAtPath("/Users", transient: false)
        let foo = catalog.addFolderAtPath("/Users/foo", transient: false)
        foo.parent = users
        users.children.append(foo)
        users.childrenLoaded = true
        foo.childrenLoaded = true

        XCTAssertTrue(catalog.insertPath("/Users/foo/bar", into: users))
        let bar = catalog.folderCollections.first { $0.folderPath == "/Users/foo/bar" }
        XCTAssertNotNil(bar)
        XCTAssertTrue(foo.children.contains { ($0 as? MOCatalogFolderCollection)?.uuid == bar!.uuid },
                      "the recursion landed in the loaded child's list")
    }

    // MARK: - MOCatalogFolderCollection visibleParent (0x11ce48)

    func testVisibleParentHonorsThePreferenceAndSkipsTransients() throws {
        let grandparent = catalog.addFolderAtPath("/Users", transient: false)
        let parent = catalog.addFolderAtPath("/Users/foo", transient: true)
        let child = catalog.addFolderAtPath("/Users/foo/bar", transient: false)
        child.parent = parent
        parent.parent = grandparent

        let defaults = UserDefaults.standard
        let original = defaults.bool(forKey: "ShowsFoldersHierarchy")
        defer { defaults.set(original, forKey: "ShowsFoldersHierarchy") }

        defaults.set(true, forKey: "ShowsFoldersHierarchy")
        XCTAssertTrue(child.visibleParent === parent,
                      "with the hierarchy shown the immediate parent is visible")

        defaults.set(false, forKey: "ShowsFoldersHierarchy")
        XCTAssertTrue(child.visibleParent === grandparent,
                      "the transient parent is skipped when the hierarchy is hidden")
    }

    // MARK: - setFolderPath: (0x11d8dc)

    func testSetFolderPathIsANoOpForAnUnchangedPath() {
        let folder = catalog.addFolderAtPath("/Users/foo", transient: false)
        folder.setFolderPath("/Users/foo")
        XCTAssertEqual(folder.folderPath, "/Users/foo")
    }

    func testSetFolderPathMovesTheFolder() {
        let folder = catalog.addFolderAtPath("/Users/foo", transient: false)
        folder.setFolderPath("/Users/baz")
        XCTAssertEqual(folder.folderPath, "/Users/baz")
        XCTAssertEqual(folder.absolutePath, "/Users/baz")
    }
}
