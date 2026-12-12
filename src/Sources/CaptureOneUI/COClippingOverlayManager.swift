import AppKit
import CoreImage
import ImageCore

/// Immutable display settings for a single draw. Applying them to the two
/// graphs independently keeps the split, pan and crop in source coordinates.
struct COClippingOverlayManager {
    struct Focus {
        let signal: CIImage
        let threshold: Double
        let opacity: Double
        let color: CIColor
    }

    var exposure: COExposureWarningRenderer?
    var focus: Focus?

    func graph(_ image: CIImage?, fallback: NSImage?) -> CIImage? {
        if let image { return image }
        guard exposure != nil || focus != nil,
              let bitmap = fallback?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return CIImage(cgImage: bitmap)
    }

    func apply(to source: CIImage) -> CIImage {
        var result = source
        if let focus, let overlay = COFocusMaskRenderer.rawOverlay(
            signal: focus.signal, extent: source.extent, threshold: focus.threshold, opacity: focus.opacity, color: focus.color
        ) {
            result = overlay.composited(over: source).cropped(to: source.extent)
        }
        // CImgOpApplyAlpha, 0x1312500. Exposure bits take priority over
        // the focus tint. Evaluate thresholds on the untinted pixels.
        if let exposure {
            result = exposure.applying(to: source, background: result)
        }
        return result
    }
}
