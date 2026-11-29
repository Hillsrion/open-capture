import Foundation

/// Native automatic Heal source search - the port of
/// `P19::MaskCover::SimpleSourceSearch` (ImageCore 0x1281278) that resolves a
/// mode-101 Heal stroke without an explicit source.
///
/// The algorithm and every constant here are decoded from the disassembly and
/// validated against the shipped binary: an LLDB trace of `ComparePatch`,
/// `SearchLayer`, the spiral store and the final reduction matches this port
/// to six significant digits on the fixtures stored under
/// `Tests/ImageCoreTests/Fixtures/NativeAutoSource`, and the resulting source
/// positions match the frozen goldens `heal-auto-source-dng-golden.ndjson`,
/// `heal-auto-source-textured-dng-golden.ndjson` and, for the two-level
/// pyramid, `heal-auto-source-big-dng-golden.ndjson`. See
/// `src/Tools/NativeMaskReference/NATIVE_AUTO_SOURCE_SEARCH_NOTES.md`.
public enum NativeAutoSourceSearch {
    /// One search position; `extra` is the reused arrow's index, or -1 for
    /// positions that do not reuse an arrow.
    public struct Candidate: Equatable {
        public var x: Int
        public var y: Int
        public var extra: Int

        public init(x: Int, y: Int, extra: Int = -1) {
            self.x = x
            self.y = y
            self.extra = extra
        }
    }

    /// An existing arrow's translation, source minus destination.
    public struct ArrowOffset {
        public var dx: Float
        public var dy: Float
        /// The arrow's zone bbox in layer pixels, `(minX, maxX, minY, maxY)`:
        /// the union of the stroke bboxes recorded in the arrow's zone,
        /// including the new stroke when it joins the zone (the native grows
        /// the zone before the search runs in the un-analysed flow). The
        /// reuse candidate is dropped unless the zone overlaps the new
        /// stroke's box: `minX < strokeRight && maxX > strokeX` and the same
        /// for y (the zone-bbox keep test at 0x1282158..0x12821bc, verified
        /// live - the analysed probe variants carry the sealed clone-only
        /// zone and skip the arrow, the bare variants carry the grown zone).
        /// Nil keeps every arrow (no zone information available).
        public var zone: (minX: Int, maxX: Int, minY: Int, maxY: Int)?

        public init(dx: Float, dy: Float,
                    zone: (minX: Int, maxX: Int, minY: Int, maxY: Int)? = nil) {
            self.dx = dx
            self.dy = dy
            self.zone = zone
        }
    }

    /// The winning arrow, in layer pixels: the source and destination centers.
    public struct Result {
        public var sourceX: Float
        public var sourceY: Float
        public var destinationX: Float
        public var destinationY: Float
        public var score: Float
        /// The index of the reused arrow, or nil when the spiral found the source.
        public var reusedArrow: Int?

        public init(sourceX: Float, sourceY: Float, destinationX: Float, destinationY: Float,
                    score: Float, reusedArrow: Int?) {
            self.sourceX = sourceX
            self.sourceY = sourceY
            self.destinationX = destinationX
            self.destinationY = destinationY
            self.score = score
            self.reusedArrow = reusedArrow
        }
    }

    /// A Grey8 plane: the native "format 12" buffers (1 byte per pixel) whose
    /// rowBytes is the width rounded up to a multiple of 32 when the format
    /// flags are 0x20, so the stride is carried explicitly.
    public struct Grey8Plane {
        public var data: [UInt8]
        public var width: Int
        public var height: Int
        public var stride: Int

        public init(data: [UInt8], width: Int, height: Int, stride: Int? = nil) {
            self.data = data
            self.width = width
            self.height = height
            self.stride = stride ?? NativeAutoSourceSearch.roundUp32(width)
            // The last row may end mid-stride: only the pixels up to `width`
            // are ever read, so the trailing stride slack is not required
            // (the native's bordered mask buffers are dumped with it).
            precondition(data.count >= self.stride * (height - 1) + width)
        }

        public init(width: Int, height: Int) {
            let stride = NativeAutoSourceSearch.roundUp32(width)
            self.init(data: [UInt8](repeating: 0, count: stride * height),
                      width: width, height: height, stride: stride)
        }

        public func pixel(x: Int, y: Int) -> UInt8 {
            data[y * stride + x]
        }
    }

