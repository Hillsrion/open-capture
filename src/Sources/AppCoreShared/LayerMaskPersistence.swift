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
    }
    struct Plan {
        let bindings: [Binding]
        let file: NativeMaskFileUpdate?
    }

    static func prepare(variant: VariantBase, locals: [LayerBase], reader: DatabaseReader,
                        databaseURL: URL, documentType: Int?) throws -> Plan {
        guard locals.contains(where: { $0.mask != nil }) else { return Plan(bindings: [], file: nil) }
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
        let location = try PersistedMaskLoader.location(imageRow: imageRow, originalURL: original,
                                                        databaseURL: databaseURL, documentType: documentType, requiresMask: false)
        let file = try NativeMaskFileUpdate(location: location)
        var archive = try file.originalBytes.map(NativeMaskArchive.init(data:))
        var bindings: [Binding] = []
        var changed = false
        for layer in locals {
            guard let samples = layer.mask else { continue }
            guard layer.type == .adjustment,
                  layer.linearGradient == nil, layer.radialGradient == nil,
                  layer.maskWidth > 0, layer.maskHeight > 0,
                  samples.allSatisfy(\.isFinite) else {
                // TODO(native parity): serialize newly authored gradient geometry
                // into native procedural parameters, rather than flattening UI
                // geometry. Loaded native procedural pixels can be painted copy-on-
                // write below; unchanged roots retain their original parameters.
                // Composite/face/clone/heal and differing dimensions remain unproven.
                throw failure("Only finite drawing masks with known dimensions can be saved as native rasters.")
            }
            // Gray8 storage is proven. TODO(native brush parity): compare the
            // reconstructed Float kernel's coverage/rounding with native stamps;
            // a save/load pixel match does not prove identical brush mathematics.
            let pixels = samples.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
            let raster = NativeMaskArchive.Raster(width: layer.maskWidth, height: layer.maskHeight, pixels: pixels)
            if let id = layer.maskUUID.flatMap(UUID.init(uuidString:)), let archive,
               archive.masks.contains(where: { $0.id == id }) {
                // Unsupported/corrupt roots are errors, not permission to flatten them.
                let old = try archive.raster(for: id)
                if old == raster {
                    bindings.append(Binding(layer: layer, id: id.uuidString, raster: raster))
                    continue
                }
            }
            // Each changed layer receives its own immutable version. SQL never sees
            // a new ID before its pack is published. A crash before SQL COMMIT leaves
            // only unreferenced roots; all old SQL UUIDs still have their old pixels.
            let id = UUID()
            let drawing = NativeMaskArchive.DrawingMask(id: id, raster: raster)
            if let current = archive { archive = try current.settingDrawingMask(drawing) }
            else { archive = try NativeMaskArchive.drawingMasks([drawing]) }
            bindings.append(Binding(layer: layer, id: id.uuidString, raster: raster))
            changed = true
        }
        if changed, let archive { try file.stage(archive.serialized()) }
        // TODO(native parity): collect obsolete root versions only once no live layer,
        // retouch reference or undo/history state owns them. Never drop unrelated roots.
        return Plan(bindings: bindings, file: changed ? file : nil)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeMaskPersistence", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
