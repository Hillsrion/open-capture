import XCTest
@testable import ImageCore

final class NativeMaskRefineResamplingTests: XCTestCase {
    private typealias Kernel = NativeMaskRefineResampling

    // These fixtures exercise the disassembled reference arithmetic graph.
    // They are not dynamic native-oracle measurements or dispatcher validation.
    private func resize(
        _ source: [Float], width: Int, height: Int, to destinationWidth: Int, _ destinationHeight: Int,
        stride: Int? = nil, offset: Int = 0
    ) throws -> [Float] {
        try Kernel.resizeFloat(
            source, sourceWidth: width, sourceHeight: height,
            sourceStride: stride ?? width, sourceOffset: offset,
            destinationWidth: destinationWidth, destinationHeight: destinationHeight
        )
    }

    private func resizeRGB(
        _ source: [UInt16], width: Int, height: Int, to destinationWidth: Int, _ destinationHeight: Int,
        stride: Int? = nil, offset: Int = 0
    ) throws -> [UInt16] {
        try Kernel.resizeRGB16(
            source, sourceWidth: width, sourceHeight: height,
            sourceStride: stride ?? (3 * width), sourceOffset: offset,
            destinationWidth: destinationWidth, destinationHeight: destinationHeight
        )
    }

    private func assertFailure<T>(
        _ expected: Kernel.Failure, file: StaticString = #filePath, line: UInt = #line,
        _ operation: () throws -> T
    ) {
        XCTAssertThrowsError(try operation(), file: file, line: line) { error in
            XCTAssertEqual(error as? Kernel.Failure, expected, file: file, line: line)
        }
    }

    func testIdentityCopiesOffsetAndStrideWithoutReadingHalo() throws {
        let source = [Float(bitPattern: 0x7fc12345), -Float.zero, Float.infinity, 99, 99, 7, -8]
        let output = try resize(source, width: 2, height: 2, to: 2, 2, stride: 5)
        XCTAssertEqual(output.map(\.bitPattern), [0x7fc12345, 0x80000000, Float(7).bitPattern, Float(-8).bitPattern])
        let offsetCopy = try resize([99, 1, 2, 99, 3, 4], width: 2, height: 2, to: 2, 2, stride: 3, offset: 1)
        XCTAssertEqual(offsetCopy, [1, 2, 3, 4])
    }

    func testRGBIdentityUsesElementStrideAndOffset() throws {
        let source: [UInt16] = [99, 1, 2, 3, 4, 5, 6, 99, 7, 8, 9, 10, 11, 12]
        XCTAssertEqual(try resizeRGB(source, width: 2, height: 2, to: 2, 2, stride: 7, offset: 1),
                       Array(1...12).map(UInt16.init))
    }

    func testExactHalfSizeFloatUsesRowPairsBeforeQuarterMultiply() throws {
        // REF 0x691ca4: ((A+B)+(C+D))*0.25, not a left-fold sum,
        // column-pair sum, or separately half-weighted bilinear calculation.
        XCTAssertEqual(try resize([1e20, 1, -1e20, 1], width: 2, height: 2, to: 1, 1), [0])
        let tiny = Float.leastNonzeroMagnitude
        let result = try resize([tiny, tiny, tiny, tiny], width: 2, height: 2, to: 1, 1)
        XCTAssertEqual(result[0].bitPattern, 1)
        let overflowing = try resize([1e38, 1e38, 1e38, 1e38], width: 2, height: 2, to: 1, 1)
        XCTAssertEqual(overflowing[0], .infinity)
    }

    func testHalfSizeFloatUsesPhysicalStrideAndOffset() throws {
        let source: [Float] = [99, 99, 1, 2, 5, 6, 99, 99, 3, 4, 7, 8]
        XCTAssertEqual(try resize(source, width: 4, height: 2, to: 2, 1, stride: 6, offset: 2), [2.5, 6.5])
    }

    func testExactHalfSizeRGBUsesWideIntegerSumAndHalfUp() throws {
        let source: [UInt16] = [0, 65535, 0, 1, 65535, 1, 0, 65535, 1, 1, 65535, 1]
        // Channel sums 2, 262140, 3 -> add 2 then shift by 2.
        XCTAssertEqual(try resizeRGB(source, width: 2, height: 2, to: 1, 1), [1, 65535, 1])
        let padded = [UInt16(99)] + Array(source[0..<6]) + [99, 99] + Array(source[6..<12])
        XCTAssertEqual(try resizeRGB(padded, width: 2, height: 2, to: 1, 1, stride: 8, offset: 1),
                       [1, 65535, 1])
    }

