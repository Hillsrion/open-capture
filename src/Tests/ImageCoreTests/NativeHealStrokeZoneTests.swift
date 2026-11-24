import Foundation
import XCTest
@testable import ImageCore

final class NativeHealStrokeZoneTests: XCTestCase {
    private let baseID = UUID(uuidString: "66666666-6666-4666-8666-666666666666")!
    private let freshID = UUID(uuidString: "77777777-7777-4777-8777-777777777777")!

    func testBothDrawBuffersAndEveryResultingZoneCellMatchCapturedStrokes() throws {
        let cases: [(String, String, UUID, Int, UInt32, Int, Int, Float, Float, Float, String, [Int])] = [
            ("base", "append-fitted", baseID, 1, 8, 184, 156, 22, 25, 100, "append", [160, 132, 52, 52]),
            ("append-fitted", "extend-fitted", baseID, 0, 12, 178, 149, 9, 50, 67, "extend", [168, 140, 20, 20]),
            ("first", "second-fitted", freshID, 1, 23, 184, 156, 22, 25, 100, "append", [160, 132, 52, 52])
        ]
        for (before, after, id, ordinal, seed, x, y, size, hardness, opacity, replayName, rect) in cases {
            let b = try NativeHealArchiveTests.read("stroke-heal-\(before)")
            let a = try NativeHealArchiveTests.read("stroke-heal-\(after)")
            let input = try b.coveredDrawingRaster(for: id)
            let dab = NativeCoverBrushDab(x: Float(x), y: Float(y), size: size, hardness: hardness, opacity: opacity, flow: 100)
            let drawn = try dab.applying(to: input, seed: seed)
            XCTAssertTrue(drawn == (try a.coveredDrawingRaster(for: id)), "Gray8 \(after)")

            let replay = try NativeCoverBrushDab.zoneReplay([dab], on: input, maximumPixels: drawn.pixels.count)
            let replayURL = try XCTUnwrap(Bundle.module.url(forResource: "stroke-heal-\(replayName)",
                withExtension: "gray", subdirectory: "NativeHealArchive"))
            let bytes = (0..<rect[3]).flatMap { row in (0..<rect[2]).map { col in
                replay.pixel(x: rect[0] + col, y: rect[1] + row)
            }}
            XCTAssertEqual(Data(bytes), try Data(contentsOf: replayURL), "Replay \(after)")
            let expected = try XCTUnwrap(a.storedRepairZoneMap(for: id))
            let actual = try NativeRepairZoneAuthoring.paint(drawing: drawn, previous: b.storedRepairZoneMap(for: id),
                replay: replay, arrowCount: 2, selected: ordinal)
            XCTAssertEqual(actual.keptOrdinals, [0, 1])
            XCTAssertEqual(actual.zone.boxes, expected.boxes, after)
            let differences = (0..<actual.zone.rows).flatMap { cy in
                (0..<actual.zone.columns).compactMap { cx -> String? in
                    let new = actual.zone.cell(x: cx, y: cy), captured = expected.cell(x: cx, y: cy)
                    return new == captured ? nil : "(\(cx),\(cy)): \(new) vs \(captured)"
                }
            }
            XCTAssertTrue(differences.isEmpty, "\(after): \(differences.count) differences; \(differences.prefix(4))")
        }
    }

    func testAZoneLaneUsesCommittedCoverageNotPriorDrawingOrDitherDelta() {
        let full = NativeRepairStoredZone.Cell(ids: .init(0, 10000, 0, 0), first: .init(repeating: 255), second: .zero)
        let cell = NativeRepairZoneAuthoring.blend(full, into: 10001, amount: .init(repeating: 256),
                                                  drawing: .init(repeating: 512))
        XCTAssertEqual(cell.ids, .init(0, 10000, 10001, 0))
        XCTAssertEqual(cell.first, .init(repeating: 128))
        XCTAssertEqual(cell.second, .init(repeating: 127))
    }
}
