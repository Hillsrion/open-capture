import SwiftUI
import AppCoreShared
import DataCore
import ImageCore

/// Controller for the Standard Masking Brush (Reference: 2-HZ7HSYXUQ).
@MainActor
public class COStandardBrushController: ObservableObject {
    public static let shared = COStandardBrushController()

    private weak var strokeVariant: VariantBase?
    private weak var strokeLayer: LayerBase?
    private var strokeInitialMask: [Float]?
    private var strokeLayerID: String?
    private var lastCanvasPoint: CGPoint?
    private var strokeDidChange = false
    private var strokeSnapshot: COVariantHistorySnapshot?
    private var strokeDatabaseGeneration: UUID?
    
    private init() {}
    
    public func handleMouseDown(
        at point: CGPoint,
        in image: ImageBase,
        canvasSize: CGSize,
        mode: BrushMode,
        pressure: Float = 1
    ) {
        guard let variant = AdjustmentToolController.shared.currentVariant else { return }
        let manager = BrushSettingsManager.shared
        guard manager.supportsLegacyMaskBrush(in: variant) else { return }
        finishOpenStrokeIfNeeded()
        strokeSnapshot = COVariantHistorySnapshot(variant: variant)
        strokeDatabaseGeneration = variant.hasLoadedPersistedLayers ? DataCoreManager.shared.databaseGeneration : nil
        COUndoRedoManager.shared.beginGrouping(
            for: variant,
            actionName: mode == .draw ? "Draw Mask" : "Erase Mask"
        )
        strokeVariant = variant

        manager.activeVariant = variant
        let tool: CursorToolType = mode == .draw ? .drawMask : .eraseMask
        guard let layer = manager.appropriateLayerForCursorTool(tool) else {
            finishOpenStrokeIfNeeded()
            return
        }
        strokeLayer = layer
        
        beginMaskOverlayIfNeeded()
        applyBrush(
            at: point,
            image: image,
            canvasSize: canvasSize,
            mode: mode,
            pressure: pressure,
            layer: layer,
            variant: variant
        )
        print("[Brush] Mouse Down at \(point) in mode \(mode)")
    }
    
    public func handleMouseDrag(
        at point: CGPoint,
        in image: ImageBase,
        canvasSize: CGSize,
        mode: BrushMode,
        pressure: Float = 1
    ) {
        guard let variant = strokeVariant else { return }
        guard let layer = strokeLayer, variant.activeLayer === layer else { return }
        applyBrush(
            at: point,
            image: image,
            canvasSize: canvasSize,
            mode: mode,
            pressure: pressure,
            layer: layer,
            variant: variant
        )
    }
    
    public func handleMouseUp(to variant: VariantBase) {
        print("[Brush] Mouse Up")
        endMaskOverlayIfNeeded()
        // Publication (or rollback) happens before the grouped history snapshot.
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
        if strokeDidChange, let layer = strokeLayer, layer.nativeMaskAsset == nil,
           strokeVariant.layers.contains(where: { $0 === layer }) {
            strokeVariant.isModified = true
            if let strokeSnapshot {
                // Let the transaction reject a changed document generation and
                // restore the initial stroke snapshot. Skipping commit here
                // would leave unsaved pixels and a false successful Undo item.
                MaskEditPersistence.commit(strokeVariant, restoring: strokeSnapshot,
                                           expectedDatabaseGeneration: strokeDatabaseGeneration)
            }
            AdjustmentToolController.shared.refreshToolValues()
            AdjustmentToolController.shared.notifyMaskUpdated()
        }
        COUndoRedoManager.shared.endGrouping(for: strokeVariant)
        self.strokeVariant = nil
        strokeLayer = nil
        strokeInitialMask = nil
        strokeLayerID = nil
        lastCanvasPoint = nil
        strokeDidChange = false
        strokeSnapshot = nil
        strokeDatabaseGeneration = nil
    }
    
