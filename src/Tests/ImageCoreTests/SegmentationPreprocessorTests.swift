import CoreGraphics
import CoreML
import XCTest
@testable import ImageCore

final class SegmentationPreprocessorTests: XCTestCase {
    func testPreprocessorUsesRealRGBPixelsAndPreservesAspectRatio() throws {
        let image = try makeImage(
            rgba: [
                255, 0, 0, 255,
                0, 255, 0, 255
            ],
            width: 2,
            height: 1
        )

        let prepared = try SegmentationImagePreprocessor.prepare(
            cgImage: image,
            targetSize: 4,
            normalization: .zeroToOne
        )

        XCTAssertEqual(prepared.contentRect, CGRect(x: 0, y: 1, width: 4, height: 2))
        let planeSize = 16
        let values = prepared.input.dataPointer.assumingMemoryBound(to: Float.self)
        XCTAssertGreaterThan(values[1 * 4], 0.9)
        XCTAssertLessThan(values[planeSize + 1 * 4], 0.1)
        XCTAssertLessThan(values[1 * 4 + 3], 0.1)
        XCTAssertGreaterThan(values[planeSize + 1 * 4 + 3], 0.9)
        XCTAssertEqual(values[0], 0, accuracy: 0.001)
    }

    func testMaskResultRemovesLetterboxingAndCarriesRectangularDimensions() throws {
        let image = try makeImage(
            rgba: [
                255, 255, 255, 255,
                255, 255, 255, 255
            ],
            width: 2,
            height: 1
        )
        let prepared = try SegmentationImagePreprocessor.prepare(
            cgImage: image,
            targetSize: 4,
            normalization: .zeroToOne
        )
        let modelMask: [Float] = [
            0, 0, 0, 0,
            1, 1, 1, 1,
            1, 1, 1, 1,
            0, 0, 0, 0
        ]

        let result = try XCTUnwrap(prepared.maskResult(from: modelMask, squareSize: 4))

        XCTAssertEqual(result.width, 4)
        XCTAssertEqual(result.height, 2)
        XCTAssertEqual(result.samples.count, 8)
        XCTAssertTrue(result.samples.allSatisfy { $0 > 0.9 })
    }

    func testBackgroundMaskExactlyInvertsSubjectMask() {
        let subject = ICMaskResult(samples: [0, 0.25, 1], width: 3, height: 1)
        XCTAssertEqual(subject.inverted().samples, [1, 0.75, 0])
    }

    func testSaliencyNormalizationUsesPixelRangeInsteadOfFixedSquare() {
        let actual = SubjectMaskingEngine.normalizeSaliency([0.2, 0.6, 1])
        let expected: [Float] = [0, 0.5, 1]
        XCTAssertEqual(actual.count, expected.count)
        for (left, right) in zip(actual, expected) {
            XCTAssertEqual(left, right, accuracy: 0.001)
        }
    }

    func testRecoveredSubjectModelAcceptsRealContractShape() throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        let model = try SubjectMaskingFP16(configuration: configuration)
        let image = try MLMultiArray(shape: [1, 3, 320, 320], dataType: .float32)

        let output = try model.prediction(input: SubjectMaskingFP16Input(input: image))

        XCTAssertEqual(output.output1.shape.map(\.intValue), [1, 1, 320, 320])
    }

    private func makeImage(rgba: [UInt8], width: Int, height: Int) throws -> CGImage {
        let data = Data(rgba)
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        return try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
    }
}
