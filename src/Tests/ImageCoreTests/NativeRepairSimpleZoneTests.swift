import Foundation
import XCTest
@testable import ImageCore

final class NativeRepairSimpleZoneTests: XCTestCase {
    func testOriginalRenderAndAnalysisWeightsIncludingCroppedHaloAndHole() throws {
        let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tools/NativeMaskReference/heal-zone-golden.ndjson")
        let rows = try String(contentsOf: golden, encoding: .utf8).split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        XCTAssertEqual(rows.count, 2)
        let filled = try XCTUnwrap(NativeRepairSimpleZone(drawing: drawing { bx, by in (1...2).contains(bx) && (1...2).contains(by) }))
        let reference = try XCTUnwrap(rows.first?["points"] as? [[NSNumber]])
        for point in reference {
            XCTAssertEqual(filled.renderWeight(x: point[0].intValue, y: point[1].intValue), point[2].floatValue)
        }
        XCTAssertEqual(filled.bounds.x, 4)
        XCTAssertEqual(filled.bounds.y, 4)
        XCTAssertEqual(filled.bounds.width, 8)
        XCTAssertEqual(filled.bounds.height, 8)

        let withHole = try XCTUnwrap(NativeRepairSimpleZone(drawing: drawing { bx, by in
            (1...3).contains(bx) && (1...2).contains(by) && !(bx == 2 && by == 1)
        }))
        let captured = try XCTUnwrap(rows.last?["gray8"] as? String)
        let ours = (4..<12).flatMap { y in (4..<16).map { withHole.analysisWeight(x: $0, y: y) } }
        XCTAssertEqual(ours.map { String(format: "%02x", $0) }.joined(), captured)
        XCTAssertEqual(withHole.analysisWeight(x: 3, y: 4), 0)
    }

    func testImageEdgeClampsGlobalRenderButNotCroppedAnalysis() throws {
        let width = 9, height = 7
        let filled = try XCTUnwrap(NativeRepairSimpleZone(drawing: .init(width: width, height: height,
            pixels: [UInt8](repeating: 255, count: width * height))))
        XCTAssertEqual(filled.bounds.width, width)
        XCTAssertEqual(filled.bounds.height, height)
        XCTAssertEqual(filled.analysisWeight(x: 0, y: 0), 143)
        XCTAssertEqual(filled.renderWeight(x: 0, y: 0), 255)
        XCTAssertTrue(filled.isFastInterior(x: 0, y: 0))
        XCTAssertFalse(filled.isFastInterior(x: -1, y: 0))
        XCTAssertNil(NativeRepairSimpleZone(drawing: .init(width: 2, height: 2, pixels: [0, 0, 0, 0])))
    }

    func testZoneBlendAveragesCorrectedSourceAndBackgroundBeforeOpacity() throws {
        let w = 20, h = 20
        let pixels: [UInt8] = (0..<(w * h)).map { i in
            (4..<12).contains(i % w) && (4..<12).contains(i / w) ? 197 : 0
        }
        let zone = try XCTUnwrap(NativeRepairSimpleZone(drawing: .init(width: w, height: h, pixels: pixels)))
        let gain = try XCTUnwrap(NativeHealGainGrid(origin: .zero, step: .init(repeating: 32),
            size: .init(repeating: 1), gains: [.init(repeating: 1.25)]))
        let base: [Float] = (0..<(w * h * 3)).map { i in i / 3 % w < 12 ? 0.1234567 : 0.9876543 }
        let rgb = try XCTUnwrap(NativeSimpleClone.apply(base: base, coverage: pixels, width: w, height: h,
            rgbRowStride: w * 3, maskRowStride: w, source: .init(x: 12, y: 4), destination: .init(x: 4, y: 4),
            scale: 1, opacity: 0.875, healGain: gain, zone: zone))
        XCTAssertEqual(rgb[(4 * w + 4) * 3].bitPattern, 0x3f0bc305) // Combined alpha would yield 0x3f0bc304.
        XCTAssertEqual(rgb[(4 * w + 3) * 3], base[(4 * w + 3) * 3])
    }

    private func drawing(_ block: (Int, Int) -> Bool) -> NativeMaskArchive.Raster {
        let width = 20
        let pixels: [UInt8] = (0..<(width * width)).map {
            let x = $0 % width, y = $0 / width
            return x % 4 == 2 && y % 4 == 1 && block(x / 4, y / 4) ? 1 : 0
        }
        return .init(width: width, height: width, pixels: pixels)
    }
}
