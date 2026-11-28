import Foundation

/// The native automatic-Heal "simple inpainting" - the port of
/// `P19::MaskCover::SimpleInpaintingLocked` (ImageCore 0x1283ce4), the
/// pipeline `CMaskCover::Update` runs for mode-101 (auto Heal) strokes before
/// `SimpleSourceSearch` scores its candidates.
///
/// Every constant and the floating-point operation order here are decoded from
/// the disassembly and validated byte-exactly against the shipped binary: the
/// buffers frozen at the `heal-auto-source-dng` probe (see
/// `Tests/ImageCoreTests/Fixtures/NativeAutoSource`) reproduce with zero
/// mismatching bytes across the 337 inpainted pixels. An LLDB trace of the
/// directional walk (all 4224 mask reads), the per-walk fetch positions, the
/// accumulator/flag slots and the blend matches this port exactly. See
/// `src/Tools/NativeMaskReference/NATIVE_AUTO_SOURCE_INPAINT_NOTES.md`.
///
/// Pipeline: dilate the rasterized stroke coverage by a 5x5 maximum, find the
/// connected components inside the drawing's bounds, and for every pixel of a
/// component at least 5x5 large, walk out along the sweep axis to the dilated
/// boundary in both directions, sample the image at the boundary, combine the
/// two samples weighted by 1/distance, and blend the result over the original
/// by the dilated coverage. The scratch Grey8 output carries
/// `255 - coverage`: the binary writes it (and hands it to
/// SimpleSourceSearch), but the search never reads it - the third argument
/// is dead in its prologue and Update destroys both work buffers right
/// after the search returns. It is kept for parity and debugging.
public enum NativeAutoSourceInpaint {
    /// The labeling region: the drawing's bounds (the native's coverage rect,
    /// `CDrawBuf::BoundRectScaled`), limiting which dilated pixels may be
    /// labeled and therefore inpainted. Inclusive edges.
    public struct Region: Equatable {
        public var minX: Int
        public var minY: Int
        public var maxX: Int
        public var maxY: Int

        public init(minX: Int, minY: Int, maxX: Int, maxY: Int) {
            self.minX = minX
            self.minY = minY
            self.maxX = maxX
            self.maxY = maxY
        }
    }

    /// The beta scale: float bits 0x3B808081, the native's 1/255 reciprocal
    /// (`0.003921568859368563` - one ulp above 1/255; `255 * betaScale`
    /// rounds to exactly 1.0 in Float32).
    static let betaScale = Float(bitPattern: 0x3B808081)

    // MARK: - The 5x5 dilation

    /// `ICPP::FilterMax_8u_C1R(mask, 2)`: the 5x5 maximum filter over the
    /// coverage, zero-padded outside the image (the native runs it through a
    /// border-2 scratch buffer with the outer ring zeroed).
    public static func dilate5x5(cover: NativeAutoSourceSearch.Grey8Plane) -> NativeAutoSourceSearch.Grey8Plane {
        let width = cover.width
        let height = cover.height
        var dil = NativeAutoSourceSearch.Grey8Plane(width: width, height: height)
        for y in 0..<height {
            let y0 = max(y - 2, 0)
            let y1 = min(y + 2, height - 1)
            for x in 0..<width {
                let x0 = max(x - 2, 0)
                let x1 = min(x + 2, width - 1)
                var m: UInt8 = 0
                for yy in y0...y1 {
                    let row = yy * cover.stride
                    for xx in x0...x1 {
                        let v = cover.data[row + xx]
                        if v > m { m = v }
                    }
                }
                dil.data[y * dil.stride + x] = m
            }
        }
        return dil
    }

    // MARK: - The directional walk

