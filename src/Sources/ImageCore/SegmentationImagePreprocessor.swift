import CoreGraphics
import CoreImage
import CoreML
import Foundation

enum SegmentationInputNormalization {
    case zeroToOne
    case imageNet
}

struct SegmentationPreparedImage {
    let input: MLMultiArray
    let pixels: [UInt8]
    let targetSize: Int
    let contentRect: CGRect

    var contentWidth: Int { Int(contentRect.width.rounded()) }
    var contentHeight: Int { Int(contentRect.height.rounded()) }

    func maskResult(from squareSamples: [Float], squareSize: Int) -> ICMaskResult? {
        guard squareSamples.count == squareSize * squareSize,
              contentWidth > 0,
              contentHeight > 0 else { return nil }

        let scale = CGFloat(squareSize) / CGFloat(targetSize)
        let sourceRect = CGRect(
            x: contentRect.minX * scale,
            y: contentRect.minY * scale,
            width: contentRect.width * scale,
            height: contentRect.height * scale
        )
        var output = [Float](repeating: 0, count: contentWidth * contentHeight)
        for y in 0..<contentHeight {
            for x in 0..<contentWidth {
                let sourceX = sourceRect.minX
                    + (CGFloat(x) + 0.5) * sourceRect.width / CGFloat(contentWidth) - 0.5
                let sourceY = sourceRect.minY
                    + (CGFloat(y) + 0.5) * sourceRect.height / CGFloat(contentHeight) - 0.5
                output[y * contentWidth + x] = Self.bilinearSample(
                    squareSamples,
                    width: squareSize,
                    height: squareSize,
                    x: sourceX,
                    y: sourceY
                )
            }
        }
        return ICMaskResult(samples: output, width: contentWidth, height: contentHeight)
    }

    private static func bilinearSample(
        _ samples: [Float],
        width: Int,
        height: Int,
        x: CGFloat,
        y: CGFloat
    ) -> Float {
        let clampedX = min(CGFloat(width - 1), max(0, x))
        let clampedY = min(CGFloat(height - 1), max(0, y))
        let x0 = Int(clampedX.rounded(.down))
        let y0 = Int(clampedY.rounded(.down))
        let x1 = min(width - 1, x0 + 1)
        let y1 = min(height - 1, y0 + 1)
        let fx = Float(clampedX - CGFloat(x0))
        let fy = Float(clampedY - CGFloat(y0))
        let top = samples[y0 * width + x0] * (1 - fx) + samples[y0 * width + x1] * fx
        let bottom = samples[y1 * width + x0] * (1 - fx) + samples[y1 * width + x1] * fx
        return min(1, max(0, top * (1 - fy) + bottom * fy))
    }
}

enum SegmentationImagePreprocessor {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func prepare(
        imageURL: URL,
        targetSize: Int,
        normalization: SegmentationInputNormalization
    ) throws -> SegmentationPreparedImage {
        let cgImage = try loadCGImage(imageURL: imageURL)
        return try prepare(
            cgImage: cgImage,
            targetSize: targetSize,
            normalization: normalization
        )
    }

    static func loadCGImage(imageURL: URL) throws -> CGImage {
        guard var image = CIImage(
            contentsOf: imageURL,
            options: [.applyOrientationProperty: true]
        ) else {
            throw preprocessingError("The source image could not be decoded.")
        }
        image = image.transformed(by: CGAffineTransform(
            translationX: -image.extent.minX,
            y: -image.extent.minY
        ))
        guard let cgImage = context.createCGImage(image, from: image.extent) else {
            throw preprocessingError("The oriented source image could not be rasterized.")
        }
        return cgImage
    }

    static func prepare(
        cgImage: CGImage,
        targetSize: Int,
        normalization: SegmentationInputNormalization
    ) throws -> SegmentationPreparedImage {
        guard targetSize > 0, cgImage.width > 0, cgImage.height > 0 else {
            throw preprocessingError("Invalid segmentation input dimensions.")
        }

        let scale = min(
            CGFloat(targetSize) / CGFloat(cgImage.width),
            CGFloat(targetSize) / CGFloat(cgImage.height)
        )
        let width = max(1, min(targetSize, Int((CGFloat(cgImage.width) * scale).rounded())))
        let height = max(1, min(targetSize, Int((CGFloat(cgImage.height) * scale).rounded())))
        let offsetX = (targetSize - width) / 2
        let offsetY = (targetSize - height) / 2
        let contentRect = CGRect(x: offsetX, y: offsetY, width: width, height: height)

        var pixels = [UInt8](repeating: 0, count: targetSize * targetSize * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmapContext = CGContext(
                  data: &pixels,
                  width: targetSize,
                  height: targetSize,
                  bitsPerComponent: 8,
                  bytesPerRow: targetSize * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            throw preprocessingError("Could not allocate the segmentation bitmap.")
        }

        bitmapContext.interpolationQuality = .high
        bitmapContext.translateBy(x: 0, y: CGFloat(targetSize))
        bitmapContext.scaleBy(x: 1, y: -1)
        bitmapContext.draw(cgImage, in: contentRect)

        let input = try MLMultiArray(
            shape: [1, 3, NSNumber(value: targetSize), NSNumber(value: targetSize)],
            dataType: .float32
        )
        let planeSize = targetSize * targetSize
        let pointer = input.dataPointer.assumingMemoryBound(to: Float.self)
        let means: [Float] = [0.485, 0.456, 0.406]
        let deviations: [Float] = [0.229, 0.224, 0.225]

        for index in 0..<planeSize {
            for channel in 0..<3 {
                var value = Float(pixels[index * 4 + channel]) / 255
                if normalization == .imageNet {
                    value = (value - means[channel]) / deviations[channel]
                }
                pointer[channel * planeSize + index] = value
            }
        }

        return SegmentationPreparedImage(
            input: input,
            pixels: pixels,
            targetSize: targetSize,
            contentRect: contentRect
        )
    }

    static func samples(
        from pixelBuffer: CVPixelBuffer,
        width: Int,
        height: Int
    ) -> [Float]? {
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, width > 0, height > 0 else { return nil }
        let scaled = image.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / extent.width,
            y: CGFloat(height) / extent.height
        ))
        var rgba = [Float](repeating: 0, count: width * height * 4)
        context.render(
            scaled,
            toBitmap: &rgba,
            rowBytes: width * 4 * MemoryLayout<Float>.size,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return stride(from: 0, to: rgba.count, by: 4).map { min(1, max(0, rgba[$0])) }
    }

    private static func preprocessingError(_ description: String) -> NSError {
        NSError(
            domain: "ImageCore.Segmentation",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: description]
        )
    }
}
