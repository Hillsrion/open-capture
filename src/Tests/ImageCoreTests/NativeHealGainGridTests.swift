import Foundation
import XCTest
@testable import ImageCore

final class NativeHealGainGridTests: XCTestCase {
    func testSamplesActualAnalysedHealGridFromOriginalSave64() throws {
        let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tools/NativeMaskReference/heal-gain-dng-golden.ndjson")
        let lines = try String(contentsOf: golden, encoding: .utf8).split(separator: "\n")
        let line = try XCTUnwrap(lines.dropFirst().first)
        let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let hex = Array(try XCTUnwrap(row["gainData"] as? String))
        XCTAssertEqual(hex.count, 2 * 148)
        guard hex.count.isMultiple(of: 2) else { return }
        let payload = try Data(stride(from: 0, to: hex.count, by: 2).map {
            try XCTUnwrap(UInt8(String(hex[$0...($0 + 1)]), radix: 16))
        })
        let grid = try XCTUnwrap(NativeHealGainGrid(data: payload))
        let first = grid.gain(atRawPixel: .init(128, 112))
        XCTAssertEqual([first.x.bitPattern, first.y.bitPattern, first.z.bitPattern],
                       [0x3f851d4b, 0x3f8f7876, 0x3f99b644])
        let inside = grid.gain(atRawPixel: .init(156, 134))
        XCTAssertEqual([inside.x.bitPattern, inside.y.bitPattern, inside.z.bitPattern],
                       [0x3f851b04, 0x3f8f747a, 0x3f99c78a])
    }

    func testAsymmetricRawLatticeInterpolatesAndClampsEachAxis() throws {
        let grid = try XCTUnwrap(NativeHealGainGrid(data: makeGrid()))
        XCTAssertEqual(grid.gain(atRawPixel: .init(11, 26)), .init(8, 9, 10))
        XCTAssertEqual(grid.gain(atRawPixel: .init(14, 28)), .init(13, 14, 15))
        XCTAssertEqual(grid.gain(atRawPixel: .init(-40, 80)), .init(9, 10, 11))
        XCTAssertEqual(grid.gain(atRawPixel: .init(120, -3)), .init(5, 6, 7))
        XCTAssertEqual(grid.gain(atRawPixel: .init(18, 37)), .init(13, 14, 15))
    }

    func testGridIsSampledAtUnshiftedRawDestinationBeforeSourceOpacity() throws {
        let grid = try XCTUnwrap(NativeHealGainGrid(data: makeGrid(x: 1, y: 1, stepX: 2, stepY: 2)))
        let width = 5, height = 4, destination = 2 * width + 2
        var base = [Float](repeating: -9, count: width * height * 3)
        base.replaceSubrange(0..<3, with: [2, 4, 8])
        base.replaceSubrange(destination * 3..<(destination + 1) * 3, with: [8, -4, 2])
        var mask = [UInt8](repeating: 0, count: width * height)
        mask[destination] = 255
        let blended = NativeSimpleClone.apply(base: base, coverage: mask, width: width, height: height,
            rgbRowStride: width * 3, maskRowStride: width, source: .init(x: 0, y: 0), destination: .init(x: 4, y: 4),
            scale: 0.5, opacity: 0.5, healGain: grid)
        var expected = base
        expected.replaceSubrange(destination * 3..<(destination + 1) * 3, with: [17, 26, 61])
        XCTAssertEqual(blended, expected)
    }

    func testReaderAcceptsPaddedHeaderAndRejectsMalformedGrid() {
        let grid = makeGrid()
        XCTAssertNotNil(NativeHealGainGrid(data: grid))
        XCTAssertNil(NativeHealGainGrid(data: grid.dropLast()))
        XCTAssertNil(NativeHealGainGrid(data: grid + Data([0])))
        for (offset, invalid): (Int, UInt32) in [(0, 2), (8, 1), (12, 0), (16, .max), (28, 0), (32, 3), (36, 32),
                                                   (20, UInt32(Int32.max)), (44, Float.infinity.bitPattern)] {
            var corrupt = grid
            corrupt.replaceSubrange(offset..<offset + 4, with: word(invalid))
            XCTAssertNil(NativeHealGainGrid(data: corrupt), "Invalid field at byte \(offset)")
        }
    }

    private func makeGrid(x: UInt32 = 10, y: UInt32 = 20, stepX: UInt32 = 4, stepY: UInt32 = 8) -> Data {
        let values: [Float] = [1, 2, 3, 5, 6, 7, 9, 10, 11, 13, 14, 15]
        return ([1, 0, 2, stepX, stepY, x, y, 2, 2, 44, 0] + values.map(\.bitPattern))
            .reduce(into: Data()) { $0.append(word($1)) }
    }

    private func word(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
}
