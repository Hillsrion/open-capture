import Foundation

public extension NativeMaskArchive.ProceduralParameters {
    /// CDrawBuf::Rasterize coverage, evaluated in independent native 512x512
    /// requests. Unlike raster(), this models conversion to a drawing, not preview.
    func rasterized(
        width: Int, height: Int, maximumPixels: Int = 64 * 1024 * 1024
    ) throws -> NativeMaskArchive.Raster {
        try NativeMaskRasterization.rasterized(self, width: width, height: height, maximumPixels: maximumPixels)
    }
}

/// BoundRect/request-scheduling port; drawing storage is deliberately separate.
/// Native Rasterize interop verifies frozen procedural inputs, signed/tightened
/// linear bounds, seeded requests and 511/512/513 edges, not just preview goldens.
enum NativeMaskRasterization {
    private typealias Failure = NativeMaskArchive.RasterError
    private static let edge = 512
    private static let scratchPixels = edge * edge

    struct Bounds: Equatable {
        var left: Int
        var right: Int
        var top: Int
        var bottom: Int
    }

    static func rasterized(
        _ parameters: NativeMaskArchive.ProceduralParameters,
        width: Int, height: Int, maximumPixels: Int
    ) throws -> NativeMaskArchive.Raster {
        guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max) else {
            throw Failure.malformedRaster
        }
        let (count, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, maximumPixels > 0, count <= maximumPixels else {
            throw Failure.pixelLimitExceeded
        }
        guard let bounds = try workBounds(for: parameters, width: width, height: height) else {
            return .init(width: width, height: height, pixels: [UInt8](repeating: 0, count: count))
        }

        // 0x12585b8..60c clips BoundRect again, then schedules ceil(right/512)
        // and ceil(bottom/512), INCLUSIVE. Only wholly off-image requests may
        // be omitted: every request reloads the seed and hashes its own origin.
        let firstX = max(0, bounds.left) / edge
        let firstY = max(0, bounds.top) / edge
        let lastX = min((min(width, bounds.right) + edge - 1) / edge, (width - 1) / edge)
        let lastY = min((min(height, bounds.bottom) + edge - 1) / edge, (height - 1) / edge)
        guard firstX <= lastX, firstY <= lastY else {
            throw Failure.unsupportedRaster
        }
        // Existing evaluators require representable native Int32 rectangle
        // endpoints. Do not overflow the fixed-size request at extreme dimensions.
        if parameters.kind != .constant {
            guard lastX * edge <= Int(Int32.max) - edge,
                  lastY * edge <= Int(Int32.max) - edge else { throw Failure.malformedRaster }
        }

        func request(x: Int, y: Int) throws -> [UInt8] {
            switch parameters.kind {
            case .constant:
                return try NativeParametricMaskRasterizer.constant(
                    parameters: parameters.data, width: edge, height: edge, maximumPixels: scratchPixels)
            case .linear:
                return try NativeParametricMaskRasterizer.linear(
                    parameters: parameters.data, width: edge, height: edge, randomSeed: parameters.randomSeed,
                    originX: x, originY: y, sampling: .rectangle, maximumPixels: scratchPixels)
            case .radial:
                return try NativeParametricMaskRasterizer.radial(
                    parameters: parameters.data, width: edge, height: edge, randomSeed: parameters.randomSeed,
                    originX: x, originY: y, sampling: .rectangle, maximumPixels: scratchPixels)
            }
        }

        // Validate the kernel's derived coefficients before allocating output.
        // The caller's output limit intentionally does not constrain this scratch.
        var scratch = try request(x: firstX * edge, y: firstY * edge)
        var pixels = [UInt8](repeating: 0, count: count)
        for tileY in firstY...lastY {
            let y = tileY * edge
            let rows = min(edge, height - y)
            for tileX in firstX...lastX {
                let x = tileX * edge
                let columns = min(edge, width - x)
                if tileX != firstX || tileY != firstY {
                    scratch = try request(x: x, y: y)
                }
                pixels.withUnsafeMutableBufferPointer { destination in
                    scratch.withUnsafeBufferPointer { source in
                        for row in 0..<rows {
                            destination.baseAddress!.advanced(by: (y + row) * width + x).update(
                                from: source.baseAddress!.advanced(by: row * edge), count: columns)
                        }
                    }
                }
            }
        }
        return .init(width: width, height: height, pixels: pixels)
    }

    /// Procedural branch of CDrawBuf::BoundRect, 0x124a248..0x124a808.
    /// Input dimensions have already been validated by rasterized().
    static func workBounds(
        for parameters: NativeMaskArchive.ProceduralParameters, width: Int, height: Int
    ) throws -> Bounds? {
        let byteCount: Int
        switch parameters.kind {
        case .constant: byteCount = 4
        case .linear: byteCount = 20
        case .radial: byteCount = 32
        }
        guard parameters.data.count == byteCount else { throw Failure.malformedRaster }
        let bytes = Array(parameters.data)
        let floatCount = parameters.kind == .radial ? 7 : byteCount / 4
        let p: [Float] = (0..<floatCount).map { index in
            let offset = index * 4
            let word = UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
                | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
            return Float(bitPattern: word)
        }
        guard p.allSatisfy({ $0.isFinite }) else { throw Failure.malformedRaster }
        let full = Bounds(left: 0, right: width, top: 0, bottom: height)
        switch parameters.kind {
        case .constant:
            // 0x124a2a8..2b0 compares RAW Float32, not wrapped Gray8.
            return p[0] == 0 ? nil : full
        case .radial:
            return full
        case .linear:
            return try linearBounds(p, full: full)
        }
    }

