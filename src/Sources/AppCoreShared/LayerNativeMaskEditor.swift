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
    /// `renamingLayerTo` carries the apply's measured layer rename (the
    /// flat-to-compound promotion's defaultGroupName leg) INTO the same
    /// "Luma Range Mask" transaction.
    @discardableResult
    public static func publish(_ asset: NativeMaskAsset, replacing original: NativeMaskArchive,
                               to layer: LayerBase, in variant: VariantBase,
                               expectedDatabaseGeneration: UUID,
                               renamingLayerTo: String? = nil) throws -> Bool {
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
            if let renamingLayerTo { layer.name = renamingLayerTo }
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

    /// The measured component-editing target (COMPOSITE_NOTES.md "Component
    /// editing"): the original strokes the compound's SELECTED component and
    /// re-composes, and the composition reads the frozen component copies
    /// stored inside the root - so a gesture resolves this once, stamps the
    /// component raster, and rewrites the child through settingComponentRaster
    /// at commit. The archive is the asset's isolated pack; `assetData` is its
    /// serialized form for mid-gesture staleness checks.
    public struct NativeComponentEditTarget {
        public let archive: NativeMaskArchive
        public let assetData: Data
        public let rootID: UUID
        public let componentID: UUID
        public let raster: NativeMaskArchive.Raster
        public let components: [Component]
        /// The selected component's own native MaskType is procedural (1/3/4):
        /// the measured deposit asks the rasterize alert for such a target
        /// before the stroke begins.
        public let componentIsProcedural: Bool
        /// The selected component's raw native MaskType. The Refine/Feather
        /// dialogs' measured `isParametric` (ImageProcessing 0x3d1c) is the
        /// {3, 4} gradient kinds ONLY - not the constant fill (1), not the
        /// cached Luma (257), not a drawing (0) - so their Apply gate reads
        /// this raw value rather than `componentIsProcedural`.
        public let componentMaskType: UInt32
        /// The selected component's own native MaskType is the cached-Luma
        /// (257): the measured deposit resolves it by its SELECTED INDEX
        /// (selectedMaskForOperationClass's selection test block, ImageProcessing
        /// 0x5b9c - the test is `index == selectedSubmaskIndex`, not a type
        /// test), the compile takes the 257 operand directly (the luma-deposit
        /// golden) and the flatten REPLACES the child with a drawing at the
        /// commit - no rasterize alert fires (the measured isParametric is
        /// maskType in {3, 4} only).
        public let componentIsCachedLuma: Bool

        public struct Component {
            public let id: UUID
            public let enabled: Bool
            public let mode: NativeMaskCompositionParameters.Mode?
            public let raster: NativeMaskArchive.Raster
        }

        /// The compound's composed Gray8 coverage with one component's raster
        /// substituted (the stroke preview). The measured raw path: disabled
        /// children are skipped, the first enabled child is copied regardless
        /// of its mode, each subsequent enabled child blends in list order,
        /// and component opacity is never multiplied.
        public func composedCoverage(substituting raster: NativeMaskArchive.Raster,
                                     for componentID: UUID) throws -> [UInt8] {
            var composed: [UInt8]?
            for component in components {
                guard component.enabled else { continue }
                let pixels = component.id == componentID ? raster.pixels : component.raster.pixels
                if composed == nil { composed = pixels }
                else if let mode = component.mode {
                    composed = try NativeMaskCompositionParameters.blending(pixels, over: composed ?? [], mode: mode)
                }
            }
            return composed ?? [UInt8](repeating: 0, count: raster.pixels.count)
        }
    }

    /// Resolves the compound's selected drawing component for a gesture. The
    /// native submask selection is `SelectedSubmaskIndex` in the root's name
    /// metadata (-1 when absent); an absent or out-of-range selection falls
    /// back to the first component, matching the original's chain-head
    /// behavior. The full source validation (display-cache equality, preview
    /// ownership, document generation) runs first; a non-drawing selection
    /// or an unreadable component refuses without redirecting the gesture.
    /// The port's `maskByRasterizingMask:` for the layer's procedural mask
    /// primitive (the measured ImageProcessing 0x4960: the engine's
    /// rasterizeMask:error: plus the reload, with the AI metadata stripped):
    /// the parametric mask is replaced by its evaluated raster and the
    /// parametric editing state cleared, so the deposited strokes survive
    /// later gradient re-evaluation.
    @discardableResult
    public static func rasterizeProceduralMask(of layer: LayerBase) throws -> Bool {
        guard let parameters = layer.nativeProceduralParameters,
              layer.maskWidth > 0, layer.maskHeight > 0 else { return false }
        let raster = try parameters.raster(width: layer.maskWidth, height: layer.maskHeight)
        layer.setMask(raster.pixels.map { Float($0) / 255 }, width: raster.width, height: raster.height)
        try GradientMaskGeometry.hydrate(layer, parameters: nil)
        return true
    }

    /// The cached-luma leg of the measured flat deposit (the oracle's
    /// luma-deposit golden): the engine's IC_MaskCompositeBuild ACCEPTS a
    /// type-257 operand in both orders, and the IC_MaskRasterize flatten
    /// REPLACES the 257 with a type-0 drawing. The deposit therefore
    /// converts its luma target into a plain drawing: the asset is
    /// dropped - the samples (the cached raster) and the ZMASKUUID
    /// binding stay - so the stroke deposits onto the samples and the
    /// persistence re-binds the changed pixels as a drawing archive under
    /// the same UUID, destroying the 257 record and its LumaRange
    /// parameters exactly like the flatten. No rasterize alert fires for
    /// this target (the measured isParametric is maskType in {3, 4}).
    public static func convertingLumaMaskToDrawing(on layer: LayerBase) {
        guard let asset = layer.nativeMaskAsset, asset.kind == .luma else { return }
        layer.nativeMaskAsset = nil
    }

    /// The compound leg of the measured rasterize: the SELECTED component (the
    /// deposit's target submask) is a procedural child copy, and
    /// `maskByRasterizingMask:` converts it into a drawing child with its
    /// evaluated coverage before the deposit continues - the recomposed root's
    /// coverage is unchanged, and the following stroke can rewrite the child
    /// surgically. A selected drawing child (or no compound at all) is a no-op.
    @discardableResult
    public static func rasterizeProceduralComponent(of layer: LayerBase) throws -> Bool {
        guard let asset = layer.nativeMaskAsset,
              let composite = try asset.archive.compositeMask(for: asset.id) else { return false }
        let selection = NativeMaskMetadata.selectedSubmaskIndex(in: composite.nameData)
        let index = (0..<composite.components.count).contains(selection) ? selection : 0
        guard composite.components.indices.contains(index) else { return false }
        let component = composite.components[index]
        guard [1, 3, 4].contains(component.maskType) else { return false }
        let updated = try asset.archive.rasterizingComponent(component.id, in: asset.id)
        let converted = try NativeMaskAsset(archive: updated, id: asset.id)
        layer.setNativeMaskAsset(converted)
        return true
    }

    public static func editableDrawingComponent(for layer: LayerBase, in variant: VariantBase,
                                                 expectedDatabaseGeneration: UUID? = nil) throws -> NativeComponentEditTarget? {
        guard let asset = layer.nativeMaskAsset, asset.coverMetadata == nil else { return nil }
        _ = try source(for: layer, in: variant, expectedDatabaseGeneration: expectedDatabaseGeneration)
        guard let composite = try asset.archive.compositeMask(for: asset.id) else { return nil }
        let selection = NativeMaskMetadata.selectedSubmaskIndex(in: composite.nameData)
        let index = (0..<composite.components.count).contains(selection) ? selection : 0
        guard composite.components.indices.contains(index) else { return nil }
        let component = composite.components[index]
        // The measured selected-component coverage: a drawing child reads its
        // own Map, a cached-Luma (257) child reads its cached raster (the plain
        // raster(for:) refuses the 257 shape by design; the deposit's own
        // conversion is its only reader).
        let componentIsCachedLuma = component.maskType == 257
        let raster: NativeMaskArchive.Raster
        if componentIsCachedLuma {
            guard let cached = try component.archive.cachedLumaMask(for: component.id) else { return nil }
            raster = cached.raster
            // The commit proof for the luma leg: the replace conversion must
            // be able to take the child (the drawing rewrite's no-op proof
            // does not apply to a 257 child).
            _ = try asset.archive.convertingComponentRaster(raster, for: component.id, in: asset.id)
        } else {
            raster = try component.archive.raster(for: component.id)
            // The surgical rewrite accepts only drawing children; a no-op rewrite
            // with the component's own raster proves the component can take it.
            _ = try asset.archive.settingComponentRaster(raster, for: component.id, in: asset.id)
        }
        var components: [NativeComponentEditTarget.Component] = []
        for entry in composite.components {
            let entryRaster: NativeMaskArchive.Raster
            if entry.maskType == 257 {
                guard let cached = try entry.archive.cachedLumaMask(for: entry.id) else { return nil }
                entryRaster = cached.raster
            } else {
                guard let plain = try? entry.archive.raster(for: entry.id) else { return nil }
                entryRaster = plain
            }
            components.append(.init(id: entry.id, enabled: entry.composition.enabled,
                                    mode: entry.composition.mode, raster: entryRaster))
        }
        return NativeComponentEditTarget(archive: asset.archive, assetData: asset.data,
                                         rootID: asset.id, componentID: component.id,
                                         raster: raster, components: components,
                                         componentIsProcedural: [1, 3, 4].contains(component.maskType),
                                         componentMaskType: component.maskType,
                                         componentIsCachedLuma: componentIsCachedLuma)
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
        // The measured apply names the incoming Luma mask before the add
        // (AppCoreShared 0x3d2724..0x3d274c: uniqueSubmaskName:targetMask:
        // over the SUBMASK_LUMA template).
        let submaskName: String
        if let graph = try owned.compositeMask(for: rootID) {
            submaskName = SubmaskNaming.uniqueSubmaskName(SubmaskNaming.lumaSubmaskTemplate,
                                                          over: graph.components)
        } else {
            submaskName = SubmaskNaming.uniqueName(SubmaskNaming.lumaSubmaskTemplate, over: [])
        }
        let asset = try NativeLumaRangeMask.attaching(mask, to: owned, operation: .add(mode),
                                                      newSubmaskName: submaskName)
        return try publish(asset, replacing: owned, to: layer, in: variant,
                           expectedDatabaseGeneration: expectedDatabaseGeneration ?? DataCoreManager.shared.databaseGeneration)
    }

    /// The original's "Add Submask" action family (submaskAddLinearGradient:
    /// and its Subtract/Intersect siblings): the incoming primitive becomes a
    /// NEW component of the layer's compound. The primitive must be an
    /// independent root at the compound's exact grid; its own CompParam
    /// carries the requested mode because the import and the graph add keep
    /// child composition records verbatim. The tool's measured flat dispatch
    /// also composes a flat cached-Luma root (type >= 255) into a compound
    /// through the same add; pass requiringCompound: false for that leg.
    @discardableResult
    public static func addSubmask(_ incoming: NativeMaskArchive, id: UUID,
                                  composition: NativeMaskCompositionParameters,
                                  to layer: LayerBase, in variant: VariantBase,
                                  actionName: String = "Add Submask",
                                  requiringCompound: Bool = true,
                                  expectedDatabaseGeneration: UUID? = nil) throws -> Bool {
        guard let mode = composition.mode, mode == .add || mode == .intersect || mode == .subtract else {
            throw failure("Submask attachment supports Add, Intersect or Subtract.")
        }
        let generation = expectedDatabaseGeneration ?? DataCoreManager.shared.databaseGeneration
        let pack = try source(for: layer, in: variant, expectedDatabaseGeneration: generation)
        if requiringCompound {
            guard let rootID = layer.nativeMaskAsset?.id,
                  try pack.compositeMask(for: rootID) != nil else {
                throw failure("The selected layer has no compound mask to add a submask to.")
            }
        }
        let primitive = try incoming.settingCompositionParameters(composition, for: id)
        let clone = try pack.importingMask(from: primitive, id: id)
        // The import rebinds the incoming root to a fresh UUID (the single-root
        // identity law); the graph add targets the rebound root.
        guard let importedID = clone.idMap[id] else {
            throw failure("The submask could not be imported into the compound.")
        }
        return try apply(.add(sourceID: importedID), using: clone.archive, to: layer, in: variant,
                         actionName: actionName, expectedDatabaseGeneration: generation)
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
        // Measured BLOCKED(original parity): native development/color pixels ride the
        // compiled composite engine (IC_MaskCompositeBuild), the imported cover
        // payload law is the measured NativeMaskArchive Cover chunks (COVER_NOTES:
        // version 2, mask index, type, arrow count), and the full submask
        // tree/selection interaction is Main-side UI state.
        return committed
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeMaskGraphCommand", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
