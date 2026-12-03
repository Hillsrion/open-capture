import SwiftUI
import AppCoreShared
import DataCore

/// Service for managing Layer-based adjustments (Reference: 2-HZ7HSYXUQ).
public class COLayerAdjustmentService {
    public static let shared = COLayerAdjustmentService()
    
    private init() {}
    
    /// Creates a new adjustment layer for the given variant.
    public func createAdjustmentLayer(for variant: VariantBase, name: String = "New Layer") -> LayerBase {
        var newLayer: LayerBase!
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Add Layer") {
            newLayer = COLayerManager.shared.createLayer(
                for: variant,
                name: name,
                type: .adjustment
            )
        }
        return newLayer
    }
    
    /// Applies a COStyle to a specific layer.
    /// The owning variant is required: style application registers on the
    /// document's undo manager, so no variant-less overload exists.
    public func applyStyle(_ style: COStyle, to layer: LayerBase, in variant: VariantBase) {
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Apply Style to Layer") {
            applyStyleProperties(style, to: layer)
            variant.isModified = true
        }
    }

    private func applyStyleProperties(_ style: COStyle, to layer: LayerBase) {
        if layer.mcLayer == nil {
            layer.mcLayer = MCAdjLayer(dictionary: [:])
        }
        
        for (key, val) in style.adjustments {
            layer.mcLayer?.setObject(val.value, forKey: key)
        }
        
        print("[LayerService] Style \(style.name) applied to layer \(layer.name)")
    }
}