    /// An RGB16 plane: the native "format 3" buffers, three UInt16 channels
    /// per pixel (6 bytes).
    public struct RGB16Plane {
        public var data: [UInt16]
        public var width: Int
        public var height: Int

        public init(data: [UInt16], width: Int, height: Int) {
            self.data = data
            self.width = width
            self.height = height
            precondition(data.count >= width * height * 3)
        }

        public func channel(x: Int, y: Int, channel: Int) -> UInt16 {
            data[(y * width + x) * 3 + channel]
        }
    }

    /// A grey 16 plane: the native's single-channel UInt16 work buffers (the
    /// inpaint's luma scratch), with a 32-byte aligned stride.
    public struct Grey16Plane {
        public var data: [UInt16]
        public var width: Int
        public var height: Int
        public var stride: Int

        public init(data: [UInt16], width: Int, height: Int, stride: Int? = nil) {
            self.data = data
            self.width = width
            self.height = height
            self.stride = stride ?? NativeAutoSourceSearch.roundUp32(width)
            precondition(data.count >= self.stride * (height - 1) + width)
        }

        public init(width: Int, height: Int) {
            let stride = NativeAutoSourceSearch.roundUp32(width)
            self.init(data: [UInt16](repeating: 0, count: stride * height),
                      width: width, height: height, stride: stride)
        }
    }

    // MARK: - Tuning constants (decoded, see the notes)

    /// The ring-weight gain `_DEBUG_TEST3`, default 0.5 when the debug knob is unset.
    static let ringGain: Float = 0.5
    /// The mask clamp byte `_DEBUG_TEST4`, default -4, used as `& 0xff` = 252.
    static let maskClamp: UInt8 = 252
    /// -1/255, float bits 0xBB808081, the native's mask normalization.
    static let maskScale = Float(bitPattern: 0xBB808081)
    /// The overlap score factor, float bits 0x407AFAFC (= 1000/255).
    static let overlapFactor = Float(bitPattern: 0x407AFAFC)
    /// The arrow-reuse score multiplier, float bits 0x3EAA7EFA (= 0.333).
    static let arrowReuseMultiplier = Float(bitPattern: 0x3EAA7EFA)
    static let degreesToRadians = Float(bitPattern: 0x3C8EFA35)
    static let floatMax: Float = 3.4028235e38

    static func roundUp32(_ value: Int) -> Int {
        (value + 31) & ~31
    }

    // MARK: - The spiral candidate ring

    /// The stage-1 spiral around the stroke position: 10 rings with radius
    /// factor `ring/4 + 0.5`, angular steps 15 deg (rf < 1), 0.5 deg (rf <= 2)
    /// and 1 deg beyond, each ring sweeping 0..<360 degrees in Float32, with
    /// consecutive duplicates dropped.
    ///
    /// The ellipse fit normalizes the unit circle so the ring traces the
    /// patch-aspect rectangle: `max(|dx|/(rf*patchWidth),
    /// |dy|/(rf*patchHeight)) == 1` along the sectors' seams. A square
    /// stroke traces square rings with
    /// `max(|dx|, |dy|) == radiusFactor * minDimension`.
    ///
    /// The sector split and the fit numerators follow the disassembly
    /// (0x12818c0..0x12818f4): the test is `|sin|*patchW >= |cos|*patchH`
    /// and the fit is `patchH/(|sin|*minDim)` in that sector, else
    /// `patchW/(|cos|*minDim)`. Transposing the two dims only shows on
    /// non-square strokes - the 44x40 corner stroke of the big probe
    /// verified it live (its first ComparePatch candidates land exactly at
    /// rf*44 in x and rf*40 in y).
    public static func spiralCandidates(
        strokeX: Int,
        strokeY: Int,
        patchWidth: Int,
        patchHeight: Int,
        minDimension: Int
    ) -> [Candidate] {
        var candidates: [Candidate] = []
        candidates.reserveCapacity(2048)
        var previous: Candidate?
        let minDim = Float(minDimension)
        let patchW = Float(patchWidth)
        let patchH = Float(patchHeight)
        for ring in 0..<10 {
            let radiusFactor = Float(ring) * 0.25 + 0.5
            let step: Float = radiusFactor < 1 ? 15 : (radiusFactor > 2 ? 1 : 0.5)
            var angle: Float = 0
            while angle < 360 {
                let radians = angle * degreesToRadians
                let cosine = cos(radians)
                let sine = sin(radians)
                let fit: Float
                if abs(sine) * patchW >= abs(cosine) * patchH {
                    fit = patchH / (abs(sine) * minDim)
                } else {
                    fit = patchW / (abs(cosine) * minDim)
                }
                let scale = radiusFactor * fit
                let x = strokeX + roundHalfAwayFromZero(cosine * minDim * scale)
                let y = strokeY + roundHalfAwayFromZero(sine * minDim * scale)
                let candidate = Candidate(x: x, y: y)
                if candidate != previous {
                    candidates.append(candidate)
                    previous = candidate
                }
                angle = angle + step
            }
        }
        return candidates
    }

