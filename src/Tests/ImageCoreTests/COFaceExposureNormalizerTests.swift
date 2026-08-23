import CoreGraphics
import ImageIO
import XCTest
@testable import ImageCore

final class COFaceExposureNormalizerTests: XCTestCase {
    func testFallbackAnalysisIsDeterministic() throws {
        let image = try makeImage(red: 128, green: 128, blue: 128)
        let normalizer = COFaceExposureNormalizer(detectsFaces: false)

        let first = try XCTUnwrap(normalizer.analyzeFace(in: image))
        let second = try XCTUnwrap(normalizer.analyzeFace(in: image))

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.luma, 0.21586, accuracy: 0.0001)
        XCTAssertEqual(first.kelvin, 5_500, accuracy: 0.001)
        XCTAssertEqual(first.tint, 0, accuracy: 0.001)
    }

    func testFallbackDerivesWhiteBalanceFromRealPixelColor() throws {
        let neutral = try makeImage(red: 128, green: 128, blue: 128)
        let warm = try makeImage(red: 210, green: 120, blue: 60)
        let normalizer = COFaceExposureNormalizer(detectsFaces: false)

        let neutralReference = try XCTUnwrap(normalizer.analyzeFace(in: neutral))
        let warmReference = try XCTUnwrap(normalizer.analyzeFace(in: warm))

        XCTAssertGreaterThan(warmReference.kelvin, neutralReference.kelvin)
        XCTAssertLessThan(warmReference.tint, neutralReference.tint)
        XCTAssertNotEqual(warmReference.luma, neutralReference.luma)
    }

    func testVisionPathFallsBackDeterministicallyWhenNoFaceIsDetected() throws {
        let image = try makeImage(red: 96, green: 128, blue: 160)
        let normalizer = COFaceExposureNormalizer()

        let first = try XCTUnwrap(normalizer.analyzeFace(in: image))
        let second = try XCTUnwrap(normalizer.analyzeFace(in: image))

        XCTAssertEqual(first, second)
        XCTAssertLessThan(first.kelvin, 5_500)
    }

    func testExposureDeltaUsesPhotographicStops() {
        let normalizer = COFaceExposureNormalizer(detectsFaces: false)
        let reference = COFaceExposureNormalizer.FaceReference(luma: 0.5, kelvin: 5_500, tint: 0)
        let target = COFaceExposureNormalizer.FaceReference(luma: 0.25, kelvin: 5_500, tint: 0)

        XCTAssertEqual(normalizer.calculateDeltas(reference: reference, target: target).exposure, 1, accuracy: 0.000_001)
    }

    func testURLAnalysisUsesDecodedImageAndIsDeterministic() throws {
        let image = try makeImage(red: 80, green: 160, blue: 200)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("png")
        defer { try? FileManager.default.removeItem(at: url) }
        try writePNG(image, to: url)

        let normalizer = COFaceExposureNormalizer(detectsFaces: false)
        let first = try normalizer.analyzeImage(at: url)
        let second = try normalizer.analyzeImage(at: url)

        XCTAssertEqual(first, second)
        XCTAssertLessThan(first.kelvin, 5_500)
        XCTAssertGreaterThan(first.tint, 0)
    }

    func testURLAnalysisRejectsUndecodableFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("jpg")
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertThrowsError(
            try COFaceExposureNormalizer(detectsFaces: false).analyzeImage(at: url)
        ) { error in
            XCTAssertEqual(
                error as? COFaceExposureNormalizer.AnalysisError,
                .imageCannotBeDecoded(url)
            )
        }
    }

    private func makeImage(
        width: Int = 16,
        height: Int = 16,
        red: UInt8,
        green: UInt8,
        blue: UInt8
    ) throws -> CGImage {
        let pixel = [red, green, blue, UInt8.max]
        let pixels = [UInt8](repeating: 0, count: width * height * 4).enumerated().map {
            pixel[$0.offset % 4]
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        return try XCTUnwrap(CGImage(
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
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
