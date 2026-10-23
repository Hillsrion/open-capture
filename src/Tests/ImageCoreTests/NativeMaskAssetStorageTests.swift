import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskAssetStorageTests: XCTestCase {
    private let nativeID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private var rootID: UUID { uuid(20) }

    func testIsolationRetainsExactNativeDeltaAndPartialStorage() throws {
        for bytes in [NativeMaskPatternFixture.data, NativeMaskPatternFixture.edgeData] {
            let source = try NativeMaskArchive(data: bytes)
            let isolated = try source.isolatingMask(nativeID)
            XCTAssertEqual(try blocks(isolated), try blocks(source))
            XCTAssertEqual(try isolated.raster(for: nativeID), try source.raster(for: nativeID))
            XCTAssertEqual(isolated.masks.map(\.index), [0])
            XCTAssertEqual(try isolated.isolatingMask(nativeID).serialized(), isolated.serialized())
            XCTAssertEqual(source.serialized(), bytes)
        }
    }

    func testFirstUseDeduplicationRemapsRelativeReferencesAcrossConstantsWithoutReencoding() throws {
        let source = try repeatedBlockLuma()
        let original = source.serialized()
        let before = try blocks(source)
        let isolated = try source.isolatingMask(nativeID)
        let tree = try Tree(isolated.serialized())
        XCTAssertEqual(try blocks(isolated), [before[2], before[3]])
        XCTAssertEqual(tree["MaskInfo"].roots[0]["Map"].payload,
                       Data([9, 0, 0, 8, 0, 77, 1, 9, 0, 0, 8, 9, 0, 0]))
        let asset = try NativeMaskAsset(archive: source, id: nativeID)
        XCTAssertEqual(asset.kind, .luma)
        XCTAssertEqual(asset.archive.masks.count, 1)
        XCTAssertEqual(asset.raster, try source.cachedLumaMask(for: nativeID)?.raster)
        XCTAssertEqual(asset.data, isolated.serialized())
        XCTAssertEqual(try asset.archive.cachedLumaMask(for: nativeID)?.parameters, try lumaParameters())
        // Raw constant blocks would compress much smaller if decoded/re-encoded.
        XCTAssertEqual(try blocks(asset.archive).map(\.count), [4097, 4097])
        XCTAssertEqual(source.serialized(), original)
    }

    func testCompoundIsolationKeepsAliasChildKindsMetadataSeedAndCache() throws {
        let source = try graph()
        let original = source.serialized()
        let isolated = try source.isolatingMask(rootID)
        let sourceGraph = try XCTUnwrap(source.compositeMask(for: rootID))
        let result = try XCTUnwrap(isolated.compositeMask(for: rootID))
        XCTAssertEqual(isolated.masks.count, 1)
        XCTAssertEqual(isolated.masks[0].index, 0)
        XCTAssertEqual(isolated.masks[0].submasks[0].id, rootID)
        XCTAssertEqual(result.components.map(\.id), sourceGraph.components.map(\.id))
        XCTAssertEqual(result.components.map(\.composition), sourceGraph.components.map(\.composition))
        XCTAssertEqual(result.components.map(\.nameData), sourceGraph.components.map(\.nameData))
        XCTAssertEqual(result.composition, sourceGraph.composition)
        XCTAssertEqual(result.nameData, sourceGraph.nameData)
        for (before, after) in zip(sourceGraph.components, result.components) {
            XCTAssertEqual(try before.archive.isolatingMask(before.id).serialized(),
                           try after.archive.isolatingMask(after.id).serialized())
        }
        XCTAssertEqual(try result.components[1].archive.cachedLumaMask(for: uuid(22))?.parameters, try lumaParameters())
        XCTAssertEqual(try result.components[2].archive.proceduralParameters(for: uuid(23))?.randomSeed, 7)
        XCTAssertEqual(try result.components[3].archive.proceduralParameters(for: uuid(24))?.randomSeed, .max)
        let asset = try NativeMaskAsset(archive: source, id: rootID)
        XCTAssertEqual(asset.kind, .composite)
        XCTAssertEqual(asset.raster, try sourceGraph.rawRaster())
        XCTAssertEqual(asset.data, isolated.serialized())
        XCTAssertEqual(source.serialized(), original)
    }

    func testImportAppendsOnlyRootAndPreservesEveryOldRootUnknownChunkAndReservedHeader() throws {
        let source = try graph()
        let target = try targetWithUnknownData()
        let targetBytes = target.serialized(), sourceBytes = source.serialized()
        let old = try Tree(targetBytes)
        let oldBlocks = try blocks(target)
        var ids = (100..<110).map { uuid($0) }.makeIterator()
        let imported = try target.importingMask(from: source, id: rootID, makeUUID: { ids.next()! })
        let after = try Tree(imported.archive.serialized())
        XCTAssertEqual(imported.idMap.count, 5, "Root/first-child alias has only one fresh binding")
        XCTAssertEqual(imported.archive.masks.count, target.masks.count + 1)
        XCTAssertEqual(imported.archive.masks.last?.index, UInt32(target.masks.count))
        let freshRoot = try XCTUnwrap(imported.idMap[rootID])
        XCTAssertEqual(imported.archive.masks.last?.submasks.first?.id, freshRoot)
        XCTAssertEqual(Array(after["MaskInfo"].roots.dropLast()).map(\.raw), old["MaskInfo"].roots.map(\.raw))
        XCTAssertEqual(after["Future"].raw, old["Future"].raw)
        XCTAssertEqual(after["MaskInfo"]["FutureInfo"].raw, old["MaskInfo"]["FutureInfo"].raw)
        XCTAssertEqual(after["Blk"]["FutureBlk"].raw, old["Blk"]["FutureBlk"].raw)
        XCTAssertEqual(after["Blk"]["Hdr"].payload.dropFirst(4), old["Blk"]["Hdr"].payload.dropFirst(4))
        XCTAssertEqual(Array(try blocks(imported.archive).prefix(oldBlocks.count)), oldBlocks)
        XCTAssertEqual(after["MaskInfo"]["Hdr"].payload.dropFirst(4), old["MaskInfo"]["Hdr"].payload.dropFirst(4))
        let beforeGraph = try XCTUnwrap(source.compositeMask(for: rootID))
        let afterGraph = try XCTUnwrap(imported.archive.compositeMask(for: freshRoot))
        XCTAssertEqual(afterGraph.components.map(\.id), beforeGraph.components.map { imported.idMap[$0.id]! })
        XCTAssertEqual(afterGraph.components.map(\.composition), beforeGraph.components.map(\.composition))
        XCTAssertEqual(afterGraph.components.map(\.nameData), beforeGraph.components.map(\.nameData))
        XCTAssertEqual(afterGraph.nameData, beforeGraph.nameData, "UUID-shaped opaque metadata is not rewritten")
        XCTAssertEqual(try afterGraph.rawRaster(), try beforeGraph.rawRaster())
        XCTAssertEqual(source.serialized(), sourceBytes)
        XCTAssertEqual(target.serialized(), targetBytes)
    }

    func testRepeatedMergesReuseExactCompressedBlocksAndKeepDisjointFreshBindings() throws {
        let source = try graph()
        var target = try targetWithUnknownData()
        let oldRoots = try Tree(target.serialized())["MaskInfo"].roots.map(\.raw)
        var identities = Set(source.masks.map(\.id) + target.masks.map(\.id))
        var mergedBlocks: [Data]?
        for _ in 0..<8 {
            let result = try target.importingMask(from: source, id: rootID)
            let fresh = Set(result.idMap.values)
            XCTAssertEqual(fresh.count, 5)
            XCTAssertTrue(fresh.isDisjoint(with: identities))
            identities.formUnion(fresh)
            if let mergedBlocks { XCTAssertEqual(try blocks(result.archive), mergedBlocks) }
            else { mergedBlocks = try blocks(result.archive) }
            XCTAssertEqual(Array(try Tree(result.archive.serialized())["MaskInfo"].roots.prefix(oldRoots.count)).map(\.raw), oldRoots)
            target = result.archive
        }
    }

    func testParallelImportsFromSharedSnapshotsDoNotMutateInputsOrShareFreshBindings() throws {
        let source = try graph(), target = try targetWithUnknownData()
        let sourceBytes = source.serialized(), targetBytes = target.serialized()
        let results = ConcurrentResults()
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            results.append(Result { try target.importingMask(from: source, id: self.rootID) })
        }
        var allIDs = Set<UUID>()
        var expectedBlocks: [Data]?
        for result in results.values {
            let imported = try result.get()
            XCTAssertTrue(allIDs.isDisjoint(with: imported.idMap.values))
            allIDs.formUnion(imported.idMap.values)
            if let expectedBlocks { XCTAssertEqual(try blocks(imported.archive), expectedBlocks) }
            else { expectedBlocks = try blocks(imported.archive) }
            XCTAssertEqual(imported.archive.masks.count, target.masks.count + 1)
        }
        XCTAssertEqual(allIDs.count, 40)
        XCTAssertEqual(source.serialized(), sourceBytes)
        XCTAssertEqual(target.serialized(), targetBytes)
    }

    func testMergeDeduplicatesExactBytesButNotEqualVisiblePartialPixels() throws {
        let source = try repeatedBlockLuma()
        let incoming = try blocks(source)
        var targetTree = try Tree(source.serialized())
        targetTree["MaskInfo"].children[1]["UserInfo"]["Info"].payload = Data(uuid(90).uuidString.utf8)
        // Existing indices differ; preserve duplicate and unreferenced blocks.
        targetTree.replaceBlocks([incoming[3], incoming[0], incoming[2], incoming[2]])
        targetTree["MaskInfo"].children[1]["Map"].payload = Data([9, 0, 0, 0, 77, 1, 1, 1, 1, 1])
        let target = try targetTree.archive()
        let result = try target.importingMask(from: source, id: nativeID, makeUUID: { self.uuid(91) })
        XCTAssertEqual(try blocks(result.archive), try blocks(target))
        let fresh = try XCTUnwrap(result.idMap[nativeID])
        XCTAssertEqual(try result.archive.cachedLumaMask(for: fresh)?.raster, try source.cachedLumaMask(for: nativeID)?.raster)
        XCTAssertEqual(try Tree(result.archive.serialized())["MaskInfo"].roots.last?["Map"].payload,
                       Data([9, 0, 2, 9, 0, 0, 0, 77, 1, 9, 0, 2, 9, 0, 0, 9, 0, 2]))

        let visible = NativeMaskArchive.Raster(width: 1, height: 1, pixels: [31])
        let single = try NativeMaskArchive.cachedLumaMasks([.init(id: nativeID, raster: visible, parameters: lumaParameters())])
        var a = try Tree(single.serialized()), b = a
        var rawA = Data([0]) + Data(repeating: 31, count: 4096)
        var rawB = rawA
        rawA[4096] = 17
        rawB[4096] = 19
        a.replaceBlocks([rawA]); b.replaceBlocks([rawB])
        b["MaskInfo"].children[1]["UserInfo"]["Info"].payload = Data(uuid(92).uuidString.utf8)
        let merged = try b.archive().importingMask(from: a.archive(), id: nativeID)
        XCTAssertEqual(try blocks(merged.archive), [rawB, rawA], "Off-canvas storage is content, not disposable padding")
    }

    func testAssetEqualityIgnoresUnrelatedRootsButIncludesMetadataAndLumaParameters() throws {
        let source = try graph()
        let before = try NativeMaskAsset(archive: source, id: rootID)
        let unrelated = try source.settingDrawingMask(.init(id: uuid(80), raster: pattern(offset: 201)))
        XCTAssertEqual(before, try NativeMaskAsset(archive: unrelated, id: rootID))
        XCTAssertEqual(before, try NativeMaskAsset(archive: NativeMaskArchive(data: before.data), id: rootID))
        let metadata = try source.settingNameData(Data("different metadata".utf8), for: rootID)
        let after = try NativeMaskAsset(archive: metadata, id: rootID)
        XCTAssertEqual(before.raster, after.raster)
        XCTAssertNotEqual(before, after)

        let cache = try repeatedBlockLuma()
        let first = try NativeMaskAsset(archive: cache, id: nativeID)
        var tree = try Tree(cache.serialized())
        tree["MaskInfo"].children[1]["LumaRange"].payload[27] ^= 0x7f
        let second = try NativeMaskAsset(archive: tree.archive(), id: nativeID)
        XCTAssertEqual(first.raster, second.raster)
        XCTAssertNotEqual(first, second)
        let appended = try cache.settingDrawingMask(.init(id: uuid(81), raster: .init(width: 385, height: 1, pixels: Array(repeating: 7, count: 385))))
        XCTAssertEqual(first, try NativeMaskAsset(archive: appended, id: nativeID))
    }

    func testCrossResolutionLimitsAndAllFreshIDCollisionsRejectWithoutPublishing() throws {
        let source = try graph(), target = try targetWithUnknownData()
        let sourceBytes = source.serialized(), targetBytes = target.serialized()
        let small = try NativeMaskArchive.drawingMasks([.init(id: uuid(90), raster: .init(width: 1, height: 1, pixels: [0]))])
        var calls = 0
        XCTAssertThrowsError(try small.importingMask(from: source, id: rootID, makeUUID: { calls += 1; return UUID() }))
        XCTAssertEqual(calls, 0)
        for limit in [-1, 0, 65 * 70 - 1] {
            XCTAssertThrowsError(try source.isolatingMask(rootID, maximumPixels: limit))
            XCTAssertThrowsError(try NativeMaskAsset(archive: source, id: rootID, maximumPixels: limit))
            XCTAssertThrowsError(try target.importingMask(from: source, id: rootID, maximumPixels: limit,
                                                         makeUUID: { calls += 1; return UUID() }))
        }
        XCTAssertEqual(calls, 0)
        for collision in [rootID, uuid(22), nativeID, uuid(60), uuid(100)] {
            XCTAssertThrowsError(try target.importingMask(from: source, id: rootID, makeUUID: { collision })) {
                XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .invalidReplacementID)
            }
        }
        XCTAssertEqual(source.serialized(), sourceBytes)
        XCTAssertEqual(target.serialized(), targetBytes)
    }

    func testUnsupportedRootsNestedGraphsAndMalformedMapsFailClosed() throws {
        let source = try graph()
        XCTAssertThrowsError(try source.isolatingMask(uuid(22))) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .submaskSelectionUnsupported(self.uuid(22)))
        }
        XCTAssertThrowsError(try source.isolatingMask(uuid(999)))
        for type: UInt32 in [2, 256, 258, .max] {
            var tree = try Tree(NativeMaskPatternFixture.edgeData)
            tree["MaskInfo"].children[1]["MaskType"].payload = words([type])
            let unsupported = try tree.archive()
            XCTAssertThrowsError(try unsupported.isolatingMask(nativeID))
            XCTAssertThrowsError(try NativeMaskAsset(archive: unsupported, id: nativeID))
        }
        for payload in [Data([2]), Data([9, 0]), Data([9, 0xff, 0xff]), Data([0, 1, 1, 1, 1, 1])] {
            var tree = try Tree(NativeMaskPatternFixture.edgeData)
            tree["MaskInfo"].children[1]["Map"].payload = payload
            XCTAssertThrowsError(try tree.archive().isolatingMask(nativeID))
        }
        let drawing = try NativeMaskArchive(data: NativeMaskPatternFixture.edgeData)
        XCTAssertThrowsError(try NativeMaskAsset(archive: drawing, id: nativeID))
        let primitive = try NativeMaskArchive.proceduralMasks([.init(id: uuid(1), width: 65, height: 70,
            parameters: .init(kind: .constant, data: words([Float(1).bitPattern])))])
        XCTAssertThrowsError(try NativeMaskAsset(archive: primitive, id: uuid(1)))
        XCTAssertNoThrow(try primitive.isolatingMask(uuid(1)))
        var nested = try Tree(source.isolatingMask(rootID).serialized())
        let originalChild = nested["MaskInfo"].children[1]["CompositeMask"].children[1]
        var child = originalChild
        child["MaskType"].payload = words([255])
        child.children = child.children.filter { ["UserInfo", "MaskType", "CompParam"].contains($0.name) }
        var grandchild = originalChild
        grandchild.payload = words([0])
        grandchild["UserInfo"]["Info"].payload = Data(uuid(98).uuidString.utf8)
        child.children.append(Tree(name: "CompositeMask", payload: words([1]), children: [grandchild]))
        nested["MaskInfo"].children[1]["CompositeMask"].children[1] = child
        XCTAssertThrowsError(try nested.archive().isolatingMask(rootID))
    }

    func testStructuralTransferKeepsOpaqueCorruptStreamsButAssetRejectsBeforePublication() throws {
        var tree = try Tree(repeatedBlockLuma().serialized())
        tree.replaceBlocks(Array(repeating: Data([0, 17]), count: 4))
        let corrupt = try tree.archive()
        let isolated = try corrupt.isolatingMask(nativeID)
        XCTAssertEqual(try blocks(isolated), [Data([0, 17])])
        let target = try NativeMaskArchive.drawingMasks([.init(id: uuid(90),
            raster: .init(width: 385, height: 1, pixels: Array(repeating: 0, count: 385)))])
        let imported = try target.importingMask(from: corrupt, id: nativeID)
        let fresh = try XCTUnwrap(imported.idMap[nativeID])
        XCTAssertThrowsError(try NativeMaskAsset(archive: isolated, id: nativeID))
        XCTAssertThrowsError(try NativeMaskAsset(archive: imported.archive, id: fresh))
    }

    func testOriginalEngineReadsIsolatedAndMergedCompoundAndLumaWhenOracleConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_COMPOSITE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_COMPOSITE_REFERENCE for native storage readback")
        }
        let library = try XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NativeMaskAsset-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try graph(includeProcedural: false)
        let target = try NativeMaskArchive(data: NativeMaskPatternFixture.edgeData)
        for id in [rootID, uuid(2)] {
            let isolated = try source.isolatingMask(id)
            let merged = try target.importingMask(from: source, id: id)
            for (archive, selected) in [(isolated, id), (merged.archive, try XCTUnwrap(merged.idMap[id]))] {
                let name = UUID().uuidString
                let input = folder.appendingPathComponent(name + ".input.comask")
                let output = folder.appendingPathComponent(name + ".output.comask")
                let gray = folder.appendingPathComponent(name + ".gray8")
                let bytes = archive.serialized()
                try bytes.write(to: input)
                let process = Process(), errors = Pipe()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = [library, "load", input.path, output.path, gray.path, selected.uuidString]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = errors
                try process.run()
                let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
                let asset = try NativeMaskAsset(archive: archive, id: selected)
                XCTAssertEqual(Array(try Data(contentsOf: gray)), asset.raster.pixels)
                let readback = try NativeMaskAsset(archive: NativeMaskArchive(data: Data(contentsOf: output)), id: selected)
                XCTAssertEqual(readback.raster, asset.raster)
                XCTAssertEqual(try readback.archive.nameData(for: selected), try archive.nameData(for: selected))
                XCTAssertEqual(try Data(contentsOf: input), bytes)
            }
        }
    }

    private func graph(includeProcedural: Bool = true) throws -> NativeMaskArchive {
        var source = try NativeMaskArchive(data: NativeMaskPatternFixture.edgeData)
        source = try source.addingCachedLumaMask(.init(id: uuid(2), raster: pattern(offset: 47),
                                                     parameters: lumaParameters(), nameData: Data([0, 255, 19])))
        var composition = try NativeMaskCompositionParameters(opacity: 0.375, mode: .intersect).data
        composition.replaceSubrange(1..<4, with: [0x12, 0x34, 0x56])
        composition.replaceSubrange(12..<16, with: [7, 6, 5, 4])
        var components: [NativeMaskArchive.CompositeSource] = [
            .init(sourceID: nativeID, id: uuid(21)),
            .init(sourceID: uuid(2), id: uuid(22), composition: try NativeMaskCompositionParameters(data: composition))
        ]
        if includeProcedural {
            let procedural: [NativeMaskArchive.ProceduralParameters] = [
                .init(kind: .linear, data: words([Float(1).bitPattern, 0, Float(64).bitPattern, Float(69).bitPattern, Float(0.37).bitPattern]), randomSeed: 7),
                .init(kind: .radial, data: words([Float(32).bitPattern, Float(35).bitPattern, Float(30).bitPattern, 0, 0, Float(25).bitPattern, Float(0.5).bitPattern, 7]), randomSeed: .max),
                .init(kind: .constant, data: words([Float(0.25).bitPattern]))
            ]
            for (index, parameters) in procedural.enumerated() {
                source = try source.settingProceduralMask(.init(id: uuid(3 + index), width: 65, height: 70,
                    parameters: parameters, nameData: Data("procedural \(index)".utf8)))
                components.append(.init(sourceID: uuid(3 + index), id: uuid(23 + index)))
            }
        }
        source = try source.composingMask(rootID, components: components,
            composition: NativeMaskCompositionParameters(opacity: 0.625),
            nameData: Data("{\"MaskGenerator\":\"AISubject\",\"Keep\":\"\(rootID.uuidString)\"}".utf8))
        var tree = try Tree(source.serialized())
        let index = tree["MaskInfo"].children.count - 1
        tree["MaskInfo"].children[index]["CompositeMask"].children[0]["UserInfo"]["Info"].payload = Data(rootID.uuidString.utf8)
        return try tree.archive()
    }

    private func targetWithUnknownData() throws -> NativeMaskArchive {
        let source = try NativeMaskArchive(data: NativeMaskPatternFixture.edgeData)
            .settingDrawingMask(.init(id: uuid(60), raster: pattern(offset: 123)))
        var tree = try Tree(source.serialized())
        tree["MaskInfo"].children[2]["MaskType"].payload = words([999])
        tree.children.append(Tree(name: "Future", payload: Data("unrelated global".utf8)))
        tree["MaskInfo"].children.append(Tree(name: "FutureInfo", payload: Data([1, 2, 3])))
        tree["Blk"].children.append(Tree(name: "FutureBlk", payload: Data([9, 8, 7])))
        tree["Blk"]["Hdr"].payload.replaceSubrange(4..<16, with: Array(11...22))
        return try tree.archive()
    }

    private func repeatedBlockLuma() throws -> NativeMaskArchive {
        let archive = try NativeMaskArchive.cachedLumaMasks([.init(id: nativeID,
            raster: .init(width: 385, height: 1, pixels: Array(repeating: 0, count: 385)),
            parameters: lumaParameters(), nameData: Data([0, 255, 47]))])
        var tree = try Tree(archive.serialized())
        let a = Data([0]) + Data(repeating: 31, count: 4096)
        let b = Data([0]) + Data(repeating: 217, count: 4096)
        tree.replaceBlocks([Data([0]) + Data(repeating: 99, count: 4096), a, a, b])
        tree["MaskInfo"].children[1].children.append(Tree(name: "Map",
            payload: Data([9, 0, 2, 8, 0, 77, 1, 9, 0, 1, 9, 0, 3, 9, 0, 2]), alignment: 0))
        return try tree.archive()
    }

    private func lumaParameters() throws -> NativeLumaRangeParameters {
        var bytes = try NativeLumaRangeParameters(start: 55, end: 190, falloffStart: 0, falloffEnd: 255,
                                                 radius: 3, sensitivity: 80, inverted: true).data
        bytes.replaceSubrange(25..<28, with: [0x12, 0x34, 0x56])
        return try NativeLumaRangeParameters(data: bytes)
    }

    private func pattern(offset: Int) -> NativeMaskArchive.Raster {
        .init(width: 65, height: 70, pixels: (0..<(65 * 70)).map { UInt8(truncatingIfNeeded: $0 * 37 + $0 / 65 + offset) })
    }

    private func uuid(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", value))!
    }

    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } })
    }

    private func blocks(_ archive: NativeMaskArchive) throws -> [Data] {
        let pack = try Tree(archive.serialized())["Blk"]
        let index = Array(pack["Idx"].payload), bytes = pack["dat"].payload
        var offset = 0, result: [Data] = []
        for entry in stride(from: 0, to: index.count, by: 2) {
            let length = Int(index[entry]) | (Int(index[entry + 1]) << 8)
            result.append(Data(bytes.dropFirst(offset).prefix(length)))
            offset += length
        }
        XCTAssertEqual(offset, bytes.count)
        return result
    }

    private final class ConcurrentResults: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [Result<NativeMaskArchive.CloneResult, Error>] = []
        func append(_ result: Result<NativeMaskArchive.CloneResult, Error>) {
            lock.lock(); defer { lock.unlock() }
            storage.append(result)
        }
        var values: [Result<NativeMaskArchive.CloneResult, Error>] {
            lock.lock(); defer { lock.unlock() }
            return storage
        }
    }

    /// Fixture-only XCon inspection/writing keeps production chunk internals
    /// private while allowing exact old-chunk and compressed-storage assertions.
    private struct Tree {
        var name: String
        var payload: Data
        var alignment: UInt8
        var flags: UInt8
        var children: [Tree]
        var raw = Data()

        init(name: String, payload: Data = Data(), alignment: UInt8 = 0x22, flags: UInt8 = 0, children: [Tree] = []) {
            self.name = name; self.payload = payload; self.alignment = alignment
            self.flags = flags; self.children = children
        }

        init(_ data: Data) throws {
            var reader = TreeReader(bytes: Array(data))
            self = try reader.chunk()
            guard reader.offset == data.count else { throw NativeMaskArchive.ArchiveError.malformedContainer }
        }

        subscript(_ name: String) -> Tree {
            get { children.first { $0.name == name }! }
            set { children[children.firstIndex { $0.name == name }!] = newValue }
        }
        var roots: [Tree] { children.filter { $0.name == "MaskIndex" } }
        func archive() throws -> NativeMaskArchive { try NativeMaskArchive(data: encoded()) }

        mutating func replaceBlocks(_ blocks: [Data]) {
            self["Blk"]["Hdr"].payload.replaceSubrange(0..<4, with: (0..<4).map { UInt8(truncatingIfNeeded: blocks.count >> ($0 * 8)) })
            self["Blk"]["Idx"].payload = Data(blocks.flatMap { [UInt8(truncatingIfNeeded: $0.count), UInt8(truncatingIfNeeded: $0.count >> 8)] })
            self["Blk"]["dat"].payload = blocks.reduce(into: Data()) { $0.append($1) }
        }

        func encoded() -> Data {
            var data = Self.number(name.utf8.count) + Data(name.utf8) + Data([flags, alignment])
            let length = Self.number(payload.count)
            if !payload.isEmpty { Self.align(&data, exponent: Int(alignment & 15), extra: length.count) }
            data.append(length); data.append(payload)
            for child in children {
                Self.align(&data, exponent: Int(child.alignment >> 4), extra: 0)
                data.append(child.encoded())
            }
            data.append(0xfe)
            data.append(Self.number(data.count))
            return data
        }

        private static func number(_ input: Int) -> Data {
            var value = input, digits = [UInt8(input & 63)]
            value >>= 6
            while value > 0 { digits.append(UInt8(value & 63)); value >>= 6 }
            digits.reverse()
            if digits.count > 1 { digits[0] |= 0x40; digits[digits.count - 1] |= 0x40 }
            return Data(digits)
        }
        private static func align(_ data: inout Data, exponent: Int, extra: Int) {
            data.append(Data(repeating: 0xff, count: (-(data.count + extra)) & ((1 << exponent) - 1)))
        }
    }

    private struct TreeReader {
        let bytes: [UInt8]
        var offset = 0
        mutating func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= bytes.count - offset else { throw NativeMaskArchive.ArchiveError.malformedContainer }
            defer { offset += count }
            return Data(bytes[offset..<(offset + count)])
        }
        mutating func byte() throws -> UInt8 { try take(1).first! }
        mutating func number() throws -> Int {
            let first = try byte()
            if first < 64 { return Int(first) }
            var value = Int(first & 63)
            for _ in 0..<9 {
                let next = try byte()
                value = (value << 6) | Int(next & 63)
                if next & 64 != 0 { return value }
            }
            throw NativeMaskArchive.ArchiveError.malformedContainer
        }
        mutating func padding() { while offset < bytes.count, bytes[offset] == 0xff { offset += 1 } }
        mutating func chunk() throws -> Tree {
            let start = offset
            let nameLength = try number()
            let name = String(decoding: try take(nameLength), as: UTF8.self)
            let flags = try byte(), alignment = try byte()
            padding()
            let payloadLength = try number()
            let payload = try take(payloadLength)
            var children: [Tree] = []
            while true {
                padding()
                guard offset < bytes.count else { throw NativeMaskArchive.ArchiveError.malformedContainer }
                if bytes[offset] == 0xfe { break }
                children.append(try chunk())
            }
            offset += 1
            let span = offset - start
            guard try number() == span else { throw NativeMaskArchive.ArchiveError.malformedContainer }
            var result = Tree(name: name, payload: payload, alignment: alignment, flags: flags, children: children)
            result.raw = Data(bytes[start..<offset])
            return result
        }
    }
}
