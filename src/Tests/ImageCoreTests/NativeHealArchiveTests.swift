import CryptoKit
import Foundation
import XCTest
@testable import ImageCore

final class NativeHealArchiveTests: XCTestCase {
    static let first = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    static let second = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    static let multiple = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!

    static func read(_ name: String) throws -> NativeMaskArchive {
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "comask",
                                                      subdirectory: "NativeHealArchive"))
        return try NativeMaskArchive(data: Data(contentsOf: fixture))
    }

    func testConsecutiveAutomaticHealStrokesMatchNativeCoverageAndOwnership() throws {
        let id = UUID(uuidString: "A56CBE4C-45FB-4B89-8256-093B553864AD")!
        let empty = NativeMaskArchive.Raster(width: 320, height: 256, pixels: .init(repeating: 0, count: 320 * 256))
        var archive = try NativeMaskArchive.drawingMasks([.init(id: id, raster: empty)], coverType: 2)
        for (name, x, y, seed) in [("first-auto", Int32(168), Int32(152), UInt32(3)), ("second-auto", 186, 154, 8)] {
            let native = try Self.read("automatic-heal-\(name)")
            let arrow = try XCTUnwrap(native.coverMetadata(for: id)?.arrows.last)
            archive = try archive.paintingExplicitRepairStroke(for: id, samples: [
                .init(x: x, y: y, time: 100, size: 22, hardness: 50, opacity: 100, flow: 100)
            ], seed: seed, edit: .autoAppend(source: .init(xBits: arrow.sourceXBits, yBits: arrow.sourceYBits),
                                            destination: .init(xBits: arrow.destinationXBits, yBits: arrow.destinationYBits)))
            XCTAssertEqual(try archive.coverMetadata(for: id)?.arrows, try native.coverMetadata(for: id)?.arrows)
            XCTAssertEqual(try archive.coveredDrawingRaster(for: id), try native.coveredDrawingRaster(for: id))
            let actual = try XCTUnwrap(archive.storedRepairZoneMap(for: id))
            let expected = try XCTUnwrap(native.storedRepairZoneMap(for: id))
            XCTAssertEqual(actual.boxes, expected.boxes)
            XCTAssertTrue(actual.tiles == expected.tiles, "Ownership differs after \(name)")
        }
    }

    func testEditingSavedAutomaticHealMatchesNativeArchives() throws {
        let id = UUID(uuidString: "A56CBE4C-45FB-4B89-8256-093B553864AD")!
        let base = try Self.read("automatic-heal-second-auto")
        let edits: [(String, NativeCoverArrowEdit)] = [
            ("source1", .sourcePlacement(index: 0, source: .init(x: 215, y: 51), mode: .mode1)),
            ("dest0", .destinationPlacement(index: 0, destination: .init(x: 178, y: 158), mode: .mode0)),
            ("delete", .delete(index: 0))
        ]
        for (name, edit) in edits {
            let result = try NativeMaskAsset(archive: base.editingCoverArrows(for: id, edit), id: id)
            let native = try NativeMaskAsset(archive: Self.read("automatic-heal-\(name)"), id: id)
            XCTAssertEqual(result.data, native.data, name)
        }
        let erased = try base.erasingExplicitRepairStroke(for: id, samples: [
            .init(x: 170, y: 154, time: 100, size: 8, hardness: 50, opacity: 100, flow: 100)
        ], seed: 29)
        let actual = try NativeMaskAsset(archive: erased, id: id)
        XCTAssertEqual(actual.data, try NativeMaskAsset(archive: Self.read("automatic-heal-erase"), id: id).data)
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
        // A placement that moves the destination is accepted (measured,
        // heal-destination-move-dng): the zone map stays and the cached
        // gains clear; no re-analysis happens inside the archive edit.
        let moved = try original.editingCoverArrows(for: id,
            .placement(index: 0, source: .init(x: 37, y: 112), destination: .init(x: 161, y: 144), mode: .mode0))
        let movedCover = try NativeMaskAsset(archive: moved, id: id)
        XCTAssertEqual(movedCover.coverMetadata?.cachedGains, [:])
        XCTAssertEqual(try moved.storedRepairZone(for: id)?.storedBounds, [128, 192, 112, 176])
        XCTAssertEqual(try moved.coveredDrawingRaster(for: id), expected.raster)
        XCTAssertThrowsError(try original.editingCoverArrows(for: id,
            .sourcePlacement(index: 0, source: .init(x: .infinity, y: 112), mode: .mode1)))
        XCTAssertThrowsError(try original.editingCoverArrows(for: id,
            .destinationPlacement(index: 0, destination: .init(x: .infinity, y: 144), mode: .mode0)))
    }

    func testMovingOnlyAnalysedHealDestinationMatchesNativeInBothModes() throws {
        // The original's own archives from heal-destination-move-dng move 0:
        // arrow 1 (source (250,46), destination (184,156)) moves its
        // destination to (168,148) without re-analysis.
        let id = Self.multiple
        for edge in 0...1 {
            let original = try Self.read("heal-destination-base-\(edge)")
            for (mode, fixture): (NativeCoverArrowPlacementMode, String) in
                [(.mode0, "heal-destination-moved-\(edge)"), (.mode1, "heal-destination-preview-\(edge)")] {
                let moved = try original.editingCoverArrows(for: id,
                    .destinationPlacement(index: 1, destination: .init(x: 168, y: 148), mode: mode))
                let expected = try NativeMaskAsset(archive: Self.read(fixture), id: id)
                let result = try NativeMaskAsset(archive: moved, id: id)
                XCTAssertEqual(result.data, expected.data)
                XCTAssertEqual(result.coverMetadata?.cachedGains, [:])
                XCTAssertEqual(result.coverMetadata?.arrows.map(\.options), mode == .mode1 ? [20, 16] : [16, 16])
                // The source never follows, and the drawing does not move.
                XCTAssertEqual(result.coverMetadata?.arrows[1].sourceX, 250)
                XCTAssertEqual(result.coverMetadata?.arrows[1].sourceY, 46)
                XCTAssertEqual(result.coverMetadata?.arrows[1].destinationX, 168)
                XCTAssertEqual(result.coverMetadata?.arrows[1].destinationY, 148)
                XCTAssertEqual(try moved.storedRepairZoneMap(for: id)?.boxes,
                               [.init(128, 192, 112, 176), .init(164, 208, 136, 180)])
                XCTAssertEqual(try moved.coveredDrawingRaster(for: id), expected.raster)
            }
            // The measured placement stores an out-of-image destination
            // verbatim: (350, 300) beyond the 320x256 fixture is accepted in
            // both modes without clamping (heal-destination-move-dng move 4).
            let originalEdge = try Self.read("heal-destination-base-\(edge)")
            for mode in [NativeCoverArrowPlacementMode.mode0, .mode1] {
                let outside = try originalEdge.editingCoverArrows(for: id,
                    .destinationPlacement(index: 1, destination: .init(x: 350, y: 300), mode: mode))
                let arrows = try XCTUnwrap(try outside.coverMetadata(for: id)?.arrows)
                XCTAssertEqual(arrows[1].destinationX, 350)
                XCTAssertEqual(arrows[1].destinationY, 300)
                XCTAssertEqual(arrows[1].sourceX, 250)
                XCTAssertEqual(arrows[1].sourceY, 46)
            }
        }
    }

    func testMovingOnlyZonedCloneDestinationMatchesNativeInBothModes() throws {
        // The original's own archives from clone-destination-move-dng move 0:
        // the disjoint two-arrow Clone (arrow 1 source (250,46), destination
        // (276,144)) moves its destination to (168,148) without re-analysis.
        for edge in 0...1 {
            let original = try Self.read("clone-destination-base-\(edge)")
            let id = try XCTUnwrap(original.masks.first?.id)
            let baseBoxes = try original.storedRepairZoneMap(for: id)?.boxes
            for (mode, fixture): (NativeCoverArrowPlacementMode, String) in
                [(.mode0, "clone-destination-moved-\(edge)"), (.mode1, "clone-destination-preview-\(edge)")] {
                let moved = try original.editingCoverArrows(for: id,
                    .destinationPlacement(index: 1, destination: .init(x: 168, y: 148), mode: mode))
                let expected = try NativeMaskAsset(archive: Self.read(fixture), id: id)
                let result = try NativeMaskAsset(archive: moved, id: id)
                XCTAssertEqual(result.data, expected.data)
                XCTAssertEqual(result.coverMetadata?.cachedGains, [:])
                XCTAssertEqual(result.coverMetadata?.arrows.map(\.options), mode == .mode1 ? [20, 16] : [16, 16])
                // The measured contract holds for Clone: the source never
                // follows and the drawing and zone boxes do not move.
                XCTAssertEqual(result.coverMetadata?.arrows[1].sourceX, 250)
                XCTAssertEqual(result.coverMetadata?.arrows[1].sourceY, 46)
                XCTAssertEqual(result.coverMetadata?.arrows[1].destinationX, 168)
                XCTAssertEqual(result.coverMetadata?.arrows[1].destinationY, 148)
                XCTAssertEqual(try moved.storedRepairZoneMap(for: id)?.boxes, baseBoxes)
                XCTAssertEqual(try moved.coveredDrawingRaster(for: id), expected.raster)
            }
        }
    }

    func testNativeOverlappingAndDisjointZonesRetainIDsWeightsAndClippedTiles() throws {
        let id = Self.multiple
        let disjoint = try Self.read("disjoint-heal")
        let overlap = try Self.read("overlapping-heal")
        let reopened = try Self.read("reopened-overlapping-heal")
        let separate = try XCTUnwrap(disjoint.storedRepairZoneMap(for: id))
        XCTAssertEqual(separate.boxes, [.init(128, 192, 112, 176), .init(256, 300, 124, 168)])
        XCTAssertEqual(separate.tiles[1]?.columns, 16)
        XCTAssertEqual(separate.tiles[1]?.cells.count, 16 * 64)
        XCTAssertEqual(separate.cell(x: 69, y: 36).weights(for: 10001), .init(repeating: 255))
        XCTAssertEqual(separate.cell(x: 63, y: 36).weights(for: 10001), .zero)

        let map = try XCTUnwrap(overlap.storedRepairZoneMap(for: id))
        XCTAssertEqual(map.boxes, [.init(128, 192, 112, 176), .init(164, 208, 136, 180)])
        XCTAssertNil(map.tiles[1])
        let shared = map.cell(x: 44, y: 36)
        XCTAssertEqual(shared.weights(for: 10000), .init(195, 175, 159, 128))
        XCTAssertEqual(shared.weights(for: 10001), .init(60, 80, 96, 127))
        XCTAssertEqual(shared.weights(for: 0), .zero)
        XCTAssertEqual(try reopened.storedRepairZoneMap(for: id)?.cell(x: 44, y: 36), shared)
        XCTAssertEqual(try reopened.coverMetadata(for: id)?.cachedGains, [:])

        let owned = try NativeMaskAsset(archive: overlap, id: id)
        XCTAssertEqual(owned.coverMetadata?.cachedGains.keys.sorted(), [0, 1])
        XCTAssertEqual(try reopened.coveredDrawingRaster(for: id), owned.raster)
        let target = try Self.read("analysed-heal")
        let importedID = UUID()
        let imported = try target.importingMask(from: overlap, id: id, makeUUID: { importedID }).archive
        XCTAssertEqual(try imported.coverMetadata(for: importedID)?.maskIndex, 1)
        XCTAssertEqual(try imported.storedRepairZoneMap(for: importedID)?.cell(x: 44, y: 36), shared)
        XCTAssertEqual(try imported.coveredDrawingRaster(for: importedID), owned.raster)
        XCTAssertEqual(try imported.coverMetadata(for: importedID)?.cachedGains, owned.coverMetadata?.cachedGains)
        XCTAssertEqual(try imported.storedRepairZoneMap(for: Self.first)?.boxes.first, .init(128, 192, 112, 176))
    }

    func testMovingSecondHealSourceMatchesOriginalPreviewAndCommit() throws {
        let id = Self.multiple, original = try Self.read("overlapping-heal")
        for (mode, fixture): (NativeCoverArrowPlacementMode, String) in
            [(.mode0, "moved-overlapping-heal"), (.mode1, "preview-overlapping-heal")] {
            let moved = try original.editingCoverArrows(for: id,
                .sourcePlacement(index: 1, source: .init(x: 238, y: 46), mode: mode))
            let expected = try NativeMaskAsset(archive: Self.read(fixture), id: id)
            let result = try NativeMaskAsset(archive: moved, id: id)
            XCTAssertEqual(result.data, expected.data)
            XCTAssertEqual(result.coverMetadata?.cachedGains, [:])
            XCTAssertEqual(result.coverMetadata?.arrows.map(\.options), mode == .mode1 ? [20, 16] : [16, 16])
        }
    }

    func testZoneCellCodecReadsAllThreeContributorsAndRejectsInvalidWeights() throws {
        let input = Data([0, 0xf5, 0x34, 0x12, 0x10, 0x27, 0x11, 0x27, 0x12, 0x27,
            200, 128, 10, 255, 20, 127, 100, 0,
            0x06, 200, 128, 10, 255,
            0x04, 200, 128, 10, 255,
            0x14, 0, 0, 200, 128, 10, 255])
        let cells = try NativeRepairStoredZone.decodeTile(input, columns: 2, rows: 2, arrows: 3).cells
        XCTAssertEqual(cells[0].ids, .init(0x1234, 10000, 10001, 10002))
        XCTAssertEqual(cells[0].third, .init(35, 0, 145, 0))
        XCTAssertEqual(cells[1].second, .init(55, 127, 245, 0))
        XCTAssertEqual(cells[1].ids[3], 0)
        XCTAssertEqual(cells[2].weights(for: 10002), .init(55, 127, 245, 0))
        XCTAssertEqual(cells[3].weights(for: 0), .init(55, 127, 245, 0))
        var bad = input
        bad[14] = 100
        for bytes in [bad, input.dropLast(), input + Data([0])] {
            XCTAssertThrowsError(try NativeRepairStoredZone.decodeTile(bytes, columns: 2, rows: 2, arrows: 3))
        }
    }

    func testZoneEncoderReproducesOriginalFullClippedAndWeightedBlocks() throws {
        for (name, root, expected) in [
            ("analysed-heal", Self.first, ["3a92401e0b12a36ef312a7d3fb9281fc7b448d0dddddb9ff23f5e3d34f51a8bc", nil]),
            ("disjoint-heal", Self.multiple, ["3a92401e0b12a36ef312a7d3fb9281fc7b448d0dddddb9ff23f5e3d34f51a8bc",
                "4ff39ab7ab38e7c46af804f1cabb4e8ddc07a00e84fcc5ee65c54f4fa23f760e"]),
            ("overlapping-heal", Self.multiple, ["ad201fa6bf318f7d3d6bba9b552afb7555b6a789a01c8662019110d725b992ad", nil])
        ] as [(String, UUID, [String?])] {
            let zone = try XCTUnwrap(Self.read(name).storedRepairZoneMap(for: root))
            let hashes = zone.tiles.map { tile in
                tile.flatMap(NativeRepairStoredZone.encodeTile).map {
                    SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined()
                }
            }
            XCTAssertEqual(hashes, expected, name)
        }
        XCTAssertNil(NativeRepairStoredZone.encodeTile(.init(columns: 3, cells: Array(repeating: .blank, count: 6))))
    }

    func testZoneEncodingClearsAFormerForegroundResidualWithoutResettingCaches() throws {
        let data = Data([0, 0x75, 0x10, 0x27, 0x11, 0x27, 0x12, 0x27,
                         200, 128, 10, 255, 20, 127, 100, 0,
                         0, 4, 200, 128, 10, 255,
                         0x14, 0, 0, 200, 128, 10, 255])
        let tile = try NativeRepairStoredZone.decodeTile(data, columns: 2, rows: 2, arrows: 3)
        XCTAssertEqual(NativeRepairStoredZone.encodeTile(tile), data)
    }

    func testZonedHealNormalizesOnlyTheCentralCellsCandidates() throws {
        let tile = try NativeRepairStoredZone.decodeTile(Data([
            0, 0x75, 0x10, 0x27, 0x11, 0x27, 0x12, 0x27, 100, 100, 100, 100, 80, 80, 80, 80,
            0x48, 0x13, 0x27
        ]), columns: 2, rows: 1, arrows: 4)
        let zone = NativeRepairStoredZone(width: 8, height: 4, boxes: [], tiles: [tile])
        XCTAssertEqual(zone.renderWeight(id: 10000, x: 3, y: 1), 75)
        XCTAssertEqual(zone.renderWeight(id: 10003, x: 3, y: 1), 63.75)
        var used: [Int] = []
        let fill = try XCTUnwrap(NativeZonedRepairRenderOperation.fillColor(map: zone, x: 3, y: 1,
            background: .init(repeating: 10), source: { ordinal in
                used.append(ordinal)
                var channel = SIMD3<Float>.zero
                if ordinal < 3 { channel[ordinal] = 1 }
                return channel
            }))
        XCTAssertEqual(used, [0, 1, 2])
        XCTAssertEqual(fill[0], 100.0 / 255, accuracy: 1e-6)
        XCTAssertEqual(fill[1], 80.0 / 255, accuracy: 1e-6)
        XCTAssertEqual(fill[2], 75.0 / 255, accuracy: 1e-6)
    }
}
