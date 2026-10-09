import Foundation

/// Independent arm64 ImageCore Gray8 procedural-mask evaluator.
/// Parameters are the raw little-endian chunk payload, not a Swift/C struct.
/// Models GetRectLocked requests, with native
/// DEBUG_MASK_SHOW_PARAMETRIC_EDGES (0x20caebc) disabled. Dithering depends on
/// request boundaries: independently rasterized tiles are not interchangeable.
/// Fourteen frozen original save/load goldens and 64 seeded cases in both rectangle
/// and public SampleInt modes verify every byte, independently of this evaluator.
enum NativeParametricMaskRasterizer {
    private typealias Failure = NativeMaskArchive.RasterError

    enum Sampling: Equatable {
        /// One rectangle request; noise state advances across transition pixels.
        case rectangle
        /// IC_MaskSampleInt: independent 1x1 requests, reseeded per coordinate.
        case individualPixels
    }

    /// LinearGradient: five Float32 values: x0, y0, x1, y1, midpoint.
    /// writeDrawBufList 0x126e538...558 copies 20 bytes; parse_single_buffer
    /// 0x1273db4...de4 requires that size. RandSeed is a separate chunk.
    static func linear(
        parameters: Data, width: Int, height: Int,
        randomSeed: UInt32 = 0, originX: Int = 0, originY: Int = 0,
        sampling: Sampling = .rectangle, maximumPixels: Int = 64 * 1024 * 1024
    ) throws -> [UInt8] {
        let count = try pixelCount(width: width, height: height, maximumPixels: maximumPixels)
        try checkOrigin(x: originX, y: originY, width: width, height: height)
        let words = try payload(parameters, byteCount: 20)
        let p = try finiteFloats(words, count: 5)

        // DrawLinearGradientGrey8 0x124c344...374. Separate Float operations are
        // intentional: fsub/fmul/fadd/fdiv, NOT Double or fused multiply-add.
        let dx = p[2] - p[0]
        let dy = p[3] - p[1]
        let dxSquared = dx * dx
        let dySquared = dy * dy
        let lengthSquared = dxSquared + dySquared
        var ax: Float = 0
        var ay: Float = 0
        if lengthSquared > 0 {
            let reciprocal: Float = 1 / lengthSquared
            ax = dx * reciprocal
            ay = dy * reciprocal
        }
        // TODO(extreme finite endpoints): oracle-check overflowed normalization
        // before accepting non-finite derived coefficients.
        guard ax.isFinite, ay.isFinite else { throw Failure.unsupportedRaster }

        // 0x124c378...3c4: compare the ORIGINAL midpoint before clamping.
        let needsBias = p[4] <= Float(bitPattern: 0x3efd70a4)
            || p[4] >= Float(bitPattern: 0x3f0147ae)
        let midpoint = min(max(p[4], Float(bitPattern: 0x3ba3d70a)), Float(bitPattern: 0x3f7eb852))
        let complement: Float = 1 - midpoint
        let biasBase = midpoint / complement
        let twiceMidpoint = midpoint + midpoint
        let biasSlope = (Float(1) - twiceMidpoint) / complement

        // 0x124c3ec...3f8 subtracts the start from the rectangle origin, then
        // 0x124c524...554 adds each local integer coordinate. No half-pixel.
        var noise = Dither(seed: randomSeed, originX: originX, originY: originY)
        var pixels = [UInt8](repeating: 0, count: count)
        for y in 0..<height {
            let localY = coordinate(origin: originY, offset: y, start: p[1], sampling: sampling)
            let rowTerm = ay * localY
            for x in 0..<width {
                let localX = coordinate(origin: originX, offset: x, start: p[0], sampling: sampling)
                let columnTerm = ax * localX
                var t = rowTerm + columnTerm
                if t <= 0 { continue }
                if t >= 1 {
                    pixels[y * width + x] = 255
                    continue
                }
                // 0x124c568...578 (biased) / 0x124c700...704 (unbiased).
                if needsBias {
                    let product = biasSlope * t
                    let denominator = biasBase + product
                    t = t / denominator
                }
                let square = t * t
                let cube = t * square
                // 0x124c598...5b4 / 0x124c724...740. Do not factor this
                // polynomial as 255*256*(3*t*t-2*t*t*t): rounding differs.
                // Seed 0 selects the native undithered 765/-510 polynomial
                // (0x124c410 / 0x124c5c4), NOT the noise hash initialized at 0.
                let positive = square * Float(bitPattern: randomSeed == 0 ? 0x443f4000 : 0x483f4000)
                let negative = cube * Float(bitPattern: randomSeed == 0 ? 0xc3ff0000 : 0xc7ff0000)
                let fixedCoverage = positive + negative
                if randomSeed == 0 {
                    pixels[y * width + x] = UInt8(truncatingIfNeeded: signedTruncate(fixedCoverage + Float(0.5)))
                } else if sampling == .individualPixels {
                    var sampleNoise = Dither(seed: randomSeed, originX: originX + x, originY: originY + y)
                    pixels[y * width + x] = sampleNoise.quantize(fixedCoverage)
                } else {
                    pixels[y * width + x] = noise.quantize(fixedCoverage)
                }
            }
        }
        return pixels
    }

