import Foundation

/// The measured MOCatalogFolderCollection (AppCoreShared 0x11cdd0..0x11e19c):
/// the catalog's folder collection - the link between a library folder and
/// the in-memory directory graph. The measured surface ported here: the
/// directory-node/children-loaded accessors, visibleParent, notifyParentOf,
/// setFolderPath: and the transient bookkeeping.
public final class MOCatalogFolderCollection: MOFolderCollection {
    /// Measured collectionDirectoryNode (0x11e144)/setCollectionDirectoryNode:
    /// (0x11e154): the node of the PODirectoryTree this collection mirrors.
    public var collectionDirectoryNode: PODirectoryNode?
    /// Measured childrenLoaded (0x11e168)/setChildrenLoaded: (0x11e178) and
    /// loadingChildren (0x11e188)/setLoadingChildren: (0x11e198): the
    /// lazy-loading flags.
    public var childrenLoaded = false
    public var loadingChildren = false
    /// The absolute filesystem path of the folder. The original keeps this as
    /// a Core Data attribute (the selector has no setter in the binary - it
    /// is maintained through the generic machinery); the creation paths of
    /// the hierarchy family assign it the created folder's path.
    public var absolutePath: String?
    /// Measured setAddedByUser: (insertNode:into:transientOnly: 0x1ede88):
    /// set when a leaf collection stops being transient outside a
    /// transient-only graft.
    public var addedByUser = false
    /// The owning catalog. The original resolves sibling folder collections
    /// through its managed object context's PathLocation fetch
    /// (folderCollectionsForPath: 0x16dc24); the port keeps the catalog's
    /// own registry and reaches it through this back-reference.
    public weak var catalog: MOCatalog?

    /// Measured MOCatalogFolderCollection visibleParent (0x11ce48): with the
    /// ShowsFoldersHierarchy preference on, the immediate parent; otherwise
    /// the nearest ancestor that is NOT transient (possibly nil).
    public var visibleParent: CollectionBase? {
        guard let immediate = parent else { return nil }
        if UserDefaults.standard.bool(forKey: "ShowsFoldersHierarchy") {
            return immediate
        }
        var current: CollectionBase? = immediate
        while let stepping = current, stepping.isTransient {
            current = stepping.parent
        }
        return current
    }

    /// Measured MOCatalogFolderCollection notifyParentOf: (0x11cef0): a
    /// willChange/didChange pair on the visible parent's "children" key -
    /// the KVO pair announces the child list even though nothing changed
    /// between the calls.
    public func notifyParentOf() {
        guard let parent = visibleParent else { return }
        parent.willChangeValue(forKey: "children")
        parent.didChangeValue(forKey: "children")
    }

    /// Measured MOCatalogFolderCollection setFolderPath: (0x11d8dc): an
    /// unchanged path is a no-op; a path another folder collection already
    /// claims is logged as a conflict; an existing folder stops its
    /// filesystem observation first; the store then goes through the base
    /// setFolderPath:andClearImages:NO path.
    public func setFolderPath(_ newPath: String) {
        if folderPath == newPath { return }
        if let other = catalog?.folderCollections.first(where: {
            $0 !== self && $0.folderPath == newPath
        }) {
            // The measured original logs the duplicate through the shared
            // logger (0x11da04); the port mirrors it as a console line.
            print(
                "[MOCatalogFolderCollection] Folder path \(newPath) is already used by "
                    + "\(other.name ?? other.uuid)")
        }
        if folderPath != nil {
            stopObservingFS()
        }
        updateWithFolderPath(newPath, clear: false, synchronizeFS: false)
        absolutePath = newPath
    }
}

/// The measured MOCatalog folder-hierarchy family (AppCoreShared
/// 0x1ecff4..0x1ee2f4 and 0x1eea1c..0x1eec80): the catalog builds the
/// library's folder structure from filesystem paths, keeping every folder
/// collection linked to a PODirectoryTree node.
public class MOCatalog: SessionBase {
    /// The catalog's root collection; the measured
    /// loadCatalogFolderHierarchyForPath: (0x1ee0dc) matches it by an
    /// absolutePath of "/".
    public private(set) var rootCollection: MOCatalogFolderCollection
    /// Every folder collection of the catalog (the original's collections
    /// relationship, enumerated REVERSED by the load family).
    public private(set) var folderCollections: [MOCatalogFolderCollection] = []
    /// The measured import cache (addImagesToFolder: 0x1ecff4 reads the
    /// catalog's path-keyed image dictionary): images imported at a path,
    /// whose variants join the folder collection at that path.
    public var imagesForPath: [String: [ImageBase]] = [:]