    /// One boundary walk: the native's per-point lambda (0x1289100) in the
    /// 1/2-pixel radius units the binary uses. The radius starts 32 pixels out
    /// with a 32-pixel step; an inside mask byte (the dilated coverage is
    /// nonzero) pushes the radius further out by the step, an outside byte
    /// halves the step and pulls the radius back by half the old step. The
    /// loop ends when the step reaches 2 (in 1/2-pixel units: the halving
    /// stops there), so the exit radius is always even and the exit position
    /// always lands on an integer pixel - the binary's fetch is therefore an
    /// exact tap, not an interpolation.
    ///
    /// The returned weight is `1/|exit - origin|`: the binary accumulates
    /// `1/radius` into the per-pixel flag, which equals the reciprocal of the
    /// pixel distance because the radius counts half-pixels.
    struct Walk {
        var exitX: Float
        var exitY: Float
        var weight: Float
    }

    static func walk(
        dil: NativeAutoSourceSearch.Grey8Plane,
        originX: Int,
        originY: Int,
        fx: Float,
        fy: Float
    ) -> Walk {
        var r: Float = 64
        var a: Float = 64
        while true {
            // fcvtas rounds before the mask load; the dominant-axis offset is
            // always integral (fx = +-0.5, r even) and the cross-axis part is
            // a sub-pixel epsilon, so truncation matches the rounding here.
            let px = originX + Int(fx * r)
            let py = originY + Int(fy * r)
            let rx = min(max(px, 0), dil.width - 1)
            let ry = min(max(py, 0), dil.height - 1)
            if dil.data[ry * dil.stride + rx] != 0 {
                r += a
                if a > 2 { continue }
                break
            } else {
                r -= a / 2
                a /= 2
                if a > 2 { continue }
                break
            }
        }
        // The radius counts half pixels and the weight is `1/radiusPixels`,
        // i.e. `1/(r/2)`.
        return Walk(exitX: Float(originX) + fx * r,
                    exitY: Float(originY) + fy * r,
                    weight: 2 / r)
    }

    // MARK: - The dominant direction fit

    /// `MaskCover::Details::CalculateLuma` (0x12889dc): the sqrt-weighted
    /// luma of the RGB16 layer,
    /// `(trunc(sqrt(R*65535)) + 2*trunc(sqrt(G*65535)) + trunc(sqrt(B*65535)) >> 2`.
    static func lumaPlane(
        layer: NativeAutoSourceSearch.RGB16Plane
    ) -> NativeAutoSourceSearch.Grey16Plane {
        let width = layer.width
        let height = layer.height
        var plane = NativeAutoSourceSearch.Grey16Plane(width: width, height: height)
        let scale: Float = 65535
        for y in 0..<height {
            for x in 0..<width {
                let base = (y * width + x) * 3
                func sample(_ index: Int) -> Int {
                    Int(sqrt(Float(layer.data[base + index]) * scale))
                }
                let r = sample(0)
                let g = sample(1)
                let b = sample(2)
                plane.data[y * plane.stride + x] = UInt16((r + 2 * g + b) >> 2)
            }
        }
        return plane
    }

