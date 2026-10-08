/// Independent resampling stages used by CRefineMask (0x1291a70).
/// Implements the inspected scalar/reference graph, not the ICPP dispatcher.
/// The opt-in NativeMaskRefineResamplingOracleTests validate all output bits in
/// 350 Float/RGB16 resize cases (74,548 scalar elements) against the original
/// ICPP wrappers, arm64 ImageCore UUID DFACE8CC-189A-3559-BF5B-A7A652FFCBBB.
/// Observed ICPP dispatch mask at 0x20cafe8: 0x30000000000000 (not the separate
/// Refine helper global at 0x20cad80). Coverage includes identity, exact half-size,
/// odd direct scales 2/4/8, halo upsampling, tails 1...33 and rounding order.
/// Other CPU masks/AVX branches remain unvalidated; this is not universal parity.
public enum NativeMaskRefineResampling {
    public enum Failure: Error, Equatable {
        case invalidGeometry
        case sourceOutOfBounds
        case outputTooLarge
    }

    /// A resource limit, not a native resampling rule; counts scalar elements.
    public static let maximumOutputElements = 64 * 1024 * 1024

    /// Returns a packed Float plane. Stride and offset count Float elements;
    /// offset points at the nominal source region's top-left pixel.
    /// Halo belongs to the allocation, not the nominal width/height: taps may
    /// have negative local coordinates. No border clamp or border synthesis is
    /// performed. Every tap (even one with zero weight) must be in `source`.
    /// The caller is responsible for the physical halo's row layout/content.
    /// Non-finite samples follow Float arithmetic; identity copies preserve bits.
    public static func resizeFloat(
        _ source: [Float],
        sourceWidth: Int, sourceHeight: Int, sourceStride: Int, sourceOffset: Int,
        destinationWidth: Int, destinationHeight: Int
    ) throws -> [Float] {
        let geometry = try Geometry(
            count: source.count, width: sourceWidth, height: sourceHeight,
            stride: sourceStride, offset: sourceOffset, channels: 1,
            destinationWidth: destinationWidth, destinationHeight: destinationHeight
        )
        if geometry.isIdentity {
            return copy(source, geometry: geometry)
        }
        if geometry.isHalfSize {
            // DownSampleX2_REF<float> 0x691ca4, also the inspected SIMD4 graph.
            var output = [Float](repeating: 0, count: geometry.outputCount)
            for y in 0..<destinationHeight {
                for x in 0..<destinationWidth {
                    let index = sourceOffset + (2 * y) * sourceStride + 2 * x
                    let top = source[index] + source[index + 1]
                    let bottom = source[index + sourceStride] + source[index + sourceStride + 1]
                    let sum = top + bottom
                    output[y * destinationWidth + x] = sum * Float(0.25)
                }
            }
            return output
        }
        let plan = try Plan(geometry: geometry, count: source.count)
        var output = [Float](repeating: 0, count: geometry.outputCount)
        for y in 0..<destinationHeight {
            let row = sourceOffset + plan.rows[y].lower * sourceStride
            for x in 0..<destinationWidth {
                let index = row + plan.columns[x].lower
                output[y * destinationWidth + x] = interpolate(
                    source[index], source[index + 1],
                    source[index + sourceStride], source[index + sourceStride + 1],
                    x: plan.columns[x].fraction, y: plan.rows[y].fraction
                )
            }
        }
        return output
    }

    /// Returns packed interleaved RGB16. Stride and offset count UInt16 elements
    /// (not bytes or pixels); width/height count pixels. Halo/bounds semantics
    /// match resizeFloat. General interpolation converts taps to Float, rounds
    /// only the final value to nearest with ties away from zero, and never clamps.
    public static func resizeRGB16(
        _ source: [UInt16],
        sourceWidth: Int, sourceHeight: Int, sourceStride: Int, sourceOffset: Int,
        destinationWidth: Int, destinationHeight: Int
    ) throws -> [UInt16] {
        let geometry = try Geometry(
            count: source.count, width: sourceWidth, height: sourceHeight,
            stride: sourceStride, offset: sourceOffset, channels: 3,
            destinationWidth: destinationWidth, destinationHeight: destinationHeight
        )
        if geometry.isIdentity {
            return copy(source, geometry: geometry)
        }
        if geometry.isHalfSize {
            // DownSampleX2_REF<ushort> 0x69151c: widened integer sum, +2, >>2.
            var output = [UInt16](repeating: 0, count: geometry.outputCount)
            for y in 0..<destinationHeight {
                for x in 0..<destinationWidth {
                    let index = sourceOffset + (2 * y) * sourceStride + 6 * x
                    for channel in 0..<3 {
                        let a = UInt32(source[index + channel])
                        let b = UInt32(source[index + 3 + channel])
                        let c = UInt32(source[index + sourceStride + channel])
                        let d = UInt32(source[index + sourceStride + 3 + channel])
                        output[(y * destinationWidth + x) * 3 + channel] = UInt16((a + b + c + d + 2) >> 2)
                    }
                }
            }
            return output
        }
        let plan = try Plan(geometry: geometry, count: source.count)
        var output = [UInt16](repeating: 0, count: geometry.outputCount)
        for y in 0..<destinationHeight {
            let row = sourceOffset + plan.rows[y].lower * sourceStride
            for x in 0..<destinationWidth {
                let index = row + plan.columns[x].lower * 3
                for channel in 0..<3 {
                    let value = interpolate(
                        Float(source[index + channel]), Float(source[index + 3 + channel]),
                        Float(source[index + sourceStride + channel]),
                        Float(source[index + sourceStride + 3 + channel]),
                        x: plan.columns[x].fraction, y: plan.rows[y].fraction
                    )
                    output[(y * destinationWidth + x) * 3 + channel] = UInt16(value.rounded(.toNearestOrAwayFromZero))
                }
            }
        }
        return output
    }

