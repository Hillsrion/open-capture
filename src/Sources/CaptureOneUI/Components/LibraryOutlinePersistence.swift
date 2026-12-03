import Foundation
import DataCore

/// The native LibraryPersistenceManager's versioned, document-scoped expansion list.
/// Call mutations serially, as the native outline does on the main thread.
public final class LibraryOutlinePersistence {
    // LibraryInspectorTool setup, 0x100f93f9c.
    public static let nativeAutosaveName = "Library"

    private static let version = 2
    private static let hierarchySeparator = "||||||"
    private static let directoryPrefix = "LibraryDirectoryItem"
    private static let catalogFolderPrefix = "FolderCatalogItem"

    private let defaults: UserDefaults
    private let defaultsKey: String

    public init(documentUUID: String, autosaveName: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaultsKey = "ExpandedItems_\(documentUUID)_\(autosaveName)"

        // Native init 0x1011917c8 clears incompatible lists, including unversioned ones.
        let versionKey = defaultsKey + "_version"
        if defaults.object(forKey: versionKey) == nil || defaults.integer(forKey: versionKey) != Self.version {
            defaults.set([String](), forKey: defaultsKey)
            defaults.set(Self.version, forKey: versionKey)
        }
    }

    /// Read through defaults so separate managers for the same scope see each other's writes.
    public var expandedIDs: [String] {
        defaults.stringArray(forKey: defaultsKey) ?? []
    }

    /// LibraryDirectoryItem.persistenceID (0x10123fd78) includes the topmost directory
    /// and repeats its own persistenceString, even when that directory is the root itself.
    public static func directoryID(rootPath: String, path: String) -> String {
        "\(directoryPrefix):\(rootPath)\(hierarchySeparator)\(directoryPrefix):\(path)"
    }

    /// Rename all indexed directories, including descendants whose collapsed rows have no
    /// live view. Rebase both occurrences of the topmost directory in native directory IDs.
    public func relocateDirectories(_ relocation: FolderPathRelocation) {
        let prefix = Self.directoryPrefix + ":"
        let separator = Self.hierarchySeparator + prefix
        let ids = expandedIDs.map { id -> String in
            guard id.hasPrefix(prefix), let split = id.range(of: separator) else { return id }
            let root = String(id[id.index(id.startIndex, offsetBy: prefix.count)..<split.lowerBound])
            let path = String(id[split.upperBound...])
            let rootURL = URL(fileURLWithPath: root)
            let pathURL = URL(fileURLWithPath: path)
            let updatedRoot = relocation.relocate(rootURL)
            let updatedPath = relocation.relocate(pathURL)
            guard updatedRoot != nil || updatedPath != nil else { return id }
            return Self.directoryID(rootPath: updatedRoot?.path ?? root, path: updatedPath?.path ?? path)
        }
        defaults.set(ids, forKey: defaultsKey)
        // Measured NOT statically recoverable: the outline's expanded-row
        // persistence lives in Main-side stripped Swift (AppCoreShared carries no
        // outline-state surface; only volume-mount facts like
        // mountedVisibleLocalVolumePaths exist there), so the persistence-ID
        // shapes of mounted-drive and cached-root nodes cannot be decoded from
        // this binary. The port rewrites only its measured directory-ID shape and
        // retains unknown or localized group IDs unchanged rather than guessing.
    }

    public func contains(_ id: String) -> Bool {
        expandedIDs.contains { ($0 as NSString).isEqual(to: id) }
    }

    public func persist(_ id: String) {
        var ids = expandedIDs
        // Native containsPath: delegates to exact isEqualToString:, not path normalization.
        if !ids.contains(where: { ($0 as NSString).isEqual(to: id) }) {
            ids.append(id)
        }
        defaults.set(ids, forKey: defaultsKey)
    }

    public func unpersist(_ id: String, descendants: Bool = false) {
        var ids = expandedIDs
        // Native removePath: removes the first exact match, preserving list order.
        if let index = ids.firstIndex(where: { ($0 as NSString).isEqual(to: id) }) {
            ids.remove(at: index)
        }
        if descendants {
            // 0x10119202c: directory IDs use path descendants; other IDs use hierarchy descendants.
            let prefix = id + Self.descendantSeparator(for: id)
            ids.removeAll { ($0 as NSString).hasPrefix(prefix) }
        }
        defaults.set(ids, forKey: defaultsKey)
    }

    public func replaceID(_ source: String, with destination: String) {
        var ids = expandedIDs
        // 0x10119261c replaces an exact item, then remaps descendants even if it was collapsed.
        if let index = ids.firstIndex(where: { ($0 as NSString).isEqual(to: source) }) {
            ids[index] = destination
        }

        let separator = Self.descendantSeparator(for: source)
        let sourcePrefix = source + separator
        let destinationPrefix = destination + separator
        let sourceItem = source.components(separatedBy: Self.hierarchySeparator).last ?? source
        let destinationItem = destination.components(separatedBy: Self.hierarchySeparator).last ?? destination
        let isCatalogFolder = (sourceItem as NSString).hasPrefix(Self.catalogFolderPrefix)

        for index in ids.indices where (ids[index] as NSString).hasPrefix(sourcePrefix) {
            var replacement = (ids[index] as NSString).replacingCharacters(
                in: NSRange(location: 0, length: (sourcePrefix as NSString).length),
                with: destinationPrefix
            )
            // Catalog IDs repeat the renamed ancestor in later hierarchy components.
            if isCatalogFolder {
                replacement = (replacement as NSString).replacingOccurrences(of: sourceItem, with: destinationItem)
            }
            ids[index] = replacement
        }
        // Do not deduplicate collisions: the native array replacement preserves them.
        defaults.set(ids, forKey: defaultsKey)
    }

    private static func descendantSeparator(for id: String) -> String {
        (id as NSString).hasPrefix(directoryPrefix) ? "/" : hierarchySeparator
    }

    // Favorites intentionally have no expandable directory ancestry: outlineView:isItemExpandable:
    // explicitly returns false for FavoriteItem (0x100faca18-0x100faca38).
    // FavoriteItem's metaclass method 0x100ff96f0 is itemWithDisplayName:path:parent:icon:.
    // It inherits PathItemBase -> COLibraryItem, including isExpandable == false (0x100ffa87c).
    // Inherited persistencePrefix (0x100ffb18c) uses NSStringFromClass, hence "FavoriteItem".
    // Session root ID is "FavoritesGroup:<localized Session Favorites>||||||FavoriteItem:<path>"
    // (emptyFavoritesGroup 0x100ff858c, persistenceString/ID 0x100ffa5a8/0x100ffa664).
    // LibraryDirectoryItem IDs instead repeat the topmost directory's persistenceString and own
    // persistenceString (0x10123fd78); neither an English-only group nor invented favorite children
    // are byte-compatible replacements for that distinct native hierarchy.
}
