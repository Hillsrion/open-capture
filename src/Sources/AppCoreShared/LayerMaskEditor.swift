import DataCore
import Foundation
import ImageCore

/// Native mask commands share publication, rollback and one-step history.
public enum LayerMaskEditor {
    public enum Operation: String, CaseIterable {
        case invert = "Invert Mask", fill = "Fill Mask", clear = "Clear Mask", rasterize = "Rasterize Mask"
    }

    public static func supports(_ operation: Operation, layer: LayerBase, variant: VariantBase) -> Bool {
        // Every persisted mask command reconciles the stack, including a
        // repeated Clear after type-zero Cover has become a plain drawing.
        guard variant.layers.allSatisfy({ $0.maskPreviewOwner == nil }) else { return false }
        if operation == .clear, layer.nativeMaskAsset?.coverMetadata != nil {
            return NativeCoverArrowTransaction.supportsClearMask(on: layer, in: variant)
        }
        guard variant.isAlive, !variant.isReadOnly, layer.type == .adjustment,
              variant.layers.contains(where: { $0 === layer }), layer.maskLoadingError == nil,
              layer.mask != nil || layer.maskUUID == nil else { return false }
        // TODO(original selected-submask commands): loaded native graph coverage
        // is a render cache, not permission to flatten its editable components.
        guard layer.nativeMaskAsset == nil else { return false }
        // MOVariant checks hasFillMaskSupport; IC_MaskFill rejects native types
        // 1/3/4 with 202. Never silently flatten a gradient to enable this command.
        if operation == .fill {
            return layer.nativeProceduralParameters == nil && layer.linearGradient == nil && layer.radialGradient == nil
        }
        return true
    }

    @discardableResult
    public static func apply(_ operation: Operation, to layer: LayerBase, in variant: VariantBase) throws -> Bool {
        guard supports(operation, layer: layer, variant: variant) else {
            // Measured BLOCKED(original parity): repair arrows already have their
            // dedicated command (NativeCoverArrowTransaction, the measured cover
            // law). Face submask selection is blocked on the compiled face-matting
            // engine (IC::Automation::SmartAnalysis::GetFaceStatistics 0x1ad558f,
            // GetFaceMaskRGB16's GrabCut pipeline). Compound submask selection is
            // Main-side UI state, stripped in this binary; the port's SubmaskMenuEditor
            // implements the measured menu taxonomy. Do not reinterpret a missing or
            // opaque root as an empty drawing or edit the Background, clone/heal
            // layer or a stale pre-Undo layer instance.
            throw failure("This mask does not support \(operation.rawValue).")
        }
        if operation == .clear, layer.nativeMaskAsset?.coverMetadata != nil {
            return try NativeCoverArrowTransaction.clearMask(on: layer, in: variant)
        }
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        let count = size.width.multipliedReportingOverflow(by: size.height)
        guard size.width > 0, size.height > 0, !count.overflow, count.partialValue <= 64 * 1024 * 1024 else {
            throw failure("Mask dimensions exceed the supported pixel limit.")
        }
        if let samples = layer.mask {
            guard samples.count == count.partialValue, samples.allSatisfy(\.isFinite) else {
                throw failure("Mask coverage must be finite and match the original dimensions.")
            }
        }
        let original = try GradientMaskGeometry.parameters(for: layer, dimensions: size)
        let parameters: NativeMaskArchive.ProceduralParameters?
        let pixels: [UInt8]
        switch operation {
        case .invert:
            if let original {
                let inverse = try original.inverted()
                parameters = inverse
                pixels = try inverse.raster(width: size.width, height: size.height).pixels
                if inverse.kind == .linear { _ = try GradientMaskGeometry.linear(inverse, dimensions: size) }
                if inverse.kind == .radial { _ = try GradientMaskGeometry.radial(inverse, dimensions: size) }
            } else {
                parameters = nil
                // CDrawBuf::Invert complements Gray8, not unquantized Float pixels.
                pixels = layer.mask?.map { 255 - UInt8((min(max($0, 0), 1) * 255).rounded()) }
                    ?? Array(repeating: 255, count: count.partialValue)
            }
        case .fill:
            guard original == nil else { throw failure("Rasterize this procedural mask before filling it.") }
            parameters = nil
            let source = layer.mask?.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
                ?? Array(repeating: 0, count: count.partialValue)
            let raster = NativeMaskArchive.Raster(width: size.width, height: size.height, pixels: source)
            let allocation = try LayerMaskPersistence.drawingAllocation(layer: layer, variant: variant, matching: raster)
            pixels = try raster.fillingHoles(allocation: allocation).pixels
        case .clear:
            // IC_MaskClear returns an empty DRAWING with the same dimensions.
            // Keep a durable native root, rather than dropping ZMASKUUID/geometry.
            parameters = nil
            pixels = Array(repeating: 0, count: count.partialValue)
        case .rasterize:
            parameters = nil
            if let original {
                // Native evaluates full 512x512 requests, including off-image
                // pixels that advance noise before clipping each stored tile.
                pixels = try original.rasterized(width: size.width, height: size.height).pixels
            } else {
                // Native CopyLocked preserves an already-drawing source. Still
                // reconcile attached bindings left dirty by a pixel-only producer.
                pixels = layer.mask?.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
                    ?? Array(repeating: 0, count: count.partialValue)
            }
        }
        let samples = pixels.map { Float($0) / 255 }
        let unchanged = layer.mask == samples && original == parameters && layer.nativeProceduralParameters == parameters
        // A pixel-only producer may clear the runtime descriptor while retaining
        // a UUID bound to DIFFERENT persisted pixels/type. Attached no-ops still
        // reconcile that binding, especially Clear's procedural-to-drawing change.
        if unchanged, !variant.hasLoadedPersistedLayers { return true }
        let previous = COVariantHistorySnapshot(variant: variant)
        let generation = DataCoreManager.shared.databaseGeneration
        var committed = false
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: operation.rawValue) {
            if !unchanged {
                layer.setMask(samples, width: size.width, height: size.height)
                try? GradientMaskGeometry.hydrate(layer, parameters: parameters)
                variant.isModified = true
            }
            // Equal pixels do not imply equal native representation: Clear resets
            // procedural/allocation state; Fill canonicalizes referenced zero
            // blocks. Otherwise a second Fill could incorrectly stay empty forever.
            committed = MaskEditPersistence.commit(variant, restoring: previous, expectedDatabaseGeneration: generation,
                                                   canonicalizingDrawingLayers: parameters == nil && operation != .rasterize ? [layer.id] : [],
                                                   rasterizingDrawingLayers: operation == .rasterize ? [layer.id] : [],
                                                   cleaningAIMetadataLayers: operation == .clear || operation == .rasterize ? [layer.id] : [])
        }
        if committed {
            layer.objectWillChange.send()
            variant.objectWillChange.send()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        }
        return committed
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeMaskCommand", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
