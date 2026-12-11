import Accelerate
import CoreImage
import Foundation

public struct HistogramKernels {
    private static let renderContext = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .cacheIntermediates: false
    ])
    
    public enum ChannelType {
        case luminance
        case red
        case green
        case blue
    }
    
    /// Generates a histogram for a single channel buffer (0.0 to 1.0)
    /// 
    /// - Parameters:
    ///   - buffer: The floating point pixel buffer
    ///   - count: Number of pixels
    ///   - binCount: Number of bins (usually 256)
    /// - Returns: Normalized histogram counts (0.0 to 1.0)
    public static func calculateHistogram(from buffer: UnsafePointer<Float>, count: Int, binCount: Int = 256) -> [Float] {
        guard binCount > 0 else { return [] }
        var histogram = [Float](repeating: 0, count: binCount)
        guard count > 0 else { return histogram }
        var histResult = histogram
        let bins = Float(binCount - 1)
        for i in 0..<count {
            let val = max(0.0, min(1.0, buffer[i]))
            let bin = Int(val * bins)
            histResult[bin] += 1
        }
        
        // Normalize histogram so the max value is 1.0 (standard for Capture One's display)
        var maxCount: Float = 0.0
        vDSP_maxv(histResult, 1, &maxCount, vDSP_Length(binCount))
        
        if maxCount > 0 {
            var divisor = maxCount
            vDSP_vsdiv(histResult, 1, &divisor, &histogram, 1, vDSP_Length(binCount))
        }
        
        return histogram
    }

    /// The input graph includes the crop and adjustments, before Viewer composition.
    public static func generatePOHistogram(fromImage image: CIImage) -> POHistogram {
        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite, extent.width.isFinite, extent.height.isFinite,
              extent.minX.isFinite, extent.minY.isFinite else { return .empty() }
        // Keep the sample buffer bounded even when the Viewer has a full-resolution graph.
        let scale = min(1, 512 / max(extent.width, extent.height))
        let width = max(1, Int((extent.width * scale).rounded()))
        let height = max(1, Int((extent.height * scale).rounded()))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let sample = image.transformed(by: .init(translationX: -extent.minX, y: -extent.minY))
            .clampedToExtent()
            .transformed(by: .init(scaleX: bounds.width / extent.width, y: bounds.height / extent.height))
            .cropped(to: bounds)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        renderContext.render(sample, toBitmap: &pixels, rowBytes: width * 4, bounds: bounds,
                             format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let bins = previewBins(rgba: pixels)
        guard let maximum = bins.max(), maximum > 0 else { return .empty() }
        func plane(_ index: Int) -> [Float] {
            bins[(index * 256)..<(index * 256 + 256)].map { Float($0) / Float(maximum) }
        }
        return POHistogram(luminance: plane(0), red: plane(1), green: plane(2), blue: plane(3))
    }

    /// ImageCore CreatePreviewHistogram (0x156a9dc). Keep the four UInt32 planes
    /// in native Y, R, G, B order until the final conversion to display heights.
    static func previewBins(rgba: [UInt8]) -> [UInt32] {
        var counts = [UInt32](repeating: 0, count: 1024)
        guard rgba.count.isMultiple(of: 4) else { return counts }
        var pixels = 0
        for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i + 3] != 0 {
            let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
            counts[(306 * r + 601 * g + 117 * b) >> 10] += 1
            counts[256 + r] += 1
            counts[512 + g] += 1
            counts[768 + b] += 1
            pixels += 1
        }
        guard pixels > 0, let peak = counts.max() else { return counts }

        // CHistogram::NonLinearRescaling (0x118e0ec). The truncations are
        // observable, including on bins whose raw count was zero.
        let offset = UInt32(max(1, Float(pixels - Int(peak)) / 64))
        let baseline = floorf(log2f(Float(offset)) * Float(pixels))
        for i in counts.indices {
            let value = log2f(Float(counts[i] + offset)) * Float(pixels)
            counts[i] = UInt32(max(0, value - baseline))
        }

        // CHistogram::Finalize (0x118e2c0). Smooth within each plane and
        // preserve the occupied interval, including isolated end points.
        var result = [UInt32](repeating: 0, count: 1024)
        for start in stride(from: 0, to: counts.count, by: 256) {
            let plane = counts[start..<(start + 256)]
            guard let first = plane.firstIndex(where: { $0 > 0 }),
                  let last = plane.lastIndex(where: { $0 > 0 }) else { continue }
            for i in first...last {
                let left = counts[max(start, i - 1)]
                let right = counts[min(start + 255, i + 1)]
                result[i] = left + 2 * counts[i] + right
            }
            result[first] = min(result[first], 6 * counts[first])
            result[last] = min(result[last], 6 * counts[last])
        }
        let lift = UInt32(max(1, Float(result.max() ?? 0) * 0.5 / 256))
        for i in result.indices where result[i] > 0 { result[i] += lift }
        return result
    }
}
