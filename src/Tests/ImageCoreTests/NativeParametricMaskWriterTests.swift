import Foundation
import XCTest
@testable import ImageCore

final class NativeParametricMaskWriterTests: XCTestCase {
    private typealias Parameters = NativeMaskArchive.ProceduralParameters
    private typealias ProceduralMask = NativeMaskArchive.ProceduralMask
    private let first = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let second = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let third = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!

    func testEveryFrozenNativeGoldenIsWrittenByteForByteAndRetrievesRawMetadata() throws {
        XCTAssertEqual(NativeParametricMaskFixture.goldens.count, 14)
        for golden in NativeParametricMaskFixture.goldens {
            let parameters = parameters(for: golden)
            let mask = ProceduralMask(id: first, width: golden.width, height: golden.height, parameters: parameters)
            let archive = try NativeMaskArchive.proceduralMasks([mask])
            XCTAssertEqual(archive.serialized(), golden.archive, golden.name)
            XCTAssertEqual(try archive.proceduralParameters(for: first), parameters, golden.name)
            let original = try NativeMaskArchive(data: golden.archive)
            XCTAssertEqual(try original.proceduralParameters(for: first), parameters, golden.name)
            XCTAssertEqual(try original.settingProceduralMask(mask).serialized(), golden.archive, golden.name)
            let raster = try parameters.raster(width: golden.width, height: golden.height)
            XCTAssertEqual(raster.width, golden.width, golden.name)
            XCTAssertEqual(raster.height, golden.height, golden.name)
            XCTAssertEqual(raster.pixels, golden.pixels, golden.name)
            XCTAssertEqual(try archive.raster(for: first), raster, golden.name)
            XCTAssertEqual(try archive.settingProceduralMask(mask).serialized(), golden.archive, golden.name)
        }
    }

    func testRadialUInt32FlagsSeedsSignedZeroAndCodablePreserveRawBytes() throws {
        let golden = try XCTUnwrap(NativeParametricMaskFixture.goldens.first { $0.name == "radial-inverted" })
        for flag: UInt32 in [0, 1, 2, 0x80000000, .max] {
            for seed: UInt32 in [0, 1, 0x80000000, .max] {
                var data = golden.parameters
                data.replaceSubrange(28..<32, with: words([flag]))
                data.replaceSubrange(0..<4, with: words([(-Float(0)).bitPattern]))
                let parameters = Parameters(kind: .radial, data: data, randomSeed: seed)
                let decoded = try JSONDecoder().decode(Parameters.self, from: JSONEncoder().encode(parameters))
                XCTAssertEqual(decoded, parameters)
                let archive = try NativeMaskArchive.proceduralMasks([
                    .init(id: first, width: 17, height: 13, parameters: decoded)
                ])
                XCTAssertEqual(try archive.proceduralParameters(for: first), parameters)
                XCTAssertEqual(try node("RadialGradient", in: archive.serialized()).payload, data)
                let mask = try node("MaskIndex", in: archive.serialized())
                let seeds = mask.children.filter { $0.name == "RandSeed" }
                XCTAssertEqual(seeds.count, seed == 0 ? 0 : 1)
                if let saved = seeds.first { XCTAssertEqual(saved.payload, Data([1, 0, 0, 0]) + words([seed])) }
                if flag != 0 {
                    var normalized = data
                    normalized.replaceSubrange(28..<32, with: words([1]))
                    let reference = Parameters(kind: .radial, data: normalized, randomSeed: seed)
                    XCTAssertEqual(try parameters.raster(width: 17, height: 13), try reference.raster(width: 17, height: 13))
                }
            }
        }
    }

    func testMixedProceduralRootsHaveSharedDimensionsIndicesEmptyBlocksAndOpaqueNames() throws {
        let parameters = representativeParameters()
        let ids = [third, first, second]
        let names = [Data([0, 255, 31]), Data(repeating: 0x81, count: 257), Data()]
        let archive = try NativeMaskArchive.proceduralMasks(zip(ids, parameters).enumerated().map { index, pair in
            .init(id: pair.0, width: 17, height: 13, parameters: pair.1, nameData: names[index])
        })
        XCTAssertEqual(archive.masks.map(\.id), ids)
        XCTAssertEqual(archive.masks.map(\.index), [0, 1, 2])
        let tree = try fixture(archive.serialized())
        let roots = try XCTUnwrap(tree.find("MaskInfo")).children.filter { $0.name == "MaskIndex" }
        for index in roots.indices {
            XCTAssertEqual(try archive.proceduralParameters(for: ids[index]), parameters[index])
            XCTAssertEqual(try archive.raster(for: ids[index]), try parameters[index].raster(width: 17, height: 13))
            XCTAssertEqual(try XCTUnwrap(roots[index].find("Name")).payload, names[index])
            XCTAssertFalse(roots[index].children.contains { $0.name == "Map" })
        }
        XCTAssertEqual(try XCTUnwrap(tree.find("Hdr")).payload, words([3, 17, 13, 12, 0, 0]))
        let blocks = try XCTUnwrap(tree.find("Blk"))
        XCTAssertEqual(try XCTUnwrap(blocks.find("Hdr")).payload, Data(repeating: 0, count: 16))
        XCTAssertEqual(try XCTUnwrap(blocks.find("Idx")).payload, Data())
        XCTAssertEqual(try XCTUnwrap(blocks.find("dat")).payload, Data())
    }

