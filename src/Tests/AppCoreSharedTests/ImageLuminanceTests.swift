import CoreGraphics
import ImageIO
import XCTest
@testable import AppCoreShared

final class ImageLuminanceTests: XCTestCase {
    func testImageBaseExtractsLinearLuminanceAndBufferDimensions() throws {
        let url = try makeTemporaryPNG(pixels: [
            255, 0, 0, 255,
            0, 255, 0, 255
        ], width: 2, height: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        let image = ImageBase(imageUUID: "luma", path: url.path, context: nil)

        let samples = image.getLumaBuffer()

        XCTAssertEqual(image.size, CGSize(width: 2, height: 1))
        XCTAssertEqual(image.lumaBufferSize, CGSize(width: 2, height: 1))
        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(samples[0], 0.2126, accuracy: 0.002)
        XCTAssertEqual(samples[1], 0.7152, accuracy: 0.002)
        XCTAssertEqual(image.getLumaBuffer(), samples)
    }

    func testImageBaseReturnsNoSyntheticLuminanceForMissingFile() {
        let image = ImageBase(imageUUID: "missing", path: "/missing/image.raw", context: nil)

        XCTAssertEqual(image.size, .zero)
        XCTAssertEqual(image.lumaBufferSize, .zero)
        XCTAssertTrue(image.getLumaBuffer().isEmpty)
    }

    private func makeTemporaryPNG(pixels: [UInt8], width: Int, height: Int) throws -> URL {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("png")
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
}