    /// `fcvtas`: round to nearest, ties away from zero.
    static func roundHalfAwayFromZero(_ value: Float) -> Int {
        Int(value.rounded(.toNearestOrAwayFromZero))
    }

    /// The arrow-reuse keep test: the arrow's zone bbox must overlap the
    /// new stroke's bbox. A nil zone keeps the arrow.
    static func arrowZoneOverlapsStroke(
        _ zone: (minX: Int, maxX: Int, minY: Int, maxY: Int)?,
        strokeX: Int, strokeY: Int, strokeWidth: Int, strokeHeight: Int
    ) -> Bool {
        guard let zone = zone else { return true }
        return zone.minX < strokeX + strokeWidth && zone.maxX > strokeX
            && zone.minY < strokeY + strokeHeight && zone.maxY > strokeY
    }

    // MARK: - ComparePatch

    /// The decoded native cost between the destination patch and a candidate:
    /// a ring-weighted squared difference of the RGB16 layer, plus an overlap
    /// penalty with the already-covered area at the candidate.
    ///
    /// The floating-point operation order matches the native exactly
    /// (`(1/weightSum) * sums`, `u = m * -1/255 + 1`,
    /// `weight = 1 - (2u^2 - 1)^2`,
    /// `score = (1 + (overlapFactor / pixelCount) * overlap) * variance`).
    public static func comparePatch(
        maskPatch: Grey8Plane,
        coverMask: Grey8Plane,
        layer: RGB16Plane,
        destination: (x: Int, y: Int),
        candidate: (x: Int, y: Int)
    ) -> Float {
        let pixelCount = maskPatch.width * maskPatch.height
        var weightSum: Float = 0
        var channelMean = [Float](repeating: 0, count: 3)
        var channelSquare = [Float](repeating: 0, count: 3)
        var overlap = 0
        for j in 0..<maskPatch.height {
            let maskRow = j * maskPatch.stride
            let destinationRow = destination.y + j
            let candidateRow = candidate.y + j
            let coverRow = candidateRow * coverMask.stride
            let destinationBase = (destinationRow * layer.width + destination.x) * 3
            let candidateBase = (candidateRow * layer.width + candidate.x) * 3
            for i in 0..<maskPatch.width {
                let mask = maskPatch.data[maskRow + i]
                let covered = coverMask.data[coverRow + candidate.x + i]
                if mask != 0 && covered != 0 {
                    overlap &+= Int(covered)
                    continue
                }
                let clamped = min(mask, maskClamp)
                if (clamped &+ 2) & 0xff < 4 { continue }
                var weight = Float(clamped) * maskScale + 1
                weight = weight * weight
                weight = weight + weight
                weight = weight - 1
                weight = weight * weight
                weight = 1 - weight
                weightSum += weight
                let destinationPixel = destinationBase + i * 3
                let candidatePixel = candidateBase + i * 3
                for channel in 0..<3 {
                    let difference = Float(Int(layer.data[destinationPixel + channel])
                        - Int(layer.data[candidatePixel + channel]))
                    channelMean[channel] += weight * difference
                    channelSquare[channel] += weight * difference * difference
                }
            }
        }
        if overlap > 255 * pixelCount / 4 { return floatMax }
        if weightSum <= 0 { return floatMax }
        let inverseWeight = 1 / weightSum
        var totalVariance: Float = 0
        for channel in 0..<3 {
            let mean = inverseWeight * channelMean[channel]
            let meanSquare = inverseWeight * channelSquare[channel]
            let gainMean = ringGain * mean
            totalVariance += meanSquare - gainMean * gainMean
        }
        return (1 + (overlapFactor / Float(pixelCount)) * Float(overlap)) * totalVariance
    }

    // MARK: - The pyramid resample (ResizeSuper at scale 0.5)

