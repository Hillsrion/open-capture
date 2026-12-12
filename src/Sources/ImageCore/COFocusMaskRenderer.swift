import CoreImage

/// Composites a registered RAW signal or computes edge peaking for Live View.
public enum COFocusMaskRenderer {
    private static let focus = CIColorKernel(source: """
        kernel vec4 rawFocus(__sample signal, float cutoff, __color tint, float opacity) {
            float alpha = signal.a > cutoff ? opacity : 0.0;
            return vec4(tint.rgb * alpha, alpha);
        }
        """)

    /// CImgOpResampling::SetParameters 0x1464d6c and Run 0x1468e34.
    /// The four JPEG samples are interpolated before the strict comparison.
    package static func rawOverlay(signal: CIImage, extent: CGRect, threshold: Double,
                                   opacity: Double, color: CIColor) -> CIImage? {
        guard let focus, !extent.isEmpty, !extent.isInfinite, !signal.extent.isEmpty,
              !signal.extent.isInfinite, threshold.isFinite, opacity.isFinite else { return nil }
        let src = signal.extent
        let sx = extent.width / src.width, sy = extent.height / src.height
        let scaled = signal.clampedToExtent().transformed(by: CGAffineTransform(
            a: sx, b: 0, c: 0, d: sy, tx: extent.minX - src.minX * sx, ty: extent.minY - src.minY * sy
        )).cropped(to: extent)
        let level = Float(min(500, max(200, threshold)).rounded()) * 0.2 / 255
        let alpha = Float(Int(min(1, max(0, opacity)) * 255)) / 255
        return focus.apply(extent: extent, arguments: [scaled, level, color, alpha])
    }

    // Live View has no RAW file or high-frequency proxy.
    private static let kernel = CIColorKernel(source: """
        kernel vec4 focusMask(__sample edge, float threshold, vec4 tint, float opacity) {
            float response = max(edge.r, max(edge.g, edge.b));
            float alpha = smoothstep(threshold, threshold + 0.12, response) * opacity;
            return vec4(tint.rgb * alpha, alpha);
        }
        """)

    public static func overlay(
        for image: CIImage,
        threshold: Double,
        opacity: Double,
        color: CIColor
    ) -> CIImage? {
        guard !image.extent.isEmpty, let kernel else { return nil }
        let clampedThreshold = Float(max(0.01, min(0.95, threshold)))
        let clampedOpacity = Float(max(0, min(1, opacity)))
        guard clampedOpacity > 0 else {
            return CIImage(color: .clear).cropped(to: image.extent)
        }
        let edges = image
            .applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 3.0])
            .cropped(to: image.extent)
        return kernel.apply(
            extent: image.extent,
            arguments: [
                edges,
                clampedThreshold,
                CIVector(x: color.red, y: color.green, z: color.blue, w: 1),
                clampedOpacity
            ]
        )?.cropped(to: image.extent)
    }
}
