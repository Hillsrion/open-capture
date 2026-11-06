import XCTest
@testable import ImageCore

final class NativeSimpleCloneTests: XCTestCase {
    // Expected working-buffer values derived from the arm64 instructions;
    // these are not end-to-end output bitmaps from the original app.
    func testSignedHalfPixelShiftAndDestinationCoverage() throws {
        let width = 12, height = 11
        let base = (0..<(width * height * 3)).map(Float.init)
        var mask = [UInt8](repeating: 0, count: width * height)
        let destination = 2 + 7 * width, source = 7 + 2 * width
        mask[destination] = 255
        var expected = base
        expected.replaceSubrange(destination * 3..<destination * 3 + 3, with: base[source * 3..<source * 3 + 3])
        XCTAssertEqual(
            apply(base, mask, width, height, source: .init(x: 6.75, y: 1.75), destination: .init(x: 2.25, y: 6.25)),
            expected
        )
    }

    func testSubtractBeforeRoundingAndNarrowAfterScaling() throws {
        let base = (0..<24).map(Float.init)
        let mask: [UInt8] = [0, 255, 0, 0, 0, 0, 0, 0]
        let shiftFour = try XCTUnwrap(
            apply(base, mask, 8, 1, source: .init(x: 6.25, y: 0), destination: .init(x: 2.75, y: 0))
        )
        XCTAssertEqual(Array(shiftFour[3..<6]), Array(base[15..<18]))

        // The Double product is below 4.5, but narrows to exactly 4.5.
        let shiftFive = try XCTUnwrap(
            apply(base, mask, 8, 1, source: .init(x: 4.5, y: 0), scale: 1 - 1.0 / 33_554_432)
        )
        XCTAssertEqual(Array(shiftFive[3..<6]), Array(base[18..<21]))
    }

    func testSamplingReflectsEachAxisOnceAndSaturatesExtremeCoordinates() throws {
        let width = 9, height = 5
        let base = (0..<(width * height * 3)).map(Float.init)
        var mask = [UInt8](repeating: 0, count: width * height)
        let last = width * height - 1
        mask[0] = 255
        mask[last] = 255
        let towardStart = try XCTUnwrap(apply(base, mask, width, height, source: .init(x: -2, y: -1)))
        let towardEnd = try XCTUnwrap(apply(base, mask, width, height, source: .init(x: 2, y: 1)))
        XCTAssertEqual(towardStart[0], base[(2 + width) * 3])
        XCTAssertEqual(towardEnd[last * 3], base[(6 + 3 * width) * 3])

        let farOutside = try XCTUnwrap(apply(base, mask, width, height, source: .init(x: -123, y: 124)))
        XCTAssertEqual(farOutside[0], base[8 * 3])
        XCTAssertEqual(farOutside[last * 3], base[8 * 3])
    }

    func testCoverageOpacityAndIndependentRowStrides() throws {
        let nan = Float(bitPattern: 0x7fc01234)
        let base: [Float] = [
            nan, -0.0, 17, 0, 0, 0, 0, 0, 0, 0, 0, 0, 71,
            1, -2, 3, 1, -2, 3, 1, -2, 3, 1, -2, 3, 72
        ]
        let mask: [UInt8] = [0, 1, 128, 255, 255, 0, 0, 0, 0, 255]
        let result = try XCTUnwrap(NativeSimpleClone.apply(
            base: base, coverage: mask, width: 4, height: 2, rgbRowStride: 13, maskRowStride: 5,
            source: .init(x: 0, y: 1), destination: .init(x: 0, y: 0), scale: 1, opacity: 0.5
        ))
        XCTAssertEqual(result[0..<3].map(\.bitPattern), base[0..<3].map(\.bitPattern))
        XCTAssertEqual(result[3].bitPattern, 0x3b008081)
        XCTAssertEqual(result[6].bitPattern, 0x3e808081)
        XCTAssertEqual(Array(result[9..<12]), [0.5, -1, 1.5])
        XCTAssertEqual(Array(result[12...]), Array(base[12...]))
    }

    func testOverlapReadsImmutableSourceAndUsesUnfusedFloatMath() throws {
        let base: [Float] = [5, 6, 7, 10, 11, 12, 15, 16, 17, 20, 21, 22]
        XCTAssertEqual(
            apply(base, [0, 255, 255, 255], 4, 1, source: .init(x: -1, y: 0)),
            [5, 6, 7, 5, 6, 7, 10, 11, 12, 15, 16, 17]
        )
        let reference = try XCTUnwrap(apply(
            [0.6826171875, 0, 0, 0.0185546875, 0, 0], [233, 0], 2, 1,
            source: .init(x: 1, y: 0), opacity: 0.9599609375
        ))
        XCTAssertEqual(reference[0].bitPattern, 0x3dcd16a8)
    }

    func testRejectsUnsupportedGeometryAndTruncatedBuffers() {
        let zero = NativeCoverArrow.Point(x: 0, y: 0)
        XCTAssertNil(apply([0, 0, 0], [255], 0, 1, source: zero))
        XCTAssertNil(apply([0, 0, 0], [255], 2, 1, source: zero))
        XCTAssertNil(apply([0, 0, 0], [], 1, 1, source: zero))
        XCTAssertNil(apply([0, 0, 0], [255], 1, 1, source: .init(x: .nan, y: 0)))
        XCTAssertNil(apply([0, 0, 0], [255], 1, 1, source: .init(x: Float(Int32.max), y: 0)))
        XCTAssertNil(apply([0, 0, 0], [255], 1, 1, source: zero, scale: .infinity))
        XCTAssertNil(apply([0, 0, 0], [255], 1, 1, source: zero, opacity: 1.25))
        XCTAssertNil(NativeSimpleClone.apply(
            base: [], coverage: [], width: 1, height: 2, rgbRowStride: Int.max, maskRowStride: 1,
            source: zero, destination: zero, scale: 1, opacity: 1
        ))
    }

    private func apply(
        _ base: [Float], _ mask: [UInt8], _ width: Int, _ height: Int,
        source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point = .init(x: 0, y: 0),
        scale: Double = 1, opacity: Float = 1
    ) -> [Float]? {
        NativeSimpleClone.apply(
            base: base, coverage: mask, width: width, height: height, rgbRowStride: width * 3, maskRowStride: width,
            source: source, destination: destination, scale: scale, opacity: opacity
        )
    }
}
