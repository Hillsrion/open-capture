import Foundation
import XCTest
@testable import ImageCore

final class NativeHealDeleteTests: XCTestCase {
    private let id = NativeHealArchiveTests.multiple

    func testDeletingEveryOrdinalMatchesOriginalDrawingWeightsAndVectors() throws {
        for (base, kind, count) in [("disjoint-heal", "disjoint", 2), ("delete-heal-overlap-base", "overlap", 2),
                                    ("delete-heal-triple-base", "triple", 3)] {
            let source = try NativeHealArchiveTests.read(base)
            XCTAssertFalse(try XCTUnwrap(source.coverMetadata(for: id)).cachedGains.isEmpty)
            for ordinal in 0..<count {
                let name = "delete-heal-\(kind)-\(ordinal)"
                let expected = try NativeHealArchiveTests.read(name)
                let actual = try source.editingCoverArrows(for: id, .delete(index: ordinal))
                let actualCover = try XCTUnwrap(actual.coverMetadata(for: id))
                let wanted = try XCTUnwrap(expected.coverMetadata(for: id))
                XCTAssertEqual(actualCover, wanted, name)
                XCTAssertTrue(actualCover.cachedGains.isEmpty, name)
                try assertDrawingMatches(actual, expected, name)
                let actualZone = try XCTUnwrap(actual.storedRepairZoneMap(for: id))
                let expectedZone = try XCTUnwrap(expected.storedRepairZoneMap(for: id))
                XCTAssertEqual(actualZone.boxes, expectedZone.boxes, name)
                XCTAssertTrue(actualZone.tiles == expectedZone.tiles, name)
                XCTAssertTrue(try NativeMaskAsset(archive: actual, id: id).nativeRepair?.isRenderable == true, name)
            }
        }
    }

    func testDeletingAnEmptyArrowAndDeletingTheOnlyOccupiedBoxMatchOriginal() throws {
        let source = try NativeHealArchiveTests.read("stroke-heal-overwritten")
        let id = try XCTUnwrap(source.masks.first?.id)
        for (ordinal, name) in [(0, "delete-heal-empty-box"), (2, "delete-heal-all-boxes-empty")] {
            let original = try NativeHealArchiveTests.read(name)
            let actual = try source.editingCoverArrows(for: id, .delete(index: ordinal))
            let emitted = try NativeMaskAsset(archive: actual, id: id)
            let expected = try NativeMaskAsset(archive: original, id: id)
            XCTAssertEqual(emitted.coverMetadata, expected.coverMetadata, name)
            XCTAssertTrue(emitted.raster == expected.raster, name)
            let map = try XCTUnwrap(emitted.archive.storedRepairZoneMap(for: id))
            let originalMap = try XCTUnwrap(expected.archive.storedRepairZoneMap(for: id))
            XCTAssertEqual(map.boxes, originalMap.boxes, name)
            XCTAssertTrue(map.tiles == originalMap.tiles, name)
            if ordinal == 2 {
                XCTAssertTrue(map.boxes.allSatisfy { $0 == .zero })
                XCTAssertNil(emitted.data.range(of: Data("ZoneBlk".utf8)))
                let other = try NativeHealArchiveTests.read("disjoint-heal")
                let mergedID = UUID()
                let merged = try other.importingMask(from: emitted.archive, id: id, makeUUID: { mergedID })
                XCTAssertEqual(try merged.archive.storedRepairZoneMap(for: mergedID)?.boxes, map.boxes)
            }
        }
    }

    func testLastDeletionKeepsNativeDrawingResidueButDropsZoneMapWithoutTouchingSibling() throws {
        let source = try NativeHealArchiveTests.read("delete-heal-overlap-0")
        let expected = try NativeHealArchiveTests.read("delete-heal-last")
        let siblingID = NativeHealArchiveTests.first
        let pack = try source.importingMask(from: source, id: id, makeUUID: { siblingID }).archive
        let sibling = try NativeMaskAsset(archive: pack, id: siblingID)
        let actual = try pack.editingCoverArrows(for: id, .delete(index: 0))
        let cover = try XCTUnwrap(actual.coverMetadata(for: id))
        XCTAssertEqual(cover, try expected.coverMetadata(for: id))
        XCTAssertEqual(cover.type, 2)
        XCTAssertTrue(cover.arrows.isEmpty)
        XCTAssertNil(try actual.storedRepairZoneMap(for: id))
        XCTAssertTrue(try actual.coveredDrawingRaster(for: id).pixels.contains { $0 != 0 })
        try assertDrawingMatches(actual, expected, "last")
        XCTAssertEqual(try NativeMaskAsset(archive: actual, id: siblingID), sibling)
    }

    private func assertDrawingMatches(_ actual: NativeMaskArchive, _ expected: NativeMaskArchive, _ name: String) throws {
        let a = try actual.coveredDrawingRaster(for: id), e = try expected.coveredDrawingRaster(for: id)
        let differences = a.pixels.indices.filter { a.pixels[$0] != e.pixels[$0] }
        XCTAssertTrue(differences.isEmpty, "\(name): \(differences.count) different Gray8 pixels, first: "
            + differences.prefix(8).map { "\($0 % a.width),\($0 / a.width): \(a.pixels[$0]) != \(e.pixels[$0])" }.joined(separator: "; "))
    }
}
