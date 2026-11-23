import Foundation
import XCTest
@testable import ImageCore

final class NativeHealArchiveTests: XCTestCase {
    static let first = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    static let second = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!

    static func read(_ name: String) throws -> NativeMaskArchive {
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "comask",
                                                      subdirectory: "NativeHealArchive"))
        return try NativeMaskArchive(data: Data(contentsOf: fixture))
    }

    func testOriginalSaveAndReopenKeepZoneSeparateFromDrawingAndCache() throws {
        let id = Self.first
        let original = try Self.read("analysed-heal")
        let reopened = try Self.read("reopened-heal")
        let moved = try Self.read("moved-heal")
        let cover = try XCTUnwrap(original.coverMetadata(for: id))
        XCTAssertEqual(cover.arrowCount, 1)
        XCTAssertTrue(cover.hasZoneMap)
        XCTAssertEqual(Array(cover.cachedGains.keys), [0])
        XCTAssertEqual(cover.cachedGains[0]?.count, 148)
        let owned = try NativeMaskAsset(archive: original, id: id)
        XCTAssertEqual(owned.coverMetadata, cover)
        XCTAssertEqual(owned.raster.pixels.filter { $0 == 255 }.count, 4096)
        XCTAssertEqual(try XCTUnwrap(owned.archive.storedRepairZone(for: id)).storedBounds, [128, 192, 112, 176])
        for archive in [reopened, moved] {
            XCTAssertEqual(try archive.coverMetadata(for: id)?.cachedGains, [:])
            XCTAssertEqual(try archive.storedRepairZone(for: id)?.storedBounds, [128, 192, 112, 176])
            XCTAssertEqual(try archive.coveredDrawingRaster(for: id), owned.raster)
        }
        XCTAssertEqual(try reopened.coverMetadata(for: id)?.arrows, cover.arrows)
        XCTAssertEqual(try moved.coverMetadata(for: id)?.arrows[0].sourceX, 37)

        XCTAssertEqual(try original.settingCoverArrows(cover.arrows, for: id).serialized(), original.serialized())
        XCTAssertThrowsError(try original.editingCoverArrows(for: id, .clear))
        XCTAssertThrowsError(try original.clearingCoverDrawing(for: id))
    }

    func testImportAndCloneRebaseRootAndTileIndicesIndependently() throws {
        let first = Self.first, second = Self.second
        let pair = try Self.read("paired-heal")
        XCTAssertEqual(pair.masks.map(\.id), [first, second])
        let a = try NativeMaskAsset(archive: pair, id: first)
        let b = try NativeMaskAsset(archive: pair, id: second)
        XCTAssertEqual(try b.archive.coverMetadata(for: second)?.maskIndex, 0)
        let oldZone = try XCTUnwrap(b.archive.storedRepairZone(for: second))
        XCTAssertEqual(oldZone.storedBounds, [204, 220, 84, 100])
        XCTAssertEqual(oldZone.renderWeight(x: 211, y: 92), 255)
        XCTAssertEqual(oldZone.renderWeight(x: 160, y: 144), 0)

        let newID = UUID()
        let imported = try b.archive.importingMask(from: pair, id: first, makeUUID: { newID })
        XCTAssertEqual(imported.idMap, [first: newID])
        XCTAssertEqual(imported.archive.masks.map(\.id), [second, newID])
        XCTAssertEqual(try imported.archive.coverMetadata(for: newID)?.maskIndex, 1)
        XCTAssertEqual(try imported.archive.coverMetadata(for: newID)?.cachedGains, a.coverMetadata?.cachedGains)
        XCTAssertEqual(try imported.archive.storedRepairZone(for: newID)?.storedBounds, [128, 192, 112, 176])
        XCTAssertEqual(try imported.archive.coveredDrawingRaster(for: newID), a.raster)
        XCTAssertEqual(try NativeMaskAsset(archive: imported.archive, id: second), b)

        let clone = try pair.cloningMasks([second], preservingMaskIDs: [first], makeUUID: { newID })
        XCTAssertEqual(try clone.archive.coverMetadata(for: newID)?.maskIndex, 0)
        XCTAssertEqual(try clone.archive.storedRepairZone(for: newID)?.storedBounds, oldZone.storedBounds)
        XCTAssertEqual(try clone.archive.coveredDrawingRaster(for: newID), b.raster)
        XCTAssertEqual(try NativeMaskAsset(archive: clone.archive, id: first), a)
    }

    func testBadZoneReferencesOrCellsAreNotRegeneratedFromGray8() throws {
        let original = try Self.read("analysed-heal")
        // Exercise malformed absolute references, bad BBox and unsupported
        // cell grammar without changing the native framing or Gray8 data.
        let markers: [([UInt8], Int)] = [
            (Array("Map".utf8) + [0, 0, 4, 8, 9, 0, 0], 9),
            (Array("BBox".utf8) + [0, 0x22, 16, 128, 0, 0, 0], 7),
            ([0x48, 0x10, 0x27, 0x08], 0)
        ]
        for (marker, offset) in markers {
            var corrupt = original.serialized()
            let start = try XCTUnwrap(corrupt.range(of: Data(marker))).lowerBound
            corrupt[start + offset] = 0xfe
            let archive = try NativeMaskArchive(data: corrupt)
            XCTAssertEqual(try archive.coveredDrawingRaster(for: Self.first),
                           try original.coveredDrawingRaster(for: Self.first))
            XCTAssertThrowsError(try NativeMaskAsset(archive: archive, id: Self.first))
        }
    }

    func testMovingOnlyAnalysedHealSourceMatchesNativeInBothModes() throws {
        let id = Self.first
        let original = try Self.read("analysed-heal")
        let expected = try NativeMaskAsset(archive: Self.read("moved-heal"), id: id)
        for mode: NativeCoverArrowPlacementMode in [.mode0, .mode1] {
            let moved = try original.editingCoverArrows(for: id,
                .sourcePlacement(index: 0, source: .init(x: 37, y: 112), mode: mode))
            let result = try NativeMaskAsset(archive: moved, id: id)
            XCTAssertEqual(result.data, expected.data)
            XCTAssertEqual(result.coverMetadata?.cachedGains, [:])
            XCTAssertEqual(try moved.storedRepairZone(for: id)?.storedBounds, [128, 192, 112, 176])
            XCTAssertEqual(try moved.coveredDrawingRaster(for: id), expected.raster)
        }
        let unchanged = try original.editingCoverArrows(for: id,
            .sourcePlacement(index: 0, source: .init(x: 32, y: 112), mode: .mode0))
        XCTAssertEqual(unchanged.serialized(), original.serialized())
        XCTAssertThrowsError(try original.editingCoverArrows(for: id,
            .placement(index: 0, source: .init(x: 37, y: 112), destination: .init(x: 161, y: 144), mode: .mode0)))
        XCTAssertThrowsError(try original.editingCoverArrows(for: id,
            .sourcePlacement(index: 0, source: .init(x: .infinity, y: 112), mode: .mode1)))
    }
}
