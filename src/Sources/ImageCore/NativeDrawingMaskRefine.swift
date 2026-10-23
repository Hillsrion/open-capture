/// Independent RGB16/Gray8 Refine raster stage. No native framework is loaded.
/// Guide pixels must come from the caller's frozen, full-resolution RGB render.
public enum NativeDrawingMaskRefine {
    public enum Failure: Error, Equatable {
        case invalidGeometry
        case invalidGuide
        case invalidRadius
        case invalidEpsilon
    }

    public static func refine(
        _ raster: NativeMaskArchive.Raster, guideRGB16: [UInt16], radius: Float
    ) throws -> NativeMaskArchive.Raster {
        try refine(raster, guideRGB16: guideRGB16, radius: radius, drawing: false)
    }

    /// Flattened Gray8 CDrawBuf path: full-sized edge tiles and sparse mask borders.
    /// The static raster entry above intentionally retains its distinct contract.
    /// TODO(original formats): evaluate procedural/compound/face-mask nodes and
    /// preserve Gray16/Float precision when those semantic inputs are supported.
    public static func refineDrawing(
        _ raster: NativeMaskArchive.Raster, guideRGB16: [UInt16], radius: Float
    ) throws -> NativeMaskArchive.Raster {
        try refine(raster, guideRGB16: guideRGB16, radius: radius, drawing: true)
    }

    /// Luma Range uses the same native drawing Refine stage but supplies its own
    /// noise epsilon and disables the ordinary tool's square-root guide mapping.
    /// Epsilon is the native parameter (standard deviation); fit uses its square.
    public static func refineDrawing(
        _ raster: NativeMaskArchive.Raster, guideRGB16: [UInt16], radius: Float,
        epsilon: Float, squareRootGuide: Bool
    ) throws -> NativeMaskArchive.Raster {
        try refine(raster, guideRGB16: guideRGB16, radius: radius, drawing: true,
                   epsilon: epsilon, squareRootGuide: squareRootGuide)
    }

    private static func refine(
        _ raster: NativeMaskArchive.Raster, guideRGB16: [UInt16], radius: Float, drawing: Bool,
        epsilon: Float = 32, squareRootGuide: Bool = true
    ) throws -> NativeMaskArchive.Raster {
        // Resource bounds are independent of native tile geometry; do not reject
        // ordinary camera images merely because a dimension exceeds 4096.
        guard (1...16384).contains(raster.width), (1...16384).contains(raster.height),
              raster.width * raster.height <= 64 * 1024 * 1024,
              raster.pixels.count == raster.width * raster.height else { throw Failure.invalidGeometry }
        guard let plan = NativeMaskRefinePlan(radius: radius) else { throw Failure.invalidRadius }
        let squaredEpsilon = epsilon * epsilon
        guard epsilon.isFinite, epsilon >= 0, squaredEpsilon.isFinite else { throw Failure.invalidEpsilon }
        if plan.radius == 0 { return raster }
        guard guideRGB16.count == raster.pixels.count * 3 else { throw Failure.invalidGuide }
        // A uniform nonzero document is NOT a constant sparse window when a
        // large halo crosses both reflections and reaches implicit zero pixels.
        if raster.pixels.allSatisfy({ $0 == raster.pixels[0] }), !drawing || raster.pixels[0] == 0 { return raster }
        let guide = squareRootGuide ? guideRGB16.map { channel in
            UInt16((Float(channel) * Float(bitPattern: 0x477fff00)).squareRoot())
        } : guideRGB16
        // TODO(original sparse traversal): retain native 64x64 block indices and
        // BoundRect scheduling when the model is sparse. Dense constant-window
        // scans reproduce pixels, not the original storage/parallel performance.
        var result = raster.pixels
        for originY in stride(from: 0, to: raster.height, by: plan.tileSize) {
            for originX in stride(from: 0, to: raster.width, by: plan.tileSize) {
                // CDrawBuf's worker tests the entire preparation window before
                // shrinking its valid region (0x1268130...0x12681f8). Copying a
                // constant window avoids guide processing/fit, including all
                // empty tiles outside the sparse mask's expanded BoundRect.
                if drawing, isConstantDrawingWindow(raster, originX: originX, originY: originY, plan: plan) {
                    continue
                }
                let width = min(plan.tileSize, raster.width - originX)
                let height = min(plan.tileSize, raster.height - originY)
                let tile = try refineTile(raster, guide: guide, originX: originX, originY: originY,
                                          width: drawing ? plan.tileSize : width,
                                          height: drawing ? plan.tileSize : height, plan: plan, drawing: drawing,
                                          squaredEpsilon: squaredEpsilon)
                let tileStride = drawing ? plan.tileSize : width
                for y in 0..<height {
                    result.replaceSubrange(((y + originY) * raster.width + originX)..<((y + originY) * raster.width + originX + width),
                                           with: tile[(y * tileStride)..<(y * tileStride + width)])
                }
            }
        }
        return .init(width: raster.width, height: raster.height, pixels: result)
    }