    /// The number of pyramid levels the native searches:
    /// `clamp(frintx(log2((min(w, h) + 1) / 16)), 1, 4)`.
    /// A 16x16 stroke stays at 1 level; the 48x48 probe brush gives 2.
    static func levelCount(strokeWidth: Int, strokeHeight: Int) -> Int {
        let ratio = Float(min(strokeWidth, strokeHeight) + 1) / 16
        return max(1, min(4, Int(log2(ratio).rounded(.toNearestOrEven))))
    }

    /// `ICPP_ResizeSuper_16u_C3R` at scale 0.5, decoded: the plain 2x2 box
    /// average with round-half-up, per channel -
    /// `out = (a + b + c + d + 2) / 4`.
    /// Byte-exact on the frozen probe: `resizeSuperHalf(big-rgb) == big-l1-rgb`
    /// with 0 mismatched samples.
    ///
    /// The destination dims follow the kernel head's `frintp(src * 0.5)`;
    /// odd source dims clamp the out-of-bounds tap to the edge (decoded
    /// from the kernel; NO fixture can exist for this pipeline - the
    /// `heal-auto-source-odd-dng` probe shows a cropped decode grid never
    /// reaches the search at all: the native's own guard logs "mask and
    /// image dimension mismatch" and appends no arrow, and an inset
    /// ActiveArea is rejected at ICIF_Create, so the RGB16 cascade is
    /// always even-dim in every reachable configuration).
    static func resizeSuperHalf(_ plane: RGB16Plane) -> RGB16Plane {
        let width = (plane.width + 1) / 2
        let height = (plane.height + 1) / 2
        var data = [UInt16](repeating: 0, count: width * height * 3)
        var index = 0
        for y in 0..<height {
            let top = min(plane.height - 1, 2 * y)
            let bottom = min(plane.height - 1, 2 * y + 1)
            for x in 0..<width {
                let left = min(plane.width - 1, 2 * x)
                let right = min(plane.width - 1, 2 * x + 1)
                for channel in 0..<3 {
                    let sum = Int(plane.data[(top * plane.width + left) * 3 + channel])
                        + Int(plane.data[(top * plane.width + right) * 3 + channel])
                        + Int(plane.data[(bottom * plane.width + left) * 3 + channel])
                        + Int(plane.data[(bottom * plane.width + right) * 3 + channel])
                    data[index] = UInt16((sum + 2) / 4)
                    index += 1
                }
            }
        }
        return RGB16Plane(data: data, width: width, height: height)
    }

    /// The Grey8 (`format 12`) `ResizeSuper` - the decoded generic
    /// `Resize::Details::Super::Super_C1R_BASE` kernel (the path
    /// `_ICPP_ResizeSuper_8u_C1R` takes for any scale other than the
    /// dedicated 2x `DownSampleX2`): a two-pass area resample in float32.
    ///
    /// - The y pass: for each output row, `temp[col]` accumulates
    ///   `float32(src[row][col]) * rowWeight` over the rows of the span
    ///   `[floor(y0), ceil(y1))`, `y0 = yRed * dy`, `y1 = min(yRed * (dy+1),
    ///   srcH)`, in increasing row order. The boundary rows carry the
    ///   partial-coverage weights (`floor(y0)+1-y0`, `y1-ceil(y1)+1`),
    ///   interior rows 1.0.
    /// - The x pass: each output column's accumulator starts at the
    ///   round-half-up bias `area/2` and adds `float32(temp[col]) * overlap`
    ///   for the columns of `[floor(x0), ceil(x1))` in increasing order,
    ///   `overlap = min(col+1, x1) - max(col, x0)`.
    /// - The output = `uint8(trunc(acc * (dstW/srcW * dstH/srcH)))`
    ///   (fcvtzs), so the bias rounds half up.
    ///
    /// At integer scales every weight collapses to 1.0 and the spans to
    /// exact NxN boxes, so the law degenerates to the plain box with
    /// round-half-up - byte-exact with the previously frozen scale-2 and
    /// scale-4 fixtures. The giant probe's level-3 patch (236x208 -> 30x26,
    /// xRed = 7.8667) exercises the fractional weights and is byte-exact
    /// against the frozen coarse patch.
    static func resizeSuper(_ plane: Grey8Plane, scale: Int) -> Grey8Plane {
        precondition(scale >= 1)
        return resizeSuper(plane, toWidth: (plane.width + scale - 1) / scale,
                           toHeight: (plane.height + scale - 1) / scale)
    }

