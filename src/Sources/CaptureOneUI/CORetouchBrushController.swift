import Foundation
import Combine
import AppCoreShared
import ImageCore

/// Manages Heal and Clone brush interactions (UI-203).
public class CORetouchBrushController: ObservableObject {
    public static let shared = CORetouchBrushController()
    
    @Published public var isHealActive: Bool = false
    @Published public var isCloneActive: Bool = false

    private init() {}
    
    public func handleMouseDown(at point: CGPoint, mode: RetouchMode) {
        guard let variant = AdjustmentToolController.shared.currentVariant else { return }
        let tool: CursorToolType = mode == .heal ? .heal : .clone
        BrushSettingsManager.shared.activeVariant = variant
        _ = BrushSettingsManager.shared.appropriateLayerForCursorTool(tool)
        
        // 2. Add retouch point (simulated)
        print("[Retouch] Adding \(mode) point at \(point)")
    }
    
    public enum RetouchMode {
        case heal
        case clone
    }
}
