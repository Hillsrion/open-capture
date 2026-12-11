import CoreImage
import Foundation

public struct ExportSharpening: Equatable {
    public enum Mode: Int, CaseIterable {
        case screen = 0
        case print = 1
        case none = 2
        case disableAll = 4
    }

    public enum DistanceUnit: Int, CaseIterable {
        case inches = 1
        case centimeters = 2
        case percentOfDiagonal = 3
    }

    public var mode: Mode = .none
    public var amount: Double = 80
    public var radius: Double = 0.6
    public var threshold: Double = 0
    public var viewingDistance: Double = 100
    public var distanceUnit: DistanceUnit = .percentOfDiagonal

    public init() {}

    func viewingDistanceInPixels(outputSize: CGSize, resolution: Double) -> Double {
        switch distanceUnit {
        case .inches: return viewingDistance * resolution
        case .centimeters: return viewingDistance * resolution / 2.54
        case .percentOfDiagonal: return viewingDistance * hypot(outputSize.width, outputSize.height) / 100
        }
    }

    func blurSigma(outputSize: CGSize, resolution: Double) -> Double {
        let controlRadius: Double
        switch mode {
        case .screen: controlRadius = min(radius, 2.5)
        case .print: controlRadius = min(viewingDistanceInPixels(outputSize: outputSize, resolution: resolution) / 2_500, 15)
        case .none, .disableAll: return 0
        }
        if controlRadius >= 0.5 { return controlRadius * 0.7 + 0.3 }
        return sqrt(max(controlRadius - 0.09, 0)) * 0.97
    }
}

enum ExportSharpeningRenderer {
    static func apply(
        _ settings: ExportSharpening, to image: CIImage, resolution: Double, resamplingScale: Double = 1
    ) -> CIImage {
        var sigma = settings.blurSigma(outputSize: image.extent.size, resolution: resolution)
        guard settings.amount.isFinite, settings.amount > 0, sigma.isFinite, sigma > 0.01 else { return image }
        guard let luminance, let gaussian, let sharpened else { return image }
        let extent = image.extent
        guard let luma = luminance.apply(extent: extent, arguments: [image]) else { return image }

        var haloGain = 1.0
        if settings.mode == .screen {
            // Screen sharpening shares its halo control with the original resampling path.
            // Match the measured gain and effective spread as a function of the reduction.
            let reduction = min(max((1 - resamplingScale) * 2, 0), 1)
            let strongReduction = min(max((0.5 - resamplingScale) * 5, 0), 1)
            sigma *= 1 + 0.9 * strongReduction
            haloGain = 0.18 + 0.37 * reduction * reduction - 0.18 * strongReduction
        }

        // The original integrates its Gaussian over each pixel, then normalizes the truncated weights.
        let support = min(settings.mode == .print ? 16 : 6, max(1, Int(sigma * 5 + 2.5) / 2))
        let denominator = sqrt(2) * sigma
        let weights = (0...support).map { offset in
            let x = Double(offset)
            return (erf((x + 0.5) / denominator) - erf((x - 0.5) / denominator)) / 2
        }
        let sum = weights[0] + 2 * weights.dropFirst().reduce(0, +)
        let tails = weights.dropFirst().map { $0 / sum } + Array(repeating: 0.0, count: 16 - support)
        let vectors = stride(from: 0, to: tails.count, by: 4).map { index in
            CIVector(x: tails[index], y: tails[index + 1], z: tails[index + 2], w: tails[index + 3])
        }
        let center = weights[0] / sum
        let threshold = settings.threshold.isFinite ? max(0, settings.threshold) / 255 : 0
        let amount = min(settings.amount, 1_000) / 100 * haloGain

        guard let horizontal = blur(luma, kernel: gaussian, extent: extent, support: support,
                                    center: center, vectors: vectors, direction: CGVector(dx: 1, dy: 0)),
              let blurred = blur(horizontal, kernel: gaussian, extent: extent, support: support,
                                 center: center, vectors: vectors, direction: CGVector(dx: 0, dy: 1)) else { return image }
        return sharpened.apply(extent: extent, arguments: [image, luma, blurred, amount, threshold]) ?? image
    }

    private static func blur(
        _ image: CIImage, kernel: CIKernel, extent: CGRect, support: Int,
        center: Double, vectors: [CIVector], direction: CGVector
    ) -> CIImage? {
        kernel.apply(extent: extent, roiCallback: { _, rect in
            rect.insetBy(dx: -direction.dx * CGFloat(support), dy: -direction.dy * CGFloat(support))
        }, arguments: [
            image.clamped(to: extent), CIVector(x: direction.dx, y: direction.dy), Float(support), center,
            vectors[0], vectors[1], vectors[2], vectors[3]
        ])
    }

    private static let luminance = CIColorKernel(source: """
        kernel vec4 outputLuma(__sample pixel) {
            vec3 rgb = unpremultiply(pixel).rgb;
            float luma = sqrt(dot(rgb * rgb, vec3(0.299, 0.587, 0.114)));
            return vec4(luma, luma, luma, 1.0);
        }
        """)

    private static let gaussian: CIKernel? = {
        var source = """
            kernel vec4 outputGaussian(sampler luma, vec2 direction, float radius, float center,
                                       vec4 w0, vec4 w1, vec4 w2, vec4 w3) {
                vec2 point = destCoord();
                float result = center * sample(luma, samplerTransform(luma, point)).r;
            """
        for offset in 1...16 {
            let component = ["x", "y", "z", "w"][(offset - 1) % 4]
            source += """
                if (radius >= \(offset).0) {
                    vec2 offset = \(offset).0 * direction;
                    result += w\((offset - 1) / 4).\(component) *
                        (sample(luma, samplerTransform(luma, point - offset)).r +
                         sample(luma, samplerTransform(luma, point + offset)).r);
                }
                """
        }
        source += "return vec4(result, result, result, 1.0); }"
        return CIKernel(source: source)
    }()

    private static let sharpened = CIColorKernel(source: """
        kernel vec4 applyOutputDetail(__sample pixel, __sample luma, __sample blur,
                                      float amount, float threshold) {
            float detail = luma.r - blur.r;
            float magnitude = abs(detail);
            float gate = threshold > 0.0 ? smoothstep(threshold * 0.5, threshold * 1.5, magnitude) : 1.0;
            float gain = max(0.0, luma.r + amount * detail * gate) / max(luma.r, 0.000001);
            return vec4(pixel.rgb * gain, pixel.a);
        }
        """)
}
