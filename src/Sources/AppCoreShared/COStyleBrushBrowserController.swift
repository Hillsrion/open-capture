import Foundation
import Combine

/// Controller for managing Style Brushes (Reference: C1-034).
/// Handles browsing, selection, and the automatic orchestration of layer creation and tool configuration.
public class COStyleBrushBrowserController: ObservableObject {
    public static let shared = COStyleBrushBrowserController()
    
    @Published public private(set) var availableBrushes: [COStyleBrushModel] = COStyleBrushModel.defaults
    
    private let brushSettings = BrushSettingsManager.shared
    private let layerManager = COLayerManager.shared
    
    private init() {}
    
    /// Activates a style brush for the given variant.
    /// 1. Selects the Draw Mask tool.
    /// 2. Configures brush flow/opacity for cumulative build-up.
    /// 3. Ensures a named adjustment layer exists or creates one.
    public func selectBrush(_ brush: COStyleBrushModel, for variant: VariantBase) {
        // 1. Update UI state
        brushSettings.activeStyleBrush = brush.name
        
        // 2. Configure Brush Tool (Cumulative Behavior)
        // Style brushes typically use low flow for build-up
        var settings = brushSettings.drawBrushSettings
        settings.flow = brush.flow
        settings.opacity = brush.opacity
        settings.hardness = brush.hardness
        brushSettings.drawBrushSettings = settings
        
        // 3. Layer Orchestration (Auto-Layering)
        let targetLayerName = brush.name
        
        // Check if a layer with this name already exists
        if let existingIndex = variant.layers.firstIndex(where: { $0.name == targetLayerName }) {
            variant.activeLayerIndex = existingIndex
        } else {
            COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Select Style Brush") {
                _ = layerManager.createLayer(for: variant, name: targetLayerName, type: .adjustment)
                applyAdjustments(brush.adjustments, to: variant.activeLayer)
                variant.isModified = true
            }
        }
        
        // 4. Set the cursor tool to Draw Mask
        // TODO(original parity): Route cursor selection through the shared command center once
        // AppCoreShared can depend on that command surface without creating a module cycle.
    }
    
    private func applyAdjustments(_ adjustments: [String: Any], to layer: LayerBase?) {
        guard let layer = layer else { return }
        
        // Ensure we have an MCAdjLayer to store settings
        if layer.mcLayer == nil {
            layer.mcLayer = MCAdjLayer(dictionary: [:])
        }
        
        guard let mcLayer = layer.mcLayer else { return }
        
        print("[COStyleBrush] Applying adjustments to layer '\(layer.name)': \(adjustments.keys.joined(separator: ", "))")
        
        // Map style brush keys to metadata keys
        for (key, value) in adjustments {
            let metadataKey: String
            switch key {
            case "Exposure": metadataKey = "ZEXPOSURE"
            case "Contrast": metadataKey = "ZCONTRAST"
            case "Brightness": metadataKey = "ZBRIGHTNESS"
            case "Saturation": metadataKey = "ZSATURATION"
            case "Clarity": metadataKey = "ZCLARITY_AMOUNT"
            case "Structure": metadataKey = "ZSTRUCTURE_AMOUNT"
            case "Kelvin": metadataKey = "ZKELVIN"
            case "Tint": metadataKey = "ZTINT"
            default: metadataKey = "Z\(key.uppercased())"
            }
            
            mcLayer.setObject(value, forKey: metadataKey)
        }
        
        // Notify that adjustments have changed
        NotificationCenter.default.post(name: .COVariantAdjustmentsDidReset, object: nil)
    }
}