    private func applyBrush(
        at point: CGPoint,
        image: ImageBase,
        canvasSize: CGSize,
        mode: BrushMode,
        pressure: Float,
        layer: LayerBase,
        variant: VariantBase
    ) {
        // TODO(native component editing parity): cached graph pixels are not a
        // drawing surface. Recheck on every drag, not just initial selection.
        guard layer.nativeMaskAsset == nil,
              variant.layers.contains(where: { $0 === layer }),
              strokeDatabaseGeneration == nil || strokeDatabaseGeneration == DataCoreManager.shared.databaseGeneration,
              canvasSize.width > 0, canvasSize.height > 0 else { return }
        let manager = BrushSettingsManager.shared
        let settings = (mode == .draw) ? manager.drawBrushSettings : manager.eraseBrushSettings
        
        let dimensions = maskDimensions(for: layer, variant: variant, canvasSize: canvasSize)
        let width = dimensions.width
        let height = dimensions.height
        guard width > 0, height > 0 else { return }
        
        var mask = layer.mask ?? [Float](repeating: 0.0, count: width * height)
        if mask.count != width * height {
            mask = [Float](repeating: 0.0, count: width * height)
        }

        if strokeLayerID != layer.id || strokeInitialMask?.count != mask.count {
            strokeLayerID = layer.id
            strokeInitialMask = mask
            lastCanvasPoint = nil
        }
        let initialMask = strokeInitialMask ?? mask
        let effectivePressure = settings.penPressureEnabled
            ? max(0.05, min(1, pressure))
            : 1
        let diameter = max(1, CGFloat(settings.size) * CGFloat(effectivePressure))
        let spacing = max(1, diameter * 0.2)
        let samples = interpolatedPoints(from: lastCanvasPoint, to: point, spacing: spacing)
        let display = displayGeometry(for: image, canvasSize: canvasSize, variant: variant)
        var didApply = false

        for sample in samples {
            guard let normalized = normalizedImagePoint(
                from: sample,
                display: display,
                canvasSize: canvasSize
            ) else { continue }
            didApply = stamp(
                normalizedPoint: normalized,
                display: display,
                diameter: diameter,
                pressure: effectivePressure,
                settings: settings,
                mode: mode,
                width: width,
                height: height,
                initialMask: initialMask,
                mask: &mask
            ) || didApply
        }
        lastCanvasPoint = point
        guard didApply else { return }
        strokeDidChange = true
        
        layer.setMask(mask, width: width, height: height)
        layer.objectWillChange.send()
        variant.isModified = true
        AdjustmentToolController.shared.notifyMaskUpdated()
    }

    private struct DisplayGeometry {
        let rect: CGRect
        let zoom: CGFloat
        let offset: CGPoint
        let mapping: ICGeometryMapping
    }

    private func displayGeometry(
        for image: ImageBase,
        canvasSize: CGSize,
        variant: VariantBase
    ) -> DisplayGeometry {
        let sourceSize = image.size.width > 0 && image.size.height > 0 ? image.size : canvasSize
        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        let mapping = ICGeometryMapping(
            sourceSize: sourceSize,
            rotationDegrees: settings.geometry.rotation,
            cropRect: settings.geometry.cropRect,
            flipHorizontal: settings.flipHorizontal,
            flipVertical: settings.flipVertical,
            keystoneTiltX: Double(settings.geometry.keystoneTiltX),
            keystoneTiltY: Double(settings.geometry.keystoneTiltY),
            keystoneAmount: Double(settings.geometry.keystoneAmount),
            keystoneAspect: Double(settings.geometry.keystoneAspect),
            keystoneSkew: Double(settings.geometry.keystoneSkew),
            keystoneFocalLength: Double(settings.geometry.keystoneFocalLength)
        )
        let fitScale = min(
            canvasSize.width / mapping.outputSize.width,
            canvasSize.height / mapping.outputSize.height
        )
        let fittedSize = CGSize(
            width: mapping.outputSize.width * fitScale,
            height: mapping.outputSize.height * fitScale
        )
        let rect = CGRect(
            x: (canvasSize.width - fittedSize.width) * 0.5,
            y: (canvasSize.height - fittedSize.height) * 0.5,
            width: fittedSize.width,
            height: fittedSize.height
        )
        let controller = AdjustmentToolController.shared
        let zoom = max(0.01, CGFloat(controller.zoomLevel))
        let viewport = controller.viewportRect
        return DisplayGeometry(
            rect: rect,
            zoom: zoom,
            offset: CGPoint(
                x: (0.5 - (viewport.origin.x + viewport.width / 2)) * canvasSize.width * zoom,
                y: (0.5 - (viewport.origin.y + viewport.height / 2)) * canvasSize.height * zoom
            ),
            mapping: mapping
        )
    }

