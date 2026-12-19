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
        guard !variant.isReadOnly, let mc = variant.mcVariant else { return }
        if case .tool(let id) = mode, resetNativeTool(variant, id: id) { return }

        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Reset") {
            let before = COVariantHistorySnapshot(variant: variant)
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
            // Removing the face list must also clear the document's companion.
            // A failed publication restores the previous history state.
            let removedProfile = before.properties["ZLCC_PROFILE_UUID"] != nil && mc.properties["ZLCC_PROFILE_UUID"] == nil
            let resetLens: Bool
            if case .all = mode { resetLens = LensAdjustment.hasProfile(before.properties) }
            else { resetLens = false }
            if removedProfile || resetLens || variant.portraitPersistence?.changed(on: variant) == true {
                do {
                    if (removedProfile || resetLens), var state = variant.nativeScalarAdjustments {
                        if removedProfile { state.setLCC(nil) }
                        if resetLens {
                            state.reset(LensAdjustment.nativeKeys)
                            LensAdjustment.install(state, on: mc)
                            for key in ["Rotation", "Flip"] {
                                if let value = state.defaults.fields[key], let column = NativeScalarAdjustments.columns[key] {
                                    mc.properties[column] = NativeScalarAdjustments.databaseValue(value, for: key)
                                }
                            }
                        }
                        try LayerStackPersistence.saveScalarState(state, on: variant)
                    } else {
                        try LayerStackPersistence.saveScalarAdjustments([:], on: variant)
                    }
                } catch {
                    before.apply(to: variant)
                    NotificationCenter.default.post(name: .COLayerPersistenceDidFail, object: variant,
                                                    userInfo: ["message": error.localizedDescription])
                }
            }
        }

        // Notify of changes
        NotificationCenter.default.post(name: .COVariantAdjustmentsDidReset, object: variant)
    }

    @discardableResult
    package func resetNativeTool(_ variant: VariantBase, id: String) -> Bool {
        guard let mc = variant.mcVariant, var state = variant.nativeScalarAdjustments else { return false }
        let isGlobalTool = ["White Balance", "WhiteBalance", "BaseCharacteristics", "BlackAndWhite", "LCC", "LensCorrection"].contains(id)
        let local = isGlobalTool ? nil : variant.activeLayer.flatMap { $0.type == .adjustment ? $0 : nil }
        guard isGlobalTool || local != nil || variant.activeLayer == nil
                || variant.activeLayer?.type == .background else { return false }
        let readKeys = toolKeys(id)
        let columns = Set(readKeys.map { nativeLayerColumnsByToolKey[$0] ?? $0 })
        let available = local == nil ? NativeScalarAdjustments.storedColumns : NativeLocalAdjustments.columns
        let keys = Set(available.compactMap { columns.contains($0.value) ? $0.key : nil })
        guard !keys.isEmpty, id != "Crop", id != "Rotation", id != "Keystone" else { return false }
        guard !variant.isReadOnly else { return true }

        let before = COVariantHistorySnapshot(variant: variant)
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Reset") {
            if let local {
                var fields = local.nativeLocalAdjustments ?? NativeLocalAdjustments.fields(from: local.mcLayer?.properties ?? [:])
                for key in keys {
                    fields[key] = NativeLocalAdjustments.defaultBackedKeys.contains(key) ? state.defaults.fields[key] : nil
                }
                local.nativeLocalAdjustments = fields
                // Reset clears each translated key or supplies its camera default.
                for key in Set(readKeys).union(keys.compactMap { available[$0] }) {
                    local.mcLayer?.setObject(nil, forKey: key)
                }
                for key in keys {
                    if let column = available[key], let value = fields[key].flatMap(Double.init) {
                        local.mcLayer?.setObject(value, forKey: column)
                    }
                }
            } else {
                for key in readKeys { mc.setObject(nil, forKey: key) }
                state.reset(keys)
                for key in keys {
                    if let column = available[key] {
                        mc.setObject(NativeScalarAdjustments.databaseValue(state.effectiveValue(for: key), for: key),
                                     forKey: column)
                    }
                }
            }
            variant.isModified = true
            do {
                try LayerStackPersistence.saveScalarState(state, on: variant)
            } catch {
                before.apply(to: variant)
                NotificationCenter.default.post(name: .COLayerPersistenceDidFail, object: variant,
                                                userInfo: ["message": error.localizedDescription])
            }
        }
        NotificationCenter.default.post(name: .COVariantAdjustmentsDidReset, object: variant)
        return true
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
            "ZKEYSTONE_SKEW", "ZKEYSTONE_FOCALLENGTH", ZLENS_DISTORTION
        ]).union(LensAdjustment.keys)
        mc.properties = mc.properties.filter { keys.contains($0.key) }
    }
    
    private func resetTool(_ mc: MCVariant, toolID: String) {
        for key in toolKeys(toolID) { mc.setObject(nil, forKey: key) }
    }

    private func toolKeys(_ toolID: String) -> [String] {
        switch toolID {
        case "LensCorrection":
            return Array(LensAdjustment.keys.union([ZLENS_DISTORTION]))
        case "LCC":
            return Array(LCCAdjustment.keys)
        case "Exposure":
            return ["ZEXPOSURE", "ZCONTRAST", "ZBRIGHTNESS", "ZSATURATION"]
        case "White Balance", "WhiteBalance":
            return ["ZKELVIN", "ZTINT", "ZWHITEBALANCE"]
        case "BlackAndWhite":
            return ["ZBW_ENABLED", "ZBW_RED", "ZBW_YELLOW", "ZBW_GREEN", "ZBW_CYAN", "ZBW_BLUE", "ZBW_MAGENTA",
                    "ZBW_ST_HL_HUE", "ZBW_ST_HL_SAT", "ZBW_ST_SH_HUE", "ZBW_ST_SH_SAT"]
        case "High Dynamic Range", "HDR", "ShadowHighlight":
            return ["ZHIGHLIGHTS", "ZSHADOWS", "ZWHITES", "ZBLACKS"]
        case "Clarity":
            return ["ZCLARITY_AMOUNT", "ZSTRUCTURE_AMOUNT", "ZCLARITY_METHOD"]
        case "Sharpening":
            return ["ZSHARP_AMOUNT", "ZSHARP_RADIUS", "ZSHARP_THRESHOLD", "ZSHARP_HALO"]
        case "Noise Reduction", "Noise":
            return ["ZNR_LUMINANCE", "ZNR_DETAILS", "ZNR_COLOR", "ZNR_SINGLE_PIXEL"]
        case "Vignetting":
            return ["ZVIGNETTING_AMOUNT", "ZVIGNETTING_METHOD"]
        case "Dehaze":
            return ["ZDEHAZE_AMOUNT", "ZDEHAZE_SHADOW_HUE"]
        case "BaseCharacteristics":
            return ["ZICC_PROFILE", "ZTONE_CURVE"]
        case "Crop":
            return ["ZCROP_RECT", "ZCROP", "ZCROP_RATIO", "ZCROP_GRID"]
        case "Rotation":
            return ["ZROTATION_ANGLE", "ZROTATION"]
        case "Keystone":
            return ["ZKEYSTONE_TILTX", "ZKEYSTONE_TILTY", "ZKEYSTONE_AMOUNT", "ZKEYSTONE_ASPECT", "ZKEYSTONE_SKEW"]
        default:
            return []
        }
    }
}

extension Notification.Name {
    public static let COVariantAdjustmentsDidReset = Notification.Name("COVariantAdjustmentsDidReset")
}
