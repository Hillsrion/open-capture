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
    private var strokePath: [(x: Double, y: Double)] = []
    private var strokeSourceDiameter: Double = 0
    private var strokeSourceWidth: Double = 0
    private var strokeSourceHeight: Double = 0
    private var strokeHardness: Float = 0
    private var strokeMode: BrushMode = .draw
    private var strokeMaskWidth = 0
    private var strokeMaskHeight = 0
    private let strokePreviewOwner = UUID()
    private var strokeComponentTarget: LayerNativeMaskEditor.NativeComponentEditTarget?
    private var strokeComponentMask: [Float]?
    private var strokeComponentInitial: [Float]?
    /// The open blemish-protection gesture (the measured variant-owned
    /// routing; no layer is resolved or touched).
    private var strokeProtection = false
    private var strokeProtectionInitial: [Float]?

    private init() {}

    /// THE MEASURED PROTECTION ROUTING (Main 0x100f6aa84 + CursorToolUtil
    /// isBlemishProtectionCursorTool: 0x32/0x33): the blemish-protection
    /// brush and eraser paint the VARIANT-OWNED protection mask
    /// (-[MOVariant retouchingBlemishProtectionMask]), never a layer mask.
    /// No layer is resolved, selected or created; the mask materializes
    /// lazily on the raw grid and its UUID is recorded on the variant.
    public func handleProtectionMouseDown(
        at point: CGPoint,
        in image: ImageBase,
        canvasSize: CGSize,
        mode: BrushMode,
        pressure: Float = 1
    ) {
        guard let variant = AdjustmentToolController.shared.currentVariant else { return }
        finishOpenStrokeIfNeeded()
        strokeSnapshot = COVariantHistorySnapshot(variant: variant)
        strokeDatabaseGeneration = variant.hasLoadedPersistedLayers ? DataCoreManager.shared.databaseGeneration : nil
        COUndoRedoManager.shared.beginGrouping(
            for: variant,
            actionName: mode == .draw ? "Blemish Protection Brush" : "Blemish Protection Eraser"
        )
        strokeVariant = variant
        strokeProtection = true
        BrushSettingsManager.shared.activeVariant = variant
        applyProtectionBrush(
            at: point,
            image: image,
            canvasSize: canvasSize,
            mode: mode,
            pressure: pressure,
            variant: variant
        )
    }

    public func handleProtectionMouseDrag(
        at point: CGPoint,
        in image: ImageBase,
        canvasSize: CGSize,
        mode: BrushMode,
        pressure: Float = 1
    ) {
        guard strokeProtection, let variant = strokeVariant else { return }
        applyProtectionBrush(
            at: point,
            image: image,
            canvasSize: canvasSize,
            mode: mode,
            pressure: pressure,
            variant: variant
        )
    }
    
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
        if strokeProtection {
            if strokeDidChange {
                // The mask's UUID was recorded when the first protection
                // stroke materialized the raster (the measured lazy
                // getter); the variant-level datum restores through the
                // history snapshot.
                strokeVariant.isModified = true
                if let strokeSnapshot {
                    MaskEditPersistence.commit(strokeVariant, restoring: strokeSnapshot,
                                               expectedDatabaseGeneration: strokeDatabaseGeneration)
                }
                AdjustmentToolController.shared.refreshToolValues()
                AdjustmentToolController.shared.notifyMaskUpdated()
            }
            COUndoRedoManager.shared.endGrouping(for: strokeVariant)
            self.strokeVariant = nil
            strokeProtection = false
            strokeProtectionInitial = nil
            lastCanvasPoint = nil
            strokeDidChange = false
            strokeSnapshot = nil
            strokeDatabaseGeneration = nil
            return
        }
        if strokeDidChange, let layer = strokeLayer, let target = strokeComponentTarget,
           strokeVariant.layers.contains(where: { $0 === layer }) {
            commitComponentStroke(layer: layer, variant: strokeVariant, target: target)
        } else if strokeDidChange, let layer = strokeLayer, layer.nativeMaskAsset == nil,
           strokeVariant.layers.contains(where: { $0 === layer }) {
            applyAutoMaskGateIfNeeded(layer: layer, variant: strokeVariant)
            strokeVariant.isModified = true
            // The committed stroke's EndPath advances the process-wide
            // drawing revision (the native's modes 0..3 all run through
            // EndPathAuto's fetch-add), so the next IC-analog stroke
            // captures a fresh dither seed.
            RetouchEngine.shared.advanceDrawingRevision()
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
        strokePath = []
        strokeSourceDiameter = 0
        strokeSourceWidth = 0
        strokeSourceHeight = 0
        strokeHardness = 0
        strokeMaskWidth = 0
        strokeMaskHeight = 0
        strokeComponentTarget = nil
        strokeComponentMask = nil
        strokeComponentInitial = nil
    }

    /// The compound stroke's commit - the measured native loop (COMPOSITE_NOTES.md
    /// "Component editing"): the surgical child rewrite keeps every other
    /// component byte, and only the recomposed root's render includes the
    /// stroke. A stale asset (undo, reopen or an external edit mid-gesture)
    /// drops the stroke and restores the pre-gesture coverage.
    private func commitComponentStroke(layer: LayerBase, variant: VariantBase,
                                       target: LayerNativeMaskEditor.NativeComponentEditTarget) {
        guard let mask = strokeComponentMask, let initial = strokeComponentInitial,
              layer.nativeMaskAsset?.data == target.assetData,
              variant.layers.contains(where: { $0 === layer }) else {
            restoreComponentCoverage(layer: layer, target: target)
            return
        }
        var pixels = mask.map { UInt8(min(255, max(0, ($0 * 255).rounded()))) }
        let initialPixels = initial.map { UInt8(min(255, max(0, ($0 * 255).rounded()))) }
        guard pixels != initialPixels else { return }
        // The stroke-end auto-mask gate over the component raster (the same
        // law as the flat layer's gate, quantized on the Gray8 lattice the
        // component stores); a nil result keeps the plain stamp exactly like
        // the native's degradation when the analysis is unavailable.
        if let gated = gatedComponentPixels(initial: initialPixels, current: pixels,
                                            width: target.raster.width,
                                            height: target.raster.height, variant: variant) {
            pixels = gated
        }
        let raster = NativeMaskArchive.Raster(width: target.raster.width, height: target.raster.height,
                                               pixels: pixels)
        do {
            let updated = try target.archive.settingComponentRaster(
                raster, for: target.componentID, in: target.rootID)
            let asset = try NativeMaskAsset(archive: updated, id: target.rootID)
            layer.setNativeMaskAsset(asset)
            layer.clearMaskPreview(owner: strokePreviewOwner)
            variant.isModified = true
            // The committed stroke's EndPath advances the process-wide drawing
            // revision exactly like the flat layer's commit.
            RetouchEngine.shared.advanceDrawingRevision()
            if let strokeSnapshot {
                MaskEditPersistence.commit(variant, restoring: strokeSnapshot,
                                           expectedDatabaseGeneration: strokeDatabaseGeneration)
            }
            AdjustmentToolController.shared.refreshToolValues()
            AdjustmentToolController.shared.notifyMaskUpdated()
        } catch {
            restoreComponentCoverage(layer: layer, target: target)
        }
    }

    /// Drops the stroke preview after a refused or failed compound stroke;
    /// the committed asset and its coverage were never touched, so clearing
    /// the transient channel restores the pre-gesture display exactly.
    private func restoreComponentCoverage(layer: LayerBase,
                                          target: LayerNativeMaskEditor.NativeComponentEditTarget) {
        layer.clearMaskPreview(owner: strokePreviewOwner)
    }

    /// The stroke-end auto-mask gate over one Gray8 raster pair - the same
    /// decoded law as the flat layer path (the re-stamped reference/region
    /// footprints, the six gate planes, and
    /// `initial + (stroke - initial) * gate / 255` over the touched region),
    /// quantized on the component's Gray8 lattice. Returns nil when the gate
    /// does not apply; the caller keeps the plain stamped raster.
    private func gatedComponentPixels(initial: [UInt8], current: [UInt8], width: Int, height: Int,
                                      variant: VariantBase) -> [UInt8]? {
        let manager = BrushSettingsManager.shared
        let settings = strokeMode == .draw ? manager.drawBrushSettings : manager.eraseBrushSettings
        guard settings.autoMaskEnabled, !strokePath.isEmpty,
              strokeSourceDiameter > 0, strokeSourceWidth > 0, strokeSourceHeight > 0,
              let image = variant.image,
              let plane = RetouchEngine.shared.autoMaskPlane(for: image),
              current.count == initial.count, current.count == width * height,
              width > 0, height > 0 else { return nil }
        let dabs = strokePath.map {
            (x: $0.x * Double(plane.width), y: $0.y * Double(plane.height))
        }
        let scale = Double(plane.width) / strokeSourceWidth
        let referenceRadius = (Double(NativeAutoMask.reStampSize(
            size: Float(strokeSourceDiameter), hardness: strokeHardness, variant: 0)) / 2 - 0.5) * scale
        let regionRadius = (Double(NativeAutoMask.reStampSize(
            size: Float(strokeSourceDiameter), hardness: strokeHardness, variant: 1)) / 2 - 0.5) * scale
        let referenceSamples = NativeAutoMask.footprintSamples(
            plane: plane, dabs: dabs, radius: max(0, referenceRadius))
        let regionSamples = NativeAutoMask.footprintSamples(
            plane: plane, dabs: dabs, radius: max(0, regionRadius))
        guard !referenceSamples.isEmpty else { return nil }
        let gate = NativeAutoMask.gatePlanes(referenceSamples: referenceSamples,
                                             regionSamples: regionSamples)
        let radiusX = max(0.5, strokeSourceDiameter / Double(strokeSourceWidth)
            * Double(width) * 0.5)
        let radiusY = max(0.5, strokeSourceDiameter / Double(strokeSourceHeight)
            * Double(height) * 0.5)
        var minX = width, minY = height, maxX = 0, maxY = 0
        for dab in strokePath {
            let centerX = dab.x * Double(width - 1)
            let centerY = dab.y * Double(height - 1)
            minX = min(minX, Int(floor(centerX - radiusX)))
            maxX = max(maxX, Int(ceil(centerX + radiusX)))
            minY = min(minY, Int(floor(centerY - radiusY)))
            maxY = max(maxY, Int(ceil(centerY + radiusY)))
        }
        minX = max(0, minX)
        minY = max(0, minY)
        maxX = min(width - 1, maxX)
        maxY = min(height - 1, maxY)
        guard minX <= maxX, minY <= maxY else { return nil }
        var result = current
        for y in minY...maxY {
            for x in minX...maxX {
                let index = y * width + x
                let delta = Int(current[index]) - Int(initial[index])
                guard delta != 0 else { continue }
                guard let color = plane.sample(
                    normalizedX: Double(x) / Double(max(1, width - 1)),
                    normalizedY: Double(y) / Double(max(1, height - 1))
                ) else { continue }
                let gateByte = gate.gate(for: color)
                guard gateByte != 255 else { continue }
                let value = Int(initial[index])
                    + Int((Float(delta) * Float(gateByte) / 255).rounded())
                result[index] = UInt8(min(255, max(0, value)))
            }
        }
        return result
    }

    /// The auto-mask analysis (the stroke's `EndPathLocked`): when the
    /// flag is on and the image raster is available, the stroke's own
    /// dab chain is re-stamped at the decoded sizes (`reStampSize`:
    /// the reference at size/3, the region at
    /// size * (2.5 - 0.015 * hardness) - `AutoStroke` rewrites the
    /// brush, not the dab positions), the rasterized footprints
    /// sample the image (`footprintSamples` - the probe-pinned
    /// coverage->=0.5 disks), the six gate planes segment the
    /// samples (`segmentMapPlane`), and every pixel the stroke touched
    /// is re-composed as `initial + (stroke - initial) * gate / 255` -
    /// the suppressed side falls back to its pre-stroke value, exactly
    /// like the native's gated coverage. When the raster is unavailable
    /// the stroke degrades to the plain stamp (the native behaves the
    /// same when `AutoMaskGetRGB16` fails).
    private func applyAutoMaskGateIfNeeded(layer: LayerBase, variant: VariantBase) {
        let manager = BrushSettingsManager.shared
        let settings = strokeMode == .draw ? manager.drawBrushSettings : manager.eraseBrushSettings
        guard settings.autoMaskEnabled,
              !strokePath.isEmpty,
              strokeSourceDiameter > 0,
              strokeSourceWidth > 0,
              let image = variant.image,
              let plane = RetouchEngine.shared.autoMaskPlane(for: image),
              let initial = strokeInitialMask,
              let mask = layer.mask,
              mask.count == initial.count,
              strokeMaskWidth > 0, strokeMaskHeight > 0,
              mask.count == strokeMaskWidth * strokeMaskHeight else { return }

        // The chain dabs in the analysis plane's pixel space; the
        // re-stamped radii scale from the source pixels to the plane.
        let dabs = strokePath.map {
            (x: $0.x * Double(plane.width), y: $0.y * Double(plane.height))
        }
        let scale = Double(plane.width) / strokeSourceWidth
        let referenceRadius = (Double(NativeAutoMask.reStampSize(
            size: Float(strokeSourceDiameter), hardness: strokeHardness, variant: 0)) / 2 - 0.5) * scale
        let regionRadius = (Double(NativeAutoMask.reStampSize(
            size: Float(strokeSourceDiameter), hardness: strokeHardness, variant: 1)) / 2 - 0.5) * scale
        let referenceSamples = NativeAutoMask.footprintSamples(
            plane: plane, dabs: dabs, radius: max(0, referenceRadius))
        let regionSamples = NativeAutoMask.footprintSamples(
            plane: plane, dabs: dabs, radius: max(0, regionRadius))
        guard !referenceSamples.isEmpty else { return }
        let gate = NativeAutoMask.gatePlanes(referenceSamples: referenceSamples,
                                             regionSamples: regionSamples)

        // The touched region in mask pixels: the path's dab footprints. The
        // re-stamped diameter is in source pixels; the mask's grid has its
        // own padding, so scale through each side's pixel counts.
        let radiusX = max(0.5, strokeSourceDiameter / Double(strokeSourceWidth)
            * Double(strokeMaskWidth) * 0.5)
        let radiusY = max(0.5, strokeSourceDiameter / Double(strokeSourceHeight)
            * Double(strokeMaskHeight) * 0.5)
        var minX = strokeMaskWidth
        var minY = strokeMaskHeight
        var maxX = 0
        var maxY = 0
        for dab in strokePath {
            let centerX = dab.x * Double(strokeMaskWidth - 1)
            let centerY = dab.y * Double(strokeMaskHeight - 1)
            minX = min(minX, Int(floor(centerX - radiusX)))
            maxX = max(maxX, Int(ceil(centerX + radiusX)))
            minY = min(minY, Int(floor(centerY - radiusY)))
            maxY = max(maxY, Int(ceil(centerY + radiusY)))
        }
        minX = max(0, minX)
        minY = max(0, minY)
        maxX = min(strokeMaskWidth - 1, maxX)
        maxY = min(strokeMaskHeight - 1, maxY)
        guard minX <= maxX, minY <= maxY else { return }

        var result = mask
        for y in minY...maxY {
            for x in minX...maxX {
                let index = y * strokeMaskWidth + x
                let delta = result[index] - initial[index]
                guard delta != 0 else { continue }
                guard let color = plane.sample(
                    normalizedX: Double(x) / Double(max(1, strokeMaskWidth - 1)),
                    normalizedY: Double(y) / Double(max(1, strokeMaskHeight - 1))
                ) else { continue }
                let gateByte = gate.gate(for: color)
                guard gateByte != 255 else { continue }
                result[index] = initial[index] + delta * Float(gateByte) / 255
            }
        }
        layer.setMask(result, width: strokeMaskWidth, height: strokeMaskHeight)
        layer.objectWillChange.send()
        AdjustmentToolController.shared.notifyMaskUpdated()
    }
    
    /// One protection drag: stamp the variant-owned protection raster (the
    /// same dab kernel as the flat layer path) on the raw grid, with the
    /// protection brush/eraser settings family.
    private func applyProtectionBrush(
        at point: CGPoint,
        image: ImageBase,
        canvasSize: CGSize,
        mode: BrushMode,
        pressure: Float,
        variant: VariantBase
    ) {
        guard variant.isAlive, !variant.isReadOnly,
              strokeDatabaseGeneration == nil
                  || strokeDatabaseGeneration == DataCoreManager.shared.databaseGeneration,
              canvasSize.width > 0, canvasSize.height > 0 else { return }
        // The protection mask lives on the raw grid (the retouching records'
        // grid - the native stores the mask image-side).
        guard let layer = variant.activeLayer, layer.type == .adjustment,
              let dimensions = try? GradientMaskGeometry.dimensions(layer: layer, image: variant.image) else { return }
        let width = dimensions.width
        let height = dimensions.height
        guard width > 0, height > 0, variant.ensureBlemishProtectionMask(width: width, height: height) else { return }

        let manager = BrushSettingsManager.shared
        let settings = mode == .draw ? manager.blemishProtectionBrushSettings : manager.blemishProtectionEraserSettings

        var mask = variant.blemishProtectionMask ?? [Float](repeating: 0, count: width * height)
        if mask.count != width * height { return }
        if strokeProtectionInitial?.count != mask.count {
            strokeProtectionInitial = mask
            lastCanvasPoint = nil
        }
        let initialMask = strokeProtectionInitial ?? mask
        let effectivePressure = settings.penPressureEnabled ? max(0.05, min(1, pressure)) : 1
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
        variant.setBlemishProtectionMask(mask)
        variant.objectWillChange.send()
        variant.isModified = true
        AdjustmentToolController.shared.notifyMaskUpdated()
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
        // The measured native loop edits the compound's SELECTED component
        // (COMPOSITE_NOTES.md "Component editing"); the stroke never redirects
        // to another drawing layer, and cached graph pixels are never a flat
        // drawing surface. Recheck on every drag, not just initial selection.
        if layer.nativeMaskAsset != nil {
            applyComponentBrush(at: point, image: image, canvasSize: canvasSize, mode: mode,
                                pressure: pressure, layer: layer, variant: variant)
            return
        }
        guard variant.layers.contains(where: { $0 === layer }),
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
        // The auto-mask analysis (the stroke's EndPath) needs the
        // path's source-space footprint: record the normalized dab
        // centers and the brush's source-pixel diameter.
        let displayedWidth = max(1, display.rect.width * display.zoom)
        let sourcePixelDiameter = Double(diameter) / Double(displayedWidth)
            * Double(display.mapping.outputSize.width)
        strokeSourceDiameter = sourcePixelDiameter
        strokeSourceWidth = Double(display.mapping.sourceSize.width)
        strokeSourceHeight = Double(display.mapping.sourceSize.height)
        strokeHardness = Float(settings.hardness)
        strokeMode = mode
        strokeMaskWidth = width
        strokeMaskHeight = height
        var didApply = false

        for sample in samples {
            guard let normalized = normalizedImagePoint(
                from: sample,
                display: display,
                canvasSize: canvasSize
            ) else { continue }
            strokePath.append((x: Double(normalized.x), y: Double(normalized.y)))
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

    /// One drag against a compound layer: resolve the selected component once
    /// per gesture (a refusal no-ops without redirect), stamp the component's
    /// Gray8 lattice with the same decoded dab kernel, and preview the
    /// recomposed coverage on the layer's display cache. The stroke-end
    /// auto-mask gate applies at commit over the component raster: the
    /// component's source is a plain drawing mask handle (the recompose probe
    /// strokes it exactly like a flat layer), and the gate is the stroke's
    /// EndPathLocked analysis over the touched region of the edited buffer -
    /// so the measured plain-drawing gate law carries over unchanged.
    private func applyComponentBrush(
        at point: CGPoint,
        image: ImageBase,
        canvasSize: CGSize,
        mode: BrushMode,
        pressure: Float,
        layer: LayerBase,
        variant: VariantBase
    ) {
        guard variant.layers.contains(where: { $0 === layer }),
              strokeDatabaseGeneration == nil || strokeDatabaseGeneration == DataCoreManager.shared.databaseGeneration,
              canvasSize.width > 0, canvasSize.height > 0 else { return }
        if strokeLayerID != layer.id || strokeComponentTarget == nil {
            guard let target = try? LayerNativeMaskEditor.editableDrawingComponent(
                for: layer, in: variant, expectedDatabaseGeneration: strokeDatabaseGeneration),
                // The measured brush-path law (the oracle's compound-brush-luma
                // golden): a mode-0 BeginPath is REFUSED with status 202 on a
                // flat cached-Luma root AND on a compound containing a 257
                // child in EITHER position - the engine's drawing mutation
                // refuses the 257 (the app-level loop strokes the SELECTED
                // component's source handle, so the selected child's type
                // decides). Unlike the Magic Brush's deposit chain - where
                // the compile ACCEPTS the 257 and the flatten converts it -
                // the standard brush never engages a cached-Luma target.
                !target.componentIsCachedLuma else { return }
            strokeLayerID = layer.id
            strokeComponentTarget = target
            strokeComponentInitial = target.raster.pixels.map { Float($0) / 255 }
            strokeComponentMask = strokeComponentInitial
            lastCanvasPoint = nil
        }
        guard let target = strokeComponentTarget, let initial = strokeComponentInitial,
              var mask = strokeComponentMask else { return }
        let width = target.raster.width, height = target.raster.height
        let manager = BrushSettingsManager.shared
        let settings = (mode == .draw) ? manager.drawBrushSettings : manager.eraseBrushSettings
        let effectivePressure = settings.penPressureEnabled
            ? max(0.05, min(1, pressure))
            : 1
        let diameter = max(1, CGFloat(settings.size) * CGFloat(effectivePressure))
        let spacing = max(1, diameter * 0.2)
        let samples = interpolatedPoints(from: lastCanvasPoint, to: point, spacing: spacing)
        let display = displayGeometry(for: image, canvasSize: canvasSize, variant: variant)
        // The auto-mask gate (the stroke's EndPathLocked analysis) runs at the
        // stroke's end over the edited buffer; record the path's source-space
        // footprint exactly like the flat layer path.
        let displayedWidth = max(1, display.rect.width * display.zoom)
        let sourcePixelDiameter = Double(diameter) / Double(displayedWidth)
            * Double(display.mapping.outputSize.width)
        strokeSourceDiameter = sourcePixelDiameter
        strokeSourceWidth = Double(display.mapping.sourceSize.width)
        strokeSourceHeight = Double(display.mapping.sourceSize.height)
        strokeHardness = Float(settings.hardness)
        strokeMaskWidth = width
        strokeMaskHeight = height
        var didApply = false
        for sample in samples {
            guard let normalized = normalizedImagePoint(
                from: sample,
                display: display,
                canvasSize: canvasSize
            ) else { continue }
            strokePath.append((x: Double(normalized.x), y: Double(normalized.y)))
            didApply = stamp(
                normalizedPoint: normalized,
                display: display,
                diameter: diameter,
                pressure: effectivePressure,
                settings: settings,
                mode: mode,
                width: width,
                height: height,
                initialMask: initial,
                mask: &mask
            ) || didApply
        }
        lastCanvasPoint = point
        strokeComponentMask = mask
        guard didApply else { return }
        strokeDidChange = true
        strokeMode = mode
        let pixels = mask.map { UInt8(min(255, max(0, ($0 * 255).rounded()))) }
        let current = NativeMaskArchive.Raster(width: width, height: height, pixels: pixels)
        guard let composed = try? target.composedCoverage(substituting: current,
                                                          for: target.componentID) else { return }
        // The preview is viewer-only: a flat setMask would rasterize the layer
        // and detach the native asset, which is exactly the cached-graph-pixels
        // law the compound stroke must not break.
        layer.setMaskPreview(composed.map { Float($0) / 255 }, width: width, height: height,
                             owner: strokePreviewOwner)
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
        let mapping = ICGeometryMapping(sourceSize: sourceSize, settings: settings)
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

    /// The stamp of one dab, rasterized with the decoded DrawPathStroke
    /// law (NATIVE_AUTO_MASK_NOTES.md "The plain modes' storage law"):
    /// the three-radii profile (outer = max(1, (midpoint*5 - core*3)/2)),
    /// the Q10 falloff LUT, and the quantized Gray8 deposit
    /// `delta = (weightQ20 * (cap - current)) >> 20` then
    /// `current += (delta * rate + 512) >> 10`. The profile lives in the
    /// source-pixel stroke space; the app's mask grid is a coarser
    /// lattice, so the sample offsets rescale per axis before the weight
    /// lookup and the bounds take the outer radius per axis. The
    /// per-stroke cap keeps the controller's original semantics (the
    /// draw saturates at the stroke-start value moved toward 1 by the
    /// opacity, the erase toward 0) quantized onto the Gray8 lattice the
    /// native stores.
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
        let sourceWidth = display.mapping.sourceSize.width
        let sourceHeight = display.mapping.sourceSize.height
        guard sourcePixelDiameter > 0, sourceWidth > 0, sourceHeight > 0 else { return false }
        let size = Float(sourcePixelDiameter)
        let hardness = max(0, min(100, settings.hardness))
        let opacity = max(0, min(1, settings.opacity / 100)) * pressure
        let flow = max(0, min(1, settings.flow / 100)) * pressure
        let rate = Int((flow * 1024) + 0.5)
        guard opacity > 0, rate > 0 else { return false }
        let outerSource = CGFloat(NativeCoverBrushDab.strokeOuterRadius(size: size, hardness: hardness))
        let scaleX = sourceWidth / CGFloat(width)
        let scaleY = sourceHeight / CGFloat(height)
        let radiusX = max(0.5, outerSource / scaleX)
        let radiusY = max(0.5, outerSource / scaleY)
        let minX = max(0, Int(floor(centerX - radiusX)))
        let maxX = min(width - 1, Int(ceil(centerX + radiusX)))
        let minY = max(0, Int(floor(centerY - radiusY)))
        let maxY = min(height - 1, Int(ceil(centerY + radiusY)))

        var didApply = false
        for y in minY...maxY {
            let dy = Float((CGFloat(y) - centerY) * scaleY)
            for x in minX...maxX {
                let dx = Float((CGFloat(x) - centerX) * scaleX)
                let weight = NativeCoverBrushDab.strokeWeight(size: size, hardness: hardness, dx: dx, dy: dy)
                guard weight > 0 else { continue }
                let index = y * width + x
                let current = min(255, max(0, Int((mask[index] * 255).rounded())))
                let initial = min(255, max(0, Int((initialMask[index] * 255).rounded())))
                let cap: Int
                switch mode {
                case .draw:
                    cap = Int(((Float(initial) + (1 - Float(initial) / 255) * opacity) * 255).rounded())
                    guard current < cap else { continue }
                case .erase:
                    cap = Int((Float(initial) * (1 - opacity)).rounded())
                    guard current > cap else { continue }
                }
                let delta = (weight * (cap - current)) >> 20
                let next = min(255, max(0, current + ((delta * rate + 512) >> 10)))
                mask[index] = Float(next) / 255
                didApply = true
            }
        }
        // The auto-mask gate (the decoded ImageCore segmentation) runs
        // once at the stroke's end over this stamp's result; see
        // applyAutoMaskGateIfNeeded.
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
