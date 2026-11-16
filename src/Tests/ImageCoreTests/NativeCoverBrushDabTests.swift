import Foundation
import XCTest
@testable import ImageCore

final class NativeCoverBrushDabTests: XCTestCase {
    private typealias Raster = NativeMaskArchive.Raster
    private struct Capture: Decodable {
        let `case`: String?
        let edge: Int?
        let mode: Int?
        let partial: Bool?
        let brush: [Float]?
        let point: [Int]?
        let window: [Int]?
        let changed: Int?
        let gray8: String?
    }

    func testSeededNativeMode102MatchesEveryOriginalPixel() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tools/NativeMaskReference")
        let width = 128, height = 96
        for (fixture, count) in [("golden", 2), ("sweep", 28), ("blend", 4)] {
            let url = directory.appendingPathComponent("cover-brush-\(fixture).ndjson")
            let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
            XCTAssertEqual(lines.count, count + 1)
            for (i, line) in lines.dropFirst().enumerated() {
                let capture = try JSONDecoder().decode(Capture.self, from: Data(line.utf8))
                let p = try XCTUnwrap(capture.point), brush = try XCTUnwrap(capture.brush)
                let rect = try XCTUnwrap(capture.window), hex = try XCTUnwrap(capture.gray8)
                guard p.count == 2, brush.count == 4, rect.count == 4 else {
                    return XCTFail("Bad \(fixture) reference")
                }
                let name = "\(fixture)/\(capture.case ?? "?") edge \(capture.edge ?? -1)"
                XCTAssertEqual(capture.mode, 102, name)
                let mask: [UInt8] = (0..<(width * height)).map { index in
                    Self.initialCoverage(x: index % width, y: index / width,
                                         center: capture.partial == true ? p : nil)
                }
                var expected = mask
                var start = hex.startIndex
                for y in rect[1]..<(rect[1] + rect[3]) {
                    for x in rect[0]..<(rect[0] + rect[2]) {
                        let end = try XCTUnwrap(hex.index(start, offsetBy: 2, limitedBy: hex.endIndex))
                        let value = try XCTUnwrap(UInt8(hex[start..<end], radix: 16))
                        if (0..<width).contains(x), (0..<height).contains(y) {
                            expected[y * width + x] = value
                        } else {
                            XCTAssertEqual(value, 0, name)
                        }
                        start = end
                    }
                }
                XCTAssertEqual(start, hex.endIndex, name)
                let dab = NativeCoverBrushDab(x: Float(p[0]), y: Float(p[1]), size: brush[0],
                                              hardness: brush[1], opacity: brush[2], flow: brush[3])
                // The tool starts from a fresh process for each fixture.
                // Its fixed creation sequence uses revisions 5, 12, 19, ...
                let result = try dab.applying(to: .init(width: width, height: height, pixels: mask),
                                              seed: UInt32(5 + 7 * i))
                XCTAssertEqual(result.width, width, name); XCTAssertEqual(result.height, height, name)
                let mismatches = result.pixels.indices.filter { result.pixels[$0] != expected[$0] }
                let examples = mismatches.prefix(5).map { index in
                    "\(index % width),\(index / width): \(result.pixels[index]) != \(expected[index])"
                }
                XCTAssertTrue(mismatches.isEmpty,
                              "\(name): \(mismatches.count) mismatches, first \(examples)")
                XCTAssertEqual(zip(mask, result.pixels).filter { $0 != $1 }.count, capture.changed, name)
            }
        }
    }

    private static func initialCoverage(x: Int, y: Int, center: [Int]?) -> UInt8 {
        if (92..<100).contains(x), (44..<52).contains(y) { return 255 }
        guard let center else { return 0 }
        let dx = x - center[0], dy = y - center[1]
        guard abs(dx) <= 9, abs(dy) <= 9 else { return 0 }
        let pattern = (dx + 9) * 17 + (dy + 9) * 31
        return UInt8(1 + pattern % 254)
    }

    func testFractionalStampAndClippedOrOffImageCoordinates() throws {
        let mask = Raster(width: 7, height: 5, pixels: .init(repeating: 0, count: 35))
        let centered = NativeCoverBrushDab(x: 0, y: 0, size: 3, hardness: 100, opacity: 100, flow: 100)
        let shifted = NativeCoverBrushDab(x: 0.5, y: 0, size: 3, hardness: 100, opacity: 100, flow: 100)
        let offImage = NativeCoverBrushDab(x: -100, y: 0, size: 3, hardness: 100, opacity: 100, flow: 100)
        let first = try centered.applying(to: mask, seed: 1)
        let second = try shifted.applying(to: mask, seed: 1)
        XCTAssertEqual(first.pixels[0], 255)
        XCTAssertGreaterThan(second.pixels[8], first.pixels[8])
        XCTAssertEqual(try offImage.applying(to: mask, seed: 1).pixels, mask.pixels)
    }

    func testRejectsMalformedBufferAndNonFiniteParameters() throws {
        let valid = Raster(width: 1, height: 1, pixels: [0])
        let malformed = Raster(width: Int.max, height: Int.max, pixels: [])
        let dab = NativeCoverBrushDab(x: 0, y: 0, size: 3, hardness: 50, opacity: 100, flow: 100)
        let nonFinite = NativeCoverBrushDab(x: .infinity, y: 0, size: 3, hardness: 50, opacity: 100, flow: 100)
        let invalidHardness = NativeCoverBrushDab(x: 0, y: 0, size: 3, hardness: .nan, opacity: 100, flow: 100)
        XCTAssertThrowsError(try dab.applying(to: malformed, seed: 1))
        XCTAssertThrowsError(try dab.applying(to: valid, seed: 1, maximumPixels: 0))
        XCTAssertThrowsError(try nonFinite.applying(to: valid, seed: 1))
        XCTAssertThrowsError(try invalidHardness.applying(to: valid, seed: 1))
    }
}
