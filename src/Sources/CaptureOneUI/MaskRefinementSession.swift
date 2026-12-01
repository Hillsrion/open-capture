import AppCoreShared
import DataCore
import Foundation
import ImageCore

/// Main-thread ownership of a Refine/Feather preview. Workers receive only values,
/// never a live layer; dismissal invalidates both preview and Apply completions.
final class MaskRefinementSession {
    enum Mode { case refine, feather }

    struct Request {
        fileprivate let id = UUID()
        fileprivate let applying: Bool
        let mode: Mode
        let amount: Double
        let mask: [Float]
        let width: Int
        let height: Int
        let luminanceGuide: [Float]?
        let guideRGB16: [UInt16]?
        let guideSource: MaskRefineGuideRenderer.Source?

        /// The real dialog uses this throwing path: an unavailable guide cannot
        /// masquerade as a successful unchanged mask or invoke the legacy blur.
        func processChecked() throws -> [Float] {
            guard mode == .refine, guideSource != nil || guideRGB16 != nil else { return process() }
            guard let plan = NativeMaskRefinePlan(radius: Float(amount)) else {
                throw NativeDrawingMaskRefine.Failure.invalidRadius
            }
            if plan.radius == 0 { return mask }
            let guide = try guideRGB16 ?? guideSource!.load().rgb16
            let raster = NativeMaskArchive.Raster(width: width, height: height,
                pixels: mask.map { UInt8((min(1, max(0, $0)) * 255).rounded()) })
            let result = try NativeDrawingMaskRefine.refineDrawing(raster, guideRGB16: guide, radius: Float(amount))
            return result.pixels.map { Float($0) / 255 }
        }

        func process() -> [Float] {
            // Compatibility for nonthrowing callers/tests. Production guide
            // requests must use processChecked() and report errors before Apply.
            // An empty result is rejected by preview/Apply. Even a compatibility
            // caller must not save an unchanged mask after guide rendering fails.
            if mode == .refine, guideSource != nil { return (try? processChecked()) ?? [] }
            switch mode {
            case .feather:
                // Original dialog 0x100f152cc..0x100f15488 reads floatValue,
                // stores requestedFeatherAmount and widens to Double unchanged.
                // ImageCoreFeatherOperation.main 0x27c498 casts back to Float radius.
                return COMaskRefinementEngine.feather(mask: mask, width: width, height: height,
                                                     radius: Float(amount))
            case .refine:
                return COMaskRefinementEngine.refine(mask: mask, width: width, height: height,
                                                    amount: Float(amount), luminanceGuide: luminanceGuide,
                                                    guideRGB16: guideRGB16)
            }
        }
    }

    private weak var variant: VariantBase?
    private weak var layer: LayerBase?
    private let databaseGeneration: UUID?
    private let originalMask: [Float]
    private let width: Int
    private let height: Int
    private let maskUUID: String?
    /// The measured compound target (Main `presentDialog`, Refine
    /// 0x1012d02c0 / Feather 0x100f14c44): `selectedMaskForOperationClass:`
    /// (6/7, ImageProcessing 0x584c) resolves the SELECTED submask by index,
    /// so a compound session refines that component - never the flat composed
    /// coverage and never the immutable asset itself.
    private let componentTarget: LayerNativeMaskEditor.NativeComponentEditTarget?
    /// The selected mask was PARAMETRIC under the original's own test
    /// (`LocalAdjustmentMask isParametric`, ImageProcessing 0x3d1c: maskType
    /// in {3, 4} - the linear/radial gradient kinds only). Such a selection
    /// rasterizes SILENTLY for the session (presentDialog's
    /// `maskByRasterizingMask:`), and Apply first asks the rasterize alert
    /// (closeDialogIfPossible, Refine 0x1012d1380 / Feather 0x100f15a88): a
    /// decline cancels the temporal changes with no write at all.
    private let wasParametric: Bool
    private let previewOwner = UUID()
    private var requestID: UUID?
    private(set) var isFinished = false
    private(set) var isApplying = false

