import Foundation
import AppCoreShared
import DataCore
import ImageCore
import Combine

/// High-fidelity Magic Brush Controller (UI-205).
/// Coordinates brush state, mouse interactions, and smart selection logic.
public class COMagicBrushController: ObservableObject {
    public static let shared = COMagicBrushController()
    
    @Published public var settings = MagicBrushSettings()
    @Published public var isInteracting: Bool = false
    @Published public var currentSelectionPreview: [Float]?
    
    private var selectionService = COSmartSelectionService.shared
    private var cancellables = Set<AnyCancellable>()
    private weak var interactionVariant: VariantBase?
    private weak var interactionLayer: VariantMagicBrushLayer?
    private weak var interactionImage: ImageBase?
    private var interactionDatabaseGeneration: UUID?
    private var selectionRequestID: UUID?

    // The compound component path (the measured law: ImageCore REFUSES a
    // mode-2 BeginPath on a compound root with status 202, so the Magic
    // Brush edits the selected drawing component through the same loop as
    // the standard brush - the component-source stroke and the re-compose
    // are measured accepted).
    private var componentTarget: LayerNativeMaskEditor.NativeComponentEditTarget?
    private weak var componentVariant: VariantBase?
    private var componentSnapshot: COVariantHistorySnapshot?
    private var componentGeneration: UUID?
    
    private init() {
        // Observer for tolerance changes during interaction
        settings.$tolerance
            .sink { [weak self] _ in
                if self?.isInteracting == true {
                    self?.updatePreview()
                }
            }
            .store(in: &cancellables)
    }
    
    /// Handle the initial mouse click.
    public func handleMouseDown(at point: CGPoint, in image: ImageBase) {
        guard let variant = AdjustmentToolController.shared.currentVariant else { return }
        if let layer = variant.activeLayer, layer.type == .adjustment,
           let target = try? LayerNativeMaskEditor.editableDrawingComponent(for: layer, in: variant) {
            finishInteractionHistoryIfNeeded()
            COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Magic Brush")
            componentTarget = target
            componentVariant = variant
            componentSnapshot = COVariantHistorySnapshot(variant: variant)
            componentGeneration = DataCoreManager.shared.databaseGeneration
            beginMaskOverlayIfNeeded()
            isInteracting = true
            updateSelection(at: point, in: image)
            return
        }
        guard legacyTargetIsAvailable(in: variant) else { return }
        finishInteractionHistoryIfNeeded()
        COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Magic Brush")
        interactionVariant = variant
        ensureMagicBrushLayer()
        interactionLayer = variant.activeLayer as? VariantMagicBrushLayer
        interactionImage = image
        interactionDatabaseGeneration = DataCoreManager.shared.databaseGeneration
        beginMaskOverlayIfNeeded()
        self.isInteracting = true
        self.updateSelection(at: point, in: image)
    }
    
    /// Handle mouse drag for real-time tolerance adjustment or position update.
    public func handleMouseDrag(at point: CGPoint, in image: ImageBase) {
        guard isInteracting, hasValidInteraction || hasValidComponentInteraction else { return }
        // Logic: horizontal drag often adjusts tolerance in Capture One
        self.updateSelection(at: point, in: image)
    }
    