    private static func linearBounds(_ p: [Float], full: Bounds) throws -> Bounds? {
        // 0x124a5b4..5f4: preserve separate Float32 arithmetic, including the
        // reciprocal multiply (not direct component/length division).
        let dx = p[2] - p[0]
        let dy = p[3] - p[1]
        let dxSquared = dx * dx
        let dySquared = dy * dy
        let lengthSquared = dxSquared + dySquared
        guard lengthSquared.isFinite else { throw Failure.unsupportedRaster }
        var ax: Float = 0
        var ay: Float = 0
        if lengthSquared > 0 {
            let reciprocal: Float = 1 / lengthSquared
            ax = dx * reciprocal
            ay = dy * reciprocal
        }
        guard ax.isFinite, ay.isFinite else { throw Failure.unsupportedRaster }

        let left = Float(full.left)
        let right = Float(full.right - 1)
        let top = Float(full.top)
        let bottom = Float(full.bottom - 1)
        let leftDelta = left - p[0]
        let rightDelta = right - p[0]
        let topDelta = top - p[1]
        let bottomDelta = bottom - p[1]
        let leftTerm = leftDelta * ax
        let rightTerm = rightDelta * ax
        let topTerm = topDelta * ay
        let bottomTerm = bottomDelta * ay
        let corners = [leftTerm + topTerm, rightTerm + topTerm,
                       leftTerm + bottomTerm, rightTerm + bottomTerm]
        guard corners.allSatisfy({ $0.isFinite }) else { throw Failure.unsupportedRaster }
        let bits = corners.enumerated().reduce(0) { $1.element > 0 ? $0 | (1 << $1.offset) : $0 }
        guard bits != 0 else { return nil } // Coincident endpoints are EMPTY.
        if bits & 9 == 9 || bits & 6 == 6 { return full }

        var result = full
        let threshold = lengthSquared * Float(bitPattern: 0x38d1b717)
        if dxSquared > threshold {
            // 0x124a6ac..728 uses ay/ax and ORIGINAL top/bottom deltas.
            let slope = ay / ax
            let topProduct = topDelta * slope
            let bottomProduct = bottomDelta * slope
            let topCrossing = p[0] - topProduct
            let bottomCrossing = p[0] - bottomProduct
            guard topCrossing.isFinite, bottomCrossing.isFinite else { throw Failure.unsupportedRaster }
            if bits & 10 == 0 {
                var crossing = left
                if bits & 1 != 0 { crossing = max(crossing, topCrossing) }
                if bits & 4 != 0 { crossing = max(crossing, bottomCrossing) }
                result.right = try integerCrossing(crossing, rounding: .down, increment: 1)
            }
            if bits & 5 == 0 {
                var crossing = right
                if bits & 2 != 0 { crossing = min(crossing, topCrossing) }
                if bits & 8 != 0 { crossing = min(crossing, bottomCrossing) }
                result.left = try integerCrossing(crossing, rounding: .up)
            }
        }
        if dySquared > threshold {
            // 0x124a734..7a8 uses ax/ay and ORIGINAL left/right deltas,
            // not the X bounds just tightened above.
            let slope = ax / ay
            let leftProduct = leftDelta * slope
            let rightProduct = rightDelta * slope
            let leftCrossing = p[1] - leftProduct
            let rightCrossing = p[1] - rightProduct
            guard leftCrossing.isFinite, rightCrossing.isFinite else { throw Failure.unsupportedRaster }
            if bits & 12 == 0 {
                var crossing = top
                if bits & 1 != 0 { crossing = max(crossing, leftCrossing) }
                if bits & 2 != 0 { crossing = max(crossing, rightCrossing) }
                result.bottom = try integerCrossing(crossing, rounding: .down, increment: 1)
            }
            if bits & 3 == 0 {
                var crossing = bottom
                if bits & 4 != 0 { crossing = min(crossing, leftCrossing) }
                if bits & 8 != 0 { crossing = min(crossing, rightCrossing) }
                result.top = try integerCrossing(crossing, rounding: .up)
            }
        }
        return result
    }

    private static func integerCrossing(
        _ value: Float, rounding: FloatingPointRoundingRule, increment: Int = 0
    ) throws -> Int {
        let rounded = Double(value.rounded(rounding))
        // TODO(extreme coordinates): verify saturating FCVTMS/FCVTPS followed
        // by wrapping Int32 +1 with the oracle before accepting those bounds.
        guard rounded.isFinite, rounded >= Double(Int32.min),
              rounded <= Double(Int32.max) - Double(increment) else { throw Failure.unsupportedRaster }
        return Int(rounded) + increment
    }
}
