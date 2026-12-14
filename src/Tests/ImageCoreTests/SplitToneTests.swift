import CoreImage
import CryptoKit
import XCTest
@testable import ImageCore

final class SplitToneTests: XCTestCase {
    // SHA-256 over native little-endian RGB16 after Run and before ICC.
    // Reproduce with Tools/NativeSplitToneReference and the four control values.
    func testAllLinearInputCodesAgainstNativeOutput() throws {
        let cases: [(Float, Float, Float, Float, String)] = [
            (241, 8, 37, 8, "5718f1c9f447ccfda6458793abb9f93969c5039d4dfb223aa478635a8c6f8f24"),
            (210, 65, 32, 65, "af6fa075addebd51dfcdcbd879bf808c9a79507f44a69747495dd8dd002ac51e"),
            (0, 100, 240, 100, "aa8a9fe5ee9fc57b367ee6b790996685100edcc8b304ee7e4a9b516947ef0f4a"),
            (115, 98, 0, 0, "87a6dddd8c3a4b2fa6a160096a029a34a72f4ca24dd03ce0063af46edb9de40f"),
            (0, 0, 120, 90, "9fdbb1bbe7f3995735347a2f2de2dbbcf38503dc9a11ad2fecba21862f6c0706")
        ]
        for (sh, ss, hh, hs, digest) in cases {
            let curve = try XCTUnwrap(SplitTone(tones(sh, ss, hh, hs)))
            var rgb = [UInt16]()
            rgb.reserveCapacity(3 * 65536)
            for y in 0...UInt16.max {
                let v = curve.rgb(y)
                rgb.append(v.x)
                rgb.append(v.y)
                rgb.append(v.z)
            }
            let actual = rgb.withUnsafeBytes { SHA256.hash(data: Data($0)) }
            XCTAssertEqual(actual.map { String(format: "%02x", $0) }.joined(), digest, "\(curve)")
        }
    }

    func testProductionContextPreservesAllLinearCodesThroughAdobeRGB() throws {
        try verifyLevels(Array(UInt16.min...UInt16.max), width: 256)
    }

    func testInactiveSettingsAndCircularHue() {
        var disabled = tones(180, 90, 60, 30)
        disabled.enabled = false
        XCTAssertNil(SplitTone(disabled))
        XCTAssertNil(SplitTone(tones(0, 0, 90, 0)))
        XCTAssertNil(SplitTone(tones(0, 0.00009, 90, 0)))
        XCTAssertEqual(SplitTone(tones(360, 40, 360, 70)), SplitTone(tones(0, 40, 0, 70)))
    }

    func testSplitToneAtLuminancesFromCopiedRAW() throws {
        guard let path = ProcessInfo.processInfo.environment["CAPTURE_FULL_RESOLUTION_RAW_TEST_IMAGE"] else {
            throw XCTSkip("Set CAPTURE_FULL_RESOLUTION_RAW_TEST_IMAGE to a disposable RAW copy")
        }
        var settings = IC_ProcessSettings()
        settings.blackAndWhite.enabled = true
        let neutral = try XCTUnwrap(RawImageEngine.shared.developImage(
            at: URL(fileURLWithPath: path), with: settings, quality: .render))
        let scale = 512 / max(neutral.extent.width, neutral.extent.height)
        let grid = neutral.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let width = Int(grid.extent.width), height = Int(grid.extent.height)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let linear = try XCTUnwrap(CGColorSpace(name: CGColorSpace.linearSRGB))
        let context = CIContext(options: [.workingColorSpace: linear, .workingFormat: CIFormat.RGBAf])
        var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        context.render(grid, toBitmap: &pixels, rowBytes: width * 16, bounds: bounds,
                       format: .RGBAf, colorSpace: linear)
        let levels = pixels.map { UInt16((min(1, max(0, $0.x)) * 65535).rounded()) }
        XCTAssertGreaterThan(Set(levels).count, 1)
        try verifyLevels(levels, width: width)
    }

    private func verifyLevels(_ levels: [UInt16], width: Int) throws {
        let bounds = CGRect(x: 0, y: 0, width: width, height: levels.count / width)
        let linear = try XCTUnwrap(CGColorSpace(name: CGColorSpace.linearSRGB))
        let adobe = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        var settings = IC_ProcessSettings()
        // Feed exactly the same linear codes to both implementations, independent
        // of sensor decoding, sensitivity and the upstream noise reduction.
        let samples = levels.map { level -> SIMD4<Float> in
            let f = Float(level) / 65535
            return SIMD4(f, f, f, 1)
        }
        let gray = CIImage(bitmapData: samples.withUnsafeBufferPointer { Data(buffer: $0) },
                           bytesPerRow: width * 16, size: bounds.size, format: .RGBAf, colorSpace: linear)
        settings.blackAndWhite = tones(241, 8, 37, 8)
        let curve = try XCTUnwrap(SplitTone(settings.blackAndWhite))
        let output = BlackAndWhiteOperation().execute(input: gray, settings: settings,
            parameters: SImageOperationAllParameters(settings: settings, quality: .render))
        var result = [SIMD4<UInt16>](repeating: .zero, count: levels.count)
        SplitToneRendering.context.render(output, toBitmap: &result, rowBytes: width * 8,
                                          bounds: bounds, format: .RGBA16, colorSpace: adobe)
        XCTAssertEqual(result.indices.filter { result[$0] != SIMD4(curve.rgb(levels[$0]), .max) }.count, 0)
    }

