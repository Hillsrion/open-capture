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
        
        let dimensions = maskDimensions(for: layer, variant: variant, canvasSize: canvasSize)
        let width = dimensions.width
        let height = dimensions.height
        guard width > 0, height > 0 else { return }
        
        let normalizedX = max(0.0, min(1.0, point.x / canvasSize.width))
        let normalizedY = max(0.0, min(1.0, point.y / canvasSize.height))
        let centerX = Int(normalizedX * CGFloat(width - 1))
        let centerY = Int(normalizedY * CGFloat(height - 1))
        
        let maxCanvas = max(canvasSize.width, canvasSize.height)
        let diameter = CGFloat(settings.size)
        let radiusX = max(1, Int((diameter / maxCanvas) * CGFloat(width) * 0.5))
        let radiusY = max(1, Int((diameter / maxCanvas) * CGFloat(height) * 0.5))
        let strength = max(0.05, min(1.0, settings.opacity / 100.0))
        
        var mask = layer.mask ?? [Float](repeating: 0.0, count: width * height)
        if mask.count != width * height {
            mask = [Float](repeating: 0.0, count: width * height)
        }
        
        // TODO: Replace with full-resolution GPU brush with hardness/flow/pressure + crop/rotation mapping.
        let minX = max(0, centerX - radiusX)
        let maxX = min(width - 1, centerX + radiusX)
        let minY = max(0, centerY - radiusY)
        let maxY = min(height - 1, centerY + radiusY)
        
        for y in minY...maxY {
            for x in minX...maxX {
                let dx = Float(x - centerX) / Float(radiusX)
                let dy = Float(y - centerY) / Float(radiusY)
                if dx * dx + dy * dy > 1 { continue }
                let index = y * width + x
                switch mode {
                case .draw:
                    mask[index] = min(1.0, mask[index] + strength)
                case .erase:
                    mask[index] = max(0.0, mask[index] - strength)
                }
            }
        }
        
        layer.setMask(mask, width: width, height: height)
        layer.objectWillChange.send()
        variant.isModified = true
        AdjustmentToolController.shared.notifyMaskUpdated()
    }
    
    private func maskDimensions(
        for layer: LayerBase,
        variant: VariantBase,
        canvasSize: CGSize
    ) -> (width: Int, height: Int) {
        if let size = layer.resolvedMaskSize(imageSize: variant.image?.size) {
            return (Int(size.width), Int(size.height))
        }
        guard canvasSize.width > 0, canvasSize.height > 0 else { return (512, 512) }
        let longestEdge = 1024.0
        let scale = longestEdge / max(canvasSize.width, canvasSize.height)
        return (
            max(1, Int((canvasSize.width * scale).rounded())),
            max(1, Int((canvasSize.height * scale).rounded()))
        )
    }
}
