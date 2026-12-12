import CoreImage
import XCTest
@testable import ImageCore

final class ExposureWarningTests: XCTestCase {
    private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

    func testNativeThresholdsUsePeakAndInclusive16BitBoundaries() {
        let pixels: [UInt16] = [
            63999, 0, 0, 65535, 0, 64000, 0, 65535, 0, 0, 64250, 65535,
            127, 0, 0, 65535, 0, 128, 0, 65535, 0, 0, 0, 0
        ]
        let source = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: 48,
                             size: CGSize(width: 6, height: 1), format: .RGBA16, colorSpace: rgb)
        let result = COExposureWarningRenderer(shadowLevel: 0).applying(to: source)
        for space in [rgb, CGColorSpaceCreateDeviceRGB(), CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!] {
            let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAh])
            var output = pixels
            context.render(result, toBitmap: &output, rowBytes: 48, bounds: source.extent, format: .RGBA16, colorSpace: rgb)
            XCTAssertEqual(output, [
                63999, 0, 0, 65535, 65535, 0, 0, 65535, 65535, 0, 0, 65535,
                0, 0, 65535, 65535, 0, 128, 0, 65535, 0, 0, 0, 0
            ])
        }
    }

    func testEvery16BitPeakMapsToTheOriginalIntervalsThroughLinearWorkingSpace() {
        let context = CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .workingFormat: CIFormat.RGBAh
        ])
        var pixels = [UInt16](repeating: 0, count: 65536 * 4)
        for i in 0..<65536 {
            pixels[i * 4] = UInt16(i)
            pixels[i * 4 + 3] = 65535
        }
        let source = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: 2048,
                             size: CGSize(width: 256, height: 256), format: .RGBA16, colorSpace: rgb)
        // Counts and first/last positions measured from ImageCore CImgOpThreshold::Run.
        let cases: [(UInt8, UInt8?, Int, Int)] = [
            (250, nil, 0, 64000), (250, 0, 128, 64000), (155, 100, 25728, 39680), (255, 12, 3200, 65280)
        ]
        for (high, low, count, first) in cases {
            let result = COExposureWarningRenderer(highlightLevel: high, shadowLevel: low,
                                                   highlightColor: .green).applying(to: source)
            var output = pixels
            context.render(result, toBitmap: &output, rowBytes: 2048, bounds: source.extent,
                           format: .RGBA16, colorSpace: rgb)
            let mismatch = (0..<65536).first { code in
                let green = output[code * 4 + 1] > 32767
                let blue = output[code * 4 + 2] > 32767
                return green != (code >= first) || blue != (code < count)
            }
            XCTAssertNil(mismatch, "Incorrect exposure warning for level \(high)")
        }
    }

    func testShadowsAreOptInAndSingleChannelHighlightUsesSelectedColor() {
        let bounds = CGRect(x: -10, y: 30, width: 2, height: 1)
        let source = CIImage(color: .blue).cropped(to: CGRect(x: -10, y: 30, width: 1, height: 1))
            .composited(over: CIImage(color: .black).cropped(to: bounds))
        let highlighted = COExposureWarningRenderer(highlightColor: .green).applying(to: source)
        XCTAssertEqual(highlighted.extent, bounds)
        var output = [UInt8](repeating: 0, count: 8)
        CIContext().render(highlighted, toBitmap: &output, rowBytes: 8, bounds: bounds, format: .RGBA8, colorSpace: rgb)
        XCTAssertEqual(output, [0, 255, 0, 255, 0, 0, 0, 255])
    }
}
