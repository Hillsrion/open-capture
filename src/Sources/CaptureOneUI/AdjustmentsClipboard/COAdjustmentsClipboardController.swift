import Foundation
import AppCoreShared
import ImageCore

public struct COToolCheckboxState {
    public var exposure: Bool = false
    public var color: Bool = false
    public var details: Bool = false
    public var layers: Bool = false
    public var crop: Bool = false
    public var metadata: Bool = false
    public var annotations: Bool = false
    
    public init() {}
}

public class COAdjustmentsClipboardController: ObservableObject {
    public static let shared = COAdjustmentsClipboardController()
    
    @Published public var autoSelectAdjusted: Bool = true
    @Published public var state = COToolCheckboxState()
    
    public private(set) var copiedVariant: VariantBase?
    public private(set) var copiedSnapshot: COVariantHistorySnapshot?
    
    public init() {}
    
    public func copy(from variant: VariantBase?) {
        guard let variant = variant else { return }
        self.copiedVariant = variant
        self.copiedSnapshot = COVariantHistorySnapshot(variant: variant)
        
        if autoSelectAdjusted {
            let properties = variant.mcVariant?.properties ?? [:]
            let defaultLayerProperties = variant.mcVariant?.layers.first?.properties ?? [:]
            let allGlobalProperties = properties.merging(defaultLayerProperties) { current, _ in current }
            state.exposure = COAdjustmentClipboardKeys.containsAdjustedValue(
                in: allGlobalProperties,
                keys: COAdjustmentClipboardKeys.exposure
            )
            state.color = COAdjustmentClipboardKeys.containsAdjustedValue(
                in: allGlobalProperties,
                keys: COAdjustmentClipboardKeys.color
            )
            state.details = copiedSnapshot?.lensOverride != nil || COAdjustmentClipboardKeys.containsAdjustedValue(
                in: allGlobalProperties,
                keys: COAdjustmentClipboardKeys.details
            )
            state.layers = variant.layers.contains(where: { layer in
                layer.type != .background && (
                    layer.mask != nil ||
                    !layer.repairArrows.isEmpty ||
                    layer.linearGradient != nil ||
                    layer.radialGradient != nil ||
                    !(layer.mcLayer?.properties.isEmpty ?? true)
                )
            })
            state.metadata = COAdjustmentClipboardKeys.containsAdjustedValue(
                in: properties,
                keys: COAdjustmentClipboardKeys.metadata
            )
            state.annotations = !variant.annotations.lines.isEmpty || !variant.annotations.notes.isEmpty

            // Capture One intentionally leaves geometry opt-in during auto-selection.
            state.crop = false
        }
    }
    
    public func selectAll() {
        state.exposure = true
        state.color = true
        state.details = true
        state.layers = true
        state.crop = true
        state.metadata = true
        state.annotations = true
    }
    
    public func selectNone() {
        state.exposure = false
        state.color = false
        state.details = false
        state.layers = false
        state.crop = false
        state.metadata = false
        state.annotations = false
    }
}

enum COAdjustmentClipboardKeys {
    static let exposure: Set<String> = [
        "ZEXPOSURE", "ZCONTRAST", "ZBRIGHTNESS", "ZHIGHLIGHTS", "ZSHADOWS", "ZWHITES", "ZBLACKS",
        "ZCLARITY_AMOUNT", "ZSTRUCTURE_AMOUNT", "ZCLARITY_METHOD", "ZDEHAZE_AMOUNT", "ZDEHAZE_SHADOW_HUE",
        "ZVIGNETTING_AMOUNT", "ZVIGNETTING_METHOD"
    ]

    static let color: Set<String> = [
        "ZSATURATION", "ZKELVIN", "ZTINT", "ZBASIC_COLOR_HUE", "ZBASIC_COLOR_SAT", "ZBASIC_COLOR_LUM",
        "ZCOLOR_CORRECTIONS", "ZSKIN_HUE_AMT", "ZSKIN_SAT_AMT", "ZSKIN_LUMA_AMT", "ZSKIN_HUE_UNI",
        "ZSKIN_SAT_UNI", "ZSKIN_LUMA_UNI", "ZBW_ENABLED", "ZBW_RED", "ZBW_YELLOW", "ZBW_GREEN",
        "ZBW_CYAN", "ZBW_BLUE", "ZBW_MAGENTA", "ZBW_ORANGE", "ZBW_ST_SH_HUE", "ZBW_ST_SH_SAT",
        "ZBW_ST_HL_HUE", "ZBW_ST_HL_SAT", "ZCURVE_POINTS_RGB", "ZCURVE_POINTS_RED", "ZCURVE_POINTS_GREEN",
        "ZCURVE_POINTS_BLUE", "ZCURVE_POINTS_LUMA", "ZLEVELS_BLACK_RGB", "ZLEVELS_WHITE_RGB",
        "ZLEVELS_MIDTONE_RGB", "ZLEVELS_TBLACK_RGB", "ZLEVELS_TWHITE_RGB", "ZLEVELS_BLACK_R",
        "ZLEVELS_WHITE_R", "ZLEVELS_MIDTONE_R", "ZLEVELS_TBLACK_R", "ZLEVELS_TWHITE_R", "ZLEVELS_BLACK_G",
        "ZLEVELS_WHITE_G", "ZLEVELS_MIDTONE_G", "ZLEVELS_TBLACK_G", "ZLEVELS_TWHITE_G", "ZLEVELS_BLACK_B",
        "ZLEVELS_WHITE_B", "ZLEVELS_MIDTONE_B", "ZLEVELS_TBLACK_B", "ZLEVELS_TWHITE_B",
        ColorBalanceStorageKeys.master, ColorBalanceStorageKeys.shadow,
        ColorBalanceStorageKeys.midtone, ColorBalanceStorageKeys.highlight
    ]

