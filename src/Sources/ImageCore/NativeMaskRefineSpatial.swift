/// Independent Float32 box stages used by CRefineMask. The caller supplies the
/// halo explicitly: this filter must not invent a border or normalize RGB.
public enum NativeMaskRefineSpatial {
    public enum Failure: Error, Equatable {
        case invalidGeometry
        case invalidRadius
        case nonFiniteInput
        case nonFiniteResult
    }

    /// Packed plane with ceil(radius) samples of halo on all four sides.
    /// Returns only the width*height valid region; the input is unchanged.
    public static func box(
        _ padded: [Float], width: Int, height: Int, radius: Float
    ) throws -> [Float] {
        guard radius.isFinite, (0...64).contains(radius) else { throw Failure.invalidRadius }
        guard (1...4096).contains(width), (1...4096).contains(height) else {
            throw Failure.invalidGeometry
        }
        let halo = Int(radius.rounded(.up))
        let stride = width + 2 * halo
        guard padded.count == stride * (height + 2 * halo) else { throw Failure.invalidGeometry }
        return try box(padded, width: width, height: height, radius: radius,
                       stride: stride, offset: halo * (stride + 1))
    }

    /// Physical stride/origin are retained between the two Refine passes. They
    /// select the native 3x3 branch and seed alignment, even for identical pixels.
    public static func box(
        _ padded: [Float], width: Int, height: Int, radius: Float, stride: Int, offset: Int,
        destinationAlignment: Int? = nil, upperDestinationAlignment: Int? = nil
    ) throws -> [Float] {
        guard radius.isFinite, (0...64).contains(radius) else { throw Failure.invalidRadius }
        guard (1...4096).contains(width), (1...4096).contains(height),
              (1...8192).contains(stride), offset >= 0, offset < padded.count else {
            throw Failure.invalidGeometry
        }
        let halo = Int(radius.rounded(.up))
        let x = offset % stride, y = offset / stride
        guard x >= halo, x + width + halo <= stride, y >= halo,
              (y + height + halo - 1) * stride + x + width + halo <= padded.count else {
            throw Failure.invalidGeometry
        }
        guard padded.allSatisfy({ $0.isFinite }) else { throw Failure.nonFiniteInput }
        let alignment = destinationAlignment ?? offset % 4
        let upperAlignment = upperDestinationAlignment ?? alignment
        guard (0..<4).contains(alignment), (0..<4).contains(upperAlignment) else { throw Failure.invalidGeometry }
        let lower = Int(radius.rounded(.down))
        let fraction = radius - Float(lower)
        var result = try integerBox(padded, width: width, height: height, stride: stride, offset: offset,
                                   destinationAlignment: alignment, radius: lower)
        // FilterFractionalBox_32f_C1IR (0x128bf5c) tests the FLOOR distance,
        // not the nearest integer. A near-ceiling radius still takes two passes.
        if fraction >= Float(bitPattern: 0x358637bd) {
            let upper = try integerBox(padded, width: width, height: height, stride: stride, offset: offset,
                                       destinationAlignment: upperAlignment, radius: lower + 1)
            let complement: Float = 1 - fraction
            for index in result.indices {
                result[index] = (complement * result[index]) + (fraction * upper[index])
            }
        }
        guard result.allSatisfy({ $0.isFinite }) else { throw Failure.nonFiniteResult }
        return result
    }

    private static func integerBox(
        _ plane: [Float], width: Int, height: Int, stride: Int, offset: Int, destinationAlignment: Int, radius: Int
    ) throws -> [Float] {
        func sample(_ x: Int, _ y: Int) -> Float { plane[offset + y * stride + x] }
        var output = [Float](repeating: 0, count: width * height)
        if radius == 0 {
            for y in 0..<height {
                for x in 0..<width { output[y * width + x] = sample(x, y) }
            }
            return output
        }
        let diameter = 2 * radius + 1
        let area = Float(diameter * diameter)
        let reciprocal: Float = 1 / area
        // ICPP selects REF for widths below four. It divides a row-major sum,
        // rather than multiplying a reciprocal as the native SIMD branch does.
        if width < 4 {
            for y in 0..<height {
                for x in 0..<width {
                    var sum: Float = 0
                    for dy in -radius...radius {
                        for dx in -radius...radius { sum += sample(x + dx, y + dy) }
                    }
                    output[y * width + x] = sum / area
                }
            }
            return output
        }
        if radius == 1 && stride * MemoryLayout<Float>.size < 2048 {
            // The small-stride 3x3 SIMD kernel processes four rows together.
            // Alternating associations and its single-row tail affect Float bits.
            let groupedHeight = height / 4 * 4
            for y in 0..<height {
                for x in 0..<width {
                    func row(_ yy: Int) -> Float {
                        (sample(x - 1, yy) + sample(x, yy)) + sample(x + 1, yy)
                    }
                    let top = row(y - 1), middle = row(y), bottom = row(y + 1)
                    let sum = y < groupedHeight && y % 2 == 1
                        ? (top + middle) + bottom : top + (middle + bottom)
                    output[y * width + x] = sum * reciprocal
                }
            }
            return output
        }
        if radius >= 5 && (width < 8 || height < 4) {
            // FilterBox_BASE (0x63d258): accumulate all but the final row/column,
            // then add/output/subtract. Combining the add/subtract changes bits.
            var columns = [Float](repeating: 0, count: width + 2 * radius)
            for y in -radius..<radius {
                for column in columns.indices { columns[column] += sample(column - radius, y) }
            }
            for y in 0..<height {
                for column in columns.indices { columns[column] += sample(column - radius, y + radius) }
                var sum: Float = 0
                for column in 0..<(2 * radius) { sum += columns[column] }
                for x in 0..<width {
                    sum += columns[x + 2 * radius]
                    output[y * width + x] = sum * reciprocal
                    sum -= columns[x]
                }
                for column in columns.indices { columns[column] -= sample(column - radius, y - radius) }
            }
            return output
        }
        let stripes = radius < 5 ? 2 : 4
        let stripeHeight = (height + stripes - 1) / stripes
        var columns = [Float](repeating: 0, count: width + 2 * radius)
        // The general SIMD kernel writes four fresh windows, then seeds its
        // horizontal recurrence from the last aligned output / reciprocal. This
        // quantize/unscale step must not be replaced by retaining the exact sum.
        let prefix = 4 - destinationAlignment
        let unscale: Float = 1 / reciprocal
        for y in 0..<height {
            if y % stripeHeight == 0 {
                for column in columns.indices {
                    let x = column - radius
                    var sum = sample(x, y - radius)
                    for yy in (y - radius + 1)...(y + radius) { sum += sample(x, yy) }
                    columns[column] = sum
                }
            } else {
                for column in columns.indices {
                    let x = column - radius
                    let delta = sample(x, y + radius) - sample(x, y - radius - 1)
                    columns[column] = delta + columns[column]
                }
            }
            var horizontal: Float = 0
            for x in 0..<width {
                if radius < 5 || x < prefix {
                    horizontal = columns[x]
                    for offset in 1..<diameter { horizontal += columns[x + offset] }
                } else {
                    let delta = columns[x + 2 * radius] - columns[x - 1]
                    horizontal += delta
                }
                let value = horizontal * reciprocal
                output[y * width + x] = value
                if radius >= 5 && x == prefix - 1 { horizontal = value * unscale }
            }
        }
        return output
    }

    // TODO(original CPU dispatch): this finite scalar reconstruction reproduces
    // the measured arm64 f32x4/default-CPU branch. Add independent vectorization
    // only with bitwise regression tests; do not call the proprietary library.
}