    private static func interpolate(_ a: Float, _ b: Float, _ c: Float, _ d: Float, x: Float, y: Float) -> Float {
        // Bilinear_C1R_BASE0<float> 0x68facc / C3R_BASE0<ushort> 0x6944c8:
        // horizontal first, separate Float products and sums, no FMA.
        let complementX: Float = 1 - x
        let complementY: Float = 1 - y
        let topLeft = a * complementX
        let topRight = b * x
        let top = topLeft + topRight
        let bottomLeft = c * complementX
        let bottomRight = d * x
        let bottom = bottomLeft + bottomRight
        let upper = top * complementY
        let lower = bottom * y
        return upper + lower
    }

    private struct Tap {
        let lower: Int
        let fraction: Float
    }

    private struct Plan {
        let columns: [Tap]
        let rows: [Tap]

        init(geometry: Geometry, count: Int) throws {
            columns = try Self.axis(source: geometry.width, destination: geometry.destinationWidth)
            rows = try Self.axis(source: geometry.height, destination: geometry.destinationHeight)
            // Positive strides and monotone axes make these allocation extrema
            // sufficient to preflight all four taps before sampling any pixels.
            try geometry.checkBounds(
                minimumX: columns[0].lower, minimumY: rows[0].lower,
                maximumX: try checkedAdd(columns[columns.count - 1].lower, 1),
                maximumY: try checkedAdd(rows[rows.count - 1].lower, 1), count: count
            )
        }

        private static func axis(source: Int, destination: Int) throws -> [Tap] {
            // Native wrappers 0x61e214 / 0x61eb88 first form dst/src in Double.
            // Do not replace this graph with (j+0.5)*src/dst-0.5 or Float coords.
            let factor = Double(destination) / Double(source)
            let step = 1.0 / factor
            let half = 0.5 / factor
            let centered = half + (-0.5)
            let origin = centered + 0.0
            return try (0..<destination).map { index in
                let distance = Double(index) * step
                let coordinate = origin + distance
                let floored = coordinate.rounded(.down)
                guard let lower = Int(exactly: floored) else { throw Failure.invalidGeometry }
                return Tap(lower: lower, fraction: Float(coordinate - floored))
            }
        }
    }

    private struct Geometry {
        let width: Int
        let height: Int
        let stride: Int
        let offset: Int
        let channels: Int
        let destinationWidth: Int
        let destinationHeight: Int
        let outputCount: Int

        var isIdentity: Bool { width == destinationWidth && height == destinationHeight }
        var isHalfSize: Bool {
            width.isMultiple(of: 2) && height.isMultiple(of: 2)
                && width / 2 == destinationWidth && height / 2 == destinationHeight
        }

        init(count: Int, width: Int, height: Int, stride: Int, offset: Int, channels: Int,
             destinationWidth: Int, destinationHeight: Int) throws {
            guard width > 0, height > 0, destinationWidth > 0, destinationHeight > 0, offset >= 0 else {
                throw Failure.invalidGeometry
            }
            let rowSize = try checkedMultiply(width, channels)
            guard stride >= rowSize else { throw Failure.invalidGeometry }
            self.width = width
            self.height = height
            self.stride = stride
            self.offset = offset
            self.channels = channels
            self.destinationWidth = destinationWidth
            self.destinationHeight = destinationHeight
            outputCount = try checkedMultiply(try checkedMultiply(destinationWidth, destinationHeight), channels)
            guard outputCount <= maximumOutputElements else { throw Failure.outputTooLarge }
            try checkBounds(minimumX: 0, minimumY: 0, maximumX: width - 1, maximumY: height - 1, count: count)
        }

        func checkBounds(minimumX: Int, minimumY: Int, maximumX: Int, maximumY: Int, count: Int) throws {
            let first = try address(x: minimumX, y: minimumY)
            let last = try checkedAdd(address(x: maximumX, y: maximumY), channels - 1)
            guard first >= 0, last < count else { throw Failure.sourceOutOfBounds }
        }

        private func address(x: Int, y: Int) throws -> Int {
            try checkedAdd(checkedAdd(offset, checkedMultiply(y, stride)), checkedMultiply(x, channels))
        }
    }

    private static func copy<Element>(_ source: [Element], geometry: Geometry) -> [Element] {
        var output: [Element] = []
        output.reserveCapacity(geometry.outputCount)
        let rowSize = geometry.width * geometry.channels
        for y in 0..<geometry.height {
            let start = geometry.offset + y * geometry.stride
            output.append(contentsOf: source[start..<(start + rowSize)])
        }
        return output
    }

    private static func checkedAdd(_ lhs: Int, _ rhs: Int) throws -> Int {
        let result = lhs.addingReportingOverflow(rhs)
        guard !result.overflow else { throw Failure.invalidGeometry }
        return result.partialValue
    }

    private static func checkedMultiply(_ lhs: Int, _ rhs: Int) throws -> Int {
        let result = lhs.multipliedReportingOverflow(by: rhs)
        guard !result.overflow else { throw Failure.invalidGeometry }
        return result.partialValue
    }
}