    func testOddSourceDimensionDisablesHalfShortcutOnBothAxes() throws {
        let horizontal = (0..<4).flatMap { _ in (0..<5).map { Float(10 * $0) } }
        XCTAssertEqual(try resize(horizontal, width: 5, height: 4, to: 2, 2), [7.5, 32.5, 7.5, 32.5])
        let vertical = (0..<5).flatMap { y in [Float](repeating: Float(10 * y), count: 4) }
        XCTAssertEqual(try resize(vertical, width: 4, height: 5, to: 2, 2), [7.5, 7.5, 32.5, 32.5])
        let rgb = horizontal.flatMap { value in [UInt16](repeating: UInt16(value), count: 3) }
        XCTAssertEqual(try resizeRGB(rgb, width: 5, height: 4, to: 2, 2),
                       [8, 8, 8, 33, 33, 33, 8, 8, 8, 33, 33, 33])
    }

    func testFactorsFourAndEightSampleOneCentralQuadNotAnAreaAverage() throws {
        for scale in [4, 8] {
            var plane = [Float](repeating: 1000, count: scale * scale)
            let lower = scale / 2 - 1
            plane[lower * scale + lower] = 4
            plane[lower * scale + lower + 1] = 8
            plane[(lower + 1) * scale + lower] = 12
            plane[(lower + 1) * scale + lower + 1] = 16
            XCTAssertEqual(try resize(plane, width: scale, height: scale, to: 1, 1), [10])
            let rgb = plane.flatMap { value in [UInt16(value), UInt16(value + 100), UInt16(value + 1000)] }
            XCTAssertEqual(try resizeRGB(rgb, width: scale, height: scale, to: 1, 1), [10, 110, 1010])
        }
    }

    func testGeneralFloatHorizontalFirstWithoutFMA() throws {
        // Separately rounded graph -> 0x46616de8. Vertical-first -> ...dea;
        // fusing the final top product/add -> ...de9 (computed independently).
        let bits: [UInt32] = [
            0x47062203, 0x47880e2a, 0x46d2c2fa,
            0xc7808072, 0xc7af6660, 0x47bb76d7,
            0xc688ef58, 0x4561d0e7, 0xc7987ce2
        ]
        let source = bits.map { Float(bitPattern: $0) }
        let output = try resize(source, width: 3, height: 3, to: 2, 2)
        XCTAssertEqual(output[0].bitPattern, 0x46616de8)
    }

    func testDownsampleCoordinatesUseDoubleBeforeFloatFraction() throws {
        // Refine's odd downsampling example: 133 -> 33. At j=1 q=5.54545...;
        // Float-coordinate construction instead yields output ...d17.
        let row = (0..<133).map { Float(($0 + 1) * ($0 + 1) * ($0 + 1) * 17) }
        let source = Array(repeating: row, count: 3).flatMap { $0 }
        let output = try resize(source, width: 133, height: 3, to: 33, 1)
        XCTAssertEqual(output[1].bitPattern, 0x45978d18)
    }

    func testDoubleCoordinateGraphMustNotBeAlgebraicallyRewritten() throws {
        // Native dst/src then reciprocal gives q(2)=3.9999999999999996
        // for 9 -> 5, floor=3, Float fraction=1. A rewritten center formula
        // gives q=4, floor=4 and reads the NaN at column 5 even with zero weight.
        var row = (0..<9).map(Float.init)
        row[5] = .nan
        let source = Array(repeating: row, count: 3).flatMap { $0 }
        let output = try resize(source, width: 9, height: 3, to: 5, 1)
        XCTAssertEqual(output[2], 4)
    }

    func testRGBDoubleCoordinatesAffectFinalIntegerRounding() throws {
        var source = [UInt16](repeating: 0, count: 133 * 125 * 3)
        for (x, y, value) in [(49, 78, 4841), (50, 78, 2062), (49, 79, 53296), (50, 79, 45688)] {
            for channel in 0..<3 {
                source[(y * 133 + x) * 3 + channel] = UInt16(value)
            }
        }
        let output = try resizeRGB(source, width: 133, height: 125, to: 33, 31)
        // Double coordinates -> 8103.5361328125 -> 8104. Building coordinates
        // in Float instead gives 8103.3623046875 and incorrectly rounds to 8103.
        let start = (19 * 33 + 12) * 3
        XCTAssertEqual(Array(output[start..<(start + 3)]), [8104, 8104, 8104])
    }

    func testRGBGeneralRoundTiesAwayOnlyAtTheEnd() throws {
        let tiePlane: [UInt16] = [0, 2, 8, 0, 2, 8, 0, 2, 8]
        let tied = tiePlane.flatMap { [$0, $0 + 100, UInt16(65535)] }
        XCTAssertEqual(Array(try resizeRGB(tied, width: 3, height: 3, to: 2, 2).prefix(3)), [1, 101, 65535])
        let plane: [UInt16] = [0, 2, 8, 0, 0, 8, 0, 0, 8]
        let rgb = plane.flatMap { [$0, $0 + 100, UInt16(65535)] }
        // Top horizontal result 0.5, bottom 0 -> final 0.375 -> 0.
        // Rounding horizontally first would incorrectly produce 1.
        XCTAssertEqual(Array(try resizeRGB(rgb, width: 3, height: 3, to: 2, 2).prefix(3)), [0, 100, 65535])
    }

