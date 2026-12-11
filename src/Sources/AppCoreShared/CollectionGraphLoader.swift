import DataCore
import Foundation

public struct LoadedCollectionGraph {
    public let albums: [CollectionBase]
    public let favorites: [CollectionBase]
    public let recentImports: CollectionBase?
}

/// Recreates the document's collection hierarchy and membership from the C1 row graph.
public enum CollectionGraphLoader {
    public static func load(
        reader: DatabaseReader,
        databaseURL: URL,
        context: ObjectContext?,
        images: [ImageBase]
    ) throws -> LoadedCollectionGraph {
        let document = try reader.fetchSessionInfo()
        let rows = try reader.fetchCollectionRows()
        let byID = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (Int, [String: Any])? in
            guard let id = row["Z_PK"] as? Int else { return nil }
            return (id, row)
        })
        let rootID = (document["ZROOTCOLLECTION"] as? Int)
            ?? rows.first(where: { ($0["ZNAME"] as? String) == "root" })?["Z_PK"] as? Int
        let root = rootID.flatMap { byID[$0] } ?? [:]
        let systemIDs = Set([
            root["ZCAPTURECOLLECTION"], root["ZMOVETOCOLLECTION"],
            root["ZPROCESSCOLLECTION"], root["ZTRASHCOLLECTION"],
            root["ZALLIMAGESCOLLECTION"], root["ZLASTIMPORTSCOLLECTION"],
            root["ZLASTCAPTURESCOLLECTION"]
        ].compactMap { $0 as? Int })

        let locationRoot = databaseURL.deletingLastPathComponent()
        let locations = Dictionary(uniqueKeysWithValues: try reader.fetchPathLocationRows().compactMap {
            row -> (Int, URL)? in
            guard let id = row["Z_PK"] as? Int,
                  let url = DatabaseImageLoader.resolveLocation(row, relativeTo: locationRoot) else { return nil }
            return (id, url)
        })
        let membership = try readMembership(reader: reader)

        var loaded: [Int: CollectionBase] = [:]
        let userRows = rows.filter { row in
            guard let id = row["Z_PK"] as? Int else { return false }
            if [3, 4, 8, 36].contains(row["Z_ENT"] as? Int ?? -1) {
                // Retired system folders remain as rows after root reassignment;
                // only user-added folders belong in Session Favorites.
                return (row["ZADDEDBYUSER"] as? Int) == 1
            }
            return id != rootID && !systemIDs.contains(id)
        }.sorted { left, right in
            let lhs = left["ZCOLLECTIONINDEX"] as? Int ?? Int.max
            let rhs = right["ZCOLLECTIONINDEX"] as? Int ?? Int.max
            return lhs == rhs
                ? (left["Z_PK"] as? Int ?? 0) < (right["Z_PK"] as? Int ?? 0)
                : lhs < rhs
        }
        for row in userRows {
            guard let id = row["Z_PK"] as? Int,
                  let uuid = row["ZUUID"] as? String else { continue }
            let entity = row["Z_ENT"] as? Int ?? 0
            let collection: CollectionBase
            if entity == 5 {
                // The measured smart row: MOSmartCollection.
                let smart = MOSmartCollection(uuid: uuid, context: context)
                smart.loadAlbumCriteria(xml: row["ZSMARTCRITERIA"] as? String)
                smart.isSmartAlbum = true
                collection = smart
            } else if entity == 2 {
                // The measured album row: MOAlbumCollection.
                collection = MOAlbumCollection(uuid: uuid, context: context)
                collection.isComplete = true
            } else if entity == 3 || entity == 4 || entity == 8 || entity == 36 {
                // The measured folder/favorite rows (the type-0
                // entities): MOFolderCollection - the exact class
                // the favourites gate matches.
                collection = MOFolderCollection(uuid: uuid, context: context)
                collection.isComplete = true
            } else {
                collection = CollectionBase(uuid: uuid, context: context)
                collection.isComplete = true
            }
            collection.databaseRowID = Int64(id)
            collection.name = row["ZNAME"] as? String
            collection.collectionType = collectionType(for: entity)
            collection.isVariantBased = entity == 2 || entity == 5 || entity == 6
            if let locationID = row["ZFOLDERLOCATION"] as? Int {
                collection.folderPath = locations[locationID]?.path
            }
            collection.memberImageUUIDs = membership.images[id] ?? []
            collection.memberVariantUUIDs = membership.variants[id] ?? []
            loaded[id] = collection
        }

        var albums: [CollectionBase] = []
        var favorites: [CollectionBase] = []
        for row in userRows {
            guard let id = row["Z_PK"] as? Int, let collection = loaded[id] else { continue }
            if collection.collectionType == 0 {
                favorites.append(collection)
            } else if let parentID = row["ZPARENT"] as? Int,
                      let parent = loaded[parentID] {
                collection.parent = parent
                parent.children.append(collection)
            } else {
                albums.append(collection)
            }
        }
        var recentImports: CollectionBase?
        if let recentID = root["ZLASTIMPORTSCOLLECTION"] as? Int,
           let row = byID[recentID], let uuid = row["ZUUID"] as? String {
            let recent = CollectionBase(uuid: uuid, context: context)
            recent.databaseRowID = Int64(recentID)
            recent.name = row["ZNAME"] as? String ?? "Recent Imports"
            recent.memberImageUUIDs = membership.images[recentID] ?? []
            recent.memberVariantUUIDs = membership.variants[recentID] ?? []
            recent.smartCriteriaXML = row["ZSMARTCRITERIA"] as? String
            // PARKED on real data: the dynamic recent-import criteria are
            // catalog-specific, and the real Sarah session document carries neither
            // a ZLASTIMPORTSCOLLECTION column (its ZDOCUMENTCONTENT has only
            // ZROOTCOLLECTION/ZSELECTEDCOLLECTION/ZIMPORTCONFLICTCOUNTER) nor any
            // Recent Imports collection row. The criteria XML needs a real
            // .cocatalogdb before it can be decoded.
            recent.isComplete = recent.smartCriteriaXML?.isEmpty != false
                || !recent.memberImageUUIDs.isEmpty || !recent.memberVariantUUIDs.isEmpty
            recentImports = recent
        }
        refreshCounts(in: albums + favorites + [recentImports].compactMap { $0 }, images: images)
        return LoadedCollectionGraph(albums: albums, favorites: favorites,
                                     recentImports: recentImports)
    }

    /// Refreshes persisted membership without replacing live collections or their children.
    /// All reads must succeed before any membership sets are changed.
    public static func refreshMembership(in collections: [CollectionBase], reader: DatabaseReader) throws {
        let membership = try readMembership(reader: reader)
        func apply(to collections: [CollectionBase]) {
            for collection in collections {
                if let rowID = collection.databaseRowID, let id = Int(exactly: rowID) {
                    collection.memberImageUUIDs = membership.images[id] ?? []
                    collection.memberVariantUUIDs = membership.variants[id] ?? []
                }
                apply(to: collection.children)
            }
        }
        apply(to: collections)
    }

    private static func readMembership(reader: DatabaseReader) throws
        -> (images: [Int: Set<String>], variants: [Int: Set<String>]) {
        let imageIDs = Dictionary(uniqueKeysWithValues: try reader.fetchImageRows().compactMap {
            row -> (Int, String)? in
            guard let id = row["Z_PK"] as? Int, let uuid = row["ZIMAGEUUID"] as? String else { return nil }
            return (id, uuid)
        })
        let variantIDs = Dictionary(uniqueKeysWithValues: try reader.fetchVariantRows().compactMap {
            row -> (Int, String)? in
            guard let id = row["Z_PK"] as? Int, let uuid = row["ZVARIANTUUID"] as? String else { return nil }
            return (id, uuid)
        })
        var imagesByCollection: [Int: Set<String>] = [:]
        for row in try reader.fetchImageCollectionRows() {
            guard let collection = row["ZCOLLECTION"] as? Int,
                  let imageID = row["ZIMAGE"] as? Int,
                  let uuid = imageIDs[imageID] else { continue }
            imagesByCollection[collection, default: []].insert(uuid)
        }
        var variantsByCollection: [Int: Set<String>] = [:]
        for row in try reader.fetchVariantCollectionRows() {
            guard let collection = row["ZCOLLECTION"] as? Int,
                  let variantID = row["ZVARIANT"] as? Int,
                  let uuid = variantIDs[variantID] else { continue }
            variantsByCollection[collection, default: []].insert(uuid)
        }

        return (imagesByCollection, variantsByCollection)
    }

    public static func refreshCounts(in collections: [CollectionBase], images: [ImageBase]) {
        for collection in collections {
            if showsVariantRows(in: collection) {
                collection.itemCount = images.reduce(0) { count, image in
                    count + (image.isTrashed ? 0 : matchingVariants(of: image, in: collection).count)
                }
            } else {
                collection.itemCount = images.filter { !$0.isTrashed && contains($0, in: collection) }.count
            }
            refreshCounts(in: collection.children, images: images)
        }
    }

    public static func contains(_ image: ImageBase, in collection: CollectionBase) -> Bool {
        if let smart = collection as? MOSmartCollection {
            return image.variants.contains { smart.matches($0, in: image) }
        }
        if collection.memberImageUUIDs.contains(image.imageUUID)
            || image.variants.contains(where: { collection.memberVariantUUIDs.contains($0.variantUUID) }) {
            return true
        }
        if isContainer(collection) {
            return collection.children.contains { contains(image, in: $0) }
        }
        return false
    }

    /// Smart collections return one row per matching variant and disable image collapsing
    /// in the original (MOSmartCollection isImageCollapsingSupported, 0x162824).
    public static func showsVariantRows(in collection: CollectionBase) -> Bool {
        if collection is MOSmartCollection { return true }
        return isContainer(collection) && collection.children.contains(where: showsVariantRows(in:))
    }

    public static func matchingVariants(of image: ImageBase, in collection: CollectionBase) -> [VariantBase] {
        image.variants.filter { includes($0, of: image, in: collection) }
    }

    private static func includes(_ variant: VariantBase, of image: ImageBase, in collection: CollectionBase) -> Bool {
        if let smart = collection as? MOSmartCollection {
            return smart.matches(variant, in: image)
        }
        if collection.memberImageUUIDs.contains(image.imageUUID)
            || collection.memberVariantUUIDs.contains(variant.variantUUID) { return true }
        return isContainer(collection) && collection.children.contains { includes(variant, of: image, in: $0) }
    }

    private static func isContainer(_ collection: CollectionBase) -> Bool {
        collection.collectionType == 3 || collection.collectionType == 4
    }

    public static func matches(_ image: ImageBase, predicate: COFilterPredicate) -> Bool {
        guard let variant = image.primaryVariant else { return false }
        return matches(variant, in: image, predicate: predicate)
    }

    public static func matches(_ variant: VariantBase, in image: ImageBase, predicate: COFilterPredicate) -> Bool {
        if let minimum = predicate.minRating, variant.rating < minimum { return false }
        if let maximum = predicate.maxRating, variant.rating > maximum { return false }
        if let tags = predicate.colorTags, !tags.isEmpty,
           !tags.contains(variant.colorTag.rawValue) { return false }
        if let text = predicate.searchText, !text.isEmpty,
           !image.displayName.localizedCaseInsensitiveContains(text) { return false }
        return true
    }

    private static func collectionType(for entity: Int) -> Int {
        switch entity {
        case 3, 4, 8, 36: return 0 // folders
        case 5: return 2 // smart collection
        case 7: return 3 // project
        case 1: return 4 // generic collection container
        default: return 1 // album and variant collection
        }
    }
}
