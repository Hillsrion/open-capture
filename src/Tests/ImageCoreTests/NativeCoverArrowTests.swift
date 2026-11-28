import Foundation
import XCTest
@testable import ImageCore

final class NativeCoverArrowTests: XCTestCase {
    private typealias Tree = NativeCoverMaskTests.Tree
    private let id = NativeCoverArrowFixture.id

    func testInsertMatchesOriginalFilledCloneAndHealArchivesByteForByte() throws {
        for type: UInt32 in [1, 2] {
            let original = try nativeInsertFixture(type: type, count: 1)
            let archive = try NativeMaskArchive(data: original)
            let result = try archive.editingCoverArrows(for: id, .insert(rawType: type,
                source: .init(x: 0.1875, y: 0.3125), destination: .init(x: 0.6875, y: 0.8125)))
            XCTAssertEqual(result.serialized(), try nativeInsertFixture(type: type, count: 2))
            XCTAssertEqual(archive.serialized(), original)
            XCTAssertEqual(try result.coveredDrawingRaster(for: id).pixels, [255, 255, 255, 255, 255, 255])
        }
    }

    func testInsertPreservesExplicitBitsAndRejectsUntypedOrUnsupportedAuthors() throws {
        let before = try NativeMaskArchive(data: NativeCoverArrowFixture.three)
        let source = NativeCoverArrow.Point(x: -0.0, y: 30.25)
        let destination = NativeCoverArrow.Point(x: 0.0, y: -1.25)
        let inserted = try before.editingCoverArrows(for: id, .insert(rawType: 0, source: source, destination: destination))
        let arrows = try XCTUnwrap(inserted.coverMetadata(for: id)?.arrows)
        XCTAssertEqual(Array(arrows.dropLast()), try before.coverMetadata(for: id)?.arrows)
        XCTAssertEqual(arrows.last?.sourceXBits, source.xBits)
        XCTAssertEqual(arrows.last?.destinationYBits, destination.yBits)
        XCTAssertEqual(arrows.last?.options, 0)

        let untyped = try NativeMaskArchive(data: NativeCoverArrowFixture.zero)
        XCTAssertThrowsError(try untyped.editingCoverArrows(for: id, .insert(rawType: 1, source: source, destination: destination)))
        XCTAssertThrowsError(try before.editingCoverArrows(for: id, .insert(rawType: 3, source: source, destination: destination)))
        XCTAssertThrowsError(try before.editingCoverArrows(for: id, .insert(rawType: 1,
            source: .init(x: .nan, y: 0), destination: destination)))
    }

    func testCoveredStrokeKeepsTheSharedPackAndNeverAddsAnArrowForUnchangedCoverage() throws {
        let before = try NativeMaskArchive(data: nativeInsertFixture(type: 1, count: 1))
        let other = UUID()
        let otherRaster = NativeMaskArchive.Raster(width: 3, height: 2, pixels: [31, 32, 33, 34, 35, 36])
        let packed = try before.settingDrawingMask(.init(id: other, raster: otherRaster))
        let source = NativeCoverArrow.Point(x: 1, y: 1), destination = NativeCoverArrow.Point(x: 2, y: 1)
        let original = try packed.coveredDrawingRaster(for: id)
        let unchanged = try packed.addingCoveredStroke(for: id, raster: original, rawType: 1,
                                                       source: source, destination: destination)
        XCTAssertEqual(unchanged.serialized(), packed.serialized())

        let stroke = NativeMaskArchive.Raster(width: 3, height: 2, pixels: [9, 8, 7, 255, 255, 255])
        let result = try packed.addingCoveredStroke(for: id, raster: stroke, rawType: 1,
                                                    source: source, destination: destination)
        XCTAssertEqual(try result.coveredDrawingRaster(for: id), stroke)
        XCTAssertEqual(try result.isolatingMask(other).serialized(), try packed.isolatingMask(other).serialized())
        XCTAssertEqual(try result.nameData(for: id), try packed.nameData(for: id))
        XCTAssertEqual(try result.compositionParameters(for: id), try packed.compositionParameters(for: id))
        let arrows = try XCTUnwrap(result.coverMetadata(for: id)?.arrows)
        XCTAssertEqual(Array(arrows.dropLast()), try packed.coverMetadata(for: id)?.arrows)
        XCTAssertEqual(arrows.last?.options, 0)
        XCTAssertEqual(arrows.last?.destinationX, 2)
        XCTAssertEqual(try packed.coveredDrawingRaster(for: id), original)
        XCTAssertThrowsError(try packed.raster(for: id))
        XCTAssertThrowsError(try packed.settingDrawingMask(.init(id: id, raster: stroke)))
        XCTAssertThrowsError(try packed.addingCoveredStroke(for: id, raster: otherRaster, rawType: 1,
                                                           source: source, destination: destination, maximumPixels: 5))
        let wrongGrid = NativeMaskArchive.Raster(width: 2, height: 3, pixels: otherRaster.pixels)
        XCTAssertThrowsError(try packed.addingCoveredStroke(for: id, raster: wrongGrid, rawType: 1,
                                                           source: source, destination: destination))
    }

