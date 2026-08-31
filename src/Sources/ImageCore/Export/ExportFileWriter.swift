import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Final, synchronous file writer used by the batch queue.
///
/// Capture One develops the source through ImageCore and only then applies recipe sizing,
/// profile conversion and metadata filtering. Keeping those operations here avoids the old
/// reconstruction bug where a float scratch buffer was written with a `.jpg` or `.tif` suffix.
public final class ExportFileWriter {
    public enum WriterError: LocalizedError {
        case sourceMissing(URL)
        case sourceUnreadable(URL)
        case invalidImageExtent
        case unsupportedFormat(Int32)
        case renderFailed
        case destinationCreationFailed(URL)
        case destinationFinalizeFailed(URL)

        public var errorDescription: String? {
            switch self {
            case .sourceMissing(let url): return "The source image does not exist: \(url.path)"
            case .sourceUnreadable(let url): return "The source image cannot be decoded: \(url.path)"
            case .invalidImageExtent: return "The developed image has no valid pixel extent."
            case .unsupportedFormat(let format): return "Export format \(format) is not available through ImageIO."
            case .renderFailed: return "ImageCore could not render the final export image."
            case .destinationCreationFailed(let url): return "Could not create the export destination: \(url.path)"
            case .destinationFinalizeFailed(let url): return "Could not finalize the exported file: \(url.path)"
            }
        }
    }

    private let context: CIContext

    public init() {
        let options: [CIContextOption: Any] = [
            .workingFormat: CIFormat.RGBAh,
            .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .cacheIntermediates: false
        ]
        context = CIContext(options: options)
    }

    @discardableResult
    public func write(
        sourceURL: URL,
        processSettings: IC_ProcessSettings,
        exportSettings: IC_ExportSettings,
        destinationURL: URL
    ) throws -> URL {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw WriterError.sourceMissing(sourceURL)
        }
        guard CGImageSourceCreateWithURL(sourceURL as CFURL, nil) != nil else {
            throw WriterError.sourceUnreadable(sourceURL)
        }
        guard var image = RawImageEngine.shared.developImage(
            at: sourceURL,
            with: processSettings,
            quality: .export
        ) else {
            throw WriterError.sourceUnreadable(sourceURL)
        }

        image = image.transformed(by: CGAffineTransform(
            translationX: -image.extent.origin.x,
            y: -image.extent.origin.y
        ))
        guard image.extent.width > 0, image.extent.height > 0 else {
            throw WriterError.invalidImageExtent
        }

