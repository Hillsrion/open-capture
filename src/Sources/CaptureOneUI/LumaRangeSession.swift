import AppCoreShared
import DataCore
import Foundation
import ImageCore

/// Frozen native graph/guide ownership. Workers receive values, never live model
/// objects; preview remains transient and Apply publishes one immutable version.
final class LumaRangeSession {
    typealias Operation = NativeLumaRangeMask.Attachment

    struct Processed {
        fileprivate let requestID: UUID
        let asset: NativeMaskAsset
    }

    struct Request {
        fileprivate let id = UUID()
        fileprivate let applying: Bool
        let parameters: NativeLumaRangeParameters
        private let source: NativeMaskArchive
        private let operation: Operation
        private let guideSource: MaskRefineGuideRenderer.Source?
        private let guideRGB16: [UInt16]?
        private let width: Int
        private let height: Int

        fileprivate init(applying: Bool, parameters: NativeLumaRangeParameters, source: NativeMaskArchive,
                         operation: Operation, guideSource: MaskRefineGuideRenderer.Source?,
                         guideRGB16: [UInt16]?, width: Int, height: Int) {
            self.applying = applying; self.parameters = parameters; self.source = source
            self.operation = operation; self.guideSource = guideSource; self.guideRGB16 = guideRGB16
            self.width = width; self.height = height
        }

        func process() throws -> Processed {
            let guide: [UInt16]
            if let guideRGB16 { guide = guideRGB16 }
            else if let guideSource { guide = try guideSource.load().rgb16 }
            else { throw LumaRangeSession.failure("Luma Range requires a full-resolution developed RGB16 guide.") }
            let raster = try NativeLumaRangeMask.computedMask(guideRGB16: guide, width: width, height: height, parameters: parameters)
            let incoming = NativeMaskArchive.CachedLumaMask(id: UUID(), raster: raster, parameters: parameters)
            // The measured apply names the incoming Luma mask before the add
            // (AppCoreShared 0x3d2724..0x3d274c: uniqueSubmaskName:targetMask:
            // over the SUBMASK_LUMA template, computed over the frozen source;
            // the edit/replace path never renames).
            var submaskName: String?
            if case .add = operation {
                if let graph = try source.compositeMask(for: source.masks[0].id) {
                    submaskName = SubmaskNaming.uniqueSubmaskName(SubmaskNaming.lumaSubmaskTemplate,
                                                                 over: graph.components)
                } else {
                    submaskName = SubmaskNaming.uniqueName(SubmaskNaming.lumaSubmaskTemplate, over: [])
                }
            }
            return Processed(requestID: id, asset: try NativeLumaRangeMask.attaching(
                incoming, to: source, operation: operation, newSubmaskName: submaskName))
        }
    }

    let initialParameters: NativeLumaRangeParameters?
    private weak var variant: VariantBase?
    private weak var layer: LayerBase?
    private weak var image: ImageBase?
    private let imagePath: String?
    private let databaseGeneration: UUID
    private let snapshot: COVariantHistorySnapshot
    private let source: NativeMaskArchive
    private let operation: Operation
    private let guideSource: MaskRefineGuideRenderer.Source?
    private let guideRGB16: [UInt16]?
    private let width: Int
    private let height: Int
    private let previewOwner = UUID()
    private var requestID: UUID?
    private(set) var isFinished = false
    private(set) var isApplying = false

