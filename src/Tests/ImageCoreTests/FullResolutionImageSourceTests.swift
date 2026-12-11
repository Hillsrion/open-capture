import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ImageCore

final class FullResolutionImageSourceTests: XCTestCase {
    private var temporaryRoot: URL!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("FullResolutionImageSource-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryRoot { try FileManager.default.removeItem(at: temporaryRoot) }
        temporaryRoot = nil
    }

    func testPNGIsNotLimitedTo4096Pixels() throws {
        let width = 8193
        let height = 7
        let image = try rgbaImage(
            bytes: Array(repeating: [UInt8(17), 83, 191, 255], count: width * height).flatMap { $0 },
            width: width, height: height
        )
        let url = temporaryRoot.appendingPathComponent("wide.png")
        try write(image, to: url, type: .png)

        let loaded = try FullResolutionImageSource.loadWithMetadata(from: url)
        XCTAssertEqual(loaded.image.extent, CGRect(x: 0, y: 0, width: width, height: height))
        XCTAssertEqual(loaded.pixelSize, CGSize(width: width, height: height))
        XCTAssertEqual(loaded.exifOrientation, .up)
        XCTAssertNotNil(FullResolutionImageSource.loadIfAvailable(from: url))
    }

    func testViewerDetailResolvesOnePixelStripesBeyondThePreviewLimit() throws {
        let width = 8192
        let height = 32
        let pair: [UInt8] = [0, 0, 0, 255, 255, 255, 255, 255]
        let bytes = Array(repeating: pair, count: width * height / 2).flatMap { $0 }
        let input = try rgbaImage(bytes: bytes, width: width, height: height)
        let viewport = CGRect(x: 0.75, y: 0.25, width: 0.125, height: 0.5)
        let engine = RawImageEngine.shared
        for type in [UTType.png, .tiff] {
            let url = temporaryRoot.appendingPathComponent("stripes").appendingPathExtension(for: type)
            try write(input, to: url, type: type)
            let settings = IC_ProcessSettings()
            let detail = try XCTUnwrap(engine.developViewerDetail(at: url, with: settings, viewport: viewport))
            XCTAssertEqual(detail.extent, CGRect(x: 0, y: 0, width: width, height: height))
            let region = CGRect(x: 6512, y: 12, width: 8, height: 1)
            let strip = detail.cropped(to: region).transformed(by: CGAffineTransform(translationX: -6512, y: -12))
            let pixels = try topDownRGBA(strip)
            for x in 0..<8 {
                if x.isMultiple(of: 2) { XCTAssertLessThan(pixels[x * 4], 20) }
                else { XCTAssertGreaterThan(pixels[x * 4], 235) }
            }
        }
    }

