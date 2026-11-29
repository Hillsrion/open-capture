import DataCore
import Foundation
import ImageCore

extension Notification.Name {
    public static let COVariantProcessSettingsDidChange = Notification.Name("COVariantProcessSettingsDidChange")
}

/// One native gradient edit is one history transaction and immutable mask version.
public enum GradientMaskEditor {
    @discardableResult
    public static func applyLinear(_ gradient: LinearGradientMask, to variant: VariantBase) throws -> Bool {
        if let (layer, size) = try toolTarget(variant) {
            let parameters = try GradientMaskGeometry.parameters(linear: gradient, dimensions: size)
            return try applyToolGradient(parameters, layer: layer, size: size, variant: variant,
                                         name: "Linear Gradient Mask")
        }
        let layer = try target(variant)
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        let parameters = try GradientMaskGeometry.parameters(linear: gradient, dimensions: size,
                                                             previous: layer.nativeProceduralParameters)
        return try apply(parameters, dimensions: size, layer: layer, variant: variant, name: "Linear Gradient Mask")
    }

    @discardableResult
    public static func applyRadial(_ gradient: RadialGradientMask, to variant: VariantBase) throws -> Bool {
        if let (layer, size) = try toolTarget(variant) {
            let parameters = try GradientMaskGeometry.parameters(radial: gradient, dimensions: size)
            return try applyToolGradient(parameters, layer: layer, size: size, variant: variant,
                                         name: "Radial Gradient Mask")
        }
        let layer = try target(variant)
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        let parameters = try GradientMaskGeometry.parameters(radial: gradient, dimensions: size,
                                                             previous: layer.nativeProceduralParameters)
        return try apply(parameters, dimensions: size, layer: layer, variant: variant, name: "Radial Gradient Mask")
    }

    /// The gradient TOOL on a native compound layer - the measured
    /// LocalAdjustmentMask maskByUpdatingOrAddingComponent:type:error:
    /// dispatch (ImageProcessing disassembly 0x65b8): the layer's SELECTED
    /// component is replaced by the incoming gradient, or - with no
    /// selection - the topmost component of the matching procedural kind;
    /// with no match at all the gradient is ADDED as a new component with
    /// the default composition (enabled, opacity 1, add). The replace keeps
    /// the old component's 16-byte composition record and position; the
    /// selection index carries over to the published result. Cached Luma
    /// and cover assets still refuse (their flat dispatch is a separate
    /// measured policy).
    private static func toolTarget(_ variant: VariantBase) throws -> (LayerBase, GradientMaskGeometry.Dimensions)? {
        guard variant.isAlive, !variant.isReadOnly, let layer = variant.activeLayer,
              layer.type == .adjustment, let asset = layer.nativeMaskAsset,
              asset.kind == .composite || asset.kind == .luma else { return nil }
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        return (layer, size)
    }

