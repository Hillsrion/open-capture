import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Strict source loader for Refine guides, independent of viewer/proxy state.
///
/// The extent is the full, UNORIENTED source pixel grid, with origin (0, 0),
/// matching ImageBase.size's raw width/height and imageBasemask axes. EXIF
/// orientation is metadata only; loadWithMetadata exposes it without applying it.
/// Core Image still uses bottom-left coordinates:
/// top-down mask pixel (x, row) has its center at (x + 0.5, height - row - 0.5).
/// No EXIF/variant rotation, flip, crop, scaling or display profile applies here.
/// Refine's output-20 contract is rotation/keystone/flip = 0, crop = false,
/// scales = 1; enforcing process settings belongs to the parent guide pipeline.
public enum FullResolutionImageSource {
    public struct LoadedSource {
        public let image: CIImage
        public let exifOrientation: CGImagePropertyOrientation
        let isRAW: Bool
        let hasLinearSRGBCoverBasis: Bool
        public var pixelSize: CGSize { image.extent.size }
    }

    public enum LoadError: Error, Equatable {
        case notFileURL(URL)
        case missingFile(URL)
        case unreadableFile(URL)
        case unsupportedFormat(URL)
        case rawDecoderUnavailable(URL)
        case decodingFailed(URL)
        case invalidDimensions(URL)
    }

    public static func load(from url: URL) throws -> CIImage {
        try loadWithMetadata(from: url).image
    }

    public static func loadWithMetadata(from url: URL) throws -> LoadedSource {
        try loadWithMetadata(from: url, whiteBalance: nil)
    }

    static func loadWithMetadata(from url: URL, whiteBalance: RAWWhiteBalance?,
                                 preserveEncodedRGB: Bool = false) throws -> LoadedSource {
        try loadWithMetadata(from: url, whiteBalance: whiteBalance, preserveEncodedRGB: preserveEncodedRGB,
                             rawFilterFactory: { CIRAWFilter(imageURL: $0) })
    }

    /// Convenience for strict-guide callers that treat any source failure as nil.
    public static func loadIfAvailable(from url: URL) -> CIImage? {
        try? load(from: url)
    }