    /// Handle mouse up to finalize the mask.
    public func handleMouseUp(to variant: VariantBase, isErasing: Bool) {
        if let target = componentTarget, let componentVariant, componentVariant.isAlive {
            defer {
                isInteracting = false
                currentSelectionPreview = nil
                endMaskOverlayIfNeeded()
                COUndoRedoManager.shared.endGrouping(for: componentVariant)
                clearComponentInteraction()
            }
            guard isInteracting, hasValidComponentInteraction,
                  let preview = currentSelectionPreview else { return }
            commitComponentSelection(target, variant: componentVariant,
                                    selection: preview, isErasing: isErasing)
            return
        }
        let targetVariant = interactionVariant ?? variant
        guard isInteracting else {
            finishInteractionHistoryIfNeeded()
            return
        }
        defer {
            isInteracting = false
            currentSelectionPreview = nil
            endMaskOverlayIfNeeded()
            finishInteractionHistoryIfNeeded()
        }
        guard hasValidInteraction, let preview = currentSelectionPreview else { return }
        
        print("[MagicBrush] Finalizing mask for variant: \(targetVariant.variantUUID)")
        
        // Finalize the mask and apply to the variant's active layer
        if let activeLayer = targetVariant.activeLayer as? VariantMagicBrushLayer {
            let targetSize = activeLayer.resolvedMaskSize(imageSize: targetVariant.image?.size)
            let previewSize = targetVariant.image?.size
            if isErasing, let existing = activeLayer.mask {
                let eraseMask = COMaskCompositionEngine.resample(
                    mask: preview,
                    from: previewSize,
                    to: targetSize
                ) ?? preview
                activeLayer.setMask(
                    COMaskCompositionEngine.combine(mask1: existing, mask2: eraseMask, operation: .subtract),
                    preferredSize: targetSize
                )
            } else if let existing = activeLayer.mask {
                // The measured draw law (mode 3, maximum): the selection
                // unions onto the layer's current coverage, never replacing it.
                let deposited = COMaskCompositionEngine.resample(
                    mask: preview, from: previewSize, to: targetSize
                ) ?? preview
                activeLayer.setMask(zip(existing, deposited).map { max($0, $1) },
                                    preferredSize: targetSize)
            } else {
                activeLayer.setMask(preview, preferredSize: targetVariant.image?.size)
            }
            activeLayer.objectWillChange.send()
            targetVariant.isModified = true
            AdjustmentToolController.shared.notifyMaskUpdated()
            print("[MagicBrush] Applying mask buffer to layer \(activeLayer.name)")
        }
    }
    
    private func updateSelection(at point: CGPoint, in image: ImageBase) {
        guard hasValidComponentInteraction || (hasValidInteraction && interactionImage === image) else { return }
        let requestID = UUID()
        selectionRequestID = requestID
        let tolerance = Float(settings.tolerance / 100.0)
        let mask = selectionService.selectRegion(at: point, 
                                                tolerance: tolerance, 
                                                in: image, 
                                                settings: settings)
        
        DispatchQueue.main.async {
            guard self.isInteracting,
                  self.hasValidInteraction || self.hasValidComponentInteraction,
                  self.selectionRequestID == requestID else { return }
            self.currentSelectionPreview = mask
        }
    }
    
    private func updatePreview() {
        // Triggered when tolerance changes during an interaction
        print("[MagicBrush] Updating preview for tolerance change.")
    }
    