    private static func applyToolGradient(_ parameters: NativeMaskArchive.ProceduralParameters,
                                         layer: LayerBase, size: GradientMaskGeometry.Dimensions,
                                         variant: VariantBase, name: String) throws -> Bool {
        let id = UUID()
        let primitive = try NativeMaskArchive.proceduralMasks([
            .init(id: id, width: size.width, height: size.height, parameters: parameters)
        ])
        guard let asset = layer.nativeMaskAsset else {
            throw NSError(domain: "NativeGradientMask", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "The selected layer has no compound mask for the gradient tool."
            ])
        }
        if let graph = try asset.archive.compositeMask(for: asset.id) {
            let selection = NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData)
            if selection >= 0, selection < graph.components.count {
                return try replaceComponent(graph.components[selection], with: primitive, id: id,
                                            layer: layer, variant: variant, name: name)
            }
            if let matching = try graph.components.first(where: { component in
                try component.archive.proceduralParameters(for: component.id)?.kind == parameters.kind
            }) {
                return try replaceComponent(matching, with: primitive, id: id,
                                            layer: layer, variant: variant, name: name)
            }
        }
        // No target: the ADD leg. On a compound this appends a new
        // component; on a flat cached-Luma root (type 257 >= 255) the same
        // measured flat dispatch composes the root into a compound under
        // the old UUID, with the incoming carrying the default record.
        return try LayerNativeMaskEditor.addSubmask(primitive, id: id,
                                                    composition: .init(enabled: true, opacity: 1, mode: .add),
                                                    to: layer, in: variant, actionName: name,
                                                    requiringCompound: false)
    }

    /// The measured replace leg: the incoming inherits the target's
    /// composition record (the original reads getMaskCompositionParameters
    /// and re-attaches them around maskByReplacingComponent; the port's
    /// graph replace keeps the old 16-byte record and position verbatim).
    private static func replaceComponent(_ component: NativeMaskArchive.CompositeMask.Component,
                                         with primitive: NativeMaskArchive, id: UUID,
                                         layer: LayerBase, variant: VariantBase, name: String) throws -> Bool {
        let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
        let clone = try source.importingMask(from: primitive, id: id)
        guard let importedID = clone.idMap[id] else {
            throw NSError(domain: "NativeGradientMask", code: 6, userInfo: [
                NSLocalizedDescriptionKey: "The gradient could not be imported into the compound."
            ])
        }
        return try LayerNativeMaskEditor.apply(.replace(componentID: component.id, sourceID: importedID),
                                                using: clone.archive, to: layer, in: variant, actionName: name)
    }

    /// The drag preview on a native target: the SAME measured update-or-add
    /// dispatch the commit applies (applyToolGradient), built IN MEMORY over
    /// the frozen committed asset - never published, no history, no model
    /// access. Pure archive work, safe off the main thread. Covers refuse at
    /// commit (toolTarget); callers refuse them the same way.
    public static func toolPreviewRaster(_ parameters: NativeMaskArchive.ProceduralParameters,
                                         of asset: NativeMaskAsset,
                                         size: GradientMaskGeometry.Dimensions) throws -> NativeMaskArchive.Raster {
        let id = UUID()
        let primitive = try NativeMaskArchive.proceduralMasks([
            .init(id: id, width: size.width, height: size.height, parameters: parameters)
        ])
        let rootID = asset.id
        if let graph = try asset.archive.compositeMask(for: rootID) {
            let selection = NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData)
            let component: NativeMaskArchive.CompositeMask.Component?
            if selection >= 0, selection < graph.components.count {
                component = graph.components[selection]
            } else {
                component = try graph.components.first {
                    try $0.archive.proceduralParameters(for: $0.id)?.kind == parameters.kind
                }
            }
            if let component {
                // The replace keeps the old component's 16-byte composition
                // record and position; the import rebinds the incoming root.
                let clone = try asset.archive.importingMask(from: primitive, id: id)
                guard let importedID = clone.idMap[id] else {
                    throw NSError(domain: "NativeGradientMask", code: 6, userInfo: [
                        NSLocalizedDescriptionKey: "The gradient could not be imported into the compound."
                    ])
                }
                let result = try clone.archive.editingGraph(for: rootID,
                    .replace(componentID: component.id, sourceID: importedID))
                return try NativeMaskAsset(archive: result, id: rootID).raster
            }
        }
        // The ADD leg: a compound appends a new component with the default
        // record; a flat cached-Luma root composes into a compound under the
        // old UUID - the same measured flat dispatch the commit applies.
        let composed = try primitive.settingCompositionParameters(
            .init(enabled: true, opacity: 1, mode: .add), for: id)
        let clone = try asset.archive.importingMask(from: composed, id: id)
        guard let importedID = clone.idMap[id] else {
            throw NSError(domain: "NativeGradientMask", code: 6, userInfo: [
                NSLocalizedDescriptionKey: "The gradient could not be imported into the compound."
            ])
        }
        let result = try clone.archive.editingGraph(for: rootID, .add(sourceID: importedID))
        return try NativeMaskAsset(archive: result, id: rootID).raster
    }

    /// The original's gradient submask family (submaskAddLinearGradient:,
    /// submaskSubtractLinearGradient:, submaskIntersectLinearGradient:): the
    /// gradient becomes a NEW component of the layer's compound instead of
    /// replacing its mask. The layer must hold a native compound.
    @discardableResult
    public static func applyLinearSubmask(_ gradient: LinearGradientMask,
                                         mode: NativeMaskCompositionParameters.Mode,
                                         to variant: VariantBase) throws -> Bool {
        let (layer, size) = try submaskTarget(variant)
        let parameters = try GradientMaskGeometry.parameters(linear: gradient, dimensions: size)
        return try applySubmask(parameters, mode: mode, name: "Add Linear Gradient Submask",
                               layer: layer, size: size, variant: variant)
    }

    /// submaskAddRadialGradient: and its Subtract/Intersect siblings.
    @discardableResult
    public static func applyRadialSubmask(_ gradient: RadialGradientMask,
                                          mode: NativeMaskCompositionParameters.Mode,
                                          to variant: VariantBase) throws -> Bool {
        let (layer, size) = try submaskTarget(variant)
        let parameters = try GradientMaskGeometry.parameters(radial: gradient, dimensions: size)
        return try applySubmask(parameters, mode: mode, name: "Add Radial Gradient Submask",
                               layer: layer, size: size, variant: variant)
    }

    private static func submaskTarget(_ variant: VariantBase) throws -> (LayerBase, GradientMaskGeometry.Dimensions) {
        guard variant.isAlive, !variant.isReadOnly, let layer = variant.activeLayer,
              layer.type == .adjustment, layer.nativeMaskAsset != nil else {
            throw NSError(domain: "NativeGradientMask", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Select a layer with a native mask before adding a gradient submask."
            ])
        }
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        return (layer, size)
    }

    /// The measured component-add contract: a NEW procedural root authored at
    /// the compound's exact grid, its own CompParam carrying the menu action's
    /// mode. The layer's display cache recomposes through the standard blend
    /// law over the previous frozen components.
    private static func applySubmask(_ parameters: NativeMaskArchive.ProceduralParameters,
                                      mode: NativeMaskCompositionParameters.Mode,
                                      name: String, layer: LayerBase,
                                      size: GradientMaskGeometry.Dimensions,
                                      variant: VariantBase) throws -> Bool {
        guard mode == .add || mode == .intersect || mode == .subtract else {
            throw NSError(domain: "NativeGradientMask", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "Gradient submasks support Add, Subtract or Intersect."
            ])
        }
        // Hydration is validated before the model/history transaction, exactly
        // like the flat path.
        if parameters.kind == .linear { _ = try GradientMaskGeometry.linear(parameters, dimensions: size) }
        if parameters.kind == .radial { _ = try GradientMaskGeometry.radial(parameters, dimensions: size) }
        let id = UUID()
        let composition = try NativeMaskCompositionParameters(enabled: true, opacity: 1, mode: mode)
        let primitive = try NativeMaskArchive.proceduralMasks([
            .init(id: id, width: size.width, height: size.height, parameters: parameters)
        ])
        return try LayerNativeMaskEditor.addSubmask(primitive, id: id, composition: composition,
                                                    to: layer, in: variant, actionName: name)
    }

    private static func target(_ variant: VariantBase) throws -> LayerBase {
        guard variant.isAlive, !variant.isReadOnly, let layer = variant.activeLayer, layer.type == .adjustment else {
            throw NSError(domain: "NativeGradientMask", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Select an editable adjustment layer before drawing a gradient."
            ])
        }
        // The gradient TOOL on a native compound now routes through the
        // measured update-or-add dispatch (applyToolGradient); this flat
        // path stays for legacy float-mask layers only. Cached Luma and
        // cover assets still refuse here (their flat dispatch is a
        // separate measured policy, not yet ported).
        guard layer.nativeMaskAsset == nil else {
            throw NSError(domain: "NativeGradientMask", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Native compound and Luma masks require component editing."
            ])
        }
        return layer
    }

    private static func apply(_ parameters: NativeMaskArchive.ProceduralParameters,
                              dimensions: GradientMaskGeometry.Dimensions, layer: LayerBase,
                              variant: VariantBase, name: String) throws -> Bool {
        // Geometry hydration and pixel assignment keep these in sync. A handle
        // click without an edit must not mark a clean variant dirty or add history.
        if layer.nativeProceduralParameters == parameters, layer.mask != nil { return true }
        let raster = try parameters.raster(width: dimensions.width, height: dimensions.height)
        // Validate UI hydration before entering the model/history transaction.
        if parameters.kind == .linear { _ = try GradientMaskGeometry.linear(parameters, dimensions: dimensions) }
        if parameters.kind == .radial { _ = try GradientMaskGeometry.radial(parameters, dimensions: dimensions) }
        let previous = COVariantHistorySnapshot(variant: variant)
        let generation = DataCoreManager.shared.databaseGeneration
        var committed = false
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: name) {
            layer.setMask(raster.pixels.map { Float($0) / 255 }, width: raster.width, height: raster.height)
            // Hydration was validated above; no new external data is read here.
            try? GradientMaskGeometry.hydrate(layer, parameters: parameters)
            variant.isModified = true
            committed = MaskEditPersistence.commit(variant, restoring: previous, expectedDatabaseGeneration: generation)
        }
        if committed {
            variant.activeLayer?.objectWillChange.send()
            variant.objectWillChange.send()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        }
        return committed
    }
}
