import Foundation
import XCTest
@testable import ImageCore

final class LCCColorCastTests: XCTestCase {
    // Measured via ICP_CreateLCCBuffer2, flags 1, no lens overrides.
    // 320 x 256 RGGB ramp, DNG black level 64. No camera or user data.
    private let native = Data(base64Encoded: """
        BFhDb27AQga+uv7KAAIEVFlQRcAADkNhcHR1cmVPbmUgTEND/hcDVkVSAAACBgD+CgZDYW1lcmEAAAAETWFrZQAAFVN5bnRo
        ZXRpYyBUZXN0IENhbWVyYf4eBU1vZGVsAAAMUkdHQiAzMjB4MjU2/hYDUy9OAAAA/gj+QUr///8DUkFXADP/EEABAAAAAQAA
        AAAAAAAAAAAEaGFzaAAAEMuKrZxLiTa/zQhhq3emA0X+Gf4zBkNocm9tYQEiA1JFRsAAAQH+Cf8DSGRyACL/DAMAAwAgAAAA
        gACAAP4V//8HUkdCTWVhbgAi/wbsAy0F6AP+EwdSQlRhYmxlAQIDUkVGwAABAv4J/hX+QVcMTGlnaHRGYWxsb2ZmASIDUkVG
        wAABA/4J////A0hkcgAi/xAQAAUABAAgACAAQABAAAEA/hkFTW9kZWwBAgNSRUbAAAEE/gn+E/5BS///A0RBVMAgAQIDQklO
        wCL/JP+oHKxPgRys5WgcrP+ovIBPgbyA5Wi8gP+oCWdPgQln5WgJZ/4t/jcDREFUwCABBANCSU7AIkF46H4AAAAA6H4AAAAA
        6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA
        6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA6H4AAAAA/kJB/kJM/khj
        """, options: .ignoreUnknownCharacters)!

    func testNativeAliasAndCalibrationMatchEveryCoefficient() throws {
        let profile = try NativeLCCProfile(data: native)
        XCTAssertEqual(profile.model, "RGGB 320x256")
        let reference = profile.color
        XCTAssertEqual(reference.means, SIMD3(1004, 1325, 1000))
        XCTAssertEqual(reference.gains, [43263,44060,33103,44060,26853,44060,43263,32956,33103,
                                         32956,26853,32956,43263,26377,33103,26377,26853,26377])
        var pixels = [UInt16](repeating: 4064, count: 320 * 256)
        for y in 0..<128 {
            for x in 0..<160 {
                let i = y * 640 + 2 * x
                pixels[i] = UInt16(2064 + 2000 * x / 159)
                pixels[i + 321] = UInt16(2064 + 2000 * y / 127)
            }
        }
        let measured = try LCCColorCast.analyze(pixels, width: 320, height: 256, black: 64)
        XCTAssertEqual(measured, reference)
    }

    func testInvalidArchiveDoesNotBecomeAUsableProfile() throws {
        for limit in 0..<native.count {
            XCTAssertThrowsError(try NativeLCCProfile(data: native.prefix(limit)))
        }
        XCTAssertThrowsError(try NativeLCCProfile(data: native + Data([0])))
        for field in ["CaptureOne LCC", "VER", "RAW", "Chroma", "RBTable", "DAT", "BIN"] {
            var broken = native
            let range = try XCTUnwrap(broken.range(of: Data(field.utf8)))
            broken[range.lowerBound] = 0xff
            XCTAssertThrowsError(try NativeLCCProfile(data: broken))
        }
    }

    func testConstantColorIsNeutralAndBlankSensorFails() throws {
        var pixels = [UInt16](repeating: 4064, count: 320 * 256)
        for y in 0..<128 {
            for x in 0..<160 {
                let i = y * 640 + 2 * x
                pixels[i] = 3064
                pixels[i + 321] = 2064
            }
        }
        let measured = try LCCColorCast.analyze(pixels, width: 320, height: 256, black: 64)
        XCTAssertTrue(measured.gains.allSatisfy { $0 == 32768 })
        XCTAssertThrowsError(try LCCColorCast.analyze(pixels, width: 320, height: 256, black: 4096))
        XCTAssertThrowsError(try LCCColorCast.analyze(pixels, width: Int.max, height: 256, black: 64))
        XCTAssertThrowsError(try LCCColorCast.analyze(pixels, width: 320, height: 255, black: 64))
    }
}
