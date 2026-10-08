import Foundation
import ImageCore

/// Independent native Gray8 Feather adapter. Refine's copy branch is native;
/// positive-radius Refine remains provisional until RGB filtering/guide creation
/// connects NativeMaskRefineCoefficients to this application operation.
public enum COMaskRefinementEngine {
    public static func feather(
        mask: [Float],
        width: Int,
        height: Int,
        radius: Float
    ) -> [Float] {
        guard isValid(mask: mask, width: width, height: height), radius.isFinite, radius > 0,
              mask.allSatisfy(\.isFinite) else {
            return mask
        }

        // Persisted drawing coverage is Gray8. TODO(original parity): retain native
        // Gray16/Float precision if those mask formats are added to the document model.
        let raster = NativeMaskArchive.Raster(width: width, height: height,
                                              pixels: mask.map { UInt8((clamp($0) * 255).rounded()) })
        guard let result = try? NativeDrawingMaskFeather.feather(raster, radius: radius) else { return mask }
        return result.pixels.map { Float($0) / 255 }
    }

    public static func refine(
        mask: [Float],
        width: Int,
        height: Int,
        amount: Float,
        luminanceGuide: [Float]? = nil
    ) -> [Float] {
        guard isValid(mask: mask, width: width, height: height), mask.allSatisfy(\.isFinite),
              let plan = NativeMaskRefinePlan(radius: amount), plan.radius > 0 else {
            return mask
        }

        if let luminanceGuide,
           luminanceGuide.count != mask.count || !luminanceGuide.allSatisfy(\.isFinite) { return mask }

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

        // TODO(original parity): replace this provisional bilateral-like blur;
        // the original is RGB16 guided regression (13 moments, regularized 3x3
        // solve, two spatial box filters), NOT a semantic classifier. `amount` is
        // a pixel radius, not amount/100. NativeMaskRefinePlan proves its rounding
        // and geometry; only its copy branch is used faithfully here for now.
        // IC_MaskRefine 0x11d6ae8 obtains the full-resolution RGB guide through
        // ProcessHighresImage(type 20), disabling the current and later layers.
        // luminanceData cannot stand in for those three RGB channels/settings.
        return result
    }

    private static func isValid(mask: [Float], width: Int, height: Int) -> Bool {
        let size = width.multipliedReportingOverflow(by: height)
        return width > 0 && height > 0 && !size.overflow && size.partialValue == mask.count
    }

    private static func clamp(_ value: Float) -> Float {
        min(1, max(0, value))
    }
}
