import Foundation
import ImageCore

/// Independent native Gray8 Feather and RGB16-guided Refine adapter.
/// Legacy non-RGB callers retain provisional luminance processing; the dialog
/// uses MaskRefineGuideRenderer and the checked RGB request path instead.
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

        // Persisted drawing coverage is Gray8 in the measured native pack
        // (IC_MaskSave64 0x11d8868 -> saveDrawBuf 0x126cdf8 -> writeDrawBufList
        // 0x126df9c). BLOCKED(original parity): no Gray16 or Float mask-format
        // tokens exist in any 16.7 slice, and precision negotiation happens inside
        // the compiled mask-handle code; higher-precision formats are not
        // statically portable until a native document sample carries one.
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
        luminanceGuide: [Float]? = nil,
        guideRGB16: [UInt16]? = nil
    ) -> [Float] {
        guard isValid(mask: mask, width: width, height: height), mask.allSatisfy(\.isFinite),
              let plan = NativeMaskRefinePlan(radius: amount), plan.radius > 0 else {
            return mask
        }

        if let guideRGB16 {
            // Match Feather's persisted Gray8 quantization, not the legacy blur.
            let raster = NativeMaskArchive.Raster(width: width, height: height,
                                                  pixels: mask.map { UInt8((clamp($0) * 255).rounded()) })
            guard let result = try? NativeDrawingMaskRefine.refineDrawing(raster, guideRGB16: guideRGB16,
                                                                  radius: amount) else { return mask }
            return result.pixels.map { Float($0) / 255 }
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

        // Compatibility only: the dialog no longer calls this provisional blur.
        // Its checked request renders a frozen full-resolution RGB16 guide;
        // the original is RGB16 guided regression (13 moments, regularized 3x3
        // solve, two spatial box filters), NOT a semantic classifier. `amount` is
        // a pixel radius, not amount/100. NativeMaskRefinePlan proves its rounding
        // and geometry; the RGB adapter above also uses the native pixel radius.
        // IC_MaskRefine 0x11d6ae8 obtains the full-resolution RGB guide through
        // ProcessHighresImage(type 20), disabling the current and later layers.
        // TODO(original RAW parity): MaskRefineGuideRenderer implements the recovered
        // type-20 settings/layer/profile contract using Apple's decoder and the
        // reconstructed development chain. Native CFA, prepass and ICC bit parity
        // remain unverified; luminanceData cannot replace its three RGB channels.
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
