import Foundation

/// A scoped row graph to transfer into a NEW catalogue, not a rendered-image recipe.
/// Read from an isolated DatabaseSnapshot to keep membership and settings at one revision.
/// NULL columns follow DatabaseReader's omitted-key convention; a writer must preserve them,
/// rather than substituting current engine defaults for absent keys.
public struct CatalogExportGraph {
    public enum Scope {
        /// Pass native filteredImages for smart collections or additional collection filters.
        /// These UUIDs are image identities, not the Browser's selected variant identities.
        case collection(Int, filteredImageUUIDs: Set<String>? = nil)
        case folder(URL)
    }

    public struct Original {
        public let imageRowID: Int
        public let sourceURL: URL
        public let shouldCopy: Bool
    }

    public let collections: [[String: Any]]
    public let images: [[String: Any]]
    public let variants: [[String: Any]]
    public let layers: [[String: Any]]
    public let retouchingLayers: [[String: Any]]
    public let metadata: [[String: Any]]
    public let locations: [[String: Any]]
    public let imageMembership: [[String: Any]]
    public let variantMembership: [[String: Any]]
    public let originals: [Original]
    public let missingOriginals: [URL]

    init(collections: [[String: Any]], images: [[String: Any]], variants: [[String: Any]],
         layers: [[String: Any]], retouchingLayers: [[String: Any]] = [], metadata: [[String: Any]],
         locations: [[String: Any]], imageMembership: [[String: Any]], variantMembership: [[String: Any]],
         originals: [Original], missingOriginals: [URL]) {
        self.collections = collections
        self.images = images
        self.variants = variants
        self.layers = layers
        self.retouchingLayers = retouchingLayers
        self.metadata = metadata
        self.locations = locations
        self.imageMembership = imageMembership
        self.variantMembership = variantMembership
        self.originals = originals
        self.missingOriginals = missingOriginals
    }

