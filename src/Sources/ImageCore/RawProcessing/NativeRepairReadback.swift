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

        func contains(x: Int, y: Int) -> Bool { x >= left && x < right && y >= top && y < bottom }

        func bitmapRect(rawHeight: Int) -> CGRect {
            CGRect(x: left, y: rawHeight - bottom, width: width, height: height)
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
