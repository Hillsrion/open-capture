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
/// positions match the frozen goldens `heal-auto-source-dng-golden.ndjson`
/// and `heal-auto-source-textured-dng-golden.ndjson`. See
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

        public init(dx: Float, dy: Float) {
            self.dx = dx
            self.dy = dy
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
            precondition(data.count >= self.stride * height)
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
    /// The ellipse fit normalizes the unit circle so a square stroke traces
    /// square rings with `max(|dx|, |dy|) == radiusFactor * minDimension`.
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
                if abs(cosine) * patchW >= abs(sine) * patchH {
                    fit = patchH / (abs(cosine) * minDim)
                } else {
                    fit = patchW / (abs(sine) * minDim)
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

    // MARK: - The pipeline

    /// The full search: spiral, 4x4 refinement and arrow reuse, returning the
    /// new arrow's source and destination centers in layer pixels.
    ///
    /// - Parameters:
    ///   - strokeX/Y/Width/Height: the stroke bounding box in layer pixels
    ///     (clipped to the image, as the native passes it).
    ///   - strokeMaskPatch: the stroke's own coverage window at the stroke
    ///     box, before the blur; the port applies the native's 5x5 box blur on
    ///     the inset region, leaving the 2 px border ring unblurred.
    ///   - arrows: the existing arrows' translation offsets, in layer pixels.
    ///
    /// TODO(native parity): the native searches a pyramid when the stroke is
    /// larger than ~31 px (`nLevels` up to 4, `ResizeSuper_16u_C3R` half-size
    /// levels); this port searches at full resolution only, which is exact
    /// for the probe fixtures (nLevels == 1) and TODO for larger strokes.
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
        return searchWithPreparedMask(strokeX: strokeX, strokeY: strokeY,
                                      strokeWidth: strokeWidth, strokeHeight: strokeHeight,
                                      layer: layer, coverMask: coverMask,
                                      maskPatch: boxBlurInset5x5(strokeMaskPatch),
                                      arrows: arrows)
    }

    /// The pipeline entry point that takes the already blurred mask patch
    /// (the exact form the native's `ComparePatch` receives).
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

    // MARK: - The stroke mask blur

    /// The native blurs the stroke mask with a 5x5 box (`ICPP_FilterBox_8u_C1R`
    /// kernel radius 2) on the region inset by 2, keeping the 2 px border ring
    /// unblurred so the kernel never reads outside the patch.
    ///
    /// TODO(native parity): the exact fixed-point rounding of the ICPP box
    /// kernel is not decoded yet; this port averages with round-to-nearest.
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
                blurred.data[y * blurred.stride + x] = UInt8((sum + 12) / 25)
            }
        }
        return blurred
    }
}