    public static func read(
        reader: DatabaseReader, sourceDatabaseURL: URL, scope: Scope,
        includeSubfolders: Bool, includeReferencedOriginals: Bool
    ) throws -> CatalogExportGraph {
        guard sourceDatabaseURL.isFileURL else { throw failure("The source database must be a local file.") }
        let sourceRoot = sourceDatabaseURL.deletingLastPathComponent()
        let allCollections = try reader.fetchCollectionRows()
        let allImages = try reader.fetchImageRows()
        let allVariants = try reader.fetchVariantRows()
        let allLayers = try reader.fetchVariantLayerRows()
        let allRetouchingLayers = try reader.fetchCatalogRetouchingLayerRows()
        let allMetadata = try reader.fetchVariantMetadataRows()
        let allLocations = try reader.fetchPathLocationRows()
        let imageLinks = try reader.fetchImageCollectionRows()
        let variantLinks = try reader.fetchVariantCollectionRows()
        let collectionByID = try index(allCollections, entity: "collection")
        let imageByID = try index(allImages, entity: "image")
        let variantByID = try index(allVariants, entity: "variant")
        let layerByID = try index(allLayers, entity: "layer")
        _ = try index(allRetouchingLayers, entity: "retouching layer")
        let metadataByID = try index(allMetadata, entity: "metadata")
        let locationByID = try index(allLocations, entity: "location")

        var collectionIDs = Set<Int>()
        var wantedImageIDs = Set<Int>()
        var folder: URL?
        var filteredImageUUIDs: Set<String>?
        switch scope {
        case let .folder(url):
            guard url.isFileURL else { throw failure("Choose a local folder to export.") }
            folder = url.standardizedFileURL
        case let .collection(id, filtered):
            guard let selected = collectionByID[id] else { throw failure("The export collection no longer exists.") }
            filteredImageUUIDs = filtered
            let entity = selected["Z_ENT"] as? Int ?? -1
            if isFolder(entity) {
                guard let locationID = selected["ZFOLDERLOCATION"] as? Int,
                      let location = locationByID[locationID],
                      let url = PathLocationResolver.resolve(location, documentFolder: sourceRoot) else {
                    throw failure("The export folder's location cannot be resolved.")
                }
                folder = url
                collectionIDs.insert(id)
            } else {
                // CatalogDocument importCatalog:... 0x10137206c calls childrenCollections:
                // for non-folders regardless of the Include Subfolders checkbox.
                var visiting = Set<Int>()
                func visit(_ rowID: Int) throws {
                    guard visiting.insert(rowID).inserted else { throw failure("The collection hierarchy contains a cycle.") }
                    defer { visiting.remove(rowID) }
                    guard let row = collectionByID[rowID],
                          [1, 2, 5, 6, 7, 39, 40].contains(row["Z_ENT"] as? Int ?? -1) else {
                        throw failure("This collection type is not supported for catalog export yet.")
                    }
                    if [5, 39, 40].contains(row["Z_ENT"] as? Int ?? -1) && filtered == nil {
                        // Measured BLOCKED(original parity): the smart/filter XML schema is
                        // measured (FilterXMLConverter's nested MatchOperator groups), but
                        // the criteria registry the export evaluator accepts is Main-side
                        // stripped; an unsupported smart collection fails closed instead
                        // of becoming an empty/all-images export.
                        throw failure("Resolve this collection's filtered images before exporting.")
                    }
                    collectionIDs.insert(rowID)
                    for child in allCollections where (child["ZPARENT"] as? Int) == rowID {
                        guard let childID = child["Z_PK"] as? Int else { continue }
                        try visit(childID)
                    }
                }
                try visit(id)
                if [39, 40].contains(entity) { wantedImageIDs = Set(imageByID.keys) }
            }
        }

        func matchesFolder(_ url: URL, _ parent: URL) -> Bool {
            let path = url.standardizedFileURL.pathComponents
            let base = parent.standardizedFileURL.pathComponents
            return includeSubfolders ? path.starts(with: base) : path == base
        }
        if let folder {
            for row in allCollections {
                guard isFolder(row["Z_ENT"] as? Int ?? -1), let id = row["Z_PK"] as? Int,
                      let locationID = row["ZFOLDERLOCATION"] as? Int,
                      let location = locationByID[locationID],
                      let url = PathLocationResolver.resolve(location, documentFolder: sourceRoot),
                      matchesFolder(url, folder) else { continue }
                collectionIDs.insert(id)
            }
            for row in allImages {
                let url = try imageURL(row, locations: locationByID, sourceRoot: sourceRoot)
                if matchesFolder(url.deletingLastPathComponent(), folder), let id = row["Z_PK"] as? Int {
                    wantedImageIDs.insert(id)
                }
            }
        } else {
            for link in imageLinks where collectionIDs.contains(link["ZCOLLECTION"] as? Int ?? -1) {
                guard let imageID = link["ZIMAGE"] as? Int, imageByID[imageID] != nil else {
                    throw failure("A collection refers to a missing image row.")
                }
                wantedImageIDs.insert(imageID)
            }
            for link in variantLinks where collectionIDs.contains(link["ZCOLLECTION"] as? Int ?? -1) {
                guard let variantID = link["ZVARIANT"] as? Int, let variant = variantByID[variantID],
                      let imageID = variant["ZIMAGE"] as? Int, imageByID[imageID] != nil else {
                    throw failure("A collection refers to a missing variant or image row.")
                }
                wantedImageIDs.insert(imageID)
            }
        }
        if let filteredImageUUIDs {
            let imageIDsByUUID = Dictionary(grouping: allImages, by: { $0["ZIMAGEUUID"] as? String ?? "" })
            for uuid in filteredImageUUIDs {
                guard let rows = imageIDsByUUID[uuid], rows.count == 1, let id = rows[0]["Z_PK"] as? Int else {
                    throw failure("A filtered image is missing or has an ambiguous identity.")
                }
                // Smart filteredImages is authoritative; ordinary collection filters only narrow membership.
                if folder == nil, collectionIDs.contains(where: { (collectionByID[$0]?["Z_ENT"] as? Int) == 5 }) {
                    wantedImageIDs.insert(id)
                }
            }
            wantedImageIDs = wantedImageIDs.filter { id in
                (imageByID[id]?["ZIMAGEUUID"] as? String).map(filteredImageUUIDs.contains) ?? false
            }
        }

        var originals: [Original] = []
        var missing: [URL] = []
        var imageIDs = Set<Int>()
        for row in allImages where wantedImageIDs.contains(row["Z_PK"] as? Int ?? -1) {
            let url = try imageURL(row, locations: locationByID, sourceRoot: sourceRoot)
            var directory: ObjCBool = false
            // Native CatalogDocument 0x101372240 omits originals missing on disk.
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else {
                missing.append(url)
                continue
            }
            guard !directory.boolValue else { throw failure("An original image path refers to a directory.") }
            guard let id = row["Z_PK"] as? Int else { throw failure("An original has no row identity.") }
            imageIDs.insert(id)
            // POCaptureOneCatalogImporter 0x101427bf4 always copies managed originals.
            originals.append(Original(imageRowID: id, sourceURL: url,
                                      shouldCopy: includeReferencedOriginals || (row["ZISINSIDECATALOG"] as? Int ?? 0) != 0))
        }
        // POImporter (AppCoreShared 0x21fb18-0x21fb88) ensures the destination has
        // the source image's variant count, then applies each source at 0x21f478-0x21f61c.
        let variants = allVariants.filter { imageIDs.contains($0["ZIMAGE"] as? Int ?? -1) }
        let variantIDs = Set(variants.compactMap { $0["Z_PK"] as? Int })
        // Native MOVariant loader 0xbe2c8: SELECT ... FROM zretouchinglayer WHERE
        // zvariant=?. Transfer every face belonging to ALL of an image's variants.
        for row in allRetouchingLayers {
            guard let owner = row["ZVARIANT"] as? Int, owner > 0, variantByID[owner] != nil else {
                throw failure("A retouching layer refers to a missing variant.")
            }
        }
        let retouchingLayers = allRetouchingLayers.filter { variantIDs.contains($0["ZVARIANT"] as? Int ?? -1) }
        var layerIDs = Set(allLayers.filter { variantIDs.contains($0["ZVARIANT"] as? Int ?? -1) }
            .compactMap { $0["Z_PK"] as? Int })
        for variant in variants {
            for key in ["ZDEFAULTLAYER", "ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"] {
                guard let id = variant[key] as? Int, id > 0 else { continue }
                guard let layer = layerByID[id],
                      (layer["ZVARIANT"] as? Int).map({ $0 == 0 || $0 == variant["Z_PK"] as? Int }) ?? true else {
                    throw failure("A variant refers to a missing or foreign settings layer.")
                }
                layerIDs.insert(id)
            }
        }
        let layers = allLayers.filter { layerIDs.contains($0["Z_PK"] as? Int ?? -1) }
        var metadataIDs = Set(allMetadata.filter { layerIDs.contains($0["ZLAYER"] as? Int ?? -1) }
            .compactMap { $0["Z_PK"] as? Int })
        for layer in layers {
            guard let id = layer["ZMETADATA"] as? Int, id > 0 else { continue }
            guard let row = metadataByID[id],
                  (row["ZLAYER"] as? Int).map({ $0 == 0 || $0 == layer["Z_PK"] as? Int }) ?? true else {
                throw failure("A settings layer refers to missing or foreign metadata.")
            }
            metadataIDs.insert(id)
        }
        let images = allImages.filter { imageIDs.contains($0["Z_PK"] as? Int ?? -1) }
        let collections = allCollections.filter { collectionIDs.contains($0["Z_PK"] as? Int ?? -1) }
        let locationIDs = Set((images.compactMap { $0["ZIMAGELOCATION"] as? Int })
            + collections.compactMap { $0["ZFOLDERLOCATION"] as? Int })
        // Measured BLOCKED(original parity): historical relations, profile binding and
        // mask/archive UUID cloning need a real exported .cocatalog to migrate against
        // (none exists in the project or the app bundle). Scoped keywords already
        // regenerate in the writer; modern local ownership has no junction (migration
        // 802). This reader alone is NOT a publishable catalogue.
        return CatalogExportGraph(
            collections: collections, images: images, variants: variants, layers: layers,
            retouchingLayers: retouchingLayers,
            metadata: allMetadata.filter { metadataIDs.contains($0["Z_PK"] as? Int ?? -1) },
            locations: allLocations.filter { locationIDs.contains($0["Z_PK"] as? Int ?? -1) },
            imageMembership: imageLinks.filter { collectionIDs.contains($0["ZCOLLECTION"] as? Int ?? -1)
                && imageIDs.contains($0["ZIMAGE"] as? Int ?? -1) },
            variantMembership: variantLinks.filter { collectionIDs.contains($0["ZCOLLECTION"] as? Int ?? -1)
                && variantIDs.contains($0["ZVARIANT"] as? Int ?? -1) },
            originals: originals, missingOriginals: missing)
    }

