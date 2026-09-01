import Foundation
import Combine
import AppCoreShared
import ImageCore

/// Manages Heal and Clone brush interactions (UI-203).
public class CORetouchBrushController: ObservableObject {
    public static let shared = CORetouchBrushController()
    
    @Published public var isHealActive: Bool = false
    @Published public var isCloneActive: Bool = false

    private weak var interactionVariant: VariantBase?

    private init() {}
    
    public func handleMouseDown(at point: CGPoint, mode: RetouchMode) {
        guard let variant = AdjustmentToolController.shared.currentVariant else { return }
        finishInteractionHistoryIfNeeded()
        COUndoRedoManager.shared.beginGrouping(
            for: variant,
            actionName: mode == .heal ? "Heal Retouch" : "Clone Retouch"
        )
        interactionVariant = variant
        let tool: CursorToolType = mode == .heal ? .heal : .clone
        BrushSettingsManager.shared.activeVariant = variant
        _ = BrushSettingsManager.shared.appropriateLayerForCursorTool(tool)
        
        // 2. Add retouch point (simulated)
        print("[Retouch] Adding \(mode) point at \(point)")
    }

    public func handleMouseUp(at point: CGPoint, mode: RetouchMode) {
        defer { finishInteractionHistoryIfNeeded() }
        guard interactionVariant?.variantUUID == AdjustmentToolController.shared.currentVariant?.variantUUID else {
            return
        }
        AdjustmentToolController.shared.addRepairArrow(
            at: point,
            type: mode == .heal ? .heal : .clone
        )
    }

    private func finishInteractionHistoryIfNeeded() {
        guard let interactionVariant else { return }
        COUndoRedoManager.shared.endGrouping(for: interactionVariant)
        self.interactionVariant = nil
    }
    
    public enum RetouchMode {
        case heal
        case clone
    }
}