    private func nativeInsertFixture(type: UInt32, count: Int) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "cover-\(type)-\(count)",
                                                  withExtension: "comask", subdirectory: "NativeCoverInsert"))
        return try Data(contentsOf: url)
    }

    func testOriginalOrderedVectorsAndTypeZeroAreOwnedWithoutPersistedRuntimeIDs() throws {
        for (data, type, arrowType, count, width, height, pixel) in NativeCoverArrowFixture.cases {
            let archive = try NativeMaskArchive(data: data)
            XCTAssertEqual(archive.serialized(), data)
            let cover = try XCTUnwrap(archive.coverMetadata(for: id))
            XCTAssertEqual(cover.type, type)
            XCTAssertEqual(cover.arrowCount, UInt32(count))
            XCTAssertEqual(cover.arrows.count, count)
            XCTAssertEqual(cover.arrows.map(\.rawType), Array(repeating: arrowType, count: count))
            XCTAssertTrue(cover.arrows.allSatisfy { $0.data.count == 24 && $0.options == 0 })
            let first = try XCTUnwrap(cover.arrows.first)
            XCTAssertEqual([first.sourceXBits, first.sourceYBits, first.destinationXBits, first.destinationYBits],
                           [0x3e000000, 0x3e800000, 0x3f400000, 0x3f600000])
            XCTAssertEqual(first.sourceX, 0.125); XCTAssertEqual(first.destinationY, 0.875)
            let asset = try NativeMaskAsset(archive: archive, id: id)
            XCTAssertEqual(asset.coverMetadata, cover)
            XCTAssertEqual(asset.raster.width, width); XCTAssertEqual(asset.raster.height, height)
            XCTAssertEqual(asset.raster.pixels, Array(repeating: pixel, count: width * height))
            XCTAssertThrowsError(try archive.raster(for: id))
            XCTAssertThrowsError(try archive.proceduralParameters(for: id))
        }
    }

    func testTypeZeroRetainsVectorsThroughImportRepeatedClonesAndRetainedRoots() throws {
        let source = try NativeMaskArchive(data: NativeCoverArrowFixture.zero)
        let target = try NativeMaskArchive(data: NativeCoverArrowFixture.one)
        let imported = try target.importingMask(from: source, id: id)
        let incoming = try XCTUnwrap(imported.idMap[id])
        XCTAssertEqual(try imported.archive.coverMetadata(for: incoming)?.type, 0)
        XCTAssertEqual(try imported.archive.coverMetadata(for: incoming)?.maskIndex, 1)
        let vectors = try XCTUnwrap(source.coverMetadata(for: id)).arrows
        let targetVectors = try XCTUnwrap(target.coverMetadata(for: id)).arrows
        XCTAssertEqual(try imported.archive.coverMetadata(for: incoming)?.arrows, vectors)
        let copied = try imported.archive.cloningMasks([incoming, id, incoming], preservingMaskIDs: [incoming])
        for (index, mask) in copied.archive.masks.enumerated() {
            let cover = try XCTUnwrap(copied.archive.coverMetadata(for: mask.id))
            XCTAssertEqual(cover.maskIndex, UInt16(index))
            XCTAssertEqual(cover.type, index == 1 ? 1 : 0)
            XCTAssertEqual(cover.arrows, index == 1 ? targetVectors : vectors)
        }
        XCTAssertEqual(source.serialized(), NativeCoverArrowFixture.zero)
        XCTAssertEqual(target.serialized(), NativeCoverArrowFixture.one)
    }

    func testRawWordsSignedZeroNaNPayloadAndUnknownValuesRemainOpaqueNotRendered() throws {
        let record = NativeCoverArrow(rawType: .max, sourceXBits: 0x80000000, sourceYBits: 0x7fc01234,
            destinationXBits: 0xff800000, destinationYBits: 0x7f800000, options: 0xdeadbeef)
        XCTAssertEqual(try NativeCoverArrow(data: record.data), record)
        XCTAssertEqual(record.rawType, .max); XCTAssertEqual(record.options, 0xdeadbeef)
        XCTAssertEqual(record.sourceX.sign, .minus); XCTAssertTrue(record.sourceY.isNaN)
        XCTAssertEqual(record.destinationX, -.infinity)
        var tree = try Tree(NativeCoverArrowFixture.one)
        tree["MaskInfo"]["MaskIndex"]["Cover"].children[1].payload = record.data
        let source = try tree.archive(), asset = try NativeMaskAsset(archive: source, id: id)
        XCTAssertEqual(asset.coverMetadata?.arrows, [record])
        let result = try source.cloningMasks([id])
        XCTAssertEqual(try result.archive.coverMetadata(for: result.archive.masks[0].id)?.arrows, [record])
        XCTAssertThrowsError(try result.archive.raster(for: result.archive.masks[0].id))
        for length in [0, 1, 23, 25, 28] { XCTAssertThrowsError(try NativeCoverArrow(data: Data(repeating: 0, count: length))) }
    }

    func testVectorCountIsValidatedAgainstActualChildrenNotUsedToAllocateUncheckedMemory() throws {
        let mutations: [(inout Tree) -> Void] = [
            { $0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"].payload.replaceSubrange(8..<12, with: [255, 255, 255, 255]) },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].children[1].payload.removeLast() },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].children[1].payload.append(0) },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].children[1].flags = 0xc0 },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].children[1].alignment = 0 },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].children[1].children.append(Tree(name: "Data")) },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].children.append(Tree(name: "Data", payload: Data([1]))) },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].children.swapAt(0, 1) },
            { $0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"].payload[2] = 1 }
        ]
        for mutate in mutations {
            var tree = try Tree(NativeCoverArrowFixture.one); mutate(&tree)
            let archive = try tree.archive()
            XCTAssertThrowsError(try archive.coverMetadata(for: id))
            XCTAssertThrowsError(try NativeMaskAsset(archive: archive, id: id))
            var allocated = 0
            XCTAssertThrowsError(try archive.cloningMasks([id], makeUUID: { allocated += 1; return UUID() }))
            XCTAssertEqual(allocated, 0)
        }
    }

    func testMetadataOwnershipDoesNotImposeAnOracleFixtureSizeLimitOnValidVectors() throws {
        var tree = try Tree(NativeCoverArrowFixture.one)
        var cover = tree["MaskInfo"]["MaskIndex"]["Cover"]
        let vector = cover.children[1]
        cover.children = [cover.children[0]] + Array(repeating: vector, count: 257)
        cover["Hdr"].payload.replaceSubrange(8..<12, with: [1, 1, 0, 0])
        tree["MaskInfo"]["MaskIndex"]["Cover"] = cover
        let asset = try NativeMaskAsset(archive: tree.archive(), id: id)
        XCTAssertEqual(asset.coverMetadata?.arrowCount, 257)
        XCTAssertEqual(asset.coverMetadata?.arrows.count, 257)
        XCTAssertEqual(try asset.archive.isolatingMask(id).serialized(), asset.data)
    }

    func testOriginalReadsNativeVectorsAfterIsolationImportsClonesAndRetainedRootRemap() throws {
        for (data, type, arrowType, count, width, height, pixel) in NativeCoverArrowFixture.cases {
            let source = try NativeMaskArchive(data: data)
            let records = expectedRecords(type: arrowType, count: count)
            try verifyNative(source, width: width, height: height, expected: [(id, type, String(pixel), records)])
            let cloned = try source.cloningMaskIDs()
            try verifyNative(cloned.archive, width: width, height: height,
                expected: [(try XCTUnwrap(cloned.idMap[id]), type, String(pixel), records)])
        }
        let source = try NativeMaskArchive(data: NativeCoverArrowFixture.zero)
        let target = try NativeMaskArchive(data: NativeCoverArrowFixture.one)
        let imported = try target.importingMask(from: source, id: id)
        let incoming = try XCTUnwrap(imported.idMap[id])
        let zeroRecords = expectedRecords(type: 1, count: 3), oneRecord = expectedRecords(type: 0, count: 1)
        try verifyNative(imported.archive, expected: [(id, 1, "0", oneRecord), (incoming, 0, "0", zeroRecords)])
        try verifyNative(imported.archive.isolatingMask(incoming), expected: [(incoming, 0, "0", zeroRecords)])
        let clones = try imported.archive.cloningMasks([incoming, id, incoming], preservingMaskIDs: [incoming])
        try verifyNative(clones.archive, expected: [
            (try XCTUnwrap(clones.idMaps[0][incoming]), 0, "0", zeroRecords),
            (try XCTUnwrap(clones.idMaps[1][id]), 1, "0", oneRecord),
            (try XCTUnwrap(clones.idMaps[2][incoming]), 0, "0", zeroRecords), (incoming, 0, "0", zeroRecords)
        ])
    }

    func testOriginalReadsMixedVectorTypesSignedZeroAndThirtyTwoOrderedRecords() throws {
        var tree = try Tree(NativeCoverArrowFixture.one)
        var records = (0..<32).map { expectedRecords(type: UInt32($0 % 3), count: 3)[$0 % 3] }
        records[0] = NativeCoverArrow(rawType: 0, sourceXBits: 0x80000000, sourceYBits: 0,
            destinationXBits: Float(0.75).bitPattern, destinationYBits: Float(0.875).bitPattern)
        var cover = tree["MaskInfo"]["MaskIndex"]["Cover"]
        cover.children = [cover.children[0]] + records.map { Tree(name: "Vec", payload: $0.data) }
        cover["Hdr"].payload.replaceSubrange(8..<12, with: [32, 0, 0, 0])
        tree["MaskInfo"]["MaskIndex"]["Cover"] = cover
        let source = try tree.archive()
        XCTAssertEqual(try source.coverMetadata(for: id)?.arrows, records)
        try verifyNative(source.isolatingMask(id), expected: [(id, 1, "0", records)])
    }

    func testOriginalReadsPartialNativeDrawingBlocksAndArrowVectorsAfterImport() throws {
        var tree = try Tree(NativeMaskPatternFixture.edgeData)
        let cover = try Tree(NativeCoverArrowFixture.filled)["MaskInfo"]["MaskIndex"]["Cover"]
        tree["MaskInfo"]["MaskIndex"].children.append(cover)
        let source = try tree.archive(), sourceID = try XCTUnwrap(source.masks.first?.id)
        let records = expectedRecords(type: 2, count: 3)
        try verifyNative(source.isolatingMask(sourceID), width: 65, height: 70,
            expected: [(sourceID, 102, "pattern", records)])
        let target = try NativeMaskArchive(data: NativeCoverArrowFixture.filled)
        let imported = try target.importingMask(from: source, id: sourceID)
        try verifyNative(imported.archive, width: 65, height: 70, expected: [
            (id, 102, "255", records), (try XCTUnwrap(imported.idMap[sourceID]), 102, "pattern", records)
        ])
    }

    func testOriginalDeleteClearAndPlacementMatchSwiftMetadataAndRawStorage() throws {
        for (data, _, _, count, width, height, _) in NativeCoverArrowFixture.cases {
            let source = try NativeMaskArchive(data: data)
            try compareMutation(source, rootID: id, index: 0, operation: "clear", edit: .clear, width: width, height: height)
            for index in 0..<count {
                try compareMutation(source, rootID: id, index: index, operation: "delete", edit: .delete(index: index), width: width, height: height)
                for mode in [NativeCoverArrowPlacementMode.mode0, .mode1, .mode2] {
                    try compareMutation(source, rootID: id, index: index, operation: "place\(mode.rawValue)",
                        edit: placement(index: index, mode: mode), width: width, height: height)
                }
            }
        }
    }

    func testOriginalChainedPlacementPreservesOtherOptionBitsAndSurvivorOrder() throws {
        var source = try NativeMaskArchive(data: NativeCoverArrowFixture.three)
        for (index, operation, edit) in [
            (0, "place1", placement(index: 0, mode: .mode1)),
            (2, "place2", placement(index: 2, mode: .mode2)),
            (1, "delete", NativeCoverArrowEdit.delete(index: 1)),
            (0, "place0", placement(index: 0, mode: .mode0)),
            (0, "clear", NativeCoverArrowEdit.clear)
        ] {
            try compareMutation(source, rootID: id, index: index, operation: operation, edit: edit)
            source = try source.editingCoverArrows(for: id, edit)
        }
        XCTAssertEqual(try source.coverMetadata(for: id)?.arrows, [])
        let zero = try NativeMaskArchive(data: NativeCoverArrowFixture.zero).editingCoverArrows(for: id, .clear)
        XCTAssertNil(try zero.coverMetadata(for: id))
        try compareMutation(zero, rootID: id, index: 0, operation: "clear", edit: .clear)
    }

    func testSourcePlacementPreservesDestinationBitsTypesAndUnselectedPoints() throws {
        let original = try NativeMaskArchive(data: NativeCoverArrowFixture.three)
        let special = NativeCoverArrow(rawType: .max, sourceXBits: 0x80000000, sourceYBits: 0x7fc01234,
            destinationXBits: 0x80000000, destinationYBits: 0x7fa01234, options: 0xdeadbeef)
        var records = try XCTUnwrap(original.coverMetadata(for: id)).arrows
        records[1] = special
        let source = try original.settingCoverArrows(records, for: id)
        for mode in [NativeCoverArrowPlacementMode.mode0, .mode1, .mode2] {
            let edited = try source.editingCoverArrows(for: id,
                .sourcePlacement(index: 1, source: .init(xBits: 0x80000000, yBits: 0x3f700000), mode: mode))
            let result = try XCTUnwrap(edited.coverMetadata(for: id)).arrows
            for index in records.indices {
                XCTAssertEqual(result[index].rawType, records[index].rawType)
                XCTAssertEqual(result[index].destinationXBits, records[index].destinationXBits)
                XCTAssertEqual(result[index].destinationYBits, records[index].destinationYBits)
                XCTAssertEqual(result[index].sourceXBits, index == 1 ? 0x80000000 : records[index].sourceXBits)
                XCTAssertEqual(result[index].sourceYBits, index == 1 ? 0x3f700000 : records[index].sourceYBits)
                let expectedOptions = index == 1 ? (records[index].options | 0x10) & ~UInt32(4)
                    : (mode == .mode1 ? records[index].options | 4 : records[index].options & ~UInt32(4))
                XCTAssertEqual(result[index].options, expectedOptions)
            }
            XCTAssertEqual(try edited.coveredDrawingRaster(for: id), try source.coveredDrawingRaster(for: id))
        }
        XCTAssertEqual(try source.coverMetadata(for: id)?.arrows, records)
    }

    func testDestinationPlacementPreservesSourceBitsTypesAndUnselectedPoints() throws {
        let original = try NativeMaskArchive(data: NativeCoverArrowFixture.three)
        let special = NativeCoverArrow(rawType: .max, sourceXBits: 0x80000000, sourceYBits: 0x7fc01234,
            destinationXBits: 0x80000000, destinationYBits: 0x7fa01234, options: 0xdeadbeef)
        var records = try XCTUnwrap(original.coverMetadata(for: id)).arrows
        records[1] = special
        let source = try original.settingCoverArrows(records, for: id)
        for mode in [NativeCoverArrowPlacementMode.mode0, .mode1, .mode2] {
            let edited = try source.editingCoverArrows(for: id,
                .destinationPlacement(index: 1, destination: .init(xBits: 0x80000000, yBits: 0x3f700000), mode: mode))
            let result = try XCTUnwrap(edited.coverMetadata(for: id)).arrows
            for index in records.indices {
                XCTAssertEqual(result[index].rawType, records[index].rawType)
                XCTAssertEqual(result[index].sourceXBits, records[index].sourceXBits)
                XCTAssertEqual(result[index].sourceYBits, records[index].sourceYBits)
                XCTAssertEqual(result[index].destinationXBits, index == 1 ? 0x80000000 : records[index].destinationXBits)
                XCTAssertEqual(result[index].destinationYBits, index == 1 ? 0x3f700000 : records[index].destinationYBits)
                let expectedOptions = index == 1 ? (records[index].options | 0x10) & ~UInt32(4)
                    : (mode == .mode1 ? records[index].options | 4 : records[index].options & ~UInt32(4))
                XCTAssertEqual(result[index].options, expectedOptions)
            }
            XCTAssertEqual(try edited.coveredDrawingRaster(for: id), try source.coveredDrawingRaster(for: id))
        }
        XCTAssertEqual(try source.coverMetadata(for: id)?.arrows, records)
    }

    func testOriginalDestinationPlacementKeepsSourceAcrossModesRootsAndPartialStorage() throws {
        for (data, _, _, count, width, height, _) in NativeCoverArrowFixture.cases {
            let source = try NativeMaskArchive(data: data)
            for index in 0..<count {
                for mode in [NativeCoverArrowPlacementMode.mode0, .mode1, .mode2] {
                    try compareMutation(source, rootID: id, index: index, operation: "dest\(mode.rawValue)",
                        edit: .destinationPlacement(index: index,
                            destination: .init(x: 0.8125, y: 0.1875), mode: mode),
                        width: width, height: height)
                }
            }
        }
        let target = try NativeMaskArchive(data: NativeCoverArrowFixture.one)
        let imported = try target.importingMask(from: NativeMaskArchive(data: NativeCoverArrowFixture.zero), id: id)
        let selected = try XCTUnwrap(imported.idMap[id])
        var chained = imported.archive
        for (index, mode) in [(2, NativeCoverArrowPlacementMode.mode1), (0, .mode2), (1, .mode0)] {
            let edit = NativeCoverArrowEdit.destinationPlacement(index: index,
                destination: .init(x: 0.8125, y: 0.1875), mode: mode)
            try compareMutation(chained, rootID: selected, index: index, operation: "dest\(mode.rawValue)", edit: edit)
            chained = try chained.editingCoverArrows(for: selected, edit)
        }
        XCTAssertEqual(try chained.coverMetadata(for: id), try imported.archive.coverMetadata(for: id))
        var edge = try Tree(NativeMaskPatternFixture.edgeData)
        edge["MaskInfo"]["MaskIndex"].children.append(
            try Tree(NativeCoverArrowFixture.filled)["MaskInfo"]["MaskIndex"]["Cover"])
        let partial = try edge.archive(), edgeID = try XCTUnwrap(partial.masks.first?.id)
        for mode in [NativeCoverArrowPlacementMode.mode0, .mode1, .mode2] {
            try compareMutation(partial, rootID: edgeID, index: 1, operation: "dest\(mode.rawValue)",
                edit: .destinationPlacement(index: 1, destination: .init(x: 0.8125, y: 0.1875), mode: mode),
                width: 65, height: 70)
        }
    }

    func testOriginalSourcePlacementKeepsDestinationAcrossModesRootsAndPartialStorage() throws {
        for (data, _, _, count, width, height, _) in NativeCoverArrowFixture.cases {
            let source = try NativeMaskArchive(data: data)
            for index in 0..<count {
                for mode in [NativeCoverArrowPlacementMode.mode0, .mode1, .mode2] {
                    try compareMutation(source, rootID: id, index: index, operation: "source\(mode.rawValue)",
                        edit: .sourcePlacement(index: index, source: .init(x: 0.0625, y: 0.9375), mode: mode),
                        width: width, height: height)
                }
            }
        }
        let target = try NativeMaskArchive(data: NativeCoverArrowFixture.one)
        let imported = try target.importingMask(from: NativeMaskArchive(data: NativeCoverArrowFixture.zero), id: id)
        let selected = try XCTUnwrap(imported.idMap[id])
        var chained = imported.archive
        for (index, mode) in [(2, NativeCoverArrowPlacementMode.mode1), (0, .mode2), (1, .mode0)] {
            let edit = NativeCoverArrowEdit.sourcePlacement(index: index, source: .init(x: 0.0625, y: 0.9375), mode: mode)
            try compareMutation(chained, rootID: selected, index: index, operation: "source\(mode.rawValue)", edit: edit)
            chained = try chained.editingCoverArrows(for: selected, edit)
        }
        XCTAssertEqual(try chained.coverMetadata(for: id), try imported.archive.coverMetadata(for: id))
        var edge = try Tree(NativeMaskPatternFixture.edgeData)
        edge["MaskInfo"]["MaskIndex"].children.append(
            try Tree(NativeCoverArrowFixture.filled)["MaskInfo"]["MaskIndex"]["Cover"])
        let partial = try edge.archive(), edgeID = try XCTUnwrap(partial.masks.first?.id)
        for mode in [NativeCoverArrowPlacementMode.mode0, .mode1, .mode2] {
            try compareMutation(partial, rootID: edgeID, index: 1, operation: "source\(mode.rawValue)",
                edit: .sourcePlacement(index: 1, source: .init(x: 0.0625, y: 0.9375), mode: mode), width: 65, height: 70)
        }
    }

    func testOriginalMutatesSelectedRootOnlyAfterMultiRootImportAndNormalizesOutputIndex() throws {
        let target = try NativeMaskArchive(data: NativeCoverArrowFixture.one)
        let source = try NativeMaskArchive(data: NativeCoverArrowFixture.zero)
        let imported = try target.importingMask(from: source, id: id)
        let selected = try XCTUnwrap(imported.idMap[id])
        try compareMutation(imported.archive, rootID: selected, index: 1, operation: "delete", edit: .delete(index: 1))
        try compareMutation(imported.archive, rootID: selected, index: 0, operation: "clear", edit: .clear)
        XCTAssertEqual(try imported.archive.coverMetadata(for: id)?.arrows.count, 1)
    }

    func testOriginalFullClearMaskResetsDrawingCompositionAndKnownAIWithoutChangingCoverType() throws {
        for (data, _, _, _, width, height, _) in NativeCoverArrowFixture.cases {
            try compareMutation(NativeMaskArchive(data: data), rootID: id, index: 0,
                                operation: "clear-mask", width: width, height: height)
        }
        var edge = try Tree(NativeMaskPatternFixture.edgeData)
        var cover = try Tree(NativeCoverArrowFixture.filled)["MaskInfo"]["MaskIndex"]["Cover"]
        cover["Hdr"].payload[4] = 101
        edge["MaskInfo"]["MaskIndex"].children.append(cover)
        let original = try edge.archive(), edgeID = try XCTUnwrap(original.masks.first?.id)
        let target = try NativeMaskArchive(data: NativeCoverArrowFixture.filled)
        for name in [Data("{\"MaskGenerator\":\"AISkin\",\"SkinOptions\":3,\"keep\":5}".utf8),
                     Data("{\"MaskGenerator\":\"AISelect\",\"SkinOptions\":3}".utf8), Data([0x61, 0, 0xff])] {
            edge["MaskInfo"]["MaskIndex"]["UserInfo"]["Name"].payload = name
            edge["MaskInfo"]["MaskIndex"]["CompParam"].payload[6] = 0 // 0.5, not the cleared default 1.0.
            let imported = try target.importingMask(from: edge.archive(), id: edgeID)
            let selected = try XCTUnwrap(imported.idMap[edgeID])
            try compareMutation(imported.archive, rootID: selected, index: 0, operation: "clear-mask", width: 65, height: 70)
            XCTAssertEqual(try imported.archive.coverMetadata(for: id)?.arrows.count, 3)
        }
    }

    func testFullClearIsNotArrowOnlyClearAndDoesNotOverwriteOtherRoots() throws {
        let source = try NativeMaskArchive(data: NativeCoverArrowFixture.filled)
        XCTAssertEqual(try source.clearingCoverDrawing(for: id).serialized(), NativeCoverArrowFixture.clearedFilled)
        let imported = try source.importingMask(from: source, id: id)
        let selected = try XCTUnwrap(imported.idMap[id])
        let before = imported.archive.serialized()
        let cleared = try imported.archive.clearingCoverDrawing(for: selected)
        XCTAssertEqual(cleared.masks.map(\.id), [selected])
        XCTAssertEqual(try cleared.coverMetadata(for: selected)?.type, 102)
        XCTAssertEqual(try cleared.coverMetadata(for: selected)?.arrows, [])
        XCTAssertEqual(try cleared.coverMetadata(for: selected)?.maskIndex, 0)
        XCTAssertEqual(try cleared.coveredDrawingRaster(for: selected).pixels, Array(repeating: 0, count: 65 * 70))
        let arrowsOnly = try imported.archive.editingCoverArrows(for: selected, .clear)
        XCTAssertEqual(try arrowsOnly.coveredDrawingRaster(for: selected).pixels, Array(repeating: 255, count: 65 * 70))
        XCTAssertEqual(imported.archive.serialized(), before)
        XCTAssertEqual(try cleared.clearingCoverDrawing(for: selected).serialized(), cleared.serialized())
    }

    func testInvalidVectorOrdinalsAndMalformedSourceNeverBecomeAnUnchangedSuccessfulEdit() throws {
        let source = try NativeMaskArchive(data: NativeCoverArrowFixture.three)
        for index in [-1, 3, Int.max] {
            XCTAssertThrowsError(try source.editingCoverArrows(for: id, .delete(index: index)))
            XCTAssertThrowsError(try source.editingCoverArrows(for: id, placement(index: index, mode: .mode1)))
            XCTAssertThrowsError(try source.editingCoverArrows(for: id,
                .sourcePlacement(index: index, source: .init(x: 0, y: 0), mode: .mode1)))
        }
        XCTAssertEqual(try source.settingCoverArrows(XCTUnwrap(source.coverMetadata(for: id)).arrows, for: id).serialized(), source.serialized())
        var tree = try Tree(NativeCoverArrowFixture.three)
        tree["MaskInfo"]["MaskIndex"]["Cover"].children[1].children.append(Tree(name: "Data", payload: Data([1])))
        let unsupported = try tree.archive()
        XCTAssertThrowsError(try unsupported.clearingCoverDrawing(for: id))
        XCTAssertThrowsError(try unsupported.editingCoverArrows(for: id, .clear))
        XCTAssertThrowsError(try unsupported.editingCoverArrows(for: id,
            .sourcePlacement(index: 0, source: .init(x: 0, y: 0), mode: .mode0)))
    }

    private func placement(index: Int, mode: NativeCoverArrowPlacementMode) -> NativeCoverArrowEdit {
        .placement(index: index, source: .init(x: 0.0625, y: 0.9375),
                   destination: .init(x: 0.8125, y: 0.1875), mode: mode)
    }

    private func compareMutation(_ source: NativeMaskArchive, rootID: UUID, index: Int, operation: String,
                                 edit: NativeCoverArrowEdit? = nil, width: Int = 3, height: Int = 2) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_MASK_COVER_ARROWS_REFERENCE"],
              let framework = env["CAPTURE_NATIVE_IMAGECORE"] else {
            throw XCTSkip("Configure the original Cover arrow mutation oracle")
        }
        let directory = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("NativeVectorEdit-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("trusted-source.comask"), output = directory.appendingPathComponent("native-result.comask")
        let before = source.serialized()
        try before.write(to: input)
        let ordinal = try XCTUnwrap(source.masks.firstIndex { $0.id == rootID })
        var args = [framework, "mutate-pack", input.path, output.path, String(width), String(height), String(ordinal), String(index), operation]
        for mask in source.masks {
            let metadata = try source.coverMetadata(for: mask.id)
            let raster = metadata == nil ? try source.raster(for: mask.id) : try source.coveredDrawingRaster(for: mask.id)
            let pixel = raster.pixels.allSatisfy({ $0 == raster.pixels.first }) ? String(raster.pixels[0]) : "pattern"
            let vectors = (metadata?.arrows ?? []).map { $0.data.map { String(format: "%02x", $0) }.joined() }.joined(separator: ",")
            args += [mask.id.uuidString, String(metadata?.type ?? 0), pixel, vectors.isEmpty ? "-" : vectors]
        }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable); process.arguments = args
        process.standardOutput = pipe; process.standardError = pipe
        try process.run()
        let log = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: log, as: UTF8.self))
        guard process.terminationStatus == 0 else { return }
        let native = try NativeMaskArchive(data: Data(contentsOf: output)).isolatingMask(rootID)
        let swift: NativeMaskArchive
        if let edit { swift = try source.editingCoverArrows(for: rootID, edit).isolatingMask(rootID) }
        else {
            XCTAssertEqual(operation, "clear-mask")
            swift = try source.clearingCoverDrawing(for: rootID)
        }
        XCTAssertEqual(swift.serialized(), native.serialized(), "\(operation), index\(index)")
        XCTAssertEqual(try Data(contentsOf: input), before)
        XCTAssertEqual(source.serialized(), before)
    }

    private func expectedRecords(type: UInt32, count: Int) -> [NativeCoverArrow] {
        let points: [[UInt32]] = [
            [0x3e000000, 0x3e800000, 0x3f400000, 0x3f600000],
            [0x3e400000, 0x3ea00000, 0x3f300000, 0x3f500000],
            [0x3ec00000, 0x3ee00000, 0x3f100000, 0x3f200000]
        ]
        return points.prefix(count).map {
            NativeCoverArrow(rawType: type, sourceXBits: $0[0], sourceYBits: $0[1],
                destinationXBits: $0[2], destinationYBits: $0[3])
        }
    }

    private func verifyNative(_ archive: NativeMaskArchive, width: Int = 3, height: Int = 2,
                              expected: [(UUID, UInt32, String, [NativeCoverArrow])]) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_MASK_COVER_ARROWS_REFERENCE"],
              let framework = env["CAPTURE_NATIVE_IMAGECORE"] else {
            throw XCTSkip("Configure the isolated native Cover arrow oracle for independent readback")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NativeVectors-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("trusted-generated.comask")
        try archive.serialized().write(to: file)
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = [framework, "check-pack", file.path, String(width), String(height)] + expected.flatMap {
            let vectors = $0.3.map { $0.data.map { String(format: "%02x", $0) }.joined() }.joined(separator: ",")
            return [$0.0.uuidString, String($0.1), $0.2, vectors.isEmpty ? "-" : vectors]
        }
        process.standardOutput = pipe; process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: output, as: UTF8.self))
    }
}

