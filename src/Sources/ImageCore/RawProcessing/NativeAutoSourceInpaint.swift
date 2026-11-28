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
        var exitX: Int
        var exitY: Int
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
            // fx, fy are +-0.5 and r stays even, so the read position is
            // integral; the native rounds (fcvtas) before the mask load.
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
        let dx = Int(fx * r)
        let dy = Int(fy * r)
        let distance = abs(dx) + abs(dy)
        return Walk(exitX: originX + dx, exitY: originY + dy,
                    weight: 1 / Float(distance))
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

        for group in groups(dil: dil, region: region) {
            // The group takes the diffusion path only when
            // `right - left >= 5 && bottom - top > 4` on the record's
            // bounds (0x1284138..40).
            guard group.right - group.left >= 5, group.bottom - group.top > 4 else { continue }

            // The walk is always horizontal: (fx, fy) = (+-0.5, 0) for every
            // group. The native does compute a `width > height ? (0, 1.0) :
            // (1.0, 0)` fcsel pair (0x128414c..54), but the heal-inpaint-
            // shapes probes pin the taps for a WIDE group (129x46, the wide
            // drag) on the pixel's own ROW (the row's odd-x sample values),
            // exactly like the tall/square groups already decoded from the
            // frozen probe - so the pair feeds some other stage (likely the
            // banding/iteration direction), not the walk axis.
            let fx: Float = 0.5
            let fy: Float = 0

            // The native iterates the expanded group bounds row-major with a
            // label check; the component's pixels in row-major order are the
            // same set.
            let pixels = group.pixels.sorted { a, b in
                a.y != b.y ? a.y < b.y : a.x < b.x
            }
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
                for w in [forward, backward] {
                    // The fetch: the exit is integral, so the native's
                    // bilinear reads the exact pixel (clamped to [1, w-2]
                    // like the binary's rect bounds).
                    let sx = min(max(w.exitX, 1), width - 2)
                    let sy = min(max(w.exitY, 1), height - 2)
                    let base = (sy * width + sx) * 3
                    accR = accR + w.weight * Float(layer.data[base])
                    accG = accG + w.weight * Float(layer.data[base + 1])
                    accB = accB + w.weight * Float(layer.data[base + 2])
                    flag = flag + w.weight
                }

                let beta = Float(coverage) * betaScale
                let oneMinus = 1 - beta
                // The Grey8 validity lane: (1-beta) * 255, fcvtzs-truncated.
                let confValue = min(max(oneMinus * 255, 0), 255)
                conf.data[y * conf.stride + x] = UInt8(Int(confValue))

                guard flag > 0 else { continue }
                let inv = 1 / flag
                let sampled: [Float] = [inv * accR, inv * accG, inv * accB]

                let oldBase = (y * width + x) * 3
                for channel in 0..<3 {
                    let old = Float(layer.data[oldBase + channel])
                    let value = oneMinus * old + beta * sampled[channel]
                    let clamped = min(max(value, 0), 65535)
                    out.data[oldBase + channel] = UInt16(Int(clamped))
                }
            }
        }
        return (out, conf)
    }
}
