import Foundation

/// The version-1 tiled RGB gains returned by ImageCore's GetTiledCover.
/// These are multiplicative linear RGB weights, not encoded output colors.
struct NativeHealGainGrid {
    private let origin: SIMD2<Int>
    private let step: SIMD2<Int>
    private let size: SIMD2<Int>
    private let limit: SIMD2<Int>
    private let gains: [SIMD3<Float>]

    init?(data: Data) {
        // GetTiledCover 0x127dcd4..0x127dd74 reads a 40-byte header
        // and tightly packed Float32 RGB triplets at the declared offset.
        guard data.count >= 40 else { return nil }
        func word(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }
        func signed(_ offset: Int) -> Int { Int(Int32(bitPattern: word(offset))) }
        guard word(0) == 1, word(8) == 2 else { return nil }
        let xStep = signed(12), yStep = signed(16), x = signed(20), y = signed(24)
        let cols = signed(28), rows = signed(32), offset = Int(word(36))
        guard cols > 0, rows > 0, xStep > 0, yStep > 0, offset >= 40, offset <= data.count else { return nil }
        let count = cols * rows // positive Int32 inputs, 64-bit Swift
        guard (data.count - offset) % 12 == 0, count == (data.count - offset) / 12 else { return nil }
        var gains: [SIMD3<Float>] = []
        gains.reserveCapacity(count)
        for i in 0..<count {
            let node = offset + i * 12
            let g = SIMD3(Float(bitPattern: word(node)), Float(bitPattern: word(node + 4)),
                          Float(bitPattern: word(node + 8)))
            gains.append(g)
        }
        self.init(origin: .init(Int32(x), Int32(y)), step: .init(Int32(xStep), Int32(yStep)),
                  size: .init(Int32(cols), Int32(rows)), gains: gains)
    }

    init?(origin: SIMD2<Int32>, step: SIMD2<Int32>, size: SIMD2<Int32>, gains: [SIMD3<Float>]) {
        let cols = Int(size.x), rows = Int(size.y)
        let sx = Int(step.x), sy = Int(step.y)
        let x = Int(origin.x), y = Int(origin.y)
        let maxX = x + cols * sx, maxY = y + rows * sy
        guard cols > 0, rows > 0, sx > 0, sy > 0, cols * rows == gains.count,
              maxX <= Int(Int32.max), maxY <= Int(Int32.max),
              gains.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }
        self.origin = .init(x, y)
        self.step = .init(sx, sy)
        self.size = .init(cols, rows)
        self.limit = .init(maxX, maxY)
        self.gains = gains
    }

    func gain(atRawPixel pixel: SIMD2<Float>) -> SIMD3<Float> {
        // ApplySimple 0x1396a9c..0x1396bd8: use the destination coordinate,
        // clamped in RAW space before dividing by node spacing. The same
        // four taps occur in ApplyZoneMap, not the reflected source grid.
        let x = (min(max(pixel.x, Float(origin.x)), Float(limit.x - 1)) - Float(origin.x)) / Float(step.x)
        let y = (min(max(pixel.y, Float(origin.y)), Float(limit.y - 1)) - Float(origin.y)) / Float(step.y)
        let floorX = x.rounded(.down), floorY = y.rounded(.down)
        let i = min(Int(floorX), size.x - 1), j = min(Int(floorY), size.y - 1)
        let nextI = min(i + 1, size.x - 1), nextJ = min(j + 1, size.y - 1)
        let fx = x - floorX, fy = y - floorY
        let tx = 1 - fx, ty = 1 - fy
        let a = gains[j * size.x + i] * SIMD3(repeating: tx * ty)
        let b = gains[j * size.x + nextI] * SIMD3(repeating: fx * ty)
        let c = gains[nextJ * size.x + i] * SIMD3(repeating: tx * fy)
        let d = gains[nextJ * size.x + nextI] * SIMD3(repeating: fx * fy)
        // Preserve the original tap accumulation order and separate products.
        return ((a + b) + c) + d
    }
}
