import Foundation
import XCTest
@testable import ImageCore

final class NativeCompositeMaskTests: XCTestCase {
    private let a = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let b = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let root = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let c = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private let d = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!

    // Original IC_MaskCompositionSet + CompositeBuild + Save64 on a 3x2 Luma
    // and drawing. The second component has opacity .5, opaque padding and word7.
    private let golden = Data(base64Encoded:
        "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8YAQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQzMzMzMzMzMy0zMzMzLTQzMzMtODMzMy0zMzMzMzMzMzMzMzP+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBP8AAAD+Ef//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//DUNvbXBvc2l0ZU1hc2sAIv///wQCAAAACU1hc2tJbmRleAAi////BAAAAAAIVXNlckluZm8AIgAESW5mbwAiJDExMTExMTExLTExMTEtNDExMS04MTExLTExMTExMTExMTExMf4t//8ETmFtZQAiAP4J/kFH////CE1hc2tUeXBlACIEAQEAAP4R//8JQ29tcFBhcmFtACL///8QARI0VgAAgD8AAAAABwAAAP4h//8JTHVtYVJhbmdlACL///8cAACAQgAAQEMAAAAAAAB/QwAAAAAAAEhCABI0Vv4tA01hcAAAAwkAAP4L/kNT////CU1hc2tJbmRleAAi////BAEAAAAIVXNlckluZm8AIgAESW5mbwAiJDIyMjIyMjIyLTIyMjItNDIyMi04MjIyLTIyMjIyMjIyMjIyMv4t//8ETmFtZQAiAP4J/kFH////CE1hc2tUeXBlACIEAAAAAP4R//8JQ29tcFBhcmFtACL///8QARI0VgAAAD8CAAAABwAAAP4hA01hcAAAAgBA/gr+QmL+RlX+SHD+SWP///8DQmxrACIA/wNIZHIAIv8QAQAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACL/Ag0A/gsDZGF0AAANAqHrSvCP74KBXgCss/4V/kFH/ktm")!

    func testComposingACompoundRefusesCloneAndHealCoverSourcesInEveryPosition() throws {
        // The measured engine law (the geometry oracle's cover-deposit
        // golden, all 8 variants): IC_MaskCompositeBuild refuses a
        // clone/heal cover operand with status 4 in every position - its
        // own log line reads "does not currently support clone/heal layers
        // inside of a composite mask" - so no compound can contain a cover
        // child, and the port's compose must refuse both cover kinds.
        for data in [NativeCoverArrowFixture.one, NativeCoverArrowFixture.three] {
            let cover = try NativeMaskArchive(data: data)
            let coverID = NativeCoverArrowFixture.id
            XCTAssertNotNil(try cover.coverMetadata(for: coverID),
                            "the fixture is a cover-carrying drawing")
            XCTAssertThrowsError(try cover.composingMask(root, components: [
                .init(sourceID: coverID, id: c)
            ]))
            // A cover source is also refused as a NON-first component.
            let drawing = try NativeMaskArchive.drawingMasks(
                [.init(id: b, raster: .init(width: 3, height: 2,
                                             pixels: Array(repeating: 30, count: 6)))])
            XCTAssertThrowsError(try drawing.composingMask(root, components: [
                .init(sourceID: b, id: d), .init(sourceID: coverID, id: c)
            ]))
        }
    }

