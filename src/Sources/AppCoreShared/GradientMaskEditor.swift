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

    private static func target(_ variant: VariantBase) throws -> LayerBase {
        guard variant.isAlive, !variant.isReadOnly, let layer = variant.activeLayer, layer.type == .adjustment else {
            throw NSError(domain: "NativeGradientMask", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Select an editable adjustment layer before drawing a gradient."
            ])
        }
        // TODO(native component editing parity): edit a selected graph component,
        // never replace a compound or cached Luma asset with a legacy gradient.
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
