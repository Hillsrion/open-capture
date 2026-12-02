import DataCore
import Foundation
import ImageCore

/// Native local-mask cloning is performed while copying into owned private files.
/// Source archives never change; SQL replacements are returned only after all copies finish.
final class CatalogExportMasks {
    private let graph: CatalogExportGraph
    private let referencesByImage: [Int: [CatalogExportMaskBindings.Reference]]
    private var retainedByImage: [Int: Set<UUID>] = [:]
    private var imagesByPath: [String: Int] = [:]
    private var replacements: [Int: UUID] = [:]
    private var processed = Set<Int>()

    init(graph: CatalogExportGraph, plan: CatalogExportPackage.Plan) throws {
        self.graph = graph
        referencesByImage = Dictionary(grouping: try CatalogExportMaskBindings.references(in: graph), by: \.imageRowID)
        let variantImages = Dictionary(uniqueKeysWithValues: graph.variants.compactMap { row -> (Int, Int)? in
            guard let id = row["Z_PK"] as? Int, let image = row["ZIMAGE"] as? Int else { return nil }
            return (id, image)
        })
        for face in graph.retouchingLayers {
            guard let variant = face["ZVARIANT"] as? Int, let image = variantImages[variant] else {
                throw CatalogExportFileIO.failure("A retouch mask has no scoped image owner.")
            }
            for (column, value) in face where column.hasSuffix("MASKUUID") {
                if value is NSNull { continue }
                guard let text = value as? String else {
                    throw CatalogExportFileIO.failure("A native retouch mask reference is not a UUID string.")
                }
                if text.isEmpty { continue }
                guard text.utf8.count == 36, let id = UUID(uuidString: text), id.uuidString.lowercased() == text.lowercased() else {
                    throw CatalogExportFileIO.failure("A native retouch mask reference has an invalid UUID.")
                }
                retainedByImage[image, default: []].insert(id)
            }
        }
        let requiredImages = Set(referencesByImage.keys).union(retainedByImage.keys)
        let assetPaths = Set(plan.auxiliaries.map(\.relativePath))
        for image in requiredImages {
            guard let sidecar = plan.originals[image]?.sidecarPath else {
                throw CatalogExportFileIO.failure("A cloned mask image needs its final native sidecar path.")
            }
            let path = "Adjustments/LAM/\(sidecar).comask"
            guard assetPaths.contains(path), imagesByPath.updateValue(image, forKey: path) == nil else {
                throw CatalogExportFileIO.failure("Every mask-bearing image requires its own resolved native .comask destination.")
            }
        }
    }

    func transform(for asset: CatalogExportPackage.Asset) -> ((Data) throws -> Data)? {
        guard let image = imagesByPath[asset.relativePath] else { return nil }
        return { data in
            guard self.processed.insert(image).inserted else {
                throw CatalogExportFileIO.failure("A source image's masks cannot be cloned twice into one package.")
            }
            let source = try NativeMaskArchive(data: data)
            let references = self.referencesByImage[image] ?? []
            let retained = self.retainedByImage[image] ?? []
            let result = try source.cloningMasks(references.map(\.sourceID), preservingMaskIDs: retained)
            guard result.idMaps.count == references.count else {
                throw CatalogExportFileIO.failure("Native mask cloning did not cover every local layer.")
            }
            let roots = Set(result.archive.masks.map(\.id))
            guard retained.isSubset(of: roots) else {
                throw CatalogExportFileIO.failure("Retouch mask UUIDs must remain available in the destination archive.")
            }
            for (reference, ids) in zip(references, result.idMaps) {
                guard let newID = ids[reference.sourceID], roots.contains(newID),
                      self.replacements.updateValue(newID, forKey: reference.layerRowID) == nil else {
                    throw CatalogExportFileIO.failure("A cloned local layer is missing its destination mask.")
                }
            }
            // The native's fresh empty-mask fallback is NOT statically measurable:
            // no export surface exists in AppCoreShared (the package assembly is
            // Main-side, stripped), so the fallback's dimensions and binding cannot
            // be recovered without an exported catalog sample. Failing here stays
            // deliberate - dropping edits or inventing an empty proprietary mask
            // payload would corrupt the archive the same way the native refusal
            // does not.
            return result.archive.serialized()
        }
    }

    func finish() throws -> CatalogExportMaskBindings {
        guard Set(imagesByPath.values) == processed else {
            throw CatalogExportFileIO.failure("All native mask archives must be written before rebinding SQL.")
        }
        return try CatalogExportMaskBindings(graph: graph, replacements: replacements)
    }
}