    /// `Parallel::ICPP::FilterGauss_16u_C1R(plane, region, margin, 0.6*margin)`
    /// decoded end to end against the binary (the primitive
    /// `ICPP_FilterGauss_Sigma_16u_C1R` 0x619704, the REF loops 0x6675e0 /
    /// 0x668af0 - on ARM the dispatch always takes the REF path):
    ///
    /// - The kernel: per tap `f32(exp(-k*k/(2*sigma*sigma)))` (the double exp
    ///   of the f64 quotient, narrowed to Float32), summed in Double over
    ///   the widened Float32 values, `inv = f32(1/sum)`, `w = f32(w*inv)`.
    ///   Sigma is the stage's Float32 `0.6*margin`.
    /// - The COLUMN (vertical) pass runs first over the group's own rows,
    ///   reading the luma plane's rows for the +/-margin input (the stage's
    ///   tile copy fills the top/bottom margin from the plane); then the ROW
    ///   pass runs over the uint16 intermediate with ZERO rings beyond the
    ///   tile's columns (the tile's left/right padding is never filled).
    /// - Both passes accumulate in Float32 per tap (`fmul` then `fadd`, the
    ///   weights walked in reverse - value-identical to the natural order
    ///   for the symmetric kernel), clamp to [0, 65535], `frintx` (round
    ///   half to even per the FP mode) and `fcvtzs` to uint16 after EACH
    ///   pass.
    ///
    /// The tile spans the group's rows and the group's columns expanded by
    /// the margin on each side (the probes pin it: the archived 11x12
    /// record with margin 2 becomes the 15x12 tile). The parallel stage's
    /// row banding does not affect the values: every band reads the same
    /// luma rows around its output and the same zero-ringed columns, so
    /// the union of the bands equals this single-tile computation.
    static func gauss16(
        plane: NativeAutoSourceSearch.Grey16Plane,
        x rectX: Int,
        y rectY: Int,
        w rectW: Int,
        h rectH: Int,
        margin: Int
    ) -> [UInt16] {
        let taps = 2 * margin + 1
        let sigma = Float(margin) * 0.6
        let twoSigmaSq = 2 * Double(sigma) * Double(sigma)
        var raw = [Float](repeating: 0, count: taps)
        for k in -margin...margin {
            raw[k + margin] = Float(exp(-Double(k * k) / twoSigmaSq))
        }
        var total = 0.0
        for w in raw { total += Double(w) }
        let inv = Float(1.0 / total)
        let weights = raw.map { $0 * inv }

        func clampRound(_ acc: Float) -> UInt16 {
            var v = acc
            if v > 65535 { v = 65535 }
            if v < 0 { v = 0 }
            return UInt16(v.rounded(.toNearestOrEven))
        }

        // Vertical pass: the input margin comes from the plane itself.
        var inter = [UInt16](repeating: 0, count: rectW * rectH)
        for j in 0..<rectH {
            for i in 0..<rectW {
                var acc: Float = 0
                for k in 0..<taps {
                    var yy = rectY + j - margin + k
                    yy = min(max(yy, 0), plane.height - 1)
                    let v = Float(plane.data[yy * plane.stride + rectX + i])
                    acc = acc + weights[taps - 1 - k] * v
                }
                inter[j * rectW + i] = clampRound(acc)
            }
        }

        // Horizontal pass over the intermediate; the window reads ZERO
        // outside the tile (the tile's horizontal padding is unfilled).
        var out = [UInt16](repeating: 0, count: rectW * rectH)
        for j in 0..<rectH {
            for i in 0..<rectW {
                var acc: Float = 0
                for k in 0..<taps {
                    let xx = i - margin + k
                    let v: Float = xx >= 0 && xx < rectW ? Float(inter[j * rectW + xx]) : 0
                    acc = acc + weights[taps - 1 - k] * v
                }
                out[j * rectW + i] = clampRound(acc)
            }
        }
        return out
    }

    /// The per-group structure tensor and its eigen decomposition
    /// (`GetDominantDirection`, 0x1284f5c..0x12851e8): over the group's
    /// pixels whose dilated coverage is strictly between 0 and 255, the
    /// horizontal and vertical central differences of the smoothed luma
    /// weighted by `127.5 - |dil - 127.5|` (the probes pin the half-unit
    /// constants) accumulate (in Float32, widened to
    /// Double) into the tensor; the eigenvalues then give the walk direction
    /// and `beta = 1 - min/max|lambda|`. A degenerate fit (direction shorter
    /// than 0.25) collapses to the horizontal default with beta 0 - which is
    /// what every plain drag produces.
    struct DirectionContext {
        var fx: Float
        var fy: Float
        var beta: Float
    }