    func testUpscaleReadsSuppliedHaloWithoutClamping() throws {
        let source = (-1...2).flatMap { y in (-1...2).map { x in Float(x + 10 * y) } }
        let output = try resize(source, width: 2, height: 2, to: 4, 4, stride: 4, offset: 5)
        XCTAssertEqual(output, [
            -2.75, -2.25, -1.75, -1.25,
            2.25, 2.75, 3.25, 3.75,
            7.25, 7.75, 8.25, 8.75,
            12.25, 12.75, 13.25, 13.75
        ])
        XCTAssertEqual(source[5], 0)
    }

    func testRGBUpscaleReadsHaloInElementUnits() throws {
        var source: [UInt16] = []
        for y in -1...2 {
            for x in -1...2 {
                let red = 100 + 4 * x + 40 * y
                let green = 1000 + 8 * x + 80 * y
                source.append(UInt16(red))
                source.append(UInt16(green))
                source.append(60000)
            }
        }
        let output = try resizeRGB(source, width: 2, height: 2, to: 4, 4, stride: 12, offset: 15)
        XCTAssertEqual(Array(output.prefix(3)), [89, 978, 60000])
        XCTAssertEqual(Array(output.suffix(3)), [155, 1110, 60000])
    }

    func testNonDivisibleUpscaleUsesActualRatiosNotNominalScale() throws {
        // Refine example: coefficients 11x9 -> 45x37, then crop starting
        // at (4,4). qx(4)=0.6, not the nominal scale-4 coordinate 0.625.
        let source = (-1...9).flatMap { _ in (-1...11).map { Float(4 * $0) } }
        let output = try resize(source, width: 11, height: 9, to: 45, 37, stride: 13, offset: 14)
        XCTAssertEqual(output[4 * 45 + 4].bitPattern, Float(2.4).bitPattern)
        XCTAssertNotEqual(output[4 * 45 + 4], 2.5)
    }

    func testUpscaleRejectsMissingHaloRatherThanClamping() {
        assertFailure(.sourceOutOfBounds) {
            try resize([0, 1, 2, 3], width: 2, height: 2, to: 4, 4)
        }
        // Nominal ROI at indices 5,6,9,10 is valid; last halo tap 15 is absent.
        assertFailure(.sourceOutOfBounds) {
            try resize([Float](repeating: 0, count: 15), width: 2, height: 2, to: 4, 4, stride: 4, offset: 5)
        }
        assertFailure(.sourceOutOfBounds) {
            try resizeRGB([UInt16](repeating: 0, count: 47), width: 2, height: 2, to: 4, 4, stride: 12, offset: 15)
        }
    }

    func testZeroWeightNeighborsStillRequireAllocation() throws {
        // Height remains one, but this is not the whole-image identity branch:
        // the general kernel still reads the next row with vertical weight zero.
        assertFailure(.sourceOutOfBounds) {
            try resize([0, 4, 8], width: 3, height: 1, to: 2, 1)
        }
        XCTAssertEqual(try resize([0, 4, 8, 20, 24, 28], width: 3, height: 1, to: 2, 1), [1, 7])
        assertFailure(.sourceOutOfBounds) {
            try resizeRGB([UInt16](repeating: 4, count: 9), width: 3, height: 1, to: 2, 1)
        }
    }

    func testInvalidGeometryAndOverflowThrowWithoutTrapping() {
        assertFailure(.invalidGeometry) { try resize([0], width: 0, height: 1, to: 1, 1) }
        assertFailure(.invalidGeometry) { try resize([0], width: 1, height: -1, to: 1, 1) }
        assertFailure(.invalidGeometry) { try resize([0], width: 1, height: 1, to: 0, 1) }
        assertFailure(.invalidGeometry) { try resize([0], width: 1, height: 1, to: 1, 1, offset: -1) }
        assertFailure(.invalidGeometry) { try resize([0], width: 2, height: 1, to: 1, 1, stride: 1) }
        assertFailure(.invalidGeometry) {
            try resizeRGB([0], width: Int.max, height: 1, to: 1, 1, stride: Int.max)
        }
        assertFailure(.invalidGeometry) { try resize([0], width: 1, height: 1, to: Int.max, 2) }
        assertFailure(.invalidGeometry) {
            try resize([0], width: 1, height: 3, to: 1, 1, stride: Int.max)
        }
        assertFailure(.sourceOutOfBounds) { try resize([], width: 1, height: 1, to: 1, 1) }
        assertFailure(.sourceOutOfBounds) { try resize([0], width: 1, height: 1, to: 1, 1, offset: 1) }
        assertFailure(.outputTooLarge) {
            try resize([0], width: 1, height: 1, to: Kernel.maximumOutputElements + 1, 1)
        }
    }
}
