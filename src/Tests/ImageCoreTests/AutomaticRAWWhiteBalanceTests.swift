import XCTest
@testable import ImageCore

final class AutomaticRAWWhiteBalanceTests: XCTestCase {
    func testCR3ExposureUsesRecommendedSensitivityWhenLegacyISOTagIsAbsent() {
        let exposure = RawImageRep.ExposureMetadata(imageProperties: [
            "{Exif}": ["RecommendedExposureIndex": 400, "ISOSpeed": 420, "FNumber": 2.2, "ExposureTime": 1.0 / 6400]
        ])
        XCTAssertEqual(exposure.iso, 400)
        XCTAssertEqual(exposure.aperture, 2.2)
        XCTAssertEqual(exposure.shutterSpeed, 1.0 / 6400)
    }

    func testNeutralEdgesRecoverCameraGainsAndApplyNativeTemperatureOffset() throws {
        let profile = try XCTUnwrap(NativeWhiteBalanceProfile.canonEOSR)
        let gains = SIMD3(2.0, 1, 4.0 / 3)
        let presets = CameraWhiteBalancePreset.Mode.allCases.map {
            CameraWhiteBalancePreset(mode: $0, gains: "2;1;1.3333333333", sensorGains: gains)
        }
        let width = 50
        let height = 40
        var pixels: [UInt16] = []
        for y in 0..<height {
            for x in 0..<width {
                let values = UInt16(100 + x + y)
                pixels += [values * 2, values * 4, values * 3]
            }
        }
        let proxy = AutomaticRAWWhiteBalance.Proxy(width: width, height: height, values: pixels)
        let reading = try XCTUnwrap(AutomaticRAWWhiteBalance.estimate(
            proxy: proxy, profile: profile, presets: presets, exposureIndex: 1
        ))
        let neutral = try XCTUnwrap(profile.kelvinTint(from: gains))
        XCTAssertEqual(reading.kelvin, neutral.kelvin + 100, accuracy: 0.02)
        XCTAssertEqual(reading.tint, neutral.tint * 0.5, accuracy: 0.002)

        let flat = AutomaticRAWWhiteBalance.Proxy(
            width: width, height: height, values: Array(repeating: 500, count: pixels.count)
        )
        XCTAssertNil(AutomaticRAWWhiteBalance.estimate(
            proxy: flat, profile: profile, presets: presets, exposureIndex: 1
        ))
    }
}
