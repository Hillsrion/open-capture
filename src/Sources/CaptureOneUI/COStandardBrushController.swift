import SwiftUI
import AppCoreShared
import DataCore

/// Controller for the Standard Masking Brush (Reference: 2-HZ7HSYXUQ).
@MainActor
public class COStandardBrushController: ObservableObject {
    public static let shared = COStandardBrushController()

    private weak var strokeVariant: VariantBase?
    
    private init() {}
    
    public func handleMouseDown(at point: CGPoint, in image: ImageBase, canvasSize: CGSize, mode: BrushMode) {
        guard let variant = AdjustmentToolController.shared.currentVariant else { return }
        finishOpenStrokeIfNeeded()
        COUndoRedoManager.shared.beginGrouping(
            for: variant,
            actionName: mode == .draw ? "Draw Mask" : "Erase Mask"
        )
        strokeVariant = variant

        let manager = BrushSettingsManager.shared
        manager.activeVariant = variant
        let tool: CursorToolType = mode == .draw ? .drawMask : .eraseMask
        guard let layer = manager.appropriateLayerForCursorTool(tool) else {
            finishOpenStrokeIfNeeded()
            return
        }
        
        beginMaskOverlayIfNeeded()
        applyBrush(at: point, canvasSize: canvasSize, mode: mode, layer: layer, variant: variant)
        print("[Brush] Mouse Down at \(point) in mode \(mode)")
    }
    
    public func handleMouseDrag(at point: CGPoint, in image: ImageBase, canvasSize: CGSize, mode: BrushMode) {
        guard let variant = strokeVariant ?? AdjustmentToolController.shared.currentVariant else { return }
        guard let layer = variant.activeLayer else { return }
        applyBrush(at: point, canvasSize: canvasSize, mode: mode, layer: layer, variant: variant)
    }
    
    public func handleMouseUp(to variant: VariantBase) {
        let targetVariant = strokeVariant ?? variant
        print("[Brush] Mouse Up")
        endMaskOverlayIfNeeded()
        targetVariant.isModified = true
        AdjustmentToolController.shared.notifyMaskUpdated()
        AdjustmentToolController.shared.refreshToolValues()
        finishOpenStrokeIfNeeded()
    }
    
    public enum BrushMode {
        case draw
        case erase
    }
    
    private func beginMaskOverlayIfNeeded() {
        let controller = AdjustmentToolController.shared
        if controller.maskVisibilityMode == 2 {
            controller.showMaskOverlay = true
        }
    }
    
    private func endMaskOverlayIfNeeded() {
        let controller = AdjustmentToolController.shared
        if controller.maskVisibilityMode == 2 {
            controller.showMaskOverlay = false
        }
    }

    private func finishOpenStrokeIfNeeded() {
        guard let strokeVariant else { return }
        COUndoRedoManager.shared.endGrouping(for: strokeVariant)
        self.strokeVariant = nil
    }
    
    private func applyBrush(at point: CGPoint,
                            canvasSize: CGSize,
                            mode: BrushMode,
                            layer: LayerBase,
                            variant: VariantBase) {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return }
        let manager = BrushSettingsManager.shared
        let settings = (mode == .draw) ? manager.drawBrushSettings : manager.eraseBrushSettings
        
        let side = maskSide(for: layer, variant: variant)
        guard side > 0 else { return }
        
        let normalizedX = max(0.0, min(1.0, point.x / canvasSize.width))
        let normalizedY = max(0.0, min(1.0, point.y / canvasSize.height))
        let centerX = Int(normalizedX * CGFloat(side - 1))
        let centerY = Int(normalizedY * CGFloat(side - 1))
        
        let maxCanvas = max(canvasSize.width, canvasSize.height)
        let diameter = CGFloat(settings.size)
        let radius = max(1, Int((diameter / maxCanvas) * CGFloat(side) * 0.5))
        let strength = max(0.05, min(1.0, settings.opacity / 100.0))
        
        var mask = layer.mask ?? [Float](repeating: 0.0, count: side * side)
        
        // TODO: Replace with full-resolution GPU brush with hardness/flow/pressure + crop/rotation mapping.
        let minX = max(0, centerX - radius)
        let maxX = min(side - 1, centerX + radius)
        let minY = max(0, centerY - radius)
        let maxY = min(side - 1, centerY + radius)
        
        for y in minY...maxY {
            for x in minX...maxX {
                let dx = x - centerX
                let dy = y - centerY
                if dx * dx + dy * dy > radius * radius { continue }
                let index = y * side + x
                switch mode {
                case .draw:
                    mask[index] = min(1.0, mask[index] + strength)
                case .erase:
                    mask[index] = max(0.0, mask[index] - strength)
                }
            }
        }
        
        layer.mask = mask
        layer.objectWillChange.send()
        variant.isModified = true
        AdjustmentToolController.shared.notifyMaskUpdated()
    }
    
    private func maskSide(for layer: LayerBase, variant: VariantBase) -> Int {
        if let mask = layer.mask, mask.count > 0 {
            return Int(Double(mask.count).squareRoot())
        }
        if let luminance = variant.luminanceData, luminance.count > 0 {
            return Int(Double(luminance.count).squareRoot())
        }
        return 512
    }
}
