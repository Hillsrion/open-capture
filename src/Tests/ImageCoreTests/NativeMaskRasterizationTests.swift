import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskRasterizationTests: XCTestCase {
    private typealias Parameters = NativeMaskArchive.ProceduralParameters
    private typealias Bounds = NativeMaskRasterization.Bounds

    func testTinyOutputsUseFullRequestsWithoutChargingScratchToOutputLimit() throws {
        for golden in NativeParametricMaskFixture.goldens {
            let kind: Parameters.Kind = golden.type == "linear" ? .linear
                : golden.type == "radial" ? .radial : .constant
            for seed: UInt32 in [0, 7] {
                let parameters = Parameters(kind: kind, data: golden.parameters, randomSeed: seed)
                let actual = try parameters.rasterized(
                    width: golden.width, height: golden.height, maximumPixels: golden.width * golden.height)
                let expected = try assembledRequests(parameters, width: golden.width, height: golden.height)
                XCTAssertEqual(actual, expected, "\(golden.name), seed=\(seed)")
            }
        }
        for parameters in [
            make(.linear, [-1, 0, 10, 0, 0.5], seed: 7),
            make(.radial, [0, 0, 2, 0, 0, 1, 0.25], seed: 7),
            make(.constant, [0.5])
        ] {
            XCTAssertEqual(try parameters.rasterized(width: 1, height: 1, maximumPixels: 1).pixels.count, 1)
        }
    }

    func test511512513EdgesUseIndependent512RequestsAndStride() throws {
        let sizes = [(511, 3), (512, 3), (513, 3), (3, 511), (3, 512), (3, 513), (513, 513)]
        for seed: UInt32 in [0, 7] {
            let sources = [
                make(.linear, [-3.2, -2.7, 900.75, 700.25, 0.2], seed: seed),
                make(.radial, [200, 300, 700, 30, -20, 500, 0.25], seed: seed),
                make(.radial, [200, 300, 700, 30, -20, 500, 0.25], seed: seed, inverted: 3)
            ]
            for parameters in sources {
                for (width, height) in sizes {
                    let before = parameters
                    let actual = try parameters.rasterized(width: width, height: height, maximumPixels: width * height)
                    XCTAssertEqual(actual, try assembledRequests(parameters, width: width, height: height),
                                   "\(parameters.kind), \(width)x\(height), seed=\(seed)")
                    XCTAssertEqual(parameters, before)
                }
            }
        }
    }

    func testSeededRasterizationIsNotAClippedImageSizedOr64PixelRequest() throws {
        for parameters in [
            make(.linear, [-3.25, -2.5, 700.75, 100.25, 0.2], seed: 7),
            make(.radial, [200, 300, 700, 30, -20, 500, 0.25], seed: 7)
        ] {
            let actual = try parameters.rasterized(width: 17, height: 13)
            XCTAssertNotEqual(actual, try parameters.raster(width: 17, height: 13))
            let small = try request(parameters, x: 0, y: 0, edge: 64)
            let clipped = (0..<13).flatMap { Array(small[($0 * 64)..<($0 * 64 + 17)]) }
            XCTAssertNotEqual(actual.pixels, clipped)
            let undithered = Parameters(kind: parameters.kind, data: parameters.data, randomSeed: 0)
            XCTAssertNotEqual(actual, try undithered.rasterized(width: 17, height: 13))
            XCTAssertEqual(try parameters.raster(width: 17, height: 13).pixels,
                           try preview(parameters, width: 17, height: 13))
        }
    }

    func testLinearBoundRectUsesIntegerCornersAndDirectionalCrossings() throws {
        // Hand-derived from 0x124a5b4..7a8, not preview-pixel extrema.
        let cases: [([Float], Bounds?)] = [
            ([5.25, 0, 9.25, 0, 0.5], Bounds(left: 6, right: 10, top: 0, bottom: 10)),
            ([5.25, 0, 1.25, 0, 0.5], Bounds(left: 0, right: 6, top: 0, bottom: 10)),
            ([0, 5.25, 0, 9.25, 0.5], Bounds(left: 0, right: 10, top: 6, bottom: 10)),
            ([0, 5.25, 0, 1.25, 0.5], Bounds(left: 0, right: 10, top: 0, bottom: 6)),
            ([3.25, 0, -0.75, -4, 0.5], Bounds(left: 0, right: 4, top: 0, bottom: 4)),
            ([6.25, 9, 10.25, 13, 0.5], Bounds(left: 7, right: 10, top: 7, bottom: 10)),
            ([5.25, 0, 9.25, -4, 0.5], Bounds(left: 6, right: 10, top: 0, bottom: 4)),
            ([0, 5.25, -4, 9.25, 0.5], Bounds(left: 0, right: 4, top: 6, bottom: 10)),
            ([4, 0, 8, 4, 0.5], Bounds(left: 0, right: 10, top: 0, bottom: 10)),
            ([20, 0, 21, 0, 0.5], nil),
            ([2, 1, 2, 1, 0.5], nil)
        ]
        for (values, expected) in cases {
            XCTAssertEqual(try NativeMaskRasterization.workBounds(for: make(.linear, values), width: 10, height: 10),
                           expected, "\(values)")
        }
        // right-1/bottom-1, strict positivity, and floor+1 versus ceil matter
        // exactly at request boundaries, even with no visible transition pixels.
        XCTAssertNil(try NativeMaskRasterization.workBounds(
            for: make(.linear, [512, 0, 600, 0, 0.5]), width: 513, height: 1))
        XCTAssertEqual(try NativeMaskRasterization.workBounds(
            for: make(.linear, [512, 0, 600, 0, 0.5]), width: 514, height: 1),
                       Bounds(left: 512, right: 514, top: 0, bottom: 1))
        XCTAssertEqual(try NativeMaskRasterization.workBounds(
            for: make(.linear, [512, 0, 424, 0, 0.5]), width: 514, height: 1),
                       Bounds(left: 0, right: 513, top: 0, bottom: 1))
    }

    func testNearAxisThresholdDoesNotTightenTheOtherAxis() throws {
        // X's contribution is deliberately below lengthSquared * 0x38d1b717.
        let parameters = make(.linear, [0, 5, 0.005, 6, 0.5])
        let bounds = try XCTUnwrap(NativeMaskRasterization.workBounds(for: parameters, width: 10, height: 10))
        XCTAssertEqual(bounds.left, 0)
        XCTAssertEqual(bounds.right, 10)
        XCTAssertEqual(bounds.top, 5)
        XCTAssertEqual(bounds.bottom, 10)
    }

    func testTightenedBoundsSkipEarlierRequestsWithoutChangingIndependentNoise() throws {
        let cases: [(Parameters, Int, Int)] = [
            (make(.linear, [1024.25, -2.5, 1300.75, 100.25, 0.2], seed: 7), 1537, 3),
            (make(.linear, [-2.5, 1024.25, 100.25, 1300.75, 0.8], seed: .max), 3, 1537),
            (make(.linear, [512.5, 0, 256.5, 0, 0.5], seed: 7), 1537, 3),
            (make(.linear, [0, 512.5, 0, 256.5, 0.5], seed: 7), 3, 1537)
        ]
        for (parameters, width, height) in cases {
            XCTAssertEqual(try parameters.rasterized(width: width, height: height),
                           try assembledRequests(parameters, width: width, height: height))
        }
    }

    func testDegenerateAndEmptyLinearProduceEmptyOutputForAnySeed() throws {
        for seed: UInt32 in [0, 7, .max] {
            for values: [Float] in [[2, 1, 2, 1, 0.5], [520, 0, 521, 0, 0.5], [0, 0, 10, 0, 0.5]] {
                let parameters = make(.linear, values, seed: seed)
                let width = values[0] == 0 ? 1 : 513
                let actual = try parameters.rasterized(width: width, height: 3)
                XCTAssertEqual(actual.pixels, [UInt8](repeating: 0, count: width * 3))
            }
        }
    }

    func testConstantRawBoundsAndNativeWrappedQuantization() throws {
        let cases: [(Float, UInt8)] = [
            (0, 0), (-Float.zero, 0), (0.0001, 0), (0.5, 128), (1.25, 63), (-0.25, 193),
            (2, 254), (256 / 255, 0), (.greatestFiniteMagnitude, 255), (-Float.greatestFiniteMagnitude, 0)
        ]
        for (value, byte) in cases {
            let parameters = make(.constant, [value], seed: .max)
            let actual = try parameters.rasterized(width: 513, height: 2, maximumPixels: 1026)
            XCTAssertEqual(actual.pixels, [UInt8](repeating: byte, count: 1026), "\(value)")
            XCTAssertEqual(try NativeMaskRasterization.workBounds(for: parameters, width: 513, height: 2),
                           value == 0 ? nil : Bounds(left: 0, right: 513, top: 0, bottom: 2))
        }
    }

    func testRadialKeepsFullBoundsIncludingMinimumAxisAndNoncanonicalInversion() throws {
        for inverted: UInt32 in [0, 1, .max] {
            let parameters = make(.radial, [2.2, 1.1, 0.01, -0.02, 0, 0, 0], seed: 7, inverted: inverted)
            XCTAssertEqual(try NativeMaskRasterization.workBounds(for: parameters, width: 513, height: 3),
                           Bounds(left: 0, right: 513, top: 0, bottom: 3))
            XCTAssertEqual(try parameters.rasterized(width: 513, height: 3),
                           try assembledRequests(parameters, width: 513, height: 3))
        }
    }

    func testDimensionsLimitsMalformedPayloadsAndDerivedOverflowFailWithoutTraps() throws {
        for parameters in [make(.constant, [0]), make(.linear, [1, 1, 1, 1, 0.5]),
                           make(.radial, [0, 0, 2, 0, 0, 1, 0.25])] {
            for (width, height) in [(0, 1), (1, 0), (-1, 2), (Int.max, 2), (2, Int.max)] {
                assertError(.malformedRaster) { try parameters.rasterized(width: width, height: height) }
            }
            for maximum in [-1, 0, 5] {
                assertError(.pixelLimitExceeded) { try parameters.rasterized(width: 3, height: 2, maximumPixels: maximum) }
            }
            for length in [0, parameters.data.count - 1, parameters.data.count + 1] {
                let invalid = Parameters(kind: parameters.kind, data: Data(repeating: 0, count: length))
                assertError(.malformedRaster) { try invalid.rasterized(width: 1, height: 1) }
            }
            let floatCount = parameters.kind == .radial ? 7 : parameters.data.count / 4
            for index in 0..<floatCount {
                for value: Float in [.nan, .infinity, -.infinity] {
                    var data = parameters.data
                    data.replaceSubrange((index * 4)..<(index * 4 + 4), with: words([value.bitPattern]))
                    let invalid = Parameters(kind: parameters.kind, data: data)
                    assertError(.malformedRaster) { try invalid.rasterized(width: 1, height: 1) }
                }
            }
        }
        for parameters in [
            make(.linear, [-Float.greatestFiniteMagnitude, 0, .greatestFiniteMagnitude, 0, 0.5]),
            make(.linear, [0, 0, 1e-20, 0, 0.5]),
            make(.radial, [0, 0, .greatestFiniteMagnitude, 0, 0, 1, 0.5])
        ] {
            assertError(.unsupportedRaster) { try parameters.rasterized(width: 1, height: 1) }
        }
        assertError(.malformedRaster) {
            try make(.linear, [0, 0, 1, 0, 0.5]).rasterized(width: Int(Int32.max), height: 1, maximumPixels: Int.max)
        }
        let original = make(.linear, [-1, 0, 10, 0, 0.5], seed: 7)
        let sliced = (Data([0xff]) + original.data).dropFirst()
        XCTAssertEqual(try Parameters(kind: .linear, data: sliced, randomSeed: 7).rasterized(width: 3, height: 2),
                       try original.rasterized(width: 3, height: 2))
    }

    private func assembledRequests(_ parameters: Parameters, width: Int, height: Int) throws -> NativeMaskArchive.Raster {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in stride(from: 0, to: height, by: 512) {
            for x in stride(from: 0, to: width, by: 512) {
                let scratch = try request(parameters, x: x, y: y)
                for row in 0..<min(512, height - y) {
                    for column in 0..<min(512, width - x) {
                        pixels[(y + row) * width + x + column] = scratch[row * 512 + column]
                    }
                }
            }
        }
        return .init(width: width, height: height, pixels: pixels)
    }

    private func request(_ parameters: Parameters, x: Int, y: Int, edge: Int = 512) throws -> [UInt8] {
        switch parameters.kind {
        case .constant:
            return try NativeParametricMaskRasterizer.constant(parameters: parameters.data, width: edge, height: edge)
        case .linear:
            return try NativeParametricMaskRasterizer.linear(parameters: parameters.data, width: edge, height: edge,
                                                             randomSeed: parameters.randomSeed, originX: x, originY: y,
                                                             sampling: .rectangle)
        case .radial:
            return try NativeParametricMaskRasterizer.radial(parameters: parameters.data, width: edge, height: edge,
                                                             randomSeed: parameters.randomSeed, originX: x, originY: y,
                                                             sampling: .rectangle)
        }
    }

    private func preview(_ parameters: Parameters, width: Int, height: Int) throws -> [UInt8] {
        switch parameters.kind {
        case .linear:
            return try NativeParametricMaskRasterizer.linear(parameters: parameters.data, width: width, height: height,
                                                             randomSeed: parameters.randomSeed)
        case .radial:
            return try NativeParametricMaskRasterizer.radial(parameters: parameters.data, width: width, height: height,
                                                             randomSeed: parameters.randomSeed)
        case .constant:
            return try NativeParametricMaskRasterizer.constant(parameters: parameters.data, width: width, height: height)
        }
    }

    private func make(
        _ kind: Parameters.Kind, _ values: [Float], seed: UInt32 = 0, inverted: UInt32 = 0
    ) -> Parameters {
        var data = words(values.map(\.bitPattern))
        if kind == .radial { data.append(words([inverted])) }
        return Parameters(kind: kind, data: data, randomSeed: seed)
    }

    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } })
    }

    private func assertError(
        _ expected: NativeMaskArchive.RasterError, file: StaticString = #filePath, line: UInt = #line,
        _ operation: () throws -> NativeMaskArchive.Raster
    ) {
        XCTAssertThrowsError(try operation(), file: file, line: line) { error in
            XCTAssertEqual(error as? NativeMaskArchive.RasterError, expected, file: file, line: line)
        }
    }
}