    static func dominantDirection(
        smooth: NativeAutoSourceSearch.Grey16Plane,
        dil: NativeAutoSourceSearch.Grey8Plane,
        pixels: [(x: Int, y: Int)]
    ) -> DirectionContext {
        var d0: Double = 0
        var d1: Double = 0
        var d2: Double = 0
        var d3: Double = 0
        let width = smooth.width
        let height = smooth.height
        for pixel in pixels {
            let x = pixel.x
            let y = pixel.y
            let cov = dil.data[y * dil.stride + x]
            if cov == 0 || cov == 255 { continue }
            let weight: Float = 127.5 - abs(Float(Int(cov)) - 127.5)
            let s4 = Float(smooth.data[y * smooth.stride + min(max(x + 1, 0), width - 1)])
                - Float(smooth.data[y * smooth.stride + min(max(x - 1, 0), width - 1)])
            let s5 = Float(smooth.data[min(max(y + 1, 0), height - 1) * smooth.stride + x])
                - Float(smooth.data[min(max(y - 1, 0), height - 1) * smooth.stride + x])
            let wS4 = weight * s4
            let wS5 = weight * s5
            d2 += Double(s4 * wS4)
            d1 += Double(wS4 * s5)
            d0 += Double(s5 * wS5)
            d3 += Double(weight)
        }
        if d3 > 0 {
            let inv = 1.0 / d3
            d2 *= inv
            d1 *= inv
            d0 *= inv
        }
        let trace = d0 + d2
        let half = trace * 0.5
        let det = d0 * d2 - d1 * d1
        let root = sqrt(trace * trace * 0.25 - det)
        let lambdaPlus = half + root
        let lambdaMinus = half - root
        let absPlus = abs(Float(lambdaPlus))
        let absMinus = abs(Float(lambdaMinus))
        let lo = min(absMinus, absPlus)
        var hi = max(absMinus, absPlus)
        hi = max(hi, Float(bitPattern: 0x1E3CE508))
        let ratio = lo / hi
        let beta = Float(1) - ratio
        var d0n = max(abs(lambdaPlus - d0), abs(d1))
        d0n = max(d0n, 0.1)
        var s1 = Float(-d1 / d0n)
        var s0 = Float((lambdaPlus - d0) / d0n)
        if beta < 0.1 {
            s1 = 1
            s0 = 0
        }
        let normSquare = s1 * s1 + s0 * s0
        if normSquare < 0.0625 {
            return DirectionContext(fx: 1, fy: 0, beta: 0)
        }
        return DirectionContext(fx: s1, fy: s0, beta: beta)
    }

    /// The bilinear fetch over the RGB16 layer at a fractional position,
    /// the sampler's exact Float32 operation order (0x12892a0..0x1289398).
    static func bilinear(
        layer: NativeAutoSourceSearch.RGB16Plane,
        x: Float,
        y: Float
    ) -> (r: Float, g: Float, b: Float) {
        let x0 = Int(x.rounded(.down))
        let y0 = Int(y.rounded(.down))
        let fx = x - Float(x0)
        let fy = y - Float(y0)
        let width = layer.width
        let height = layer.height
        func tap(_ xx: Int, _ yy: Int) -> (Float, Float, Float) {
            let cx = min(max(xx, 0), width - 1)
            let cy = min(max(yy, 0), height - 1)
            let base = (cy * width + cx) * 3
            return (Float(layer.data[base]), Float(layer.data[base + 1]), Float(layer.data[base + 2]))
        }
        let (r00, g00, b00) = tap(x0, y0)
        let (r10, g10, b10) = tap(x0 + 1, y0)
        let (r01, g01, b01) = tap(x0, y0 + 1)
        let (r11, g11, b11) = tap(x0 + 1, y0 + 1)
        let oneMinusX = Float(1) - fx
        let r0 = oneMinusX * r00 + fx * r10
        let g0 = oneMinusX * g00 + fx * g10
        let b0 = oneMinusX * b00 + fx * b10
        let r1 = oneMinusX * r01 + fx * r11
        let g1 = oneMinusX * g01 + fx * g11
        let b1 = oneMinusX * b01 + fx * b11
        let oneMinusY = Float(1) - fy
        return (oneMinusY * r0 + fy * r1,
                oneMinusY * g0 + fy * g1,
                oneMinusY * b0 + fy * b1)
    }

    // MARK: - The connected components

