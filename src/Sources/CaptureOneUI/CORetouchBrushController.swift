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
    private var interactionCanvasSize: CGSize = .zero

    private init() {}
    
    public func handleMouseDown(at point: CGPoint, canvasSize: CGSize, mode: RetouchMode) {
        guard let variant = AdjustmentToolController.shared.currentVariant else { return }
        finishInteractionHistoryIfNeeded()
        let tool: CursorToolType = mode == .heal ? .heal : .clone
        let manager = BrushSettingsManager.shared
        manager.activeVariant = variant
        // Unsupported Cover interactions must not even reconcile an unrelated
        // pending model snapshot into a fresh history item on mouse down.
        guard manager.supportsLegacyRetouchBrush(in: variant, for: tool) else { return }
        COUndoRedoManager.shared.beginGrouping(
            for: variant,
            actionName: mode == .heal ? "Heal Retouch" : "Clone Retouch"
        )
        interactionVariant = variant
        interactionCanvasSize = canvasSize
        _ = manager.appropriateLayerForCursorTool(tool)
        
        // 2. Add retouch point (simulated)
        print("[Retouch] Adding \(mode) point at \(point)")
    }

    public func handleMouseUp(at point: CGPoint, canvasSize: CGSize, mode: RetouchMode) {
        defer { finishInteractionHistoryIfNeeded() }
        guard interactionVariant?.variantUUID == AdjustmentToolController.shared.currentVariant?.variantUUID else {
            return
        }
        let size = interactionCanvasSize == .zero ? canvasSize : interactionCanvasSize
        guard size.width > 0, size.height > 0 else { return }
        let destination = CGPoint(
            x: max(0, min(1, point.x / size.width)),
            y: max(0, min(1, point.y / size.height))
        )
        let tool: CursorToolType = mode == .heal ? .heal : .clone
        let brush = BrushSettingsManager.shared.brushSettingsForCursorTool(tool) ?? BrushSettings()
        AdjustmentToolController.shared.addRepairArrow(
            at: destination,
            type: mode == .heal ? .heal : .clone,
            radius: CGFloat(brush.size) / max(size.width, size.height) * 0.5,
            hardness: brush.hardness / 100,
            opacity: brush.opacity / 100
        )
    }

    private func finishInteractionHistoryIfNeeded() {
        guard let interactionVariant else { return }
        COUndoRedoManager.shared.endGrouping(for: interactionVariant)
        self.interactionVariant = nil
        interactionCanvasSize = .zero
    }
    
    public enum RetouchMode {
        case heal
        case clone
    }
}
