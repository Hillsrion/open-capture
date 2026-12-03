import Accelerate
import AppKit
import CoreImage
import Foundation

/// Reconstructed Histogram generation logic.
/// Based on `CHistogram` and `ICHistsogramRenderer` disassembly.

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
        var histogram = [Float](repeating: 0, count: binCount)
        
        // Accelerate vDSP_vhist: Counts the number of elements in a vector that fall into specified ranges.
        // We use vDSP_vhist with linear spacing.
        
        var histResult = [Float](repeating: 0, count: binCount)
        
        // vDSP_vhist requires the data to be in a specific format if not using the default.
        // For simplicity and correctness with Float buffers, we iterate (Accelerate is preferred but vhist is picky about bit-depth)
        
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
    
    /// Generates Capture One's four display channels from actual image pixels.
    public static func generatePOHistogram(fromImage image: Any) -> POHistogram {
        guard let source = ciImage(from: image), !source.extent.isEmpty else { return .empty() }
        let maximumDimension: CGFloat = 512
        let scale = min(1, maximumDimension / max(source.extent.width, source.extent.height))
        let width = max(1, Int((source.extent.width * scale).rounded()))
        let height = max(1, Int((source.extent.height * scale).rounded()))
        let normalized = source
            .transformed(by: CGAffineTransform(
                translationX: -source.extent.minX,
                y: -source.extent.minY
            ))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        var pixels = [Float](repeating: 0, count: width * height * 4)
        renderContext.render(
            normalized,
            toBitmap: &pixels,
            rowBytes: width * 4 * MemoryLayout<Float>.size,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBAf,
            colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        )
        return histogram(fromRGBA: pixels, binCount: 256)
    }

    static func histogram(fromRGBA pixels: [Float], binCount: Int) -> POHistogram {
        guard binCount > 1, pixels.count.isMultiple(of: 4), !pixels.isEmpty else {
            return .empty(binCount: max(0, binCount))
        }
        var luma = [Float](repeating: 0, count: binCount)
        var red = [Float](repeating: 0, count: binCount)
        var green = [Float](repeating: 0, count: binCount)
        var blue = [Float](repeating: 0, count: binCount)
        let lastBin = Float(binCount - 1)

        for offset in stride(from: 0, to: pixels.count, by: 4) where pixels[offset + 3] > 0.001 {
            let r = clamp01(pixels[offset])
            let g = clamp01(pixels[offset + 1])
            let b = clamp01(pixels[offset + 2])
            red[Int((r * lastBin).rounded())] += 1
            green[Int((g * lastBin).rounded())] += 1
            blue[Int((b * lastBin).rounded())] += 1
            let luminance = clamp01(0.2126 * r + 0.7152 * g + 0.0722 * b)
            luma[Int((luminance * lastBin).rounded())] += 1
        }

        return POHistogram(
            luminance: nonLinearNormalize(luma),
            red: nonLinearNormalize(red),
            green: nonLinearNormalize(green),
            blue: nonLinearNormalize(blue)
        )
    }

    private static func ciImage(from value: Any) -> CIImage? {
        if let image = value as? CIImage { return image }
        if let image = value as? NSImage,
           let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return CIImage(cgImage: cgImage)
        }
        if let provider = value as? ICImageMetadataProvider,
           let url = provider.maskingImageURL {
            // Measured BLOCKED(original parity): the native histogram rides the
            // compiled ICP_AddHistogramJob (0x11cde30) over the developed preview
            // buffer; the port's decoded-source path stays the approximation until
            // the viewer publishes its final CIImage without forcing a second render.
            return CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        }
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional, let wrapped = mirror.children.first?.value {
            return ciImage(from: wrapped)
        }
        return nil
    }

    private static func nonLinearNormalize(_ counts: [Float]) -> [Float] {
        guard let maximum = counts.max(), maximum > 0 else { return counts }
        let denominator = log1p(maximum)
        return counts.map { log1p($0) / denominator }
    }

    private static func clamp01(_ value: Float) -> Float {
        max(0, min(1, value))
    }
}
