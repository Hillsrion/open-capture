import Foundation
import AppCoreShared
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
        finishInteractionHistoryIfNeeded()
        COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Magic Brush")
        interactionVariant = variant
        ensureMagicBrushLayer()
        beginMaskOverlayIfNeeded()
        self.isInteracting = true
        self.updateSelection(at: point, in: image)
    }
    
    /// Handle mouse drag for real-time tolerance adjustment or position update.
    public func handleMouseDrag(at point: CGPoint, in image: ImageBase) {
        guard isInteracting else { return }
        // Logic: horizontal drag often adjusts tolerance in Capture One
        self.updateSelection(at: point, in: image)
    }
    
    /// Handle mouse up to finalize the mask.
    public func handleMouseUp(to variant: VariantBase, isErasing: Bool) {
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
        guard let preview = currentSelectionPreview else { return }
        
        print("[MagicBrush] Finalizing mask for variant: \(targetVariant.variantUUID)")
        
        // Finalize the mask and apply to the variant's active layer
        if let activeLayer = targetVariant.activeLayer as? VariantMagicBrushLayer {
            if isErasing, let existing = activeLayer.mask {
                let targetSize = activeLayer.resolvedMaskSize(imageSize: targetVariant.image?.size)
                let previewSize = targetVariant.image?.size
                let eraseMask = COMaskCompositionEngine.resample(
                    mask: preview,
                    from: previewSize,
                    to: targetSize
                ) ?? preview
                activeLayer.setMask(
                    COMaskCompositionEngine.combine(mask1: existing, mask2: eraseMask, operation: .subtract),
                    preferredSize: targetSize
                )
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
        let tolerance = Float(settings.tolerance / 100.0)
        let mask = selectionService.selectRegion(at: point, 
                                                tolerance: tolerance, 
                                                in: image, 
                                                settings: settings)
        
        DispatchQueue.main.async {
            self.currentSelectionPreview = mask
        }
    }
    
    private func updatePreview() {
        // Triggered when tolerance changes during an interaction
        print("[MagicBrush] Updating preview for tolerance change.")
    }
    
    private func ensureMagicBrushLayer() {
        guard let variant = AdjustmentToolController.shared.currentVariant else { return }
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
    }
}
