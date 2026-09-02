import CoreImage

/// Produces Capture One-style focus peaking from high-frequency luminance edges.
public enum COFocusMaskRenderer {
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