    public init(documentUUID: String, context: ObjectContext?) {
        self.rootCollection = MOCatalogFolderCollection(
            uuid: UUID().uuidString, context: context)
        super.init(documentUUID: documentUUID, type: 1, context: context)
        rootCollection.catalog = self
        // The root collection's path invariant is the one the load family
        // measures: its absolutePath matches the tree root's "/".
        rootCollection.folderPath = "/"
        rootCollection.absolutePath = "/"
        folderCollections.append(rootCollection)
    }

    /// Measured addImagesToFolder: (0x1ecff4): the folder's absolute path is
    /// looked up in the import cache and every cached image's variants join
    /// the collection.
    public func addImagesToFolder(_ collection: MOCatalogFolderCollection) {
        guard let path = collection.absolutePath else { return }
        let images = imagesForPath[path] ?? []
        guard !images.isEmpty else { return }
        collection.memberImageUUIDs.formUnion(images.map { $0.imageUUID })
        collection.memberVariantUUIDs.formUnion(
            images.flatMap { $0.variants.map { $0.variantUUID } })
    }

    /// Measured notifyParentOf: (0x1ed404): the catalog forwards to the
    /// collection's own notification law.
    public func notifyParentOf(_ collection: MOCatalogFolderCollection) {
        collection.notifyParentOf()
    }

    /// Measured addFolderAtPath:transient: (0x1ed17c): finds the FIRST
    /// registered folder collection already claiming the path, or creates
    /// one named after the path's last component under the root collection
    /// (the factory's root insertion is then undone - the family re-parents
    /// explicitly); the new collection stores the path; a non-transient
    /// create is made persistable. NSParameterAssert(path) is line 79 of
    /// the original MOCatalog.m.
    @discardableResult
    public func addFolderAtPath(
        _ path: String, transient: Bool
    ) -> MOCatalogFolderCollection {
        if let existing = folderCollections.first(where: { $0.folderPath == path }) {
            if !transient {
                existing.makePersistable()
            }
            return existing
        }
        let collection = MOCatalogFolderCollection(
            uuid: UUID().uuidString, context: managedObjectContext)
        collection.catalog = self
        collection.name = (path as NSString).lastPathComponent
        collection.collectionType = 0
        // The measured factory +[MOCatalogFolderCollection
        // collectionWithName:parent:transient:] adds the new collection to
        // the parent's children; addFolderAtPath: then removes it from the
        // root's children because the family re-parents explicitly.
        rootCollection.children = rootCollection.children.filter { $0 !== collection }
        collection.parent = rootCollection
        if transient {
            collection.addStates(0x40)
        }
        collection.setFolderPath(path)
        folderCollections.append(collection)
        if !transient {
            collection.makePersistable()
        }
        return collection
    }

    /// Measured createChildrenOfFolder:usingPath: (0x1ed450): walks the
    /// path's components under the folder collection - every component
    /// extends the current collection's absolute path and becomes a folder
    /// collection (TRANSIENT except for the last component), the current
    /// collection's children list absorbs it (identity-removed from its old
    /// parent when it was not already contained), the parent's directory
    /// tree gains the child node and the new collection stores it, the
    /// folder's images join, and only the LAST component notifies the
    /// parent.
    public func createChildrenOfFolder(
        _ folder: MOCatalogFolderCollection, usingPath path: String
    ) {
        let components = (path as NSString).pathComponents
        var current = folder
        for component in components {
            let isLast = component.isEqualToPathComponent(
                components.last ?? "")
            current.childrenLoaded = true
            let newPath = ((current.absolutePath ?? "")
                as NSString).appendingPathComponent(component)
            let newFolder = addFolderAtPath(newPath, transient: !isLast)
            newFolder.childrenLoaded = true
            current.childrenLoaded = true
            if !current.children.contains(where: { $0 === newFolder }) {
                newFolder.parent?.children.removeAll { $0 === newFolder }
                current.children.append(newFolder)
            }
            let directoryNode = current.collectionDirectoryNode
            _ = directoryNode?.emplaceChild(newPath, directoryInfo: nil)
            let foundNode = directoryNode?.findNodeForPath(newPath, caseSensitive: false)
            newFolder.collectionDirectoryNode = foundNode
            addImagesToFolder(newFolder)
            current.childrenLoaded = true
            newFolder.childrenLoaded = true
            if isLast {
                notifyParentOf(newFolder)
            }
            current = newFolder
        }
    }

