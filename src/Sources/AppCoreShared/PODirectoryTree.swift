import Foundation

/// The measured NSString(PathProperties) helpers the directory tree uses
/// (AppCoreShared 0x1a7cc4 / 0x1a7ce0). The rest of the original category
/// (isDescendantOf:, makeUniqueFileName, the visible-children listings)
/// depends on the display-name manager and stays unported.
extension String {
    /// Measured -[NSString(PathProperties) isEqualToPathComponent:]
    /// (0x1a7cc4): a plain case-INSENSITIVE whole-string compare.
    public func isEqualToPathComponent(_ other: String) -> Bool {
        caseInsensitiveCompare(other) == .orderedSame
    }

    /// Measured -[NSString(PathProperties) hasPathPrefix:] (0x1a7ce0): an
    /// empty prefix matches, a shorter receiver does not, and otherwise the
    /// receiver's first prefix.count characters must equal the prefix under
    /// the anchored + case-insensitive compare (options 5).
    public func hasPathPrefix(_ prefix: String) -> Bool {
        if prefix.isEmpty { return true }
        if count < prefix.count { return false }
        let range = startIndex..<index(startIndex, offsetBy: prefix.count)
        return compare(prefix, options: [.anchored, .caseInsensitive], range: range)
            == .orderedSame
    }

    /// Measured -[NSString(PathProperties) isDirectoryPath]
    /// (0x1a6504): [[NSFileManager defaultManager]
    /// fileExistsAtPath:self isDirectory:&isDir] && isDir - the
    /// path exists on disk AND is a directory.
    public var isDirectoryPath: Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(
            atPath: self, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
    }
}

/// The original's PODirectoryInfo (AppCoreShared 0x1ecda0..0x1ece34): a
/// directory's cached attributes. Layout: the six BOOL bytes isSymlink@0x8,
/// isReadable@0x9, isWritable@0xa, isExecutable@0xb, isUserVisible@0xc,
/// childrenHaveBeenSynced@0xd, then name@0x10, path@0x18, icon@0x20.
public final class PODirectoryInfo: NSObject, NSCopying {
    public var isSymlink = false
    public var isReadable = false
    public var isWritable = false
    public var isExecutable = false
    public var isUserVisible = false
    public var childrenHaveBeenSynced = false
    public var name: String?
    public var path: String?
    public var icon: AnyObject?

    /// Measured +directoryInfoWithName:path:icon: (0x1eca18): the plain
    /// factory - not a symlink, readable/writable/executable/user-visible
    /// all YES, childrenHaveBeenSynced NO.
    public static func directoryInfo(
        name: String?, path: String?, icon: AnyObject?
    ) -> PODirectoryInfo {
        let info = PODirectoryInfo()
        info.name = name
        info.path = path
        info.isSymlink = false
        info.isReadable = true
        info.isWritable = true
        info.isExecutable = true
        info.isUserVisible = true
        info.icon = icon
        info.childrenHaveBeenSynced = false
        return info
    }

    /// Measured +directoryInfoWithName:path:attributes:icon: (0x1ec838):
    /// the symlink flag compares the attribute dictionary's file type
    /// against the symbolic-link constant, and the four permission flags
    /// read the custom string keys "isReadable", "isWritable",
    /// "isExecutable" and "isUserVisible" through boolValue (a missing key
    /// means NO).
    public static func directoryInfo(
        name: String?, path: String?, attributes: [String: Any]?, icon: AnyObject?
    ) -> PODirectoryInfo {
        let info = PODirectoryInfo()
        info.name = name
        info.path = path
        let type = (attributes?[FileAttributeKey.type.rawValue] as? String)
        info.isSymlink = type == FileAttributeType.typeSymbolicLink.rawValue
        info.isReadable = (attributes?["isReadable"] as? NSNumber)?.boolValue ?? false
        info.isWritable = (attributes?["isWritable"] as? NSNumber)?.boolValue ?? false
        info.isExecutable = (attributes?["isExecutable"] as? NSNumber)?.boolValue ?? false
        info.isUserVisible = (attributes?["isUserVisible"] as? NSNumber)?.boolValue ?? false
        info.icon = icon
        info.childrenHaveBeenSynced = false
        return info
    }

    /// Measured copyWithZone: (0x1ecb04): a fresh instance copies all six
    /// flags, the name, the path, the icon (by reference) and the sync flag.
    public func copy(with zone: NSZone? = nil) -> Any {
        let info = PODirectoryInfo()
        info.isSymlink = isSymlink
        info.isReadable = isReadable
        info.isWritable = isWritable
        info.isExecutable = isExecutable
        info.isUserVisible = isUserVisible
        info.name = name
        info.path = path
        info.icon = icon
        info.childrenHaveBeenSynced = childrenHaveBeenSynced
        return info
    }

