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
    private weak var interactionLayer: LayerBase?
    private weak var interactionImage: ImageBase?
    private var interactionDatabaseGeneration: UUID?
    /// The flat interaction's cached-luma target (the measured luma-deposit
    /// law): the deposit converts the 257 into a plain drawing at the
    /// COMMIT, so the asset stays on the layer during the gesture and the
    /// undo group opens only when the deposit actually happens.
    private var interactionLumaConversion = false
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
    /// Whether the mouse-down already opened the gesture's undo group (the
    /// procedural conversion case). The re-fetched converted target reports a
    /// drawing child, so the commit must consult THIS flag, not the target's.
    private var componentGroupingOpen = false
    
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
        guard let layer = resolveMagicBrushTargetLayer(in: variant) else { return }
        if var target = try? LayerNativeMaskEditor.editableDrawingComponent(for: layer, in: variant) {
            // THE MEASURED COMPOUND PARAMETRIC GATE: the selected component is
            // the deposit's target submask, so a procedural target asks the
            // alert provider first (selectedMaskForOperationClass ->
            // isParametric -> runRasterizeMaskAlert) and, on proceed, is
            // rasterized (maskByRasterizingMask: - the archive-side child
            // conversion) before the stroke begins; cancel aborts with no
            // interaction at all, and a nil provider rasterizes silently.
            if target.componentIsProcedural,
               !LocalAdjustmentsAlertUserProvider.runRasterizeMaskAlert().proceed { return }
            finishInteractionHistoryIfNeeded()
            // The undo group opens at the mouse-down ONLY when the mouse-down
            // itself mutates (the alert-gated procedural conversion below,
            // whose "Before" snapshot must predate it); a drawing or
            // cached-Luma child converts nothing here, so its group opens at
            // the COMMIT - the original records the deposit's undo when the
            // deposit happens, and an aborted gesture leaves no history item
            // at all.
            componentGroupingOpen = target.componentIsProcedural
            if componentGroupingOpen {
                COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Magic Brush")
            }
            // The snapshot predates the conversion, so undo reverts it with
            // the stroke.
            let snapshot = COVariantHistorySnapshot(variant: variant)
            if target.componentIsProcedural {
                guard (try? LayerNativeMaskEditor.rasterizeProceduralComponent(of: layer)) == true,
                      let rasterized = try? LayerNativeMaskEditor.editableDrawingComponent(
                          for: layer, in: variant) else {
                    COUndoRedoManager.shared.endGrouping(for: variant)
                    return
                }
                target = rasterized
            }
            componentTarget = target
            componentVariant = variant
            componentSnapshot = snapshot
            componentGeneration = DataCoreManager.shared.databaseGeneration
            beginMaskOverlayIfNeeded()
            isInteracting = true
            updateSelection(at: point, in: image)
            return
        }
        // THE MEASURED PARAMETRIC RASTERIZE-ALERT FLOW
        // (addMask:toLayer:erase:alertUserProvider:, AppCoreShared
        // 0x1cbc14..0x1cbc78): a deposit whose target mask is parametric
        // asks the provider first (runRasterizeMaskAlert ->
        // AlertResult.proceed) and, on proceed, rasterizes the target
        // (maskByRasterizingMask:) before the deposit continues - a nil
        // provider rasterizes silently. The port's parametric target is the
        // layer's procedural mask primitive; a compound whose selected
        // child is procedural stays refused (the component-level
        // rasterize is a separate flow).
        var rasterizeParametricTarget = false
        if layer.nativeProceduralParameters != nil {
            guard LocalAdjustmentsAlertUserProvider.runRasterizeMaskAlert().proceed else { return }
            rasterizeParametricTarget = true
        }
        // The measured flat-deposit target matrix (the port's asset model:
        // NativeMaskAsset only exists for covers, compounds and cached
        // lumas - a flat drawing or procedural loads as SAMPLES plus a
        // ZMASKUUID binding, never a runtime asset): the COVER is refused
        // BY THE ENGINE (IC_MaskCompositeBuild status 4 - "does not
        // currently support clone/heal layers inside of a composite
        // mask"; the oracle's cover-deposit golden), the compound that
        // failed the component resolution above stays refused, and the
        // cached-LUMA target IS deposited onto (the oracle's
        // luma-deposit golden): the engine's build ACCEPTS the type-257
        // operand in both orders and the rasterize flatten REPLACES the
        // 257 with a type-0 drawing. The deposit fires NO rasterize alert
        // for it: LocalAdjustmentMask's isParametric is measured
        // (initWithHandle:..., ImageProcessing 0x3d1c) as maskType in
        // {3, 4} - the gradient types only - so a 257 luma is not
        // parametric, and selectedMaskForOperationClass:10 resolves the
        // layer to its own mask (SELF) for the direct deposit.
        var convertingLumaTarget = false
        if let asset = layer.nativeMaskAsset {
            guard asset.kind == .luma else { return }
            convertingLumaTarget = true
        }
        finishInteractionHistoryIfNeeded()
        // The luma target's undo group opens at the COMMIT, not here: the
        // original records the deposit's undo when the deposit happens
        // (the build/flatten run at the commit), so an aborted gesture -
        // no selection, no mouse-up commit - leaves no history item at
        // all. Every other flat target keeps the port's gesture-long
        // grouping.
        if !convertingLumaTarget {
            COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Magic Brush")
        }
        if rasterizeParametricTarget {
            _ = try? LayerNativeMaskEditor.rasterizeProceduralMask(of: layer)
        }
        interactionLumaConversion = convertingLumaTarget
        interactionVariant = variant
        interactionLayer = layer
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
        
        // Finalize the mask and apply to the resolved interaction layer
        // (hasValidInteraction already pinned it as the variant's active,
        // native-free layer).
        if let activeLayer = interactionLayer {
            if interactionLumaConversion {
                // The measured flatten outcome, at the commit: the deposit
                // converts the cached luma into a plain drawing. The undo
                // group opens here - the "Before" snapshot still carries
                // the luma asset, so undo reverts the conversion together
                // with the stroke - then the asset is dropped (the layer
                // keeps its samples and its ZMASKUUID binding), the stroke
                // deposits onto the samples, and the persistence re-binds
                // the changed pixels as a DRAWING archive under the same
                // UUID (the 257 record and its LumaRange parameters are
                // destroyed exactly like the engine's IC_MaskRasterize
                // flatten).
                COUndoRedoManager.shared.beginGrouping(for: targetVariant, actionName: "Magic Brush")
                LayerNativeMaskEditor.convertingLumaMaskToDrawing(on: activeLayer)
            }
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
    
    /// The measured magic-brush layer resolution (AppCoreShared dump,
    /// -[MOVariant(LocalAdjustmentsLayer) switchToOrCreateAppropriateLayerForCursorTool:...]):
    /// findAppropriateLayer checks isAppropriateLayer (enabled +
    /// [CursorToolImageCoreUtil isCursorToolValid:forLayerType:] - the
    /// magic brush tool 0x1e, like the AI Select 0x30/0x31, is valid ONLY
    /// for the adjustment layer type), taking the ACTIVE layer first and
    /// then the FIRST appropriate local adjustment layer, and the
    /// resolution IS the redirect (setActiveLocalAdjustmentLayer). A
    /// variant with no appropriate layer gets a NEW layer named
    /// defaultLayerNameForCursorTool(0x1e) = MAGIC_BRUSH_MASK_LAYER_NAME,
    /// and the magic eraser variant resolves identically here (its own
    /// native tool id stays unprobed). The original's enabled flag has no
    /// port-side counterpart yet, so every layer qualifies.
    private func resolveMagicBrushTargetLayer(in variant: VariantBase) -> LayerBase? {
        if let active = variant.activeLayer, active.type == .adjustment {
            return active
        }
        if let index = variant.layers.firstIndex(where: { $0.type == .adjustment }) {
            variant.activeLayerIndex = index
            return variant.layers[index]
        }
        // The measured create leg names the layer with the uniquified
        // defaultLayerNameForCursorTool(0x1e) template: the original's
        // createAndAddNewLocalAdjustmentLayerOfType: always runs
        // uniqueLayerName:existingLayers:, so the first Magic Brush layer
        // is "Magic Brush Mask 1".
        let layerName = SubmaskNaming.uniqueLayerName(
            SubmaskNaming.magicBrushLayerTemplate,
            over: variant.layers.filter { $0.type == .adjustment }.map { $0.name })
        let layer = VariantMagicBrushLayer(uuid: UUID().uuidString,
                                           name: layerName,
                                           type: .adjustment,
                                           context: variant.managedObjectContext)
        variant.layers.append(layer)
        variant.activeLayerIndex = variant.layers.count - 1
        variant.isModified = true
        return layer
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
        interactionLumaConversion = false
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
        componentGroupingOpen = false
    }

    /// The compound commit - the measured component loop: the selection
    /// UNIONS onto the selected component's coverage (draw, mode 3) or
    /// subtracts from it (erase, mode 5), then the surgical child rewrite
    /// publishes the recomposed root through the atomic history/persistence
    /// transaction. A selection whose grid does not match the component's
    /// (an unavailable analysis) is a no-op, exactly like the native's
    /// degradation.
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
        // The measured compound deposit tail (AppCoreShared 0x1cc000..0x1cc044):
        // the flattened result - a type-0 drawing that inherited the child's
        // UUID and name - REPLACES the resolved child. For a cached-Luma child
        // the replace is a CONVERSION (the flatten destroys the 257 even when
        // the blend leaves the coverage unchanged - a stroke inside the luma's
        // saturated band still converts the child), so the no-change guard
        // does not apply to it.
        if !target.componentIsCachedLuma {
            guard pixels != target.raster.pixels else { return }
        }
        let raster = NativeMaskArchive.Raster(width: componentWidth, height: componentHeight,
                                              pixels: pixels)
        // The drawing and cached-Luma children deferred their undo group to
        // the commit (the mouse-down mutated nothing for them); the procedural
        // child's group has been open since its alert-gated conversion - the
        // re-fetched converted target reports a drawing child, so the open
        // flag, not the target's kind, decides.
        if !componentGroupingOpen {
            COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Magic Brush")
        }
        do {
            let archive = try target.componentIsCachedLuma
                ? target.archive.convertingComponentRaster(
                    raster, for: target.componentID, in: target.rootID)
                : target.archive.settingComponentRaster(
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

    private var hasValidInteraction: Bool {
        guard let variant = interactionVariant, let layer = interactionLayer else { return false }
        return variant.isAlive && AdjustmentToolController.shared.currentVariant === variant
            && variant.activeLayer === layer && variant.layers.contains(where: { $0 === layer })
            && (layer.nativeMaskAsset == nil || interactionLumaConversion)
            && variant.image === interactionImage
            && interactionDatabaseGeneration == DataCoreManager.shared.databaseGeneration
    }
}