    init?(variant: VariantBase, layer: LayerBase) {
        precondition(Thread.isMainThread)
        // The measured acquisition (Main presentDialog): the offline image
        // refuses before the dialog opens; the layer must belong to a live,
        // writable variant; the viewer preview must be free. The original
        // additionally resolves `selectedMaskForOperationClass:` and can
        // fail to ACQUIRE the mask - the compound legs below carry that
        // refusal (a nil session).
        guard variant.isAlive, !variant.isReadOnly, variant.layers.contains(where: { $0 === layer }),
              layer.maskPreviewOwner == nil,
              layer.nativeMaskAsset?.coverMetadata == nil else { return nil }
        // The compound/immutable-asset leg: an asset-backed layer (compound
        // or cached Luma, never a Cover) refines its SELECTED component
        // through the archive's component API - the flat `layer.mask` here
        // is only the asset's derived coverage.
        if layer.nativeMaskAsset != nil {
            guard let target = (try? LayerNativeMaskEditor.editableDrawingComponent(
                for: layer, in: variant)) ?? nil else { return nil }
            componentTarget = target
            wasParametric = target.componentMaskType == 3 || target.componentMaskType == 4
            let pixels = target.raster.pixels
            guard pixels.count <= 64 * 1024 * 1024 else { return nil }
            originalMask = pixels.map { Float($0) / 255 }
            width = target.raster.width
            height = target.raster.height
            maskUUID = layer.maskUUID
        } else {
            // The flat leg, including the layer's own parametric primitive:
            // `selectedMaskForOperationClass:` returns the mask itself, and
            // a parametric mask rasterizes silently for the preview (the
            // coverage already rasterized on the layer is the same grid).
            componentTarget = nil
            wasParametric = [3, 4].contains(layer.nativeProceduralParameters?.kind.rawValue ?? 0)
            guard let mask = layer.mask, layer.maskWidth > 0, layer.maskHeight > 0,
                  mask.count <= 64 * 1024 * 1024, mask.allSatisfy(\.isFinite) else { return nil }
            let size = layer.maskWidth.multipliedReportingOverflow(by: layer.maskHeight)
            guard !size.overflow, size.partialValue == mask.count else { return nil }
            originalMask = mask
            width = layer.maskWidth
            height = layer.maskHeight
            maskUUID = layer.maskUUID
        }
        self.variant = variant
        self.layer = layer
        databaseGeneration = variant.hasLoadedPersistedLayers ? DataCoreManager.shared.databaseGeneration : nil
    }

    /// The grid the dialog's guide renderer and preview must use: the
    /// selected component's grid for a compound, the layer mask grid for a
    /// flat mask (they coincide for well-formed compounds - the composition
    /// requires same-grid operands).
    var inputGrid: (width: Int, height: Int) { (width, height) }

    func request(mode: Mode, amount: Double, applying: Bool,
                 luminanceGuide: [Float]?, guideRGB16: [UInt16]? = nil,
                 guideSource: MaskRefineGuideRenderer.Source? = nil) -> Request? {
        precondition(Thread.isMainThread)
        guard !isFinished, !isApplying else { return nil }
        let maximumAmount: Double = mode == .refine && (guideRGB16 != nil || guideSource != nil) ? 300 : 100
        guard hasValidTarget, amount.isFinite, (0...maximumAmount).contains(amount) else {
            cancel()
            return nil
        }
        if mode == .refine, let guideSource,
           let plan = NativeMaskRefinePlan(radius: Float(amount)), plan.radius > 0,
           (guideSource.destination != .automask20 || guideSource.width != width || guideSource.height != height
                || width > 16384 || height > 16384) {
            // Luma's output-23 guide is not an interchangeable Refine input.
            cancel()
            return nil
        }
        if mode == .refine, let guideRGB16,
           let plan = NativeMaskRefinePlan(radius: Float(amount)), plan.radius > 0,
           (guideRGB16.count != originalMask.count * 3 || width > 16384 || height > 16384) {
            // Known-invalid RGB/resource geometry must not become an unchanged
            // successful Apply when the bounded raster engine rejects it.
            // The native rounded-radius-zero branch does not read the guide.
            cancel()
            return nil
        }
        // Swift arrays are value snapshots (copy-on-write), held immutably by
        // the worker request even if the caller changes its mask/guide arrays.
        // guideSource holds only immutable URL/dimensions/settings, never live
        // variant/layer objects. RGB generation is shared by this dialog's requests.
        let request = Request(applying: applying, mode: mode, amount: amount, mask: originalMask,
                              width: width, height: height, luminanceGuide: luminanceGuide,
                              guideRGB16: guideRGB16, guideSource: guideSource)
        requestID = request.id
        isApplying = applying
        return request
    }