    private static func refineTile(
        _ raster: NativeMaskArchive.Raster, guide: [UInt16], originX: Int, originY: Int,
        width: Int, height: Int, plan: NativeMaskRefinePlan, drawing: Bool, squaredEpsilon: Float
    ) throws -> [UInt8] {
        let scale = plan.downsample
        let radius = (plan.radius + scale - 1) / scale
        let halo = plan.processingHalo
        let stride = width + 2 * halo, rows = height + 2 * halo
        var rgb = [UInt16](repeating: 0, count: stride * rows * 3)
        var mask = [Float](repeating: 0, count: stride * rows)
        for y in 0..<rows {
            for x in 0..<stride {
                let sourceX = reflected(originX + x - halo, length: raster.width)
                let sourceY = reflected(originY + y - halo, length: raster.height)
                let source = sourceY * raster.width + sourceX
                let destination = y * stride + x
                if drawing {
                    // GetRectReflectedLocked: one mirror, then GetRectLocked's
                    // implicit zero outside the document. Guide CopyBorder has
                    // a different rule: mirror once, then clamp (0x1268238).
                    let maskX = reflectedOnce(originX + x - halo, length: raster.width)
                    let maskY = reflectedOnce(originY + y - halo, length: raster.height)
                    if (0..<raster.width).contains(maskX), (0..<raster.height).contains(maskY) {
                        mask[destination] = Float(raster.pixels[maskY * raster.width + maskX])
                    }
                } else {
                    mask[destination] = Float(raster.pixels[source])
                }
                for channel in 0..<3 { rgb[destination * 3 + channel] = guide[source * 3 + channel] }
            }
        }
        let baseOrigin = scale == 1 ? 0 : scale
        var momentWidth = stride, momentHeight = rows
        if scale > 1 {
            let sourceWidth = stride - 2 * scale, sourceHeight = rows - 2 * scale
            momentWidth = sourceWidth / scale
            momentHeight = sourceHeight / scale
            rgb = try NativeMaskRefineResampling.resizeRGB16(
                rgb, sourceWidth: sourceWidth, sourceHeight: sourceHeight,
                sourceStride: stride * 3, sourceOffset: scale * (stride + 1) * 3,
                destinationWidth: momentWidth, destinationHeight: momentHeight)
            mask = try NativeMaskRefineResampling.resizeFloat(
                mask, sourceWidth: sourceWidth, sourceHeight: sourceHeight,
                sourceStride: stride, sourceOffset: scale * (stride + 1),
                destinationWidth: momentWidth, destinationHeight: momentHeight)
        }
        // Five full-size Float buffers hold means, coefficients and scratch;
        // the nine product moments have reduced strides/origin (1,1).
        let productStride = scale == 1 ? stride : stride / scale
        let productRows = scale == 1 ? rows : rows / scale
        let productOrigin = scale == 1 ? 0 : 1
        let physicalStrides = (0..<13).map { $0 < 4 ? stride : productStride }
        let physicalOrigins = (0..<13).map { $0 < 4 ? baseOrigin : productOrigin }
        let fullCount = stride * rows, productCount = productStride * productRows
        // Native planes share ONE allocation. Their base addresses need not be
        // 16-byte aligned when a physical plane has an odd sample count.
        // Downsampling writes P into the fifth full-size plane and swaps it
        // with the original P scratch (0x1291fc8..0x1291fd0).
        let maskBase = (scale == 1 ? 3 : 4) * fullCount
        let planeBases = (0..<13).map { $0 < 3 ? $0 * fullCount : $0 == 3 ? maskBase : 5 * fullCount + ($0 - 4) * productCount }
        let scratchBase = (scale == 1 ? 4 : 3) * fullCount
        let upperScratchBase = 5 * fullCount + 9 * productCount
        var moments = (0..<13).map { field in
            [Float](repeating: 0, count: physicalStrides[field] * (field < 4 ? rows : productRows))
        }
        for y in 0..<momentHeight {
            for x in 0..<momentWidth {
                let source = y * momentWidth + x
                let r = Float(rgb[source * 3]), g = Float(rgb[source * 3 + 1]), b = Float(rgb[source * 3 + 2])
                let p = mask[source]
                let values = [r, g, b, p, r * r, g * g, b * b, r * g, r * b, g * b, r * p, g * p, b * p]
                for field in moments.indices {
                    let origin = physicalOrigins[field]
                    moments[field][(y + origin) * physicalStrides[field] + x + origin] = values[field]
                }
            }
        }
        let fitWidth = momentWidth - 2 * radius, fitHeight = momentHeight - 2 * radius
        let fitOrigin = baseOrigin + radius
        let fitOffset = fitOrigin * (stride + 1)
        let fractionalRadius = Float(plan.radius) / Float(scale)
        let isFractional = scale > 1 && abs(Float(radius) - fractionalRadius) > Float(bitPattern: 0x358637bd)
        let filterRadius = isFractional ? fractionalRadius : Float(radius)
        for field in moments.indices {
            let sourceStride = physicalStrides[field]
            let sourceOrigin = physicalOrigins[field] + radius
            // Integer filters rotate outputs into the previous buffer. Fractional
            // filters always use the full-size scratch before blending in place.
            let destinationField = max(0, field - 1)
            let reducedScratch = !isFractional && field == 4
            let destinationStride = reducedScratch ? productStride : isFractional || field == 0 ? stride : physicalStrides[destinationField]
            let destinationOrigin = (reducedScratch ? productOrigin : isFractional || field == 0 ? baseOrigin : physicalOrigins[destinationField]) + radius
            let destinationBase = reducedScratch ? upperScratchBase : isFractional || field == 0 ? scratchBase : planeBases[destinationField]
            let upperOrigin = productOrigin + radius
            moments[field] = try NativeMaskRefineSpatial.box(
                moments[field], width: fitWidth, height: fitHeight, radius: filterRadius,
                stride: sourceStride, offset: sourceOrigin * (sourceStride + 1),
                destinationAlignment: (destinationBase + destinationOrigin * (destinationStride + 1)) % 4,
                upperDestinationAlignment: (upperScratchBase + upperOrigin * (productStride + 1)) % 4)
        }
        var coefficients = [[Float]](repeating: [Float](repeating: 0, count: stride * rows), count: 4)
        for y in 0..<fitHeight {
            for x in 0..<fitWidth {
                let index = y * fitWidth + x
                let m = moments.map { $0[index] }
                let a = try NativeMaskRefineCoefficients.fit(.init(
                    meanRed: m[0], meanGreen: m[1], meanBlue: m[2], meanMask: m[3],
                    meanRedRed: m[4], meanGreenGreen: m[5], meanBlueBlue: m[6],
                    meanRedGreen: m[7], meanRedBlue: m[8], meanGreenBlue: m[9],
                    meanRedMask: m[10], meanGreenMask: m[11], meanBlueMask: m[12]), epsilon: squaredEpsilon)
                let destination = fitOffset + y * stride + x
                coefficients[0][destination] = a.red
                coefficients[1][destination] = a.green
                coefficients[2][destination] = a.blue
                coefficients[3][destination] = a.intercept
            }
        }
        let filteredWidth = momentWidth - 4 * radius, filteredHeight = momentHeight - 4 * radius
        let outputOrigin = baseOrigin + 2 * radius
        let outputOffset = outputOrigin * (stride + 1)
        // After the first integer rotation, the remaining full-size P buffer
        // becomes scratch for pass two; outputs rotate P,R,scratch,G in turn.
        let secondDestinationBases = [maskBase, scratchBase, 0, fullCount]
        for field in coefficients.indices {
            let filtered = try NativeMaskRefineSpatial.box(coefficients[field], width: filteredWidth, height: filteredHeight,
                                                           radius: filterRadius, stride: stride, offset: outputOffset,
                                                           destinationAlignment: ((isFractional ? scratchBase : secondDestinationBases[field]) + outputOffset) % 4,
                                                           upperDestinationAlignment: (upperScratchBase + (productOrigin + 2 * radius) * (productStride + 1)) % 4)
            if scale == 1 {
                coefficients[field] = filtered
            } else {
                var physical = [Float](repeating: 0, count: stride * rows)
                for y in 0..<filteredHeight {
                    let destination = outputOffset + y * stride
                    physical.replaceSubrange(destination..<(destination + filteredWidth),
                                             with: filtered[(y * filteredWidth)..<((y + 1) * filteredWidth)])
                }
                let upscaledWidth = width + 2 * scale, upscaledHeight = height + 2 * scale
                let upscaled = try NativeMaskRefineResampling.resizeFloat(
                    physical, sourceWidth: filteredWidth - 2, sourceHeight: filteredHeight - 2,
                    sourceStride: stride, sourceOffset: (outputOrigin + 1) * (stride + 1),
                    destinationWidth: upscaledWidth, destinationHeight: upscaledHeight)
                coefficients[field] = (0..<height).flatMap { y in
                    Array(upscaled[((y + scale) * upscaledWidth + scale)..<((y + scale) * upscaledWidth + scale + width)])
                }
            }
        }
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                let source = reflected(originY + y, length: raster.height) * raster.width
                    + reflected(originX + x, length: raster.width)
                pixels[index] = try NativeMaskRefineCoefficients.reconstruct(
                    .init(red: coefficients[0][index], green: coefficients[1][index],
                          blue: coefficients[2][index], intercept: coefficients[3][index]),
                    red: Float(guide[source * 3]), green: Float(guide[source * 3 + 1]), blue: Float(guide[source * 3 + 2]))
            }
        }
        return pixels
    }

    /// ICPP CopyBorder(Mirror): one reflection, then clamp; NOT periodic mirror.
    private static func reflected(_ coordinate: Int, length: Int) -> Int {
        min(max(reflectedOnce(coordinate, length: length), 0), length - 1)
    }

    private static func reflectedOnce(_ coordinate: Int, length: Int) -> Int {
        coordinate < 0 ? -coordinate : coordinate >= length ? 2 * length - 2 - coordinate : coordinate
    }

    private static func isConstantDrawingWindow(
        _ raster: NativeMaskArchive.Raster, originX: Int, originY: Int, plan: NativeMaskRefinePlan
    ) -> Bool {
        let halo = plan.preparationHalo
        let size = plan.tileSize + 2 * halo
        var first: UInt8?
        for row in 0..<size {
            let y = reflectedOnce(originY + row - halo, length: raster.height)
            for column in 0..<size {
                let x = reflectedOnce(originX + column - halo, length: raster.width)
                let value = (0..<raster.width).contains(x) && (0..<raster.height).contains(y)
                    ? raster.pixels[y * raster.width + x] : 0
                if let first, value != first { return false }
                first = value
            }
        }
        return true
    }

    // MaskRefineGuideRenderer supplies the recovered type-20 contract. Its
    // native RAW/CFA/ICC parity remains separate from these RGB raster APIs.
}
