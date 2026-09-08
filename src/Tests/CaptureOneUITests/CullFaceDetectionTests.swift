import CoreGraphics
import XCTest
@testable import CaptureOneUI

final class CullFaceDetectionTests: XCTestCase {
    func testVisionCoordinatesConvertToTopLeftSpace() {
        let rect = COFaceDetectionService.topLeftRect(
            fromVisionRect: CGRect(x: 0.2, y: 0.1, width: 0.4, height: 0.3)
        )

        XCTAssertEqual(rect, CGRect(x: 0.2, y: 0.6, width: 0.4, height: 0.3))
    }

    func testFeaturelessImageDoesNotInventFace() throws {
        let width = 64
        let height = 64
        let pixels = [UInt8](repeating: 128, count: width * height * 4).enumerated().map {
            $0.offset % 4 == 3 ? UInt8.max : $0.element
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))

        XCTAssertNil(COFaceDetectionService.shared.detectFace(in: image))
    }
}
