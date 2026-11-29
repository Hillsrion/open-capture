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
        let layer = try target(variant)
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        let parameters = try GradientMaskGeometry.parameters(linear: gradient, dimensions: size,
                                                             previous: layer.nativeProceduralParameters)
        return try apply(parameters, dimensions: size, layer: layer, variant: variant, name: "Linear Gradient Mask")
    }

    @discardableResult
    public static func applyRadial(_ gradient: RadialGradientMask, to variant: VariantBase) throws -> Bool {
        let layer = try target(variant)
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        let parameters = try GradientMaskGeometry.parameters(radial: gradient, dimensions: size,
                                                             previous: layer.nativeProceduralParameters)
        return try apply(parameters, dimensions: size, layer: layer, variant: variant, name: "Radial Gradient Mask")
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
        // MEASURED (the original's gradient overlay commit path, see
        // COMPOSITE_NOTES.md "The gradient tool's app-level commit"): the
        // tool drag never refuses or flattens a compound at the commit - it
        // routes through the mask object's copy-with-transform API
        // (maskByUpdatingOrAddingComponent:error:). The update-vs-add
        // component-selection policy inside that implementer is not yet
        // located, so the flat tool still refuses native assets here; the
        // submask family (applyLinearSubmask/applyRadialSubmask) is the
        // measured component-add surface.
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