    init(variant: VariantBase, layer: LayerBase, operation: Operation,
         guideSource: MaskRefineGuideRenderer.Source? = nil, guideRGB16: [UInt16]? = nil) throws {
        precondition(Thread.isMainThread)
        guard variant.activeLayer === layer else { throw Self.failure("The source layer is not active.") }
        databaseGeneration = DataCoreManager.shared.databaseGeneration
        source = try LayerNativeMaskEditor.source(for: layer, in: variant, expectedDatabaseGeneration: databaseGeneration)
        let initialSamples: [Float]
        if layer.maskWidth > 0, layer.maskHeight > 0, let mask = layer.mask {
            width = layer.maskWidth; height = layer.maskHeight; initialSamples = mask
        } else {
            let blank = try source.raster(for: source.masks[0].id)
            width = blank.width; height = blank.height
            initialSamples = layer.mask ?? blank.pixels.map { Float($0) / 255 }
        }
        guard width <= 16384, height <= 16384,
              (guideSource == nil) != (guideRGB16 == nil) else { throw Self.failure("Luma Range requires one source-grid guide.") }
        if let guideSource {
            guard guideSource.destination == .computedLuma23, guideSource.width == width, guideSource.height == height else {
                throw Self.failure("Luma Range requires its distinct full-resolution output-23 guide.")
            }
        }
        if let guideRGB16, guideRGB16.count != width * height * 3 { throw Self.failure("The RGB16 guide has the wrong dimensions.") }
        switch operation {
        case let .add(mode):
            guard mode == .add || mode == .intersect || mode == .subtract else { throw Self.failure("Unsupported Luma attachment mode.") }
            initialParameters = nil
        case let .edit(component):
            guard let graph = try source.compositeMask(for: source.masks[0].id),
                  let child = graph.components.first(where: { $0.id == component }),
                  let luma = try child.archive.cachedLumaMask(for: component) else {
                // Native Main's edit presenter requires activeSubmask; the IP
                // replacement wrapper is a no-op on a standalone root. Do not
                // invent a compound or claim standalone editing is supported.
                throw Self.failure("Select an existing Luma component in a compound mask.")
            }
            initialParameters = luma.parameters
        }
        self.variant = variant; self.layer = layer; self.image = variant.image; imagePath = variant.image?.path
        self.operation = operation; self.guideSource = guideSource; self.guideRGB16 = guideRGB16
        snapshot = COVariantHistorySnapshot(variant: variant)
        // Reserve ownership before the first worker returns. Showing the same
        // committed samples is visually neutral and blocks competing producers.
        guard layer.setMaskPreview(initialSamples, width: width, height: height, owner: previewOwner) else {
            throw Self.failure("Another mask operation owns the source preview.")
        }
    }

    func request(parameters: NativeLumaRangeParameters, applying: Bool) -> Request? {
        precondition(Thread.isMainThread)
        guard !isFinished, !isApplying else { return nil }
        guard hasValidTarget, (0...300).contains(parameters.radius), (0...100).contains(parameters.sensitivity) else {
            cancel(); return nil
        }
        let request = Request(applying: applying, parameters: parameters, source: source, operation: operation,
                              guideSource: guideSource, guideRGB16: guideRGB16, width: width, height: height)
        requestID = request.id; isApplying = applying
        return request
    }

    func isCurrent(_ request: Request) -> Bool { !isFinished && requestID == request.id }

    @discardableResult
    func showPreview(_ result: Processed, for request: Request) -> Bool {
        precondition(Thread.isMainThread)
        guard isCurrent(request), !request.applying, result.requestID == request.id else { return false }
        guard hasValidTarget, let layer else { cancel(); return false }
        return layer.setMaskPreview(result.asset.raster.pixels.map { Float($0) / 255 },
                                    width: width, height: height, owner: previewOwner)
    }

    /// Obsolete work cannot save, clear another preview, or overwrite an Undo.
    func apply(_ result: Processed, for request: Request) throws -> Bool? {
        precondition(Thread.isMainThread)
        guard isCurrent(request), request.applying, result.requestID == request.id else { return nil }
        guard hasValidTarget, let variant, let layer else { cancel(); return false }
        layer.clearMaskPreview(owner: previewOwner)
        defer { finish() }
        return try LayerNativeMaskEditor.publish(result.asset, replacing: source, to: layer, in: variant,
                                                 expectedDatabaseGeneration: databaseGeneration)
    }

    func fail(_ request: Request) -> Bool {
        precondition(Thread.isMainThread)
        guard isCurrent(request) else { return false }
        cancel(); return true
    }

    func cancel() {
        precondition(Thread.isMainThread)
        guard !isFinished else { return }
        layer?.clearMaskPreview(owner: previewOwner)
        finish()
    }

    private var hasValidTarget: Bool {
        guard let variant, let layer, variant.isAlive, !variant.isReadOnly,
              variant.activeLayer === layer, variant.layers.contains(where: { $0 === layer }),
              variant.image === image, variant.image?.path == imagePath,
              DataCoreManager.shared.databaseGeneration == databaseGeneration,
              layer.maskPreviewOwner == nil || layer.maskPreviewOwner == previewOwner else { return false }
        return snapshot.isEquivalent(to: COVariantHistorySnapshot(variant: variant))
    }

    private func finish() { isFinished = true; isApplying = false; requestID = nil }
    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeLumaRangeSession", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