    func testCoreImageShadowsHighlightsAndReset() throws {
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let data = Data((0...255).flatMap { (i: Int) -> [UInt8] in [UInt8(i), UInt8(i), UInt8(i), 255] })
        let input = CIImage(bitmapData: data, bytesPerRow: 1024, size: CGSize(width: 256, height: 1),
                            format: .RGBA8, colorSpace: cs)
        let operation = BlackAndWhiteOperation()
        for space in [cs, CGColorSpaceCreateDeviceRGB(), try XCTUnwrap(CGColorSpace(name: CGColorSpace.linearSRGB))] {
            let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAf])
            func render(_ settings: IC_BlackAndWhiteSettings) -> [UInt8] {
                var configuration = IC_ProcessSettings()
                configuration.blackAndWhite = settings
                let output = operation.execute(input: input, settings: configuration,
                    parameters: SImageOperationAllParameters(settings: configuration, quality: .render))
                var bytes = [UInt8](repeating: 0, count: 1024)
                context.render(output, toBitmap: &bytes, rowBytes: 1024, bounds: input.extent,
                               format: .RGBA8, colorSpace: cs)
                return bytes
            }
            let neutral = render(tones(0, 0, 0, 0))
            let tinted = render(tones(241, 8, 37, 8))
            XCTAssertEqual(tinted[0], 0)
            XCTAssertGreaterThan(tinted[4 * 255], 250)
            XCTAssertGreaterThan(tinted[4 * 48 + 2], tinted[4 * 48])
            XCTAssertGreaterThan(tinted[4 * 224], tinted[4 * 224 + 2])
            XCTAssertEqual(tinted[3], 255)
            XCTAssertEqual(neutral, render(tones(241, 0, 37, 0)))
            XCTAssertEqual(tinted, render(tones(241, 8, 37, 8)))
        }
    }

    func testPrimariesUseTheDevelopedGrayAndDisableRestoresColor() throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let data = Data([255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255])
        let input = CIImage(bitmapData: data, bytesPerRow: 12, size: CGSize(width: 3, height: 1),
                            format: .RGBA8, colorSpace: space)
        let operation = BlackAndWhiteOperation()
        var settings = IC_ProcessSettings()
        settings.blackAndWhite = tones(241, 8, 37, 8)
        settings.blackAndWhite.enabled = false
        func process() -> CIImage {
            operation.execute(input: input, settings: settings,
                parameters: SImageOperationAllParameters(settings: settings, quality: .render))
        }
        XCTAssertTrue(process() === input)
        settings.blackAndWhite.enabled = true
        let tinted = process()
        let curve = try XCTUnwrap(SplitTone(settings.blackAndWhite))
        settings.blackAndWhite = tones(0, 0, 0, 0)
        let gray = process()
        let bounds = input.extent
        let context = SplitToneRendering.context
        var levels = [Float](repeating: 0, count: 12)
        var pixels = [UInt16](repeating: 0, count: 12)
        context.render(gray, toBitmap: &levels, rowBytes: 48, bounds: bounds,
                       format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB))
        context.render(tinted, toBitmap: &pixels, rowBytes: 24, bounds: bounds,
                       format: .RGBA16, colorSpace: CGColorSpace(name: CGColorSpace.adobeRGB1998))
        XCTAssertGreaterThan(levels[4], levels[0])
        XCTAssertGreaterThan(levels[0], levels[8])
        for i in [0, 4, 8] {
            let level = UInt16((levels[i] * 65535).rounded())
            XCTAssertEqual(SIMD3(pixels[i], pixels[i + 1], pixels[i + 2]), curve.rgb(level))
        }
    }

    func testDisplayFollowsAllFourEditsAndRestoresOriginal() throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAh])
        let data = Data((0...255).flatMap { (i: Int) -> [UInt8] in [UInt8(i), UInt8(i), UInt8(i), 255] })
        let input = CIImage(bitmapData: data, bytesPerRow: 1024, size: CGSize(width: 256, height: 1),
                            format: .RGBA8, colorSpace: space)
        let pipeline = RawImageEngine.RenderPipeline(sourceImage: input, context: context)
        func display(_ tones: IC_BlackAndWhiteSettings) throws -> Data {
            var settings = IC_ProcessSettings()
            settings.blackAndWhite = tones
            let frame = try XCTUnwrap(pipeline.process(settings: settings, quality: .display,
                                                       isLiveDrag: false, viewport: nil))
            var bytes = [UInt8](repeating: 0, count: 1024)
            context.render(frame, toBitmap: &bytes, rowBytes: 1024, bounds: input.extent,
                           format: .RGBA8, colorSpace: space)
            return Data(bytes)
        }
        let start = tones(241, 8, 37, 8)
        let reference = try display(start)
        for edit in [tones(60, 8, 37, 8), tones(241, 50, 37, 8),
                     tones(241, 8, 150, 8), tones(241, 8, 37, 50)] {
            XCTAssertNotEqual(try display(edit), reference)
            XCTAssertEqual(try display(start), reference)
        }
    }

    private func tones(_ sh: Float, _ ss: Float, _ hh: Float, _ hs: Float) -> IC_BlackAndWhiteSettings {
        var settings = IC_BlackAndWhiteSettings()
        settings.enabled = true
        settings.splitToneShadowHue = sh
        settings.splitToneShadowSaturation = ss
        settings.splitToneHighlightHue = hh
        settings.splitToneHighlightSaturation = hs
        return settings
    }
}
