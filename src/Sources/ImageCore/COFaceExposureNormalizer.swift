import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Extracts deterministic exposure and white-balance references from image pixels.
public final class COFaceExposureNormalizer {
    public struct FaceAdjustmentDeltas: Equatable {
        public let exposure: Double
        public let kelvin: Double
        public let tint: Double
    }

    public struct FaceReference: Equatable {
        public let luma: Double
        public let kelvin: Double
        public let tint: Double

        public init(luma: Double, kelvin: Double, tint: Double) {
            self.luma = luma
            self.kelvin = kelvin
            self.tint = tint
        }
    }

    public enum AnalysisError: Error, LocalizedError, Equatable {
        case imageCannotBeDecoded(URL)
        case pixelBufferCannotBeCreated

        public var errorDescription: String? {
            switch self {
            case .imageCannotBeDecoded(let url):
                return "The image at \(url.path) could not be decoded."
            case .pixelBufferCannotBeCreated:
                return "The image pixels could not be converted to an analysis buffer."
            }
        }
    }

    private let detectsFaces: Bool
    private let maximumAnalysisDimension = 512

    public init(detectsFaces: Bool = true) {
        self.detectsFaces = detectsFaces
    }

    /// Uses the largest Vision face when available and falls back to the complete image.
    /// The fallback is intentionally deterministic so non-portrait images are supported.
    public func analyzeFace(in image: CGImage) -> FaceReference? {
        let region = detectsFaces ? largestFaceRegion(in: image) : nil
        return analyzePixels(in: image, region: region)
    }

    /// Decodes a real image file and analyzes it without requiring a `VariantBase`.
    public func analyzeImage(at url: URL) throws -> FaceReference {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw AnalysisError.imageCannotBeDecoded(url)
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)

        guard let image else {
            throw AnalysisError.imageCannotBeDecoded(url)
        }
        guard let reference = analyzeFace(in: image) else {
            throw AnalysisError.pixelBufferCannotBeCreated
        }
        return reference
    }

    public func calculateDeltas(reference: FaceReference, target: FaceReference) -> FaceAdjustmentDeltas {
        // Exposure is stored in EV, so matching linear luminance requires a log2 ratio.
        let minimumLuma = 0.000_001
        let exposureDelta = log2(max(reference.luma, minimumLuma) / max(target.luma, minimumLuma))
        return FaceAdjustmentDeltas(
            exposure: clamp(exposureDelta, lower: -4, upper: 4),
            kelvin: reference.kelvin - target.kelvin,
            tint: reference.tint - target.tint
        )
    }

    private func largestFaceRegion(in image: CGImage) -> CGRect? {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])

        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        guard let face = request.results?.max(by: {
            $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
        }) else {
            return nil
        }

        let box = face.boundingBox
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        var region = CGRect(
            x: box.minX * imageWidth,
            y: (1 - box.maxY) * imageHeight,
            width: box.width * imageWidth,
            height: box.height * imageHeight
        )

        // Avoid hair, background and jaw edges while retaining the central skin area.
        region = region.insetBy(dx: region.width * 0.16, dy: region.height * 0.16)
        return region.intersection(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
    }

    private func analyzePixels(in image: CGImage, region: CGRect?) -> FaceReference? {
        let imageBounds = CGRect(
            x: 0,
            y: 0,
            width: CGFloat(image.width),
            height: CGFloat(image.height)
        )
        let requestedRegion = (region ?? imageBounds).intersection(imageBounds).integral
        guard !requestedRegion.isEmpty,
              let croppedImage = image.cropping(to: requestedRegion) else {
            return nil
        }

        let sourceWidth = max(croppedImage.width, 1)
        let sourceHeight = max(croppedImage.height, 1)
        let scale = min(1, Double(maximumAnalysisDimension) / Double(max(sourceWidth, sourceHeight)))
        let width = max(1, Int((Double(sourceWidth) * scale).rounded()))
        let height = max(1, Int((Double(sourceHeight) * scale).rounded()))
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue
            | CGImageAlphaInfo.premultipliedLast.rawValue

        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return false
            }
            context.interpolationQuality = .medium
            context.draw(
                croppedImage,
                in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            )
            return true
        }
        guard rendered else { return nil }

        var redTotal = 0.0
        var greenTotal = 0.0
        var blueTotal = 0.0
        var lumaTotal = 0.0
        var weightTotal = 0.0

        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[offset + 3]) / 255
            guard alpha > 0 else { continue }

            let red = Double(pixels[offset]) / 255
            let green = Double(pixels[offset + 1]) / 255
            let blue = Double(pixels[offset + 2]) / 255
            redTotal += red * alpha
            greenTotal += green * alpha
            blueTotal += blue * alpha
            lumaTotal += (0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)) * alpha
            weightTotal += alpha
        }

        guard weightTotal > 0 else { return nil }
        let red = redTotal / weightTotal
        let green = greenTotal / weightTotal
        let blue = blueTotal / weightTotal

        // Neutral pixels map to daylight. Channel differences provide stable WB coordinates;
        // this is a deterministic fallback, not a camera-profile color-temperature solve.
        let kelvin = clamp(5500 + (red - blue) * 5_000, lower: 2_000, upper: 12_000)
        let tint = clamp((green - ((red + blue) / 2)) * 200, lower: -150, upper: 150)

        return FaceReference(
            luma: lumaTotal / weightTotal,
            kelvin: kelvin,
            tint: tint
        )
    }

    private func linearize(_ component: Double) -> Double {
        if component <= 0.04045 {
            return component / 12.92
        }
        return pow((component + 0.055) / 1.055, 2.4)
    }

    private func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
        min(max(value, lower), upper)
    }
}