    func isCurrent(_ request: Request) -> Bool {
        !isFinished && requestID == request.id
    }

    /// Obsolete failures cannot clear a newer preview. Current failures leave
    /// the committed graph/file/history untouched and release preview ownership.
    @discardableResult
    func fail(_ request: Request) -> Bool {
        precondition(Thread.isMainThread)
        guard isCurrent(request) else { return false }
        cancel()
        return true
    }

    @discardableResult
    func showPreview(_ samples: [Float], for request: Request) -> Bool {
        precondition(Thread.isMainThread)
        guard isCurrent(request), !request.applying else { return false }
        guard hasValidTarget, valid(samples), let layer else {
            cancel()
            return false
        }
        // The compound preview shows the COMPOSED coverage with the refined
        // component substituted (the original's preview renders the layer's
        // whole mask while the temporal edit rewrites the component in
        // place); the canonical mask and asset stay untouched. A composition
        // failure must not show the component's coverage as the whole mask.
        var preview = samples
        if let target = componentTarget {
            guard let composed = try? target.composedCoverage(
                substituting: .init(width: width, height: height,
                                    pixels: samples.map { UInt8((min(1, max(0, $0)) * 255).rounded()) }),
                for: target.componentID) else {
                cancel()
                return false
            }
            preview = composed.map { Float($0) / 255 }
        }
        guard layer.setMaskPreview(preview, width: width, height: height, owner: previewOwner) else {
            cancel()
            return false
        }
        return true
    }

    /// nil means an obsolete completion, false means a cancelled/failed Apply.
    @discardableResult
    func apply(_ samples: [Float], for request: Request) -> Bool? {
        precondition(Thread.isMainThread)
        guard isCurrent(request), request.applying else { return nil }
        guard hasValidTarget, valid(samples), let variant, let layer else {
            cancel()
            return false
        }
        // THE MEASURED APPLY GATE (Main closeDialogIfPossible, Refine
        // 0x1012d1380 / Feather 0x100f15a88): when the selected mask was
        // parametric, Apply first asks the rasterize alert; a DECLINE runs
        // the cancel branch - no write, no history at all.
        if wasParametric, !LocalAdjustmentsAlertUserProvider.runRasterizeMaskAlert().proceed {
            cancel()
            return false
        }
        clearOwnedPreview()
        let previous = COVariantHistorySnapshot(variant: variant)
        var saved = false
        COUndoRedoManager.shared.performGrouped(for: variant,
                                               actionName: request.mode == .refine ? "Refine Mask" : "Feather Mask") {
            if let target = componentTarget {
                saved = applyToComponent(samples, variant: variant, layer: layer,
                                         target: target, restoring: previous)
            } else {
                layer.setMask(samples, width: width, height: height)
                // The measured flat-parametric write: `maskByUpdatingOrAddingComponent:`
                // replaces the mask's own record, so a constant or gradient
                // primitive becomes the refined drawing - the parametric
                // editing state must clear with it, or the next evaluation
                // would wipe the refine off the layer.
                if layer.nativeProceduralParameters != nil {
                    try? GradientMaskGeometry.hydrate(layer, parameters: nil)
                }
                layer.objectWillChange.send()
                variant.isModified = true
                saved = MaskEditPersistence.commit(variant, restoring: previous,
                                                   expectedDatabaseGeneration: databaseGeneration)
            }
        }
        // A failed save restores the whole graph, possibly replacing this layer.
        // Never let onDisappear restore an old preview over either outcome.
        finish()
        return saved
    }