    /// RadialGradient: seven Float32 values (center x/y, axis A x/y, axis B
    /// x/y, inner ratio), followed by a 32-bit zero/nonzero inversion flag.
    /// 0x126e5a4...5bc writes 32 bytes; 0x12735f4...361c checks/copies them.
    /// Axes are vectors relative to the center, not absolute endpoint positions.
    static func radial(
        parameters: Data, width: Int, height: Int,
        randomSeed: UInt32 = 0, originX: Int = 0, originY: Int = 0,
        sampling: Sampling = .rectangle, maximumPixels: Int = 64 * 1024 * 1024
    ) throws -> [UInt8] {
        let count = try pixelCount(width: width, height: height, maximumPixels: maximumPixels)
        try checkOrigin(x: originX, y: originY, width: width, height: height)
        let words = try payload(parameters, byteCount: 32)
        let p = try finiteFloats(words, count: 7)
        let inverted = words[7] != 0

        // DrawRadialGradientGrey8 0x124c754...7b8 chooses the larger squared
        // axis; ties choose A. These are not simply independent ellipse radii.
        let aXX = p[2] * p[2]
        let aYY = p[3] * p[3]
        let bXX = p[4] * p[4]
        let bYY = p[5] * p[5]
        let aLength = aXX + aYY
        let bLength = bXX + bYY
        var outerX: Float
        var outerY: Float
        let innerX: Float
        let innerY: Float
        var outerLength: Float
        if bLength > aLength {
            outerX = p[4]; outerY = p[5]
            innerX = p[2]; innerY = p[3]
            outerLength = bLength
        } else {
            outerX = p[2]; outerY = p[3]
            innerX = p[4]; innerY = p[5]
            outerLength = aLength
        }

        // 0x124c7bc...7ec: if length < 1, set the larger absolute component
        // to its sign (+1 for zero); a tie modifies X. Do not normalize both.
        if outerLength < 1 {
            if abs(outerX) < abs(outerY) {
                outerY = outerY < 0 ? -1 : 1
            } else {
                outerX = outerX < 0 ? -1 : 1
            }
            let xx = outerX * outerX
            let yy = outerY * outerY
            outerLength = xx + yy
        }
        let reciprocal: Float = 1 / outerLength
        let outerXX = outerX * outerX
        let outerYY = outerY * outerY
        let xx = outerXX * reciprocal
        let outerXY = outerX * outerY
        let xy = outerXY * reciprocal
        let yy = outerYY * reciprocal

        // 0x124c808...888: project the other vector; bound the second inverse
        // squared radius to [reciprocal, reciprocal*10000]. Preserve ordering.
        let innerXX = innerX * innerX
        let projectionX = innerXX * xx
        let twiceInnerX = innerX + innerX
        let innerCross = twiceInnerX * innerY
        let projectionCross = innerCross * xy
        let partialProjection = projectionX + projectionCross
        let innerYY = innerY * innerY
        let projectionY = innerYY * yy
        let projection = projectionY + partialProjection
        let orthogonalX = innerXX * yy
        let orthogonalPartial = orthogonalX - projectionCross
        let orthogonalY = innerYY * xx
        var orthogonal = orthogonalY + orthogonalPartial
        let normalizedProjection = reciprocal * projection
        var remainder: Float = 1 - normalizedProjection
        if orthogonal < 0 {
            orthogonal = -orthogonal
            remainder = -remainder
        }
        var secondReciprocal = reciprocal
        let lower = reciprocal * orthogonal
        if !(remainder <= lower) {
            secondReciprocal = reciprocal * Float(bitPattern: 0x461c4000) // 10000
            let upper = secondReciprocal * orthogonal
            if !(remainder >= upper) { secondReciprocal = remainder / orthogonal }
        }

        // 0x124c9b0...9ec forms the quadratic, without fmla/fmadd.
        let xFirst = reciprocal * xx
        let xSecond = yy * secondReciprocal
        let crossFirst = reciprocal * xy
        let crossSecond = xy * secondReciprocal
        let yFirst = reciprocal * yy
        let ySecond = xx * secondReciprocal
        let coefficientX = xFirst + xSecond
        let cross = crossFirst - crossSecond
        let coefficientY = yFirst + ySecond
        let coefficientXY = cross + cross
        guard [coefficientX, coefficientXY, coefficientY].allSatisfy({ $0.isFinite }) else {
            // TODO(extreme finite axes): prove overflow/NaN branch behavior
            // against the oracle before accepting non-finite derived quadratics.
            throw Failure.unsupportedRaster
        }
        let ratio = p[6]
        let complement: Float = 1 - ratio
        let inverseTransition: Float = 1 / complement
        let ratioSquared = ratio * ratio
        let center: UInt8 = inverted ? 0 : 255
        let outside: UInt8 = inverted ? 255 : 0
        // 0x124ca00 / 0x124cae8: seed 0 rounds direct Gray8 coverage; only
        // the dithered branch scales its span/base by 256 before quantization.
        let base = Float(center) * Float(randomSeed == 0 ? 1 : 256)
        let end = Float(outside) * Float(randomSeed == 0 ? 1 : 256)
        let span = end - base

        var noise = Dither(seed: randomSeed, originX: originX, originY: originY)
        var pixels = [UInt8](repeating: 0, count: count)
        for y in 0..<height {
            let dy = Float(originY + y) - p[1]
            let dySquared = dy * dy
            let rowTerm = coefficientY * dySquared
            for x in 0..<width {
                let dx = Float(originX + x) - p[0]
                let dxSquared = dx * dx
                let columnTerm = coefficientX * dxSquared
                let xyProduct = dy * dx
                let crossTerm = coefficientXY * xyProduct
                let partial = columnTerm + crossTerm
                let q = rowTerm + partial
                // 0x124cb78...b84: outside comparison MUST precede inner.
                // The native kernel does not clamp the serialized inner ratio.
                if q >= 1 {
                    pixels[y * width + x] = outside
                } else if q <= ratioSquared {
                    pixels[y * width + x] = center
                } else {
                    let distance = q.squareRoot()
                    let offset = distance - ratio
                    let t = inverseTransition * offset
                    let square = t * t
                    let cube = t * square
                    let positive = square * Float(3)
                    let twiceCube = cube + cube
                    let smooth = positive - twiceCube
                    let scaled = span * smooth
                    let fixedCoverage = base + scaled
                    if randomSeed == 0 {
                        pixels[y * width + x] = UInt8(truncatingIfNeeded: signedTruncate(fixedCoverage + Float(0.5)))
                    } else if sampling == .individualPixels {
                        var sampleNoise = Dither(seed: randomSeed, originX: originX + x, originY: originY + y)
                        pixels[y * width + x] = sampleNoise.quantize(fixedCoverage)
                    } else {
                        pixels[y * width + x] = noise.quantize(fixedCoverage)
                    }
                }
            }
        }
        return pixels
    }

