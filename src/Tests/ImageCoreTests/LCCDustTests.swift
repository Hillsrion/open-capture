import CryptoKit
import XCTest
import RawSensorBridge
@testable import ImageCore

final class LCCDustTests: XCTestCase {
    func testNativeDustMapForFourDepthsAndSixRadii() throws {
        // ICP_CreateLCCBuffer2 on an RGGB DNG, black 64, flags 0. No user imagery.
        let width = 1536, height = 1024
        var pixels = [UInt16](repeating: 0, count: width * height)
        for y in 0..<height {
            let dy = y % 256 - 128
            let depth = Double(y / 256 + 1) * 0.1
            for x in 0..<width {
                let dx = x % 256 - 128
                let radius = 1 << (x / 256)
                let r2 = Double(dx * dx + dy * dy) / Double(radius * radius)
                pixels[y * width + x] = 64 + UInt16((24000 * (1 - depth * exp(-0.5 * r2))).rounded(.toNearestOrEven))
            }
        }
        let map = try XCTUnwrap(LCCDustMap.analyze(pixels, width: width, height: height, black: 64).map)
        XCTAssertEqual(map.records.count, 7 * 8)
        XCTAssertEqual(map.codes.count, 8535)
        let packed = map.records.withUnsafeBytes { Data($0) } + Data(map.codes)
        let digest = SHA256.hash(data: packed).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "bd8e205c0f29690a1030309b2c4a153f368817b4871fae84540a4b87edb24488")
    }

    func testSevereSpotWarningAndPriority() throws {
        // Reference status 47 on a 16 px sigma, 80% dip plus a 4 px checker.
        let width = 1536, height = 1024
        var pixels = [UInt16](repeating: 0, count: width * height)
        for y in 0..<height {
            let dy = y - 512
            for x in 0..<width {
                let dx = x - 768
                let base = ((x / 4 + y / 4) % 2 == 0) ? -36 : 164
                let dip = exp(-Double(dx * dx + dy * dy) / 512)
                pixels[y * width + x] = UInt16(base + Int((24000 * (1 - 0.8 * dip)).rounded(.toNearestOrEven)))
            }
        }
        let result = try LCCDustMap.analyze(pixels, width: width, height: height, black: 64)
        let map = try XCTUnwrap(result.map)
        let packed = map.records.withUnsafeBytes { Data($0) } + Data(map.codes)
        let digest = SHA256.hash(data: packed).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "cf6cdd61317a520d52b44d49f9a809b626bb705f8e6a285360170a0e29098fa2")
        XCTAssertTrue(result.severe)
        XCTAssertEqual(LCCCalibration.Exposure.normal.includingDustWarning(result.severe).rawValue, 47)
        XCTAssertEqual(LCCCalibration.Exposure.poor.includingDustWarning(result.severe).rawValue, 46)
        XCTAssertEqual(LCCCalibration.Exposure.clipped.includingDustWarning(result.severe).rawValue, 45)
    }

    func testEOSRClippingThresholdWrapsAtLowBlackLevels() throws {
        XCTAssertEqual(LCCCalibration.eosRClippingLevel(black: 2040), 63186)
        XCTAssertEqual(LCCCalibration.eosRClippingLevel(black: 8188), 3798)
        XCTAssertEqual(LCCCalibration.eosRClippingLevel(black: 8192), 3802)
    }

    func testNoRegionsOnFlatFieldAndNoShortInput() throws {
        let field = [UInt16](repeating: 24064, count: 1000 * 1000)
        XCTAssertNil(try LCCDustMap.analyze(field, width: 1000, height: 1000, black: 64).map)
        XCTAssertThrowsError(try LCCDustMap.analyze(field, width: 1000, height: 1001, black: 64))
    }

    func testOverlappingRegionsClipBeforeTheNextGainAndRespectOriginAndStride() throws {
        // At step 32, codes 128 and -128 are exactly one stop above and below unity.
        let records: [UInt16] = [155, 57, 4, 2, 0, 0, 128, 32, 156, 58, 2, 1, 8, 0, 0, 32]
        let codes: [UInt8] = [0, 0, 0, 0, 0, 128, 128, 128, 128, 128]
        var pixels: [UInt16] = [50000, 50, 1000, 1111, 20, 40, 60]
        XCTAssertTrue(OpenC1ApplyLCCDust(&pixels, 7, 4, 3, 2, 100, 156, 58, records, 16, codes, 10))
        XCTAssertEqual(pixels, [32817, 50, 1900, 1111, 20, 40, 60])
    }

    func testTruncatedAndOrphanedRasterBytesAreRejected() throws {
        let records: [UInt16] = [40, 50, 2, 1, 0, 0, 128, 32]
        for codes: [UInt8] in [[], [128], [1, 2, 3]] {
            XCTAssertThrowsError(try LCCDustMap(width: 320, height: 256, records: records, codes: codes))
        }
    }

    func testInvalidTailLeavesEarlierRegionsUntouched() throws {
        for (index, value) in [(0, 65535), (1, 65535), (2, 0), (3, 1), (4, 0), (5, 1), (6, 256), (7, 0), (7, 66)] {
            var records: [UInt16] = [0, 0, 1, 1, 0, 0, 128, 32, 0, 0, 2, 2, 1, 0, 128, 32]
            records[8 + index] = UInt16(value)
            let codes: [UInt8] = [128, 128, 128, 128, 128]
            XCTAssertThrowsError(try LCCDustMap(width: 320, height: 256, records: records, codes: codes))
            var pixels: [UInt16] = [1000, 1000]
            XCTAssertFalse(OpenC1ApplyLCCDust(&pixels, 2, 2, 2, 1, 0, 0, 0, records, 16, codes, 5))
            XCTAssertEqual(pixels, [1000, 1000])
        }
    }
}
