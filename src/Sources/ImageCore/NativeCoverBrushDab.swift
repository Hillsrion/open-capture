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

    package func applying(
        to raster: NativeMaskArchive.Raster, seed: UInt32, maximumPixels: Int = 64 * 1024 * 1024
    ) throws -> NativeMaskArchive.Raster {
        try Self.applying([self], to: raster, seed: seed, maximumPixels: maximumPixels)
    }

    package func erasing(
        from raster: NativeMaskArchive.Raster, seed: UInt32, maximumPixels: Int = 64 * 1024 * 1024
    ) throws -> NativeMaskArchive.Raster {
        try Self.applying([self], to: raster, seed: seed, maximumPixels: maximumPixels, erasing: true)
    }

    var isValid: Bool {
        abs(x) < 2_147_483_648 && abs(y) < 2_147_483_648
            && size.isFinite && size < 2_147_483_648 && (0...100).contains(hardness)
            && opacity.isFinite && flow.isFinite
    }

    /// Mode 102's ordered 16-bit scratch path and Gray8 blend. `seed`
    /// is the revision captured at BeginPath, before hashing the tile origin.
    /// Erase strokes (brush modes 1, 3, 5, 7) reuse the identical deposit
    /// pipeline and only swap the end-of-path blend for its subtractive
    /// branch. TODO: Match native compressed tile allocation and preview separately.
    static func applying(
        _ dabs: [Self], to raster: NativeMaskArchive.Raster, seed: UInt32,
        maximumPixels: Int, maximumWorkPixels: Int = 256 * 1024 * 1024, erasing: Bool = false
    ) throws -> NativeMaskArchive.Raster {
        let scratch = try deposits(dabs, on: raster, replay8: false, maximumPixels: maximumPixels,
                                   maximumWorkPixels: maximumWorkPixels)
        let edge = TileOrigin.side, width = raster.width, height = raster.height
        // EndPathLocked hashes each 64x64 tile separately. The dither
        // advances even on zero/full pixels, starting at the clipped tile's
        // top-left, not at the first nonzero deposit. Blend once per tile.
        var pixels = raster.pixels
        for (origin, tile) in scratch {
            let tileWidth = min(edge, width - origin.x)
            var blend = DrawBlend(seed: seed, tileX: origin.x, tileY: origin.y)
            for row in 0..<min(edge, height - origin.y) {
                let offset = (origin.y + row) * width + origin.x
                for column in 0..<tileWidth {
                    let index = offset + column
                    let old = pixels[index]
                    let deposit = Int(tile[row * tileWidth + column])
                    let value = erasing ? blend.erase(old: old, deposit: deposit)
                                        : blend.draw(old: old, deposit: deposit)
                    if old != value { pixels[index] = value }
                }
            }
        }
        return .init(width: width, height: height, pixels: pixels)
    }

    /// GetPreviousStroke replays the same path into a separate, zeroed
    /// Gray8 buffer. This is NOT a quantized copy of the Q8 scratch tiles.
    static func zoneReplay(_ dabs: [Self], on raster: NativeMaskArchive.Raster,
                           maximumPixels: Int) throws -> ZoneReplay {
        let tiles = try deposits(dabs, on: raster, replay8: true, maximumPixels: maximumPixels,
                                 maximumWorkPixels: 256 * 1024 * 1024)
        return ZoneReplay(width: raster.width, height: raster.height,
            tiles: tiles.filter { $0.value.contains(where: { $0 != 0 }) }.mapValues { $0.map(UInt8.init) })
    }

    private static func deposits(_ dabs: [Self], on raster: NativeMaskArchive.Raster, replay8: Bool,
                                 maximumPixels: Int, maximumWorkPixels: Int) throws -> [TileOrigin: [UInt16]] {
        typealias Failure = NativeMaskArchive.RasterError
        let width = raster.width, height = raster.height
        let count = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max),
              !count.overflow, count.partialValue == raster.pixels.count else { throw Failure.malformedRaster }
        guard maximumPixels > 0, count.partialValue <= maximumPixels, maximumWorkPixels > 0 else {
            throw Failure.pixelLimitExceeded
        }

        let edge = TileOrigin.side
        var remainingWork = maximumWorkPixels
        var scratch = [TileOrigin: [UInt16]]()
        var profile: Profile?
        for dab in dabs {
            guard dab.isValid else { throw Failure.malformedRaster }
            let size = max(1, dab.size)
            if profile?.size != size || profile?.hardness != dab.hardness {
                profile = Profile(size: size, hardness: dab.hardness)
            }
            guard let profile else { continue }
            let outer = profile.outer
            let left = max(0, Int((dab.x - outer).rounded(.down)))
            let top = max(0, Int((dab.y - outer).rounded(.down)))
            let right = min(width, Int((dab.x + outer).rounded(.down)) + 1)
            let bottom = min(height, Int((dab.y + outer).rounded(.down)) + 1)
            guard left < right, top < bottom else { continue }
            let visits = (right - left) * (bottom - top)
            guard visits <= remainingWork else { throw Failure.pixelLimitExceeded }
            remainingWork -= visits

            // 0x124ef00..28, 0x124f23c..284, 0x124f7ac..800. Only the
            // remaining difference to the target receives the current deposit.
            let target = Int(((Float(replay8 ? 255 : 65_280) * 0.01) * min(100, max(0, dab.opacity))) + 0.5)
            let rate = Int(((min(100, max(0, dab.flow)) * 1024) * 0.01) + 0.5)
            for tileY in stride(from: top / edge * edge, to: bottom, by: edge) {
                let tileHeight = min(edge, height - tileY)
                for tileX in stride(from: left / edge * edge, to: right, by: edge) {
                    let tileWidth = min(edge, width - tileX)
                    let origin = TileOrigin(x: tileX, y: tileY)
                    var tile = scratch.removeValue(forKey: origin)
                        ?? [UInt16](repeating: 0, count: tileWidth * tileHeight)
                    if target > 0, rate > 0 {
                        let firstX = max(tileX, left)
                        let xDistances = (firstX..<min(right, tileX + tileWidth)).map {
                            profile.distanceIndex($0, from: dab.x)
                        }
                        for row in max(tileY, top)..<min(bottom, tileY + tileHeight) {
                            let dy = profile.distanceIndex(row, from: dab.y)
                            let offset = (row - tileY) * tileWidth + (firstX - tileX)
                            for (column, dx) in xDistances.enumerated() {
                                let index = offset + column
                                let current = Int(tile[index])
                                let distance = dx + dy
                                guard current < target, distance < 1_048_576 else { continue }
                                let weight = profile.weightQ20(at: distance)
                                let delta = replay8
                                    ? (weight * (target - current)) >> 20   // 0x124f700..0x124f704
                                    : ((weight >> 8) * (target - current)) >> 12
                                tile[index] = UInt16(current + ((delta * rate + 512) >> 10))
                            }
                        }
                    }
                    scratch[origin] = tile
                }
            }
        }

        return scratch
    }

    struct TileOrigin: Hashable {
        static let side = 64
        let x: Int
        let y: Int
    }

    struct ZoneReplay {
        let width, height: Int
        let tiles: [TileOrigin: [UInt8]]

        func pixel(x: Int, y: Int) -> UInt8 {
            guard x >= 0, y >= 0, x < width, y < height else { return 0 }
            let side = TileOrigin.side
            let origin = TileOrigin(x: x / side * side, y: y / side * side)
            return tiles[origin]?[(y - origin.y) * min(side, width - origin.x) + x - origin.x] ?? 0
        }
    }

    /// The zone-replay coverage of a single dab on zeroed coverage - the
    /// exact raster the native records as a Heal stroke's `SStroke.mask`
    /// and hands to the automatic source search: per pixel
    /// `delta = (weightQ20 * target) >> 20` then
    /// `(delta * rate + 512) >> 10`, with the pixel-corner distance
    /// convention of `DrawPathStroke`. No Q8 scratch, no dither, no tile
    /// blending.
    ///
    /// Verified byte-exact against the frozen probe stroke masks (the
    /// `NativeAutoSource` fixtures `mask`, `big-mask` and `huge-rawmask`:
    /// brush sizes 7, 26 and 70, falloff 50, opacity and flow 100 - 0
    /// mismatched samples at sizes 7 and 26, and the Float32 falloff
    /// resolves the remaining ulp differences at size 70).
    /// The profile's outer radius (the full footprint radius) in the
    /// dab's own units - the decoded
    /// `outer = max(1, (midpoint*5 - core*3) * 0.5)` with
    /// `midpoint = size*0.5`, `core = hardness*midpoint*0.01` (falloff
    /// 50 gives `0.875 * size`). Callers rasterizing a coarser lattice
    /// use it for the dab's bounding box.
    package static func strokeOuterRadius(size: Float, hardness: Float) -> Float {
        guard size.isFinite, size > 0,
              (0...100).contains(min(100, max(0, hardness))) else { return 1 }
        return Profile(size: size, hardness: hardness).outer
    }

    /// The stroke profile's per-pixel weight (Q20, 0..1_048_576) at a
    /// fractional offset from the dab center, in the dab's own units
    /// (the same units as `size`). The native's rasterizer works on the
    /// integer stroke grid; callers rasterizing a coarser lattice (the
    /// app's normalized mask) compute their sample offsets in the
    /// stroke space and read the weight through this law. The per-axis
    /// squared distance truncates before the sum, as the integer
    /// `distanceIndex` does.
    package static func strokeWeight(size: Float, hardness: Float, dx: Float, dy: Float) -> Int {
        guard size.isFinite, size > 0,
              (0...100).contains(min(100, max(0, hardness))) else { return 0 }
        let profile = Profile(size: size, hardness: hardness)
        let sx = Int(min(1_048_576, (dx * dx) * profile.distanceScale))
        let sy = Int(min(1_048_576, (dy * dy) * profile.distanceScale))
        let distance = min(1_048_576, sx + sy)
        return distance >= 1_048_576 ? 0 : profile.weightQ20(at: distance)
    }

    package static func strokeMaskStamp(
        size: Float, hardness: Float, opacity: Float, flow: Float,
        width: Int, height: Int, centerX: Float, centerY: Float
    ) -> [UInt8] {
        let pixels = width * height
        guard width > 0, height > 0, pixels > 0 else { return [] }
        guard size.isFinite, size > 0,
              (0...100).contains(min(100, max(0, hardness))),
              min(100, max(0, opacity)) > 0, min(100, max(0, flow)) > 0 else {
            return [UInt8](repeating: 0, count: pixels)
        }
        let profile = Profile(size: size, hardness: hardness)
        let target = Int(((Float(255) * 0.01) * min(100, max(0, opacity))) + 0.5)
        let rate = Int(((min(100, max(0, flow)) * 1024) * 0.01) + 0.5)
        var out = [UInt8](repeating: 0, count: pixels)
        guard target > 0, rate > 0 else { return out }
        for y in 0..<height {
            let dy = profile.distanceIndex(y, from: centerY)
            for x in 0..<width {
                let distance = dy + profile.distanceIndex(x, from: centerX)
                guard distance < 1_048_576 else { continue }
                let weight = profile.weightQ20(at: distance)
                let delta = (weight * target) >> 20
                out[y * width + x] = UInt8((delta * rate + 512) >> 10)
            }
        }
        return out
    }

    /// The zone-replay mask patch of a FULL STROKE's dab list over its
    /// stroke box - the raster the native records as a multi-dab path's
    /// `SStroke.mask` and hands to the automatic source search. Each dab
    /// accumulates onto the patch in deposit order, per pixel
    /// `delta = (weightQ20 * (target - current)) >> 20` then
    /// `current += (delta * rate + 512) >> 10`, with each dab's own
    /// opacity/flow target and rate - the same replay law the single-dab
    /// `strokeMaskStamp` computes in closed form. Verified byte-exact
    /// against the frozen `heal-auto-multi-dab-dng` patches (the symmetric
    /// 56x44 and the offset 60x48 windows, every sample matched).
    static func strokeMaskPatch(dabs: [Self], box: (x: Int, y: Int, w: Int, h: Int)) -> [UInt8] {
        let width = box.w, height = box.h
        guard width > 0, height > 0, width * height <= 64 * 1024 * 1024 else {
            return [UInt8](repeating: 0, count: max(0, width * height))
        }
        var current = [UInt8](repeating: 0, count: width * height)
        for dab in dabs {
            let target = Int(((Float(255) * 0.01) * min(100, max(0, dab.opacity))) + 0.5)
            let rate = Int(((min(100, max(0, dab.flow)) * 1024) * 0.01) + 0.5)
            guard target > 0, rate > 0 else { continue }
            let profile = Profile(size: max(1, dab.size), hardness: dab.hardness)
            for row in 0..<height {
                let dy = profile.distanceIndex(box.y + row, from: dab.y)
                for column in 0..<width {
                    let distance = dy + profile.distanceIndex(box.x + column, from: dab.x)
                    guard distance < 1_048_576 else { continue }
                    let index = row * width + column
                    let prior = Int(current[index])
                    guard prior < target else { continue }
                    let weight = profile.weightQ20(at: distance)
                    let delta = (weight * (target - prior)) >> 20
                    current[index] = UInt8(prior + ((delta * rate + 512) >> 10))
                }
            }
        }
        return current
    }

    private struct Profile {
        let size: Float
        let hardness: Float
        let outer: Float
        let distanceScale: Float
        let lut: [Int]

        init(size: Float, hardness: Float) {
            self.size = size; self.hardness = hardness
            // CDrawBuf::DrawPathStroke (0x124f024..204). Hardness changes
            // all but the middle radius, so it can change the footprint itself.
            let midpoint = size * 0.5
            let core = (hardness * midpoint) * 0.01
            outer = max(1, ((midpoint * 5) - (core * 3)) * 0.5)
            let inner = min(core, outer - 0.5)
            let radiusSquared = outer * outer
            distanceScale = 1_048_576 / radiusSquared
            lut = NativeCoverBrushDab.falloff(inner: inner, midpoint: midpoint,
                                             outer: outer, radiusSquared: radiusSquared)
        }

        func distanceIndex(_ coordinate: Int, from center: Float) -> Int {
            let d = Float(coordinate) - center
            return Int(min(1_048_576, (d * d) * distanceScale))
        }

        func weightQ20(at distance: Int) -> Int {
            let index = distance >> 10, fraction = distance & 1023
            return lut[index] * (1024 - fraction) + lut[index + 1] * fraction
        }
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

        // BlendBitMapMethod::BlendDither16 Erase branch, 0x12482c8..344
        // (blend mode 1). Same PRNG, prior and saturating intersection as
        // the draw branch; the deposit clamps to 0xff00 and the union
        // subtracts it instead of adding: Porter-Duff destination-out in
        // the same Q16 fixed point, so the erased byte floors at zero.
        mutating func erase(old: UInt8, deposit: Int) -> UInt8 {
            first = (first & 0xffff) * 18_000 + (first >> 16)
            second = (second & 0xffff) * 30_903 + (second >> 16)
            var prior = Int(old) << 8
            if old > 0, old < 255 { prior += Int(first & 127) - 63 }
            var intersection = (prior * min(deposit, 65_280) + 128) >> 8
            intersection += intersection << 8
            intersection += (intersection >> 16) + 0x7f80
            let union = prior - (intersection >> 16)
            let rounding = (65..<65_280).contains(union) ? 65 + Int(second & 127) : 128
            return UInt8((union + rounding) >> 8)
        }
    }
}
