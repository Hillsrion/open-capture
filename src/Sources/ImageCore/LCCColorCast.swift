import Foundation

/// Color calibration over unrotated, active RGGB samples. Chroma/RBTable
/// stores interleaved unsigned Q15 gains, independent of global white balance.
package struct LCCColorCast: Equatable, Sendable {
    package let width: Int
    package let height: Int
    package let means: SIMD3<UInt16>
    package let gains: [UInt16]

    var columns: Int { width / 128 + 1 }
    var rows: Int { height / 128 + 1 }
    var originX: Int { Self.origin(width) }
    var originY: Int { Self.origin(height) }

    // ImageCore 0x121b04c..0x121b128 centers the coarse grid and snaps
    // both offsets to a Bayer cell. Native Hdr adds the active RAW margins.
    private static func origin(_ size: Int) -> Int { ((size % 128 + 2) / 4) * 2 }

    init?(width: Int, height: Int, means: SIMD3<UInt16>, gains: [UInt16]) {
        guard Self.valid(width, height), means.min() > 0,
              gains.count == 2 * (width / 128 + 1) * (height / 128 + 1) else { return nil }
        self.width = width
        self.height = height
        self.means = means
        self.gains = gains
    }

    private static func valid(_ w: Int, _ h: Int) -> Bool {
        (8...65536).contains(w) && (8...65536).contains(h) && w.isMultiple(of: 2) && h.isMultiple(of: 2)
    }

    package enum Failure: LocalizedError {
        case unsupported, invalidSignal, invalidProfile
        package var errorDescription: String? {
            switch self {
            case .unsupported: return "Select a supported RAW reference with the original file available."
            case .invalidSignal: return "The reference has insufficient signal. Use an evenly lit frame."
            case .invalidProfile: return "The LCC profile is incomplete or incompatible with this image."
            }
        }
    }

    package static func analyze(at url: URL) throws -> Self {
        let input = try OriginalImageInput(at: url)
        guard let raw = input.eosRBayerMosaic() else { throw Failure.unsupported }
        let size = CaptureOneCameraProfile.eosRSize
        return try analyze(raw.pixels, width: Int(size.width), height: Int(size.height), black: raw.blackLevel)
    }

    static func analyze(_ pixels: [UInt16], width: Int, height: Int, black: UInt16) throws -> Self {
        guard valid(width, height), pixels.count == width * height else { throw Failure.unsupported }
        var sums: [SIMD3<Double>] = []
        sums.reserveCapacity((width / 128 + 1) * (height / 128 + 1))
        var peaks = SIMD3<Double>.zero
        // ProcessTile_RedBlueCal and its caller at 0x121f4b0. The final
        // row and column of Bayer cells are outside the sampling window.
        // Subtract black from each plane sum before averaging the greens.
        for j in 0...(height / 128) {
            let y = j * 128 + origin(height)
            let top = max(0, y - 64), bottom = min(y + 64, height - 2)
            for i in 0...(width / 128) {
                let x = i * 128 + origin(width)
                let left = max(0, x - 64), right = min(x + 64, width - 2)
                let pedestal = Int(black) * ((right - left) / 2) * ((bottom - top) / 2)
                var r = -pedestal, g1 = -pedestal, g2 = -pedestal, b = -pedestal
                for row in stride(from: top, to: bottom, by: 2) {
                    let start = row * width
                    for p in stride(from: start + left, to: start + right, by: 2) {
                        r += Int(pixels[p])
                        g1 += Int(pixels[p + 1])
                        g2 += Int(pixels[p + width])
                        b += Int(pixels[p + width + 1])
                    }
                }
                let rgb = SIMD3(Double(max(0, r)), Double((max(0, g1) + max(0, g2)) / 2), Double(max(0, b)))
                sums.append(rgb)
                peaks.replace(with: rgb, where: rgb .> peaks)
            }
        }
        guard peaks.min() > 0 else { throw Failure.invalidSignal }
        // 0x121b600..0x121ba68. Weight each cell by its least exposed
        // normalized channel. The initial ones and epsilon affect truncation.
        var total = SIMD3<Double>(repeating: 1)
        var weightSum = 1.0
        for rgb in sums {
            let weight = (rgb / peaks).min()
            total += weight * rgb
            weightSum += weight
        }
        guard weightSum > 1 else { throw Failure.invalidSignal }
        let mean = total / weightSum
        let inverse = 1.0 / mean
        var gains: [UInt16] = []
        gains.reserveCapacity(2 * sums.count)
        for rgb in sums {
            let relative = rgb * inverse + 0.00001
            let green = relative.y * 32768
            gains.append(UInt16(min(65535, green / relative.x)))
            gains.append(UInt16(min(65535, green / relative.z)))
        }
        let scaled = (mean / mean.min()) * 1000
        let means = SIMD3(UInt16(min(65535, scaled.x)), UInt16(min(65535, scaled.y)), UInt16(min(65535, scaled.z)))
        guard let result = Self(width: width, height: height, means: means, gains: gains) else {
            throw Failure.invalidSignal
        }
        return result
    }
}