    private func normalizedImagePoint(
        from canvasPoint: CGPoint,
        display: DisplayGeometry,
        canvasSize: CGSize
    ) -> CGPoint? {
        let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
        let unscaled = CGPoint(
            x: center.x + (canvasPoint.x - display.offset.x - center.x) / display.zoom,
            y: center.y + (canvasPoint.y - display.offset.y - center.y) / display.zoom
        )
        guard display.rect.contains(unscaled), display.rect.width > 0, display.rect.height > 0 else {
            return nil
        }
        let normalized = CGPoint(
            x: (unscaled.x - display.rect.minX) / display.rect.width,
            y: (unscaled.y - display.rect.minY) / display.rect.height
        )
        return display.mapping.sourceNormalizedPoint(fromOutputNormalizedPoint: normalized)
    }

    private func interpolatedPoints(from start: CGPoint?, to end: CGPoint, spacing: CGFloat) -> [CGPoint] {
        guard let start else { return [end] }
        let distance = hypot(end.x - start.x, end.y - start.y)
        let count = max(1, Int(ceil(distance / spacing)))
        return (1...count).map { index in
            let progress = CGFloat(index) / CGFloat(count)
            return CGPoint(
                x: start.x + (end.x - start.x) * progress,
                y: start.y + (end.y - start.y) * progress
            )
        }
    }

    private func stamp(
        normalizedPoint: CGPoint,
        display: DisplayGeometry,
        diameter: CGFloat,
        pressure: Float,
        settings: BrushSettings,
        mode: BrushMode,
        width: Int,
        height: Int,
        initialMask: [Float],
        mask: inout [Float]
    ) -> Bool {
        let centerX = normalizedPoint.x * CGFloat(width - 1)
        let centerY = normalizedPoint.y * CGFloat(height - 1)
        let displayedWidth = max(1, display.rect.width * display.zoom)
        let sourcePixelDiameter = diameter / displayedWidth * display.mapping.outputSize.width
        let radiusX = max(
            0.5,
            sourcePixelDiameter / display.mapping.sourceSize.width * CGFloat(width) * 0.5
        )
        let radiusY = max(
            0.5,
            sourcePixelDiameter / display.mapping.sourceSize.height * CGFloat(height) * 0.5
        )
        let hardness = max(0, min(1, settings.hardness / 100))
        let flow = max(0, min(1, settings.flow / 100)) * pressure
        let opacity = max(0, min(1, settings.opacity / 100)) * pressure
        guard flow > 0, opacity > 0 else { return false }
        let minX = max(0, Int(floor(centerX - radiusX)))
        let maxX = min(width - 1, Int(ceil(centerX + radiusX)))
        let minY = max(0, Int(floor(centerY - radiusY)))
        let maxY = min(height - 1, Int(ceil(centerY + radiusY)))

        var didApply = false
        for y in minY...maxY {
            for x in minX...maxX {
                let dx = Float((CGFloat(x) - centerX) / radiusX)
                let dy = Float((CGFloat(y) - centerY) / radiusY)
                let distance = sqrt(dx * dx + dy * dy)
                guard distance <= 1 else { continue }
                let falloff: Float
                if hardness >= 0.999 || distance <= hardness {
                    falloff = 1
                } else {
                    let edge = (distance - hardness) / max(0.001, 1 - hardness)
                    falloff = 1 - edge * edge * (3 - 2 * edge)
                }
                let alpha = max(0, min(1, flow * falloff))
                guard alpha > 0 else { continue }
                let index = y * width + x
                switch mode {
                case .draw:
                    let cap = initialMask[index] + (1 - initialMask[index]) * opacity
                    mask[index] += (cap - mask[index]) * alpha
                case .erase:
                    let floorValue = initialMask[index] * (1 - opacity)
                    mask[index] += (floorValue - mask[index]) * alpha
                }
                mask[index] = max(0, min(1, mask[index]))
                didApply = true
            }
        }
        // TODO(original parity): Auto Mask uses ImageCore's edge-aware color sampler;
        // keep the flag preserved but do not fake that proprietary segmentation path.
        return didApply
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
