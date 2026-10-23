import Foundation
import ImageCore

/// Service for calculating luminosity-based masks (Luma Range).
/// Ported from UI-204/GAP-401 specifications.
// TODO(original Luma Range): this thumbnail-luminance compatibility path is NOT
// IC_MaskRangeLumaCompute. NativeLumaRangeMask.computedMask now implements the
// verified RGB16/FeatherFast/raw-guide Refine stages. Wire it with the frozen,
// developed full-resolution guide and preserve the source-mask composition and
// transactional publication. The box-blur blend below is still a legacy
// approximation, not native Radius/Sensitivity behavior. See LUMA_RANGE_NOTES.md.
public class COLuminosityMaskService {
    
    public struct LumaRangeSettings {
        public var rangeMin: Double
        public var rangeMax: Double
        public var falloffMin: Double
        public var falloffMax: Double
        public var radius: Double
        public var sensitivity: Double
        
        public init(rangeMin: Double = 0, rangeMax: Double = 255, falloffMin: Double = 0, falloffMax: Double = 255, radius: Double = 5, sensitivity: Double = 50) {
            self.rangeMin = rangeMin
            self.rangeMax = rangeMax
            self.falloffMin = falloffMin
            self.falloffMax = falloffMax
            self.radius = radius
            self.sensitivity = sensitivity
        }
    }
    
    /// Generates a grayscale mask from luminance data.
    /// Luminance data is expected to be in 0.0...1.0 range.
    /// Settings are in 0...255 range.
    public static func generateMask(
        fromLuminance luminance: [Float],
        size: CGSize? = nil,
        settings: LumaRangeSettings
    ) -> [Float] {
        let count = luminance.count
        var mask = [Float](repeating: 0.0, count: count)
        
        let fMin = Float(settings.falloffMin / 255.0)
        let rMin = Float(settings.rangeMin / 255.0)
        let rMax = Float(settings.rangeMax / 255.0)
        let fMax = Float(settings.falloffMax / 255.0)
        
        for i in 0..<count {
            let luma = luminance[i]
            
            if luma < fMin || luma > fMax {
                mask[i] = 0.0
            } else if luma >= rMin && luma <= rMax {
                mask[i] = 1.0
            } else if luma < rMin {
                // Fade in from fMin to rMin
                let denominator = rMin - fMin
                if denominator > 0 {
                    mask[i] = (luma - fMin) / denominator
                } else {
                    mask[i] = 1.0
                }
            } else if luma > rMax {
                // Fade out from rMax to fMax
                let denominator = fMax - rMax
                if denominator > 0 {
                    mask[i] = 1.0 - (luma - rMax) / denominator
                } else {
                    mask[i] = 1.0
                }
            }
        }
        
        // Apply a simple blur to soften transitions, blended by sensitivity.
        if settings.radius > 0 {
            let original = mask
            let radius = max(1, Int(settings.radius.rounded()))
            let blurred = boxBlur(mask: mask, size: size, radius: radius)

            let sensitivity = Float(max(0.0, min(100.0, settings.sensitivity))) / 100.0
            for i in 0..<count {
                let blended = blurred[i] * (1.0 - sensitivity) + original[i] * sensitivity
                mask[i] = min(1.0, max(0.0, blended))
            }
        }
        
        return mask
    }

    private static func boxBlur(mask: [Float], size: CGSize?, radius: Int) -> [Float] {
        guard radius > 0, !mask.isEmpty else { return mask }

        if let size {
            let width = Int(size.width.rounded())
            let height = Int(size.height.rounded())
            if width > 0, height > 0, width * height == mask.count {
                return boxBlur2D(mask: mask, width: width, height: height, radius: radius)
            }
        }

        if let dimension = inferredSquareDimension(for: mask.count) {
            return boxBlur2D(mask: mask, width: dimension, height: dimension, radius: radius)
        }

        return boxBlur1D(mask: mask, radius: radius)
    }

    private static func inferredSquareDimension(for count: Int) -> Int? {
        let root = Int(Double(count).squareRoot().rounded())
        return root * root == count ? root : nil
    }

    private static func boxBlur1D(mask: [Float], radius: Int) -> [Float] {
        let count = mask.count
        var output = [Float](repeating: 0, count: count)
        let kernelSize = Float(radius * 2 + 1)

        var sum: Float = 0
        for i in -radius...radius {
            let idx = max(0, min(count - 1, i))
            sum += mask[idx]
        }
        for i in 0..<count {
            output[i] = sum / kernelSize
            let removeIndex = max(0, min(count - 1, i - radius))
            let addIndex = max(0, min(count - 1, i + radius + 1))
            sum += mask[addIndex] - mask[removeIndex]
        }

        return output
    }

    private static func boxBlur2D(mask: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        let count = mask.count
        var temp = [Float](repeating: 0, count: count)
        var output = [Float](repeating: 0, count: count)
        let kernelSize = Float(radius * 2 + 1)

        // Horizontal pass
        for y in 0..<height {
            var sum: Float = 0
            let rowStart = y * width
            for x in -radius...radius {
                let clamped = max(0, min(width - 1, x))
                sum += mask[rowStart + clamped]
            }
            for x in 0..<width {
                temp[rowStart + x] = sum / kernelSize
                let removeIndex = max(0, min(width - 1, x - radius))
                let addIndex = max(0, min(width - 1, x + radius + 1))
                sum += mask[rowStart + addIndex] - mask[rowStart + removeIndex]
            }
        }

        // Vertical pass
        for x in 0..<width {
            var sum: Float = 0
            for y in -radius...radius {
                let clamped = max(0, min(height - 1, y))
                sum += temp[clamped * width + x]
            }
            for y in 0..<height {
                output[y * width + x] = sum / kernelSize
                let removeIndex = max(0, min(height - 1, y - radius))
                let addIndex = max(0, min(height - 1, y + radius + 1))
                sum += temp[addIndex * width + x] - temp[removeIndex * width + x]
            }
        }

        return output
    }
}
