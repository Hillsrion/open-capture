import DataCore
import Foundation
import ImageCore

/// Component-aware commands for owned native graphs. The caller supplies an
/// immutable source pack containing the exact current root plus incoming roots.
/// This is the publication boundary, not a thumbnail-based Luma computation.
public enum LayerNativeMaskEditor {
    /// Publish an already validated worker result (preview and Apply use the same
    /// owned graph). Reacquire the source binding, but never redevelop the guide
    /// or rerasterize the graph on the UI thread merely to save it.
    @discardableResult
    public static func publish(_ asset: NativeMaskAsset, replacing original: NativeMaskArchive,
                               to layer: LayerBase, in variant: VariantBase,
                               expectedDatabaseGeneration: UUID) throws -> Bool {
        let current = try source(for: layer, in: variant, expectedDatabaseGeneration: expectedDatabaseGeneration)
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        guard current.masks.first?.id == asset.id, original.masks.count == 1,
              original.serialized() == current.serialized(),
              asset.raster.width == size.width, asset.raster.height == size.height else {
            throw failure("The source mask changed before the prepared graph could be published.")
        }
        if asset.data == current.serialized() { return true }
        let previous = COVariantHistorySnapshot(variant: variant)
        var committed = false
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Luma Range Mask") {
            layer.setNativeMaskAsset(asset)
            variant.isModified = true
            committed = MaskEditPersistence.commit(variant, restoring: previous,
                expectedDatabaseGeneration: expectedDatabaseGeneration)
        }
        if committed {
            layer.objectWillChange.send()
            variant.objectWillChange.send()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        }
        return committed
    }

    /// Capture before asynchronous computation. Primitive roots are read-only
    /// acquisitions from their exact SQL/file binding, never Float re-encodings.
    /// Async callers must retain the starting databaseGeneration and pass it to
    /// both acquisition and Apply; an archive alone is not a document token.
    public static func source(for layer: LayerBase, in variant: VariantBase,
                              expectedDatabaseGeneration: UUID? = nil) throws -> NativeMaskArchive {
        guard variant.isAlive, !variant.isReadOnly, layer.type == .adjustment,
              variant.layers.contains(where: { $0 === layer }), layer.maskLoadingError == nil,
              layer.maskPreviewOwner == nil else {
            throw failure("This layer has no editable, committed native mask.")
        }
        let generation = expectedDatabaseGeneration ?? DataCoreManager.shared.databaseGeneration
        guard !variant.hasLoadedPersistedLayers || generation == DataCoreManager.shared.databaseGeneration else {
            throw failure("The active document changed before the native mask edit finished.")
        }
        if let asset = layer.nativeMaskAsset {
            guard layer.nativeProceduralParameters == nil, layer.linearGradient == nil, layer.radialGradient == nil,
                  layer.mask == asset.raster.pixels.map({ Float($0) / 255 }),
                  layer.maskWidth == asset.raster.width, layer.maskHeight == asset.raster.height else {
                throw failure("Native graph coverage and parameters no longer match.")
            }
            return asset.archive
        }
        if layer.hasUnboundEmptyMask {
            // A NEW unbound layer has known native empty-drawing semantics.
            // This is not permission to reconstruct missing persisted roots or
            // arbitrary dirty/detached Float masks and discard their metadata.
            try LayerMaskPersistence.validateEmptyBinding(layer: layer, variant: variant)
            let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
            guard (1...16384).contains(size.width), (1...16384).contains(size.height),
                  size.width * size.height <= 64 * 1024 * 1024 else {
                throw failure("An empty mask requires the full source image grid.")
            }
            return try NativeMaskArchive.drawingMasks([.init(id: layer.unboundEmptyMaskID,
                raster: .init(width: size.width, height: size.height,
                              pixels: Array(repeating: 0, count: size.width * size.height)))])
        }
        return try LayerMaskPersistence.ownedPrimitiveMask(layer: layer, variant: variant)
    }

    /// Attaches an already computed, source-grid Luma cache. The native user
    /// actions support Add/Intersect/Subtract, not an implicit multiplication.
    /// Guide generation and dialog preview ownership remain separate work.
    @discardableResult
    public static func addLuma(_ mask: NativeMaskArchive.CachedLumaMask,
                               mode: NativeMaskCompositionParameters.Mode, using source: NativeMaskArchive,
                               to layer: LayerBase, in variant: VariantBase,
                               expectedDatabaseGeneration: UUID? = nil) throws -> Bool {
        guard mode == .add || mode == .intersect || mode == .subtract else {
            throw failure("Luma attachment supports Add, Intersect or Subtract.")
        }
        guard let rootID = layer.nativeMaskAsset?.id ?? layer.maskUUID.flatMap(UUID.init(uuidString:))
                ?? (layer.hasUnboundEmptyMask ? layer.unboundEmptyMaskID : nil) else {
            throw failure("The Luma source has no native root binding.")
        }
        // A caller may retain a shared per-image pack, not only source(for:)'s
        // owned projection. Select the actual bound root, never the first root.
        let owned = try source.isolatingMask(rootID)
        let asset = try NativeLumaRangeMask.attaching(mask, to: owned, operation: .add(mode))
        return try publish(asset, replacing: owned, to: layer, in: variant,
                           expectedDatabaseGeneration: expectedDatabaseGeneration ?? DataCoreManager.shared.databaseGeneration)
    }
    @discardableResult
    public static func apply(_ edit: NativeMaskArchive.GraphEdit, using source: NativeMaskArchive,
                             to layer: LayerBase, in variant: VariantBase,
                             actionName: String = "Edit Mask", expectedDatabaseGeneration: UUID? = nil) throws -> Bool {
        let generation = expectedDatabaseGeneration ?? DataCoreManager.shared.databaseGeneration
        let current = try self.source(for: layer, in: variant, expectedDatabaseGeneration: generation)
        guard let rootID = current.masks.first?.id else { throw failure("The source mask has no root.") }
        // Reject stale async computations, not just stale layer UUIDs. Identical
        // coverage can hide changed Luma parameters, names or raw composition.
        guard try source.isolatingMask(rootID).serialized() == current.serialized() else {
            throw failure("The source mask graph changed before this edit could be applied.")
        }
        let result = try source.editingGraph(for: rootID, edit)
        if result.serialized() == current.serialized() { return true }
        let asset: NativeMaskAsset?
        let raster: NativeMaskArchive.Raster
        let parameters: NativeMaskArchive.ProceduralParameters?
        if try result.compositeMask(for: rootID) != nil || result.lumaRangeParameters(for: rootID) != nil {
            let owned = try NativeMaskAsset(archive: result, id: rootID)
            asset = owned; raster = owned.raster; parameters = nil
        } else {
            // TODO(original detached editors): retain an owned primitive's raw
            // Name/CompParam/storage in detached history before enabling collapse
            // without a document. Attached history owns the immutable saved root.
            guard variant.hasLoadedPersistedLayers else {
                throw failure("Collapsing this graph to a primitive requires an attached document.")
            }
            asset = nil
            raster = try result.raster(for: rootID)
            parameters = try result.proceduralParameters(for: rootID)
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
        // The Luma session now publishes a prepared asset through publish().
        // TODO(original parity): native development/color pixels, imported cover
        // payloads and complete submask tree/selection interaction remain open.
        return committed
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeMaskGraphCommand", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
