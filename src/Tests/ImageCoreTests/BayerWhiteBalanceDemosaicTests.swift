import XCTest
@testable import ImageCore

final class BayerWhiteBalanceDemosaicTests: XCTestCase {
    func testUniformCameraColorSurvivesAllFourPatchOrigins() {
        let side = 19
        let black: UInt16 = 8192
        let expected = SIMD3<Float>(1200, 2400, 1800)
        for top in [-1, 0] {
            for left in [-1, 0] {
                let data = (0..<(side * side)).map { index in
                    let row = (index / side + top) & 1
                    let column = (index % side + left) & 1
                    return black + UInt16(expected[row + column])
                }
                let rgb = BayerWhiteBalanceDemosaic.makeRGB(data, side: side, left: left, top: top,
                                                           blackLevel: Float(black), readOffset: 6, aliasingStrength: 0.5)
                XCTAssertEqual(rgb.width, 5)
                XCTAssertEqual(rgb.height, 5)
                XCTAssertEqual(rgb.rgb, [SIMD3<Float>](repeating: expected, count: 25))
            }
        }
    }
}