    private func ensureMagicBrushLayer() {
        guard let variant = AdjustmentToolController.shared.currentVariant else { return }
        guard legacyTargetIsAvailable(in: variant) else { return }
        if variant.activeLayer is VariantMagicBrushLayer { return }
        if let index = variant.layers.firstIndex(where: { $0 is VariantMagicBrushLayer }) {
            variant.activeLayerIndex = index
            return
        }
        let layer = VariantMagicBrushLayer(uuid: UUID().uuidString,
                                           name: "Magic Brush",
                                           type: .adjustment,
                                           context: variant.managedObjectContext)
        variant.layers.append(layer)
        variant.activeLayerIndex = variant.layers.count - 1
        variant.isModified = true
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

    private func finishInteractionHistoryIfNeeded() {
        guard let interactionVariant else { return }
        COUndoRedoManager.shared.endGrouping(for: interactionVariant)
        self.interactionVariant = nil
        interactionLayer = nil
        interactionImage = nil
        interactionDatabaseGeneration = nil
        selectionRequestID = nil
    }

    private var hasValidComponentInteraction: Bool {
        guard let variant = componentVariant, let target = componentTarget,
              let layer = variant.activeLayer else { return false }
        return variant.isAlive && AdjustmentToolController.shared.currentVariant === variant
            && variant.layers.contains(where: { $0 === layer })
            && layer.nativeMaskAsset?.data == target.assetData
            && componentGeneration == DataCoreManager.shared.databaseGeneration
    }

    private func clearComponentInteraction() {
        componentTarget = nil
        componentVariant = nil
        componentSnapshot = nil
        componentGeneration = nil
    }

    /// The compound commit - the standard brush's measured component loop:
    /// the selection becomes the component's coverage (draw replaces, erase
    /// subtracts - the flat Magic Brush's own semantics carried to the
    /// component), then the surgical child rewrite publishes the recomposed
    /// root through the atomic history/persistence transaction. A selection
    /// whose grid does not match the component's (an unavailable analysis)
    /// is a no-op, exactly like the native's degradation.
    private func commitComponentSelection(_ target: LayerNativeMaskEditor.NativeComponentEditTarget,
                                          variant: VariantBase, selection: [Float],
                                          isErasing: Bool) {
        guard let layer = variant.activeLayer,
              layer.nativeMaskAsset?.data == target.assetData,
              variant.layers.contains(where: { $0 === layer }) else { return }
        let componentWidth = target.raster.width, componentHeight = target.raster.height
        guard let image = variant.image, !selection.isEmpty,
              selection.count == componentWidth * componentHeight
              || Int(image.lumaBufferSize.width) == componentWidth
                 && Int(image.lumaBufferSize.height) == componentHeight else { return }
        // The measured AI Select commit (AppCoreShared dump,
        // -[MOVariant(LocalAdjustmentsLayer) addMask:toLayer:erase:alertUserProvider:]):
        // the incoming selection carries the 16-byte record (enabled, 1.0,
        // mode = erase ? 5 : 3), is composed with the target's current
        // coverage into a mini-compound, and the compound is RASTERIZED - so
        // the coverage is blend(selection, over: existing, mode) on the
        // native Gray8 lattice (mode 3 = maximum for draw, 5 = subtract for
        // erase), never a replace.
        let incoming = selection.map { UInt8(min(255, max(0, ($0 * 255).rounded()))) }
        let mode: NativeMaskCompositionParameters.Mode = isErasing ? .subtract : .maximum
        guard let blended = try? NativeMaskCompositionParameters.blending(
            incoming, over: target.raster.pixels, mode: mode) else { return }
        let pixels = blended
        guard pixels != target.raster.pixels else { return }
        let raster = NativeMaskArchive.Raster(width: componentWidth, height: componentHeight,
                                              pixels: pixels)
        do {
            let archive = try target.archive.settingComponentRaster(
                raster, for: target.componentID, in: target.rootID)
            let asset = try NativeMaskAsset(archive: archive, id: target.rootID)
            layer.setNativeMaskAsset(asset)
            variant.isModified = true
            if let componentSnapshot {
                MaskEditPersistence.commit(variant, restoring: componentSnapshot,
                                           expectedDatabaseGeneration: componentGeneration)
            }
            AdjustmentToolController.shared.refreshToolValues()
            AdjustmentToolController.shared.notifyMaskUpdated()
        } catch {
            // The failed rewrite leaves the committed asset untouched.
        }
    }

    private func legacyTargetIsAvailable(in variant: VariantBase) -> Bool {
        // MEASURED (geometry oracle compound-automask modes, see
        // COMPOSITE_NOTES.md "The Magic Brush's compound modes"): BeginPath
        // mode 2 - the auto-mask family the Magic Brush routes through - is
        // REFUSED by ImageCore on a compound root (status 202), while the
        // component-source loop is accepted and the gate carries over. The
        // original's app-level mouse flow (which layer/handle it resolves)
        // is not yet probed, so a native target still refuses here rather
        // than bypassing to another Magic Brush layer.
        guard variant.activeLayer?.nativeMaskAsset == nil else { return false }
        if variant.activeLayer is VariantMagicBrushLayer { return true }
        return variant.layers.first(where: { $0 is VariantMagicBrushLayer })?.nativeMaskAsset == nil
    }

    private var hasValidInteraction: Bool {
        guard let variant = interactionVariant, let layer = interactionLayer else { return false }
        return variant.isAlive && AdjustmentToolController.shared.currentVariant === variant
            && variant.activeLayer === layer && variant.layers.contains(where: { $0 === layer })
            && layer.nativeMaskAsset == nil && variant.image === interactionImage
            && interactionDatabaseGeneration == DataCoreManager.shared.databaseGeneration
    }
}
