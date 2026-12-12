import AppCoreShared
import CoreImage
import DataCore
import ImageCore
import SwiftUI

struct RawFocusRequest: Equatable {
    let source: URL
    let imageID: ObjectIdentifier
    let document: UUID

    init?(_ image: ImageBase?) {
        guard let image, let url = image.maskingImageURL else { return nil }
        source = url
        imageID = ObjectIdentifier(image)
        document = DataCoreManager.shared.databaseGeneration
    }

    @MainActor
    func load(_ image: ImageBase) async -> FocusMaskSignal? {
        guard self == Self(image) else { return nil }
        let files = VariantWhiteBalance.cachedFiles(for: image)?.files
        let mask = files?.first { $0.kind == .focusMask }?.sourceURL
        let preview = files?.first { $0.kind == .proxy }?.sourceURL
        let signal = await FocusMaskStore.shared.signal(original: source, mask: mask, preview: preview)
        return !Task.isCancelled && self == Self(image) ? signal : nil
    }
}

/// Quick Look and the offline thumbnail both display the unedited, upright
/// original. Do not apply a variant crop to only one half of that pair.
struct BrowserFocusMask: View {
    let image: ImageBase
    let size: CGSize
    @ObservedObject private var settings = COFocusMaskSettings.shared
    @State private var rendered: (RawFocusRequest, CGImage)?
    nonisolated private static let context = CIContext(options: [.cacheIntermediates: false])

    private struct Key: Equatable {
        let request: RawFocusRequest?
        let size: CGSize
        let threshold, opacity: Double
        let color: Color
    }

    var body: some View {
        let key = Key(request: RawFocusRequest(image), size: size, threshold: settings.threshold,
                      opacity: settings.opacity / 100, color: settings.tint)
        Color.clear
            .overlay {
                if let (request, bitmap) = rendered, request == key.request {
                    Image(decorative: bitmap, scale: 1).resizable().aspectRatio(contentMode: .fit)
                }
            }
            .allowsHitTesting(false)
            .task(id: key) {
                guard let request = key.request, let data = await request.load(image) else {
                    if !Task.isCancelled { rendered = nil }
                    return
                }
                let signal = data.projected(settings: IC_ProcessSettings())
                let extent = CGRect(origin: .zero, size: size).integral
                guard let overlay = COFocusMaskRenderer.rawOverlay(signal: signal, extent: extent,
                    threshold: key.threshold, opacity: key.opacity, color: settings.color) else { return }
                let bitmap = await Self.render(overlay)
                guard !Task.isCancelled else { return }
                rendered = bitmap.map { (request, $0) }
            }
    }

    nonisolated private static func render(_ overlay: CIImage) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return context.createCGImage(overlay, from: overlay.extent)
    }
}