    private static func isFolder(_ entity: Int) -> Bool { [3, 4, 8, 36].contains(entity) }

    private static func index(_ rows: [[String: Any]], entity: String) throws -> [Int: [String: Any]] {
        var result: [Int: [String: Any]] = [:]
        for row in rows {
            guard let id = row["Z_PK"] as? Int, id > 0, result[id] == nil else {
                throw failure("Invalid or duplicate \(entity) row identity.")
            }
            result[id] = row
        }
        return result
    }

    private static func imageURL(_ row: [String: Any], locations: [Int: [String: Any]], sourceRoot: URL) throws -> URL {
        let name = row["ZIMAGEFILENAME"] as? String ?? ""
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0) else {
            throw failure("An original has an invalid file name.")
        }
        if let id = row["ZIMAGELOCATION"] as? Int, id > 0 {
            guard let location = locations[id], let folder = PathLocationResolver.resolve(location, documentFolder: sourceRoot) else {
                throw failure("An original's location cannot be resolved.")
            }
            guard !folder.path.utf8.contains(0) else { throw failure("An original's folder has an invalid path.") }
            return folder.appendingPathComponent(name).standardizedFileURL
        }
        // Compatibility with earlier reconstruction documents, never mistake a .cos sidecar for an original.
        if let legacy = row["ZSIDECARPATH"] as? String, (legacy as NSString).lastPathComponent == name {
            return ((legacy as NSString).isAbsolutePath ? URL(fileURLWithPath: legacy)
                    : sourceRoot.appendingPathComponent(legacy)).standardizedFileURL
        }
        let fallback = (row["ZISINSIDECATALOG"] as? Int ?? 0) != 0 ? sourceRoot.appendingPathComponent("Originals") : sourceRoot
        return fallback.appendingPathComponent(name).standardizedFileURL
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "CatalogExportGraph", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