    func testNoOpRetainsExplicitZeroSeedAndChangedParametersRetainUserdataAndCompParam() throws {
        let golden = try XCTUnwrap(NativeParametricMaskFixture.goldens.first { $0.name == "linear-half-zero-seed" })
        let comp = words([1, Float(0.375).bitPattern, 0x80000000, 7])
        let name = Data([0, 255]) + Data(repeating: 0x7b, count: 300)
        var bytes = try editing(golden.archive, "MaskIndex") {
            $0.children.insert(.init(name: "RandSeed", payload: Data([1, 0, 0, 0]) + self.words([0])), at: 2)
        }
        bytes = try editing(bytes, "CompParam") { $0.payload = comp }
        bytes = try editing(bytes, "Name") { $0.payload = name }
        let source = try NativeMaskArchive(data: bytes)
        let unchanged = ProceduralMask(id: first, width: 17, height: 13, parameters: parameters(for: golden),
                                       nameData: Data("must not overwrite type-1 userdata".utf8))
        XCTAssertEqual(try source.settingProceduralMask(unchanged).serialized(), bytes)
        let newParameters = try XCTUnwrap(representativeParameters().first { $0.kind == .radial })
        let changed = try source.settingProceduralMask(.init(id: first, width: 17, height: 13, parameters: newParameters))
        XCTAssertEqual(try changed.proceduralParameters(for: first), newParameters)
        XCTAssertEqual(try node("UserInfo", in: changed.serialized()).raw, try node("UserInfo", in: bytes).raw)
        XCTAssertEqual(try node("CompParam", in: changed.serialized()).raw, try node("CompParam", in: bytes).raw)
        XCTAssertEqual(try node("Name", in: changed.serialized()).payload, name)
        XCTAssertEqual(source.serialized(), bytes)
    }

    func testEveryProceduralKindTransitionRemovesOldPayloadAndSeedWithoutAddingMap() throws {
        let all = representativeParameters()
        for sourceParameters in all {
            let source = try NativeMaskArchive.proceduralMasks([
                .init(id: first, width: 17, height: 13, parameters: sourceParameters, nameData: Data([0, 255]))
            ])
            for destination in all {
                let request = ProceduralMask(id: first, width: 17, height: 13, parameters: destination)
                let changed = try source.settingProceduralMask(request)
                XCTAssertEqual(try changed.proceduralParameters(for: first), destination)
                XCTAssertEqual(try changed.raster(for: first), try destination.raster(width: 17, height: 13))
                let root = try node("MaskIndex", in: changed.serialized())
                let payloads = root.children.filter { ["ConstantFill", "LinearGradient", "RadialGradient"].contains($0.name) }
                XCTAssertEqual(payloads.count, 1)
                XCTAssertEqual(payloads.first?.payload, destination.data)
                XCTAssertFalse(root.children.contains { $0.name == "Map" })
                XCTAssertEqual(root.children.filter { $0.name == "RandSeed" }.count, destination.randomSeed == 0 ? 0 : 1)
                XCTAssertEqual(try node("Blk", in: changed.serialized()).raw, try node("Blk", in: source.serialized()).raw)
                XCTAssertEqual(try changed.settingProceduralMask(request).serialized(), changed.serialized())
            }
        }
    }

    func testCopyOnWriteInheritsExactNativeMetadataAcrossAllProceduralKindsAndPreservesSource() throws {
        let all = representativeParameters()
        let name = Data([0, 255]) + Data(first.uuidString.utf8) + Data(repeating: 0x81, count: 4200)
        let comp = words([1, Float(0.375).bitPattern, 0x80000000, 7])
        for original in all {
            let initial = try NativeMaskArchive.proceduralMasks([
                .init(id: first, width: 17, height: 13, parameters: original, nameData: name),
                .init(id: second, width: 17, height: 13, parameters: all[1])
            ])
            var tree = try fixture(try editing(initial.serialized(), "CompParam") { $0.payload = comp })
            tree.children.append(.init(name: "Future", payload: Data(first.uuidString.utf8)))
            XCTAssertTrue(tree.edit("MaskInfo") { $0.children.append(.init(name: "FutureInfo", payload: Data([3, 2, 1]))) })
            let bytes = tree.encoded()
            let archive = try NativeMaskArchive(data: bytes)
            let oldRoots = try node("MaskInfo", in: bytes).children.filter { $0.name == "MaskIndex" }
            let oldUser = try XCTUnwrap(oldRoots[0].find("UserInfo"))
            var expectedUser = oldUser.raw
            let uuidRange = try XCTUnwrap(expectedUser.range(of: Data(first.uuidString.utf8)))
            expectedUser.replaceSubrange(uuidRange, with: Data(third.uuidString.utf8))
            for destination in all {
                let request = ProceduralMask(id: third, width: 17, height: 13, parameters: destination,
                                             nameData: Data("must not overwrite inherited userdata".utf8))
                let changed = try archive.settingProceduralMask(request, copyingMetadataFrom: first)
                XCTAssertEqual(changed.masks.map(\.id), [first, second, third])
                XCTAssertEqual(changed.masks.map(\.index), [0, 1, 2])
                XCTAssertEqual(try changed.proceduralParameters(for: first), original)
                XCTAssertEqual(try changed.proceduralParameters(for: third), destination)
                XCTAssertEqual(try changed.raster(for: third), try destination.raster(width: 17, height: 13))
                let roots = try node("MaskInfo", in: changed.serialized()).children.filter { $0.name == "MaskIndex" }
                XCTAssertEqual(roots[0].raw, oldRoots[0].raw)
                XCTAssertEqual(roots[1].raw, oldRoots[1].raw)
                XCTAssertEqual(roots[2].payload, words([2]))
                XCTAssertEqual(try XCTUnwrap(roots[2].find("UserInfo")).raw, expectedUser)
                XCTAssertEqual(try XCTUnwrap(roots[2].find("Name")).raw, try XCTUnwrap(oldRoots[0].find("Name")).raw)
                XCTAssertEqual(try XCTUnwrap(roots[2].find("CompParam")).raw, try XCTUnwrap(oldRoots[0].find("CompParam")).raw)
                XCTAssertEqual(try XCTUnwrap(roots[2].find("MaskType")).payload, words([destination.kind.rawValue]))
                let payloads = roots[2].children.filter { ["ConstantFill", "LinearGradient", "RadialGradient", "Map"].contains($0.name) }
                XCTAssertEqual(payloads.map(\.name), [payloadName(destination.kind)])
                XCTAssertEqual(payloads.first?.payload, destination.data)
                let seeds = roots[2].children.filter { $0.name == "RandSeed" }
                XCTAssertEqual(seeds.count, destination.randomSeed == 0 ? 0 : 1)
                if let seed = seeds.first { XCTAssertEqual(seed.payload, Data([1, 0, 0, 0]) + words([destination.randomSeed])) }
                for name in ["Blk", "Future", "FutureInfo"] {
                    XCTAssertEqual(try node(name, in: changed.serialized()).raw, try node(name, in: bytes).raw)
                }
                XCTAssertEqual(try changed.settingProceduralMask(request).serialized(), changed.serialized())
                XCTAssertEqual(archive.serialized(), bytes)
            }
        }
    }

