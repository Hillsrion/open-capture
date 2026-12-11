import CoreImage
import XCTest
@testable import ImageCore

final class CaptureOneCameraProfileTests: XCTestCase {
    func testICCReceivesTheEncodedCameraChannels() throws {
        let rgba: [Float] = [0.01, 0.01947, 0.25, 1]
        let input = CIImage(bitmapData: rgba.withUnsafeBufferPointer { Data(buffer: $0) },
                            bytesPerRow: 16, size: CGSize(width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let output = try XCTUnwrap(CaptureOneCameraProfile.convert(cameraRGB: input, profile: sRGB))
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])
        var pixel = [Float](repeating: 0, count: rgba.count)
        pixel.withUnsafeMutableBytes {
            context.render(output, toBitmap: $0.baseAddress!, rowBytes: 16,
                           bounds: output.extent, format: .RGBAf, colorSpace: sRGB)
        }
        XCTAssertEqual(pixel[0], 0.038521, accuracy: 3e-5)
        XCTAssertEqual(pixel[1], 0.075, accuracy: 3e-5)
        XCTAssertEqual(pixel[2], 0.4625, accuracy: 3e-5)
        XCTAssertEqual(pixel[3], 1, accuracy: 1e-6)
    }

    func testNativeExposureUsesTheShoulderAboveHalfOutput() throws {
        let rgba: [Float] = [0.1, 0.25, 0.8, 1]
        let input = CIImage(bitmapData: rgba.withUnsafeBufferPointer { Data(buffer: $0) },
                            bytesPerRow: 16, size: CGSize(width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        let output = try XCTUnwrap(CaptureOneCameraProfile.expose(cameraRGB: input, gain: 3))
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        var pixel = [Float](repeating: 0, count: rgba.count)
        pixel.withUnsafeMutableBytes {
            context.render(output, toBitmap: $0.baseAddress!, rowBytes: 16,
                           bounds: output.extent, format: .RGBAf, colorSpace: nil)
        }
        XCTAssertEqual(pixel[0], 0.3, accuracy: 1e-6)
        XCTAssertEqual(pixel[1], 0.6785714, accuracy: 1e-6)
        XCTAssertEqual(pixel[2], 0.970297, accuracy: 1e-6)
        XCTAssertEqual(pixel[3], 1, accuracy: 1e-6)
    }
}
