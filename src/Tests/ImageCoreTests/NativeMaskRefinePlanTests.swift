import XCTest
@testable import ImageCore

final class NativeMaskRefinePlanTests: XCTestCase {
    func testRadiusIsPixelsWithNearestAwayRoundingNotPercentage() throws {
        let cases: [(Float, Int)] = [(0, 0), (Float(0.5).nextDown, 0), (0.5, 1),
                                    (1.49, 1), (1.5, 2), (99.5, 100), (299.5, 300)]
        for (input, expected) in cases {
            XCTAssertEqual(try XCTUnwrap(NativeMaskRefinePlan(radius: input)).radius, expected)
        }
        let copy = try XCTUnwrap(NativeMaskRefinePlan(radius: 0.49))
        XCTAssertEqual(copy.preparationHalo, 0)
        XCTAssertEqual(copy.processingHalo, 0)
        XCTAssertEqual(copy.tileSize, 0)
    }

    func testDownsampleThresholdsAndDistinctNativeHalos() throws {
        // Explicit integer branches from the original disassembly, not a golden
        // inferred by executing this Swift implementation.
        let cases: [(Float, Int, Int, Int, Int)] = [
            (1, 1, 6, 2, 128), (7, 1, 18, 14, 128),
            (7.5, 2, 24, 22, 128), (14, 2, 36, 34, 256), (15, 2, 40, 38, 256),
            (15.5, 4, 48, 44, 256), (31, 4, 80, 76, 512),
            (31.5, 8, 96, 88, 512), (48, 8, 128, 120, 1024),
            (100, 8, 240, 232, 1024), (300, 8, 640, 632, 1024)
        ]
        for (radius, scale, preparation, processing, tile) in cases {
            let plan = try XCTUnwrap(NativeMaskRefinePlan(radius: radius))
            XCTAssertEqual(plan.downsample, scale)
            XCTAssertEqual(plan.preparationHalo, preparation)
            XCTAssertEqual(plan.processingHalo, processing)
            XCTAssertEqual(plan.tileSize, tile)
        }
    }

    func testInvalidRadiusRejectsBeforeIntegerConversion() {
        let invalid: [Float] = [-1, .nan, .infinity, -.infinity, Float(300).nextUp, .greatestFiniteMagnitude]
        for radius in invalid {
            XCTAssertNil(NativeMaskRefinePlan(radius: radius))
        }
    }
}