        let outputSize = Self.outputSize(
            sourceSize: image.extent.size,
            mode: exportSettings.scaleMode,
            value: exportSettings.scaleValue,
            secondaryValue: exportSettings.scaleHeight,
            neverUpscale: exportSettings.neverUpscale
        )
        if outputSize != image.extent.size {
            let scaleX = outputSize.width / image.extent.width
            let scaleY = outputSize.height / image.extent.height
            image = image
                .applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: scaleY,
                    kCIInputAspectRatioKey: scaleX / scaleY
                ])
                .cropped(to: CGRect(origin: .zero, size: outputSize))
        }

        image = applyingWatermark(to: image, settings: exportSettings)

        let type = try destinationType(for: exportSettings.format)
        let colorSpace = outputColorSpace(for: exportSettings.iccProfilePath)
        let renderFormat: CIFormat = exportSettings.format == 0 || exportSettings.bitsPerChannel <= 8
            ? .RGBA8
            : .RGBA16
        guard let cgImage = context.createCGImage(
            image,
            from: image.extent,
            format: renderFormat,
            colorSpace: colorSpace
        ) else {
            throw WriterError.renderFailed
        }

        let folderURL = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let temporaryURL = folderURL.appendingPathComponent(".capture-one-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        guard let destination = CGImageDestinationCreateWithURL(
            temporaryURL as CFURL,
            type.identifier as CFString,
            1,
            nil
        ) else {
            throw WriterError.destinationCreationFailed(destinationURL)
        }

        let properties = exportProperties(
            sourceURL: sourceURL,
            settings: exportSettings
        )
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw WriterError.destinationFinalizeFailed(destinationURL)
        }

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)
        return destinationURL
    }

    public static func outputSize(
        sourceSize: CGSize,
        mode: Int32,
        value: Double,
        secondaryValue: Double,
        neverUpscale: Bool
    ) -> CGSize {
        let sourceWidth = max(sourceSize.width, 1)
        let sourceHeight = max(sourceSize.height, 1)
        let requested = max(CGFloat(value), 1)
        let secondary = max(CGFloat(secondaryValue), 1)
        let ratio: CGFloat

        switch mode {
        case 1: ratio = requested / sourceWidth
        case 2: ratio = requested / sourceHeight
        case 3: ratio = requested / max(sourceWidth, sourceHeight)
        case 4: ratio = requested / min(sourceWidth, sourceHeight)
        case 5: ratio = min(requested / sourceWidth, secondary / sourceHeight)
        case 6: ratio = requested / 100
        default: ratio = 1
        }

        let effectiveRatio = neverUpscale ? min(ratio, 1) : ratio
        return CGSize(
            width: max(1, (sourceWidth * effectiveRatio).rounded()),
            height: max(1, (sourceHeight * effectiveRatio).rounded())
        )
    }

    private func destinationType(for format: Int32) throws -> UTType {
        switch format {
        case 0: return .jpeg
        case 1: return .tiff
        case 2: return .png
        case 3:
            let psd = UTType(importedAs: "com.adobe.photoshop-image")
            guard supportedDestinationTypes.contains(psd.identifier) else {
                throw WriterError.unsupportedFormat(format)
            }
            return psd
        // A valid DNG requires the Adobe DNG SDK and camera color metadata. Producing a TIFF
        // with a `.dng` suffix would silently corrupt the user's workflow, so fail honestly.
        case 4: throw WriterError.unsupportedFormat(format)
        default: throw WriterError.unsupportedFormat(format)
        }
    }

    private var supportedDestinationTypes: Set<String> {
        Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
    }

    private func outputColorSpace(for profile: String?) -> CGColorSpace {
        if let profile,
           FileManager.default.fileExists(atPath: profile),
           let data = try? Data(contentsOf: URL(fileURLWithPath: profile)),
           let colorSpace = CGColorSpace(iccData: data as CFData) {
            return colorSpace
        }

        switch profile?.lowercased() {
        case let name? where name.contains("adobe rgb"):
            return CGColorSpace(name: CGColorSpace.adobeRGB1998) ?? CGColorSpaceCreateDeviceRGB()
        case let name? where name.contains("display p3") || name.contains("p3"):
            return CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        default:
            return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }
    }

    private func applyingWatermark(to image: CIImage, settings: IC_ExportSettings) -> CIImage {
        guard settings.watermarkType != 0, settings.watermarkOpacity > 0 else { return image }
        let overlay: CIImage?
        switch settings.watermarkType {
        case 1:
            guard let text = settings.watermarkText, !text.isEmpty else { return image }
            let font = CTFontCreateWithName(
                (settings.watermarkFontName ?? "Helvetica Neue") as CFString,
                CGFloat(max(settings.watermarkFontSize, 8)),
                nil
            )
            let attributedText = NSAttributedString(
                string: text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
                ]
            )
            let filter = CIFilter(name: "CIAttributedTextImageGenerator")
            filter?.setValue(attributedText, forKey: "inputText")
            filter?.setValue(1, forKey: "inputScaleFactor")
            overlay = filter?.outputImage
        case 2:
            guard let path = settings.watermarkImagePath, !path.isEmpty else { return image }
            overlay = CIImage(contentsOf: URL(fileURLWithPath: path))
        default:
            return image
        }

        guard var overlay, overlay.extent.width > 0, overlay.extent.height > 0 else { return image }
        overlay = overlay.transformed(by: CGAffineTransform(
            translationX: -overlay.extent.origin.x,
            y: -overlay.extent.origin.y
        ))

        let targetWidth = max(1, image.extent.width * CGFloat(max(settings.watermarkScale, 0.01)))
        let ratio = min(targetWidth / overlay.extent.width, image.extent.height * 0.9 / overlay.extent.height)
        overlay = overlay.transformed(by: CGAffineTransform(scaleX: ratio, y: ratio))
        if settings.watermarkOpacity < 1 {
            overlay = overlay.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(settings.watermarkOpacity))
            ])
        }

        let margin = max(8, min(image.extent.width, image.extent.height) * 0.02)
        let x: CGFloat
        switch settings.watermarkPlacementH {
        case 0: x = margin
        case 1: x = (image.extent.width - overlay.extent.width) / 2
        default: x = image.extent.width - overlay.extent.width - margin
        }
        let y: CGFloat
        switch settings.watermarkPlacementV {
        case 1: y = (image.extent.height - overlay.extent.height) / 2
        case 2: y = image.extent.height - overlay.extent.height - margin
        default: y = margin
        }
        overlay = overlay.transformed(by: CGAffineTransform(translationX: x, y: y))
        return overlay.composited(over: image).cropped(to: image.extent)
    }

    private func exportProperties(sourceURL: URL, settings: IC_ExportSettings) -> [CFString: Any] {
        var properties: [CFString: Any] = [:]
        if let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
           let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            properties = sourceProperties
        }

        if !settings.includeGPSMetadata {
            properties.removeValue(forKey: kCGImagePropertyGPSDictionary)
        }
        if !settings.includeCameraMetadata {
            properties.removeValue(forKey: kCGImagePropertyExifDictionary)
            properties.removeValue(forKey: kCGImagePropertyExifAuxDictionary)
        }
        if !settings.includeCopyrightMetadata {
            properties.removeValue(forKey: kCGImagePropertyIPTCDictionary)
        }

        properties[kCGImageDestinationLossyCompressionQuality] = min(max(Double(settings.quality) / 100, 0), 1)
        properties[kCGImagePropertyDPIWidth] = settings.resolution
        properties[kCGImagePropertyDPIHeight] = settings.resolution

        if settings.format == 1 {
            var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            tiff[kCGImagePropertyTIFFCompression] = Int(settings.compression)
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        return properties
    }
}