enum NativeCoverArrowFixture {
    static let id = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    // Native Save64 empty-3x2-t1-a0-n1.comask; SHA-256 002204379cd78113ddba9bca00e20c67adcbb3a6d236981fa3f61eddbe81fd89
    static let one = Data(base64Encoded:
        "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
        "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
        "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
        "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAQAAAAEAAAD+Ff//" +
        "A1ZlYwAi/xgAAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If5BR/5DYv5EVf8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAA" +
        "AAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5GRQ=="
    )!
    // Native Save64 empty-3x2-t2-a1-n3.comask; SHA-256 34f7cfad66a8f69995e9cfcdaed484189f0c76c11d31460d0abed38ebf457a76
    static let three = Data(base64Encoded:
        "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
        "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
        "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
        "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAgAAAAMAAAD+Ff//" +
        "A1ZlYwAi/xgBAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If//A1ZlYwAi/xgBAAAAAABAPgAAoD4AADA/AABQPwAAAAD+If//" +
        "A1ZlYwAi/xgBAAAAAADAPgAA4D4AABA/AAAgPwAAAAD+If5CT/5Eav5FXf8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAA" +
        "AAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5HTQ=="
    )!
    // Native Save64 empty-3x2-t2-to0-a1-n3.comask; SHA-256 31aa9459b87e4b0f4ba4a695307e0c9347418d66c677b9e898f9a56629c1bd39
    static let zero = Data(base64Encoded:
        "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
        "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
        "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
        "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAAAAAAMAAAD+Ff//" +
        "A1ZlYwAi/xgBAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If//A1ZlYwAi/xgBAAAAAABAPgAAoD4AADA/AABQPwAAAAD+If//" +
        "A1ZlYwAi/xgBAAAAAADAPgAA4D4AABA/AAAgPwAAAAD+If5CT/5Eav5FXf8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAA" +
        "AAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5HTQ=="
    )!
    // Native Save64 filled-65x70-t102-a2-n3.comask; SHA-256 f53e1ef5e16108254a99af612e892c1d6b6354ddcf3f37bc83cf22e59ceab893
    static let filled = Data(base64Encoded:
        "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
        "AQAAAEEAAABGAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
        "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
        "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAUA/wEBAf4NBUNvdmVyACIA////A0hkcgAi/wwCAAAA" +
        "ZgAAAAMAAAD+Ff//A1ZlYwAi/xgCAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If//A1ZlYwAi/xgCAAAAAABAPgAAoD4AADA/" +
        "AABQPwAAAAD+If//A1ZlYwAi/xgCAAAAAADAPgAA4D4AABA/AAAgPwAAAAD+If5CT/5Edv5Faf8DQmxrACIA/wNIZHIAIv8Q" +
        "AAAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5HWQ=="
    )!
    // Actual ImageProcessing wrapper output for filled; SHA-256 c9de4a4a9d8d114af84978dda2b0435eefe3d223af6e8236ef5f460c796d370d
    static let clearedFilled = Data(base64Encoded:
        "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
        "AQAAAEEAAABGAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
        "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
        "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAZgAAAAAAAAD+Ff4j" +
        "/kJ9/kNw//8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5FYQ=="
    )!
    static var cases: [(Data, UInt32, UInt32, Int, Int, Int, UInt8)] {
        [(one, 1, 0, 1, 3, 2, 0), (three, 2, 1, 3, 3, 2, 0),
         (zero, 0, 1, 3, 3, 2, 0), (filled, 102, 2, 3, 65, 70, 255)]
    }
}
