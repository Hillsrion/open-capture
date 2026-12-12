import CoreImage
import ImageIO
import XCTest
@testable import ImageCore

final class FocusMaskSignalTests: XCTestCase {
    private let context = CIContext(options: [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])

    private func signal(_ bytes: [UInt8], width: Int, orientation: Int32 = 1) -> FocusMaskSignal {
        FocusMaskSignal(bytes: Data(bytes), width: width, height: bytes.count / width,
                        orientation: orientation, fromProxy: true)
    }

    private func alpha(_ input: CIImage, level: Double = 250, opacity: Double = 1,
                       extent: CGRect? = nil) throws -> [UInt8] {
        let bounds = extent ?? input.extent
        let image = try XCTUnwrap(COFocusMaskRenderer.rawOverlay(signal: input, extent: bounds,
            threshold: level, opacity: opacity, color: .green))
        var bytes = [UInt8](repeating: 0, count: Int(bounds.width * bounds.height) * 4)
        context.render(image, toBitmap: &bytes, rowBytes: Int(bounds.width) * 4, bounds: bounds,
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
    }

    func testEveryByteAgainstNativeStrictThresholdAndOpacity() throws {
        let ramp = signal(Array(UInt8.min...UInt8.max), width: 256).projected(settings: .init())
        for level in [200, 245, 249, 250, 251, 300, 375, 420, 499, 500] {
            let expected: [UInt8] = (0...255).map { $0 * 5 > level ? 102 : 0 }
            let actual = try alpha(ramp, level: Double(level), opacity: 0.4)
            XCTAssertEqual(actual.indices.filter { actual[$0] != expected[$0] }, [], "threshold \(level)")
        }
        XCTAssertEqual(try alpha(ramp, opacity: 0), [UInt8](repeating: 0, count: 256))
        XCTAssertEqual(try alpha(ramp, opacity: 0.5).last, 127)
    }

    func testThresholdFollowsBilinearResamplingAtTranslatedOrigin() throws {
        let data = signal([0, 100], width: 2).projected(settings: .init())
        let bounds = CGRect(x: 13, y: 29, width: 4, height: 1)
        XCTAssertEqual(try alpha(data, extent: bounds), [0, 0, 255, 255])
        XCTAssertEqual(try alpha(data, level: 400, extent: bounds), [0, 0, 0, 255])
    }

    func testProjectionUsesUprightAxesAndVariantGeometryOnly() throws {
        let data = signal(Array(repeating: [UInt8(0), 0, 180, 180], count: 2).flatMap { $0 }, width: 4)
        var settings = IC_ProcessSettings()
        let plain = try alpha(data.projected(settings: settings))
        settings.sharpeningAmount = 700
        settings.exposure = -2
        XCTAssertEqual(try alpha(data.projected(settings: settings)), plain)
        settings.flipHorizontal = true
        XCTAssertEqual(try alpha(data.projected(settings: settings)), [255, 255, 0, 0, 255, 255, 0, 0])
        settings.geometry.cropRect = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        XCTAssertEqual(try alpha(data.projected(settings: settings)), [255, 255, 255, 255])
        settings = IC_ProcessSettings()
        settings.geometry.rotation = 90
        let rotated = data.projected(settings: settings)
        XCTAssertEqual(rotated.extent.size, CGSize(width: 2, height: 4))
        XCTAssertEqual(try alpha(rotated).filter { $0 != 0 }.count, 4)
        let portrait = signal(Array(data.bytes), width: 4, orientation: 6).projected(settings: .init())
        XCTAssertEqual(portrait.extent.size, rotated.extent.size)
        XCTAssertEqual(try alpha(portrait), [0, 0, 0, 0, 255, 255, 255, 255])
    }

    func testReadGrayscaleJPEGWithoutGammaAndRejectInvalidData() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".cof")
        defer { try? FileManager.default.removeItem(at: url) }
        let pixels = Data(repeating: 50, count: 64)
        let image = try XCTUnwrap(CGImage(width: 8, height: 8, bitsPerComponent: 8, bitsPerPixel: 8,
            bytesPerRow: 8, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
            provider: try XCTUnwrap(CGDataProvider(data: pixels as CFData)), decode: nil,
            shouldInterpolate: false, intent: .defaultIntent))
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 1] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        let mask = try XCTUnwrap(FocusMaskSignal.decode(url, orientation: 6))
        XCTAssertTrue(mask.fromProxy)
        XCTAssertEqual(mask.orientation, 6)
        XCTAssertEqual(mask.bytes, pixels)
        try Data([0xff, 0xd8, 0, 0, 0, 0, 0]).write(to: url)
        XCTAssertNil(FocusMaskSignal.decode(url, orientation: 1))
    }

    func testRGBOriginalAndMissingPairAreIneligible() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try context.writePNGRepresentation(of: CIImage(color: .green).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)),
            to: url, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let rgb = await FocusMaskStore.shared.signal(original: url, mask: nil, preview: nil)
        let missing = await FocusMaskStore.shared.signal(original: url.appendingPathExtension("CR3"), mask: nil, preview: nil)
        XCTAssertNil(rgb)
        XCTAssertNil(missing)
    }
}
