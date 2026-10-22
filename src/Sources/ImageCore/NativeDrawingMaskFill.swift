import Foundation

extension NativeMaskArchive.Raster {
    /// Allocation produced by the canonical drawing writer (zero tiles omitted).
    public func canonicalDrawingAllocation(maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive.DrawingAllocation {
        try validateFillInput(maximumPixels: maximumPixels)
        var left = width, right = 0, top = height, bottom = 0
        for i in pixels.indices where pixels[i] != 0 {
            let x = i % width, y = i / width
            left = min(left, x); right = max(right, x + 1)
            top = min(top, y); bottom = max(bottom, y + 1)
        }
        guard right != 0 else { return .empty }
        left = (left / 64) * 64; top = (top / 64) * 64
        right = min(width, ((right + 63) / 64) * 64)
        bottom = min(height, ((bottom + 63) / 64) * 64)
        return .bounds(x: left, y: top, width: right - left, height: bottom - top)
    }

    private func validateFillInput(maximumPixels: Int) throws {
        let count = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !count.overflow, count.partialValue == pixels.count else {
            throw NativeMaskArchive.RasterError.malformedRaster
        }
        guard maximumPixels > 0, pixels.count <= maximumPixels else { throw NativeMaskArchive.RasterError.pixelLimitExceeded }
    }

    /// CDrawBuf::Fill 0x1253bfc: grayscale hole filling, not an opaque rectangle.
    /// Empty drawings are the exception: MakeConstantLocked(1), still type 0.
    public func fillingHoles(allocation: NativeMaskArchive.DrawingAllocation? = nil,
                             maximumPixels: Int = 64 * 1024 * 1024) throws -> Self {
        try validateFillInput(maximumPixels: maximumPixels)
        // Pixels alone cannot identify referenced all-zero/off-image edge blocks.
        let allocation = try allocation ?? canonicalDrawingAllocation(maximumPixels: maximumPixels)
        let left: Int, right: Int, top: Int, bottom: Int
        switch allocation {
        case .empty:
            return Self(width: width, height: height, pixels: Array(repeating: 255, count: pixels.count))
        case let .bounds(x, y, w, h):
            guard w > 0, h > 0, w <= width, h <= height, x >= 0, y >= 0,
                  x <= width - w, y <= height - h else { throw NativeMaskArchive.RasterError.malformedRaster }
            left = x; right = x + w; top = y; bottom = y + h
        }
        var result = pixels
        for y in top..<bottom {
            for x in left..<right {
                if x > left, x < right - 1, y > top, y < bottom - 1 { result[y * width + x] = 255 }
            }
        }
        guard right - left > 2, bottom - top > 2 else { return Self(width: width, height: height, pixels: result) }
        var stableSweeps = 0
        // The original caps this at SIX directional sweeps (0x1254154..168),
        // rather than converging indefinitely. Row order and diagonals matter.
        for sweep in 0..<6 {
            var changed = false
            let down = sweep % 2 == 0
            let rows = down ? Array((top + 1)..<(bottom - 1)) : Array(((top + 1)..<(bottom - 1)).reversed())
            let vertical = down ? -width : width
            for y in rows {
                for x in (left + 1)..<(right - 1) {
                    let i = y * width + x
                    let value = max(pixels[i], min(result[i - 1], min(result[i + vertical - 1], result[i + vertical])))
                    if value < result[i] { result[i] = value; changed = true }
                }
                for x in ((left + 1)..<(right - 1)).reversed() {
                    let i = y * width + x
                    let value = max(pixels[i], min(result[i + 1], min(result[i + vertical + 1], result[i + vertical])))
                    if value < result[i] { result[i] = value; changed = true }
                }
            }
            stableSweeps = changed ? 0 : stableSweeps + 1
            if stableSweeps >= 2 { break }
        }
        return Self(width: width, height: height, pixels: result)
    }
}