    /// The measured compound Apply (Main `refreshMaskWithRefine` 0x1012d0e74 /
    /// `refreshMaskWithFeather` 0x100f15588): the refined handle re-enters the
    /// layer's mask through `maskByUpdatingOrAddingComponent:error:` - the
    /// SELECTED component's surgical rewrite (a drawing child takes the
    /// refined raster directly, a procedural child converts first, and a
    /// cached-Luma child converts through the flatten's replace) - and the
    /// recomposed root replaces the layer's asset. A decline at the rasterize
    /// alert never reaches here.
    private func applyToComponent(_ samples: [Float], variant: VariantBase, layer: LayerBase,
                                   target: LayerNativeMaskEditor.NativeComponentEditTarget,
                                   restoring previous: COVariantHistorySnapshot) -> Bool {
        guard let asset = layer.nativeMaskAsset, asset.data == target.assetData else { return false }
        let raster = NativeMaskArchive.Raster(width: width, height: height,
            pixels: samples.map { UInt8((min(1, max(0, $0)) * 255).rounded()) })
        do {
            var archive = target.archive
            if target.componentMaskType == 257 {
                archive = try archive.convertingComponentRaster(
                    raster, for: target.componentID, in: target.rootID)
            } else {
                if [1, 3, 4].contains(target.componentMaskType) {
                    archive = try archive.rasterizingComponent(target.componentID, in: target.rootID)
                }
                archive = try archive.settingComponentRaster(
                    raster, for: target.componentID, in: target.rootID)
            }
            let converted = try NativeMaskAsset(archive: archive, id: target.rootID)
            layer.setNativeMaskAsset(converted)
            layer.objectWillChange.send()
            variant.isModified = true
            return MaskEditPersistence.commit(variant, restoring: previous,
                                               expectedDatabaseGeneration: databaseGeneration)
        } catch {
            // The failed rewrite leaves the committed asset untouched.
            return false
        }
    }

    func cancel() {
        precondition(Thread.isMainThread)
        guard !isFinished else { return }
        clearOwnedPreview()
        finish()
    }

    private var ownsSourceMask: Bool {
        guard let variant, let layer else { return false }
        guard variant.layers.contains(where: { $0 === layer }) else { return false }
        guard layer.maskPreviewOwner == nil || layer.maskPreviewOwner == previewOwner else { return false }
        if let target = componentTarget {
            // The compound's staleness law: the layer must still carry the
            // exact asset the session resolved (the measured temporal edit
            // rolls back through the layer's own mask record).
            return layer.nativeMaskAsset?.data == target.assetData
                && layer.maskUUID == maskUUID
                && layer.maskWidth == width && layer.maskHeight == height
        }
        guard layer.nativeMaskAsset == nil else { return false }
        return layer.maskUUID == maskUUID
            && layer.maskWidth == width && layer.maskHeight == height && layer.mask == originalMask
    }

    private var hasValidTarget: Bool {
        guard let variant, variant.isAlive, !variant.isReadOnly, ownsSourceMask else { return false }
        return databaseGeneration == nil || databaseGeneration == DataCoreManager.shared.databaseGeneration
    }

    private func valid(_ samples: [Float]) -> Bool {
        samples.count == originalMask.count && samples.allSatisfy(\.isFinite)
    }

    private func clearOwnedPreview() {
        layer?.clearMaskPreview(owner: previewOwner)
    }

    private func finish() {
        isFinished = true
        isApplying = false
        requestID = nil
    }
}
