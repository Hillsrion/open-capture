import DataCore
import Foundation

/// Maps a resolved native auxiliary inventory onto FINAL catalog paths, without touching disk.
public enum CatalogExportAssets {
    /// Preferred profile-aware entrypoint. The resolver seals classifications to one exact
    /// graph revision; inventories may add non-profile auxiliaries, never substitute profiles.
    /// Proven bundle ICC references need no copy even alongside custom ICCs in the same image.
    public static func plan(
        graph: CatalogExportGraph,
        originals: [Int: CatalogExportDatabase.OriginalLocation],
        inventories: [Int: CatalogExportAuxiliaries.Inventory],
        profileResolution: CatalogExportProfiles.Resolution,
        maskPolicy: CatalogExportPackage.MaskPolicy = .cloneLocalMasks
    ) throws -> CatalogExportPackage.Plan {
        try profileResolution.validate(graph: graph)
        guard Set(inventories.keys) == Set(profileResolution.inventories.keys) else {
            throw CatalogExportFileIO.failure("Profile resolution and auxiliary inventories must belong to the same scoped images.")
        }
        for (image, resolved) in profileResolution.inventories {
            let inventory = inventories[image]!
            let profiles = inventory.files.filter { $0.kind == .lcc || $0.kind == .icc }
            // resolveNamed deduplicates its files, so count plus exact containment also
            // rejects duplicated, foreign or invented profile entries without reading disk.
            guard inventory.originalURL.standardizedFileURL == resolved.originalURL.standardizedFileURL,
                  profiles.count == resolved.files.count, resolved.files.allSatisfy(profiles.contains) else {
                throw CatalogExportFileIO.failure("Auxiliary profiles must match their image's sealed native resolution exactly.")
            }
        }
        return try planAssets(graph: graph, originals: originals, inventories: inventories,
            profileDestinations: profileResolution.profileDestinations,
            profilesVerifiedForImages: profileResolution.profilesVerifiedForImages,
            bundledICCKeysByImage: profileResolution.bundledICCKeysByImage, requireExactICCFiles: true,
            maskPolicy: maskPolicy)
    }

    /// Legacy explicit boundary. It cannot certify a mixed custom/bundle ICC graph;
    /// use the structured profileResolution overload rather than expanding this image set.
    /// `profileDestinations` contains proven catalog-relative names from native LCC displayName /
    /// custom ICC profileFilename resolution, not names guessed from adjacent-prefix filenames.
    /// `profilesVerifiedForImages` certifies that all layer profile references were resolved,
    /// including built-in ICC profiles that require no copy. Unresolved references fail closed.
    ///
    /// PARKED on real fixtures, schema measured: ZICCPROFILE is a plain profile
    /// file name (the real Sarah document's 184 populated rows are names like
    /// "CanonEOSR-ProStandard.icm"), and SidecarManager's registration matches the
    /// real ZSIDECAR table (ZNAME, ZDISPLAYNAME, ZTYPE, ZFILEHASH - matching
    /// _insertSidecar:displayName:type:hash: at 0x2812d8), but that table is
    /// EMPTY in the real document and ZLENSLCC has no populated rows, so the LCC
    /// payload layout and the sidecar hash semantics stay unverified.
    public static func plan(
        graph: CatalogExportGraph,
        originals: [Int: CatalogExportDatabase.OriginalLocation],
        inventories: [Int: CatalogExportAuxiliaries.Inventory],
        profileDestinations: [URL: String] = [:], profilesVerifiedForImages: Set<Int> = [],
        maskPolicy: CatalogExportPackage.MaskPolicy = .cloneLocalMasks
    ) throws -> CatalogExportPackage.Plan {
        try planAssets(graph: graph, originals: originals, inventories: inventories,
            profileDestinations: profileDestinations, profilesVerifiedForImages: profilesVerifiedForImages,
            bundledICCKeysByImage: [:], requireExactICCFiles: false, maskPolicy: maskPolicy)
    }

