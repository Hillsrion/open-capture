import XCTest
@testable import ImageCore

final class HighISOColorNoiseFilterTests: XCTestCase {
    func testUsesBothWindowsToSuppressChromaNoiseAndPreserveLuma() {
        let input = CameraRGBWhiteBalancePicker.Image(width: 19, height: 19) { x, y in
            SIMD3(Float(500 + 31 * (x % 4) + 13 * (y % 3)),
                  Float(620 + 23 * ((x + 2 * y) % 5)),
                  Float(435 + 19 * ((2 * x + y) % 3)))
        }
        let filter = HighISOColorNoiseFilter(radius: 4, readVariance: 2.1464086 * 2.1464086, shotNoise: 0.023839373)
        let output = filter.apply(to: input)

        XCTAssertEqual(output.width, 3)
        XCTAssertEqual(output.height, 3)
        let expected = [SIMD3<Float>(539.1843, 703.5515, 443.9233),
                        SIMD3<Float>(536.2443, 662.7817, 437.8175),
                        SIMD3<Float>(563.6661, 625.9087, 434.3018)]
        for (index, reference) in expected.enumerated() {
            let pixel = output[index, index]
            for channel in 0..<3 {
                XCTAssertEqual(pixel[channel], reference[channel], accuracy: 0.005)
            }
        }

        let luma = SIMD3<Float>(0.299, 0.587, 0.114)
        for y in 0..<output.height {
            for x in 0..<output.width {
                let before = input[x + filter.halo, y + filter.halo] * luma
                let after = output[x, y] * luma
                XCTAssertEqual((after.x + after.y) + after.z, (before.x + before.y) + before.z, accuracy: 0.001)
            }
        }
    }
}
