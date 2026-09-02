import CoreImage
import XCTest
@testable import ImageCore

final class HistogramTests: XCTestCase {
    func testHistogramUsesActualRGBAndRec709Luminance() {
        let histogram = HistogramKernels.histogram(
            fromRGBA: [
                1, 0, 0, 1,
                1, 0, 0, 1
            ],
            binCount: 256
        )

        XCTAssertEqual(histogram.red[255], 1, accuracy: 0.0001)
        XCTAssertEqual(histogram.green[0], 1, accuracy: 0.0001)
        XCTAssertEqual(histogram.blue[0], 1, accuracy: 0.0001)
        XCTAssertEqual(histogram.luminance[54], 1, accuracy: 0.0001)
        XCTAssertEqual(histogram.luminance[128], 0, accuracy: 0.0001)
    }

    func testHistogramIgnoresTransparentPixelsAndClampsExtendedValues() {
        let histogram = HistogramKernels.histogram(
            fromRGBA: [
                2, -0.4, 0, 0,
                0, 0, 1.4, 1
            ],
            binCount: 256
        )

        XCTAssertEqual(histogram.red[0], 1, accuracy: 0.0001)
        XCTAssertEqual(histogram.red[255], 0, accuracy: 0.0001)
        XCTAssertEqual(histogram.blue[255], 1, accuracy: 0.0001)
        XCTAssertEqual(histogram.luminance[18], 1, accuracy: 0.0001)
    }

    func testGenerateHistogramReadsCIImageInsteadOfSyntheticCurves() {
        let image = CIImage(color: CIColor(red: 0, green: 1, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 8, height: 4))

        let histogram = HistogramKernels.generatePOHistogram(fromImage: image)

        XCTAssertEqual(histogram.green[255], 1, accuracy: 0.0001)
        XCTAssertEqual(histogram.red[0], 1, accuracy: 0.0001)
        XCTAssertEqual(histogram.blue[0], 1, accuracy: 0.0001)
        XCTAssertEqual(histogram.luminance[182], 1, accuracy: 0.0001)
    }
}