    /// The same decoded kernel at arbitrary destination dimensions: the
    /// automatic source search's live input cover resamples the Cover's
    /// raw-grid drawing mask into the analysis raster this way when the
    /// two differ (the native runs the analysis at the raw grid itself,
    /// so the probes' covers are 1:1; the application's preview-raster
    /// wiring is the approximation this resample serves).
    static func resizeSuper(_ plane: Grey8Plane, toWidth width: Int, toHeight height: Int) -> Grey8Plane {
        precondition(width >= 1 && height >= 1)
        if width == plane.width, height == plane.height { return plane }
        let xReduction = Double(plane.width) / Double(width)
        let yReduction = Double(plane.height) / Double(height)
        let inverseArea = Float((Double(width) / Double(plane.width))
                                * (Double(height) / Double(plane.height)))
        let bias = Float(xReduction * yReduction) * 0.5
        let stride = roundUp32(width)
        var data = [UInt8](repeating: 0, count: stride * height)
        for outputY in 0..<height {
            let y0 = yReduction * Double(outputY)
            let y1 = min(yReduction * Double(outputY + 1), Double(plane.height))
            let rowFirst = Int(floor(y0))
            let rowLast = min(plane.height - 1, Int(ceil(y1)) - 1)
            var rowTemp = [Float](repeating: 0, count: plane.width)
            guard rowLast >= rowFirst else { continue }
            for row in rowFirst...rowLast {
                let weight: Float
                if row == rowFirst && row == rowLast {
                    weight = Float(y1 - y0)
                } else if row == rowFirst {
                    weight = Float(Double(rowFirst + 1) - y0)
                } else if row == rowLast {
                    weight = Float(y1 - Double(rowLast))
                } else {
                    weight = 1
                }
                let base = row * plane.stride
                for column in 0..<plane.width {
                    rowTemp[column] += Float(plane.data[base + column]) * weight
                }
            }
            for outputX in 0..<width {
                let x0 = xReduction * Double(outputX)
                let x1 = xReduction * Double(outputX + 1)
                let columnFirst = Int(floor(x0))
                let columnLast = min(plane.width - 1, Int(ceil(x1)) - 1)
                var accumulator = bias
                if columnLast >= columnFirst {
                    for column in columnFirst...columnLast {
                        let overlap = min(Double(column + 1), x1) - max(Double(column), x0)
                        accumulator += rowTemp[column] * Float(overlap)
                    }
                }
                data[outputY * stride + outputX] = UInt8(max(0, min(255, Int(accumulator * inverseArea))))
            }
        }
        return Grey8Plane(data: data, width: width, height: height, stride: stride)
    }

    /// The Grey8 (`format 12`) `ResizeSuper` at scale 2 - the same decoded
    /// 2x2 box law as the RGB16 kernel, as a specialization of `resizeSuper`.
    /// Byte-exact on the frozen probe: `resizeSuperHalf(big-cover) ==
    /// big-l1-cover` with 0 mismatched samples, and the coarse mask patch
    /// composes as `boxBlurInset5x5(resizeSuperHalf(big-mask)) == big-l1-mask`.
    static func resizeSuperHalf(_ plane: Grey8Plane) -> Grey8Plane {
        let width = (plane.width + 1) / 2
        let height = (plane.height + 1) / 2
        let stride = roundUp32(width)
        var data = [UInt8](repeating: 0, count: stride * height)
        for y in 0..<height {
            let top = min(plane.height - 1, 2 * y)
            let bottom = min(plane.height - 1, 2 * y + 1)
            let outputRow = y * stride
            for x in 0..<width {
                let left = min(plane.width - 1, 2 * x)
                let right = min(plane.width - 1, 2 * x + 1)
                let sum = Int(plane.data[top * plane.stride + left])
                    + Int(plane.data[top * plane.stride + right])
                    + Int(plane.data[bottom * plane.stride + left])
                    + Int(plane.data[bottom * plane.stride + right])
                data[outputRow + x] = UInt8((sum + 2) / 4)
            }
        }
        return Grey8Plane(data: data, width: width, height: height, stride: stride)
    }

    // MARK: - The pipeline

