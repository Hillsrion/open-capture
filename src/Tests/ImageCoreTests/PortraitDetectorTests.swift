import CoreGraphics
import CoreML
import XCTest
@testable import ImageCore

final class PortraitDetectorTests: XCTestCase {
    typealias Detector = PortraitDetector

    func testInputIsPlanarSRGBAndPadsOnlyTheRightAndBottom() throws {
        let bytes: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255]
        let image = try XCTUnwrap(CGImage(
            width: 2, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData)),
            decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let raster = try Detector.Raster(image)
        let (input, width, height) = try Detector.input(raster, edge: 4)
        XCTAssertEqual(width, 2)
        XCTAssertEqual(height, 1)
        XCTAssertEqual(input[0].floatValue, (1 - 0.485) / 0.229, accuracy: 1e-6)
        XCTAssertEqual(input[1].floatValue, -0.485 / 0.229, accuracy: 1e-6)
        XCTAssertEqual(input[17].floatValue, (1 - 0.456) / 0.224, accuracy: 1e-6)
        XCTAssertEqual(input[18].floatValue, -0.456 / 0.224, accuracy: 1e-6)
        XCTAssertEqual(input[21].floatValue, input[18].floatValue)
        XCTAssertEqual(input[32].floatValue, -0.406 / 0.225, accuracy: 1e-6)
    }

    func testPriorsAtScaleTransitionsAndPartialLastCell() {
        for (index, stride) in [(0, 8), (12_800, 16), (16_000, 32)] {
            let prior = Detector.Prior(index, edge: 640)
            XCTAssertEqual(prior.center, SIMD2<Float>(repeating: Float(stride) / 1280))
            XCTAssertEqual(prior.size, Float(stride * stride) / 2560)
            XCTAssertEqual(Detector.Prior(index + 1, edge: 640).size, prior.size * 2)
        }
        let last = Detector.Prior(48_009, edge: 1080)
        XCTAssertEqual(last.center, SIMD2<Float>(repeating: 1072 / 1080))
        XCTAssertEqual(last.size, 512 / 1080)
    }

    func testSuppressionUsesInclusivePixelArea() {
        let box = Detector.Box(start: .zero, end: [2, 2])
        XCTAssertTrue(box.suppresses(.init(start: [1, 0], end: [3, 2])))
        XCTAssertFalse(box.suppresses(.init(start: [2, 0], end: [4, 2])))
        XCTAssertTrue(box.suppresses(.init(start: [1, 0], end: [2, 1])))
    }

    func testHeadAndScaleUseTheLandmarksBeforeNormalization() {
        let face = Detector.decode(box: .init(start: [20, 10], end: [80, 90]),
                                   points: [[30, 30], [70, 30], [55, 55], [40, 65], [60, 65]],
                                   score: 0.95, dimensions: [100, 200])
        XCTAssertEqual(face.head.x, 0.4, accuracy: 1e-6)
        XCTAssertEqual(face.head.y, 0.15, accuracy: 1e-6)
        XCTAssertEqual(face.sizeRatio, (40 / 0.46) / 200, accuracy: 1e-6)
        XCTAssertEqual(face.confidence, 0.95)
        XCTAssertEqual(Detector.head(eyes: [5, 6], mouth: [5, 6], nose: [6, 8]), [5, 6])
    }
}