    func testCopyingDrawingMetadataRetainsDeltaMapAndOldBlocksWithoutCopyingMapIntoProceduralRoot() throws {
        let comp = words([1, Float(0.25).bitPattern, 17, 9])
        var bytes = try editing(NativeMaskPatternFixture.data, "Name") { $0.payload = Data([0, 255, 128]) }
        bytes = try editing(bytes, "CompParam") { $0.payload = comp }
        let archive = try NativeMaskArchive(data: bytes)
        let original = try archive.raster(for: first)
        XCTAssertNil(try archive.proceduralParameters(for: first))
        let parameters = representativeParameters()[2]
        let changed = try archive.settingProceduralMask(.init(id: second, width: 128, height: 128, parameters: parameters),
                                                       copyingMetadataFrom: first)
        let roots = try node("MaskInfo", in: changed.serialized()).children.filter { $0.name == "MaskIndex" }
        XCTAssertEqual(roots[0].raw, try node("MaskIndex", in: bytes).raw)
        XCTAssertEqual(try changed.raster(for: first), original)
        XCTAssertEqual(try changed.proceduralParameters(for: second), parameters)
        XCTAssertFalse(roots[1].children.contains { $0.name == "Map" })
        XCTAssertEqual(try XCTUnwrap(roots[1].find("Name")).raw, try node("Name", in: bytes).raw)
        XCTAssertEqual(try XCTUnwrap(roots[1].find("CompParam")).raw, try node("CompParam", in: bytes).raw)
        XCTAssertEqual(try node("Map", in: changed.serialized()).raw, try node("Map", in: bytes).raw)
        XCTAssertEqual(try node("Blk", in: changed.serialized()).raw, try node("Blk", in: bytes).raw)
        XCTAssertEqual(archive.serialized(), bytes)
    }

    func testDrawingCopyOnWriteRetainsProceduralSourceNameAndCompositionForClearAndPaint() throws {
        let name = Data([0, 255]) + Data(first.uuidString.utf8)
        let comp = words([1, Float(0.375).bitPattern, 0x80000000, 7])
        for parameters in representativeParameters() {
            let source = try NativeMaskArchive.proceduralMasks([
                .init(id: first, width: 17, height: 13, parameters: parameters, nameData: name)
            ])
            let bytes = try editing(source.serialized(), "CompParam") { $0.payload = comp }
            let archive = try NativeMaskArchive(data: bytes)
            for value: UInt8 in [0, 127, 255] {
                let raster = NativeMaskArchive.Raster(width: 17, height: 13, pixels: Array(repeating: value, count: 221))
                let changed = try archive.settingDrawingMask(.init(id: second, raster: raster), copyingMetadataFrom: first)
                let roots = try node("MaskInfo", in: changed.serialized()).children.filter { $0.name == "MaskIndex" }
                XCTAssertEqual(roots[0].raw, try node("MaskIndex", in: bytes).raw)
                XCTAssertEqual(try XCTUnwrap(roots[1].find("Name")).payload, name)
                XCTAssertEqual(try XCTUnwrap(roots[1].find("CompParam")).payload, comp)
                XCTAssertEqual(try changed.proceduralParameters(for: first), parameters)
                XCTAssertNil(try changed.proceduralParameters(for: second))
                XCTAssertEqual(try changed.raster(for: second), raster)
                XCTAssertEqual(archive.serialized(), bytes)
            }
        }
    }

    func testExplicitRasterizationChangesTypeEvenWhenEverySampleIsUnchangedAndPadsPartialBlocks() throws {
        for value: Float in [0, 0.5, 1] {
            let parameters = NativeMaskArchive.ProceduralParameters(kind: .constant, data: words([value.bitPattern]))
            let source = try NativeMaskArchive.proceduralMasks([
                .init(id: first, width: 8, height: 8, parameters: parameters, nameData: Data([0, 255, 7]))
            ])
            let pixels = try source.raster(for: first)
            let explicit = try source.settingDrawingMask(.init(id: first, raster: pixels, zeroPadEdges: true))
            XCTAssertNil(try explicit.proceduralParameters(for: first))
            XCTAssertEqual(try explicit.raster(for: first), pixels)
            XCTAssertEqual(try node("Name", in: explicit.serialized()).payload, Data([0, 255, 7]))
            XCTAssertEqual(try node("CompParam", in: explicit.serialized()).raw, try node("CompParam", in: source.serialized()).raw)
            XCTAssertEqual(try explicit.settingDrawingMask(.init(id: first, raster: pixels, zeroPadEdges: true)).serialized(), explicit.serialized())
            if value != 0 {
                XCTAssertFalse(try node("Blk", in: explicit.serialized()).find("dat")!.payload.isEmpty)
            }
            let copied = try source.settingDrawingMask(.init(id: second, raster: pixels, zeroPadEdges: true), copyingMetadataFrom: first)
            XCTAssertEqual(try copied.proceduralParameters(for: first), parameters)
            XCTAssertNil(try copied.proceduralParameters(for: second))
            XCTAssertEqual(try copied.raster(for: second), pixels)
        }
    }