    /// ConstantFill: one Float32, copied at 0x1257974...7978 and serialized
    /// at 0x126e614...62c. GetRectLocked 0x124bbd8...bc04 uses Float multiply
    /// by 255, add 0.5, signed truncation, then memset's low byte; NO clamp.
    static func constant(
        parameters: Data, width: Int, height: Int,
        maximumPixels: Int = 64 * 1024 * 1024
    ) throws -> [UInt8] {
        let count = try pixelCount(width: width, height: height, maximumPixels: maximumPixels)
        let words = try payload(parameters, byteCount: 4)
        let p = try finiteFloats(words, count: 1)
        let scaled = p[0] * Float(255)
        let rounded = scaled + Float(0.5)
        return [UInt8](repeating: UInt8(truncatingIfNeeded: signedTruncate(rounded)), count: count)
    }

    private static func pixelCount(width: Int, height: Int, maximumPixels: Int) throws -> Int {
        guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max) else {
            throw Failure.malformedRaster
        }
        let (count, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, maximumPixels > 0, count <= maximumPixels else {
            throw Failure.pixelLimitExceeded
        }
        return count
    }

    private static func checkOrigin(x: Int, y: Int, width: Int, height: Int) throws {
        // Native rectangle endpoints and integer coordinate additions are Int32.
        guard x >= Int(Int32.min), y >= Int(Int32.min),
              x <= Int(Int32.max) - width, y <= Int(Int32.max) - height else {
            throw Failure.malformedRaster
        }
    }

