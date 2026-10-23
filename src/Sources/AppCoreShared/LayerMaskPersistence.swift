import DataCore
import Foundation
import ImageCore

/// Prepares copy-on-write native mask roots before SQL can reference them.
/// Old roots remain available to other variants, retouching and Undo/Redo.
enum LayerMaskPersistence {
    struct Binding {
        let layer: LayerBase
        let id: String
        let raster: NativeMaskArchive.Raster
        let parameters: NativeMaskArchive.ProceduralParameters?
    }
    struct Plan {
        let bindings: [Binding]
        let file: NativeMaskFileUpdate?
    }

    static func prepare(variant: VariantBase, locals: [LayerBase], reader: DatabaseReader,
                        databaseURL: URL, documentType: Int?, canonicalizingDrawingLayers: Set<String> = [],
                        rasterizingDrawingLayers: Set<String> = [], cleaningAIMetadataLayers: Set<String> = []) throws -> Plan {
        guard locals.contains(where: { $0.mask != nil || $0.linearGradient != nil || $0.radialGradient != nil }) else {
            return Plan(bindings: [], file: nil)
        }
        let location = try location(variant: variant, reader: reader, databaseURL: databaseURL, documentType: documentType)
        let file = try NativeMaskFileUpdate(location: location)
        var archive = try file.originalBytes.map(NativeMaskArchive.init(data:))
        var bindings: [Binding] = []
        var changed = false
        for layer in locals {
            guard layer.mask != nil || layer.linearGradient != nil || layer.radialGradient != nil else { continue }
            guard layer.type == .adjustment else {
                // TODO(native parity): composite/face/clone/heal and differing
                // resolutions require separate native semantics, not flattening.
                throw failure("Only adjustment-layer masks have a proven native save format.")
            }
            let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
            let parameters = try GradientMaskGeometry.parameters(for: layer, dimensions: size)
            // Gray8 storage is proven. TODO(native brush parity): compare the
            // reconstructed Float kernel's coverage/rounding with native stamps;
            // a save/load pixel match does not prove identical brush mathematics.
            let raster: NativeMaskArchive.Raster
            if let parameters {
                raster = try parameters.raster(width: size.width, height: size.height)
                // Validate editing-handle hydration before file/SQL publication.
                if parameters.kind == .linear { _ = try GradientMaskGeometry.linear(parameters, dimensions: size) }
                if parameters.kind == .radial { _ = try GradientMaskGeometry.radial(parameters, dimensions: size) }
            } else {
                guard let samples = layer.mask, samples.allSatisfy(\.isFinite),
                      samples.count == size.width * size.height else {
                    throw failure("Drawing masks require finite samples and known dimensions.")
                }
                let pixels = samples.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
                raster = NativeMaskArchive.Raster(width: size.width, height: size.height, pixels: pixels)
            }
            var cleanedName: Data?
            var metadataOnlySource: UUID?
            if let id = layer.maskUUID.flatMap(UUID.init(uuidString:)), let archive,
               archive.masks.contains(where: { $0.id == id }) {
                // Unsupported/corrupt roots are errors, not permission to flatten them.
                let oldParameters = try archive.proceduralParameters(for: id)
                let old = try archive.raster(for: id)
                guard old.width == raster.width, old.height == raster.height else {
                    throw failure("Native mask resizing requires a proven cross-resolution transform.")
                }
                var sameRepresentation = true
                if canonicalizingDrawingLayers.contains(layer.id) {
                    sameRepresentation = false
                    if oldParameters == nil {
                        sameRepresentation = try archive.drawingAllocation(for: id) == raster.canonicalDrawingAllocation()
                    }
                }
                if rasterizingDrawingLayers.contains(layer.id) { sameRepresentation = oldParameters == nil }
                if cleaningAIMetadataLayers.contains(layer.id) {
                    let originalName = try archive.nameData(for: id)
                    let cleaned = try NativeMaskMetadata.removingAI(from: originalName)
                    if cleaned != originalName { cleanedName = cleaned }
                }
                let sameMask = parameters != nil ? oldParameters == parameters : (old == raster && sameRepresentation)
                if sameMask, cleanedName == nil {
                    // Geometry changes matter even when Gray8 pixels coincide.
                    // No-op pixel saves retain the original procedural parameters.
                    bindings.append(Binding(layer: layer, id: id.uuidString, raster: raster,
                                            parameters: parameters ?? oldParameters))
                    continue
                }
                if sameMask { metadataOnlySource = id }
            }
            // Each changed layer receives its own immutable version. SQL never sees
            // a new ID before its pack is published. A crash before SQL COMMIT leaves
            // only unreferenced roots; all old SQL UUIDs still have their old pixels.
            let id = UUID()
            if let metadataOnlySource, let current = archive {
                // Native metadata updates copy the existing drawing rather than
                // canonicalizing its map. In particular, allocated zero blocks
                // must survive metadata-only Rasterize and subsequent Fill.
                archive = try current.copyingMask(metadataOnlySource, to: id, nameData: cleanedName)
            } else if let parameters {
                let procedural = NativeMaskArchive.ProceduralMask(id: id, width: size.width, height: size.height,
                                                                 parameters: parameters)
                if let current = archive {
                    let sourceID = layer.maskUUID.flatMap(UUID.init(uuidString:)).flatMap { id in
                        current.masks.contains(where: { $0.id == id }) ? id : nil
                    }
                    archive = try current.settingProceduralMask(procedural, copyingMetadataFrom: sourceID)
                }
                else { archive = try NativeMaskArchive.proceduralMasks([procedural]) }
            } else {
                let drawing = NativeMaskArchive.DrawingMask(id: id, raster: raster,
                                                           zeroPadEdges: rasterizingDrawingLayers.contains(layer.id))
                if let current = archive {
                    let sourceID = layer.maskUUID.flatMap(UUID.init(uuidString:)).flatMap { id in
                        current.masks.contains(where: { $0.id == id }) ? id : nil
                    }
                    archive = try current.settingDrawingMask(drawing, copyingMetadataFrom: sourceID)
                }
                else { archive = try NativeMaskArchive.drawingMasks([drawing]) }
            }
            if metadataOnlySource == nil, let cleanedName, let current = archive {
                archive = try current.settingNameData(cleanedName, for: id)
            }
            bindings.append(Binding(layer: layer, id: id.uuidString, raster: raster, parameters: parameters))
            changed = true
        }
        if changed, let archive { try file.stage(archive.serialized()) }
        // TODO(native parity): collect obsolete root versions only once no live layer,
        // retouch reference or undo/history state owns them. Never drop unrelated roots.
        return Plan(bindings: bindings, file: changed ? file : nil)
    }

