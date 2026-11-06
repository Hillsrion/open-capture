import Foundation
import Combine
import AppCoreShared
import DataCore
import ImageCore

/// Manages Heal and Clone brush interactions (UI-203).
public class CORetouchBrushController: ObservableObject {
    public static let shared = CORetouchBrushController()
    
    @Published public var isHealActive: Bool = false
    @Published public var isCloneActive: Bool = false

    private weak var interactionVariant: VariantBase?
    private weak var interactionLayer: LayerBase?
    private weak var targetLayer: LayerBase?
    private var hadInteractionLayer = false
    private var hadTargetLayer = false
    private weak var interactionImage: ImageBase?
    private var interactionPath: String?
    private var interactionDocument: UUID?
    private var interactionMode: RetouchMode?
    private var interactionCanvasSize: CGSize = .zero

    init() {}
    
    public func handleMouseDown(at point: CGPoint, canvasSize: CGSize, mode: RetouchMode,
                                using controller: AdjustmentToolController = .shared) {
        cancelInteraction()
        guard let variant = controller.currentVariant else { return }
        let tool: CursorToolType = mode == .heal ? .heal : .clone
        let manager = BrushSettingsManager.shared
        manager.activeVariant = variant
        // The compatibility brush does not write pixels during drag. Freeze
        // selection now; only a valid release should open a history group.
        guard manager.supportsLegacyRetouchBrush(in: variant, for: tool) else { return }
        interactionVariant = variant
        interactionCanvasSize = canvasSize
        interactionLayer = variant.activeLayer
        targetLayer = variant.layers.first { $0.type == (mode == .heal ? .heal : .clone) }
        hadInteractionLayer = interactionLayer != nil
        hadTargetLayer = targetLayer != nil
        interactionImage = variant.image
        interactionPath = variant.image?.path
        interactionDocument = DataCoreManager.shared.databaseGeneration
        interactionMode = mode
    }

    public func handleMouseUp(at point: CGPoint, canvasSize: CGSize, mode: RetouchMode,
                              using controller: AdjustmentToolController = .shared) {
        defer { cancelInteraction() }
        guard interactionMode == mode, let variant = interactionVariant,
              targetMatches(controller.currentVariant) else { return }
        let size = interactionCanvasSize == .zero ? canvasSize : interactionCanvasSize
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              point.x.isFinite, point.y.isFinite else { return }
        let destination = CGPoint(
            x: max(0, min(1, point.x / size.width)),
            y: max(0, min(1, point.y / size.height))
        )
        let tool: CursorToolType = mode == .heal ? .heal : .clone
        let manager = BrushSettingsManager.shared
        guard manager.supportsLegacyRetouchBrush(in: variant, for: tool) else { return }
        manager.activeVariant = variant
        let brush = manager.brushSettingsForCursorTool(tool) ?? BrushSettings()
        let expectedLayer = targetLayer
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: mode == .heal ? "Heal Retouch" : "Clone Retouch") {
            guard let layer = manager.appropriateLayerForCursorTool(tool), variant.activeLayer === layer,
                  controller.currentVariant === variant, expectedLayer == nil || layer === expectedLayer else { return }
            controller.addRepairArrow(
                at: destination,
                type: mode == .heal ? .heal : .clone,
                radius: CGFloat(brush.size) / max(size.width, size.height) * 0.5,
                hardness: brush.hardness / 100,
                opacity: brush.opacity / 100
            )
        }
    }

    func cancelInteraction() {
        interactionVariant = nil
        interactionLayer = nil; targetLayer = nil
        interactionImage = nil; interactionPath = nil
        interactionDocument = nil; interactionMode = nil
        interactionCanvasSize = .zero
    }

    func cancelIfTargetChanged(using controller: AdjustmentToolController) {
        if !targetMatches(controller.currentVariant) { cancelInteraction() }
    }

    private func targetMatches(_ current: VariantBase?) -> Bool {
        guard let variant = interactionVariant, let mode = interactionMode else { return false }
        let candidate = variant.layers.first { $0.type == (mode == .heal ? .heal : .clone) }
        return variant === current && variant.activeLayer === interactionLayer
            && (!hadInteractionLayer || interactionLayer != nil)
            && candidate === targetLayer && (!hadTargetLayer || targetLayer != nil)
            && variant.image === interactionImage && variant.image?.path == interactionPath
            && variant.isAlive && !variant.isReadOnly
            && DataCoreManager.shared.databaseGeneration == interactionDocument
    }
    
    public enum RetouchMode: Equatable {
        case heal
        case clone
    }
}
