import CoreImage

/// A display-only operation. No bitmap readback, so zoomed views can evaluate
/// just the visible source tiles of large documents.
public struct COExposureWarningRenderer {
    private static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let kernel = CIColorKernel(source: """
        kernel vec4 exposureWarnings(__sample source, __sample encoded, float upper, float lowerExclusive,
                                     __color highlight, __color shadow) {
            vec4 pixel = unpremultiply(encoded);
            float peak = max(pixel.r, max(pixel.g, pixel.b));
            if (peak >= upper) return vec4(highlight.rgb * source.a, source.a);
            if (lowerExclusive > 0.0 && peak < lowerExclusive) return vec4(shadow.rgb * source.a, source.a);
            return source;
        }
        """)

    private let upper: Float
    private let lowerExclusive: Float
    private let highlight: CIColor
    private let shadow: CIColor

    public init(highlightLevel: UInt8 = 250, shadowLevel: UInt8? = nil,
                highlightColor: CIColor = .red, shadowColor: CIColor = .blue) {
        // ImageCore CImgOpThreshold::SetParameters (0x14dcfcc) and Run
        // (0x14dd234). Compare the largest 16-bit component, with the
        // low seven bits set on the inclusive shadow threshold.
        // Use the nearest 16-bit code. Half-code boundaries tolerate
        // roundoff when the working space is linear and samples are encoded.
        upper = (Float(Int(highlightLevel) << 8) - 0.5) / 65535
        lowerExclusive = shadowLevel.map { (Float(Int($0) << 8) + 127.5) / 65535 } ?? 0
        highlight = highlightColor
        shadow = shadowColor
    }

    public func applying(to image: CIImage, background: CIImage? = nil) -> CIImage {
        let source = background ?? image
        guard !image.extent.isEmpty, let kernel = Self.kernel,
              let encoded = image.matchedFromWorkingSpace(to: Self.rgb) else { return source }
        return kernel.apply(extent: image.extent,
                            arguments: [source, encoded, upper, lowerExclusive, highlight, shadow]) ?? source
    }
}