    /// One `IdentifyMarkedRegions_BASE<uint16_t>` group: the pixels of a
    /// component of the dilated coverage, with its bounds. The bounds are
    /// the native record's exclusive edges (`left`, `right`, `top`,
    /// `bottom`): the caller's size test is
    /// `right - left >= 5 && bottom - top > 4`.
    private struct Group {
        var pixels: [(x: Int, y: Int)]
        var left: Int
        var right: Int
        var top: Int
        var bottom: Int
    }

    /// The faithful `IdentifyMarkedRegions_BASE<uint16_t>` scan
    /// (ImageCore 0x1286c48). Row-major over the labeling region from
    /// `max(x, 1)`; the causal neighbors are the pixel above and the pixel
    /// left; a union-find table resolves labels to their minimum
    /// representative and merges the per-label bounds records.
    ///
    /// The binary's 8-zero fast path advances the cursor by NINE, not
    /// eight: the `add w19, w19, #8` at 0x1286fdc falls straight through
    /// to the loop's `add w19, w19, #1` at 0x1286fe0, so the ninth pixel
    /// of an all-zero byte run is never examined. Its label stays 0 (the
    /// buffer is pre-zeroed), so a nonzero mask pixel landing exactly
    /// there is NOT inpainted - the heal-inpaint-shapes probes pin this:
    /// the wide drag's (144,82)/(144,83)/(144,117), the tall drag's
    /// (189,39)/(182,45)/(180,152)/(189,161) and the tiny brush's
    /// (198,94)/(198,106) all sit at `region.x + 9k + 8` after a zero
    /// run, and the native leaves them at conf 255. The skip's absolute
    /// positions depend on the region's x origin, so the region law
    /// (`CDrawBuf::BoundRectScaled`) matters to the byte level.
    private static func groups(
        dil: NativeAutoSourceSearch.Grey8Plane,
        region: Region
    ) -> [Group] {
        let width = dil.width
        let height = dil.height
        let stride = dil.stride
        let regionX = max(region.minX, 1)
        let regionY = max(region.minY, 1)
        let right = min(region.maxX + 1, width)
        let bottom = min(region.maxY + 1, height)

        var labels = [Int](repeating: 0, count: width * height)
        var lut = Array(0...255)
        var records: [Int: (left: Int, right: Int, top: Int, bottom: Int)] = [:]
        var nextID = 1

        func resolve(_ label: Int) -> Int {
            var root = label
            while lut[root] != root {
                root = lut[root]
            }
            return root
        }

        for row in regionY..<bottom {
            var x = regionX
            while x < right {
                if x <= right - 8 {
                    var allZero = true
                    for xx in x..<(x + 8) where dil.data[row * stride + xx] != 0 {
                        allZero = false
                        break
                    }
                    if allZero {
                        x += 9
                        continue
                    }
                }
                let index = row * width + x
                if dil.data[row * stride + x] != 0 {
                    let above = row > 0 ? labels[index - width] : 0
                    let left = x > 0 ? labels[index - 1] : 0
                    var assigned: Int
                    if above == 0 {
                        nextID += 1
                        lut[nextID] = nextID
                        records[nextID] = (left: x, right: x + 1, top: row, bottom: row + 1)
                        assigned = nextID
                    } else {
                        let resolvedAbove = resolve(above)
                        if left == 0 || left == above {
                            assigned = resolvedAbove
                        } else {
                            let resolvedLeft = resolve(left)
                            if resolvedLeft == resolvedAbove {
                                assigned = resolvedAbove
                            } else {
                                let root = min(resolvedLeft, resolvedAbove)
                                let other = max(resolvedLeft, resolvedAbove)
                                lut[resolvedLeft] = root
                                lut[resolvedAbove] = root
                                var merged = records[root]!
                                let old = records[other]!
                                merged.left = min(merged.left, old.left)
                                merged.right = max(merged.right, old.right)
                                merged.top = min(merged.top, old.top)
                                merged.bottom = max(merged.bottom, old.bottom)
                                records[root] = merged
                                records[other] = nil
                                assigned = root
                            }
                        }
                    }
                    labels[index] = assigned
                    let root = resolve(assigned)
                    if var record = records[root] {
                        record.left = min(record.left, x)
                        record.right = max(record.right, x + 1)
                        record.top = min(record.top, row)
                        record.bottom = max(record.bottom, row + 1)
                        records[root] = record
                    }
                }
                x += 1
            }
        }

        var result: [Group] = []
        for (id, record) in records {
            var pixels: [(x: Int, y: Int)] = []
            for row in record.top..<record.bottom {
                for x in record.left..<record.right {
                    let index = row * width + x
                    guard labels[index] != 0, resolve(labels[index]) == id else { continue }
                    pixels.append((x, row))
                }
            }
            result.append(Group(pixels: pixels, left: record.left, right: record.right,
                                top: record.top, bottom: record.bottom))
        }
        return result
    }