    /// The full search: pyramid build, spiral at the coarsest level, 4x4
    /// refinement per level down to full resolution, and arrow reuse,
    /// returning the new arrow's source and destination centers in layer
    /// pixels.
    ///
    /// - Parameters:
    ///   - strokeX/Y/Width/Height: the stroke bounding box in layer pixels
    ///     (clipped to the image, as the native passes it).
    ///   - strokeMaskPatch: the stroke's own coverage window at the stroke
    ///     box - the raw `SStroke.mask`, NOT blurred. The native scores with
    ///     it as-is at full resolution and blurs only the resized copies at
    ///     the coarser pyramid levels.
    ///   - arrows: the existing arrows' translation offsets, in layer pixels.
    ///
    /// The pyramid has `levelCount` levels (the 48x48 probe brush gives 2,
    /// the 128x48 huge brush 3, the 150 giant 4): level 0 aliases the
    /// inputs, each coarser level's RGB16 layer is a `resizeSuperHalf`
    /// copy of the previous level, and the cover and mask patch are
    /// resampled from the full-resolution buffers at the level's scale
    /// (an NxN box), the patch additionally box-blurred
    /// (`boxBlurInset5x5`). The fourth level is verified end to end on
    /// the giant probe (the level-3 cover and the fractional-scale patch
    /// byte-exact, the golden pick reproduced); the level-2/3 RGB16
    /// cascade layers were verified live against the dumped level-3
    /// layer (0/3840) but are not frozen as fixtures - the golden pick
    /// rides the cascade, so a wrong layer moves the pick.
    public static func search(
        strokeX: Int,
        strokeY: Int,
        strokeWidth: Int,
        strokeHeight: Int,
        layer: RGB16Plane,
        coverMask: Grey8Plane,
        strokeMaskPatch: Grey8Plane,
        arrows: [ArrowOffset]
    ) -> Result? {
        guard strokeWidth > 0, strokeHeight > 0,
              strokeX >= 0, strokeY >= 0,
              strokeX + strokeWidth <= layer.width,
              strokeY + strokeHeight <= layer.height,
              coverMask.width == layer.width, coverMask.height == layer.height,
              strokeMaskPatch.width == strokeWidth,
              strokeMaskPatch.height == strokeHeight else { return nil }
        let levels = levelCount(strokeWidth: strokeWidth, strokeHeight: strokeHeight)
        guard levels > 1 else {
            return searchWithPreparedMask(strokeX: strokeX, strokeY: strokeY,
                                          strokeWidth: strokeWidth, strokeHeight: strokeHeight,
                                          layer: layer, coverMask: coverMask,
                                          maskPatch: strokeMaskPatch,
                                          arrows: arrows)
        }

        // Build the pyramid. Level 0 aliases the inputs. The RGB16 layer
        // of each coarser level is a ResizeSuper half-size copy of the
        // PREVIOUS level (verified byte-exact on the huge-brush probe),
        // while the cover and the mask patch are resampled from the
        // FULL-RESOLUTION buffers at each level's scale, and the patch is
        // box-blurred only at the coarse levels.
        var pyramid = [(layer: RGB16Plane, cover: Grey8Plane, patch: Grey8Plane)](
            repeating: (layer, coverMask, strokeMaskPatch), count: 1)
        for level in 1..<levels {
            let previous = pyramid[level - 1]
            let scale = 1 << level
            pyramid.append((layer: resizeSuperHalf(previous.layer),
                            cover: resizeSuper(coverMask, scale: scale),
                            patch: boxBlurInset5x5(resizeSuper(strokeMaskPatch, scale: scale))))
        }

        // Stage 1: the spiral at the coarsest level.
        let coarsest = pyramid.count - 1
        let coarse = pyramid[coarsest]
        let coarseStrokeX = strokeX >> coarsest
        let coarseStrokeY = strokeY >> coarsest
        let coarseDestinationX = min(coarse.layer.width - coarse.patch.width, coarseStrokeX)
        let coarseDestinationY = min(coarse.layer.height - coarse.patch.height, coarseStrokeY)
        var best = (score: floatMax, x: coarse.patch.width / 4, y: coarse.patch.height / 4, extra: -1)
        let spiral = spiralCandidates(strokeX: coarseStrokeX,
                                      strokeY: coarseStrokeY,
                                      patchWidth: coarse.patch.width,
                                      patchHeight: coarse.patch.height,
                                      minDimension: min(coarse.patch.width, coarse.patch.height))
        best = evaluate(spiral, best: best, maskPatch: coarse.patch, coverMask: coarse.cover,
                        layer: coarse.layer, destinationX: coarseDestinationX,
                        destinationY: coarseDestinationY, multiplier: 1)

        // Stage 2: a 4x4 refinement grid per level, from the coarsest down
        // to full resolution. The previous best converts to the level's
        // coordinates (doubled per halving step) and its score resets. The
        // fallback best is the LEVEL'S OWN SEED (w/4, h/4) - not the parent
        // position: the giant probe's all-out-of-bounds strokes land on
        // the level-0 seed (189, 177), which the parent-chain drift would
        // miss by (+1, -3).
        for level in stride(from: coarsest, through: 0, by: -1) {
            let entry = pyramid[level]
            let destinationX = min(entry.layer.width - entry.patch.width, strokeX >> level)
            let destinationY = min(entry.layer.height - entry.patch.height, strokeY >> level)
            let centerX = level == coarsest ? best.x : best.x * 2
            let centerY = level == coarsest ? best.y : best.y * 2
            var refinement: [Candidate] = []
            refinement.reserveCapacity(16)
            for y in (centerY - 1)...(centerY + 2) {
                for x in (centerX - 1)...(centerX + 2) {
                    refinement.append(Candidate(x: x, y: y))
                }
            }
            best = evaluate(refinement, best: (floatMax, entry.patch.width / 4,
                                                entry.patch.height / 4, -1),
                            maskPatch: entry.patch, coverMask: entry.cover, layer: entry.layer,
                            destinationX: destinationX, destinationY: destinationY, multiplier: 1)
        }

        // Stage 3: existing arrows at full resolution.
        let destinationX = min(layer.width - strokeWidth, strokeX)
        let destinationY = min(layer.height - strokeHeight, strokeY)
        var reused: Int?
        for (index, arrow) in arrows.enumerated() {
            guard arrowZoneOverlapsStroke(arrow.zone, strokeX: strokeX, strokeY: strokeY,
                                           strokeWidth: strokeWidth, strokeHeight: strokeHeight)
                else { continue }
            let x = destinationX + roundHalfAwayFromZero(arrow.dx)
            let y = destinationY + roundHalfAwayFromZero(arrow.dy)
            let score = candidateScore(x: x, y: y, maskPatch: strokeMaskPatch,
                                       coverMask: coverMask, layer: layer,
                                       destinationX: destinationX, destinationY: destinationY,
                                       multiplier: arrowReuseMultiplier)
            if score < best.score {
                best = (score, x, y, index)
                reused = index
            }
        }

        let centerX = Float(strokeX + strokeWidth / 2)
        let centerY = Float(strokeY + strokeHeight / 2)
        let sourceX = centerX + Float(best.x - destinationX)
        let sourceY = centerY + Float(best.y - destinationY)
        return Result(sourceX: sourceX, sourceY: sourceY,
                      destinationX: centerX, destinationY: centerY,
                      score: best.score, reusedArrow: reused)
    }