    // This seam lets tests exercise an unavailable RAW decoder without relying
    // on which cameras a particular macOS installation happens to support.
    static func loadWithMetadata(
        from url: URL, whiteBalance: RAWWhiteBalance? = nil, preserveEncodedRGB: Bool = false,
        rawFilterFactory: (URL) -> CIRAWFilter?
    ) throws -> LoadedSource {
        try requireReadableFile(url)
        let options: [CFString: Any] = [
            kCGImageSourceShouldAllowFloat: true,
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let input: OriginalImageInput
        do {
            input = try OriginalImageInput(at: url)
        } catch {
            throw LoadError.decodingFailed(url)
        }
        let source = input.imageSource(options: options as CFDictionary)
        let properties = source.flatMap {
            CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any]
        } ?? [:]
        let identifier = source.flatMap { CGImageSourceGetType($0) as String? }

        // Content identification wins over a misleading extension. DNG metadata
        // or a DNGVersion TIFF tag catches unsupported RAW containers that
        // ImageIO exposes as generic TIFF with a perfectly decodable JPEG IFD.
        // Only an unidentified source uses the extension to attempt RAW decoding.
        let taggedDNG: Bool
        if let identifier, UTType(identifier)?.conforms(to: .tiff) == true {
            taggedDNG = try inspectDNG(input).isDNG
        } else {
            taggedDNG = false
        }
        let unidentifiedRAW = identifier == nil &&
            UTType(filenameExtension: input.extensionHint)?.conforms(to: .rawImage) == true
        if OriginalImageInput.isPackage(url) || isRAW(typeIdentifier: identifier, properties: properties)
            || taggedDNG || unidentifiedRAW {
            return try decodeRAW(from: input, whiteBalance: whiteBalance, factory: rawFilterFactory)
        }

        guard let source, let identifier,
              UTType(identifier)?.conforms(to: .image) == true else {
            throw LoadError.unsupportedFormat(url)
        }
        // Index zero only: never retry a preview/secondary image on failure.
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
            throw LoadError.decodingFailed(url)
        }
        let orientationValue = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: orientationValue) ?? .up
        // Retain the decoder's bit depth and embedded color space. There is no
        // intermediate 8-bit CG bitmap, NSImage or display-color-space render.
        let decoded = preserveEncodedRGB
            ? CIImage(cgImage: image, options: [.colorSpace: NSNull()])
            : CIImage(cgImage: image)
        return LoadedSource(
            image: try zeroOriginSource(decoded, url: url),
            exifOrientation: orientation, isRAW: false, hasLinearSRGBCoverBasis: false
        )
    }

    static func isRAW(typeIdentifier: String?, properties: [CFString: Any]) -> Bool {
        if let typeIdentifier, UTType(typeIdentifier)?.conforms(to: .rawImage) == true {
            return true
        }
        let dng = properties[kCGImagePropertyDNGDictionary] as? [CFString: Any]
        return dng?[kCGImagePropertyDNGVersion] != nil
    }

    private static func inspectDNG(_ input: OriginalImageInput) throws -> RawTIFFMetadata.DNGInfo {
        do {
            return try input.inspectDNG()
        } catch is RawTIFFMetadata.Failure {
            throw LoadError.decodingFailed(input.url)
        } catch {
            throw LoadError.unreadableFile(input.url)
        }
    }

    private static func requireReadableFile(_ url: URL) throws {
        guard url.isFileURL else { throw LoadError.notFileURL(url) }
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey])
            guard values.isRegularFile == true, values.isReadable == true else {
                throw LoadError.unreadableFile(url)
            }
            let handle = try FileHandle(forReadingFrom: url)
            try handle.close()
        } catch let error as LoadError {
            throw error
        } catch {
            let failure = error as NSError
            if failure.domain == NSCocoaErrorDomain,
               failure.code == NSFileNoSuchFileError || failure.code == NSFileReadNoSuchFileError {
                throw LoadError.missingFile(url)
            }
            throw LoadError.unreadableFile(url)
        }
    }

    private static func decodeRAW(from input: OriginalImageInput, whiteBalance: RAWWhiteBalance?,
                                  factory: (URL) -> CIRAWFilter?) throws -> LoadedSource {
        let url = input.url
        // CIRAWFilter also accepts ordinary TIFF/JPEG representations using its
        // "none" decoder. A DNG-marked container with only a reduced JPEG IFD
        // must not turn that compatibility path into a successful RAW decode.
        guard let filter = input.rawFilter(using: factory), filter.decoderVersion != .none,
              !filter.supportedDecoderVersions.isEmpty else {
            throw LoadError.rawDecoderUnavailable(url)
        }
        // Some installed DNG decoders also accept containers containing ONLY
        // a JPEG IFD. Verify a non-reduced CFA/LinearRaw IFD exists independently
        // of decoder availability; never publish that JPEG as full-resolution RAW.
        let container = try inspectDNG(input)
        guard !container.isDNG || container.hasFullResolutionImage else {
            throw LoadError.decodingFailed(url)
        }
        let orientation = filter.orientation
        // CIRAWFilter.h: nativeSize is unscaled and unaffected by orientation.
        let nativeSize = filter.nativeSize
        filter.orientation = .up
        filter.isDraftModeEnabled = false
        filter.scaleFactor = 1
        filter.exposure = 0
        filter.baselineExposure = 0
        filter.shadowBias = 0
        filter.boostAmount = 0
        filter.boostShadowAmount = 1
        filter.isGamutMappingEnabled = false
        filter.linearSpaceFilter = nil
        filter.extendedDynamicRangeAmount = 1 // Allow linear values above 1, not a display tone map.
        if filter.isLensCorrectionSupported { filter.isLensCorrectionEnabled = false }
        if filter.isLuminanceNoiseReductionSupported { filter.luminanceNoiseReductionAmount = 0 }
        if filter.isColorNoiseReductionSupported { filter.colorNoiseReductionAmount = 0 }
        if filter.isSharpnessSupported { filter.sharpnessAmount = 0 }
        if filter.isContrastSupported { filter.contrastAmount = 0 }
        if filter.isDetailSupported { filter.detailAmount = 0 }
        if filter.isMoireReductionSupported { filter.moireReductionAmount = 0 }
        if filter.isLocalToneMapSupported { filter.localToneMapAmount = 0 }
        if #available(macOS 16.0, *), filter.isHighlightRecoverySupported {
            filter.isHighlightRecoveryEnabled = false
        }
        if let whiteBalance, whiteBalance.target != whiteBalance.asShot {
            // The camera profile provides Capture One's coordinates. Keep the
            // decoder's recorded neutral as its baseline when the camera DL is available.
            let kelvin = whiteBalance.asShot.map { filter.neutralTemperature + (whiteBalance.target.kelvin - $0.kelvin) }
                ?? whiteBalance.target.kelvin
            let tint = whiteBalance.asShot.map { filter.neutralTint + (whiteBalance.target.tint - $0.tint) }
                ?? whiteBalance.target.tint
            filter.neutralTemperature = kelvin
            filter.neutralTint = tint
        }

        // Apple's native CFA interpolation, camera white balance/color matrices,
        // black-level handling and any non-controllable decoder processing remain.
        // This is not Capture One CFA/color parity or a native type-20 guide.
        // outputImage is lazy: later Core Image render/backend failures are the
        // caller's responsibility. Never substitute filter.previewImage or JPEG.
        guard let image = filter.outputImage else { throw LoadError.decodingFailed(url) }
        guard nativeSize.width.isFinite, nativeSize.height.isFinite,
              nativeSize.width > 0, nativeSize.height > 0,
              image.extent.size == nativeSize else {
            throw LoadError.invalidDimensions(url)
        }
        return LoadedSource(image: try zeroOriginSource(image, url: url), exifOrientation: orientation, isRAW: true,
                            hasLinearSRGBCoverBasis: container.hasLinearSRGBCoverBasis)
    }

    private static func zeroOriginSource(_ image: CIImage, url: URL) throws -> CIImage {
        let extent = image.extent
        guard extent.origin.x.isFinite, extent.origin.y.isFinite,
              extent.width.isFinite, extent.height.isFinite,
              extent.width > 0, extent.height > 0 else {
            throw LoadError.invalidDimensions(url)
        }
        if extent.origin == .zero { return image }
        return image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
    }
}