    /// Measured isEqual: (0x1ecc2c): the same class, the six flags equal
    /// and the paths equal through isEqualToString: - a nil path on either
    /// side means NOT equal. The name and the icon are NOT compared, and
    /// the original does not override hash.
    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? PODirectoryInfo else { return false }
        guard isSymlink == other.isSymlink,
              isExecutable == other.isExecutable,
              isReadable == other.isReadable,
              isWritable == other.isWritable,
              isUserVisible == other.isUserVisible,
              childrenHaveBeenSynced == other.childrenHaveBeenSynced else {
            return false
        }
        guard let ownPath = path, let otherPath = other.path else { return false }
        return ownPath == otherPath
    }
}

/// The original's PODirectoryNode (AppCoreShared 0x242b94..0x243b90): a
/// node of the in-memory directory graph. Layout: path@0x8 (copied on
/// init), children@0x10 (a fresh empty array), parent@0x18
/// (unsafe_unretained - weak here), directoryInfo@0x20 (retained).
public final class PODirectoryNode: NSObject {
    public private(set) var path: String?
    public private(set) var children: [PODirectoryNode]
    /// The original stores the parent unsafe_unretained (the raw store at
    /// 0x242d10 and the assign-style setter at 0x243b5c); weak keeps the
    /// same lifetime behavior without the dangling risk.
    public weak var parent: PODirectoryNode?
    public var directoryInfo: PODirectoryInfo?

    /// Measured initWithPath:parent:directoryInfo: (0x242c8c): the path is
    /// copied, the parent stored without retaining, the directoryInfo
    /// retained and the children start as a fresh empty array.
    public init(path: String?, parent: PODirectoryNode?, directoryInfo: PODirectoryInfo?) {
        self.path = path
        self.children = []
        self.parent = parent
        self.directoryInfo = directoryInfo
        super.init()
    }

    /// Measured +directoryRootNode (0x242b94): a node at "/" with a plain
    /// directory info named "/", no parent and no icon.
    public static func directoryRootNode() -> PODirectoryNode {
        let info = PODirectoryInfo.directoryInfo(name: "/", path: "/", icon: nil)
        return PODirectoryNode(path: "/", parent: nil, directoryInfo: info)
    }

    /// Measured +directoryNodeWithPath:parent:directoryInfo:
    /// (0x242c04): alloc + initWithPath:parent:directoryInfo:.
    public static func directoryNode(
        path: String?, parent: PODirectoryNode?, directoryInfo: PODirectoryInfo?
    ) -> PODirectoryNode {
        PODirectoryNode(path: path, parent: parent, directoryInfo: directoryInfo)
    }

    /// Measured addChild: (0x242e94): the child is appended to the current
    /// children array (a new array through arrayByAddingObject:). The
    /// original NSParameterAsserts a non-nil child (line 55) - the port's
    /// parameter is non-optional. The child's parent pointer is NOT
    /// updated here.
    public func addChild(_ child: PODirectoryNode) {
        children = children + [child]
    }

    /// Measured removeChild: (0x242f98): the children are filtered through
    /// a predicate block that compares POINTERS (0x243110), so removal is
    /// by identity - an equal-path sibling survives. The original
    /// NSParameterAsserts a non-nil child (line 61).
    public func removeChild(_ child: PODirectoryNode) {
        children = children.filter { $0 !== child }
    }

    /// Measured emplaceChild:directoryInfo: (0x242d70): a new node is built
    /// through the class factory with self as the parent, added as a child
    /// and returned. The original NSParameterAsserts a non-nil
    /// directoryPath (line 43).
    @discardableResult
    public func emplaceChild(
        _ directoryPath: String, directoryInfo: PODirectoryInfo?
    ) -> PODirectoryNode {
        let node = PODirectoryNode.directoryNode(
            path: directoryPath, parent: self, directoryInfo: directoryInfo)
        addChild(node)
        return node
    }

    /// Measured emplaceNode: (0x243b30): the recalculate variant with the
    /// flag forced to YES.
    @discardableResult
    public func emplaceNode(_ node: PODirectoryNode) -> PODirectoryNode {
        emplaceNode(node, recalculateChildPaths: true)
    }

    /// Measured emplaceNode:recalculateChildPaths: (0x2438c0): grafts a
    /// COPY of the node under self - the copy's path is self's path plus
    /// the node's last path component ("%@/%@", 0x5e6fe0) and its info is
    /// nil - then moves the node's children under the copy: with
    /// recalculation each child is emplaced again (fresh paths), without it
    /// the children are appended as-is, keeping their original paths. A
    /// child identical to self is skipped.
    @discardableResult
    public func emplaceNode(
        _ node: PODirectoryNode, recalculateChildPaths: Bool
    ) -> PODirectoryNode {
        let basePath = path.map { "\($0)" } ?? "(null)"
        let lastComponent = node.path.map { ("\($0)" as NSString).lastPathComponent }
            ?? "(null)"
        let newNode = PODirectoryNode.directoryNode(
            path: basePath + "/" + lastComponent, parent: self, directoryInfo: nil)
        children = children + [newNode]
        for child in node.children {
            if child === self { continue }
            if recalculateChildPaths {
                newNode.emplaceNode(child)
            } else {
                newNode.children = newNode.children + [child]
            }
        }
        return newNode
    }