    func testEXIFMetadataNeverRotatesOrMirrorsTheSourceMaskGrid() throws {
        // Deliberately asymmetric, top-down grid: R G B / C M Y. Even EXIF
        // orientations 5...8 must keep native 3x2 axes, not swap them to 2x3.
        let pixels: [UInt8] = [
            255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255,
            0, 255, 255, 255, 255, 0, 255, 255, 255, 255, 0, 255
        ]
        let image = try rgbaImage(bytes: pixels, width: 3, height: 2)
        for value in UInt32(1)...8 {
            let url = temporaryRoot.appendingPathComponent("orientation-\(value).tiff")
            try write(image, to: url, type: .tiff, properties: [kCGImagePropertyOrientation: value])
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try XCTUnwrap(
                CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            )
            XCTAssertEqual((properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value, value)

            let loaded = try FullResolutionImageSource.loadWithMetadata(from: url)
            XCTAssertEqual(loaded.image.extent, CGRect(x: 0, y: 0, width: 3, height: 2))
            XCTAssertEqual(loaded.pixelSize, CGSize(width: 3, height: 2))
            XCTAssertEqual(loaded.exifOrientation.rawValue, value)
            let actual = try topDownRGBA(loaded.image)
            XCTAssertEqual(actual.count, pixels.count)
            for (index, pair) in zip(actual, pixels).enumerated() {
                XCTAssertLessThanOrEqual(
                    abs(Int(pair.0) - Int(pair.1)), 1, "EXIF \(value), component \(index)"
                )
            }
        }
    }

    func testViewerProxyKeepsSeparateRawAndEXIFOrientedAxesForSameURL() throws {
        let image = try rgbaImage(bytes: Array(repeating: [UInt8(255), 0, 0, 255], count: 6).flatMap { $0 },
                                  width: 3, height: 2)
        let url = temporaryRoot.appendingPathComponent("viewer-orientation.tiff")
        try write(image, to: url, type: .tiff, properties: [kCGImagePropertyOrientation: 6])
        let engine = RawImageEngine.shared
        var settings = IC_ProcessSettings()
        XCTAssertEqual(engine.developImage(at: url, with: settings)?.extent.size, CGSize(width: 2, height: 3))
        settings.geometry.nativeCanvasOrientation = .init(rotation: 0, flip: .none)
        XCTAssertEqual(engine.developImage(at: url, with: settings)?.extent.size, CGSize(width: 3, height: 2))
        settings.geometry.nativeCanvasOrientation = .init(rotation: 90, flip: .horizontal)
        XCTAssertEqual(engine.developImage(at: url, with: settings)?.extent.size, CGSize(width: 2, height: 3))
        settings.geometry.nativeCanvasOrientation = nil
        XCTAssertEqual(engine.developImage(at: url, with: settings)?.extent.size, CGSize(width: 2, height: 3))
    }

    func testNativeViewerFrameUsesTheDecodedRawGridAndActualRenderCrop() throws {
        let image = try rgbaImage(bytes: Array(repeating: [UInt8(255), 0, 0, 255], count: 6).flatMap { $0 },
                                  width: 3, height: 2)
        let url = temporaryRoot.appendingPathComponent("native-viewer.tiff")
        try write(image, to: url, type: .tiff, properties: [kCGImagePropertyOrientation: 6])
        let engine = RawImageEngine.shared
        let rawSize = CGSize(width: 3, height: 2)
        var settings = IC_ProcessSettings()
        XCTAssertEqual(engine.developImage(at: url, with: settings)?.extent.size, CGSize(width: 2, height: 3))
        XCTAssertNil(engine.developNativeViewerFrame(at: url, expectedRawSize: rawSize, with: settings),
                     "No implicit EXIF composition is allowed on a native frame")
        settings.geometry.nativeCanvasOrientation = .init(rotation: 90, flip: .horizontal)
        settings.geometry.cropRect = CGRect(x: 0.5, y: 0, width: 0.5, height: 2.0 / 3)
        let frame = try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: rawSize, with: settings))
        XCTAssertEqual(frame.rawCanvas.rawSize, rawSize)
        XCTAssertEqual(frame.rawCanvas.canvasSize, CGSize(width: 2, height: 3))
        XCTAssertEqual(frame.cropPixelRect, CGRect(x: 1, y: 1, width: 1, height: 2))
        XCTAssertEqual(frame.image.extent, CGRect(x: 0, y: 0, width: 1, height: 2))
        XCTAssertTrue(frame.isCurrentSource())
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: url.path)
        XCTAssertFalse(frame.isCurrentSource())
        XCTAssertNil(engine.developNativeViewerFrame(at: url, expectedRawSize: CGSize(width: 2, height: 3), with: settings))
    }

    func testNativeViewerFrameDoesNotPromoteAPlaceholderOrUnprovenPerspective() throws {
        let engine = RawImageEngine.shared
        let url = temporaryRoot.appendingPathComponent("missing.png")
        let size = CGSize(width: 3, height: 2)
        var settings = IC_ProcessSettings()
        XCTAssertNotNil(engine.developImage(at: url, with: settings))
        XCTAssertNil(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
        let image = try rgbaImage(bytes: Array(repeating: 255, count: 24), width: 3, height: 2)
        try write(image, to: url, type: .png)
        XCTAssertNotNil(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
        settings.geometry.keystoneAmount = 100
        settings.geometry.keystoneTiltX = 20
        XCTAssertNil(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
        settings.geometry.keystoneAmount = 0
        settings.lensCorrection.distortion = 1
        XCTAssertNil(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
    }

    func test16BitPNGDoesNotPassThroughAn8BitDisplayBitmap() throws {
        // Two red levels separated by one 16-bit step, well below an 8-bit step.
        let components: [UInt16] = [32768, 0, 0, 65535, 32769, 0, 0, 65535]
        let bytes = components.flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] }
        let image = try rgbaImage(bytes: bytes, width: 2, height: 1, bitsPerComponent: 16)
        let url = temporaryRoot.appendingPathComponent("precision.png")
        try write(image, to: url, type: .png)

        let loaded = try FullResolutionImageSource.load(from: url)
        let decoded = try XCTUnwrap(loaded.cgImage)
        XCTAssertEqual(decoded.bitsPerComponent, 16)
        var samples = [Float](repeating: 0, count: 8)
        let context = CIContext(options: [
            .useSoftwareRenderer: true,
            .workingFormat: CIFormat.RGBAf.rawValue
        ])
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        samples.withUnsafeMutableBytes { buffer in
            guard let pointer = buffer.baseAddress else { return }
            context.render(loaded, toBitmap: pointer, rowBytes: 8 * MemoryLayout<Float>.size,
                           bounds: loaded.extent, format: .RGBAf, colorSpace: colorSpace)
        }
        XCTAssertGreaterThan(samples[4], samples[0])
        XCTAssertLessThan(samples[4] - samples[0], 1 / Float(255))
    }

    func testMissingAndNonFileURLsHaveTypedFailuresAndNilConvenienceResults() {
        let missing = temporaryRoot.appendingPathComponent("missing.png")
        assertFailure(.missingFile(missing), at: missing)
        let remote = URL(string: "https://example.invalid/source.png")!
        assertFailure(.notFileURL(remote), at: remote)
    }

    func testDirectoryAndCorruptSourcesNeverProduceAPlaceholder() throws {
        let directory = temporaryRoot.appendingPathComponent("directory.png", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        assertFailure(.unreadableFile(directory), at: directory)
        let corrupt = temporaryRoot.appendingPathComponent("corrupt.png")
        try Data("not an image".utf8).write(to: corrupt)
        XCTAssertThrowsError(try FullResolutionImageSource.load(from: corrupt)) { error in
            guard let failure = error as? FullResolutionImageSource.LoadError else {
                return XCTFail("Expected a typed source failure, got \(error)")
            }
            XCTAssertTrue(failure == .unsupportedFormat(corrupt) || failure == .decodingFailed(corrupt))
        }
        XCTAssertNil(FullResolutionImageSource.loadIfAvailable(from: corrupt))
    }

    func testUnreadableFileHasTypedFailure() throws {
        let url = temporaryRoot.appendingPathComponent("unreadable.png")
        try write(try rgbaImage(bytes: [255, 0, 0, 255], width: 1, height: 1), to: url, type: .png)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        guard !FileManager.default.isReadableFile(atPath: url.path) else {
            throw XCTSkip("The test process can bypass file permissions")
        }
        assertFailure(.unreadableFile(url), at: url)
    }

    func testContentTypeWinsOverFalseRAWExtension() throws {
        let url = temporaryRoot.appendingPathComponent("actually-png.dng")
        try write(try rgbaImage(bytes: [255, 0, 0, 255], width: 1, height: 1), to: url, type: .png)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.png.identifier)
        let loaded = try FullResolutionImageSource.loadWithMetadata(from: url, rawFilterFactory: { _ in
            XCTFail("A RAW-looking extension must not override detected PNG content")
            return nil
        })
        XCTAssertEqual(loaded.pixelSize, CGSize(width: 1, height: 1))
    }

    func testOrdinaryTIFFWithDNGExtensionIsNotAContentTaggedDNG() throws {
        let url = temporaryRoot.appendingPathComponent("actually-tiff.dng")
        try write(try rgbaImage(bytes: [255, 0, 0, 255], width: 1, height: 1), to: url, type: .tiff)
        let loaded = try FullResolutionImageSource.loadWithMetadata(from: url, rawFilterFactory: { _ in
            XCTFail("An ordinary TIFF must not be classified as RAW by its extension")
            return nil
        })
        XCTAssertEqual(loaded.pixelSize, CGSize(width: 1, height: 1))
    }

    func testRAWIdentificationUsesUTTypeConformanceAndDNGMetadata() throws {
        XCTAssertTrue(FullResolutionImageSource.isRAW(typeIdentifier: UTType.rawImage.identifier, properties: [:]))
        let dng = try XCTUnwrap(UTType(filenameExtension: "dng"))
        XCTAssertTrue(dng.conforms(to: .rawImage))
        XCTAssertTrue(FullResolutionImageSource.isRAW(typeIdentifier: dng.identifier, properties: [:]))
        XCTAssertFalse(FullResolutionImageSource.isRAW(typeIdentifier: UTType.jpeg.identifier, properties: [:]))
        XCTAssertFalse(FullResolutionImageSource.isRAW(typeIdentifier: "invalid.raw-looking-type", properties: [:]))
        XCTAssertTrue(FullResolutionImageSource.isRAW(typeIdentifier: UTType.tiff.identifier, properties: [
            kCGImagePropertyDNGDictionary: [kCGImagePropertyDNGVersion: "1.4.0.0"]
        ]))
    }

    func testRAWStubWithEmbeddedJPEGNeverFallsBackWhenDecoderIsUnavailable() throws {
        let url = temporaryRoot.appendingPathComponent("preview-only.dng")
        let previewURL = temporaryRoot.appendingPathComponent("preview.jpg")
        let preview = try rgbaImage(bytes: [255, 0, 0, 255, 0, 255, 0, 255], width: 2, height: 1)
        try write(preview, to: previewURL, type: .jpeg)
        let jpeg = try Data(contentsOf: previewURL)
        // This DNG-marked TIFF has only a reduced-resolution JPEG IFD, no CFA
        // image. The JPEG itself is valid, so this is not just random bad bytes.
        let embeddedSource = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        XCTAssertNotNil(CGImageSourceCreateImageAtIndex(embeddedSource, 0, nil))
        try previewOnlyDNG(jpeg: jpeg).write(to: url)
        var decoderAttempts = 0
        XCTAssertThrowsError(try FullResolutionImageSource.loadWithMetadata(from: url, rawFilterFactory: { _ in
            decoderAttempts += 1
            return nil
        })) { error in
            XCTAssertEqual(error as? FullResolutionImageSource.LoadError, .rawDecoderUnavailable(url))
        }
        XCTAssertEqual(decoderAttempts, 1)
        // No CFA IFD exists, so the real installed decoder must not turn this
        // preview-only container into a successful full-resolution source.
        XCTAssertThrowsError(try FullResolutionImageSource.load(from: url))
        XCTAssertNil(FullResolutionImageSource.loadIfAvailable(from: url))
    }

    func testUnidentifiedRAWStubHasNoStandardImageFallback() throws {
        let url = temporaryRoot.appendingPathComponent("truncated.dng")
        try Data([0x49, 0x49, 0x2A, 0, 8, 0, 0, 0]).write(to: url)
        XCTAssertThrowsError(try FullResolutionImageSource.load(from: url)) { error in
            guard let failure = error as? FullResolutionImageSource.LoadError else {
                return XCTFail("Expected a typed RAW failure, got \(error)")
            }
            XCTAssertTrue(failure == .rawDecoderUnavailable(url) || failure == .decodingFailed(url) ||
                          failure == .invalidDimensions(url))
        }
        XCTAssertNil(FullResolutionImageSource.loadIfAvailable(from: url))
    }

    func testGenuineRAWReadOnlyWhenExplicitlyOptedIn() throws {
        guard let path = ProcessInfo.processInfo.environment["CAPTURE_FULL_RESOLUTION_RAW_TEST_IMAGE"] else {
            throw XCTSkip("Set CAPTURE_FULL_RESOLUTION_RAW_TEST_IMAGE to a read-only genuine RAW sample")
        }
        let url = URL(fileURLWithPath: path)
        var decoder: CIRAWFilter?
        let loaded = try FullResolutionImageSource.loadWithMetadata(from: url, rawFilterFactory: {
            let filter = CIRAWFilter(imageURL: $0)
            decoder = filter
            return filter
        })
        let filter = try XCTUnwrap(decoder, "Opt-in sample must be RAW, not a renamed standard image")
        XCTAssertEqual(loaded.image.extent.origin, .zero)
        XCTAssertEqual(loaded.pixelSize, filter.nativeSize)
        XCTAssertFalse(filter.isDraftModeEnabled)
        XCTAssertEqual(filter.scaleFactor, 1)
        XCTAssertEqual(filter.orientation, .up)
        XCTAssertEqual(filter.exposure, 0)
        XCTAssertEqual(filter.baselineExposure, 0)
        XCTAssertEqual(filter.shadowBias, 0)
        XCTAssertEqual(filter.boostAmount, 0)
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
        // All fixture/output writes are under temporaryRoot, never beside this
        // opt-in sample. No GUI, RawImageEngine singleton or preferences are used.
    }

    private func assertFailure(_ expected: FullResolutionImageSource.LoadError, at url: URL) {
        XCTAssertThrowsError(try FullResolutionImageSource.load(from: url)) { error in
            XCTAssertEqual(error as? FullResolutionImageSource.LoadError, expected)
        }
        XCTAssertNil(FullResolutionImageSource.loadIfAvailable(from: url))
    }

    private func rgbaImage(
        bytes: [UInt8], width: Int, height: Int, bitsPerComponent: Int = 8
    ) throws -> CGImage {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        var info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        if bitsPerComponent == 16 { info.insert(.byteOrder16Big) }
        return try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: bitsPerComponent,
            bitsPerPixel: bitsPerComponent * 4, bytesPerRow: width * 4 * (bitsPerComponent / 8),
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: info,
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    private func write(
        _ image: CGImage, to url: URL, type: UTType, properties: [CFString: Any] = [:]
    ) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func topDownRGBA(_ image: CIImage) throws -> [UInt8] {
        let width = Int(image.extent.width)
        let height = Int(image.extent.height)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var output = [UInt8]()
        for row in 0..<height {
            var bytes = [UInt8](repeating: 0, count: width * 4)
            bytes.withUnsafeMutableBytes { buffer in
                guard let pointer = buffer.baseAddress else { return }
                // Match top-down mask rows deliberately, not CI bitmap ordering.
                context.render(image, toBitmap: pointer, rowBytes: width * 4,
                               bounds: CGRect(x: 0, y: height - row - 1, width: width, height: 1),
                               format: .RGBA8, colorSpace: colorSpace)
            }
            output += bytes
        }
        return output
    }

    private func previewOnlyDNG(jpeg: Data) -> Data {
        // Little-endian TIFF, with a complete JPEG strip but no native RAW IFD.
        // DNGVersion/BackwardVersion are BYTE[4], stored inline in their entries.
        let entryCount: UInt16 = 14
        let bitsOffset = UInt32(8 + 2 + Int(entryCount) * 12 + 4)
        let jpegOffset = bitsOffset + 6
        let entries: [(UInt16, UInt16, UInt32, UInt32)] = [
            (254, 4, 1, 1), (256, 4, 1, 2), (257, 4, 1, 1),
            (258, 3, 3, bitsOffset), (259, 3, 1, 7), (262, 3, 1, 6),
            (273, 4, 1, jpegOffset), (277, 3, 1, 3), (278, 4, 1, 1),
            (279, 4, 1, UInt32(jpeg.count)), (284, 3, 1, 1), (274, 3, 1, 1),
            (50706, 1, 4, 0x00000401), (50707, 1, 4, 0x00000101)
        ]
        var data = Data([0x49, 0x49, 0x2A, 0, 8, 0, 0, 0])
        func append16(_ value: UInt16) { data.append(contentsOf: [UInt8(value & 255), UInt8(value >> 8)]) }
        func append32(_ value: UInt32) {
            data.append(contentsOf: (0..<4).map { UInt8((value >> ($0 * 8)) & 255) })
        }
        append16(entryCount)
        for (tag, type, count, value) in entries.sorted(by: { $0.0 < $1.0 }) {
            append16(tag)
            append16(type)
            append32(count)
            append32(value)
        }
        append32(0)
        data.append(contentsOf: [8, 0, 8, 0, 8, 0])
        data.append(jpeg)
        return data
    }
}
