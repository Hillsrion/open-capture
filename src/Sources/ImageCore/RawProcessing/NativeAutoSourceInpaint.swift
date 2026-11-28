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

    /// One `IdentifyMarkedRegions_BASE<uint16_t>` group: the pixels of an
    /// 8-connected component of the dilated coverage, with its bounds.
    private struct Group {
        var pixels: [(x: Int, y: Int)]
        var minX: Int
        var maxX: Int
        var minY: Int
        var maxY: Int
    }

    private static func groups(
        dil: NativeAutoSourceSearch.Grey8Plane,
        region: Region
    ) -> [Group] {
        let width = dil.width
        let height = dil.height
        let regionMinX = max(region.minX, 0)
        let regionMaxX = min(region.maxX, width - 1)
        let regionMinY = max(region.minY, 0)
        let regionMaxY = min(region.maxY, height - 1)
        var visited = [Bool](repeating: false, count: width * height)
        var result: [Group] = []
        for y in regionMinY...regionMaxY {
            for x in regionMinX...regionMaxX {
                guard !visited[y * width + x], dil.data[y * dil.stride + x] != 0 else { continue }
                var stack = [(x, y)]
                visited[y * width + x] = true
                var pixels: [(x: Int, y: Int)] = []
                var minX = x, maxX = x, minY = y, maxY = y
                while let (cx, cy) = stack.popLast() {
                    pixels.append((cx, cy))
                    if cx < minX { minX = cx }
                    if cx > maxX { maxX = cx }
                    if cy < minY { minY = cy }
                    if cy > maxY { maxY = cy }
                    for dy in -1...1 {
                        for dx in -1...1 {
                            let nx = cx + dx
                            let ny = cy + dy
                            // The labeling never leaves the drawing's region:
                            // pixels outside it stay unlabeled and skip the
                            // diffusion (the probe's col-90 halo).
                            guard nx >= regionMinX, nx <= regionMaxX,
                                  ny >= regionMinY, ny <= regionMaxY else { continue }
                            guard !visited[ny * width + nx], dil.data[ny * dil.stride + nx] != 0 else { continue }
                            visited[ny * width + nx] = true
                            stack.append((nx, ny))
                        }
                    }
                }
                result.append(Group(pixels: pixels, minX: minX, maxX: maxX, minY: minY, maxY: maxY))
            }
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
            // The group takes the diffusion path only when at least 5x5
            // (`width >= 5 && height > 4` on the component's bounds).
            let groupWidth = group.maxX - group.minX
            let groupHeight = group.maxY - group.minY
            guard groupWidth >= 5, groupHeight > 4 else { continue }

            // Wide groups sweep along y, tall or square groups along x (the
            // stage's direction pair). The fixture exercises the horizontal
            // pair (fx, fy) = (+-0.5, 0); the vertical pair mirrors it.
            let horizontal = groupWidth <= groupHeight
            let fx: Float = horizontal ? 0.5 : 0
            let fy: Float = horizontal ? 0 : 0.5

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