    /// Measured findNodeForPath:caseSensitive: (0x2433e0): a nil search
    /// path or a nil own path returns nil; a search path that does not
    /// extend the own path returns nil; an exact match returns self; an
    /// exact match under the case-insensitive helpers likewise; otherwise
    /// each child is asked in order and the first hit wins.
    public func findNodeForPath(
        _ searchPath: String?, caseSensitive: Bool
    ) -> PODirectoryNode? {
        guard let searchPath = searchPath else { return nil }
        guard let ownPath = path else { return nil }
        if caseSensitive {
            guard searchPath.hasPrefix(ownPath) else { return nil }
            if ownPath == searchPath { return self }
        } else {
            guard searchPath.hasPathPrefix(ownPath) else { return nil }
            if ownPath.isEqualToPathComponent(searchPath) { return self }
        }
        for child in children {
            if let found = child.findNodeForPath(searchPath, caseSensitive: caseSensitive) {
                return found
            }
        }
        return nil
    }

    /// Measured resetNode (0x243120): the children become the empty array
    /// constant and the directory info's childrenHaveBeenSynced flag is
    /// cleared (a nil info is tolerated).
    public func resetNode() {
        children = []
        directoryInfo?.childrenHaveBeenSynced = false
    }

    /// Measured description (0x243168): "%@ %p %@" (0x5f8fa0) over the
    /// info marker ("+" with an info, "-" without), the node pointer and
    /// the path.
    public override var description: String {
        let marker = directoryInfo != nil ? "+" : "-"
        let pointer = String(
            format: "%p",
            UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque()))
        return "\(marker) \(pointer) \(path ?? "(null)")"
    }

    /// Measured descriptionVerbose (0x243220): the node's own description
    /// followed by each child's verbose description, joined by "\n".
    public var descriptionVerbose: String {
        var lines = [description]
        for child in children {
            lines.append(child.descriptionVerbose)
        }
        return lines.joined(separator: "\n")
    }

    /// Measured pathHierarchy (0x2435fc): the node's own path followed by
    /// the full hierarchy of every child, pre-order.
    public var pathHierarchy: [String] {
        var result: [String] = []
        if let path = path {
            result.append(path)
        }
        for child in children {
            result += child.pathHierarchy
        }
        return result
    }
}

/// The original's PODirectoryTree (AppCoreShared 0x132bc..0x13608): the
/// root node plus the path-walking lookups over it.
public final class PODirectoryTree {
    /// The measured ivar at 0x8, seeded by +directoryRootNode in init
    /// (0x132bc).
    public let rootNode: PODirectoryNode

    public init() {
        rootNode = PODirectoryNode.directoryRootNode()
    }

    /// Measured getOrMakeDirectoryNodeForDirectoryPath:caseSensitive:
    /// (0x13554): the lookup that CREATES the missing chain.
    public func getOrMakeDirectoryNode(
        forDirectoryPath path: String?, caseSensitive: Bool
    ) -> PODirectoryNode? {
        node(forDirectoryPath: path, createMissingChildren: true, caseSensitive: caseSensitive)
    }

    /// Measured getDirectoryNodeForDirectoryPath:caseSensitive:
    /// (0x13560): the lookup that refuses to create anything.
    public func getDirectoryNode(
        forDirectoryPath path: String?, caseSensitive: Bool
    ) -> PODirectoryNode? {
        node(forDirectoryPath: path, createMissingChildren: false, caseSensitive: caseSensitive)
    }

    /// Measured
    /// _getOrMakeDirectoryNodeForDirectoryPath:createMissingChildren:caseSensitive:
    /// (0x13328): the walk starts at the ROOT node's path, DROPS the first
    /// path component (the enumerator's first nextObject result is
    /// discarded - the root already covers it), then for each remaining
    /// component extends the accumulated path, looks it up in the current
    /// node and either descends, creates the child (emplaceChild with a
    /// nil info) or gives up with nil. A nil or empty path returns the
    /// root node.
    private func node(
        forDirectoryPath path: String?, createMissingChildren: Bool, caseSensitive: Bool
    ) -> PODirectoryNode? {
        guard let path = path else { return rootNode }
        var current = rootNode
        var accumulated = rootNode.path ?? ""
        var firstComponent = true
        for component in (path as NSString).pathComponents {
            if firstComponent {
                firstComponent = false
                continue
            }
            accumulated = (accumulated as NSString).appendingPathComponent(component)
            if let found = current.findNodeForPath(accumulated, caseSensitive: caseSensitive) {
                current = found
            } else if createMissingChildren {
                current = current.emplaceChild(accumulated, directoryInfo: nil)
            } else {
                return nil
            }
        }
        return current
    }

    /// Measured removeNode:fromParent: (0x1356c): the original calls its
    /// own rootNode getter and discards the result (a pure ivar load, no
    /// observable effect), then removes the node from the parent's
    /// children.
    public func removeNode(_ node: PODirectoryNode, fromParent parent: PODirectoryNode) {
        _ = rootNode
        parent.removeChild(node)
    }
}