    func testRawCompositionLayoutPaddingSignedZeroAndCodableAreRetained() throws {
        var data = try NativeMaskCompositionParameters(opacity: -0.0, mode: .subtract).data
        data.replaceSubrange(1..<4, with: [0x12, 0x34, 0x56])
        data.replaceSubrange(12..<16, with: [7, 0, 0, 0])
        let parameters = try NativeMaskCompositionParameters(data: data)
        XCTAssertTrue(parameters.enabled)
        XCTAssertEqual(parameters.opacity.bitPattern, Float(-0.0).bitPattern)
        XCTAssertEqual(parameters.mode, .subtract)
        XCTAssertEqual(parameters.data, data)
        XCTAssertEqual(try JSONDecoder().decode(NativeMaskCompositionParameters.self,
            from: JSONEncoder().encode(parameters)), parameters)
        for invalid in [Data(), data.dropLast(), data + Data([0])] {
            XCTAssertThrowsError(try NativeMaskCompositionParameters(data: Data(invalid)))
        }
        data[0] = 2
        XCTAssertThrowsError(try NativeMaskCompositionParameters(data: data))
        XCTAssertThrowsError(try JSONDecoder().decode(NativeMaskCompositionParameters.self, from: JSONEncoder().encode(data)))
        for opacity: Float in [.nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try NativeMaskCompositionParameters(opacity: opacity))
        }
    }

    func testBlendModesMatchFrozenNativeRawPixels() throws {
        let base: [UInt8] = [161, 255, 255, 77, 255, 255]
        let expected: [[UInt8]] = [
            [185, 255, 255, 122, 255, 255], [121, 191, 191, 58, 191, 191],
            [40, 64, 64, 19, 64, 64], base, [64, 64, 64, 64, 64, 64], [97, 191, 191, 13, 191, 191]
        ]
        for mode in NativeMaskCompositionParameters.Mode.allCases {
            XCTAssertEqual(try NativeMaskCompositionParameters.blending(Array(repeating: 64, count: 6), over: base, mode: mode), expected[Int(mode.rawValue)])
        }
        XCTAssertThrowsError(try NativeMaskCompositionParameters.blending([0], over: [], mode: .add))
    }

    func testFrozenOriginalCompoundRetainsLumaDrawingAndCompParamWithoutFlattening() throws {
        let archive = try NativeMaskArchive(data: golden)
        let compound = try XCTUnwrap(archive.compositeMask(for: root))
        XCTAssertEqual(compound.width, 3)
        XCTAssertEqual(compound.height, 2)
        XCTAssertEqual(compound.components.map(\.id), [a, b])
        XCTAssertEqual(compound.components[1].composition.opacity, 0.5)
        XCTAssertEqual(compound.components[1].composition.mode, .intersect)
        XCTAssertEqual(compound.components[1].composition.data.prefix(4), Data([1, 0x12, 0x34, 0x56]))
        XCTAssertEqual(compound.components[1].composition.data.suffix(4), Data([7, 0, 0, 0]))
        let luma = try XCTUnwrap(compound.components[0].archive.cachedLumaMask(for: a))
        XCTAssertEqual(luma.parameters.data.suffix(4), Data([0, 0x12, 0x34, 0x56]))
        XCTAssertEqual(luma.raster.pixels, [161, 255, 255, 77, 255, 255])
        XCTAssertEqual(try compound.rawRaster().pixels, [40, 64, 64, 19, 64, 64])
        XCTAssertEqual(try archive.compositionParameters(for: b), compound.components[1].composition)
        XCTAssertEqual(archive.serialized(), golden)
        // Existing generic mutation paths must not mistake a compound for drawing.
        XCTAssertThrowsError(try archive.raster(for: root))
        XCTAssertThrowsError(try archive.proceduralParameters(for: root))
        XCTAssertThrowsError(try archive.cachedLumaMask(for: a))
    }

    func testAppendingAndCopyingCompoundPreservesOldRootsMasksAndOpaqueNames() throws {
        let ra = NativeMaskArchive.Raster(width: 3, height: 2, pixels: [0, 64, 128, 192, 254, 255])
        let rb = NativeMaskArchive.Raster(width: 3, height: 2, pixels: [255, 192, 128, 64, 0, 1])
        let nameA = Data([0, 255, 7]), nameB = Data("opaque source".utf8)
        let source = try NativeMaskArchive.drawingMasks([.init(id: a, raster: ra, nameData: nameA), .init(id: b, raster: rb, nameData: nameB)])
        let bytes = source.serialized()
        let graph = try source.composingMask(root, components: [
            .init(sourceID: a, id: c), .init(sourceID: b, id: d, composition: NativeMaskCompositionParameters(mode: .subtract))
        ], nameData: Data("root metadata".utf8))
        let compound = try XCTUnwrap(graph.compositeMask(for: root))
        XCTAssertEqual(graph.masks.map(\.id), [a, b, root])
        XCTAssertEqual(compound.components.map(\.id), [c, d])
        XCTAssertEqual(compound.components.map(\.nameData), [nameA, nameB])
        XCTAssertEqual(try graph.raster(for: a), ra)
        XCTAssertEqual(try graph.raster(for: b), rb)
        XCTAssertEqual(try compound.rawRaster().pixels, [0, 0, 0, 128, 254, 254])
        let copyID = UUID()
        let copied = try graph.copyingMask(root, to: copyID, nameData: Data([0, 255]))
        let copy = try XCTUnwrap(copied.compositeMask(for: copyID))
        XCTAssertEqual(try copy.rawRaster(), try compound.rawRaster())
        XCTAssertTrue(Set(copy.components.map(\.id)).isDisjoint(with: [a, b, c, d, root]))
        XCTAssertEqual(copy.components.map(\.nameData), [nameA, nameB])
        XCTAssertEqual(copy.nameData, Data([0, 255]))
        XCTAssertEqual(try copied.compositeMask(for: root)?.nameData, Data("root metadata".utf8))
        XCTAssertEqual(try copied.settingNameData(Data([1, 2]), for: copyID).compositeMask(for: copyID)?.nameData, Data([1, 2]))
        XCTAssertEqual(source.serialized(), bytes)
    }

    func testComputedLumaIsAddedToSharedPackAndReplacesComponentWithoutChangingSource() throws {
        let source = try NativeMaskArchive(data: golden)
        let original = try XCTUnwrap(source.compositeMask(for: root))
        let newLumaID = UUID(), newRootID = UUID(), firstID = UUID(), secondID = UUID()
        var data = try NativeLumaRangeParameters(start: 70, end: 190, falloffStart: 5, falloffEnd: 250,
                                                radius: 16, sensitivity: 80, inverted: true).data
        data.replaceSubrange(25..<28, with: [0xab, 0xcd, 0xef])
        let luma = NativeMaskArchive.CachedLumaMask(id: newLumaID,
            raster: .init(width: 3, height: 2, pixels: [255, 0, 127, 64, 200, 3]),
            parameters: try NativeLumaRangeParameters(data: data), nameData: Data([0, 255, 2]))
        let added = try source.addingCachedLumaMask(luma)
        let changed = try added.composingMask(newRootID, components: [
            .init(sourceID: newLumaID, id: firstID, composition: original.components[0].composition),
            .init(sourceID: b, id: secondID)
        ], composition: original.composition, copyingMetadataFrom: root)
        let updated = try XCTUnwrap(changed.compositeMask(for: newRootID))
        let component = try XCTUnwrap(updated.components.first)
        XCTAssertEqual(try component.archive.cachedLumaMask(for: firstID)?.parameters.data, data)
        XCTAssertEqual(try component.archive.cachedLumaMask(for: firstID)?.raster, luma.raster)
        XCTAssertEqual(updated.components[1].composition, original.components[1].composition)
        XCTAssertEqual(try changed.compositeMask(for: root)?.rawRaster(), try original.rawRaster())
        XCTAssertEqual(try changed.cachedLumaMask(for: newLumaID), luma)
        XCTAssertEqual(try source.compositeMask(for: root)?.components.map(\.id), [a, b])
        XCTAssertEqual(source.serialized(), golden)
    }

    func testFirstEnabledComponentIsCopiedAndRawOpacityIsNotInvented() throws {
        let pixels: [UInt8] = [0, 63, 127, 255]
        let source = try NativeMaskArchive.drawingMasks([
            .init(id: a, raster: .init(width: 4, height: 1, pixels: [255, 255, 255, 255])),
            .init(id: b, raster: .init(width: 4, height: 1, pixels: pixels))
        ])
        for opacity: Float in [-1, 0, 0.375, 1, 2] {
            let graph = try source.composingMask(UUID(), components: [
                .init(sourceID: a, id: UUID(), composition: NativeMaskCompositionParameters(enabled: false)),
                .init(sourceID: b, id: UUID(), composition: NativeMaskCompositionParameters(opacity: opacity, mode: .subtract))
            ])
            XCTAssertEqual(try graph.compositeMask(for: graph.masks.last!.id)?.rawRaster().pixels, pixels)
        }
        let disabled = try source.composingMask(root, components: [
            .init(sourceID: a, id: c, composition: NativeMaskCompositionParameters(enabled: false)),
            .init(sourceID: b, id: d, composition: NativeMaskCompositionParameters(enabled: false))
        ])
        XCTAssertEqual(try disabled.compositeMask(for: root)?.rawRaster().pixels, [0, 0, 0, 0])
    }

    func testComponentViewsShareBlockStorageAndStillSerializeValidArchives() throws {
        let raster = NativeMaskArchive.Raster(width: 513, height: 257,
            pixels: (0..<(513 * 257)).map { UInt8(truncatingIfNeeded: $0 * 37 + ($0 / 513) * 19) })
        let source = try NativeMaskArchive.drawingMasks([.init(id: a, raster: raster)])
        let graph = try source.composingMask(root, components: (0..<16).map { _ in .init(sourceID: a, id: UUID()) })
        let compound = try XCTUnwrap(graph.compositeMask(for: root))
        // Test the actual retained Data storage, not a timing/RSS threshold that
        // can pass accidentally after temporary whole-pack copies are released.
        func blocks(_ archive: NativeMaskArchive) throws -> Data {
            let children = try XCTUnwrap(Mirror(reflecting: archive).descendant("root", "children") as? [Any])
            let block = try XCTUnwrap(children.first { Mirror(reflecting: $0).descendant("identifier") as? Data == Data("Blk".utf8) })
            let fields = try XCTUnwrap(Mirror(reflecting: block).descendant("children") as? [Any])
            let dat = try XCTUnwrap(fields.first { Mirror(reflecting: $0).descendant("identifier") as? Data == Data("dat".utf8) })
            return try XCTUnwrap(Mirror(reflecting: dat).descendant("payload") as? Data)
        }
        let shared = try blocks(graph)
        XCTAssertGreaterThan(shared.count, 1024)
        try shared.withUnsafeBytes { expected in
            for component in compound.components {
                let retained = try blocks(component.archive)
                retained.withUnsafeBytes { actual in XCTAssertEqual(actual.baseAddress, expected.baseAddress) }
                let bytes = component.archive.serialized()
                let reloaded = try NativeMaskArchive(data: bytes)
                XCTAssertEqual(reloaded.masks.map(\.id), [component.id])
                XCTAssertEqual(try reloaded.raster(for: component.id), raster)
                XCTAssertEqual(reloaded.serialized(), bytes)
            }
        }
    }

    func testExplicitPixelLimitSurvivesCompoundMetadataCopyWithoutRasterAllocation() throws {
        let width = 12000, height = 6000, limit = width * height
        let constant = NativeMaskArchive.ProceduralParameters(kind: .constant, data: Data([0, 0, 0, 63]))
        let source = try NativeMaskArchive.proceduralMasks([
            .init(id: a, width: width, height: height, parameters: constant)
        ], maximumPixels: limit)
        let graph = try source.composingMask(root, components: [.init(sourceID: a, id: c)],
                                            nameData: Data("metadata".utf8), maximumPixels: limit)
        let copyID = UUID()
        let copy = try graph.composingMask(copyID, components: [.init(sourceID: c, id: UUID())],
                                           copyingMetadataFrom: root, maximumPixels: limit)
        XCTAssertEqual(try copy.compositeMask(for: copyID, maximumPixels: limit)?.nameData, Data("metadata".utf8))
        XCTAssertThrowsError(try copy.compositeMask(for: copyID))
        XCTAssertThrowsError(try graph.composingMask(UUID(), components: [.init(sourceID: c, id: UUID())],
                                                    copyingMetadataFrom: root, maximumPixels: limit - 1))
        XCTAssertLessThan(copy.serialized().count, 4096)
    }

    func testGradientComponentsRetainExactParametersSeedsAndFrozenCoverage() throws {
        for fixture in NativeParametricMaskFixture.goldens where fixture.type == "linear" || fixture.type == "radial" {
            let original = try NativeMaskArchive(data: fixture.archive)
            let parameters = try XCTUnwrap(original.proceduralParameters(for: a))
            let source = try original.settingDrawingMask(.init(id: b,
                raster: .init(width: fixture.width, height: fixture.height,
                              pixels: Array(repeating: 127, count: fixture.width * fixture.height))))
            for mode in NativeMaskCompositionParameters.Mode.allCases {
                let graph = try source.composingMask(root, components: [
                    .init(sourceID: a, id: c), .init(sourceID: b, id: d, composition: NativeMaskCompositionParameters(mode: mode))
                ])
                let compound = try XCTUnwrap(graph.compositeMask(for: root))
                XCTAssertEqual(try compound.components[0].archive.proceduralParameters(for: c), parameters)
                XCTAssertEqual(try compound.components[0].archive.raster(for: c).pixels, fixture.pixels)
                let expected = try NativeMaskCompositionParameters.blending(
                    Array(repeating: 127, count: fixture.width * fixture.height), over: fixture.pixels, mode: mode)
                XCTAssertEqual(try compound.rawRaster().pixels, expected, "\(fixture.name) \(mode)")
                XCTAssertEqual(try graph.proceduralParameters(for: a), parameters)
            }
            XCTAssertEqual(original.serialized(), fixture.archive)
        }
    }

    func testNestedGraphsBadIdentitiesMissingSourcesAndLimitsAreRejected() throws {
        let source = try NativeMaskArchive(data: golden)
        XCTAssertThrowsError(try source.composingMask(root, components: [.init(sourceID: a, id: UUID())]))
        XCTAssertThrowsError(try source.composingMask(UUID(), components: []))
        XCTAssertThrowsError(try source.composingMask(UUID(), components: [.init(sourceID: UUID(), id: UUID())]))
        XCTAssertThrowsError(try source.composingMask(UUID(), components: [.init(sourceID: root, id: UUID())]))
        XCTAssertThrowsError(try source.composingMask(UUID(), components: [.init(sourceID: a, id: b)]))
        XCTAssertThrowsError(try source.composingMask(c, components: [.init(sourceID: a, id: c)]))
        XCTAssertThrowsError(try source.composingMask(UUID(), components: [.init(sourceID: a, id: c), .init(sourceID: b, id: c)]))
        XCTAssertThrowsError(try source.compositeMask(for: root, maximumPixels: 5))
        XCTAssertThrowsError(try source.compositeMask(for: root)?.rawRaster(maximumPixels: 5))
        XCTAssertThrowsError(try source.compositionParameters(for: UUID()))
        XCTAssertThrowsError(try source.addingCachedLumaMask(.init(id: a, raster: .init(width: 3, height: 2, pixels: [0, 0, 0, 0, 0, 0]),
            parameters: NativeLumaRangeParameters(start: 0, end: 255, falloffStart: 0, falloffEnd: 255))))
    }
}
