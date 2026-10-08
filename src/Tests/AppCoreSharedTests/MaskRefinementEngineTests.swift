import XCTest
@testable import AppCoreShared

final class MaskRefinementEngineTests: XCTestCase {
    func testFeatherCreatesSoftFalloffAndPreservesDimensions() {
        var mask = [Float](repeating: 0, count: 81)
        for y in 3...5 {
            for x in 3...5 {
                mask[y * 9 + x] = 1
            }
        }

        let result = COMaskRefinementEngine.feather(
            mask: mask,
            width: 9,
            height: 9,
            radius: 1
        )

        XCTAssertEqual(result.count, mask.count)
        XCTAssertGreaterThan(result[4 * 9 + 2], 0)
        XCTAssertGreaterThan(result[4 * 9 + 4], result[4 * 9 + 2])
        XCTAssertLessThan(result[4 * 9 + 4], 1)
        XCTAssertTrue(result.allSatisfy { (0...1).contains($0) })
    }

    func testRefineRemovesIsolatedMaskNoise() {
        var mask = [Float](repeating: 0, count: 49)
        mask[3 * 7 + 3] = 1

        let result = COMaskRefinementEngine.refine(
            mask: mask,
            width: 7,
            height: 7,
            amount: 100
        )

        XCTAssertLessThan(result[3 * 7 + 3], mask[3 * 7 + 3])
        XCTAssertGreaterThan(result[3 * 7 + 2], 0)
        XCTAssertTrue(result.allSatisfy { (0...1).contains($0) })
    }

    func testRefineUsesLuminanceGuideToProtectBoundaries() {
        let width = 8
        let height = 5
        var mask = [Float](repeating: 0, count: width * height)
        var guide = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 4..<width {
                mask[y * width + x] = 1
                guide[y * width + x] = 1
            }
        }

        let guided = COMaskRefinementEngine.refine(
            mask: mask,
            width: width,
            height: height,
            amount: 100,
            luminanceGuide: guide
        )
        let unguided = COMaskRefinementEngine.refine(
            mask: mask,
            width: width,
            height: height,
            amount: 100
        )

        XCTAssertLessThan(guided[2 * width + 3], unguided[2 * width + 3])
        XCTAssertGreaterThan(guided[2 * width + 4], unguided[2 * width + 4])
    }

    func testInvalidDimensionsLeaveMaskUntouched() {
        let mask: [Float] = [0, 1, 0]
        XCTAssertEqual(
            COMaskRefinementEngine.feather(mask: mask, width: 2, height: 2, radius: 4),
            mask
        )
        XCTAssertEqual(
            COMaskRefinementEngine.refine(mask: mask, width: 2, height: 2, amount: 100),
            mask
        )
    }

    func testFeatherUsesNativeGray8CoverageAndRejectsInvalidRequests() {
        // Genuine native 1x1 filled-mask Feather output, not clamped-border blur.
        XCTAssertEqual(COMaskRefinementEngine.feather(mask: [1], width: 1, height: 1, radius: 1),
                       [Float(37) / 255])
        for radius: Float in [-1, 0, .nan, .infinity, 2000] {
            XCTAssertEqual(COMaskRefinementEngine.feather(mask: [0.6], width: 1, height: 1, radius: radius),
                           [0.6])
        }
        XCTAssertEqual(COMaskRefinementEngine.feather(mask: [1], width: Int.max, height: 2, radius: 1), [1])
        XCTAssertEqual(COMaskRefinementEngine.feather(mask: [.infinity], width: 1, height: 1, radius: 1), [.infinity])
    }

    func testRefineNativeCopyThresholdPreservesExactSourceSamples() {
        let mask: [Float] = [0, 0.1234, 1]
        for radius: Float in [0, Float.leastNonzeroMagnitude, 0.1, 0.49, Float(0.5).nextDown] {
            XCTAssertEqual(COMaskRefinementEngine.refine(mask: mask, width: 3, height: 1, amount: radius), mask)
        }
    }

    func testRefineRejectsNonfiniteInputsWithoutTrappingOrInventingMissingGuide() {
        let mask: [Float] = [0, 1, 0]
        for radius: Float in [-1, .nan, .infinity, -.infinity, .greatestFiniteMagnitude, 301] {
            XCTAssertEqual(COMaskRefinementEngine.refine(mask: mask, width: 3, height: 1, amount: radius), mask)
        }
        for guide: [Float] in [[0], [0, .nan, 1], [0, .infinity, 1]] {
            XCTAssertEqual(COMaskRefinementEngine.refine(mask: mask, width: 3, height: 1,
                                                       amount: 1, luminanceGuide: guide), mask)
        }
        XCTAssertEqual(COMaskRefinementEngine.refine(mask: [.infinity], width: 1, height: 1, amount: 1), [.infinity])
        XCTAssertEqual(COMaskRefinementEngine.refine(mask: [1], width: Int.max, height: 2, amount: 1), [1])
    }
}