    /// The single-level pipeline entry point (the native's `nLevels == 1`
    /// path): it takes the mask patch in the exact form the native's
    /// `ComparePatch` receives at full resolution - the raw `SStroke.mask`,
    /// unblurred. Strokes large enough for a pyramid must use `search`.
    static func searchWithPreparedMask(
        strokeX: Int,
        strokeY: Int,
        strokeWidth: Int,
        strokeHeight: Int,
        layer: RGB16Plane,
        coverMask: Grey8Plane,
        maskPatch: Grey8Plane,
        arrows: [ArrowOffset]
    ) -> Result? {
        let destinationX = min(layer.width - strokeWidth, strokeX)
        let destinationY = min(layer.height - strokeHeight, strokeY)
        let minDimension = min(strokeWidth, strokeHeight)

        var best = (score: floatMax, x: strokeWidth / 4, y: strokeHeight / 4, extra: -1)
        let spiral = spiralCandidates(strokeX: strokeX,
                                      strokeY: strokeY,
                                      patchWidth: strokeWidth,
                                      patchHeight: strokeHeight,
                                      minDimension: minDimension)
        best = evaluate(spiral, best: best, maskPatch: maskPatch, coverMask: coverMask,
                        layer: layer, destinationX: destinationX, destinationY: destinationY,
                        multiplier: 1)

        var refinement: [Candidate] = []
        refinement.reserveCapacity(16)
        for y in (best.y - 1)...(best.y + 2) {
            for x in (best.x - 1)...(best.x + 2) {
                refinement.append(Candidate(x: x, y: y))
            }
        }
        best = evaluate(refinement, best: (floatMax, best.x, best.y, -1), maskPatch: maskPatch,
                        coverMask: coverMask, layer: layer,
                        destinationX: destinationX, destinationY: destinationY, multiplier: 1)

        var reused: Int?
        for (index, arrow) in arrows.enumerated() {
            guard arrowZoneOverlapsStroke(arrow.zone, strokeX: strokeX, strokeY: strokeY,
                                           strokeWidth: strokeWidth, strokeHeight: strokeHeight)
                else { continue }
            let x = destinationX + roundHalfAwayFromZero(arrow.dx)
            let y = destinationY + roundHalfAwayFromZero(arrow.dy)
            let score = candidateScore(x: x, y: y, maskPatch: maskPatch,
                                       coverMask: coverMask, layer: layer,
                                       destinationX: destinationX, destinationY: destinationY,
                                       multiplier: arrowReuseMultiplier)
            if score < best.score {
                best = (score, x, y, index)
                reused = index
            }
        }

        let centerX = Float(strokeX + strokeWidth / 2)
        let centerY = Float(strokeY + strokeHeight / 2)
        let sourceX = centerX + Float(best.x - destinationX)
        let sourceY = centerY + Float(best.y - destinationY)
        return Result(sourceX: sourceX, sourceY: sourceY,
                      destinationX: centerX, destinationY: centerY,
                      score: best.score, reusedArrow: reused)
    }
    private static func evaluate(
        _ candidates: [Candidate],
        best: (score: Float, x: Int, y: Int, extra: Int),
        maskPatch: Grey8Plane,
        coverMask: Grey8Plane,
        layer: RGB16Plane,
        destinationX: Int,
        destinationY: Int,
        multiplier: Float
    ) -> (score: Float, x: Int, y: Int, extra: Int) {
        var best = best
        for candidate in candidates {
            let score = candidateScore(x: candidate.x, y: candidate.y, maskPatch: maskPatch,
                                       coverMask: coverMask, layer: layer,
                                       destinationX: destinationX, destinationY: destinationY,
                                       multiplier: multiplier)
            if score < best.score {
                best = (score, candidate.x, candidate.y, candidate.extra)
            }
        }
        return best
    }