    /// Measured findNode:inCollection: (0x1edaa8): the first DIRECT child
    /// whose absolute path equals the node's path case-insensitively.
    public func findNode(
        _ node: PODirectoryNode, inCollection collection: MOCatalogFolderCollection
    ) -> MOCatalogFolderCollection? {
        guard let nodePath = node.path else { return nil }
        for child in collection.children {
            guard let folder = child as? MOCatalogFolderCollection else { continue }
            if folder.absolutePath?.isEqualToPathComponent(nodePath) == true {
                return folder
            }
        }
        return nil
    }

    /// Measured createCollectionForNode:inCollection:transient:
    /// (0x1edc20): a folder collection for the node's path (the transient
    /// flag as passed), marked children-loaded, re-parented onto the given
    /// collection, linked to a fresh child node of the collection's
    /// directory tree, and fed its images.
    @discardableResult
    public func createCollectionForNode(
        _ node: PODirectoryNode,
        inCollection collection: MOCatalogFolderCollection,
        transient: Bool
    ) -> MOCatalogFolderCollection {
        let nodePath = node.path ?? ""
        let folder = addFolderAtPath(nodePath, transient: transient)
        folder.childrenLoaded = true
        // The measured setParent: (0x1edc8c) is the Core Data RELATIONSHIP
        // write, whose inverse keeps the parent's children consistent - the
        // port maintains that inverse explicitly.
        folder.parent = collection
        if !collection.children.contains(where: { $0 === folder }) {
            collection.children.append(folder)
        }
        if let directoryNode = collection.collectionDirectoryNode {
            let child = directoryNode.emplaceChild(nodePath, directoryInfo: nil)
            folder.collectionDirectoryNode = child
        }
        addImagesToFolder(folder)
        return folder
    }

    /// Measured insertNode:into:transientOnly: (0x1edd10): loads the
    /// collection's children, finds (or transiently creates) the folder
    /// collection for the node, then either persists a LEAF (a transient
    /// leaf outside a transient-only graft additionally becomes
    /// addedByUser and persistable) and feeds its images - returning YES -
    /// or recurses into every child node, ANDing the results.
    @discardableResult
    public func insertNode(
        _ node: PODirectoryNode,
        into collection: MOCatalogFolderCollection,
        transientOnly: Bool
    ) -> Bool {
        loadChildren(of: collection)
        var folder = findNode(node, inCollection: collection)
        if folder == nil {
            folder = createCollectionForNode(
                node, inCollection: collection, transient: true)
        }
        guard let folder = folder else { return false }
        let childNodes = node.children
        if childNodes.isEmpty {
            if folder.isTransient && !transientOnly {
                folder.addedByUser = true
                folder.makePersistable()
            }
            addImagesToFolder(folder)
            return true
        }
        var result = true
        for child in childNodes {
            result = result && insertNode(child, into: folder, transientOnly: transientOnly)
        }
        return result
    }

    /// Measured _loadCatalogFolderHierarchyForNode:collection:
    /// (0x1edf14): nil guards, then a childless node reports YES without
    /// touching anything; otherwise the node's own collection must exist
    /// among the collection's children (findNode:inCollection:) - a missing
    /// one reports NO - and every child node inserts into it, ANDed.
    public func loadCatalogFolderHierarchy(
        forNode node: PODirectoryNode?, collection: MOCatalogFolderCollection?
    ) -> Bool {
        guard let node = node, let collection = collection else { return false }
        loadChildren(of: collection)
        if node.children.isEmpty { return true }
        guard let own = findNode(node, inCollection: collection) else { return false }
        var result = true
        for child in node.children {
            result = result && insertNode(child, into: own, transientOnly: false)
        }
        return result
    }

