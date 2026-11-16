/// One already-spaced stamp in a full-resolution drawing mask, not a Viewer
/// gesture or a Clone/Heal image render. Coordinates have the mask's top-left origin.
package struct NativeCoverBrushDab: Sendable {
    package let x: Float
    package let y: Float
    package let size: Float
    package let hardness: Float
    package let opacity: Float
    package let flow: Float

    package init(x: Float, y: Float, size: Float, hardness: Float, opacity: Float, flow: Float) {
        self.x = x; self.y = y; self.size = size; self.hardness = hardness
        self.opacity = opacity; self.flow = flow
    }

    /// Mode 102's 16-bit scratch path and Gray8 Draw blend. `seed` is the
    /// drawing revision captured at BeginPath, before hashing the tile origin.
    /// TODO: Schedule native deposits for a full path, share the Q8 scratch across
    /// its overlapping stamps, then blend once on EndPath. Blending each dab into
    /// Gray8 here is not equivalent. Recover preview and native tile allocation
    /// before wiring this to the Viewer.
    package func applying(
        to raster: NativeMaskArchive.Raster, seed: UInt32, maximumPixels: Int = 64 * 1024 * 1024
    ) throws -> NativeMaskArchive.Raster {
        typealias Failure = NativeMaskArchive.RasterError
        let width = raster.width, height = raster.height
        let count = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max),
              !count.overflow, count.partialValue == raster.pixels.count else { throw Failure.malformedRaster }
        guard maximumPixels > 0, count.partialValue <= maximumPixels else { throw Failure.pixelLimitExceeded }
        guard abs(x) < 2_147_483_648, abs(y) < 2_147_483_648,
              size.isFinite, size < 2_147_483_648, (0...100).contains(hardness),
              opacity.isFinite, flow.isFinite else { throw Failure.malformedRaster }

        // CDrawBuf::DrawPathStroke (0x124f024..204). The three radii are
        // distinct; a hardness change can alter the footprint itself.
        let midpoint = max(1, size) * 0.5
        let core = (hardness * midpoint) * 0.01
        let outer = max(1, ((midpoint * 5) - (core * 3)) * 0.5)
        let inner = min(core, outer - 0.5)
        let left = max(0, Int((x - outer).rounded(.down)))
        let top = max(0, Int((y - outer).rounded(.down)))
        let right = min(width, Int((x + outer).rounded(.down)) + 1)
        let bottom = min(height, Int((y + outer).rounded(.down)) + 1)
        guard left < right, top < bottom else { return raster }

        // 0x124ef00..28, 0x124f23c..284. The truncated Q8 deposit comes
        // before the rounded Q10 flow gain; the two controls are not aliases.
        let target = Int(((Float(65_280) * 0.01) * min(100, max(0, opacity))) + 0.5)
        let rate = Int(((min(100, max(0, flow)) * 1024) * 0.01) + 0.5)
        let radiusSquared = outer * outer
        let lut = Self.falloff(inner: inner, midpoint: midpoint, outer: outer, radiusSquared: radiusSquared)
        let distanceScale = 1_048_576 / radiusSquared
        func distanceIndex(_ coordinate: Int, from center: Float) -> Int {
            let d = Float(coordinate) - center
            return Int(min(1_048_576, (d * d) * distanceScale))
        }

        // EndPathLocked hashes each 64x64 tile separately. The dither
        // advances even on zero/full pixels, starting at the clipped tile's
        // top-left, not at the first nonzero deposit.
        let edge = 64
        var pixels = raster.pixels
        for tileY in stride(from: top / edge * edge, to: bottom, by: edge) {
            for tileX in stride(from: left / edge * edge, to: right, by: edge) {
                let tileRight = min(tileX + edge, width)
                let xDistances = (tileX..<tileRight).map { distanceIndex($0, from: x) }
                var blend = DrawBlend(seed: seed, tileX: tileX, tileY: tileY)
                for row in tileY..<min(tileY + edge, height) {
                    let dy = distanceIndex(row, from: y)
                    let offset = row * width + tileX
                    for (column, dx) in xDistances.enumerated() {
                        let distance = dx + dy
                        var deposit = 0
                        if distance < 1_048_576 {
                            let index = distance >> 10, fraction = distance & 1023
                            let weight = (lut[index] * (1024 - fraction) + lut[index + 1] * fraction) >> 8
                            deposit = (weight * target) >> 12
                            deposit = (deposit * rate + 512) >> 10
                        }
                        let index = offset + column
                        let old = pixels[index]
                        let value = blend.draw(old: old, deposit: deposit)
                        if old != value { pixels[index] = value }
                    }
                }
            }
        }
        return .init(width: width, height: height, pixels: pixels)
    }

    // 0x124f4dc..61c: Float32 distances, Q10 weights, then Q10 interpolation
    // of the adjacent weights in squared-distance space.
    private static func falloff(inner: Float, midpoint: Float, outer: Float, radiusSquared: Float) -> [Int] {
        let innerSlope = 1 / (midpoint - inner)
        let outerSlope = 1 / (outer - midpoint)
        return (0...1024).map { i in
            let distance = ((Float(i) * radiusSquared) * (1 / 1024)).squareRoot()
            if distance <= inner { return 1024 }
            if distance >= outer { return 0 }
            let value: Float
            if distance <= midpoint {
                let p = (distance - inner) * innerSlope
                value = 1 - (p * p) * 0.5
            } else {
                let p = (outer - distance) * outerSlope
                value = (p * 0.5) * (p * p)
            }
            return Int(value * 1024 + 0.5)
        }
    }

    private struct DrawBlend {
        var first: UInt32
        var second: UInt32

        // EndPathLocked 0x1264ef0..18 and 0x12664fc..65a8. Unlike the
        // procedural rasterizer, this starts from a drawing revision.
        init(seed: UInt32, tileX: Int, tileY: Int) {
            var hash: UInt32 = 0x12345678
            for word in [seed, UInt32(tileX), UInt32(tileY)] {
                let mixed = Self.rotateLeft(word &* 0xcc9e2d51, by: 15) &* 0x1b873593
                hash = Self.rotateLeft(hash ^ mixed, by: 13) &* 5 &+ 0xe6546b64
            }
            hash = (hash ^ (hash >> 16) ^ 3) &* 0x85ebca6b
            hash = (hash ^ (hash >> 13)) &* 0xc2b2ae35
            hash = max(hash ^ (hash >> 16), 1)
            first = (hash & 0xfffe) | 1
            second = (hash >> 16) | 2
        }

        private static func rotateLeft(_ word: UInt32, by count: Int) -> UInt32 {
            (word << count) | (word >> (32 - count))
        }

        // BlendBitMapMethod::BlendDither16 Draw branch, 0x1248364..8418.
        mutating func draw(old: UInt8, deposit: Int) -> UInt8 {
            first = (first & 0xffff) * 18_000 + (first >> 16)
            second = (second & 0xffff) * 30_903 + (second >> 16)
            var prior = Int(old) << 8
            if old > 0, old < 255 { prior += Int(first & 127) - 63 }
            var intersection = (prior * deposit + 128) >> 8
            intersection += intersection << 8
            intersection += (intersection >> 16) + 0x7f80
            let union = prior + deposit - (intersection >> 16)
            let rounding = (65..<65_280).contains(union) ? 65 + Int(second & 127) : 128
            return UInt8((union + rounding) >> 8)
        }
    }
}