    static func drawingAllocation(layer: LayerBase, variant: VariantBase, matching raster: NativeMaskArchive.Raster) throws
        -> NativeMaskArchive.DrawingAllocation? {
        guard variant.hasLoadedPersistedLayers, let id = layer.maskUUID.flatMap(UUID.init(uuidString:)) else { return nil }
        guard let databaseURL = DataCoreManager.shared.documentURL else { throw failure("The native mask document is no longer open.") }
        let location = try location(variant: variant, reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
                                    documentType: DataCoreManager.shared.documentType.map(Int.init))
        let archive = try NativeMaskArchive(data: PersistedMaskLoader.read(location.fileURL))
        // A changed pixel producer has already rasterized its source. Otherwise
        // retain the native allocation flags, including referenced all-zero blocks.
        guard try archive.proceduralParameters(for: id) == nil else { return nil }
        guard try archive.raster(for: id) == raster else { return nil }
        return try archive.drawingAllocation(for: id)
    }

    private static func location(variant: VariantBase, reader: DatabaseReader, databaseURL: URL, documentType: Int?) throws
        -> PersistedMaskLoader.Location {
        guard let variantRow = try reader.fetchVariantRows().first(where: { $0["ZVARIANTUUID"] as? String == variant.variantUUID }),
              let imageID = variantRow["ZIMAGE"] as? Int,
              let imageRow = try reader.fetchImageRows().first(where: { $0["Z_PK"] as? Int == imageID }) else {
            throw failure("Mask variant does not have a persisted image owner.")
        }
        let locations = try reader.fetchPathLocationRows().reduce(into: [Int: URL]()) { result, row in
            if let id = row["Z_PK"] as? Int, let url = DatabaseImageLoader.resolveLocation(row, relativeTo: databaseURL.deletingLastPathComponent()) {
                result[id] = url
            }
        }
        let original = DatabaseImageLoader.resolveImagePath(imageRow, root: databaseURL.deletingLastPathComponent(), locations: locations)
        return try PersistedMaskLoader.location(imageRow: imageRow, originalURL: original,
                                                databaseURL: databaseURL, documentType: documentType, requiresMask: false)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeMaskPersistence", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
