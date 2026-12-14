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
        guard let original = try? OriginalImageInput(at: sourceURL), let source = original.imageSource() else {
            throw WriterError.sourceUnreadable(sourceURL)
        }
        let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        if exportSettings.format == 4, original.extensionHint.lowercased() == "cr3",
           let tiff = sourceProperties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           tiff[kCGImagePropertyTIFFModel] as? String == "Canon EOS R" {
            guard let sensor = original.eosRBayerMosaic() else { throw WriterError.sourceUnreadable(sourceURL) }
            let size = CaptureOneCameraProfile.eosRSize
            let exposure = RawImageRep.ExposureMetadata(imageProperties: sourceProperties as [String: Any])
            let transition = CameraRGBWhiteBalancePicker.eosRGreenTransition(iso: exposure.iso ?? 100)
            let balanced = BayerGreenBalance.correctFrame(sensor.pixels, width: Int(size.width), height: Int(size.height),
                                                          blackLevel: Float(sensor.blackLevel), transition: transition)
            let recordedGains = try? original.canonWhiteBalancePresets().first { $0.mode == .shot }?.sensorGains
            try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try DNGWriter.shared.writeEOSRBayer(pixels: balanced, blackLevel: sensor.blackLevel, source: source,
                                               properties: sourceProperties, sensorGains: recordedGains,
                                               destination: destinationURL)
            return destinationURL
        }
        let isPSB = exportSettings.format == IC_ExportSettings.largePhotoshopFormat
        guard var image = RawImageEngine.shared.developForExport(
            at: sourceURL,
            with: processSettings,
            requiresFullSource: isPSB || PhotoshopImageDocument.matchesExtension(sourceURL)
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
        let rawWidth = (sourceProperties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue
        let rawHeight = (sourceProperties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue
        let sourceSize = CGSize(width: rawWidth ?? image.extent.width, height: rawHeight ?? image.extent.height)

        let outputSize = Self.outputSize(
            sourceSize: image.extent.size,
            mode: exportSettings.scaleMode,
            value: exportSettings.scaleValue,
            secondaryValue: exportSettings.scaleHeight,
            neverUpscale: exportSettings.neverUpscale,
            unit: exportSettings.scaleUnit,
            resolution: exportSettings.resolution
        )
        let scaleX = outputSize.width / image.extent.width
        let scaleY = outputSize.height / image.extent.height
        if outputSize != image.extent.size {
            // Lanczos samples beyond the outermost pixels. Extend the image
            // there so sharpening cannot amplify a transparent border.
            image = image
                .clampedToExtent()
                .applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: scaleY,
                    kCIInputAspectRatioKey: scaleX / scaleY
                ])
                .cropped(to: CGRect(origin: .zero, size: outputSize))
        }

        image = ExportSharpeningRenderer.apply(
            exportSettings.outputSharpening, to: image, resolution: exportSettings.resolution,
            resamplingScale: min(scaleX, scaleY)
        )
        image = applyingWatermark(to: image, settings: exportSettings)
        let folderURL = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let temporaryURL = folderURL.appendingPathComponent(".capture-one-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        let metadata = RenderedExportMetadata(source: source, sourceProperties: sourceProperties, settings: exportSettings)
        let colorSpace = outputColorSpace(for: exportSettings.iccProfilePath)
        let context = processSettings.blackAndWhite.hasSplitTone ? SplitToneRendering.context : self.context
        if isPSB {
            let limit = CGFloat(PSBWriter.maximumDimension)
            guard (1...limit).contains(outputSize.width), (1...limit).contains(outputSize.height) else {
                throw PSBWriter.Error.invalidDimensions
            }
            let width = Int(outputSize.width)
            let height = Int(outputSize.height)
            let drawing = exportSettings.annotations?.drawing(
                settings: processSettings, fallbackSourceSize: sourceSize, size: outputSize
            )
            let masks = ExportMaskRasterizer.planes(
                slots: exportSettings.psdMaskSlots, settings: processSettings, sourceSize: sourceSize,
                width: width, height: height
            )
            try PSBWriter.write(
                image: image, context: context, colorSpace: colorSpace,
                depth: exportSettings.bitsPerChannel > 8 ? 16 : 8, to: temporaryURL,
                xmp: metadata.xmp, resolution: exportSettings.resolution,
                annotations: drawing, separateLayer: exportSettings.annotations?.separateLayer == true, masks: masks
            )
            return try publish(temporaryURL, to: destinationURL)
        }

        let annotation: ExportAnnotations.Raster?
        if let annotations = exportSettings.annotations, exportSettings.format != 4 {
            annotation = try annotations.rasterize(settings: processSettings, fallbackSourceSize: sourceSize, size: outputSize)
        } else {
            annotation = nil
        }

        let needs16Bits = exportSettings.format == 4 || (exportSettings.format != 0 && exportSettings.bitsPerChannel > 8)
        let renderFormat: CIFormat = needs16Bits ? .RGBA16 : .RGBA8
        guard let background = context.createCGImage(
            image,
            from: image.extent,
            format: renderFormat,
            colorSpace: colorSpace
        ) else {
            throw WriterError.renderFailed
        }
        let cgImage = try annotation?.composite(over: background) ?? background

        switch exportSettings.format {
        case 3:
            var layers: (background: CGImage, annotation: ExportAnnotations.Raster)?
            if let annotation, exportSettings.annotations?.separateLayer == true {
                layers = (background, annotation)
            }
            let masks = try ExportMaskRasterizer.channels(
                slots: exportSettings.psdMaskSlots, settings: processSettings, sourceSize: sourceSize,
                width: cgImage.width, height: cgImage.height, bitsPerChannel: exportSettings.bitsPerChannel
            )
            try PSDWriter.write(
                image: cgImage,
                bitsPerChannel: exportSettings.bitsPerChannel,
                to: temporaryURL,
                xmp: metadata.xmp,
                resolution: exportSettings.resolution,
                layers: layers,
                masks: masks
            )
        case 4:
            try DNGWriter.shared.writeLinearDNG(
                image: cgImage,
                destination: temporaryURL.path,
                xmp: metadata.xmp
            )
        default:
            let type = try destinationType(for: exportSettings.format)
            guard let destination = CGImageDestinationCreateWithURL(
                temporaryURL as CFURL,
                type.identifier as CFString,
                1,
                nil
            ) else {
                throw WriterError.destinationCreationFailed(destinationURL)
            }

            CGImageDestinationAddImageAndMetadata(
                destination, cgImage, metadata.imageIOMetadata, metadata.properties as CFDictionary
            )
            guard CGImageDestinationFinalize(destination) else {
                throw WriterError.destinationFinalizeFailed(destinationURL)
            }
        }

        return try publish(temporaryURL, to: destinationURL)
    }

    private func publish(_ temporaryURL: URL, to destinationURL: URL) throws -> URL {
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
        neverUpscale: Bool,
        unit: ExportScaleUnit = .pixels,
        resolution: Double = 300
    ) -> CGSize {
        let sourceWidth = sourceSize.width.isFinite ? max(sourceSize.width, 1) : 1
        let sourceHeight = sourceSize.height.isFinite ? max(sourceSize.height, 1) : 1
        let nativeDPI = Float(resolution)
        let dpi = nativeDPI.isFinite && nativeDPI > 0 ? Double(nativeDPI) : 300
        let width = Float(unit.dimension(fromPixels: sourceWidth, dpi: dpi))
        let height = Float(unit.dimension(fromPixels: sourceHeight, dpi: dpi))
        let requested = value.isFinite && value > 0 ? Float(value) : 1
        let secondary = secondaryValue.isFinite && secondaryValue > 0 ? Float(secondaryValue) : 1
        let ratio: Float

        switch mode {
        case 1: ratio = requested / width
        case 2: ratio = requested / height
        case 3: ratio = requested / max(width, height)
        case 4: ratio = requested / min(width, height)
        case 5: ratio = min(requested / width, secondary / height)
        case 6: ratio = value.isFinite && value > 0 ? Float(value / 100) : 0.01
        case 7:
            // Dimensions rotates the bounding box when it gives a larger fit.
            let normal = min(requested / width, secondary / height)
            let rotated = min(secondary / width, requested / height)
            ratio = max(normal, rotated)
        default: ratio = 1
        }

        let effectiveRatio = CGFloat(min(max(ratio, 0.01), neverUpscale ? 1 : 2.5))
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
        default: throw WriterError.unsupportedFormat(format)
        }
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
}
