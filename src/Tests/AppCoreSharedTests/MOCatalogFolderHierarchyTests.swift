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

    func testLoadCatalogFolderHierarchyForPathMatchesTheVolumeForTheTreeRoot() {
        // The measured law: the tree root matches a VOLUME (ivar
        // 0x66cb44, walked REVERSED) - setupVolumes builds it for a
        // non-/Volumes path as the transient "/" collection. The
        // findNode gate then requires the volume to already hold the
        // "Users" collection (the disk-scan population in the
        // original); the test seeds it the way a populated volume looks.
        catalog.setupVolumes(["/Users/foo"])
        XCTAssertEqual(catalog.volumes.count, 1)
        let volume = catalog.volumes.first!
        XCTAssertEqual(volume.absolutePath, "/")

        let users = catalog.addFolderAtPath("/Users", transient: false)
        users.parent = volume
        volume.children.append(users)

        let ok = catalog.loadCatalogFolderHierarchy(forPath: "/Users/foo")
        XCTAssertTrue(ok)
        XCTAssertTrue(
            volume.children.contains { $0 === users },
            "the tree root's first child grafts onto the volume collection")
        let foo = catalog.folderCollections.first { $0.folderPath == "/Users/foo" }
        XCTAssertNotNil(foo, "the leaf under the matched volume persists")
        XCTAssertFalse(foo!.isTransient)
        XCTAssertTrue(
            users.children.contains { ($0 as? MOCatalogFolderCollection)?.uuid == foo!.uuid })
    }

    // MARK: - BaseObject isAlive (0x24728)

    func testTheAliveLaw() {
        let collection = catalog.addFolderAtPath("/Users/foo", transient: false)
        XCTAssertTrue(collection.objectIsAlive(), "a fresh collection has an owning document")

        collection.isDeleted = true
        XCTAssertFalse(collection.objectIsAlive(), "a deleted object is not alive")
        collection.isDeleted = false

        let saved = collection.owningDocument
        collection.owningDocument = nil
        XCTAssertFalse(collection.objectIsAlive(), "no owning document is not alive")
        collection.owningDocument = saved

        collection.owningDocumentWasClosed = true
        XCTAssertFalse(collection.objectIsAlive(), "a closed document is not alive")
        collection.owningDocumentWasClosed = false
        XCTAssertTrue(collection.objectIsAlive())
    }

    // MARK: - compare: (0x142140) and allDescendants (0x12a9cc)

    func testCompareIsTheCaseInsensitiveAbsolutePathCompare() {
        let lower = catalog.addFolderAtPath("/volumes/alpha", transient: true)
        let upper = catalog.addFolderAtPath("/Volumes/Beta", transient: true)
        XCTAssertEqual(lower.compare(upper), .orderedAscending)
        XCTAssertEqual(upper.compare(lower), .orderedDescending)
        XCTAssertEqual(lower.compare(lower), .orderedSame)
    }

    func testAllDescendantsFlattensTheChildrenTree() {
        let a = catalog.addFolderAtPath("/a", transient: true)
        let b = catalog.addFolderAtPath("/a/b", transient: true)
        let c = catalog.addFolderAtPath("/a/b/c", transient: true)
        b.parent = a
        a.children.append(b)
        c.parent = b
        b.children.append(c)

        let descendants = a.allDescendants()
        XCTAssertEqual(descendants.count, 2)
        XCTAssertTrue(descendants[0] === b)
        XCTAssertTrue(descendants[1] === c)
    }

    // MARK: - volumesFromPaths: (0x1ee314)

    func testVolumesFromPathsBuildsVolumePaths() {
        let volumes = catalog.volumesFromPaths([
            "/Users/foo", "/Volumes/Alpha/x", "/Volumes/Alpha/y", "/Volumes/Beta"])
        XCTAssertEqual(volumes, ["/", "/Volumes/Alpha", "/Volumes/Beta"])
    }

    func testVolumesFromPathsNormalizesLowercaseVolumes() {
        // Either input order converges on the properly-cased volume: a
        // lowercase "/volumes" registration is replaced by a "/Volumes"
        // path; the reverse keeps the proper-case one.
        let one = catalog.volumesFromPaths(["/volumes/alpha/p", "/Volumes/Alpha/q"])
        let other = catalog.volumesFromPaths(["/Volumes/Alpha/q", "/volumes/alpha/p"])
        XCTAssertEqual(one, ["/Volumes/Alpha"])
        XCTAssertEqual(other, ["/Volumes/Alpha"])
    }

    func testVolumesFromPathsSkipsShortVolumePaths() {
        // "/Volumes" itself lacks the "/Volumes/" prefix, so it counts
        // as a non-volume path - the root "/" covers it.
        XCTAssertEqual(catalog.volumesFromPaths(["/Volumes"]), ["/"])
    }

    // MARK: - setupVolumes: (0x1ee644)

    func testSetupVolumesKeepsAliveVolumesAndCreatesMissingOnes() {
        let keep = catalog.addFolderAtPath("/Volumes/Keep", transient: false)
        keep.owningDocumentWasClosed = false
        catalog.volumes = [keep]

        catalog.setupVolumes(["/Volumes/Alpha/x"])
        XCTAssertEqual(catalog.volumes.count, 2, "the kept volume plus the new one")
        let alpha = catalog.volumes.first { $0.absolutePath == "/Volumes/Alpha" }
        XCTAssertNotNil(alpha, "the missing volume becomes a TRANSIENT collection")
        XCTAssertTrue(alpha!.isTransient)
        XCTAssertTrue(alpha!.parent === catalog.rootCollection)
        XCTAssertTrue(catalog.volumes.contains { $0 === keep })
    }

    func testSetupVolumesDropsDeadVolumes() {
        let dead = catalog.addFolderAtPath("/Volumes/Dead", transient: false)
        dead.isDeleted = true
        catalog.volumes = [dead]

        catalog.setupVolumes(["/Volumes/Alive/x"])
        XCTAssertFalse(
            catalog.volumes.contains { $0 === dead },
            "a deleted volume is not kept by setupVolumes")
    }

    func testSetupVolumesSkipsCoveredCaseInsensitively() {
        let existing = catalog.addFolderAtPath("/volumes/alpha", transient: false)
        existing.absolutePath = "/volumes/alpha"
        catalog.volumes = [existing]

        catalog.setupVolumes(["/Volumes/Alpha/x"])
        XCTAssertTrue(
            catalog.volumes.contains { $0 === existing },
            "the case-insensitive path-component match covers the volume")
        XCTAssertNil(
            catalog.folderCollections.first {
                $0 !== existing && $0.folderPath == "/Volumes/Alpha"
            },
            "no second collection is created for a covered volume")
    }

    // MARK: - sortMountedVolumes (0x1bc440)

    func testSortMountedVolumesFrontGroupsMissingVolumesAndHomesLast() {
        // None of these paths exist on the test machine, so all three
        // join the front group in forward compare order; the home
        // directory (a real, browsable volume) joins the back group and
        // the measured home rule moves it to the end.
        let a = catalog.addFolderAtPath("/Volumes/aaa", transient: true)
        let m = catalog.addFolderAtPath("/Volumes/mmm", transient: true)
        let home = catalog.addFolderAtPath(NSHomeDirectory() + "/sub", transient: true)
        home.folderPath = NSHomeDirectory()
        home.absolutePath = NSHomeDirectory()

        let sorted = catalog.sortMountedVolumes([m, home, a])
        XCTAssertEqual(
            sorted.map { $0.absolutePath ?? "" },
            ["/Volumes/aaa", "/Volumes/mmm", NSHomeDirectory()],
            "the missing volumes come forward-sorted, the home volume last")
    }

    // MARK: - the KVO swap (CFString 0x5f5340)

    func testSetupVolumesOnlyBracketsTheSwapWhenTheListDiffers() {
        final class RecordingCatalog: MOCatalog {
            var events: [String] = []
            override func willChangeValue(forKey key: String) {
                events.append("will:\(key)")
                super.willChangeValue(forKey: key)
            }
            override func didChangeValue(forKey key: String) {
                events.append("did:\(key)")
                super.didChangeValue(forKey: key)
            }
        }
        let catalog = RecordingCatalog(
            documentUUID: UUID().uuidString, context: context)

        catalog.setupVolumes(["/Volumes/Alpha/x"])
        XCTAssertEqual(catalog.events, ["will:volumes", "did:volumes"])

        catalog.events.removeAll()
        catalog.setupVolumes(["/Volumes/Alpha/y"])
        XCTAssertTrue(
            catalog.events.isEmpty,
            "an unchanged volume list is not re-bracketed nor re-swapped")
    }

    // MARK: - initializeFoldersHierarchy (0x1ef50c) / _initializeFoldersHierarchy: (0x1ef260)

    func testInitializeFoldersHierarchyRebuildsFromNonTransientPaths() {
        let persistent = catalog.addFolderAtPath("/Volumes/Alpha/x", transient: false)
        persistent.parent = catalog.rootCollection
        catalog.rootCollection.children.append(persistent)
        let transient = catalog.addFolderAtPath("/Volumes/Beta/y", transient: true)
        transient.parent = catalog.rootCollection
        catalog.rootCollection.children.append(transient)

        catalog.initializeFoldersHierarchy()
        XCTAssertEqual(
            catalog.volumes.map { $0.absolutePath ?? "" }
                .filter { $0 != NSHomeDirectory() && $0 != "/" },
            ["/Volumes/Alpha"],
            "the transient folder does not feed the volume build")
    }

    func testInitializeFoldersHierarchyLinksUnlinkedVolumesToTrees() {
        let linked = catalog.addFolderAtPath("/Volumes/Linked", transient: true)
        let tree = PODirectoryTree()
        let node = tree.getOrMakeDirectoryNode(
            forDirectoryPath: "/Volumes/Linked", caseSensitive: true)
        linked.collectionDirectoryNode = node
        catalog.volumes = [linked]

        catalog._initializeFoldersHierarchy(["/Volumes/Linked/inside", "/Volumes/New/z"])
        XCTAssertTrue(
            linked.collectionDirectoryNode === node,
            "an already-linked volume keeps its node")
        let newVolume = catalog.volumes.first { $0.absolutePath == "/Volumes/New" }
        XCTAssertNotNil(newVolume)
        XCTAssertEqual(
            newVolume?.collectionDirectoryNode?.path, "/Volumes/New",
            "the unlinked volume takes the tree node of its path")
    }

    // MARK: - insertCollectionIntoRootCollection: (0x1efb80)

    func testInsertCollectionIntoRootCollectionSetsParentAndInverse() {
        let collection = catalog.addFolderAtPath("/Users/foo", transient: false)
        collection.parent = nil
        catalog.insertCollectionIntoRootCollection(collection)
        XCTAssertTrue(collection.parent === catalog.rootCollection)
        XCTAssertTrue(catalog.rootCollection.children.contains { $0 === collection })
    }

    // MARK: - setupFolders (0x1ef6ac)

    func testSetupFoldersReseedsAndRebuildsAndRegisters() {
        let folder = catalog.addFolderAtPath("/Volumes/Alpha/x", transient: false)
        folder.parent = catalog.rootCollection
        catalog.rootCollection.children.append(folder)
        catalog.shouldSkipFolderUpdates = true
        catalog.imagesForPath["/stale"] = []

        catalog.setupFolders()

        XCTAssertFalse(catalog.shouldSkipFolderUpdates, "the skip flag is written NO")
        XCTAssertTrue(catalog.imagesForPath.isEmpty, "the import cache is reseeded")
        XCTAssertEqual(
            catalog.volumes.map { $0.absolutePath ?? "" }.filter { $0 != "/" },
            ["/Volumes/Alpha"],
            "the volumes are rebuilt from the root's non-transient folder paths")
        XCTAssertEqual(
            catalog.volumes.first?.collectionDirectoryNode?.path, "/Volumes/Alpha")

        let center = NotificationCenter.default
        center.post(name: .poImporterAddedImage, object: nil)
        center.post(name: .poImporterSucceeded, object: nil)
        center.post(name: .imagesCapturedIntoFolder, object: nil)
        center.post(name: .poImageRelocated, object: nil)
        XCTAssertEqual(
            catalog.receivedNotifications,
            ["imageImported:", "importSucceeded:", "imageCaptured:",
             "imageImported:", "imageRelocated:"],
            "the four measured observers deliver to their selectors; the captured "
                + "event delegates through imageImported: (0x1f04b8)")
    }

    // MARK: - removeVariants: (0x12775c) and recursivelyReinitializeContent (0x11f14c)

    func testRemoveVariantsSubtractsMembership() {
        let folder = catalog.addFolderAtPath("/old", transient: false)
        let first = makeImage("/old/a.raw")
        let second = makeImage("/old/b.raw")
        folder.memberImageUUIDs.formUnion([first.imageUUID, second.imageUUID])
        folder.memberVariantUUIDs.formUnion(
            (first.variants + second.variants).map { $0.variantUUID })
        folder.directlyContainedImages = [first, second]

        folder.removeVariants(first.variants)
        XCTAssertFalse(
            folder.memberVariantUUIDs.contains(first.variants[0].variantUUID))
        XCTAssertFalse(folder.memberImageUUIDs.contains(first.imageUUID),
                       "an image whose variants are all gone leaves with them")
        XCTAssertFalse(folder.directlyContainedImages.contains { $0 === first })
        XCTAssertTrue(folder.memberImageUUIDs.contains(second.imageUUID),
                      "the untouched image keeps its membership")
    }

    func testRecursivelyReinitializeContentWalksTheChildren() {
        let parent = catalog.addFolderAtPath("/a", transient: true)
        let child = catalog.addFolderAtPath("/a/b", transient: true)
        child.parent = parent
        parent.children.append(child)

        parent.recursivelyReinitializeContent()
        XCTAssertEqual(parent.reinitializeContentCalls, 1)
        XCTAssertEqual(child.reinitializeContentCalls, 1,
                       "the walk recurses into the children")
    }

    func testSetFoldersIncludeSubfolderContentsReinitializesEveryVolume() {
        catalog.setupVolumes(["/Volumes/Alpha/x"])
        let volume = catalog.volumes.first { $0.absolutePath == "/Volumes/Alpha" }!
        XCTAssertEqual(volume.reinitializeContentCalls, 0)

        catalog.setFoldersIncludeSubfolderContents(true)
        XCTAssertTrue(catalog.foldersIncludeSubfolderContents)
        XCTAssertEqual(volume.reinitializeContentCalls, 1)
    }

    // MARK: - findFolderCollectionForPath: (0x1411fc, MODocumentContent)

    func testFindFolderCollectionForPathRequiresLifeAndAMatch() {
        let folder = catalog.addFolderAtPath("/Volumes/A", transient: false)
        XCTAssertEqual(
            catalog.findFolderCollectionForPath("/Volumes/A") === folder, true)

        folder.isDeleted = true
        XCTAssertNil(catalog.findFolderCollectionForPath("/Volumes/A"),
                     "a deleted collection is not found")
        folder.isDeleted = false

        XCTAssertNil(catalog.findFolderCollectionForPath("/nope"))
        XCTAssertNil(catalog.findFolderCollectionForPath("/"),
                     "the root collection is not a findable folder collection")
    }

    // MARK: - updateFoldersHierarchy:transientOnly: (0x1eed14)

    func testUpdateFoldersHierarchyPromotesALeafVolumeWithImages() {
        let volume = catalog.addFolderAtPath("/Volumes/A", transient: true)
        volume.parent = nil
        catalog.volumes = [volume]
        let image = makeImage("/Volumes/A")
        catalog.imagesForPath["/Volumes/A"] = [image]

        catalog.updateFoldersHierarchy(["/Volumes/A"])
        XCTAssertTrue(volume.parent === catalog.rootCollection,
                      "the leaf volume with imported images is re-parented onto the root")
        XCTAssertFalse(volume.isTransient, "the promotion makes the volume persistable")
        XCTAssertTrue(catalog.rootCollection.children.contains { $0 === volume })
        XCTAssertTrue(volume.memberImageUUIDs.contains(image.imageUUID))
        XCTAssertNotNil(volume.collectionDirectoryNode)
        XCTAssertEqual(volume.collectionDirectoryNode?.path, "/Volumes/A")
    }

    func testUpdateFoldersHierarchyGrainsTreesIntoVolumes() {
        catalog.setupVolumes(["/Volumes/A/x"])
        let volume = catalog.volumes.first { $0.absolutePath == "/Volumes/A" }!

        catalog.updateFoldersHierarchy(["/Volumes/A/x"])
        let x = catalog.folderCollections.first { $0.folderPath == "/Volumes/A/x" }
        XCTAssertNotNil(x, "the tree's child becomes a folder collection")
        XCTAssertTrue(x!.parent === volume)
        XCTAssertFalse(x!.isTransient,
                       "outside a transient-only graft the leaf persists")
        XCTAssertTrue(x!.addedByUser)
        XCTAssertTrue(volume.children.contains { $0 === x! })
        XCTAssertEqual(x!.collectionDirectoryNode?.path, "/Volumes/A/x")
    }

    // MARK: - updateFoldersForDocument:withNewImages: (0x1ef948)

    func testUpdateFoldersForDocumentBuildsAndClearsTheImportChannel() {
        let document = SessionBase(documentUUID: UUID().uuidString, type: 0, context: context)
        document.rootFolder = "/Session"
        let inside = makeImage("/Session/a.raw")
        let outside = makeImage("/Volumes/A/b.raw")

        catalog.updateFoldersForDocument(document, withNewImages: [inside, outside])

        XCTAssertTrue(catalog.imagesForPath.isEmpty,
                      "the import cache is a one-shot channel - cleared at the end")
        let volume = catalog.volumes.first { $0.absolutePath == "/Volumes/A" }
        XCTAssertNotNil(volume, "the outside path drives the volume build")
        let leaf = catalog.folderCollections.first { $0.folderPath == "/Volumes/A/b.raw" }
        XCTAssertNotNil(leaf, "the outside image's folder collection is grafted")
        XCTAssertTrue(leaf!.memberImageUUIDs.contains(outside.imageUUID),
                      "the imported image's variants join its folder")
        XCTAssertNil(
            catalog.folderCollections.first { $0.folderPath?.hasPathPrefix("/Session") == true },
            "images inside the document root do not feed the folder build")
    }

    // MARK: - rebuildFoldersFromRelocatedImagesFrom:to: (0x1efbd4)

    func testRebuildFoldersRemovesTheMovedVariantsOnlyAcrossFolders() {
        let folder = catalog.addFolderAtPath("/old", transient: false)
        folder.parent = catalog.rootCollection
        catalog.rootCollection.children.append(folder)
        let image = makeImage("/new/x.raw")
        folder.memberImageUUIDs.insert(image.imageUUID)
        folder.memberVariantUUIDs.formUnion(image.variants.map { $0.variantUUID })
        folder.directlyContainedImages = [image]

        // a same-directory pair is skipped
        catalog.rebuildFoldersFromRelocatedImages(from: ["/old/a.raw"], to: ["/old/b.raw"])
        XCTAssertTrue(folder.memberVariantUUIDs.contains(image.variants[0].variantUUID))

        // a crossing pair removes the image that now lives at the NEW path
        catalog.rebuildFoldersFromRelocatedImages(from: ["/old/x.raw"], to: ["/new/x.raw"])
        XCTAssertFalse(folder.memberVariantUUIDs.contains(image.variants[0].variantUUID))
        XCTAssertFalse(folder.memberImageUUIDs.contains(image.imageUUID))

        // mismatched arrays are a no-op
        catalog.rebuildFoldersFromRelocatedImages(from: [], to: ["/new/x.raw"])
    }

    // MARK: - the measured notification handlers

    private func makeNotification(
        _ name: Notification.Name, object: Any? = nil,
        userInfo: [AnyHashable: Any]? = nil
    ) -> Notification {
        Notification(name: name, object: object, userInfo: userInfo)
    }

    func testImageImportedRunsTheBracketedUpdate() {
        let document = SessionBase(documentUUID: UUID().uuidString, type: 0, context: context)
        document.rootFolder = "/Session"
        let image = makeImage("/Volumes/A/b.raw")

        catalog.imageImported(makeNotification(
            .poImporterAddedImage,
            userInfo: ["document": document, "importedImages": [image]]))

        XCTAssertFalse(catalog.shouldSkipFolderUpdates, "the bracket closes")
        let leaf = catalog.folderCollections.first { $0.folderPath == "/Volumes/A/b.raw" }
        XCTAssertNotNil(leaf, "the measured update ran for the imported image")
        XCTAssertTrue(leaf!.memberImageUUIDs.contains(image.imageUUID))

        // a document of another context does not run the update
        let other = SessionBase(documentUUID: UUID().uuidString, type: 0, context: ObjectContext())
        let stray = makeImage("/Volumes/B/c.raw")
        catalog.imageImported(makeNotification(
            .poImporterAddedImage,
            userInfo: ["document": other, "importedImages": [stray]]))
        XCTAssertNil(
            catalog.folderCollections.first { $0.folderPath == "/Volumes/B/c.raw" })
    }

    func testNotifyFoldersBatchChangePostsWhenTheContextMatches() {
        let document = SessionBase(documentUUID: UUID().uuidString, type: 0, context: context)
        let other = SessionBase(documentUUID: UUID().uuidString, type: 0, context: ObjectContext())
        let expectation = expectation(description: "FoldersBatchChangeDidEnd")

        let observer = NotificationCenter.default.addObserver(
            forName: .foldersBatchChangeDidEnd, object: nil, queue: nil) { note in
            XCTAssertNil(note.object, "the measured post carries NO object")
            expectation.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        catalog.importSucceeded(makeNotification(
            .poImporterSucceeded, userInfo: ["document": other]))
        catalog.importSucceeded(makeNotification(
            .poImporterSucceeded, userInfo: ["document": document]))

        wait(for: [expectation], timeout: 2.0)
    }

    func testImageRelocatedRemovesRebuildsAndPosts() {
        let document = SessionBase(documentUUID: UUID().uuidString, type: 0, context: context)
        let folder = catalog.addFolderAtPath("/old", transient: false)
        folder.parent = catalog.rootCollection
        catalog.rootCollection.children.append(folder)
        let image = makeImage("/new/x.raw")
        folder.memberImageUUIDs.insert(image.imageUUID)
        folder.memberVariantUUIDs.formUnion(image.variants.map { $0.variantUUID })
        folder.directlyContainedImages = [image]

        let expectation = expectation(description: "FoldersBatchChangeDidEnd")
        let observer = NotificationCenter.default.addObserver(
            forName: .foldersBatchChangeDidEnd, object: nil, queue: nil) { _ in
            expectation.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        catalog.imageRelocated(makeNotification(
            .poImageRelocated, object: document,
            userInfo: ["images": [image], "origPaths": ["/old/x.raw"],
                       "newPaths": ["/new/x.raw"]]))

        XCTAssertFalse(folder.memberImageUUIDs.contains(image.imageUUID),
                       "the relocated image leaves the old folder collection")
        XCTAssertFalse(catalog.shouldSkipFolderUpdates)
        wait(for: [expectation], timeout: 2.0)

        // mismatched arrays are a no-op
        let before = catalog.receivedNotifications.count
        catalog.imageRelocated(makeNotification(
            .poImageRelocated, object: document,
            userInfo: ["images": [image], "origPaths": [], "newPaths": []]))
        XCTAssertEqual(catalog.receivedNotifications.count, before + 1,
                       "the arrival is still recorded for the malformed event")
    }

    func testImageCapturedFeedsTheImportAndTheBatchNotification() {
        let document = SessionBase(documentUUID: UUID().uuidString, type: 0, context: context)
        document.rootFolder = "/Session"
        let image = makeImage("/Volumes/A/b.raw")

        let expectation = expectation(description: "FoldersBatchChangeDidEnd")
        let observer = NotificationCenter.default.addObserver(
            forName: .foldersBatchChangeDidEnd, object: nil, queue: nil) { _ in
            expectation.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        catalog.imageCaptured(makeNotification(
            .imagesCapturedIntoFolder,
            userInfo: ["document": document, "importedImages": [image]]))
        wait(for: [expectation], timeout: 2.0)

        XCTAssertNotNil(
            catalog.folderCollections.first { $0.folderPath == "/Volumes/A/b.raw" },
            "imageCaptured runs the imageImported update first")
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

    // MARK: - MOCatalogFolderCollection loadChildren (0x11d358) and
    // _checkCollectionPathLocations (0x11cf38)

    func testLoadChildrenGuardsOnTheFlagsAndTheNode() {
        let folder = catalog.addFolderAtPath("/Volumes/A", transient: false)
        folder.childrenLoaded = true
        folder.loadChildren()
        XCTAssertTrue(folder.children.isEmpty, "a loaded collection does no work")

        let other = catalog.addFolderAtPath("/Volumes/B", transient: false)
        other.loadChildren()
        XCTAssertTrue(other.children.isEmpty, "a collection without a node does no work")
        XCTAssertFalse(other.childrenLoaded,
                       "the flags stay untouched when the node is absent")
    }

    func testLoadChildrenPopulatesAndSortsFromTheDirectoryNode() {
        let volume = catalog.addFolderAtPath("/Volumes/A", transient: false)
        let tree = PODirectoryTree()
        let aNode = tree.getOrMakeDirectoryNode(
            forDirectoryPath: "/Volumes/A", caseSensitive: true)!
        _ = tree.getOrMakeDirectoryNode(
            forDirectoryPath: "/Volumes/A/y", caseSensitive: true)
        _ = tree.getOrMakeDirectoryNode(
            forDirectoryPath: "/Volumes/A/x", caseSensitive: true)
        volume.collectionDirectoryNode = aNode

        // Pre-existing folders with reversed sort keys: loadChildren finds
        // them through the registry, re-parents them onto the volume and
        // ends with the children sorted by collectionIndex.
        let y = catalog.addFolderAtPath("/Volumes/A/y", transient: true)
        y.collectionIndex = 2
        let x = catalog.addFolderAtPath("/Volumes/A/x", transient: true)
        x.collectionIndex = 5

        volume.loadChildren()
        XCTAssertTrue(volume.childrenLoaded)
        XCTAssertFalse(volume.loadingChildren)
        XCTAssertEqual(volume.children.map(\.uuid), [y.uuid, x.uuid],
                       "the measured setSorting orders by collectionIndex")
        XCTAssertTrue(y.parent === volume && x.parent === volume)
        XCTAssertFalse(catalog.rootCollection.children.contains { $0 === y },
                       "the re-parent removed the folder from its old parent")
        XCTAssertEqual(x.collectionDirectoryNode?.path, "/Volumes/A/x")
        XCTAssertEqual(y.collectionDirectoryNode?.path, "/Volumes/A/y")
    }

    func testLoadChildrenClosesTheDocumentWhenAChildCheckFails() {
        let volume = catalog.addFolderAtPath("/Volumes/A", transient: false)
        let tree = PODirectoryTree()
        volume.collectionDirectoryNode = tree.getOrMakeDirectoryNode(
            forDirectoryPath: "/Volumes/A", caseSensitive: true)

        // A pre-existing child with images that have locations while the
        // child itself has none: the measured check fails and the
        // document is closed and marked for verification - the load
        // still finishes (the close is not an early return).
        let child = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        // The measured creation routes through setFolderPath:, so the
        // child normally HAS a location; the corrupt state this check
        // exists for is the location-less child.
        child.folderLocation = nil
        child.parent = volume
        volume.children.append(child)
        child.directlyContainedImages.append(makeImage("/Volumes/A/x/a.raw"))

        XCTAssertEqual(catalog.closeAndMarkForVerificationCalls, 0)
        volume.loadChildren()
        XCTAssertEqual(catalog.closeAndMarkForVerificationCalls, 1,
                       "the failed check closed the document for re-verification")
        XCTAssertTrue(volume.childrenLoaded, "the load finishes after the close")
    }

    func testCheckCollectionPathLocationsFailsWhenAnImageHasALocation() {
        let volume = catalog.addFolderAtPath("/Volumes/A", transient: false)
        let child = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        child.folderLocation = nil
        child.parent = volume
        volume.children.append(child)
        child.directlyContainedImages.append(makeImage("/Volumes/A/x/a.raw"))

        XCTAssertFalse(volume.checkCollectionPathLocations(),
                       "an image with a location against a location-less folder fails")
        XCTAssertNil(child.folderLocation, "the failing path assigns no location")
    }

    func testCheckCollectionPathLocationsFixesACorruptedFolder() {
        let volume = catalog.addFolderAtPath("/Volumes/A", transient: false)
        let child = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        child.folderLocation = nil
        child.parent = volume
        volume.children.append(child)
        child.directlyContainedImages.append(makeImage(""))

        XCTAssertTrue(volume.checkCollectionPathLocations(),
                      "a child whose images have no locations is repaired, not fatal")
        XCTAssertEqual(child.folderLocation?.folderPath,
                       "/Volumes/A/x/__CorruptedFolder_ToBeRelocated__")
        XCTAssertFalse(child.folderLocation?.isTransient ?? true,
                       "the fix calls the factory with asTransient NO")
        XCTAssertTrue(volume.checkCollectionPathLocations(),
                      "a child with a location is fine on the next pass")
    }

    func testCheckCollectionPathLocationsPassesWhenChildrenAreFine() {
        let volume = catalog.addFolderAtPath("/Volumes/A", transient: false)
        let located = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        located.folderLocation = MOPathLocation(
            folderPath: "/Volumes/A/x", isTransient: false)
        located.parent = volume
        volume.children.append(located)
        let empty = catalog.addFolderAtPath("/Volumes/A/empty", transient: false)
        empty.parent = volume
        volume.children.append(empty)

        XCTAssertTrue(volume.checkCollectionPathLocations(),
                      "located children and image-less children are fine")
    }

    // MARK: - setFolderPath: (0x11d8dc) and
    // MOFolderCollection setFolderPath:andClearImages: (0x142eb4)

    func testSetFolderPathAndClearImagesRebuildsTheLocation() {
        let folder = catalog.addFolderAtPath("/Users/foo", transient: true)
        let image = makeImage("/Users/foo/a.raw")
        folder.memberImageUUIDs.insert(image.imageUUID)
        folder.directlyContainedImages.append(image)

        folder.setFolderPath("/Users/baz", andClearImages: false)
        XCTAssertEqual(folder.folderPath, "/Users/baz")
        XCTAssertEqual(folder.absolutePath, "/Users/baz")
        XCTAssertEqual(folder.folderLocation?.folderPath, "/Users/baz",
                       "the move rebuilds the folder location at the new path")
        XCTAssertTrue(folder.folderLocation?.isTransient ?? false,
                      "the rebuilt location carries the transient state")
        XCTAssertTrue(folder.memberImageUUIDs.contains(image.imageUUID),
                      "without clearImages the membership survives the move")
    }

    func testSetFolderPathAndClearImagesClearsTheMembership() {
        let folder = catalog.addFolderAtPath("/Users/foo", transient: false)
        let image = makeImage("/Users/foo/a.raw")
        folder.memberImageUUIDs.insert(image.imageUUID)
        folder.memberVariantUUIDs.insert(image.variants[0].variantUUID)
        folder.directlyContainedImages.append(image)

        folder.setFolderPath("/Users/baz", andClearImages: true)
        XCTAssertTrue(folder.memberImageUUIDs.isEmpty, "removeAllImages clears the image links")
        XCTAssertTrue(folder.memberVariantUUIDs.isEmpty,
                      "the variant links go with them (image settings kept)")
        XCTAssertTrue(folder.directlyContainedImages.isEmpty)
        XCTAssertEqual(image.variants.count, 1, "the images and their settings survive")
    }

    func testSetFolderPathBracketsTheFolderPathKVO() {
        final class RecordingFolder: MOCatalogFolderCollection {
            var events: [String] = []
            override func willChangeValue(forKey key: String) {
                events.append("will:\(key)")
                super.willChangeValue(forKey: key)
            }
            override func didChangeValue(forKey key: String) {
                events.append("did:\(key)")
                super.didChangeValue(forKey: key)
            }
        }
        let folder = RecordingFolder(uuid: UUID().uuidString, context: context)
        folder.catalog = catalog
        folder.folderPath = "/Users/foo"
        folder.absolutePath = "/Users/foo"

        folder.setFolderPath("/Users/foo")
        XCTAssertTrue(folder.events.isEmpty, "an unchanged path brackets nothing")

        folder.setFolderPath("/Users/baz")
        XCTAssertEqual(folder.events, ["will:folderPath", "did:folderPath"],
                       "the measured KVO bracket wraps the location rebuild")
    }

    func testSetFolderPathConflictsStillMove() {
        let first = catalog.addFolderAtPath("/Users/foo", transient: false)
        let second = catalog.addFolderAtPath("/Users/bar", transient: false)

        second.setFolderPath("/Users/foo")
        XCTAssertEqual(second.folderPath, "/Users/foo",
                       "the conflict warning does not block the move")
        XCTAssertEqual(first.folderPath, "/Users/foo",
                       "the conflicting collection keeps its path")
    }

    // MARK: - FSDidChange:flags: (0x11de6c / super 0x142cac)

    func testFSDidChangeFlagsPerformsTheSyncSurfaces() {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        // 0x20 performs syncWithFSPath, 0xA performs FSContentsDidChange;
        // both ride the main thread in the measured original.
        folder.fsDidChange(0x2A)

        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1.0)

        XCTAssertEqual(folder.syncWithFSPathCalls, 0,
                       "the catalog collection's syncWithFSPath override is EMPTY (0x11d8d8)")
        XCTAssertEqual(folder.fsContentsDidChangeCalls, 1,
                       "the 0xA mask performed FSContentsDidChange")
    }

    func testFSDidChangeFlagsPostsTheFolderUpdateOnTheMainThread() {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        let posted = expectation(description: "POCatalogFolderHasBeenUpdated posted")
        var gotPath: String?
        let observer = NotificationCenter.default.addObserver(
            forName: .poCatalogFolderHasBeenUpdated, object: nil, queue: nil
        ) { note in
            gotPath = note.userInfo?[Notification.Name
                .poCatalogFolderHasBeenUpdatedFolderNameKey] as? String
            posted.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        folder.fsDidChange(0)
        wait(for: [posted], timeout: 1.0)
        XCTAssertEqual(gotPath, "/Volumes/A/x",
                       "the main-queue block posts the folder's absolute path")
    }

    func testFSDidChangeFlagsDropsEventsWithoutAContext() {
        let folder = MOCatalogFolderCollection(uuid: UUID().uuidString, context: nil)
        folder.fsDidChange(0x2A)

        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1.0)

        XCTAssertEqual(folder.syncWithFSPathCalls, 0,
                       "the super body drops the event without a context")
        XCTAssertEqual(folder.fsContentsDidChangeCalls, 0)
    }

    // MARK: - MOCollection makePersistable (0x12b8f8)

    func testMakePersistableCascadesTheRelationRowsNotTheImages() {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: true)
        let image = makeImage("/Volumes/A/x/a.raw")
        folder.directlyContainedImages.append(image)
        image.addStates(0x40)

        folder.makePersistable()
        XCTAssertFalse(folder.isTransient,
                       "the base law cleared the collection's transient bit")
        XCTAssertTrue(image.isTransient,
                       "the measured cascade rides the link/property relation rows - the image rows are separate machinery (the m15-era directlyContainedImages analog removed)")
        XCTAssertEqual(folder.superMakePersistableCalls, 1,
                       "the super call records once")
        XCTAssertEqual(folder.linkMakePersistableCalls, 0,
                       "a content-less folder carries no links")
    }

    // MARK: - removeVariants: measured notification surfaces (0x12775c)

    func testRemoveVariantsNotifiesTheMeasuredSurfaces() {
        let volume = catalog.addFolderAtPath("/Volumes/A", transient: false)
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        folder.parent = volume
        let image = makeImage("/Volumes/A/x/a.raw")
        folder.memberImageUUIDs.insert(image.imageUUID)
        folder.memberVariantUUIDs.insert(image.variants[0].variantUUID)
        folder.directlyContainedImages = [image]

        folder.removeVariants(image.variants)
        XCTAssertEqual(
            volume.childWillRemoveImageLinksCalls, 1,
            "the parent receives childWillRemoveImageLinks: before the surgery")
        XCTAssertEqual(folder.childDidRemoveVariantLinksCalls, 1)
        XCTAssertEqual(folder.refilterCalls, 1)
        XCTAssertEqual(folder.updateCloudSyncFlagsCalls, 1)
        XCTAssertEqual(folder.invalidateImagePropertiesCacheCalls, 1,
                       "an image losing its last variant drives the cache invalidation")
    }

    func testRemoveVariantsSkipsTheEmptyRemoval() {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        folder.removeVariants([])
        XCTAssertEqual(folder.childWillRemoveImageLinksCalls +
            folder.childDidRemoveVariantLinksCalls, 0)
        XCTAssertEqual(folder.refilterCalls, 0)
        XCTAssertEqual(folder.updateCloudSyncFlagsCalls, 0)
        XCTAssertEqual(folder.invalidateImagePropertiesCacheCalls, 0)
    }

    // MARK: - directlyContainedImagesIncludingTrashed (0x11dc28)

    func testDirectlyContainedImagesIncludingTrashedKeepsTrashedImages() {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        let kept = makeImage("/Volumes/A/x/a.raw")
        let trashed = makeImage("/Volumes/A/x/b.raw")
        trashed.isTrashed = true
        folder.directlyContainedImages = [kept, trashed]

        let images = folder.directlyContainedImagesIncludingTrashed()
        XCTAssertEqual(images.count, 2,
                       "the measured getter keeps trashed images in the walk")
        XCTAssertTrue(images.contains { $0 === kept })
        XCTAssertTrue(images.contains { $0 === trashed })
    }

    // MARK: - resetToAutomaticSortingIfNeeded (0x11f290) and
    // invalidateMetadataStatistics (0x27b230)

    func testResetToAutomaticSortingIfNeededHonorsTheGates() {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)

        // A leaf folder supports manual sorting (measured override
        // 0x11e0ec), so its manual order survives the reset.
        folder.sortOrder = SortIDs.manualSortID
        XCTAssertTrue(folder.isSortingManually)
        XCTAssertTrue(folder.supportsManualSorting)
        folder.resetToAutomaticSortingIfNeeded()
        XCTAssertEqual(folder.sortOrder, SortIDs.manualSortID,
                       "a manual-sort-capable collection keeps its order")

        // A folder that includes child contents and has a child does
        // not support manual sorting: the manual order falls back.
        folder.includesChildContents = true
        let child = catalog.addFolderAtPath("/Volumes/A/x/y", transient: false)
        folder.children.append(child)
        XCTAssertFalse(folder.supportsManualSorting)
        folder.resetToAutomaticSortingIfNeeded()
        XCTAssertEqual(folder.sortOrder, SortIDs.defaultSortID,
                       "a manually-sorted collection without support falls back")

        folder.resetToAutomaticSortingIfNeeded()
        XCTAssertEqual(folder.sortOrder, SortIDs.defaultSortID,
                       "an automatically-sorted collection has nothing to do")
    }

    // MARK: - Manual-sort state (supportsManualSorting 0x11e0ec,
    // isSortingManually 0x1244b8, resort 0x125780). The index-cache
    // and reorder family (manualSortIndexes 0x124380 through
    // sortAndMoveImageLinksAtIndexes:usingDescriptors: 0x1251c4)
    // moved to the measured MOCollection base in milestone 69 -
    // the rowid-keyed laws are covered in CollectionContentTests.

    func testSupportsManualSortingFollowsTheMeasuredOverride() {
        let folder = catalog.addFolderAtPath("/ms/a", transient: false)
        XCTAssertTrue(folder.supportsManualSorting,
                      "a leaf folder supports manual sorting")
        folder.includesChildContents = true
        XCTAssertTrue(folder.supportsManualSorting,
                      "with child contents included and no children, support remains")
        folder.children.append(catalog.addFolderAtPath("/ms/a/b", transient: false))
        XCTAssertFalse(folder.supportsManualSorting,
                       "including child contents drops support while children exist")
        folder.children.removeAll()
        XCTAssertTrue(folder.supportsManualSorting,
                      "with no children, support returns")
    }

    func testIsSortingManuallyTracksTheSortOrder() {
        let folder = catalog.addFolderAtPath("/ms/b", transient: false)
        XCTAssertFalse(folder.isSortingManually,
                       "no sort order means no manual sorting")
        folder.sortOrder = "filename"
        XCTAssertFalse(folder.isSortingManually,
                       "an automatic sorter id is not the manual sorter")
        folder.sortOrder = SortIDs.manualSortID
        XCTAssertTrue(folder.isSortingManually,
                       "the manual sorter's id marks manual sorting")
    }

    func testResortResortsImmediatelyThenDebounces() {
        let folder = catalog.addFolderAtPath("/ms/e", transient: false)

        folder.resort()
        XCTAssertEqual(folder.contentResortCalls, 1,
                       "the first resort runs immediately")
        XCTAssertNotNil(folder.lastResortTime,
                        "the immediate path stamps the resort time")

        folder.resort()
        XCTAssertEqual(folder.contentResortCalls, 1,
                       "a resort right after the last one is throttled")
        let timer = folder.pendingResortTimer
        XCTAssertNotNil(timer, "the throttled resort schedules the 0.5s timer")

        // The measured timer block (0x1259a8) clears the pending timer
        // then re-resorts.
        let expectation = XCTestExpectation(description: "debounced resort fired")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 3.0)
        XCTAssertNil(folder.pendingResortTimer,
                     "the fired block clears the pending timer")
        XCTAssertEqual(folder.contentResortCalls, 2,
                       "the debounced resort ran through the timer")

        // An already-pending resort defers to the timer. The fired
        // resort re-stamped lastResortTime moments ago; stamp a fresh
        // one so the throttle branch is unambiguous.
        folder.lastResortTime = Date()
        folder.resort()
        folder.resort()
        XCTAssertEqual(folder.contentResortCalls, 2,
                       "a pending resort suppresses further calls until it fires")
        folder.pendingResortTimer?.invalidate()
        folder.pendingResortTimer = nil
    }

    // MARK: - setSelectedCollection: (0x140684) and the
    // will/did selection pair

    func testSetSelectedCollectionRunsTheWillDidPair() {
        let first = catalog.addFolderAtPath("/sel/a", transient: false)
        let second = catalog.addFolderAtPath("/sel/b", transient: false)

        catalog.setSelectedCollection(first)
        XCTAssertTrue(catalog.selectedCollection === first)
        XCTAssertEqual(first.didBecomeSelectedCollectionCalls, 1,
                       "the new collection becomes selected")
        XCTAssertEqual(first.willNoLongerBeSelectedCollectionCalls, 0)
        XCTAssertTrue(first.isSelectedCollection)
        XCTAssertEqual(catalog.selectedCollectionTransitionDemands, 2,
                       "the lock/disable pair before the will and the enable/unlock pair after the did")
        XCTAssertEqual(catalog.selectedCollectionUndoRegistrationCalls, 1,
                       "the undo registration records (0x140854)")
        XCTAssertEqual(catalog.selectedCollectionActionNames, ["Collection Choice"],
                       "the localized action name lands on the undo manager (0x5e7c40)")

        // A no-op: re-selecting the same collection runs nothing.
        catalog.setSelectedCollection(first)
        XCTAssertEqual(first.didBecomeSelectedCollectionCalls, 1)
        XCTAssertEqual(first.willNoLongerBeSelectedCollectionCalls, 0)
        XCTAssertEqual(catalog.selectedCollectionUndoRegistrationCalls, 1,
                       "the no-op never registers undo")

        catalog.setSelectedCollection(second)
        XCTAssertTrue(catalog.selectedCollection === second)
        XCTAssertEqual(first.willNoLongerBeSelectedCollectionCalls, 1,
                       "the old collection is told it will no longer be selected")
        XCTAssertEqual(first.didBecomeSelectedCollectionCalls, 1,
                       "the old collection does not become selected again")
        XCTAssertEqual(second.didBecomeSelectedCollectionCalls, 1)
        XCTAssertFalse(first.isSelectedCollection)
        XCTAssertTrue(second.isSelectedCollection)
        XCTAssertEqual(catalog.selectedCollectionTransitionDemands, 4)
        XCTAssertEqual(catalog.selectedCollectionUndoRegistrationCalls, 2)
        XCTAssertEqual(
            catalog.selectedCollectionActionNames,
            ["Collection Choice", "Collection Choice"])

        // Nil-ing the selection still warns the old collection.
        catalog.setSelectedCollection(nil)
        XCTAssertNil(catalog.selectedCollection)
        XCTAssertEqual(second.willNoLongerBeSelectedCollectionCalls, 1)
        XCTAssertEqual(catalog.selectedCollectionUndoRegistrationCalls, 3,
                       "the nil transition registers undo too")
    }

    // MARK: - The MODocumentContent find-family (findOrMake 0x14138c,
    // excluding-session 0x141444/0x1415f0, session 0x1416a8/0x141814)

    func testFindOrMakeFolderCollectionFindsOrCreate() {
        let existing = catalog.addFolderAtPath("/find/a", transient: false)
        XCTAssertTrue(catalog.findOrMakeFolderCollection(forPath: "/find/a") === existing,
                      "an existing collection is returned as-is")
        let made = catalog.findOrMakeFolderCollection(forPath: "/find/b")
        XCTAssertEqual(made.folderPath, "/find/b",
                        "a miss creates a collection with the path")
        XCTAssertTrue(catalog.folderCollections.contains { $0 === made },
                      "the created collection joins the registry")
        XCTAssertTrue(catalog.findOrMakeFolderCollection(forPath: "/find/b") === made)
    }

    func testFindFolderCollectionExcludingSessionFolders() {
        let sessionFolder = catalog.addFolderAtPath("/find/c", transient: false)
        sessionFolder.isSessionFolderCollection = true
        let plain = catalog.addFolderAtPath("/find/d", transient: false)

        XCTAssertNil(catalog.findFolderCollectionExcludingSessionFolders(forPath: "/find/c"),
                     "the session folder is excluded")
        XCTAssertTrue(catalog.findFolderCollectionExcludingSessionFolders(forPath: "/find/d") === plain)
        XCTAssertNil(catalog.findSessionFolderCollection(forPath: "/find/d"),
                     "the plain folder is not a session folder")
        XCTAssertTrue(catalog.findSessionFolderCollection(forPath: "/find/c") === sessionFolder)
    }

    func testFindOrMakeSessionFolderCollectionMarksTheKind() {
        let made = catalog.findOrMakeSessionFolderCollection(forPath: "/find/e")
        XCTAssertTrue(made.isSessionFolderCollection,
                      "the created collection carries the session-folder kind")
        XCTAssertTrue(catalog.findSessionFolderCollection(forPath: "/find/e") === made,
                      "the session finder sees it")
        XCTAssertNil(catalog.findFolderCollectionExcludingSessionFolders(forPath: "/find/e"),
                     "the excluding finder does not")

        let plain = catalog.findOrMakeFolderCollectionExcludingSessionFolders(forPath: "/find/e")
        XCTAssertTrue(plain !== made,
                      "a session folder at the path does not satisfy the excluding findOrMake")
        XCTAssertFalse(plain.isSessionFolderCollection)
    }

    // MARK: - The catalog awake trio and the defaults-backed import
    // family (milestone 72: 0x1ecf30..0x1ecf90, 0x1f04fc..0x1f0db0)

    func testTheCatalogAwakeTrioStampsTheTypeAndSetsUpFolders() {
        let catalog = MOCatalog(
            documentUUID: "AWAKE-CAT", context: nil)
        // The insert wake: the uuid re-stamp, the CATALOG type and
        // the setupFolders tail (0x1ecf3c).
        catalog.shouldSkipFolderUpdates = true
        catalog.awakeFromInsertWithDocumentUUID("DOC-AWAKE", rootCollectionUUID: nil)
        XCTAssertEqual(catalog.documentUUID, "DOC-AWAKE",
                       "the given document uuid re-stamps (the super row build)")
        XCTAssertEqual(catalog.documentType, 1,
                       "the catalog type lands through setDocumentType: (0x463920)")
        XCTAssertFalse(catalog.shouldSkipFolderUpdates,
                       "the setupFolders tail cleared the skip flag (0x46c7e0)")
        // The nil-uuid wake generates a fresh UUIDString.
        catalog.awakeFromInsert()
        XCTAssertNotEqual(catalog.documentUUID, "DOC-AWAKE",
                       "a nil document uuid generates a UUIDString")
        // The fetch wake: the setupFolders tail only (0x1ecf90).
        catalog.shouldSkipFolderUpdates = true
        catalog.awakeFromFetch()
        XCTAssertFalse(catalog.shouldSkipFolderUpdates,
                       "the fetch wake re-runs setupFolders")
    }

    func testTheCatalogImportFamilyReadsAndWritesTheCatalogDefaults() {
        let defaults = UserDefaults.standard
        let optionsKey = "IMPORT_COLLECTION_OPTIONS_CATALOG"
        let backupTypeKey = "IMPORT_DESTINATION_BACKUP_TYPE_CATALOG"
        let folderTypeKey = "IMPORT_DESTINATION_FOLDER_TYPE_CATALOG"
        let capturePathKey = "IMPORT_DESTINATION_CAPTURE_PATH_CATALOG"
        let tokensKey = "IMPORT_DESTINATION_SUBFOLDER_TOKENS_CATALOG"
        let originalValues: [String: Any?] = [
            optionsKey: defaults.object(forKey: optionsKey),
            backupTypeKey: defaults.object(forKey: backupTypeKey),
            folderTypeKey: defaults.object(forKey: folderTypeKey),
            capturePathKey: defaults.object(forKey: capturePathKey),
            tokensKey: defaults.object(forKey: tokensKey),
        ]
        defer {
            for (key, value) in originalValues {
                if let value = value as? NSObject {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }
        for (key, _) in originalValues {
            defaults.removeObject(forKey: key)
        }

        // The int reads: a nil object answers 0 (the shortValue on
        // nil), the raw AsNSNumber answers nil.
        XCTAssertEqual(catalog.importCollectionOptions, 0,
                       "the unset key answers 0 (0x1f04fc)")
        XCTAssertNil(catalog.importCollectionOptionsAsNSNumber,
                     "the raw defaults object is nil when unset")
        XCTAssertEqual(catalog.importDestinationBackupType, 0)
        XCTAssertEqual(catalog.importDestinationFolderType, 0)
        XCTAssertNil(catalog.importDestinationCapturePath)

        // The int store: the numberWithShort wrap round-trips.
        catalog.setImportCollectionOptions(2)
        XCTAssertEqual(catalog.importCollectionOptions, 2,
                       "the KVO-bracketed store round-trips through the defaults")
        XCTAssertEqual(catalog.importCollectionOptionsAsNSNumber, 2 as NSNumber)
        catalog.setImportDestinationBackupType(1)
        XCTAssertEqual(catalog.importDestinationBackupType, 1)
        catalog.setImportDestinationFolderTypeAsNSNumber(2 as NSNumber)
        XCTAssertEqual(catalog.importDestinationFolderType, 2,
                       "the AsNSNumber setter forwards the shortValue (0x1f0980)")

        // The string store: setObject: round-trips; nil REMOVES.
        catalog.setImportDestinationCapturePath("/imp/capture")
        XCTAssertEqual(catalog.importDestinationCapturePath, "/imp/capture")
        catalog.setImportDestinationCapturePath(nil)
        XCTAssertNil(catalog.importDestinationCapturePath,
                     "a nil object removes the entry (setObject:nil)")

        // The subfolder tokens: the seeded folder type answers the
        // array; the folder types 3/4 answer the EMPTY ARRAY constant
        // and the setter SKIPS the write (0x1f0d2c/0x1f0db0).
        catalog.setImportDestinationSubfolderTokens(["Image Date"])
        XCTAssertEqual(catalog.importDestinationSubfolderTokens, ["Image Date"])
        catalog.setImportDestinationFolderType(3)
        XCTAssertEqual(catalog.importDestinationSubfolderTokens, [],
                       "the managed folder type answers the empty-array constant (__NSArray0)")
        catalog.setImportDestinationSubfolderTokens(["Image Date"])
        XCTAssertEqual(
            defaults.stringArray(forKey: tokensKey), ["Image Date"],
            "the 3/4 branch never overwrites the stored tokens (the write skips)")
        XCTAssertEqual(catalog.importDestinationSubfolderTokens, [],
                       "the read keeps answering the constant while the type is 3")
        catalog.setImportDestinationFolderType(4)
        XCTAssertEqual(catalog.importDestinationSubfolderTokens, [],
                       "the type 4 answers the constant too")
        catalog.setImportDestinationFolderType(0)
        XCTAssertEqual(catalog.importDestinationSubfolderTokens, ["Image Date"],
                       "the other types read the stored array")
    }

    func testRecursivelyReinitializeContentRunsTheMeasuredTail() {
        let parent = catalog.addFolderAtPath("/a", transient: true)
        let child = catalog.addFolderAtPath("/a/b", transient: true)
        child.parent = parent
        parent.children.append(child)
        child.sortOrder = SortIDs.manualSortID
        child.includesChildContents = true
        child.children.append(catalog.addFolderAtPath("/a/b/c", transient: true))

        parent.recursivelyReinitializeContent()
        XCTAssertEqual(parent.invalidateMetadataStatisticsCalls, 1)
        XCTAssertEqual(child.invalidateMetadataStatisticsCalls, 1,
                       "every collection in the walk invalidates its statistics")
        XCTAssertEqual(child.sortOrder, SortIDs.defaultSortID,
                       "the measured tail resets the sorting")
    }

    func testSortIDsDefaultSortIDFollowsThePreference() throws {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "BrowserDefaultCollectionSortAscending")
        defer {
            defaults.set(original, forKey: "BrowserDefaultCollectionSortAscending")
        }

        defaults.set(true, forKey: "BrowserDefaultCollectionSortAscending")
        XCTAssertEqual(SortIDs.defaultSortID, "ascending")
        defaults.set(false, forKey: "BrowserDefaultCollectionSortAscending")
        XCTAssertEqual(SortIDs.defaultSortID, "descending")
    }

    // MARK: - the awake family (0x11e8e4 / 0x11e8f0 / 0x11e9c0) and
    // isSelectedCollection (0x11f2f4)

    func testAwakeFromInsertStampsAndSorts() {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        folder.owningDocument = catalog

        folder.awakeFromInsert()
        XCTAssertEqual(folder.sortOrder, SortIDs.defaultSortID,
                       "the default sort id lands through setSortOrder:")
        XCTAssertNotNil(folder.dateCreated)
        XCTAssertNotNil(folder.dateModified)
        XCTAssertEqual(folder.didBecomeSelectedCollectionCalls, 0,
                       "an unselected collection does not become it")
    }

    func testAwakeFromInsertOnASelectedCollectionBecomesIt() {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        folder.owningDocument = catalog
        catalog.selectedCollection = folder

        folder.awakeFromInsert()
        XCTAssertTrue(folder.isSelectedCollection)
        XCTAssertEqual(folder.didBecomeSelectedCollectionCalls, 1)
    }

    func testAwakeFromFetchSortsPlainCollectionsOnly() {
        // A plain collection: the fetched children end sorted by
        // collectionIndex (the measured setSorting law).
        let plain = MOCollection(uuid: UUID().uuidString, context: context)
        plain.owningDocument = catalog
        let a = MOCatalogFolderCollection(uuid: UUID().uuidString, context: context)
        a.collectionIndex = 5
        let b = MOCatalogFolderCollection(uuid: UUID().uuidString, context: context)
        b.collectionIndex = 2
        plain.children = [a, b]
        plain.awakeFromFetch()
        XCTAssertEqual(plain.children.map(\.collectionIndex), [2, 5])

        // A folder collection: the measured kindOf gate skips the sort.
        let folderCollection = catalog.addFolderAtPath("/v", transient: true)
        let c = MOCatalogFolderCollection(uuid: UUID().uuidString, context: context)
        c.collectionIndex = 5
        let d = MOCatalogFolderCollection(uuid: UUID().uuidString, context: context)
        d.collectionIndex = 2
        folderCollection.children = [c, d]
        folderCollection.awakeFromFetch()
        XCTAssertEqual(folderCollection.children.map(\.collectionIndex), [5, 2],
                       "the folder collection sorts its children in loadChildren")
    }

    // MARK: - syncWithFSPath (0x142924 / the empty 0x11d8d8 override)
    // and FSContentsDidChange (0x142b2c)

    func testSyncWithFSPathFollowsTheWatchedDescriptor() throws {
        // fcntl(F_GETPATH) reports the kernel's true path, so the
        // fixture roots under the symlink-resolved temporary directory.
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .resolvingSymlinksInPath().path
        let base = root + "/c1-fs-path-\(UUID().uuidString)"
        let moved = base + "-moved"
        try FileManager.default.createDirectory(
            atPath: base, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(atPath: moved)
            try? FileManager.default.removeItem(atPath: base)
        }
        let fd = open(base, O_EVTONLY)
        XCTAssertNotEqual(fd, -1, "the watched descriptor opens")
        defer { close(fd) }

        let folder = MOFolderCollection(uuid: UUID().uuidString, context: context)
        folder.folderPath = base
        folder.watchedFileDescriptor = fd
        try FileManager.default.moveItem(atPath: base, toPath: moved)

        folder.syncWithFSPath()
        // fcntl(F_GETPATH) reports the kernel's true path (the /private
        // prefix under macOS's /var firmlink), so the assertion rides
        // on the rename itself - the follow, not the spelling.
        XCTAssertNotEqual(folder.folderPath, base,
                          "the folder left its original path")
        XCTAssertTrue(folder.folderPath?.hasSuffix("-moved") ?? false,
                      "fcntl(F_GETPATH) reports the descriptor's new point - the rename-follow law")
    }

    func testSyncWithFSPathIsEmptyOnCatalogFolderCollections() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .resolvingSymlinksInPath().path
        let base = root + "/c1-fs-catalog-\(UUID().uuidString)"
        let moved = base + "-moved"
        try FileManager.default.createDirectory(
            atPath: base, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(atPath: moved)
            try? FileManager.default.removeItem(atPath: base)
        }
        let fd = open(base, O_EVTONLY)
        XCTAssertNotEqual(fd, -1)
        defer { close(fd) }

        let folder = catalog.addFolderAtPath(base, transient: false)
        folder.watchedFileDescriptor = fd
        try FileManager.default.moveItem(atPath: base, toPath: moved)

        folder.syncWithFSPath()
        XCTAssertEqual(folder.folderPath, base,
                       "the measured catalog override is EMPTY - no descriptor re-point")
    }

    func testFSContentsDidChangeDebouncesWithoutATypeSixActivity() {
        let folder = MOFolderCollection(uuid: UUID().uuidString, context: context)
        folder.folderPath = nil
        folder.fsContentsDidChange()
        XCTAssertEqual(folder.fsContentsDidChangeCalls, 1)
        // Without a type-6 activity the sync debounces (1.0s perform);
        // nothing syncs immediately. The pending perform is canceled
        // here to keep the suite clean.
        NSObject.cancelPreviousPerformRequests(
            withTarget: folder, selector: #selector(folder.syncWithFSContents), object: nil)
    }

    // MARK: - FSFolderDidChange: (0x142d54)

    func testFSFolderDidChangeReactsOnlyToItsOwnPath() {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        folder.owningDocument = catalog

        let other = Notification(
            name: .init("POFolderDidChangeNotif"), object: nil,
            userInfo: [Notification.Name.poFolderDidChangeNotifFoldersListKey: ["/Volumes/other"]])
        folder.fsFolderDidChange(other)
        XCTAssertEqual(folder.fsContentsDidChangeCalls, 0,
                       "a foreign path list does not reach the collection")

        let own = Notification(
            name: .init("POFolderDidChangeNotif"), object: nil,
            userInfo: [Notification.Name.poFolderDidChangeNotifFoldersListKey: ["/Volumes/A/x"]])
        folder.fsFolderDidChange(own)
        XCTAssertEqual(folder.fsContentsDidChangeCalls, 1,
                       "the collection's own path in the list drives the reaction")
    }

    // MARK: - filter (0x11db0c / 0x12a260) and unfilter (0x11daf8 /
    // 0x12a0fc)

    func testUnfilterIsTheTrashedGate() throws {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)
        let predicate = try XCTUnwrap(folder.unfilter(),
                                      "the catalog unfilter always provides the gate")
        XCTAssertTrue(predicate.evaluate(with: ["isTrashed": 0]),
                      "an untrashed entry passes")
        XCTAssertTrue(predicate.evaluate(with: [:]),
                      "a missing isTrashed key passes (the NULL arm)")
        XCTAssertFalse(predicate.evaluate(with: ["isTrashed": 1]),
                        "a trashed entry is filtered out")
    }

    func testFilterCombinesTheSuperFilterWithTheUnfilter() throws {
        let folder = catalog.addFolderAtPath("/Volumes/A/x", transient: false)

        // Without a search contribution the super filter is nil, so
        // the catalog filter falls back to the unfilter gate alone.
        let plain = try XCTUnwrap(folder.filter())
        XCTAssertFalse(plain.evaluate(with: ["isTrashed": 1]))

        // A search predicate AND-combines with the unfilter gate.
        folder.searchPredicate = NSPredicate(format: "rating >= 3")
        let combined = try XCTUnwrap(folder.filter())
        XCTAssertTrue(
            combined.evaluate(with: ["isTrashed": 0, "rating": 5]),
            "both arms pass")
        XCTAssertFalse(
            combined.evaluate(with: ["isTrashed": 0, "rating": 1]),
            "the search arm rejects")
        XCTAssertFalse(
            combined.evaluate(with: ["isTrashed": 1, "rating": 5]),
            "the trashed arm rejects")
    }

    func testBaseUnfilterIsNilForNonVariantCollections() throws {
        let plain = MOCollection(uuid: UUID().uuidString, context: context)
        XCTAssertNil(plain.unfilter(),
                     "a non-variant-based collection has no unfilter")
        XCTAssertNil(plain.filter(),
                      "without a search contribution the base filter is nil")

        plain.searchPredicate = NSPredicate(format: "rating >= 3")
        let searched = try XCTUnwrap(plain.filter(),
                                     "the search contribution stands alone")
        XCTAssertTrue(searched.evaluate(with: ["rating": 4]))

        plain.isVariantBased = true
        let projectScoped = try XCTUnwrap(plain.unfilter())
        XCTAssertTrue(
            projectScoped.evaluate(with: ["isInsideCatalog": 1, "isTrashed": 0]))
        XCTAssertFalse(
            projectScoped.evaluate(with: ["isInsideCatalog": 0, "isTrashed": 0]),
            "the project scope rejects outside entries")
    }
}
