import Foundation

extension NativeMaskArchive.Raster {
    /// CDrawBuf::Fill 0x1253bfc: grayscale hole filling, not an opaque rectangle.
    /// Empty drawings are the exception: MakeConstantLocked(1), still type 0.
    public func fillingHoles(maximumPixels: Int = 64 * 1024 * 1024) throws -> Self {
        let count = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !count.overflow, count.partialValue == pixels.count else {
            throw NativeMaskArchive.RasterError.malformedRaster
        }
        guard maximumPixels > 0, pixels.count <= maximumPixels else {
            throw NativeMaskArchive.RasterError.pixelLimitExceeded
        }
        var left = width, right = 0, top = height, bottom = 0
        for i in pixels.indices where pixels[i] != 0 {
            let x = i % width, y = i / width
            left = min(left, x); right = max(right, x + 1)
            top = min(top, y); bottom = max(bottom, y + 1)
        }
        if right == 0 {
            return Self(width: width, height: height, pixels: Array(repeating: 255, count: pixels.count))
        }
        // BoundRect 0x124a248 examines native 64x64 subblock coverage, not the
        // exact nonzero pixel outline. Clip the allocated-block bounds to image.
        left = (left / 64) * 64; top = (top / 64) * 64
        right = min(width, ((right + 63) / 64) * 64)
        bottom = min(height, ((bottom + 63) / 64) * 64)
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