    // MARK: - The pipeline

    /// The full `SimpleInpaintingLocked` over an RGB16 layer and its
    /// rasterized coverage: returns the inpainted layer and the Grey8
    /// scratch output (`255 - coverage` where inpainted, 255 elsewhere).
    ///
    /// Byte parity: `inpaint(raw.bin, cover.bin) == (rgb.bin, conf.bin)` on
    /// the frozen probe buffers. The Float32 operation order matches the
    /// binary: `acc += w * sample` per walk in +then- order, the flag sums
    /// the same weights, `sampled = (1/flag) * acc` (a reciprocal then a
    /// multiply, not a divide), and the blend is
    /// `(1-beta) * old + beta * sampled` with `beta = coverage * betaScale`,
    /// converted with fcvtzs (truncation).
    public static func inpaint(
        layer: NativeAutoSourceSearch.RGB16Plane,
        cover: NativeAutoSourceSearch.Grey8Plane,
        region: Region
    ) -> (rgb: NativeAutoSourceSearch.RGB16Plane, conf: NativeAutoSourceSearch.Grey8Plane) {
        let width = layer.width
        let height = layer.height
        let dil = dilate5x5(cover: cover)
        var out = NativeAutoSourceSearch.RGB16Plane(data: layer.data, width: width, height: height)
        var conf = NativeAutoSourceSearch.Grey8Plane(
            data: [UInt8](repeating: 0xFF, count: NativeAutoSourceSearch.roundUp32(width) * height),
            width: width, height: height)

        // The luma fit runs once per group: `CalculateLuma` fills the grey
        // plane, the gaussian (radius and sigma both `0.6 * margin`-derived)
        // smooths it, and the structure tensor of the group's soft edge gives
        // the walk direction plus the combine weight. Plain drags degenerate
        // to the horizontal default with beta 0, which reduces the blend to
        // the plain law the frozen probes pinned.
        let luma = lumaPlane(layer: layer)

        for group in groups(dil: dil, region: region) {
            // The group takes the diffusion path only when
            // `right - left >= 5 && bottom - top > 4` on the record's
            // bounds (0x1284138..40).
            guard group.right - group.left >= 5, group.bottom - group.top > 4 else { continue }

            let margin = min(4, min(group.right - group.left, group.bottom - group.top) >> 2)

            // The stage's smoothed plane is a FRESH copy of the luma per
            // group (the probes read a different allocation per group),
            // with only this group's rect smoothed: the columns expanded
            // by the margin on each side, the group's own rows. The
            // tensor's central differences read beyond the group's rows
            // and land on the raw luma, which the frozen probes pin (the
            // overlap group's row-24 reads equal the unsmoothed luma).
            let tileX = group.left - margin
            let tileW = (group.right - group.left) + 2 * margin
            let tileH = group.bottom - group.top
            let tile = gauss16(
                plane: luma, x: tileX, y: group.top,
                w: tileW, h: tileH, margin: margin)
            // Only the RECORD's rect is written back into the plane copy -
            // the tile's margin columns stay raw luma, which the frozen
            // probes pin: the tall group's x-1 and x+1 reads beyond the
            // record equal the unsmoothed luma exactly.
            var smoothed = luma
            for j in 0..<tileH {
                for i in 0..<(group.right - group.left) {
                    smoothed.data[(group.top + j) * smoothed.stride + group.left + i] =
                        tile[j * tileW + margin + i]
                }
            }

            // The native iterates the expanded group bounds row-major with a
            // label check; the component's pixels in row-major order are the
            // same set.
            let pixels = group.pixels.sorted { a, b in
                a.y != b.y ? a.y < b.y : a.x < b.x
            }
            let direction = dominantDirection(smooth: smoothed, dil: dil, pixels: pixels)
            // The native's walk direction is in whole pixels; the walk's
            // radius counts half pixels, so the fetch direction halves.
            let fx = direction.fx * 0.5
            let fy = direction.fy * 0.5

            for pixel in pixels {
                let x = pixel.x
                let y = pixel.y
                let coverage = dil.data[y * dil.stride + x]
                guard coverage != 0 else { continue }

                let forward = walk(dil: dil, originX: x, originY: y, fx: fx, fy: fy)
                let backward = walk(dil: dil, originX: x, originY: y, fx: -fx, fy: -fy)

                var accR: Float = 0
                var accG: Float = 0
                var accB: Float = 0
                var flag: Float = 0
                var forwardSample: (r: Float, g: Float, b: Float)?
                var backwardSample: (r: Float, g: Float, b: Float)?
                for w in [forward, backward] {
                    // The fetch clamps to [1, w-2] x [1, h-2] like the
                    // binary's rect bounds and bilinearly samples the layer
                    // (an exact tap when the direction is axis aligned).
                    let sx = min(max(w.exitX, 1), Float(width - 2))
                    let sy = min(max(w.exitY, 1), Float(height - 2))
                    let s = bilinear(layer: layer, x: sx, y: sy)
                    if forwardSample == nil {
                        forwardSample = s
                    } else {
                        backwardSample = s
                    }
                    accR = accR + w.weight * s.r
                    accG = accG + w.weight * s.g
                    accB = accB + w.weight * s.b
                    flag = flag + w.weight
                }

                let t = Float(coverage) * betaScale
                let oneMinus = 1 - t
                // The combine weight: `beta * coverage`, scaled by the
                // group's fitted anisotropy.
                let seed = direction.beta * Float(coverage)

                var confValue = oneMinus * 255
                if flag > 0, let f = forwardSample, let b = backwardSample {
                    // The two walks' R, G and B samples, each clamped to
                    // at least 1, pair into min/max ratios; the smallest
                    // one scales the seed before it joins the validity
                    // lane (the probes pin the G pair: dropping it leaves
                    // exactly one conf byte off on the overlap scenario).
                    let r1 = max(f.r, 1)
                    let r2 = max(b.r, 1)
                    let g1 = max(f.g, 1)
                    let g2 = max(b.g, 1)
                    let b1 = max(f.b, 1)
                    let b2 = max(b.b, 1)
                    let ratioR = min(r1, r2) / max(r1, r2)
                    let ratioG = min(g1, g2) / max(g1, g2)
                    let ratioB = min(b1, b2) / max(b1, b2)
                    let ratio = min(ratioR, ratioG, ratioB)
                    confValue = oneMinus * 255 + t * (ratio * seed)

                    let inv = 1 / flag
                    let sampled: [Float] = [inv * accR, inv * accG, inv * accB]

                    let oldBase = (y * width + x) * 3
                    for channel in 0..<3 {
                        let old = Float(layer.data[oldBase + channel])
                        let value = oneMinus * old + t * sampled[channel]
                        let clamped = min(max(value, 0), 65535)
                        out.data[oldBase + channel] = UInt16(Int(clamped))
                    }
                }
                // The Grey8 validity lane: fcvtzs-truncated, clamped to
                // [0, 255].
                let clampedConf = min(max(confValue, 0), 255)
                conf.data[y * conf.stride + x] = UInt8(Int(clampedConf))
            }
        }
        return (out, conf)
    }
}
