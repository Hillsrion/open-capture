import Foundation
import AppKit

/// Service for selective adjustment resets on MCVariant (UI-013).
public class COAdjustmentResetService {
    public static let shared = COAdjustmentResetService()
    
    public enum ResetMode {
        case all
        case crop
        case exceptGeometry
        case tool(String)
    }
    
    private init() {}
    
    public func reset(_ variant: VariantBase, mode: ResetMode) {
        guard let mc = variant.mcVariant else { return }

        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Reset") {
            switch mode {
            case .all:
                resetAll(mc, variant: variant)
            case .crop:
                resetCrop(mc)
            case .exceptGeometry:
                resetExceptGeometry(mc)
            case .tool(let id):
                resetTool(mc, toolID: id)
            }
            variant.isModified = true
        }

        // Notify of changes
        NotificationCenter.default.post(name: .COVariantAdjustmentsDidReset, object: variant)
    }

    /// The measured Reset All law (AppCoreShared 0xd90b8 MOVariant.resetToDefaults ->
    /// 0xd8ca4 resetToDefaultsWithKeys:): the variant's layerKeys plus
    /// _localAdjustmentLayersKey and _retouchingLayersKey feed the reset, and each
    /// gated branch of the reset REMOVES the structures the key owns -
    /// removeAllLocalAdjustmentLayers under _localAdjustmentLayersKey,
    /// removeAllRetouchingLayers under _retouchingLayersKey, and
    /// removeBlemishProtectionMask under _retouchingBlemishProtectionMaskUUIDKey
    /// (the local layers are disabled first) - before the property keys clear.
    /// Reset All removes the layers and the variant-owned protection mask; it does
    /// NOT merely clear layer adjustments while preserving masks and identity.
    private func resetAll(_ mc: MCVariant, variant: VariantBase) {
        for layer in mc.layers {
            layer.setObject(0, forKey: "ZENABLED")
        }
        mc.layers.removeAll()
        variant.removeBlemishProtectionMask()
        mc.properties.removeAll()
    }
    
    private func resetCrop(_ mc: MCVariant) {
        mc.setObject(nil, forKey: "ZCROP_RECT")
        mc.setObject(nil, forKey: "ZCROP")
        mc.setObject(nil, forKey: "ZCROP_RATIO")
        mc.setObject(nil, forKey: "ZROTATION_ANGLE")
        mc.setObject(nil, forKey: "ZROTATION")
        mc.setObject(nil, forKey: "ZAI_CROP_TOP")
        mc.setObject(nil, forKey: "ZAI_CROP_BOTTOM")
        mc.setObject(nil, forKey: "ZAI_CROP_LEFT")
        mc.setObject(nil, forKey: "ZAI_CROP_RIGHT")
    }
    
    private func resetExceptGeometry(_ mc: MCVariant) {
        let keys = Set(VariantCanvasGeometry.persistedKeys + [
            "ZCROP_RECT", "ZROTATION_ANGLE", "ZFLIP_HORIZONTAL", "ZFLIP_VERTICAL",
            "ZKEYSTONE_TILTX", "ZKEYSTONE_TILTY", "ZKEYSTONE_AMOUNT", "ZKEYSTONE_ASPECT",
            "ZKEYSTONE_SKEW", "ZKEYSTONE_FOCALLENGTH"
        ])
        mc.properties = mc.properties.filter { keys.contains($0.key) }
    }
    
    private func resetTool(_ mc: MCVariant, toolID: String) {
        // Map toolID to properties keys
        let keys: [String]
        switch toolID {
        case "Exposure":
            keys = ["ZEXPOSURE", "ZCONTRAST", "ZBRIGHTNESS", "ZSATURATION"]
        case "White Balance":
            keys = ["ZKELVIN", "ZTINT"]
        case "High Dynamic Range", "HDR":
            keys = ["ZHIGHLIGHTS", "ZSHADOWS", "ZWHITES", "ZBLACKS"]
        case "Clarity":
            keys = ["ZCLARITY_AMOUNT", "ZSTRUCTURE_AMOUNT", "ZCLARITY_METHOD"]
        case "Sharpening":
            keys = ["ZSHARP_AMOUNT", "ZSHARP_RADIUS", "ZSHARP_THRESHOLD", "ZSHARP_HALO"]
        case "Noise Reduction", "Noise":
            keys = ["ZNR_LUMINANCE", "ZNR_DETAILS", "ZNR_COLOR", "ZNR_SINGLE_PIXEL"]
        case "Vignetting":
            keys = ["ZVIGNETTING_AMOUNT", "ZVIGNETTING_METHOD"]
        case "Dehaze":
            keys = ["ZDEHAZE_AMOUNT", "ZDEHAZE_SHADOW_HUE"]
        case "Crop":
            keys = ["ZCROP_RECT", "ZCROP", "ZCROP_RATIO", "ZCROP_GRID"]
        case "Rotation":
            keys = ["ZROTATION_ANGLE", "ZROTATION"]
        case "Keystone":
            keys = ["ZKEYSTONE_TILTX", "ZKEYSTONE_TILTY", "ZKEYSTONE_AMOUNT", "ZKEYSTONE_ASPECT", "ZKEYSTONE_SKEW"]
        default:
            keys = []
        }
        
        for key in keys {
            mc.setObject(nil, forKey: key)
        }
    }
}

extension Notification.Name {
    public static let COVariantAdjustmentsDidReset = Notification.Name("COVariantAdjustmentsDidReset")
}
