import XCTest
@testable import ImageCore

final class BayerGreenBalanceTests: XCTestCase {
    func testBalancesDarkGreenPhasesWithoutChangingRedOrBlue() {
        let side = 23
        let black: Float = 8192
        let source: [UInt16] = [8432, 8510, 8610, 8404]
        let expected: [UInt16] = [8432, 8560, 8560, 8404]
        let outputSide = side - 2 * BayerGreenBalance.halo
        for top in [-1, 0] {
            for left in [-1, 0] {
                let data = (0..<(side * side)).map { i in
                    source[phase(i, side: side, left: left, top: top)]
                }
                let result = BayerGreenBalance.correct(data, side: side, left: left, top: top,
                                                        blackLevel: black, transition: 1534.3617)
                let balanced = (0..<(outputSide * outputSide)).map { i in
                    expected[phase(i, side: outputSide, left: left, top: top)]
                }
                XCTAssertEqual(result, balanced)
            }
        }
    }

    func testFrameCorrectionMatchesSinglePatchAcrossTileSeams() {
        let width = 131
        let height = 134
        let halo = BayerGreenBalance.halo
        let side = height + 2 * halo
        let source = (0..<(width * height)).map { i -> UInt16 in
            let column = i % width
            let row = i / width
            let signal = (13 * i + column * row) % 4379
            return UInt16(8192 + signal)
        }
        func reflect(_ coordinate: Int, limit: Int) -> Int {
            let position = abs(coordinate)
            return position < limit ? position : 2 * (limit - 1) - position
        }
        var padded = [UInt16]()
        for row in -halo..<(side - halo) {
            for col in -halo..<(side - halo) {
                padded.append(source[reflect(row, limit: height) * width + reflect(col, limit: width)])
            }
        }
        let reference = BayerGreenBalance.correct(padded, side: side, left: -halo, top: -halo,
                                                  blackLevel: 8192, transition: 1534.3617)
        let expected = (0..<height).flatMap { row in
            reference[(row * height)..<(row * height + width)]
        }
        let tiled = BayerGreenBalance.correctFrame(source, width: width, height: height,
                                                   blackLevel: 8192, transition: 1534.3617)
        XCTAssertEqual(tiled, expected)
    }

    private func phase(_ index: Int, side: Int, left: Int, top: Int) -> Int {
        let row = (index / side + top) & 1
        let column = (index % side + left) & 1
        return 2 * row + column
    }
}