    private static func candidateScore(
        x: Int,
        y: Int,
        maskPatch: Grey8Plane,
        coverMask: Grey8Plane,
        layer: RGB16Plane,
        destinationX: Int,
        destinationY: Int,
        multiplier: Float
    ) -> Float {
        guard x >= 0, y >= 0,
              x <= layer.width - maskPatch.width,
              y <= layer.height - maskPatch.height else { return floatMax }
        let raw = comparePatch(maskPatch: maskPatch, coverMask: coverMask, layer: layer,
                               destination: (destinationX, destinationY), candidate: (x, y))
        if raw >= floatMax { return floatMax }
        return raw * multiplier
    }

    // MARK: - The coarse mask patch blur

    /// The coarse-level mask patch blur: a 5x5 box (`ICPP_FilterBox_8u_C1R`,
    /// kernel radius 2) on the region inset by 2, keeping the 2 px border
    /// ring unblurred, with truncating division `sum / 25`.
    ///
    /// Byte-exact on the frozen probe: applied to
    /// `resizeSuperHalf(big-mask)` it reproduces `big-l1-mask` with 0
    /// mismatched samples. The full-resolution patch is NOT blurred - the
    /// level-0 `ComparePatch` input is the raw stroke mask (`big-mask` and
    /// the 16x16 `mask` fixtures are the raw `SStroke.mask`, verified live).
    static func boxBlurInset5x5(_ patch: Grey8Plane) -> Grey8Plane {
        guard patch.width > 4, patch.height > 4 else { return patch }
        var blurred = patch
        for y in 2..<(patch.height - 2) {
            for x in 2..<(patch.width - 2) {
                var sum = 0
                for dy in -2...2 {
                    let row = (y + dy) * patch.stride
                    for dx in -2...2 {
                        sum &+= Int(patch.data[row + x + dx])
                    }
                }
                blurred.data[y * blurred.stride + x] = UInt8(sum / 25)
            }
        }
        return blurred
    }
}
