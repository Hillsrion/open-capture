import DataCore
import Foundation
import ImageCore

/// Component-aware commands for owned native graphs. The caller supplies an
/// immutable source pack containing the exact current root plus incoming roots.
/// This is the publication boundary, not a thumbnail-based Luma computation.
public enum LayerNativeMaskEditor {
    // TODO(original initial Luma attachment): acquire an ordinary drawing or
    // gradient's exact persisted root (or owned detached primitive), rather than
    // constructing a source graph by quantizing its Float render cache. This
    // entry point currently requires a loaded compound/cached-Luma descriptor.
    @discardableResult
    public static func apply(_ edit: NativeMaskArchive.GraphEdit, using source: NativeMaskArchive,
                             to layer: LayerBase, in variant: VariantBase,
                             actionName: String = "Edit Mask", expectedDatabaseGeneration: UUID? = nil) throws -> Bool {
        guard variant.isAlive, !variant.isReadOnly, layer.type == .adjustment,
              variant.layers.contains(where: { $0 === layer }), layer.maskLoadingError == nil,
              layer.maskPreviewOwner == nil, let original = layer.nativeMaskAsset,
              layer.mask == original.raster.pixels.map({ Float($0) / 255 }),
              layer.maskWidth == original.raster.width, layer.maskHeight == original.raster.height else {
            throw failure("This layer has no editable, committed native mask graph.")
        }
        let generation = expectedDatabaseGeneration ?? DataCoreManager.shared.databaseGeneration
        guard !variant.hasLoadedPersistedLayers || generation == DataCoreManager.shared.databaseGeneration else {
            throw failure("The active document changed before the native mask edit finished.")
        }
        // Reject stale async computations, not just stale layer UUIDs. Identical
        // coverage can hide changed Luma parameters, names or raw composition.
        guard try source.isolatingMask(original.id).serialized() == original.data else {
            throw failure("The source mask graph changed before this edit could be applied.")
        }
        let result = try source.editingGraph(for: original.id, edit)
        if result.serialized() == original.data { return true }
        let asset: NativeMaskAsset?
        let raster: NativeMaskArchive.Raster
        let parameters: NativeMaskArchive.ProceduralParameters?
        if try result.compositeMask(for: original.id) != nil || result.lumaRangeParameters(for: original.id) != nil {
            let owned = try NativeMaskAsset(archive: result, id: original.id)
            asset = owned; raster = owned.raster; parameters = nil
        } else {
            // TODO(original detached editors): retain an owned primitive's raw
            // Name/CompParam/storage in detached history before enabling collapse
            // without a document. Attached history owns the immutable saved root.
            guard variant.hasLoadedPersistedLayers else {
                throw failure("Collapsing this graph to a primitive requires an attached document.")
            }
            asset = nil
            raster = try result.raster(for: original.id)
            parameters = try result.proceduralParameters(for: original.id)
            let size = GradientMaskGeometry.Dimensions(width: raster.width, height: raster.height)
            if let parameters {
                if parameters.kind == .linear { _ = try GradientMaskGeometry.linear(parameters, dimensions: size) }
                if parameters.kind == .radial { _ = try GradientMaskGeometry.radial(parameters, dimensions: size) }
            }
        }
        let previous = COVariantHistorySnapshot(variant: variant)
        var committed = false
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: actionName) {
            if let asset { layer.setNativeMaskAsset(asset) }
            else {
                layer.setMask(raster.pixels.map { Float($0) / 255 }, width: raster.width, height: raster.height)
                // Geometry was validated before opening the history transaction.
                try? GradientMaskGeometry.hydrate(layer, parameters: parameters)
            }
            variant.isModified = true
            committed = MaskEditPersistence.commit(variant, restoring: previous, expectedDatabaseGeneration: generation,
                                                   nativePrimitiveReplacements: asset == nil ? [layer.id: result] : [:])
        }
        if committed {
            layer.objectWillChange.send()
            variant.objectWillChange.send()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        }
        // TODO(original UI): the Luma session still needs the distinct developed
        // guide destination 23, component selection, owned preview and Apply/Cancel.
        return committed
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeMaskGraphCommand", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
