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
    private let previewOwner = UUID()
    private var requestID: UUID?
    private(set) var isFinished = false
    private(set) var isApplying = false

    init?(variant: VariantBase, layer: LayerBase) {
        precondition(Thread.isMainThread)
        // TODO(native component editing parity): Refine/Feather must not flatten
        // an immutable compound or cached Luma asset through its display cache.
        guard variant.isAlive, !variant.isReadOnly, variant.layers.contains(where: { $0 === layer }),
              layer.nativeMaskAsset == nil,
              layer.maskPreviewOwner == nil,
              let mask = layer.mask, layer.maskWidth > 0, layer.maskHeight > 0,
              mask.count <= 64 * 1024 * 1024, mask.allSatisfy(\.isFinite) else { return nil }
        let size = layer.maskWidth.multipliedReportingOverflow(by: layer.maskHeight)
        guard !size.overflow, size.partialValue == mask.count else { return nil }
        self.variant = variant
        self.layer = layer
        databaseGeneration = variant.hasLoadedPersistedLayers ? DataCoreManager.shared.databaseGeneration : nil
        originalMask = mask
        width = layer.maskWidth
        height = layer.maskHeight
        maskUUID = layer.maskUUID
    }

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
        guard layer.setMaskPreview(samples, width: width, height: height, owner: previewOwner) else {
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
        clearOwnedPreview()
        let previous = COVariantHistorySnapshot(variant: variant)
        var saved = false
        COUndoRedoManager.shared.performGrouped(for: variant,
                                               actionName: request.mode == .refine ? "Refine Mask" : "Feather Mask") {
            layer.setMask(samples, width: width, height: height)
            layer.objectWillChange.send()
            variant.isModified = true
            saved = MaskEditPersistence.commit(variant, restoring: previous,
                                               expectedDatabaseGeneration: databaseGeneration)
        }
        // A failed save restores the whole graph, possibly replacing this layer.
        // Never let onDisappear restore an old preview over either outcome.
        finish()
        return saved
    }

    func cancel() {
        precondition(Thread.isMainThread)
        guard !isFinished else { return }
        clearOwnedPreview()
        finish()
    }

    private var ownsSourceMask: Bool {
        guard let variant, let layer, layer.nativeMaskAsset == nil else { return false }
        return variant.layers.contains(where: { $0 === layer }) && layer.maskUUID == maskUUID
            && layer.maskWidth == width && layer.maskHeight == height && layer.mask == originalMask
            && (layer.maskPreviewOwner == nil || layer.maskPreviewOwner == previewOwner)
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
