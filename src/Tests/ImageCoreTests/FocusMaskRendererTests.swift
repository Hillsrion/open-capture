import CoreImage
import XCTest
@testable import ImageCore

final class FocusMaskRendererTests: XCTestCase {
    private let context = CIContext(options: [.useSoftwareRenderer: true])

    func testFocusMaskHighlightsRealHighFrequencyBoundary() throws {
        let input = image(values: [
            0, 0, 1, 1,
            0, 0, 1, 1,
            0, 0, 1, 1,
            0, 0, 1, 1
        ], width: 4, height: 4)
        let overlay = try XCTUnwrap(COFocusMaskRenderer.overlay(
            for: input,
            threshold: 0.2,
            opacity: 0.75,
            color: CIColor(red: 0, green: 1, blue: 0)
        ))
        let pixels = render(overlay, width: 4, height: 4)

        XCTAssertGreaterThan(alpha(pixels, x: 1, y: 2, width: 4), 0.5)
        XCTAssertGreaterThan(green(pixels, x: 1, y: 2, width: 4), 0.5)
    }

    func testFocusMaskLeavesFlatInteriorTransparent() throws {
        let input = CIImage(color: CIColor(red: 0.4, green: 0.4, blue: 0.4))
            .cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        let overlay = try XCTUnwrap(COFocusMaskRenderer.overlay(
            for: input,
            threshold: 0.2,
            opacity: 1,
            color: CIColor(red: 1, green: 0, blue: 0)
        ))
        let pixels = render(overlay, width: 8, height: 8)

        XCTAssertEqual(alpha(pixels, x: 4, y: 4, width: 8), 0, accuracy: 0.01)
    }

    private func image(values: [Float], width: Int, height: Int) -> CIImage {
        var rgba: [Float] = []
        for value in values { rgba.append(contentsOf: [value, value, value, 1]) }
        return CIImage(
            bitmapData: Data(bytes: rgba, count: rgba.count * MemoryLayout<Float>.size),
            bytesPerRow: width * 4 * MemoryLayout<Float>.size,
            size: CGSize(width: width, height: height),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
    }

    private func render(_ image: CIImage, width: Int, height: Int) -> [Float] {
        var pixels = [Float](repeating: 0, count: width * height * 4)
        context.render(
            image,
            toBitmap: &pixels,
            rowBytes: width * 4 * MemoryLayout<Float>.size,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return pixels
    }

    private func alpha(_ pixels: [Float], x: Int, y: Int, width: Int) -> Float {
        pixels[(y * width + x) * 4 + 3]
    }

    private func green(_ pixels: [Float], x: Int, y: Int, width: Int) -> Float {
        pixels[(y * width + x) * 4 + 1]
    }
}
