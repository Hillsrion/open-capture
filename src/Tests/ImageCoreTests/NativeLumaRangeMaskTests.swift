import Foundation
import CryptoKit
import XCTest
@testable import ImageCore

final class NativeLumaRangeMaskTests: XCTestCase {
    func testCompleteRasterStagesMatchFrozenOriginalGoldens() throws {
        let guide: [UInt16] = (0..<35).flatMap { index -> [UInt16] in
            if index % 17 == 0 { return [0, 0, 0] }
            if index % 19 == 0 { return [65535, 65535, 65535] }
            return (0..<3).map { UInt16(truncatingIfNeeded: index * 8191 + $0 * 19997 + (index / 7) * 173) }
        }
        let goldens: [(Float, Float, String)] = [
            (0, 50, "81967abd6f504c1bf0f33a7e44d126546120841440b5f7001ec5b969facce43f"),
            (0.01, 50, "81967abd6f504c1bf0f33a7e44d126546120841440b5f7001ec5b969facce43f"),
            (0.49, 50, "81967abd6f504c1bf0f33a7e44d126546120841440b5f7001ec5b969facce43f"),
            (0.5, 50, "8b2855519f8b8f4e5985e6c9e5a728554ffc2f455aee463135d95f283e9f3f3d"),
            (1, 0, "65d60153018a9a7ff84bec3eae9a823950a7b4bd2ffe7e2e1b4b79655123579e"),
            (1, 0.499, "65d60153018a9a7ff84bec3eae9a823950a7b4bd2ffe7e2e1b4b79655123579e"),
            (1, 0.5, "33c9717fd8f72c90c52b92b16b03d4afc69ae06486848c941b295db16b944158"),
            (1, 50, "8b2855519f8b8f4e5985e6c9e5a728554ffc2f455aee463135d95f283e9f3f3d"),
            (1, 100, "a63066a0b37953a5f500498ce216e6671e62d74627b5e48966758e7ab3bf5486"),
            (3, 50, "b8ad607eb7ed79f4224c75b24430abad84c9e8ab5316bdd76a0533b7e6ad4db1"),
            (8, 80, "278d2be81de350aca3057b5109f96cc994da0d274d87ba275973473390f5c20b"),
            (32, 50, "e90413ca6039f43434081625c6e9433b95c592569e3bf9ee3b8bbd96a96b7033"),
            (100, 100, "0d5535e13cc9708d0ff0289af2fae27e564b6bcbcd9242f5140d96957744a517"),
            (300, 50, "0d5535e13cc9708d0ff0289af2fae27e564b6bcbcd9242f5140d96957744a517")
        ]
        for (radius, sensitivity, digest) in goldens {
            let parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0,
                falloffEnd: 255, radius: radius, sensitivity: sensitivity, inverted: true)
            let mask = try NativeLumaRangeMask.computedMask(guideRGB16: guide, width: 7, height: 5, parameters: parameters)
            XCTAssertEqual(SHA256.hash(data: Data(mask.pixels)).map { String(format: "%02x", $0) }.joined(),
                           digest, "radius=\(radius) sensitivity=\(sensitivity)")
        }
    }

    func testCompleteComputeValidatesOperationSettingsAndRetainsRawParameterBytes() throws {
        for (radius, sensitivity): (Float, Float) in [(-1, 50), (300.1, 50), (1, -1), (1, 100.1)] {
            let parameters = try NativeLumaRangeParameters(start: 0, end: 255, falloffStart: 0,
                falloffEnd: 255, radius: radius, sensitivity: sensitivity)
            XCTAssertThrowsError(try NativeLumaRangeMask.computedMask(guideRGB16: [0, 0, 0], width: 1, height: 1, parameters: parameters))
        }
        var raw = try NativeLumaRangeParameters(start: 0, end: 255, falloffStart: 0, falloffEnd: 255,
                                               radius: 3, sensitivity: 70, inverted: true).data
        raw.replaceSubrange(25..<28, with: [0x12, 0x34, 0x56])
        let parameters = try NativeLumaRangeParameters(data: raw)
        _ = try NativeLumaRangeMask.computedMask(guideRGB16: [0, 0, 0], width: 1, height: 1, parameters: parameters)
        XCTAssertEqual(parameters.data, raw)
        XCTAssertThrowsError(try NativeLumaRangeMask.computedMask(guideRGB16: [], width: 1, height: 1, parameters: parameters))
        XCTAssertThrowsError(try NativeLumaRangeMask.computedMask(guideRGB16: [0, 0, 0], width: 1, height: 1,
                                                                parameters: parameters, maximumPixels: 0))
        XCTAssertEqual(NativeLumaRangeMask.refinementEpsilon(sensitivity: 0), 1262144)
        XCTAssertEqual(NativeLumaRangeMask.refinementEpsilon(sensitivity: 50), 4096)
        XCTAssertEqual(NativeLumaRangeMask.refinementEpsilon(sensitivity: 100), 64)
    }

    func testRawGuideRefineSettingsRetainOrdinaryToolDefaultsAndValidateNoise() throws {
        let raster = NativeMaskArchive.Raster(width: 3, height: 2, pixels: [0, 100, 255, 40, 210, 77])
        let guide: [UInt16] = (0..<18).map { UInt16($0 * 3700) }
        XCTAssertEqual(try NativeDrawingMaskRefine.refineDrawing(raster, guideRGB16: guide, radius: 1),
                       try NativeDrawingMaskRefine.refineDrawing(raster, guideRGB16: guide, radius: 1,
                                                                 epsilon: 32, squareRootGuide: true))
        for epsilon: Float in [-1, .nan, .infinity, .greatestFiniteMagnitude] {
            XCTAssertThrowsError(try NativeDrawingMaskRefine.refineDrawing(raster, guideRGB16: guide, radius: 1,
                                                                           epsilon: epsilon, squareRootGuide: false))
        }
    }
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