    private static func planAssets(
        graph: CatalogExportGraph,
        originals: [Int: CatalogExportDatabase.OriginalLocation],
        inventories: [Int: CatalogExportAuxiliaries.Inventory],
        profileDestinations: [URL: String], profilesVerifiedForImages: Set<Int>,
        bundledICCKeysByImage: [Int: Set<String>], requireExactICCFiles: Bool,
        maskPolicy: CatalogExportPackage.MaskPolicy
    ) throws -> CatalogExportPackage.Plan {
        let imageIDs = Set(graph.originals.map(\.imageRowID))
        guard Set(inventories.keys) == imageIDs, Set(originals.keys) == imageIDs,
              profilesVerifiedForImages.isSubset(of: imageIDs) else {
            throw CatalogExportFileIO.failure("Every exported image needs one scoped auxiliary inventory and final location.")
        }
        let variantImages = Dictionary(uniqueKeysWithValues: graph.variants.compactMap { row -> (Int, Int)? in
            guard let id = row["Z_PK"] as? Int, let image = row["ZIMAGE"] as? Int else { return nil }
            return (id, image)
        })
        var internalLayerImages: [Int: Set<Int>] = [:]
        for variant in graph.variants {
            guard let image = variant["ZIMAGE"] as? Int else { continue }
            for key in ["ZDEFAULTLAYER", "ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"] {
                if let layer = variant[key] as? Int, layer > 0 {
                    internalLayerImages[layer, default: []].insert(image)
                }
            }
        }
        var maskedImages = Set<Int>()
        var profiledImages = Set<Int>()
        var lccKeysByImage: [Int: Set<String>] = [:]
        var iccKeysByImage: [Int: Set<String>] = [:]
        for layer in graph.layers {
            var images = internalLayerImages[layer["Z_PK"] as? Int ?? -1] ?? []
            if let variant = layer["ZVARIANT"] as? Int, let image = variantImages[variant] { images.insert(image) }
            guard !images.isEmpty else {
                throw CatalogExportFileIO.failure("A transferred layer has no scoped source image.")
            }
            if nonempty(layer["ZMASKUUID"]) { maskedImages.formUnion(images) }
            if ["ZLENSLCC", "ZLENSLCCBITMAPHASH", "ZICCPROFILE"].contains(where: { nonempty(layer[$0]) }) {
                profiledImages.formUnion(images)
            }
            for image in images {
                if let key = layer["ZLENSLCC"] as? String, !key.isEmpty { lccKeysByImage[image, default: []].insert(key) }
                if let key = layer["ZICCPROFILE"] as? String, !key.isEmpty { iccKeysByImage[image, default: []].insert(key) }
            }
        }
        for face in graph.retouchingLayers {
            guard let owner = face["ZVARIANT"] as? Int, let image = variantImages[owner] else {
                throw CatalogExportFileIO.failure("A transferred retouching layer has no scoped source image.")
            }
            // The modern separate face table has one UUID per retouch effect, including
            // left/right iris/sclera. Include future mask UUID columns conservatively too.
            if face.contains(where: { $0.key.hasSuffix("MASKUUID") && nonempty($0.value) }) {
                maskedImages.insert(image)
            }
        }
        guard profiledImages.isSubset(of: profilesVerifiedForImages) else {
            throw CatalogExportFileIO.failure("Native LCC/ICC references must be resolved before exporting their adjustments.")
        }
        var assets: [CatalogExportPackage.Asset] = []
        for original in graph.originals {
            let inventory = inventories[original.imageRowID]!
            let location = originals[original.imageRowID]!
            guard inventory.originalURL.standardizedFileURL == original.sourceURL.standardizedFileURL,
                  location.isManaged == original.shouldCopy, let sidecar = location.sidecarPath else {
                throw CatalogExportFileIO.failure("The resolved auxiliary inventory does not belong to its exported original.")
            }
            try validateRelative(sidecar)
            let filename = location.url.lastPathComponent
            guard (sidecar as NSString).lastPathComponent == filename else {
                throw CatalogExportFileIO.failure("The catalog sidecar name must match its final original filename.")
            }
            let masks = inventory.files.filter { $0.kind == .localAdjustmentMask }
            guard masks.count <= 1, !maskedImages.contains(original.imageRowID) || masks.count == 1 else {
                throw CatalogExportFileIO.failure("A transferred mask requires its original's native .comask file.")
            }
            let lccPaths = Set(inventory.files.filter { $0.kind == .lcc }.map { profileDestinations[$0.sourceURL] ?? $0.relativePath })
            let iccPaths = Set(inventory.files.filter { $0.kind == .icc }.map { profileDestinations[$0.sourceURL] ?? $0.relativePath })
            guard (lccKeysByImage[original.imageRowID] ?? []).allSatisfy({ lccPaths.contains("Adjustments/LCC/\($0).lcc") }) else {
                throw CatalogExportFileIO.failure("A copied LCC filename must match its persisted key until native destination rebinding is implemented.")
            }
            // Only sealed, graph-revalidated native getter evidence excludes a bundle key.
            // Remaining custom keys must retain their exact persisted filenames for raw SQL.
            let customICCKeys = (iccKeysByImage[original.imageRowID] ?? [])
                .subtracting(bundledICCKeysByImage[original.imageRowID] ?? [])
            guard (!requireExactICCFiles && iccPaths.isEmpty)
                || customICCKeys.allSatisfy({ iccPaths.contains("Adjustments/ICC/\($0)") }) else {
                throw CatalogExportFileIO.failure("Custom ICC files must match persisted keys; bundle exclusions require sealed native classification.")
            }
            for file in inventory.files {
                let path: String?
                switch file.kind {
                case .localAdjustmentMask:
                    // Final native resolver 0xd2d78-0xd2dbc uses sidecarPath for both
                    // managed and referenced images. Package's native default clones ENT23
                    // masks per layer and rebinds SQL; retouch masks retain their UUIDs.
                    // preserveOpaque is explicitly diagnostic, not native cloning.
                    // Measured BLOCKED(original parity): IC_MaskCompositeBuild is compiled
                    // (no static blend law), and patterned-raster/visual goldens beyond
                    // the verified native constant masks need the original-engine oracle.
                    path = "Adjustments/LAM/\(sidecar).comask"
                case .proxy:
                    path = "Cache/Previews/\(sidecar).cop"
                case .focusMask:
                    // Native 0xd3988-0xd3a0c appends BOTH sidecarPath and full filename.
                    path = "Cache/Previews/\(sidecar)/\(filename).cof"
                case .settings:
                    // Immediate native copy 0x1db600-0x1db74c retains a session .cos
                    // adjacent to a copied original. Catalog edits themselves live in SQL.
                    // Referenced originals remain untouched; never create files beside them.
                    // TODO: prove whether native import subsequently removes this redundant .cos.
                    let folder = (sidecar as NSString).deletingLastPathComponent
                    path = location.isManaged
                        ? "Originals/\(folder)/CaptureOne/\(inventory.settingsFolderURL.lastPathComponent)/\(filename).cos"
                        : nil
                case .sidecar:
                    let folder = (sidecar as NSString).deletingLastPathComponent
                    let stem = (filename as NSString).deletingPathExtension
                    path = location.isManaged ? "Originals/\(folder)/\(stem).\(file.sourceURL.pathExtension)" : nil
                case .lcc, .icc:
                    if let resolved = profileDestinations[file.sourceURL] {
                        path = resolved
                    } else if file.relativePath.hasPrefix(file.kind == .lcc ? "Adjustments/LCC/" : "Adjustments/ICC/") {
                        path = file.relativePath
                    } else {
                        throw CatalogExportFileIO.failure("An adjacent profile requires its native catalog profile name: \(file.sourceURL.path)")
                    }
                    let prefix = file.kind == .lcc ? "Adjustments/LCC/" : "Adjustments/ICC/"
                    guard let path, path.hasPrefix(prefix), !path.dropFirst(prefix.count).contains("/") else {
                        throw CatalogExportFileIO.failure("A profile has an invalid native catalog destination.")
                    }
                }
                if let path {
                    try validateRelative(path)
                    assets.append(.init(sourceURL: file.sourceURL, relativePath: path))
                }
            }
        }
        return .init(originals: originals, auxiliaries: assets, maskPolicy: maskPolicy)
    }

    private static func nonempty(_ value: Any?) -> Bool {
        guard let value, !(value is NSNull) else { return false }
        if let string = value as? String { return !string.isEmpty }
        if let data = value as? Data { return !data.isEmpty }
        return true
    }

    private static func validateRelative(_ path: String) throws {
        guard !path.contains("\0"), path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw CatalogExportFileIO.failure("An exported asset has an unsafe relative path.")
        }
    }
}
