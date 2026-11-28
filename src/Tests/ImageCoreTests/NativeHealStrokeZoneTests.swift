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
            XCTAssertEqual(actual.boxes, expected.boxes, after)
            let differences = (0..<actual.rows).flatMap { cy in
                (0..<actual.columns).compactMap { cx -> String? in
                    let new = actual.cell(x: cx, y: cy), captured = expected.cell(x: cx, y: cy)
                    return new == captured ? nil : "(\(cx),\(cy)): \(new) vs \(captured)"
                }
            }
            XCTAssertTrue(differences.isEmpty, "\(after): \(differences.count) differences; \(differences.prefix(4))")

            let edit: NativeMaskArchive.ExplicitRepairStroke = ordinal == 0
                ? .extend(index: 0) : .append(source: .init(x: 250, y: 46), destination: .init(x: 184, y: 156))
            let saved = try b.paintingExplicitRepairStroke(for: id, samples: [
                .init(x: Int32(x), y: Int32(y), time: 0, size: size, hardness: hardness, opacity: opacity, flow: 100)
            ], seed: seed, edit: edit)
            let reopened = try XCTUnwrap(saved.storedRepairZoneMap(for: id))
            XCTAssertEqual(reopened.boxes, expected.boxes)
            XCTAssertTrue(reopened.tiles == expected.tiles)
            let cover = try XCTUnwrap(saved.coverMetadata(for: id))
            XCTAssertEqual(cover.arrows, try a.coverMetadata(for: id)?.arrows)
            XCTAssertTrue(cover.cachedGains.isEmpty)
            XCTAssertEqual(try saved.coveredDrawingRaster(for: id), drawn)
            guard case .zonedHeal? = try NativeMaskAsset(archive: saved, id: id).nativeRepair else {
                return XCTFail("Expected newly painted Heal to be renderable from the saved map")
            }
        }
    }

    func testFreshHealWritesItsFirstZoneAndDoesNotDisturbAnotherRoot() throws {
        let fresh = try NativeHealArchiveTests.read("stroke-heal-fresh")
        let base = try NativeHealArchiveTests.read("stroke-heal-base")
        let siblingID = NativeHealArchiveTests.first
        let joined = try fresh.importingMask(from: base, id: baseID, makeUUID: { siblingID }).archive
        let sibling = try NativeMaskAsset(archive: joined, id: siblingID)
        let painted = try joined.paintingExplicitRepairStroke(for: freshID, samples: [
            .init(x: 160, y: 144, time: 0, size: 22, hardness: 25, opacity: 100, flow: 100)
        ], seed: 20, edit: .append(source: .init(x: 32, y: 112), destination: .init(x: 160, y: 144)))
        let original = try NativeHealArchiveTests.read("stroke-heal-first")
        XCTAssertEqual(try painted.coverMetadata(for: freshID)?.arrows, try original.coverMetadata(for: freshID)?.arrows)
        XCTAssertEqual(try painted.coveredDrawingRaster(for: freshID), try original.coveredDrawingRaster(for: freshID))
        XCTAssertNotNil(try painted.storedRepairZone(for: freshID))
        XCTAssertEqual(try NativeMaskAsset(archive: painted, id: siblingID), sibling)
    }

    func testCompletelyCoveredArrowsKeepTheirNativeOrderAndEmptyBoxes() throws {
        let before = try NativeHealArchiveTests.read("stroke-heal-second-fitted")
        let expected = try NativeHealArchiveTests.read("stroke-heal-overwritten")
        let painted = try before.paintingExplicitRepairStroke(for: freshID, samples: [
            .init(x: 172, y: 150, time: 0, size: 100, hardness: 100, opacity: 100, flow: 100)
        ], seed: 28, edit: .append(source: .init(x: 50, y: 56), destination: .init(x: 172, y: 150)))
        let expectedZone = try XCTUnwrap(expected.storedRepairZoneMap(for: freshID))
        let actualZone = try XCTUnwrap(painted.storedRepairZoneMap(for: freshID))
        XCTAssertEqual(actualZone.boxes, [.zero, .zero, .init(120, 224, 100, 200)])
        XCTAssertEqual(actualZone.boxes, expectedZone.boxes)
        XCTAssertTrue(actualZone.tiles == expectedZone.tiles)
        XCTAssertEqual(try painted.coverMetadata(for: freshID)?.arrows, try expected.coverMetadata(for: freshID)?.arrows)
        XCTAssertEqual(try painted.coveredDrawingRaster(for: freshID), try expected.coveredDrawingRaster(for: freshID))
    }

    func testClearOfSavedHealMatchesOriginalWrapperWithAndWithoutOverlap() throws {
        let original = try NativeHealArchiveTests.read("stroke-heal-cleared")
        for mode in ["base", "append-fitted", "extend-fitted"] {
            let analysed = try NativeHealArchiveTests.read("stroke-heal-\(mode)")
            let cleared = try analysed.clearingCoverDrawing(for: baseID)
            XCTAssertEqual(cleared.serialized(), original.serialized(), mode)
            XCTAssertNil(try cleared.storedRepairZoneMap(for: baseID))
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
