import CoreImage
import XCTest
@testable import ImageCore

final class HistogramTests: XCTestCase {
    // Measured on 16.7 ImageCore's CreatePreviewHistogram with RGB8 input,
    // a width of 256 bins and a height of 256.
    func testNativeLumaAndSharedPeakForPrimaries() {
        for (r, g, b, count, y, height, peak) in [
            (255, 0, 0, 1, 76, 3, 4), (0, 255, 0, 4, 149, 19, 28), (0, 0, 255, 6, 29, 33, 49)
        ] {
            let rgba = Array(repeating: [UInt8(r), UInt8(g), UInt8(b), UInt8(255)], count: count).flatMap { $0 }
            let bins = HistogramKernels.previewBins(rgba: rgba)
            var expected = [UInt32](repeating: 0, count: 1024)
            expected[y] = UInt32(height)
            for i in [256 + r, 512 + g, 768 + b] { expected[i] = UInt32(peak) }
            XCTAssertEqual(bins, expected)
        }
    }

    func testNativeRescalingAndSmoothingAcrossAllBins() {
        var seed: UInt32 = 1
        func sample() -> UInt8 {
            seed = seed &* 1664525 &+ 1013904223
            return UInt8(seed >> 24)
        }
        var rgba = [UInt8]()
        for _ in 0..<8192 { rgba += [sample(), sample(), sample(), 255] }
        let bins = HistogramKernels.previewBins(rgba: rgba)
        XCTAssertEqual(bins.max(), 19142)
        // Per-plane checksums of the four original UInt32 arrays.
        let checksums = stride(from: 0, to: 1024, by: 256).map { start in
            bins[start..<(start + 256)].reduce(UInt64(0xcbf29ce484222325)) {
                ($0 ^ UInt64($1)) &* 0x100000001b3
            }
        }
        XCTAssertEqual(checksums, [0xc4a170d074d896b7, 0xc9011063724913a5, 0x6e19f7ca1232db37, 0xc616cd5c7bdfada3])
    }

    func testNativeBoundariesCapSpikesWithoutBleedingBeyondRange() {
        var rgba = [UInt8]()
        for _ in 0..<2 { rgba += [0, 1, 1, 255] }
        for _ in 0..<100 { rgba += [1, 1, 250, 255] }
        for _ in 0..<6 { rgba += [2, 35, 255, 255] }
        let bins = HistogramKernels.previewBins(rgba: rgba)
        XCTAssertEqual(Array(bins[256...259]), [1029, 1915, 1328, 0])
        XCTAssertEqual(Array(bins[768...770]), [0, 345, 174])
        XCTAssertEqual(Array(bins[1021...1023]), [0, 306, 912])
        XCTAssertEqual(Array(bins[49...51]), [306, 609, 0])
    }

    func testHistogramIgnoresTransparentPixelsAndClampsExtendedValues() {
        let pixels: [Float] = [2, -0.4, 0, 0, 0, 0, 1.4, 1]
        let image = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: 32,
                            size: CGSize(width: 2, height: 1), format: .RGBAf,
                            colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let histogram = HistogramKernels.generatePOHistogram(fromImage: image)
        XCTAssertEqual(histogram.red[0], 1)
        XCTAssertEqual(histogram.red[255], 0)
        XCTAssertEqual(histogram.blue[255], 1)
        XCTAssertEqual(histogram.luminance[29], 0.75)
    }

    func testHistogramUsesTranslatedGraphAndSharedScale() {
        let image = CIImage(color: CIColor(red: 0, green: 1, blue: 0))
            .cropped(to: CGRect(x: 18, y: -7, width: 2, height: 2))
        let histogram = HistogramKernels.generatePOHistogram(fromImage: image)
        XCTAssertEqual(histogram.green[255], 1)
        XCTAssertEqual(histogram.red[0], 1)
        XCTAssertEqual(histogram.blue[0], 1)
        XCTAssertEqual(histogram.luminance[149], 19.0 / 28, accuracy: 0.0001)
    }

    func testEmptyAndUnboundedGraphsClearTheDisplay() {
        for graph in [CIImage.empty(), CIImage(color: .red), CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))] {
            let histogram = HistogramKernels.generatePOHistogram(fromImage: graph)
            XCTAssertEqual(histogram.binCount, 256)
            XCTAssertEqual(histogram.red.max(), 0)
            XCTAssertEqual(histogram.luminance.max(), 0)
        }
    }
}
