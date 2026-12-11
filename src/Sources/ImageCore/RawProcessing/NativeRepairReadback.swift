import CoreGraphics
import CoreImage

/// Reads bounded rectangles of the full RAW grid. Rectangles and bitmap
/// rows are top-down here; Core Image alone uses bottom-left rectangles.
enum NativeRepairReadback {
    static let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    static let maximumPatchPixels = 4 * 1024 * 1024
    private static let context = CIContext(options: [
        .workingColorSpace: colorSpace,
        .workingFormat: CIFormat.RGBAf,
        .cacheIntermediates: false
    ])

    struct RawRect {
        let left: Int, top: Int, width: Int, height: Int
        var right: Int { left + width }
        var bottom: Int { top + height }
        var area: Int { width * height }

        func contains(x: Int, y: Int) -> Bool { x >= left && x < right && y >= top && y < bottom }

        func bitmapRect(rawHeight: Int) -> CGRect {
            CGRect(x: left, y: rawHeight - bottom, width: width, height: height)
        }

        func intersecting(_ other: Self) -> Self? {
            let x = max(left, other.left), y = max(top, other.top)
            let w = min(right, other.right) - x, h = min(bottom, other.bottom) - y
            guard w > 0, h > 0 else { return nil }
            return .init(left: x, top: y, width: w, height: h)
        }

        func expandingToDrawingTiles(width: Int, height: Int) -> Self {
            // BoundRectScaled(1) at 0x124d698 starts with CDrawBuf's
            // occupied 64x64 Gray8 tile bounds, not the last painted pixel.
            let x = (left / 64) * 64, y = (top / 64) * 64
            let r = min(width, (right + 63) / 64 * 64), b = min(height, (bottom + 63) / 64 * 64)
            return .init(left: x, top: y, width: r - x, height: b - y)
        }

        static func coverage(of raster: NativeMaskArchive.Raster) -> Self? {
            guard (1...Int(Int32.max) / 2).contains(raster.width), (1...Int(Int32.max) / 2).contains(raster.height),
                  raster.pixels.count == raster.width * raster.height else { return nil }
            var left = raster.width, top = raster.height, right = 0, bottom = 0
            for (i, value) in raster.pixels.enumerated() where value != 0 {
                let x = i % raster.width, y = i / raster.width
                left = min(left, x); right = max(right, x + 1)
                top = min(top, y); bottom = max(bottom, y + 1)
            }
            guard right > left, bottom > top else { return nil }
            return .init(left: left, top: top, width: right - left, height: bottom - top)
        }

        func occupiedRegions(in raster: NativeMaskArchive.Raster, side: Int) -> [Self] {
            var regions: [Self] = []
            for top in stride(from: top, to: bottom, by: side) {
                let height = min(side, bottom - top)
                for left in stride(from: left, to: right, by: side) {
                    let width = min(side, right - left)
                    let isPainted = (top..<(top + height)).contains { y in
                        let start = y * raster.width + left
                        return raster.pixels[start..<(start + width)].contains { $0 != 0 }
                    }
                    if isPainted { regions.append(.init(left: left, top: top, width: width, height: height)) }
                }
            }
            return regions
        }

        func reflected(dx: Int32, dy: Int32, width: Int, height: Int) -> Self? {
            let xs = (left..<right).map { NativeSimpleClone.reflected(Int32($0) &+ dx, limit: width - 1) }
            let ys = (top..<bottom).map { NativeSimpleClone.reflected(Int32($0) &+ dy, limit: height - 1) }
            guard let x = xs.min(), let y = ys.min(), let maxX = xs.max(), let maxY = ys.max() else { return nil }
            return .init(left: x, top: y, width: maxX - x + 1, height: maxY - y + 1)
        }
    }

    static func read(_ image: CIImage, rawRect: RawRect, width: Int, height: Int) -> [Float]? {
        guard image.extent == CGRect(x: 0, y: 0, width: width, height: height),
              rawRect.left >= 0, rawRect.top >= 0, rawRect.width > 0, rawRect.height > 0,
              rawRect.left <= width, rawRect.top <= height, rawRect.width <= width - rawRect.left,
              rawRect.height <= height - rawRect.top, rawRect.width <= maximumPatchPixels / rawRect.height else { return nil }
        var rgba = [Float](repeating: 0, count: rawRect.width * rawRect.height * 4)
        rgba.withUnsafeMutableBytes { bytes in
            if let address = bytes.baseAddress {
                context.render(image, toBitmap: address, rowBytes: rawRect.width * 16,
                               bounds: rawRect.bitmapRect(rawHeight: height), format: .RGBAf, colorSpace: colorSpace)
            }
        }
        guard rgba.allSatisfy(\.isFinite), stride(from: 3, to: rgba.count, by: 4).allSatisfy({ rgba[$0] == 1 })
        else { return nil }
        return rgba
    }
}
