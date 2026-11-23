/// The simple, single-Vec zone built by CZoneMap::CalculateSimpleZoneMap.
/// IDs are either background or 10000; no overlap, paint histories or
/// serialized multi-zone data are inferred from this drawing.
struct NativeRepairSimpleZone {
    let width: Int, height: Int
    private let columns: Int, rows: Int
    private let left: Int, top: Int, right: Int, bottom: Int
    private let active: [Bool]

    init?(drawing: NativeMaskArchive.Raster) {
        let w = drawing.width, h = drawing.height
        let (count, overflow) = w.multipliedReportingOverflow(by: h)
        guard (1...Int(Int32.max) / 2).contains(w), (1...Int(Int32.max) / 2).contains(h),
              !overflow, count == drawing.pixels.count else { return nil }
        let cols = (w + 3) / 4, rows = (h + 3) / 4
        var block = [Bool](repeating: false, count: cols * rows)
        // 0x1294948..0x1295048 assigns the whole 4x4 block as soon as
        // any one of its raw drawing bytes is nonzero.
        for (i, sample) in drawing.pixels.enumerated() where sample != 0 {
            let x = (i % w) / 4, y = (i / w) / 4
            block[y * cols + x] = true
        }
        self.init(width: w, height: h, active: block)
    }

    init?(width: Int, height: Int, active: [Bool]) {
        guard (1...Int(Int32.max) / 2).contains(width), (1...Int(Int32.max) / 2).contains(height) else { return nil }
        let cols = (width + 3) / 4, rows = (height + 3) / 4
        guard active.count == cols * rows else { return nil }
        var left = cols, top = rows, right = 0, bottom = 0
        for (i, occupied) in active.enumerated() where occupied {
            let x = i % cols, y = i / cols
            left = min(left, x); top = min(top, y)
            right = max(right, x + 1); bottom = max(bottom, y + 1)
        }
        guard right > left, bottom > top else { return nil }
        self.width = width; self.height = height
        self.columns = cols; self.rows = rows
        self.left = left; self.top = top; self.right = right; self.bottom = bottom
        self.active = active
    }

    var bounds: NativeHealGainAnalysis.Bounds {
        .init(x: 4 * left, y: 4 * top, width: min(width, 4 * right) - 4 * left,
              height: min(height, 4 * bottom) - 4 * top)
    }

    var storedBounds: [Int] { [4 * left, 4 * right, 4 * top, 4 * bottom] }

    /// GetZoneMask crops to the zone box with a zero halo, then resizes 2x.
    func analysisWeight(x: Int, y: Int) -> UInt8 {
        guard x >= 4 * left, y >= 4 * top, x < 4 * right, y < 4 * bottom else { return 0 }
        let weights = interpolated(x, y, minX: 2 * left, minY: 2 * top,
                                   maxX: 2 * right - 1, maxY: 2 * bottom - 1, zeroHalo: true)
        return UInt8((weights + 8) / 16)
    }

    /// At unit RAW scale ApplyZoneMap interpolates the global map, including
    /// unpainted background. The central block supplies the candidate IDs.
    func renderWeight(x: Int, y: Int) -> Float {
        guard x >= 0, y >= 0, x < width, y < height, active[(y / 4) * columns + (x / 4)] else { return 0 }
        return Float(interpolated(x, y, minX: 0, minY: 0,
                                  maxX: 2 * columns - 1, maxY: 2 * rows - 1, zeroHalo: false)) / 16
    }

    func isFastInterior(x: Int, y: Int) -> Bool {
        guard x >= 0, y >= 0, x < width, y < height else { return false }
        let bx = x / 4, by = y / 4
        for j in max(0, by - 1)...min(rows - 1, by + 1) {
            for i in max(0, bx - 1)...min(columns - 1, bx + 1) where !active[j * columns + i] { return false }
        }
        return true
    }

    static func average(source: Float, background: Float, repairWeight: Float) -> Float {
        let backgroundWeight = 255 - repairWeight
        let reciprocal = Float(1) / (repairWeight + backgroundWeight)
        return (source * repairWeight + background * backgroundWeight) * reciprocal
    }

    private func interpolated(_ x: Int, _ y: Int, minX: Int, minY: Int, maxX: Int, maxY: Int, zeroHalo: Bool) -> Int {
        // A half-grid sample occupies two pixels. The center-aligned lookup
        // x*0.5-0.25 has exactly 1/4 or 3/4 as its fractional coordinate.
        let xi = x / 2 - (x.isMultiple(of: 2) ? 1 : 0)
        let yi = y / 2 - (y.isMultiple(of: 2) ? 1 : 0)
        let fx = x.isMultiple(of: 2) ? 3 : 1
        let fy = y.isMultiple(of: 2) ? 3 : 1
        func sample(_ vx: Int, _ vy: Int) -> Int {
            if zeroHalo, vx < minX || vy < minY || vx > maxX || vy > maxY { return 0 }
            let bx = min(max(vx, minX), maxX) / 2, by = min(max(vy, minY), maxY) / 2
            return active[by * columns + bx] ? 255 : 0
        }
        let upper = (4 - fx) * sample(xi, yi) + fx * sample(xi + 1, yi)
        let lower = (4 - fx) * sample(xi, yi + 1) + fx * sample(xi + 1, yi + 1)
        return (4 - fy) * upper + fy * lower
    }
}
