import Foundation

/// CPU reconstruction of the raster operations exposed by
/// `LocalAdjustmentMask.maskByFeatheringWithRadius` and
/// `maskByRefiningWithAmount` in ImageProcessing.framework.
public enum COMaskRefinementEngine {
    public static func feather(
        mask: [Float],
        width: Int,
        height: Int,
        radius: Float
    ) -> [Float] {
        guard isValid(mask: mask, width: width, height: height), radius > 0 else {
            return mask
        }

        // CPU preview approximation, not yet native pixel parity. TODO(original
        // parity): reconstruct IC_MaskFeather (0x11d750c), CDrawBuf::Feather
        // (0x1258d40), including its small-radius branch, kernel and Gray8 rounding.
        // Three box passes keep this provisional path linear at full resolution.
        let boxRadius = max(1, Int((radius * 0.58).rounded()))
        var result = mask.map(clamp)
        for _ in 0..<3 {
            result = horizontalBoxBlur(result, width: width, height: height, radius: boxRadius)
            result = verticalBoxBlur(result, width: width, height: height, radius: boxRadius)
        }
        return result.map(clamp)
    }

    public static func refine(
        mask: [Float],
        width: Int,
        height: Int,
        amount: Float,
        luminanceGuide: [Float]? = nil
    ) -> [Float] {
        guard isValid(mask: mask, width: width, height: height), amount > 0 else {
            return mask
        }

        let guide = luminanceGuide.flatMap {
            $0.count == mask.count ? $0.map(clamp) : nil
        }
        let normalizedAmount = min(1, max(0, amount / 100))
        let iterations = max(1, Int(ceil(normalizedAmount * 6)))
        let blend = 0.18 + normalizedAmount * 0.52
        var result = mask.map(clamp)

        for _ in 0..<iterations {
            var next = result
            for y in 0..<height {
                for x in 0..<width {
                    let index = y * width + x
                    var weightedSum: Float = 0
                    var weightTotal: Float = 0
                    let centerGuide = guide?[index] ?? 0

                    for sampleY in max(0, y - 1)...min(height - 1, y + 1) {
                        for sampleX in max(0, x - 1)...min(width - 1, x + 1) {
                            let sampleIndex = sampleY * width + sampleX
                            let spatialWeight: Float = sampleIndex == index ? 2 : 1
                            let edgeWeight: Float
                            if let guide {
                                edgeWeight = exp(-abs(guide[sampleIndex] - centerGuide) * 14)
                            } else {
                                edgeWeight = 1
                            }
                            let weight = spatialWeight * edgeWeight
                            weightedSum += result[sampleIndex] * weight
                            weightTotal += weight
                        }
                    }

                    guard weightTotal > 0 else { continue }
                    let refined = weightedSum / weightTotal
                    next[index] = clamp(result[index] * (1 - blend) + refined * blend)
                }
            }
            result = next
        }

        // TODO(original parity): ImageProcessing's refine operation also receives
        // the RAW file reference and complete process settings. The luminance-guided
        // path above preserves image edges, but the proprietary semantic/RAW edge
        // classifier still needs to be reconstructed from ImageCore.
        return result
    }

    private static func horizontalBoxBlur(
        _ input: [Float],
        width: Int,
        height: Int,
        radius: Int
    ) -> [Float] {
        let divisor = Float(radius * 2 + 1)
        var output = [Float](repeating: 0, count: input.count)
        for y in 0..<height {
            let row = y * width
            var sum: Float = 0
            for x in -radius...radius where x >= 0 && x < width {
                sum += input[row + x]
            }
            for x in 0..<width {
                output[row + x] = sum / divisor
                let leaving = x - radius
                let entering = x + radius + 1
                if leaving >= 0 { sum -= input[row + leaving] }
                if entering < width { sum += input[row + entering] }
            }
        }
        return output
    }

    private static func verticalBoxBlur(
        _ input: [Float],
        width: Int,
        height: Int,
        radius: Int
    ) -> [Float] {
        let divisor = Float(radius * 2 + 1)
        var output = [Float](repeating: 0, count: input.count)
        for x in 0..<width {
            var sum: Float = 0
            for y in -radius...radius where y >= 0 && y < height {
                sum += input[y * width + x]
            }
            for y in 0..<height {
                output[y * width + x] = sum / divisor
                let leaving = y - radius
                let entering = y + radius + 1
                if leaving >= 0 { sum -= input[leaving * width + x] }
                if entering < height { sum += input[entering * width + x] }
            }
        }
        return output
    }

    private static func isValid(mask: [Float], width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width * height == mask.count
    }

    private static func clamp(_ value: Float) -> Float {
        min(1, max(0, value))
    }
}