    static let details: Set<String> = [
        "ZSHARP_AMOUNT", "ZSHARP_RADIUS", "ZSHARP_THRESHOLD", "ZSHARP_HALO", "ZNR_LUMINANCE",
        "ZNR_DETAILS", "ZNR_COLOR", "ZNR_SINGLE_PIXEL", "ZMOIRE_AMOUNT", "ZMOIRE_PATTERN", "ZSPOTS",
        "ZLENS_DISTORTION", "ZLENS_SHARPNESS_FALLOFF", "ZLENS_LIGHT_FALLOFF", "ZLENS_SHIFT_X",
        "ZLENS_SHIFT_Y", "ZCHROMATIC_ABERRATION", "ZDIFFRACTION", "ZLCC_ACTIVE", "ZLCC_PROFILE_UUID",
        "ZLCC_LIGHTFALLOFF_ENABLED", "ZLCC_LIGHTFALLOFF_AMOUNT", "ZLCC_DUSTREMOVAL_ENABLED", "ZLCC_HAS_DUST",
        "ZLCC_UNIFORMITY_ENABLED", "ZFILM_GRAIN_AMOUNT", "ZFILM_GRAIN_DENSITY", "ZFILM_GRAIN_GRANULARITY",
        "ZFILM_GRAIN_TYPE"
    ]

    static let crop: Set<String> = [
        "ZCROP_RECT", "ZCROP_X", "ZCROP_Y", "ZCROP_W", "ZCROP_H", "ZCROP_RATIO", "ZCROP_GRID",
        "ZCROP_SHOW_MASK", "ZCROP_MASK_OPACITY", "ZCROP_MASK_BRIGHTNESS", "ZROTATION_ANGLE",
        "ZCROP", "ZROTATION", "ZFLIP", "ZFLIP_HORIZONTAL", "ZFLIP_VERTICAL",
        "ZKEYSTONE_TILTX", "ZKEYSTONE_TILTY", "ZKEYSTONE_AMOUNT", "ZKEYSTONE_ASPECT", "ZKEYSTONE_SKEW",
        "ZKEYSTONE_FOCALLENGTH", "ZCLIP_DISTORTED_EDGES", "ZAI_CROP_TOP", "ZAI_CROP_BOTTOM",
        "ZAI_CROP_LEFT", "ZAI_CROP_RIGHT", "ZAI_CROP_LOCK_ASPECT", "ZAI_CROP_REF_POINT", "ZGUIDES",
        "ZGRID_TYPE", "ZGRID_COLOR"
    ]

    static let metadata: Set<String> = Set(VariantBase.MetadataField.allCases.map(\.rawValue)).union([
        "ZRATING", "ZCOLOR_TAG", "ZKEYWORDS", "ZHIERARCHICAL_KEYWORDS"
    ])

    static func containsAdjustedValue(in properties: [String: Any], keys: Set<String>) -> Bool {
        keys.contains { key in
            guard let value = properties[key] else { return false }
            switch value {
            case let number as NSNumber:
                if key == "ZKELVIN" { return abs(number.doubleValue - 5_000) > 0.001 }
                return abs(number.doubleValue) > 0.000_001
            case let string as String:
                return !string.isEmpty
            case let array as [Any]:
                return !array.isEmpty
            case let dictionary as [String: Any]:
                return !dictionary.isEmpty
            case let data as Data where [
                ColorBalanceStorageKeys.master,
                ColorBalanceStorageKeys.shadow,
                ColorBalanceStorageKeys.midtone,
                ColorBalanceStorageKeys.highlight
            ].contains(key):
                return (try? JSONDecoder().decode(ColorBalanceValue.self, from: data)) != .neutral
            default:
                return true
            }
        }
    }
}
