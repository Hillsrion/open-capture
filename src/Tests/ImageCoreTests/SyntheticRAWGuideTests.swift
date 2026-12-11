import AppCoreShared
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import XCTest
@testable import ImageCore

/// Exercises Apple's installed CFA decoder and our source/guide contract, not
/// Capture One's native demosaic, camera color, ICC or type-20 pixel parity.
/// All input pixels and TIFF/DNG metadata are generated here; no sample photos,
/// previews, GUI, network, environment opt-in or decoder-unavailable skips.
final class SyntheticRAWGuideTests: XCTestCase {
    // The installed Apple DNG decoder rejects tiny sensors (including 64x48
    // and 128x128) with zero nativeSize. Keep a supported, non-square native
    // grid; this is not an upscaled or cropped substitute for smaller RAW data.
    private static let width = 320
    private static let height = 256
    private var temporaryRoot: URL!

    func testDNGExposureIsAvailableToTheInspectorForOlderRows() throws {
        let url = temporaryRoot.appendingPathComponent("exposure.dng")
        let packet = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/">
              <dc:creator><rdf:Seq><rdf:li>DNG author</rdf:li></rdf:Seq></dc:creator>
              <dc:subject><rdf:Bag><rdf:li>camera original</rdf:li></rdf:Bag></dc:subject>
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
        """
        try Self.dng(orientation: .up, includeExposure: true, xmp: Data(packet.utf8)).write(to: url)
        let exposure = RawImageRep.ExposureMetadata(contentsOf: url)
        XCTAssertEqual(exposure.iso, 640)
        XCTAssertEqual(try XCTUnwrap(exposure.aperture), 2.8, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(exposure.shutterSpeed), 0.0025, accuracy: 0.0001)
        XCTAssertEqual(exposure.focalLength, 33.5)
        let original = try XCTUnwrap(XMPManager.shared.readOriginalMetadata(at: url))
        XCTAssertEqual(original.fields["creators"] as? [String], ["DNG author"])
        XCTAssertEqual(original.fields["keywords"] as? [String], ["camera original"])

        let eipURL = temporaryRoot.appendingPathComponent("exposure.eip")
        let originalDate = Date(timeIntervalSince1970: 946_080_000)
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: url.path)
        try EIPManager.shared.packToEIP(rawURL: url, settingsURL: nil, iccURL: nil, outputURL: eipURL)
        XCTAssertEqual(XMPManager.shared.containedOriginalModificationDate(at: eipURL), originalDate)
        let contained = try XCTUnwrap(XMPManager.shared.readOriginalMetadata(at: eipURL))
        XCTAssertEqual(contained.imageProperties["ZISO"] as? Int, 640)
        XCTAssertEqual(contained.fields["creators"] as? [String], ["DNG author"])

        let image = ImageBase(imageUUID: "synthetic-exposure", path: url.path, context: nil)
        XCTAssertEqual(image.exifISO, 640)
        XCTAssertEqual(image.aperture, 2.8, accuracy: 0.0001)
        XCTAssertEqual(image.shutter, 0.0025, accuracy: 0.0001)
        XCTAssertEqual(image.exifFocalLength, 33.5)
        image.mcImage = MCImage(dictionary: [
            "ZISO": 800, "ZEXP_APERTURE": 4.0, "ZEXP_SHUTTERSPEED": 0.002, "ZEXP_FOCALLENGTH": 35.5
        ])
        XCTAssertEqual(image.exifISO, 800)
        XCTAssertEqual(image.aperture, 4)
        XCTAssertEqual(image.shutter, 0.002)
        XCTAssertEqual(image.exifFocalLength, 35.5)
    }

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("SyntheticRAWGuide-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryRoot { try FileManager.default.removeItem(at: temporaryRoot) }
        temporaryRoot = nil
    }

    func testValidCFAUsesInstalledRAWDecoderAtFullScaleAndMaterializes() throws {
        let url = try writeDNG(orientation: .up)
        let metadata = try RawTIFFMetadata.inspectDNG(at: url)
        XCTAssertTrue(metadata.isDNG)
        XCTAssertTrue(metadata.hasFullResolutionImage)
        XCTAssertEqual(Self.dng(orientation: .up), Self.dng(orientation: .up))

        var decoder: CIRAWFilter?
        let loaded = try FullResolutionImageSource.loadWithMetadata(from: url, rawFilterFactory: {
            let filter = CIRAWFilter(imageURL: $0)
            decoder = filter
            // Deliberately dirty these settings so the assertions exercise the
            // loader's overrides rather than CIRAWFilter's initial defaults.
            filter?.orientation = .right
            filter?.scaleFactor = 0.5
            filter?.isDraftModeEnabled = true
            filter?.exposure = 1
            filter?.baselineExposure = 1
            return filter
        })
        let filter = try XCTUnwrap(decoder, "The generated CFA DNG must use the installed RAW decoder")
        XCTAssertNotEqual(filter.decoderVersion, .none)
        XCTAssertFalse(filter.supportedDecoderVersions.isEmpty)
        XCTAssertEqual(filter.nativeSize, CGSize(width: Self.width, height: Self.height))
        XCTAssertEqual(loaded.image.extent, Self.bounds)
        XCTAssertEqual(loaded.pixelSize, filter.nativeSize)
        XCTAssertEqual(filter.orientation, .up)
        XCTAssertEqual(filter.scaleFactor, 1)
        XCTAssertFalse(filter.isDraftModeEnabled)
        XCTAssertEqual(filter.exposure, 0)
        XCTAssertEqual(filter.baselineExposure, 0)
        XCTAssertEqual(filter.shadowBias, 0)
        XCTAssertEqual(filter.boostAmount, 0)
        XCTAssertEqual(filter.boostShadowAmount, 1)
        XCTAssertEqual(filter.extendedDynamicRangeAmount, 1)
        XCTAssertFalse(filter.isGamutMappingEnabled)
        XCTAssertNil(filter.linearSpaceFilter)
        if filter.isLensCorrectionSupported { XCTAssertFalse(filter.isLensCorrectionEnabled) }
        if filter.isLuminanceNoiseReductionSupported { XCTAssertEqual(filter.luminanceNoiseReductionAmount, 0) }
        if filter.isColorNoiseReductionSupported { XCTAssertEqual(filter.colorNoiseReductionAmount, 0) }
        if filter.isSharpnessSupported { XCTAssertEqual(filter.sharpnessAmount, 0) }
        if filter.isContrastSupported { XCTAssertEqual(filter.contrastAmount, 0) }
        if filter.isDetailSupported { XCTAssertEqual(filter.detailAmount, 0) }
        if filter.isMoireReductionSupported { XCTAssertEqual(filter.moireReductionAmount, 0) }
        if filter.isLocalToneMapSupported { XCTAssertEqual(filter.localToneMapAmount, 0) }
        if #available(macOS 16.0, *), filter.isHighlightRecoverySupported {
            XCTAssertFalse(filter.isHighlightRecoveryEnabled)
        }
        // outputImage alone is lazy; require a real, non-deferred CGImage and
        // populated colored samples, not just a plausible CIImage extent.
        assertColoredAndNonempty(try materializedRGB16(loaded.image))
    }

    func testValidCFAProducesFullNativeGridColoredRGB16Guide() throws {
        let url = try writeDNG(orientation: .up)
        // Public entry points, without an injected decoder or prepared CIImage.
        let loaded = try FullResolutionImageSource.loadWithMetadata(from: url)
        XCTAssertEqual(loaded.exifOrientation, .up)
        XCTAssertEqual(loaded.image.extent, Self.bounds)
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        settings.sharpening.amount = 0
        settings.noiseReduction.luminance = 0
        settings.noiseReduction.color = 0
        let guide = try MaskRefineGuideRenderer.render(
            from: url, settings: settings, width: Self.width, height: Self.height
        )
        XCTAssertEqual(guide.width, Self.width)
        XCTAssertEqual(guide.height, Self.height)
        assertColoredAndNonempty(guide.rgb16)
    }

    func testNativeWhiteBalanceChangesRAWDevelopmentWithSeparateCacheEntries() throws {
        let profile = try XCTUnwrap(NativeWhiteBalanceProfile.canonEOSR)
        // Independent inputs evaluated by the installed IC_RGBToKelvinTint.
        let measured = try XCTUnwrap(profile.kelvinTint(from: "2;1;1"))
        XCTAssertEqual(measured.kelvin, 7936.223633, accuracy: 0.02)
        XCTAssertEqual(measured.tint, -16.747671, accuracy: 0.002)
        XCTAssertEqual(profile.kelvinTint(from: "4;2;2"), measured)
        XCTAssertNil(profile.kelvinTint(from: "2;1;;1"))
        XCTAssertNil(profile.kelvinTint(from: "2;0;1"))
        let gains = try XCTUnwrap(profile.gains(for: measured))
        let restored = try XCTUnwrap(profile.kelvinTint(from: gains))
        XCTAssertEqual(restored.kelvin, measured.kelvin, accuracy: 0.02)
        XCTAssertEqual(restored.tint, measured.tint, accuracy: 0.002)

        let rawURL = try writeDNG(orientation: .up)
        XCTAssertNil(NativeWhiteBalanceProfile.forOriginal(at: rawURL))
        let eipURL = temporaryRoot.appendingPathComponent("white-balance.eip")
        try EIPManager.shared.packToEIP(rawURL: rawURL, settingsURL: nil, iccURL: nil, outputURL: eipURL)
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        let engine = RawImageEngine.shared
        let asShot = KelvinTint(kelvin: 5100, tint: 1)
        func render(_ url: URL, balance: KelvinTint) throws -> [UInt16] {
            settings.rawWhiteBalance = RAWWhiteBalance(target: balance, asShot: asShot)
            let image = try XCTUnwrap(engine.developImage(at: url, with: settings))
            XCTAssertEqual(image.extent, Self.bounds)
            return try materializedRGB16(image)
        }
        let shifted = KelvinTint(kelvin: 5900, tint: 10)
        let baseline = try render(rawURL, balance: asShot)
        let adjusted = try render(rawURL, balance: shifted)
        XCTAssertNotEqual(baseline, adjusted)
        XCTAssertEqual(try render(eipURL, balance: shifted), adjusted)
        XCTAssertEqual(try render(rawURL, balance: asShot), baseline)

        settings.rawWhiteBalance = RAWWhiteBalance(target: shifted, asShot: asShot)
        settings.geometry.nativeCanvasOrientation = .init(rotation: 90, flip: .none)
        let portrait = try XCTUnwrap(engine.developImage(at: rawURL, with: settings, quality: .export))
        XCTAssertEqual(portrait.extent.size, CGSize(width: Self.height, height: Self.width))
    }

    func testNativeAndLegacyEIPDevelopTheContainedRAWAndExportAtFullResolution() throws {
        let rawURL = try writeDNG(orientation: .up)
        let nativeURL = temporaryRoot.appendingPathComponent("native.eip")
        try EIPManager.shared.packToEIP(rawURL: rawURL, settingsURL: nil, iccURL: nil, outputURL: nativeURL)

        let legacyMembers = temporaryRoot.appendingPathComponent("legacy-members", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyMembers, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: rawURL, to: legacyMembers.appendingPathComponent("legacy.dng"))
        try "<eipPackage version=\"1\"><originalRaw file=\"legacy.dng\" /></eipPackage>"
            .write(to: legacyMembers.appendingPathComponent("Manifest.xml"), atomically: true, encoding: .utf8)
        let legacyURL = temporaryRoot.appendingPathComponent("legacy.eip")
        let archive = Process()
        archive.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        archive.arguments = ["-c", "-k", "--noextattr", "--norsrc", legacyMembers.path, legacyURL.path]
        try archive.run()
        archive.waitUntilExit()
        XCTAssertEqual(archive.terminationStatus, 0)
        XCTAssertFalse(try EIPZIPDirectory(url: legacyURL).original().isStored)

        let standalone = try FullResolutionImageSource.loadWithMetadata(from: rawURL)
        let pixels = try materializedRGB16(standalone.image)
        for package in [nativeURL, legacyURL] {
            let contained = try FullResolutionImageSource.loadWithMetadata(from: package)
            XCTAssertTrue(contained.isRAW)
            XCTAssertEqual(contained.pixelSize, standalone.pixelSize)
            XCTAssertEqual(contained.hasLinearSRGBCoverBasis, standalone.hasLinearSRGBCoverBasis)
            XCTAssertTrue(try materializedRGB16(contained.image) == pixels, package.lastPathComponent)
        }

        let engine = RawImageEngine.shared
        let settings = IC_ProcessSettings()
        let frame = try XCTUnwrap(engine.developNativeViewerFrame(
            at: nativeURL, expectedRawSize: Self.bounds.size, with: settings
        ))
        XCTAssertEqual(frame.sourceURL, nativeURL)
        XCTAssertEqual(frame.image.extent.size, Self.bounds.size)
        assertColoredAndNonempty(try materializedRGB16(frame.image))
        XCTAssertNotNil(OriginalImageInput.thumbnail(at: nativeURL, maximumSize: 64))

        let jpeg = temporaryRoot.appendingPathComponent("developed.jpg")
        try ExportFileWriter().write(
            sourceURL: nativeURL, processSettings: settings, exportSettings: IC_ExportSettings(), destinationURL: jpeg
        )
        let jpegSource = try XCTUnwrap(CGImageSourceCreateWithURL(jpeg as CFURL, nil))
        let jpegImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(jpegSource, 0, nil))
        XCTAssertEqual(jpegImage.width, Self.width)
        XCTAssertEqual(jpegImage.height, Self.height)
    }

    func testPortraitEIPExportAppliesOrientationOnce() throws {
        let rawURL = try writeDNG(orientation: .right)
        let package = temporaryRoot.appendingPathComponent("portrait.eip")
        try EIPManager.shared.packToEIP(rawURL: rawURL, settingsURL: nil, iccURL: nil, outputURL: package)
        let contained = try FullResolutionImageSource.loadWithMetadata(from: package)
        XCTAssertEqual(contained.exifOrientation, .right)
        XCTAssertEqual(contained.pixelSize, Self.bounds.size)

        let jpeg = temporaryRoot.appendingPathComponent("portrait.jpg")
        try ExportFileWriter().write(sourceURL: package, processSettings: IC_ProcessSettings(),
                                     exportSettings: IC_ExportSettings(), destinationURL: jpeg)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(jpeg as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, Self.height)
        XCTAssertEqual(image.height, Self.width)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual((properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1, 1)
    }

    func testSimpleNativeCloneUsesTheFullRAWGridForViewerAndCroppedExport() throws {
        let url = try writeDNG(orientation: .up)
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        settings.sharpening.amount = 0
        settings.noiseReduction.luminance = 0
        settings.noiseReduction.color = 0
        settings.noiseReduction.singlePixel = 0
        let engine = RawImageEngine.shared
        let baseline = try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: Self.bounds.size,
                                                                     with: settings))
        let x = 246, y = 150
        let sx = 64, sy = 64
        var mask = [UInt8](repeating: 0, count: Self.width * Self.height)
        for row in (y - 3)...(y + 3) {
            for column in (x - 3)...(x + 3) { mask[row * Self.width + column] = 255 }
        }
        let clone = try XCTUnwrap(NativeCloneRenderOperationTests.makeClone(width: Self.width, height: Self.height,
            pixels: mask, source: .init(x: Float(sx), y: Float(sy)), destination: .init(x: Float(x), y: Float(y))))
        settings.localAdjustments[0].nativeRepair = .clone(clone)
        let full = try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: Self.bounds.size,
                                                                 with: settings))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAf])
        func rgba(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> [Float] {
            var pixel = [Float](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                               format: .RGBAf, colorSpace: space)
            }
            return pixel
        }
        let sourcePoint = CGPoint(x: sx, y: Self.height - 1 - sy)
        let targetPoint = CGPoint(x: x, y: Self.height - 1 - y)
        let expected = rgba(baseline.image, sourcePoint.x, sourcePoint.y)
        let old = rgba(baseline.image, targetPoint.x, targetPoint.y)
        XCTAssertGreaterThan(zip(expected, old).map { abs($0 - $1) }.max() ?? 0, 0.03)
        let copied = rgba(full.image, targetPoint.x, targetPoint.y)
        for i in 0..<4 { XCTAssertEqual(copied[i], expected[i], accuracy: 0.001) }

        settings.geometry.cropRect = CGRect(x: 0.57, y: 0.29, width: 0.39, height: 0.55)
        let cropped = try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: Self.bounds.size,
                                                                    with: settings))
        XCTAssertFalse(cropped.cropPixelRect.contains(sourcePoint))
        XCTAssertTrue(cropped.cropPixelRect.contains(targetPoint))
        let exported = try XCTUnwrap(engine.developImage(at: url, with: settings, quality: .export))
        XCTAssertEqual(exported.extent, cropped.image.extent)
        let exportedPixel = rgba(exported, targetPoint.x - cropped.cropPixelRect.minX,
                                 targetPoint.y - cropped.cropPixelRect.minY)
        for i in 0..<4 { XCTAssertEqual(exportedPixel[i], expected[i], accuracy: 0.001) }
    }

    func testEXIFRotationIsRetainedWithoutRotatingTheNativeCFAGrid() throws {
        let uprightURL = try writeDNG(orientation: .up)
        let rotatedURL = try writeDNG(orientation: .right)
        let upright = try FullResolutionImageSource.loadWithMetadata(from: uprightURL)
        let rotated = try FullResolutionImageSource.loadWithMetadata(from: rotatedURL)
        XCTAssertEqual(upright.exifOrientation, .up)
        XCTAssertEqual(rotated.exifOrientation, .right)
        // A non-square sensor makes an accidental 90-degree axis swap visible.
        XCTAssertEqual(upright.image.extent, Self.bounds)
        XCTAssertEqual(rotated.image.extent, Self.bounds)
        XCTAssertEqual(rotated.pixelSize, CGSize(width: Self.width, height: Self.height))
        let expected = try materializedRGB16(upright.image)
        let actual = try materializedRGB16(rotated.image)
        assertColoredAndNonempty(expected)
        assertColoredAndNonempty(actual)
        // Compare two decodes on this OS, not an Apple-version-specific pixel
        // oracle. Small readback rounding is irrelevant to the grid contract.
        XCTAssertEqual(actual.count, expected.count)
        let maximumDifference = zip(actual, expected).map { abs(Int($0.0) - Int($0.1)) }.max() ?? Int.max
        XCTAssertLessThanOrEqual(maximumDifference, 8, "EXIF metadata must not rotate or mirror source pixels")
    }

    private static var bounds: CGRect {
        CGRect(x: 0, y: 0, width: width, height: height)
    }

    private func assertColoredAndNonempty(
        _ rgb: [UInt16], file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(rgb.count, Self.width * Self.height * 3, file: file, line: line)
        guard rgb.count == Self.width * Self.height * 3 else { return }
        XCTAssertTrue(rgb.contains { $0 > 512 && $0 < 65000 }, "Expected nonblack, unclipped samples",
                      file: file, line: line)
        let hasColor = stride(from: 0, to: rgb.count, by: 3).contains { offset in
            let red = Int(rgb[offset]), green = Int(rgb[offset + 1]), blue = Int(rgb[offset + 2])
            return max(red, max(green, blue)) - min(red, min(green, blue)) > 1024
        }
        XCTAssertTrue(hasColor, "A CFA decode/guide must contain RGB color, not a grayscale proxy",
                      file: file, line: line)
        let redSamples = stride(from: 0, to: rgb.count, by: 3).map { Int(rgb[$0]) }
        XCTAssertGreaterThan((redSamples.max() ?? 0) - (redSamples.min() ?? 0), 1024,
                             "The asymmetric color patches must not become a constant image", file: file, line: line)
    }

    private func materializedRGB16(_ image: CIImage) throws -> [UInt16] {
        let context = CIContext(options: [.workingFormat: CIFormat.RGBAf, .cacheIntermediates: false])
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let rendered = try XCTUnwrap(context.createCGImage(
            image, from: Self.bounds, format: .RGBA16, colorSpace: space, deferred: false
        ), "The synthetic CFA output must materialize with the installed Core Image backend")
        XCTAssertEqual(rendered.width, Self.width)
        XCTAssertEqual(rendered.height, Self.height)
        XCTAssertEqual(rendered.bitsPerComponent, 16)
        XCTAssertEqual(rendered.bitsPerPixel, 64)
        let data = try XCTUnwrap(rendered.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        XCTAssertGreaterThanOrEqual(rendered.bytesPerRow, Self.width * 8)
        XCTAssertGreaterThanOrEqual(CFDataGetLength(data), rendered.bytesPerRow * Self.height)
        guard rendered.bytesPerRow >= Self.width * 8,
              CFDataGetLength(data) >= rendered.bytesPerRow * Self.height else {
            throw MaskRefineGuideRenderer.Failure.renderFailed
        }
        let littleEndian = rendered.bitmapInfo.contains(.byteOrder16Little)
        var rgb = [UInt16](repeating: 0, count: Self.width * Self.height * 3)
        for row in 0..<Self.height {
            for column in 0..<Self.width {
                for channel in 0..<3 {
                    let offset = row * rendered.bytesPerRow + column * 8 + channel * 2
                    let first = UInt16(bytes[offset]), second = UInt16(bytes[offset + 1])
                    rgb[(row * Self.width + column) * 3 + channel] = littleEndian
                        ? first | second << 8 : first << 8 | second
                }
            }
        }
        return rgb
    }

    private func writeDNG(orientation: CGImagePropertyOrientation) throws -> URL {
        let url = temporaryRoot.appendingPathComponent("synthetic-rggb-\(orientation.rawValue).dng")
        try Self.dng(orientation: orientation).write(to: url)
        return url
    }

    private struct Entry {
        let tag: UInt16
        let type: UInt16
        let count: UInt32
        let payload: [UInt8]
    }

    /// Classic little-endian TIFF, one full-resolution CFA primary IFD, one
    /// uncompressed UInt16 strip. No SubIFDs, JPEGs, thumbnails or next IFD.
    private static func dng(orientation: CGImagePropertyOrientation, includeExposure: Bool = false, xmp: Data? = nil) -> Data {
        func bytes(_ value: UInt32, count: Int = 4) -> [UInt8] {
            (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        func shorts(_ tag: UInt16, _ values: [UInt16]) -> Entry {
            Entry(tag: tag, type: 3, count: UInt32(values.count),
                  payload: values.flatMap { bytes(UInt32($0), count: 2) })
        }
        func longs(_ tag: UInt16, _ values: [UInt32]) -> Entry {
            Entry(tag: tag, type: 4, count: UInt32(values.count), payload: values.flatMap { bytes($0) })
        }
        func ascii(_ tag: UInt16, _ value: String) -> Entry {
            let payload = Array(value.utf8) + [0]
            return Entry(tag: tag, type: 2, count: UInt32(payload.count), payload: payload)
        }
        func rationals(_ tag: UInt16, _ values: [Int32], denominator: UInt32 = 1, signed: Bool = false) -> Entry {
            Entry(tag: tag, type: signed ? 10 : 5, count: UInt32(values.count),
                  payload: values.flatMap { bytes(UInt32(bitPattern: $0)) + bytes(denominator) })
        }
        var entries: [Entry] = [
            longs(254, [0]), // NewSubfileType: full-resolution primary image.
            longs(256, [UInt32(width)]), longs(257, [UInt32(height)]),
            shorts(258, [16]), // BitsPerSample.
            shorts(259, [1]), // Compression: none.
            shorts(262, [32803]), // PhotometricInterpretation: CFA, not RGB/JPEG.
            ascii(271, "Synthetic Test Camera"), ascii(272, "RGGB \(width)x\(height)"),
            longs(273, [0]), // StripOffsets, filled after laying out metadata.
            shorts(274, [UInt16(orientation.rawValue)]), shorts(277, [1]),
            longs(278, [UInt32(height)]), longs(279, [UInt32(width * height * 2)]),
            shorts(284, [1]), shorts(339, [1]), // Chunky, unsigned integer samples.
            shorts(33421, [2, 2]), // CFARepeatPatternDim.
            Entry(tag: 33422, type: 1, count: 4, payload: [0, 1, 1, 2]), // RGGB.
            Entry(tag: 50706, type: 1, count: 4, payload: [1, 4, 0, 0]), // DNGVersion.
            Entry(tag: 50707, type: 1, count: 4, payload: [1, 1, 0, 0]), // DNGBackwardVersion.
            ascii(50708, "Synthetic Test Camera RGGB \(width)x\(height)"), // UniqueCameraModel.
            Entry(tag: 50710, type: 1, count: 3, payload: [0, 1, 2]), // CFAPlaneColor.
            shorts(50711, [1]), // CFALayout: rectangular.
            shorts(50713, [1, 1]), rationals(50714, [64]), // BlackLevel repeat/level.
            longs(50717, [65535]), // WhiteLevel.
            rationals(50718, [1, 1]), // DefaultScale: native sensor grid.
            shorts(50719, [0, 0]), longs(50720, [UInt32(width), UInt32(height)]),
            // ColorMatrix1 maps XYZ (D65) to synthetic linear-sRGB camera RGB.
            // Negative coefficients are signed TIFF SRATIONALs, not UInt32 ratios.
            rationals(50721, [3240454, -1537139, -498531,
                             -969266, 1876011, 41556,
                             55643, -204026, 1057225], denominator: 1_000_000, signed: true),
            rationals(50728, [1, 1, 1]), // AsShotNeutral, unit camera white balance.
            rationals(50730, [0], signed: true), // BaselineExposure.
            rationals(50731, [1]), rationals(50732, [1]), rationals(50734, [1]),
            shorts(50778, [21]), // CalibrationIlluminant1: D65.
            longs(50829, [0, 0, UInt32(height), UInt32(width)]) // ActiveArea: all pixels.
        ]
        if includeExposure { entries.append(longs(34665, [0])) }
        if let xmp { entries.append(Entry(tag: 700, type: 1, count: UInt32(xmp.count), payload: Array(xmp))) }
        entries.sort { $0.tag < $1.tag }
        let payloadStart = 8 + 2 + entries.count * 12 + 4
        var externalPayload: [UInt8] = []
        var valueFields: [[UInt8]] = []
        for entry in entries {
            if entry.payload.count <= 4 {
                valueFields.append(entry.payload + Array(repeating: 0, count: 4 - entry.payload.count))
            } else {
                if (payloadStart + externalPayload.count) % 2 != 0 { externalPayload.append(0) }
                valueFields.append(bytes(UInt32(payloadStart + externalPayload.count)))
                externalPayload += entry.payload
            }
        }
        if (payloadStart + externalPayload.count) % 2 != 0 { externalPayload.append(0) }
        if includeExposure {
            let exif = [
                rationals(33434, [1], denominator: 400),
                rationals(33437, [28], denominator: 10),
                shorts(34855, [640]),
                Entry(tag: 36864, type: 7, count: 4, payload: Array("0231".utf8)),
                rationals(37386, [335], denominator: 10)
            ]
            let offset = payloadStart + externalPayload.count
            valueFields[entries.firstIndex { $0.tag == 34665 }!] = bytes(UInt32(offset))
            let exifPayloadStart = offset + 2 + exif.count * 12 + 4
            var exifPayload: [UInt8] = []
            externalPayload += bytes(UInt32(exif.count), count: 2)
            for entry in exif {
                externalPayload += bytes(UInt32(entry.tag), count: 2)
                externalPayload += bytes(UInt32(entry.type), count: 2) + bytes(entry.count)
                if entry.payload.count <= 4 {
                    externalPayload += entry.payload + Array(repeating: 0, count: 4 - entry.payload.count)
                } else {
                    externalPayload += bytes(UInt32(exifPayloadStart + exifPayload.count))
                    exifPayload += entry.payload
                }
            }
            externalPayload += bytes(0) + exifPayload
        }
        let stripOffset = UInt32(payloadStart + externalPayload.count)
        var result = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0])
        result.append(contentsOf: bytes(UInt32(entries.count), count: 2))
        for (index, entry) in entries.enumerated() {
            result.append(contentsOf: bytes(UInt32(entry.tag), count: 2))
            result.append(contentsOf: bytes(UInt32(entry.type), count: 2))
            result.append(contentsOf: bytes(entry.count))
            result.append(contentsOf: entry.tag == 273 ? bytes(stripOffset) : valueFields[index])
        }
        result.append(contentsOf: bytes(0)) // No next IFD or embedded preview.
        result.append(contentsOf: externalPayload)
        // Four large asymmetric color patches plus a small deterministic ramp.
        // Each 2x2 tile samples one RGB scene value at R, G, G, B positions.
        let patches: [[UInt16]] = [[42000, 10000, 6000], [7000, 38000, 11000],
                                   [9000, 13000, 41000], [34000, 26000, 5000]]
        for row in 0..<height {
            for column in 0..<width {
                let patch = (row < height / 2 ? 0 : 2) + (column < width / 2 ? 0 : 1)
                let channel = row % 2 == 0 ? (column % 2 == 0 ? 0 : 1) : (column % 2 == 0 ? 1 : 2)
                let ramp = UInt16((column / 2) * 19 + (row / 2) * 31)
                result.append(contentsOf: bytes(UInt32(patches[patch][channel] + ramp), count: 2))
            }
        }
        return result
    }
}
