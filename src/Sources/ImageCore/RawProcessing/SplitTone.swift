import CoreImage
import Foundation
import Metal

extension IC_BlackAndWhiteSettings {
    package var hasSplitTone: Bool {
        enabled && splitToneShadowSaturation.isFinite && splitToneHighlightSaturation.isFinite
            && max(splitToneShadowSaturation, splitToneHighlightSaturation) >= 0.0001
    }
}

/// Half-float intermediates round both the input index and the Adobe RGB
/// table entries. Share a full-precision context only for affected frames.
package enum SplitToneRendering {
    package static let context: CIContext = {
        let options: [CIContextOption: Any] = [
            .workingFormat: CIFormat.RGBAf,
            .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .cacheIntermediates: false
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()
}

/// ImageCore 16.7, CImgOpBlackWhiteV8_splittone. Input to the curve is
/// linear monochrome after the sensitivity stage. Output is Adobe RGB (1998).
struct SplitTone: Equatable {
    private let lower: Int
    private let upper: Int
    private let dark: SIMD3<Int32>
    private let light: SIMD3<Int32>
    private let below: SIMD3<Int32>
    private let above: SIMD3<Int32>

    init?(_ settings: IC_BlackAndWhiteSettings) {
        let shadow = settings.splitToneShadowSaturation
        let highlight = settings.splitToneHighlightSaturation
        guard settings.hasSplitTone else { return nil }

        // GetSplittoneParam at 0x136e968. The shadow pivot is 10% of
        // linear white. Its position follows the luminance of the tint.
        let low = Self.tint(settings.splitToneShadowHue, shadow) * 0.1
        let high = Self.tint(settings.splitToneHighlightHue, highlight)
        lower = Int((low.x * 0.3328 + low.y * 0.6121 + low.z * 0.0551) * 65535)
        upper = Int(max(high.x, high.y, high.z) * 65535)
        let scale: Float = 65535 * 8192
        let middle = scale / Float(upper - lower)
        dark = SIMD3<Int32>(low * middle)
        light = SIMD3<Int32>(high * middle)
        below = SIMD3<Int32>(low * (scale / Float(lower)))
        above = SIMD3<Int32>(high * (scale / Float(upper)))
    }

    private static func tint(_ degrees: Float, _ saturation: Float) -> SIMD3<Float> {
        let hue = degrees.isFinite ? degrees.truncatingRemainder(dividingBy: 360) * (1 / 360) : 0
        let amount = min(max(saturation, 0), 100) * 0.01
        func channel(_ offset: Float) -> Float {
            let turn = hue + offset
            let wave = abs((turn - floor(turn)) * 6 - 3) - 1
            return powf((1 - amount) + amount * min(max(wave, 0), 1), 2.2)
        }
        return SIMD3(channel(1), channel(2 / 3), channel(1 / 3))
    }

    // ComputeTables at 0x13701dc truncates the double-precision result.
    private static let gamma: [UInt16] = (0...65535).map {
        UInt16(pow(Double($0) * (1 / 65535), 1 / 2.2) * 65535)
    }

    func rgb(_ level: UInt16) -> SIMD3<UInt16> {
        let y = Int(level)
        let weighted: SIMD3<Int32>
        if y < lower {
            weighted = below &* Int32(y)
        } else if y > upper {
            weighted = above &* Int32(y)
        } else {
            weighted = light &* Int32(y - lower) &+ dark &* Int32(upper - y)
        }
        let table = Self.gamma
        return SIMD3(table[Int(weighted.x >> 13)], table[Int(weighted.y >> 13)], table[Int(weighted.z >> 13)])
    }

    func lookupImage() -> CIImage {
        var pixels = [SIMD4<UInt16>](repeating: .zero, count: 65536)
        for level in pixels.indices {
            pixels[level] = SIMD4(rgb(UInt16(level)), .max)
        }
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        return CIImage(bitmapData: data, bytesPerRow: 256 * 8, size: CGSize(width: 256, height: 256),
                       format: .RGBA16, colorSpace: CGColorSpace(name: CGColorSpace.adobeRGB1998))
    }
}