    /// Measured _createDirectoryTrees: (0x1eea1c): one fresh directory tree
    /// gets every path (case-insensitive, creating); the /Volumes node is
    /// looked up and its child PRUNED from the root's children; the result
    /// is the ROOT node followed by the /Volumes node's children.
    public func createDirectoryTrees(_ paths: Set<String>) -> [PODirectoryNode] {
        let tree = PODirectoryTree()
        for path in paths {
            _ = tree.getOrMakeDirectoryNode(forDirectoryPath: path, caseSensitive: false)
        }
        let volumesNode = tree.getDirectoryNode(
            forDirectoryPath: "/Volumes", caseSensitive: false)
        let rootNode = tree.getDirectoryNode(forDirectoryPath: "/", caseSensitive: false)
        if let rootNode = rootNode,
           let volumesChild = rootNode.findNodeForPath("/Volumes", caseSensitive: false) {
            rootNode.removeChild(volumesChild)
        }
        var result: [PODirectoryNode] = []
        if let rootNode = rootNode {
            result.append(rootNode)
        }
        for volumeChild in volumesNode?.children ?? [] {
            result.append(volumeChild)
        }
        return result
    }

    /// Measured loadCatalogFolderHierarchyForPath: (0x1ee0dc): the
    /// directory tree of the single path (the first of the created trees)
    /// is loaded into the catalog's collection whose absolute path equals
    /// the tree root's path case-insensitively - the collections are
    /// walked REVERSED and the first match takes the tree root's FIRST
    /// CHILD.
    public func loadCatalogFolderHierarchy(forPath path: String) -> Bool {
        let trees = createDirectoryTrees([path])
        guard let treeRoot = trees.first, let rootPath = treeRoot.path else {
            return false
        }
        let rootPathLower = rootPath.lowercased()
        for collection in folderCollections.reversed() {
            if collection.absolutePath?.lowercased() == rootPathLower {
                guard let firstChild = treeRoot.children.first else { return false }
                return loadCatalogFolderHierarchy(forNode: firstChild, collection: collection)
            }
        }
        return false
    }

    /// Measured insertPath:into: (0x1ed764): the path is made relative to
    /// the collection's absolute path (a path with the "/" prefix must
    /// carry the collection's path as its prefix; a relative path must
    /// start with the collection's last path component); an EMPTY relative
    /// remainder persists the collection itself and feeds its images; a
    /// real remainder first recurses into every child collection (the
    /// first hit wins) and falls back to createChildrenOfFolder - with
    /// unloaded children the family creates directly.
    @discardableResult
    public func insertPath(_ path: String, into collection: MOCatalogFolderCollection) -> Bool {
        guard let absolutePath = collection.absolutePath else { return false }
        var remainder: String
        if path.hasPathPrefix("/") {
            guard path.hasPathPrefix(absolutePath) else { return false }
            remainder = String(path.dropFirst(absolutePath.count))
        } else {
            let pathComponents = (path as NSString).pathComponents
            guard let first = pathComponents.first else { return false }
            let absoluteComponents = (absolutePath as NSString).pathComponents
            guard let last = absoluteComponents.last,
                  first.isEqualToPathComponent(last) else { return false }
            remainder = String(path.dropFirst((absolutePath as NSString).lastPathComponent.count))
        }
        if !remainder.isEmpty && remainder.first == "/" {
            remainder = String(remainder.dropFirst())
        }
        if remainder.isEmpty {
            if collection.isTransient {
                collection.makePersistable()
            }
            addImagesToFolder(collection)
            notifyParentOf(collection)
            return true
        }
        if collection.childrenLoaded {
            for child in collection.children {
                if let folder = child as? MOCatalogFolderCollection,
                   insertPath(remainder, into: folder) {
                    return true
                }
            }
            createChildrenOfFolder(collection, usingPath: remainder)
            return true
        }
        createChildrenOfFolder(collection, usingPath: remainder)
        return true
    }

    /// The measured children lazy-load hook (MOCatalogFolderCollection
    /// loadChildren 0x11d358 drives the on-demand folder population); the
    /// port marks the flags - the disk-scan population belongs to the
    /// FS-observation surface.
    private func loadChildren(of collection: MOCatalogFolderCollection) {
        collection.loadingChildren = true
        collection.childrenLoaded = true
        collection.loadingChildren = false
    }
}
