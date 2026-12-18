import Foundation
import CoreImage
import XCTest
import RawSensorBridge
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
        let (light, status) = try LCCLightModel.analyze(pixels, width: 320, height: 256, black: 64,
                                                        technical: false, clippingLevel: 61210)
        XCTAssertEqual(light, profile.light)
        XCTAssertEqual(status, .normal)
    }

    func testGreenRampMatchesAllNativeLightPlanesIncludingEdgeWindows() throws {
        var pixels = [UInt16](repeating: 0, count: 320 * 256)
        for y in 0..<128 {
            for x in 0..<160 {
                let i = y * 640 + 2 * x
                pixels[i] = 2700
                pixels[i + 1] = UInt16(1100 + 13 * x + 7 * y)
                pixels[i + 320] = pixels[i + 1]
                pixels[i + 321] = 3600
            }
        }
        let (model, status) = try LCCLightModel.analyze(pixels, width: 320, height: 256, black: 64,
                                                        technical: false, clippingLevel: 61210)
        XCTAssertEqual(status, .normal)
        XCTAssertEqual(model.words, [
            19605,3295,1781, 22708,2738,1483, 25250,2218,1199, 27335,1865,1007, 29122,1667,899,
            21382,2969,1602, 24129,2508,1356, 26408,2065,1115, 28313,1756,947, 29974,1579,851,
            22975,2612,1409, 25411,2248,1215, 27472,1886,1018, 29224,1625,876, 30767,1473,793,
            24375,2396,1292, 26578,2086,1127, 28456,1771,956, 30075,1539,830, 31521,1403,756
        ])
        XCTAssertEqual(LCCLightModel.spacing(6720, 4480, technical: false), 280)
        XCTAssertEqual(LCCLightModel.spacing(6720, 4480, technical: true), 140)
        let hash = try NativeLCCProfile.bitmapHash(pixels, width: 320, height: 256)
        XCTAssertEqual(hash.map { String(format: "%02x", $0) }.joined(), "176ce27b8c02671e853e66addeb0eb51")
        XCTAssertThrowsError(try NativeLCCProfile.bitmapHash(pixels, width: Int.max, height: 256))
    }

    func testNativeEOSRWriterRoundTripsBothGridsAndRejectsBadHash() throws {
        let metadata = NativeLCCProfile.Metadata(serial: "000000000000", timestamp: 1234567890,
                                                 aperture: 1800, focal: 35000, distance: 1020)
        let color = try XCTUnwrap(LCCColorCast(width: 6720, height: 4480, means: SIMD3(1100, 1200, 1000),
                                              gains: .init(repeating: 32768, count: 3816)))
        for (step, count, bytes) in [(280, 1152, 10362), (140, 4608, 17280)] {
            let light = try LCCLightModel(width: 6720, height: 4480, step: step,
                                          words: (0..<count).map { UInt16(truncatingIfNeeded: $0 * 41) })
            let profile = try LCCCalibration(color: color, light: light)
            let data = try NativeLCCProfile.encode(profile, metadata: metadata, hash: Data(repeating: 0, count: 16))
            XCTAssertEqual(data.count, bytes)
            let decoded = try NativeLCCProfile(data: data)
            XCTAssertEqual(decoded.model, "Canon EOS R")
            XCTAssertEqual(decoded.color, color)
            XCTAssertEqual(decoded.light, light)
            XCTAssertThrowsError(try NativeLCCProfile.encode(profile, metadata: metadata, hash: Data()))
        }
    }

    func testUniformLightUsesTopDownSensorCoordinatesAndRollsOffAboveThreeStops() throws {
        let context = CIContext(options: [.workingFormat: CIFormat.RGBAf,
                                          .workingColorSpace: NSNull(), .useSoftwareRenderer: true])
        let area = CGRect(x: 0, y: 0, width: 128, height: 128)
        let source = CIImage(color: .white).cropped(to: area)
        // Step 64 with centres at (32,32) and (96,96). No slope terms.
        // At 100% the four input differences are 6, 4, 3 and 0 stops.
        let model = try LCCLightModel(width: 128, height: 128, step: 64,
                                      words: [0,0,0, 16384,0,0, 24576,0,0, 49152,0,0])
        func read(_ amount: Float) throws -> [Float] {
            let image = try XCTUnwrap(model.apply(to: source, amount: amount))
            var pixels = [Float](repeating: 0, count: 128 * 128 * 4)
            context.render(image, toBitmap: &pixels, rowBytes: 128 * 16, bounds: area, format: .RGBAf, colorSpace: nil)
            return [32, 96].flatMap { row in [32, 96].map { pixels[(row * 128 + $0) * 4] } }
        }
        XCTAssertEqual(try read(0), [1, 1, 1, 1])
        XCTAssertEqual(try read(50), [8, 4, exp2f(1.5), 1])
        XCTAssertEqual(try read(100), [16, exp2f(3.75), 8, 1])
        XCTAssertNil(model.apply(to: source, amount: .nan))
        XCTAssertNil(model.apply(to: source.cropped(to: CGRect(x: 0, y: 0, width: 127, height: 128)), amount: 50))
    }

    func testNativeWarningBoundariesAndPriority() throws {
        // 16-bit single-strip DNG with black 64, ICP_CreateLCCBuffer2 flags 1.
        func status(_ value: UInt16, bright: UInt16 = 0, count: Int = 0) throws -> LCCCalibration.Exposure {
            var plane = [UInt16](repeating: value, count: 320 * 256)
            for i in 0..<count { plane[2 * i] = bright }
            return try LCCLightModel.analyze(plane, width: 320, height: 256, black: 64, technical: false,
                                             clippingLevel: 61210).1
        }
        XCTAssertEqual(try status(1087), .poor)
        XCTAssertEqual(try status(1088), .normal)
        XCTAssertEqual(try status(4064, bright: 61210, count: 101), .normal)
        XCTAssertEqual(try status(4064, bright: 61211, count: 100), .normal)
        XCTAssertEqual(try status(4064, bright: 61211, count: 101), .clipped)
        XCTAssertEqual(try status(128, bright: 61211, count: 101), .clipped)
        XCTAssertThrowsError(try LCCLightModel(width: 320, height: 256, step: 0, words: []))
        XCTAssertThrowsError(try LCCLightModel(width: 320, height: 256, step: 64, words: [1, 2, 3]))
    }

    func testInterpolationUsesBayerPhaseSignedSlopesPedestalAndRowStride() throws {
        let gains = try NativeLCCProfile(data: native).color.gains
        let pitch = 327
        var plane = [UInt16](repeating: 4064, count: pitch * 256)
        plane[0] = 65535
        plane[2] = 0
        plane[pitch + 1] = 64
        let count = plane.count
        XCTAssertFalse(OpenC1ApplyLCC(&plane, count - 8, pitch, 320, 256, 64, 1, gains, gains.count))
        XCTAssertFalse(OpenC1ApplyLCC(&plane, count, pitch, 320, 256, 64, 1, gains, gains.count - 1))
        XCTAssertTrue(OpenC1ApplyLCC(&plane, count, pitch, 320, 256, 64, 1, gains, gains.count))
        // The native ramp is separable. R changes along x, B along y.
        // Compute the expectation in floating point with explicit rounding.
        let r = [43263, 33103, 26853], b = [44060, 32956, 26377]
        func corrected(_ sample: Int, _ delta: Int, _ curve: [Int]) -> UInt16 {
            let i = delta < 128 ? 0 : 1
            let t = Double(delta - 128 * i) / 128
            let gain = floor(Double(curve[i]) * (1 - t) + Double(curve[i + 1]) * t) / 32768
            return UInt16(clamping: 64 + Int((Double(sample) * gain).rounded()) - Int((64 * gain).rounded()))
        }
        for y in 0..<256 {
            for x in 0..<pitch {
                let expected: UInt16
                if x >= 320 || x % 2 != y % 2 { expected = 4064 }
                else if y % 2 == 0 {
                    expected = corrected(y == 0 && x < 4 ? (x == 0 ? 65535 : 0) : 4064, x - 32, r)
                } else {
                    expected = corrected(x == 1 && y == 1 ? 64 : 4064, y, b)
                }
                guard plane[pitch * y + x] == expected else {
                    return XCTFail("LCC mismatch at (\(x), \(y))")
                }
            }
        }
    }

    func testMissingCalibrationCannotFallBackToGenericPreviewOrExport() {
        var settings = IC_ProcessSettings()
        settings.lensCorrection.lccProfileUUID = "missing"
        let url = URL(fileURLWithPath: "/missing/reference.cr3")
        XCTAssertNil(RawImageEngine.shared.developImage(at: url, with: settings))
        XCTAssertNil(RawImageEngine.shared.developForExport(at: url, with: settings, requiresFullSource: true))
    }

    func testInvalidArchiveDoesNotBecomeAUsableProfile() throws {
        for limit in 0..<native.count {
            XCTAssertThrowsError(try NativeLCCProfile(data: native.prefix(limit)))
        }
        XCTAssertThrowsError(try NativeLCCProfile(data: native + Data([0])))
        for field in ["CaptureOne LCC", "VER", "RAW", "Chroma", "RBTable", "DAT", "BIN", "LightFalloff"] {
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
