import Foundation
import Combine

public enum CursorToolType {
    case drawMask
    case eraseMask
    case drawAnnotations
    case eraseAnnotations
    case heal
    case clone
    case pan
    case select
    /// The blemish-protection cursor tools (ApplicationBusinessRules
    /// CursorToolUtil.isBlemishProtectionCursorTool: 0x32 / 0x33) - they
    /// paint the variant-owned protection mask, never a layer.
    case blemishProtectionBrush
    case blemishProtectionEraser
}

public struct BrushSettings {
    public var size: Float = 100.0
    public var hardness: Float = 50.0
    public var opacity: Float = 100.0
    public var flow: Float = 100.0
    public var penPressureEnabled: Bool = false
    public var autoMaskEnabled: Bool = false
    public var airbrushEnabled: Bool = false

    public init() {}

    /// The BeginPath rate word (the low parameter pair word): 100 when the
    /// "Airbrush Build-up Effect" checkbox is on, else 0 - the constant
    /// 0x64 in -[VariantBrushLayer drawParametersWithCursor:]
    /// (0x101284328..358) reading brushSettings.airbrushValue. The rate is
    /// a fixed dab period in the stroke's millisecond ticks, not a slider.
    public var nativeAirbrushRate: Int32 { airbrushEnabled ? 100 : 0 }
}

/// Reconstructed manager for coordinating brush properties across cursor tools.
/// Based on decompiled AppCoreShared symbols (v16.5+).
public class BrushSettingsManager: ObservableObject {
    public static let shared = BrushSettingsManager()
    
    @Published public var drawBrushSettings = BrushSettings()
    @Published public var eraseBrushSettings = BrushSettings()
    @Published public var healBrushSettings = BrushSettings()
    @Published public var cloneBrushSettings = BrushSettings()
    /// The protection pair - the native persists its own family
    /// (BlemishProtectionBrushEraser{Size,Hardness,Opacity,Flow,Airbrush,
    /// UsesPressure} via BrushSettings
    /// defaultsPersistedBlemishProtectionBrushEraserSettings:), separate
    /// from the draw/erase brushes.
    @Published public var blemishProtectionBrushSettings = BrushSettings()
    @Published public var blemishProtectionEraserSettings = BrushSettings()
    
    @Published public var activeBrushTool: CursorToolType = .drawMask
    
    // Style Brushes State
    @Published public var linkBrushSettings: Bool = false
    @Published public var activeStyleBrush: String? = nil

    /// Active variant to operate on when coordinating brush + layer interactions.
    /// Set by the UI layer (AdjustmentToolController) when selection changes.
    public weak var activeVariant: VariantBase?
    
    private init() {}
    
    public func brushSettingsForCursorTool(_ tool: CursorToolType) -> BrushSettings? {
        switch tool {
        case .drawMask: return drawBrushSettings
        case .eraseMask: return eraseBrushSettings
        case .heal: return healBrushSettings
        case .clone: return cloneBrushSettings
        case .blemishProtectionBrush: return blemishProtectionBrushSettings
        case .blemishProtectionEraser: return blemishProtectionEraserSettings
        default: return nil
        }
    }
    
    /// Preflight without selecting or creating a layer, before brush history starts.
    public func supportsLegacyMaskBrush(in variant: VariantBase) -> Bool {
        // The measured native loop (COMPOSITE_NOTES.md "Component editing")
        // strokes the compound's SELECTED component, never a redirected
        // drawing layer; Luma caches and covers keep their own flows and
        // refuse the brush.
        if let active = variant.activeLayer, let asset = active.nativeMaskAsset {
            return active.type == .adjustment && asset.kind == .composite
        }
        let candidate = variant.activeLayer.flatMap { $0.type == .adjustment ? $0 : nil }
            ?? variant.layers.first(where: { $0.type == .adjustment })
        return candidate?.nativeMaskAsset == nil
    }

    public func appropriateLayerForCursorTool(_ tool: CursorToolType) -> LayerBase? {
        guard let variant = activeVariant else { return nil }
        
        switch tool {
        case .drawMask, .eraseMask:
            guard supportsLegacyMaskBrush(in: variant) else { return nil }
            if let active = variant.activeLayer, active.type == .adjustment {
                return active
            }
            if let index = variant.layers.firstIndex(where: { $0.type == .adjustment }) {
                variant.objectWillChange.send()
                variant.activeLayerIndex = index
                return variant.layers[index]
            }
            let newLayer = COLayerManager.shared.createLayer(for: variant, name: "Adjustment Layer", type: .adjustment)
            variant.objectWillChange.send()
            return newLayer
        case .heal:
            return ensureRetouchLayer(for: variant, type: .heal, name: "Heal Layer")
        case .clone:
            return ensureRetouchLayer(for: variant, type: .clone, name: "Clone Layer")
        default:
            return nil
        }
    }

    /// Preflight before retouch history starts, without selecting/creating a layer.
    public func supportsLegacyRetouchBrush(in variant: VariantBase, for tool: CursorToolType) -> Bool {
        guard variant.isAlive, !variant.isReadOnly,
              variant.activeLayer?.nativeMaskAsset?.coverMetadata == nil else { return false }
        let type: LayerBase.LayerType
        switch tool {
        case .heal: type = .heal
        case .clone: type = .clone
        default: return false
        }
        return variant.layers.first(where: { $0.type == type })?.nativeMaskAsset?.coverMetadata == nil
    }
    
    public static func cursorToolType(for toolID: String) -> CursorToolType? {
        switch toolID {
        case "DrawMask": return .drawMask
        case "EraseMask": return .eraseMask
        case "Heal": return .heal
        case "Clone": return .clone
        case "BlemishProtectionBrush": return .blemishProtectionBrush
        case "BlemishProtectionEraser": return .blemishProtectionEraser
        default: return nil
        }
    }
    
    public static func cursorToolID(for tool: CursorToolType) -> String? {
        switch tool {
        case .drawMask: return "DrawMask"
        case .eraseMask: return "EraseMask"
        case .heal: return "Heal"
        case .clone: return "Clone"
        default: return nil
        }
    }
    
    private func ensureRetouchLayer(for variant: VariantBase, type: LayerBase.LayerType, name: String) -> LayerBase? {
        // TODO(original native Cover arrows): legacy circles must not edit or
        // redirect a preserved native repair to a different synthetic layer.
        guard variant.activeLayer?.nativeMaskAsset?.coverMetadata == nil else { return nil }
        if let index = variant.layers.firstIndex(where: { $0.type == type }) {
            guard variant.layers[index].nativeMaskAsset?.coverMetadata == nil else { return nil }
            variant.objectWillChange.send()
            variant.activeLayerIndex = index
            return variant.layers[index]
        }
        let newLayer = COLayerManager.shared.createLayer(for: variant, name: name, type: type)
        variant.objectWillChange.send()
        return newLayer
    }
}
