import Foundation
import XCTest
@testable import ImageCore

final class NativeLumaRangeMaskTests: XCTestCase {
    func testNativeParameterLayoutPreservesOpaquePaddingAndCodableValidates() throws {
        let parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255,
                                                       radius: 7.5, sensitivity: 83, inverted: true)
        XCTAssertEqual(parameters.data.count, 28)
        var bytes = parameters.data
        bytes.replaceSubrange(25..<28, with: [0xa1, 0xb2, 0xc3])
        let imported = try NativeLumaRangeParameters(data: bytes)
        XCTAssertEqual(imported.start, 64)
        XCTAssertEqual(imported.end, 192)
        XCTAssertEqual(imported.falloffStart, 0)
        XCTAssertEqual(imported.falloffEnd, 255)
        XCTAssertEqual(imported.radius, 7.5)
        XCTAssertEqual(imported.sensitivity, 83)
        XCTAssertTrue(imported.inverted)
        XCTAssertEqual(try JSONDecoder().decode(NativeLumaRangeParameters.self, from: JSONEncoder().encode(imported)), imported)
        for invalid in [Data(), bytes.dropLast(), bytes + Data([0])] {
            XCTAssertThrowsError(try NativeLumaRangeParameters(data: Data(invalid)))
        }
        bytes[24] = 2
        XCTAssertThrowsError(try NativeLumaRangeParameters(data: bytes))
        XCTAssertThrowsError(try JSONDecoder().decode(NativeLumaRangeParameters.self, from: JSONEncoder().encode(bytes)))
        for value: Float in [.nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try NativeLumaRangeParameters(start: value, end: 255, falloffStart: 0, falloffEnd: 255))
        }
    }

    func testNativeHardHandlesRetainCoverageAtBlackAndWhite() throws {
        let parameters = try NativeLumaRangeParameters(start: 0, end: 255, falloffStart: 0, falloffEnd: 255)
        let rgb: [UInt16] = [0, 0, 0, 65535, 65535, 65535, 65535, 0, 0, 0, 65535, 0, 0, 0, 65535]
        XCTAssertEqual(try NativeLumaRangeMask.thresholdMask(guideRGB16: rgb, width: 5, height: 1,
                                                            parameters: parameters).pixels, [255, 255, 255, 255, 255])
    }

    func testNativeInversionRoundingDiffersForFinalScalarTile() throws {
        // Luma 0 -> exactly 127.5 before inversion. SIMD rounds 255-127.5,
        // REF rounds 127.5 then complements. Do not erase this native seam.
        let parameters = try NativeLumaRangeParameters(start: 127.5, end: 255, falloffStart: -127.5,
                                                       falloffEnd: 510, inverted: true)
        for width in [1, 3, 4, 7, 256, 257, 258, 259, 260, 513] {
            let result = try NativeLumaRangeMask.thresholdMask(guideRGB16: Array(repeating: 0, count: width * 3),
                                                              width: width, height: 1, parameters: parameters)
            let scalar = width % 256 < 4 ? width % 256 : 0
            XCTAssertEqual(result.pixels, Array(repeating: 128, count: width - scalar) + Array(repeating: 127, count: scalar))
        }
    }

    func testRadiusAndSensitivityDoNotChangeTheNativeThresholdStage() throws {
        let guide: [UInt16] = (0..<39).map { UInt16($0 * 1700) }
        let plain = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        let softened = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255,
                                                     radius: 42, sensitivity: 80)
        XCTAssertEqual(try NativeLumaRangeMask.thresholdMask(guideRGB16: guide, width: 13, height: 1, parameters: plain),
                       try NativeLumaRangeMask.thresholdMask(guideRGB16: guide, width: 13, height: 1, parameters: softened))
    }

    func testInvalidDimensionsAndGuidesFailBeforeAllocationOrConversion() throws {
        let parameters = try NativeLumaRangeParameters(start: 0, end: 255, falloffStart: 0, falloffEnd: 255)
        for (width, height) in [(0, 1), (1, 0), (-1, 3), (Int.max, 2)] {
            XCTAssertThrowsError(try NativeLumaRangeMask.thresholdMask(guideRGB16: [], width: width, height: height, parameters: parameters))
        }
        XCTAssertThrowsError(try NativeLumaRangeMask.thresholdMask(guideRGB16: [], width: 1, height: 1, parameters: parameters))
        XCTAssertThrowsError(try NativeLumaRangeMask.thresholdMask(guideRGB16: [0, 0, 0, 0], width: 1, height: 1, parameters: parameters))
        XCTAssertThrowsError(try NativeLumaRangeMask.thresholdMask(guideRGB16: [], width: 65, height: 65, parameters: parameters, maximumPixels: 4096))
        let extreme = try NativeLumaRangeParameters(start: .greatestFiniteMagnitude, end: -.greatestFiniteMagnitude,
                                                     falloffStart: -.greatestFiniteMagnitude, falloffEnd: .greatestFiniteMagnitude)
        XCTAssertNoThrow(try NativeLumaRangeMask.thresholdMask(guideRGB16: [0, 0, 0], width: 1, height: 1, parameters: extreme))
    }
}
