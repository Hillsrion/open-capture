import CoreGraphics
import CoreImage
import Foundation

/// Composites a simple Cover on an unscaled RAW source grid. Read back only
/// the covered rectangle and the reflected source, in linear Float32 RGB.
final class NativeCloneRenderOperation: ImageOperation {
    private static let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private static let readback = CIContext(options: [
        .workingColorSpace: colorSpace,
        .workingFormat: CIFormat.RGBAf,
        .cacheIntermediates: false
    ])

    func execute(input: CIImage, settings: IC_ProcessSettings,
                 parameters: SImageOperationAllParameters) -> CIImage {
        guard parameters.allowsNativeClone, let clone = settings.simpleNativeClone else { return input }
        return Self.apply(input: input, clone: clone.input, opacity: clone.opacity) ?? input
    }

    static func apply(input: CIImage, clone: NativeCloneRenderInput, opacity: Float) -> CIImage? {
        let imageWidth = clone.raster.width, imageHeight = clone.raster.height
        let extent = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        guard input.extent == extent, opacity.isFinite, (0...1).contains(opacity) else { return nil }
        guard opacity > 0, clone.shiftX != 0 || clone.shiftY != 0 else { return input }

        // Drawing rows, Clone offsets and bitmap rows are top-down. Only
        // the rectangle's origin is in Core Image's bottom-left coordinates.
        let box = clone.coveredPixels
        let minX = Int(box.minX), minY = Int(box.minY)
        let width = Int(box.width), height = Int(box.height)
        let sourceX = (minX..<(minX + width)).map {
            NativeSimpleClone.reflected(Int32($0) &+ clone.shiftX, limit: imageWidth - 1)
        }
        let sourceY = (minY..<(minY + height)).map {
            NativeSimpleClone.reflected(Int32($0) &+ clone.shiftY, limit: imageHeight - 1)
        }
        guard let srcLeft = sourceX.min(), let srcRight = sourceX.max(),
              let srcTop = sourceY.min(), let srcBottom = sourceY.max() else { return nil }
        let srcWidth = srcRight - srcLeft + 1
        let sourceRect = CGRect(x: srcLeft, y: imageHeight - 1 - srcBottom, width: srcWidth,
                                height: srcBottom - srcTop + 1)
        let destinationRect = CGRect(x: minX, y: imageHeight - minY - height, width: width, height: height)
        let immutableSource = readPixels(input, rect: sourceRect)
        var destination = readPixels(input, rect: destinationRect)
        // RAW has no input alpha. Avoid compositing a failed or translucent
        // readback over the photograph as if it were the native opaque RGB.
        guard stride(from: 3, to: destination.count, by: 4).allSatisfy({ destination[$0] == 1 }) else { return nil }
        let opacityPerByte = opacity / 255
        for row in 0..<height {
            let maskRow = (minY + row) * imageWidth + minX
            let dstRow = row * width * 4
            let srcRow = (sourceY[row] - srcTop) * srcWidth * 4
            for column in 0..<width {
                let coverage = clone.raster.pixels[maskRow + column]
                guard coverage != 0 else { continue }
                let from = srcRow + (sourceX[column] - srcLeft) * 4, to = dstRow + column * 4
                guard immutableSource[from + 3] == 1 else { return nil }
                let alpha = opacityPerByte * Float(coverage), remaining = Float(1) - alpha
                for channel in 0..<3 {
                    destination[to + channel] = destination[to + channel] * remaining
                        + immutableSource[from + channel] * alpha
                }
            }
        }
        let bytes = destination.withUnsafeBytes { Data($0) }
        let patch = CIImage(bitmapData: bytes, bytesPerRow: width * 16, size: destinationRect.size,
                            format: .RGBAf, colorSpace: colorSpace).transformed(by: .init(
                                translationX: destinationRect.minX, y: destinationRect.minY))
        return patch.composited(over: input).cropped(to: extent)
    }

    private static func readPixels(_ image: CIImage, rect: CGRect) -> [Float] {
        let width = Int(rect.width), height = Int(rect.height)
        var pixels = [Float](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            if let address = bytes.baseAddress {
                readback.render(image, toBitmap: address, rowBytes: width * 16, bounds: rect,
                                format: .RGBAf, colorSpace: colorSpace)
            }
        }
        return pixels
    }
}
