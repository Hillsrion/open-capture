import Foundation
import XCTest
@testable import ImageCore

final class NativeZonedCloneArchiveTests: XCTestCase {
    static func read(_ name: String) throws -> NativeMaskArchive {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "comask",
                                                  subdirectory: "NativeCloneArchive"))
        return try NativeMaskArchive(data: Data(contentsOf: url))
    }

    func testOriginalSingleCloneUsesNoMapButSecondArrowCreatesWeightedZonesWithoutGains() throws {
        let single = try Self.read("single-clone-updated")
        let id = try XCTUnwrap(single.masks.first?.id)
        let initial = try XCTUnwrap(single.coverMetadata(for: id))
        XCTAssertEqual(initial.type, 1)
        XCTAssertEqual(initial.arrows.map(\.rawType), [1])
        XCTAssertNil(try single.storedRepairZoneMap(for: id))
        XCTAssertTrue(initial.cachedGains.isEmpty)

        let pairs: [(String, [SIMD4<Int32>])] = [
            ("disjoint-clone", [.init(128, 300, 112, 176), .init(256, 300, 124, 168)]),
            ("overlapping-clone", [.init(128, 208, 112, 180), .init(164, 208, 136, 180)])
        ]
        for (name, boxes) in pairs {
            let archive = try Self.read(name)
            let cover = try XCTUnwrap(archive.coverMetadata(for: id))
            XCTAssertEqual(cover.type, 1)
            XCTAssertEqual(cover.arrows.map(\.rawType), [1, 1])
            XCTAssertEqual(cover.arrows.first, initial.arrows.first)
            XCTAssertEqual(cover.arrows.map(\.options), [16, 0])
            XCTAssertTrue(cover.cachedGains.isEmpty)
            let zone = try XCTUnwrap(archive.storedRepairZoneMap(for: id))
            XCTAssertEqual(zone.boxes, boxes)
            XCTAssertTrue(zone.tiles.contains { tile in
                tile?.cells.contains { $0.ids[1] != 0 && $0.ids[2] != 0 } == true
            }, "Even the distant stroke has mixed weights on its soft edge after bootstrap")
        }
    }

    func testFirstAppendAndExtensionWriteNativeCloneGray8VectorsAndEveryZoneCell() throws {
        let fresh = try Self.read("clone-fresh")
        let freshID = try XCTUnwrap(fresh.masks.first?.id)
        let first = try fresh.paintingExplicitRepairStroke(for: freshID, samples: [
            .init(x: 160, y: 144, time: 0, size: 22, hardness: 25, opacity: 100, flow: 100)
        ], seed: 34, edit: .append(source: .init(x: 32, y: 112), destination: .init(x: 160, y: 144)))
        try assertMatches(first, "clone-first-painted")
        guard case .zonedClone? = try NativeMaskAsset(archive: first, id: freshID).nativeRepair
        else { return XCTFail("Brush-authored single Clone should use its native map") }

        let base = try Self.read("single-clone-updated")
        let id = try XCTUnwrap(base.masks.first?.id)
        for (x, y, seed, name) in [(276, 144, UInt32(6), "disjoint-clone"), (184, 156, 16, "overlapping-clone")] {
            let appended = try base.paintingExplicitRepairStroke(for: id, samples: [
                .init(x: Int32(x), y: Int32(y), time: 0, size: 22, hardness: 25, opacity: 100, flow: 100)
            ], seed: seed, edit: .append(source: .init(x: 250, y: 46), destination: .init(x: Float(x), y: Float(y))))
            try assertMatches(appended, name)
            if name == "overlapping-clone" {
                let extended = try appended.paintingExplicitRepairStroke(for: id, samples: [
                    .init(x: 178, y: 149, time: 0, size: 9, hardness: 50, opacity: 67, flow: 100)
                ], seed: 20, edit: .extend(index: 0))
                try assertMatches(extended, "clone-extended")
                XCTAssertTrue(try extended.coveredDrawingRaster(for: id) == appended.coveredDrawingRaster(for: id))
                XCTAssertNotEqual(extended.serialized(), appended.serialized(), "An unchanged drawing can still change weights")
            }
        }
    }

    func testMoveDeleteAndClearCloneMatchTheOriginalArchives() throws {
        let archive = try Self.read("overlapping-clone")
        let id = try XCTUnwrap(archive.masks.first?.id)
        let source = NativeCoverArrow.Point(x: 202, y: 144)
        for (mode, name) in [(NativeCoverArrowPlacementMode.mode0, "clone-source-commit"), (.mode1, "clone-source-preview")] {
            try assertMatches(archive.editingCoverArrows(for: id, .sourcePlacement(index: 1, source: source, mode: mode)), name)
        }
        for (ordinal, name) in [(0, "clone-delete-first"), (1, "clone-delete-second")] {
            let deleted = try archive.editingCoverArrows(for: id, .delete(index: ordinal))
            try assertMatches(deleted, name)
            guard case .zonedClone? = try NativeMaskAsset(archive: deleted, id: id).nativeRepair
            else { return XCTFail("A surviving Clone retains its weighted map") }
        }
        XCTAssertEqual(try archive.clearingCoverDrawing(for: id).serialized(), try Self.read("clone-cleared").serialized())
    }

    private func assertMatches(_ actual: NativeMaskArchive, _ filename: String, line: UInt = #line) throws {
        let original = try Self.read(filename)
        let id = try XCTUnwrap(original.masks.first?.id)
        XCTAssertEqual(try actual.coverMetadata(for: id), try original.coverMetadata(for: id), filename, line: line)
        XCTAssertTrue(try actual.coveredDrawingRaster(for: id) == original.coveredDrawingRaster(for: id), filename, line: line)
        let actualMap = try XCTUnwrap(actual.storedRepairZoneMap(for: id))
        let expected = try XCTUnwrap(original.storedRepairZoneMap(for: id))
        XCTAssertEqual(actualMap.boxes, expected.boxes, filename, line: line)
        XCTAssertTrue(actualMap.tiles == expected.tiles, filename, line: line)
    }
}