    private static func coordinate(origin: Int, offset: Int, start: Float, sampling: Sampling) -> Float {
        // Linear subtracts start from rectangle origin before adding local offset;
        // per-pixel requests instead subtract start from the absolute coordinate.
        if sampling == .individualPixels {
            let delta = Float(origin + offset) - start
            return delta + Float(0)
        }
        let delta = Float(origin) - start
        return delta + Float(offset)
    }

    private static func payload(_ data: Data, byteCount: Int) throws -> [UInt32] {
        guard data.count == byteCount else { throw Failure.malformedRaster }
        // Array handles sliced/unaligned Data without assuming a zero startIndex.
        let bytes = Array(data)
        return stride(from: 0, to: byteCount, by: 4).map { offset in
            UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
                | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
        }
    }

    private static func finiteFloats(_ words: [UInt32], count: Int) throws -> [Float] {
        let values = words.prefix(count).map { Float(bitPattern: $0) }
        guard values.allSatisfy({ $0.isFinite }) else { throw Failure.malformedRaster }
        return values
    }

    // ARM FCVTZS/FCVTZU saturate out-of-range values and return zero for NaN;
    // Swift's checked Float-to-integer initializer would trap instead.
    private static func signedTruncate(_ value: Float) -> Int32 {
        if value.isNaN { return 0 }
        if value >= 2147483648 { return .max }
        if value <= -2147483648 { return .min }
        return Int32(value)
    }

    private static func unsignedTruncate(_ value: Float) -> UInt32 {
        if value.isNaN || value <= 0 { return 0 }
        if value >= 4294967296 { return .max }
        return UInt32(value)
    }

    private struct Dither {
        private var first: UInt32
        private var second: UInt32

        init(seed: UInt32, originX: Int, originY: Int) {
            // 0x124c284...340 / 0x124c8ac...968: hash (seed, rectX, rectY)
            // with signed origins reinterpreted as UInt32. bfxil is rotate-left
            // by 15, ror #19 is rotate-left by 13. All integer math wraps at 32b.
            var hash = Self.mix(seed) ^ 0x12345678
            hash = Self.rotateLeft(hash, by: 13) &* 5 &+ 0xe6546b64
            for origin in [originX, originY] {
                hash ^= Self.mix(UInt32(truncatingIfNeeded: origin))
                hash = Self.rotateLeft(hash, by: 13) &* 5 &+ 0xe6546b64
            }
            hash ^= hash >> 16
            hash ^= 3
            hash = hash &* 0x85ebca6b
            hash ^= hash >> 13
            hash = hash &* 0xc2b2ae35
            let high = hash >> 16
            hash ^= high
            first = (hash & 0xfffe) | 1
            second = high | 2
        }

        // 0x124c57c...594 / 0x124c708...720 / 0x124cba8...bc0.
        // Only transition pixels consume noise; state persists across rows.
        mutating func quantize(_ fixedCoverage: Float) -> UInt8 {
            first = (first & 0xffff) &* 18000 &+ (first >> 16)
            second = (second & 0xffff) &* 30903 &+ (second >> 16)
            let noise = (first ^ second) & 0xff
            let fixed = NativeParametricMaskRasterizer.unsignedTruncate(fixedCoverage)
            return UInt8(truncatingIfNeeded: (fixed &+ noise) >> 8)
        }

        private static func mix(_ word: UInt32) -> UInt32 {
            rotateLeft(word &* 0xcc9e2d51, by: 15) &* 0x1b873593
        }

        private static func rotateLeft(_ word: UInt32, by shift: UInt32) -> UInt32 {
            (word << shift) | (word >> (32 - shift))
        }
    }
}