    func testNameDataUpdatesPreserveGeometryMapsBlocksCompositionAndOpaqueOtherRoots() throws {
        let initial = try NativeMaskArchive(data: NativeMaskPatternFixture.data)
        let name = Data(#"{"MaskGenerator":"AISkin","SkinOptions":{},"Keep":1}"#.utf8)
        let source = try initial.settingNameData(name, for: first)
        let clean = try NativeMaskMetadata.removingAI(from: name)
        let changed = try source.settingNameData(clean, for: first)
        XCTAssertEqual(try changed.nameData(for: first), clean)
        XCTAssertEqual(try changed.raster(for: first), try source.raster(for: first))
        for part in ["Map", "Blk", "CompParam"] {
            XCTAssertEqual(try node(part, in: changed.serialized()).raw, try node(part, in: source.serialized()).raw)
        }
        XCTAssertEqual(try changed.settingNameData(clean, for: first).serialized(), changed.serialized())
        XCTAssertEqual(try source.nameData(for: first), name)
    }

    func testMetadataOnlyRootCopyPreservesSourceAllocationParametersAndUnknownGlobalData() throws {
        for parameters in representativeParameters() {
            let source = try NativeMaskArchive.proceduralMasks([
                .init(id: first, width: 17, height: 13, parameters: parameters, nameData: Data("old metadata".utf8)),
                .init(id: second, width: 17, height: 13, parameters: parameters)
            ])
            var tree = try fixture(source.serialized())
            tree.children.append(.init(name: "Future", payload: Data([0, 255, 7])))
            let original = try NativeMaskArchive(data: tree.encoded())
            let changed = try original.copyingMask(first, to: third, nameData: Data("new metadata".utf8))
            XCTAssertEqual(changed.masks.map(\.id), [first, second, third])
            XCTAssertEqual(try changed.proceduralParameters(for: third), parameters)
            XCTAssertEqual(try changed.nameData(for: first), Data("old metadata".utf8))
            XCTAssertEqual(try changed.nameData(for: third), Data("new metadata".utf8))
            let oldRoots = try node("MaskInfo", in: original.serialized()).children.filter { $0.name == "MaskIndex" }
            let newRoots = try node("MaskInfo", in: changed.serialized()).children.filter { $0.name == "MaskIndex" }
            XCTAssertEqual(newRoots[0].raw, oldRoots[0].raw)
            XCTAssertEqual(newRoots[1].raw, oldRoots[1].raw)
            XCTAssertEqual(try node("Blk", in: changed.serialized()).raw, try node("Blk", in: original.serialized()).raw)
            XCTAssertEqual(try node("Future", in: changed.serialized()).raw, try node("Future", in: original.serialized()).raw)
        }
    }

    func testMissingNameIsPreservedAndMetadataCopyRejectsMissingOrDuplicateIdentities() throws {
        let source = try NativeMaskArchive.proceduralMasks([.init(id: first, width: 17, height: 13, parameters: representativeParameters()[0])])
        let bytes = try editing(source.serialized(), "UserInfo") { $0.children.removeAll { $0.name == "Name" } }
        let absent = try NativeMaskArchive(data: bytes)
        XCTAssertEqual(try absent.nameData(for: first), Data())
        XCTAssertEqual(try absent.settingNameData(Data(), for: first).serialized(), bytes)
        let copy = try absent.copyingMask(first, to: second)
        XCTAssertEqual(try copy.nameData(for: second), Data())
        XCTAssertNil(try node("MaskInfo", in: copy.serialized()).children.filter { $0.name == "MaskIndex" }.last?.find("Name"))
        XCTAssertThrowsError(try absent.copyingMask(first, to: first))
        XCTAssertThrowsError(try absent.copyingMask(second, to: third))
        XCTAssertThrowsError(try absent.settingNameData(Data([1]), for: second))
        XCTAssertThrowsError(try absent.nameData(for: second))
    }

    func testDrawingMetadataCopyRefusesMissingSourceOrConflictingExistingDestination() throws {
        let archive = try NativeMaskArchive.proceduralMasks([
            .init(id: first, width: 17, height: 13, parameters: representativeParameters()[0])
        ])
        let raster = NativeMaskArchive.Raster(width: 17, height: 13, pixels: Array(repeating: 0, count: 221))
        XCTAssertThrowsError(try archive.settingDrawingMask(.init(id: second, raster: raster), copyingMetadataFrom: third))
        XCTAssertThrowsError(try archive.settingDrawingMask(.init(id: first, raster: raster), copyingMetadataFrom: second))
    }

    func testCopyingMetadataKeepsAbsentNameAndRejectsMissingSourceOrConflictingExistingDestination() throws {
        let parameters = representativeParameters()[1]
        let initial = try NativeMaskArchive.proceduralMasks([
            .init(id: first, width: 17, height: 13, parameters: parameters)
        ])
        let bytes = try editing(initial.serialized(), "UserInfo") { $0.children.removeAll { $0.name == "Name" } }
        let archive = try NativeMaskArchive(data: bytes)
        let request = ProceduralMask(id: second, width: 17, height: 13, parameters: parameters, nameData: Data([1, 2]))
        let changed = try archive.settingProceduralMask(request, copyingMetadataFrom: first, maximumPixels: 221)
        let roots = try node("MaskInfo", in: changed.serialized()).children.filter { $0.name == "MaskIndex" }
        XCTAssertEqual(try XCTUnwrap(roots[1].find("UserInfo")).children.map(\.name), ["Info"])
        XCTAssertThrowsError(try archive.settingProceduralMask(request, copyingMetadataFrom: third)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .maskNotFound(self.third))
        }
        XCTAssertThrowsError(try archive.settingProceduralMask(request, copyingMetadataFrom: second)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .maskNotFound(self.second))
        }
        XCTAssertThrowsError(try archive.settingProceduralMask(request, copyingMetadataFrom: first, maximumPixels: 220))
        XCTAssertThrowsError(try archive.settingProceduralMask(.init(id: second, width: 18, height: 13, parameters: parameters),
                                                             copyingMetadataFrom: first))
        XCTAssertThrowsError(try changed.settingProceduralMask(request, copyingMetadataFrom: first)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .invalidReplacementID)
        }
        XCTAssertEqual(try changed.settingProceduralMask(request, copyingMetadataFrom: second).serialized(), changed.serialized())
        XCTAssertEqual(archive.serialized(), bytes)
    }

    func testMixedDrawingMapsOldBlocksUnknownSubtreesAndUnrelatedRootsSurviveWrites() throws {
        let drawing = try NativeMaskArchive(data: NativeMaskPatternFixture.data)
        let originalRaster = try drawing.raster(for: first)
        XCTAssertNil(try drawing.proceduralParameters(for: first))
        let parameters = representativeParameters()
        let mixed = try drawing.settingProceduralMask(.init(id: second, width: 128, height: 128, parameters: parameters[1]))
        var tree = try fixture(mixed.serialized())
        tree.children.append(.init(name: "Future", payload: Data([0, 255]), children: [
            .init(name: "Info", payload: Data(first.uuidString.utf8))
        ]))
        XCTAssertTrue(tree.edit("MaskInfo") {
            $0.children.append(.init(name: "FutureInfo", payload: Data([1, 2, 3])))
            let index = $0.children.lastIndex { $0.name == "MaskIndex" }!
            $0.children[index].children.append(.init(name: "ZoneData", payload: Data([9, 8, 7])))
        })
        let bytes = tree.encoded()
        let source = try NativeMaskArchive(data: bytes)
        XCTAssertThrowsError(try source.proceduralParameters(for: second))
        let added = try source.settingProceduralMask(.init(id: third, width: 128, height: 128, parameters: parameters[2]))
        XCTAssertEqual(added.masks.map(\.id), [first, second, third])
        XCTAssertEqual(added.masks.map(\.index), [0, 1, 2])
        XCTAssertEqual(try added.raster(for: first), originalRaster)
        XCTAssertNil(try added.proceduralParameters(for: first))
        for name in ["Blk", "Future", "FutureInfo", "Map", "ZoneData"] {
            XCTAssertEqual(try node(name, in: added.serialized()).raw, try node(name, in: bytes).raw, name)
        }
        let oldRoots = try node("MaskInfo", in: bytes).children.filter { $0.name == "MaskIndex" }
        let newRoots = try node("MaskInfo", in: added.serialized()).children.filter { $0.name == "MaskIndex" }
        XCTAssertEqual(newRoots[0].raw, oldRoots[0].raw)
        XCTAssertEqual(newRoots[1].raw, oldRoots[1].raw)
        let converted = try added.settingProceduralMask(.init(id: first, width: 128, height: 128, parameters: parameters[0]))
        XCTAssertEqual(try converted.proceduralParameters(for: first), parameters[0])
        XCTAssertEqual(try converted.proceduralParameters(for: third), parameters[2])
        XCTAssertFalse(try node("MaskIndex", in: converted.serialized()).children.contains { $0.name == "Map" })
        XCTAssertEqual(try node("Blk", in: converted.serialized()).raw, try node("Blk", in: bytes).raw)
        XCTAssertEqual(source.serialized(), bytes)
        XCTAssertEqual(drawing.serialized(), NativeMaskPatternFixture.data)
    }

    func testSeedOnlyUpdatesKeepGeometryAndSupportReturningToUnditheredZero() throws {
        for original in representativeParameters() {
            var archive = try NativeMaskArchive.proceduralMasks([
                .init(id: first, width: 17, height: 13, parameters: original)
            ])
            for seed: UInt32 in [1, .max, 0x80000000, 0] {
                let padded = Data([0xff]) + original.data + Data([0xff])
                let parameters = Parameters(kind: original.kind, data: padded.dropFirst().dropLast(), randomSeed: seed)
                let request = ProceduralMask(id: first, width: 17, height: 13, parameters: parameters)
                archive = try archive.settingProceduralMask(request)
                XCTAssertEqual(try archive.proceduralParameters(for: first), parameters)
                XCTAssertEqual(try node(payloadName(original.kind), in: archive.serialized()).payload, original.data)
                XCTAssertEqual(try archive.raster(for: first), try parameters.raster(width: 17, height: 13))
                XCTAssertEqual(try archive.settingProceduralMask(request).serialized(), archive.serialized())
                let seeds = try node("MaskIndex", in: archive.serialized()).children.filter { $0.name == "RandSeed" }
                XCTAssertEqual(seeds.count, seed == 0 ? 0 : 1)
                if let saved = seeds.first { XCTAssertEqual(saved.payload, Data([1, 0, 0, 0]) + words([seed])) }
            }
        }
    }

    func testMetadataAndWriterDoNotAllocateImageSizedCoverage() throws {
        let width = Int(Int32.max), height = Int(Int32.max)
        let parameters = Parameters(kind: .constant, data: words([Float(0.5).bitPattern]))
        let mask = ProceduralMask(id: first, width: width, height: height, parameters: parameters)
        let archive = try NativeMaskArchive.proceduralMasks([mask], maximumPixels: Int.max)
        XCTAssertLessThan(archive.serialized().count, 1024)
        XCTAssertEqual(try archive.proceduralParameters(for: first), parameters)
        XCTAssertThrowsError(try parameters.raster(width: width, height: height))
        XCTAssertEqual(try archive.settingProceduralMask(mask, maximumPixels: Int.max).serialized(), archive.serialized())
        let replacement = Parameters(kind: .constant, data: words([Float(0.75).bitPattern]))
        let changed = try archive.settingProceduralMask(.init(id: first, width: width, height: height, parameters: replacement),
                                                       maximumPixels: Int.max)
        XCTAssertEqual(try changed.proceduralParameters(for: first), replacement)
        XCTAssertLessThan(changed.serialized().count, 1024)
    }

    func testDimensionsLimitsDuplicateIDsAndSharedHeaderFailClosed() throws {
        let parameters = representativeParameters()[1]
        let mask = ProceduralMask(id: first, width: 17, height: 13, parameters: parameters)
        let source = try NativeMaskArchive.proceduralMasks([mask], maximumPixels: 221)
        XCTAssertThrowsError(try NativeMaskArchive.proceduralMasks([]))
        XCTAssertThrowsError(try NativeMaskArchive.proceduralMasks([mask, mask])) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .duplicateMaskID)
        }
        for maximum in [-1, 0, 220] {
            XCTAssertThrowsError(try NativeMaskArchive.proceduralMasks([mask], maximumPixels: maximum))
            XCTAssertThrowsError(try source.settingProceduralMask(mask, maximumPixels: maximum))
            XCTAssertThrowsError(try parameters.raster(width: 17, height: 13, maximumPixels: maximum))
        }
        for (width, height) in [(0, 1), (-1, 1), (1, 0), (Int.max, Int.max), (Int(Int32.max) + 1, 1)] {
            let bad = ProceduralMask(id: first, width: width, height: height, parameters: parameters)
            XCTAssertThrowsError(try NativeMaskArchive.proceduralMasks([bad], maximumPixels: Int.max))
            XCTAssertThrowsError(try source.settingProceduralMask(bad, maximumPixels: Int.max))
            XCTAssertThrowsError(try parameters.raster(width: width, height: height, maximumPixels: Int.max))
        }
        let resized = ProceduralMask(id: second, width: 18, height: 13, parameters: parameters)
        XCTAssertThrowsError(try NativeMaskArchive.proceduralMasks([mask, resized]))
        XCTAssertThrowsError(try source.settingProceduralMask(resized))
        let badHeaderWords: [(Int, UInt32)] = [(4, 0), (8, .max), (12, 1), (16, 1), (20, 1)]
        for (offset, value) in badHeaderWords {
            let corrupt = try editing(source.serialized(), "Hdr") { $0.payload.replaceSubrange(offset..<(offset + 4), with: self.words([value])) }
            let archive = try NativeMaskArchive(data: corrupt)
            XCTAssertThrowsError(try archive.proceduralParameters(for: first))
            XCTAssertThrowsError(try archive.settingProceduralMask(mask))
        }
        XCTAssertEqual(try source.proceduralParameters(for: first), parameters)
    }

    func testBadPayloadLengthsAndEveryNonfiniteParameterFailMetadataWritingAndRasterization() throws {
        for parameters in representativeParameters() {
            let mask = ProceduralMask(id: first, width: 17, height: 13, parameters: parameters)
            let bytes = try NativeMaskArchive.proceduralMasks([mask]).serialized()
            let name = payloadName(parameters.kind)
            for size in Array(0..<parameters.data.count) + [parameters.data.count + 1] {
                let bad = Parameters(kind: parameters.kind, data: Data(repeating: 0, count: size))
                XCTAssertThrowsError(try bad.raster(width: 1, height: 1))
                XCTAssertThrowsError(try NativeMaskArchive.proceduralMasks([.init(id: first, width: 17, height: 13, parameters: bad)]))
                let corrupt = try editing(bytes, name) { $0.payload = bad.data }
                let archive = try NativeMaskArchive(data: corrupt)
                XCTAssertThrowsError(try archive.proceduralParameters(for: first))
                XCTAssertThrowsError(try archive.settingProceduralMask(mask))
                XCTAssertThrowsError(try archive.settingProceduralMask(.init(id: second, width: 17, height: 13, parameters: parameters),
                                                                     copyingMetadataFrom: first))
            }
            let floatCount = parameters.kind == .radial ? 7 : parameters.data.count / 4
            for offset in stride(from: 0, to: floatCount * 4, by: 4) {
                for value in [Float.nan, Float.infinity, -Float.infinity] {
                    var data = parameters.data
                    data.replaceSubrange(offset..<(offset + 4), with: words([value.bitPattern]))
                    let bad = Parameters(kind: parameters.kind, data: data)
                    XCTAssertThrowsError(try bad.raster(width: 1, height: 1))
                    XCTAssertThrowsError(try NativeMaskArchive.proceduralMasks([.init(id: first, width: 17, height: 13, parameters: bad)]))
                    let corrupt = try editing(bytes, name) { $0.payload = data }
                    let archive = try NativeMaskArchive(data: corrupt)
                    XCTAssertThrowsError(try archive.proceduralParameters(for: first))
                    XCTAssertThrowsError(try archive.settingProceduralMask(mask))
                    XCTAssertThrowsError(try archive.settingProceduralMask(.init(id: second, width: 17, height: 13, parameters: parameters),
                                                                         copyingMetadataFrom: first))
                }
            }
        }
    }

    func testMalformedSeedsChildrenAndDrawingMapsAreNotFlattened() throws {
        let parameters = representativeParameters()[1]
        let request = ProceduralMask(id: first, width: 17, height: 13, parameters: parameters)
        let source = try NativeMaskArchive.proceduralMasks([request]).serialized()
        var corruptions: [Data] = []
        for payload in [Data(), Data(repeating: 0, count: 7), Data([2, 0, 0, 0]) + words([7]),
                        Data([1, 0, 1, 0]) + words([7]), Data([1, 1, 0, 0]) + words([7])] {
            corruptions.append(try editing(source, "RandSeed") { $0.payload = payload })
        }
        corruptions.append(try editing(source, "MaskIndex") { $0.children.append($0.children.first { $0.name == "RandSeed" }!) })
        corruptions.append(try editing(source, "MaskIndex") { $0.children.append($0.children.first { $0.name == "CompParam" }!) })
        corruptions.append(try editing(source, "MaskIndex") { $0.children.append(.init(name: "Map", payload: Data([0, 0]))) })
        corruptions.append(try editing(source, "RandSeed") { $0.name = "ZoneData" })
        corruptions.append(try editing(source, "LinearGradient") { $0.children.append(.init(name: "Future")) })
        corruptions.append(try editing(source, "RandSeed") { $0.children.append(.init(name: "Future")) })
        corruptions.append(try editing(source, "CompParam") { $0.payload = Data(repeating: 0, count: 15) })
        corruptions.append(try editing(source, "CompParam") { $0.payload.replaceSubrange(4..<8, with: self.words([Float.nan.bitPattern])) })
        corruptions.append(try editing(source, "Name") { $0.children.append(.init(name: "Future")) })
        corruptions.append(try editing(source, "UserInfo") { $0.children.append(.init(name: "Future")) })
        corruptions.append(try editing(source, "UserInfo") { $0.children.append($0.children.first { $0.name == "Name" }!) })
        for bytes in corruptions {
            let archive = try NativeMaskArchive(data: bytes)
            XCTAssertThrowsError(try archive.proceduralParameters(for: first))
            XCTAssertThrowsError(try archive.settingProceduralMask(request))
            XCTAssertThrowsError(try archive.settingProceduralMask(.init(id: second, width: 17, height: 13, parameters: parameters),
                                                                 copyingMetadataFrom: first))
            XCTAssertEqual(archive.serialized(), bytes)
        }
        let raster = NativeMaskArchive.Raster(width: 17, height: 13, pixels: Array(repeating: 127, count: 221))
        let drawing = try NativeMaskArchive.drawingMasks([.init(id: first, raster: raster)]).serialized()
        for payload in [Data(), Data([0]), Data([2, 127]), Data([9, 0, 0]), Data([0, 127, 1])] {
            let bytes = try editing(drawing, "Map") { $0.payload = payload }
            let archive = try NativeMaskArchive(data: bytes)
            XCTAssertThrowsError(try archive.proceduralParameters(for: first))
            XCTAssertThrowsError(try archive.settingProceduralMask(request))
            XCTAssertThrowsError(try archive.settingProceduralMask(.init(id: second, width: 17, height: 13, parameters: parameters),
                                                                 copyingMetadataFrom: first))
        }
    }

    func testUnknownCompositeFaceAndNestedSelectionsFailButUnrelatedCompositeIsPreserved() throws {
        let parameters = representativeParameters()[1]
        let request = ProceduralMask(id: first, width: 17, height: 13, parameters: parameters)
        let bytes = try NativeMaskArchive.proceduralMasks([request]).serialized()
        for type: UInt32 in [2, 5, 6, 7, 0x100, .max] {
            let unsupported = try editing(bytes, "MaskType") { $0.payload = self.words([type]) }
            let archive = try NativeMaskArchive(data: unsupported)
            XCTAssertThrowsError(try archive.proceduralParameters(for: first))
            XCTAssertThrowsError(try archive.settingProceduralMask(request))
            XCTAssertThrowsError(try archive.settingProceduralMask(.init(id: second, width: 17, height: 13, parameters: parameters),
                                                                 copyingMetadataFrom: first))
        }
        var submask = try node("MaskIndex", in: bytes)
        XCTAssertTrue(submask.edit("Info") { $0.payload = Data(self.second.uuidString.utf8) })
        let compound = try editing(bytes, "MaskIndex") {
            $0.children.removeAll { ["LinearGradient", "RandSeed"].contains($0.name) }
            XCTAssertTrue($0.edit("MaskType") { $0.payload = self.words([0xff]) })
            $0.children.append(.init(name: "CompositeMask", payload: self.words([1]), children: [submask]))
        }
        let archive = try NativeMaskArchive(data: compound)
        XCTAssertThrowsError(try archive.proceduralParameters(for: first))
        XCTAssertThrowsError(try archive.settingProceduralMask(request))
        let copyRequest = ProceduralMask(id: third, width: 17, height: 13, parameters: parameters)
        XCTAssertThrowsError(try archive.settingProceduralMask(copyRequest, copyingMetadataFrom: first))
        XCTAssertThrowsError(try archive.settingProceduralMask(copyRequest, copyingMetadataFrom: second)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .submaskSelectionUnsupported(self.second))
        }
        XCTAssertThrowsError(try archive.proceduralParameters(for: second)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .submaskSelectionUnsupported(self.second))
        }
        XCTAssertThrowsError(try archive.settingProceduralMask(.init(id: second, width: 17, height: 13, parameters: parameters))) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .submaskSelectionUnsupported(self.second))
        }
        XCTAssertThrowsError(try archive.proceduralParameters(for: third)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .maskNotFound(self.third))
        }
        let added = try archive.settingProceduralMask(.init(id: third, width: 17, height: 13, parameters: parameters))
        XCTAssertEqual(try node("MaskIndex", in: added.serialized()).raw, try node("MaskIndex", in: compound).raw)
        XCTAssertEqual(try added.proceduralParameters(for: third), parameters)
        XCTAssertEqual(archive.serialized(), compound)
    }

    private func parameters(for golden: NativeParametricMaskFixture.Golden) -> Parameters {
        let kind: Parameters.Kind
        switch golden.type {
        case "constant": kind = .constant
        case "linear": kind = .linear
        case "radial": kind = .radial
        default: preconditionFailure("Unknown frozen fixture kind")
        }
        return .init(kind: kind, data: golden.parameters,
                     randomSeed: golden.type == "constant" || golden.name.hasSuffix("zero-seed") ? 0 : 7)
    }

    private func representativeParameters() -> [Parameters] {
        ["constant-half", "linear-half", "radial-normal"].map { name in
            parameters(for: NativeParametricMaskFixture.goldens.first { $0.name == name }!)
        }
    }

    private func payloadName(_ kind: Parameters.Kind) -> String {
        switch kind {
        case .constant: return "ConstantFill"
        case .linear: return "LinearGradient"
        case .radial: return "RadialGradient"
        }
    }

    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } })
    }

    private func node(_ name: String, in data: Data) throws -> FixtureChunk {
        try XCTUnwrap(fixture(data).find(name))
    }

    private func editing(_ data: Data, _ name: String, _ body: (inout FixtureChunk) -> Void) throws -> Data {
        var tree = try fixture(data)
        XCTAssertTrue(tree.edit(name, body))
        return tree.encoded()
    }

    // Test-only chunk surgery makes corrupt/unsupported fixtures without relying
    // on a production writer to create the semantics that it must reject.
    private struct FixtureChunk {
        var name: String
        var payload = Data()
        var children: [FixtureChunk] = []
        var flags: UInt8 = 0
        var alignment: UInt8 = 0x22
        var raw = Data()

        func find(_ name: String) -> FixtureChunk? {
            if self.name == name { return self }
            for child in children { if let found = child.find(name) { return found } }
            return nil
        }

        mutating func edit(_ name: String, _ body: (inout FixtureChunk) -> Void) -> Bool {
            if self.name == name { body(&self); return true }
            for index in children.indices { if children[index].edit(name, body) { return true } }
            return false
        }

        func encoded() -> Data {
            var result = number(name.utf8.count) + Data(name.utf8) + Data([flags, alignment])
            let length = number(payload.count)
            if !payload.isEmpty { pad(&result, exponent: Int(alignment & 15), extra: length.count) }
            result.append(length)
            result.append(payload)
            for child in children {
                pad(&result, exponent: Int(child.alignment >> 4), extra: 0)
                result.append(child.encoded())
            }
            result.append(0xfe)
            result.append(number(result.count))
            return result
        }

        private func pad(_ data: inout Data, exponent: Int, extra: Int) {
            data.append(Data(repeating: 0xff, count: (-(data.count + extra)) & ((1 << exponent) - 1)))
        }

        private func number(_ value: Int) -> Data {
            var value = value, digits = [UInt8(value & 63)]
            value >>= 6
            while value != 0 { digits.append(UInt8(value & 63)); value >>= 6 }
            digits.reverse()
            if digits.count > 1 { digits[0] |= 64; digits[digits.count - 1] |= 64 }
            return Data(digits)
        }
    }

    private func fixture(_ data: Data) throws -> FixtureChunk {
        enum Failure: Error { case malformed }
        let bytes = Array(data)
        var offset = 0
        func byte() throws -> UInt8 {
            guard offset < bytes.count else { throw Failure.malformed }
            defer { offset += 1 }
            return bytes[offset]
        }
        func number() throws -> Int {
            let first = try byte()
            if first < 64 { return Int(first) }
            guard first < 128 else { throw Failure.malformed }
            var value = Int(first & 63)
            for _ in 1..<10 {
                let next = try byte()
                guard next < 128, value <= Int.max >> 6 else { throw Failure.malformed }
                value = value << 6 | Int(next & 63)
                if next & 64 != 0 { return value }
            }
            throw Failure.malformed
        }
        func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= bytes.count - offset else { throw Failure.malformed }
            defer { offset += count }
            return Data(bytes[offset..<(offset + count)])
        }
        func padding() { while offset < bytes.count, bytes[offset] == 0xff { offset += 1 } }
        func read() throws -> FixtureChunk {
            let start = offset
            let name = try XCTUnwrap(String(data: take(number()), encoding: .utf8))
            let flags = try byte(), alignment = try byte()
            padding()
            let payload = try take(number())
            var children: [FixtureChunk] = []
            padding()
            while offset < bytes.count, bytes[offset] != 0xfe {
                children.append(try read())
                padding()
            }
            guard try byte() == 0xfe else { throw Failure.malformed }
            let span = offset - start
            guard try number() == span else { throw Failure.malformed }
            return FixtureChunk(name: name, payload: payload, children: children, flags: flags,
                                alignment: alignment, raw: Data(bytes[start..<offset]))
        }
        let result = try read()
        guard offset == bytes.count else { throw Failure.malformed }
        return result
    }
}
