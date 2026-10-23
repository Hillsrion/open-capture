import Foundation
import XCTest
@testable import ImageCore

final class NativeLumaRangeArchiveTests: XCTestCase {
    private let first = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let second = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let third = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!

    // Original MaskFromLumaRange -> IC_MaskSave64, synthetic 3x2 RGB16.
    // Contains a compressed block and nonzero opaque parameter padding 12/34/56.
    private let golden = Data(base64Encoded:
        "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8YAQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAEBAAD+Ef//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//CUx1bWFSYW5nZQAi////HAAAgEIAAEBDAAAAAAAAf0MAAAAAAABIQgASNFb+LQNNYXAAAAMJAAD+C/5DU/5ERgNCbGsAIgD/A0hkcgAi/xABAAAAAAAAAAAAAAAAAAAA/hn//wNJZHgAIv8CDQD+CwNkYXQAAA0CoetK8I/vgoFeAKyz/hX+QUf+RkY=")!

    func testFrozenOriginalLumaCacheAndOpaqueParametersDecodeWithoutRGBGuide() throws {
        let archive = try NativeMaskArchive(data: golden)
        let mask = try XCTUnwrap(archive.cachedLumaMask(for: first))
        XCTAssertEqual(mask.raster, .init(width: 3, height: 2, pixels: [161, 255, 255, 77, 255, 255]))
        XCTAssertEqual(mask.parameters.start, 64)
        XCTAssertEqual(mask.parameters.end, 192)
        XCTAssertEqual(mask.parameters.sensitivity, 50)
        XCTAssertEqual(mask.parameters.data.suffix(4), Data([0, 0x12, 0x34, 0x56]))
        XCTAssertEqual(mask.nameData, Data())
        XCTAssertEqual(archive.serialized(), golden)
        XCTAssertEqual(try archive.lumaRangeParameters(for: first), mask.parameters)
        // A cached luma mask is not a drawing or a coordinate-only gradient.
        XCTAssertThrowsError(try archive.proceduralParameters(for: first))
        XCTAssertThrowsError(try archive.raster(for: first))
        XCTAssertThrowsError(try archive.drawingAllocation(for: first))
        XCTAssertThrowsError(try archive.settingDrawingMask(.init(id: first, raster: mask.raster)))
    }

    func testCachedLumaWriterRetainsMultipleRootsOpaqueNamesAndParameters() throws {
        let source = try NativeMaskArchive(data: golden)
        let original = try XCTUnwrap(source.cachedLumaMask(for: first))
        let other = NativeMaskArchive.CachedLumaMask(id: second,
            raster: .init(width: 3, height: 2, pixels: [0, 64, 128, 192, 254, 255]),
            parameters: try parameters(inverted: true), nameData: Data([0, 255, 1, 34]))
        let archive = try NativeMaskArchive.cachedLumaMasks([original, other])
        XCTAssertEqual(archive.masks.map(\.id), [first, second])
        XCTAssertEqual(archive.masks.map(\.index), [0, 1])
        XCTAssertEqual(try archive.cachedLumaMask(for: first), original)
        XCTAssertEqual(try archive.cachedLumaMask(for: second), other)
        let reloaded = try NativeMaskArchive(data: archive.serialized())
        XCTAssertEqual(reloaded.serialized(), archive.serialized())
        XCTAssertEqual(try reloaded.cachedLumaMask(for: second), other)
    }

    func testImmutableCopyPreservesOriginalCacheAndRawParameterRecord() throws {
        let source = try NativeMaskArchive(data: golden)
        let original = try XCTUnwrap(source.cachedLumaMask(for: first))
        let name = Data("{\"MaskGenerator\":\"AISubject\"}".utf8)
        let added = try source.copyingMask(first, to: second, nameData: name)
        let copied = try XCTUnwrap(added.cachedLumaMask(for: second))
        XCTAssertEqual(copied.parameters, original.parameters)
        XCTAssertEqual(copied.raster, original.raster)
        XCTAssertEqual(copied.nameData, name)
        XCTAssertEqual(try added.cachedLumaMask(for: first), original)
        let changed = try added.settingNameData(Data([0, 255, 32]), for: second)
        XCTAssertEqual(try changed.cachedLumaMask(for: first), original)
        XCTAssertEqual(try changed.cachedLumaMask(for: second)?.raster, original.raster)
        XCTAssertEqual(try changed.cachedLumaMask(for: second)?.parameters, original.parameters)
        XCTAssertEqual(try changed.nameData(for: second), Data([0, 255, 32]))
        XCTAssertEqual(source.serialized(), golden)
        XCTAssertThrowsError(try added.copyingMask(first, to: second))
        XCTAssertThrowsError(try added.copyingMask(third, to: UUID()))
    }

    func testWriterAndCacheReaderRejectInvalidDimensionsMissingIDsAndLimits() throws {
        let parameters = try parameters()
        let mask = NativeMaskArchive.CachedLumaMask(id: first, raster: .init(width: 1, height: 1, pixels: [255]), parameters: parameters)
        XCTAssertThrowsError(try NativeMaskArchive.cachedLumaMasks([]))
        XCTAssertThrowsError(try NativeMaskArchive.cachedLumaMasks([mask, mask]))
        XCTAssertThrowsError(try NativeMaskArchive.cachedLumaMasks([mask], maximumPixels: 0))
        XCTAssertThrowsError(try NativeMaskArchive.cachedLumaMasks([
            mask, .init(id: second, raster: .init(width: 2, height: 1, pixels: [0, 255]), parameters: parameters)
        ]))
        let archive = try NativeMaskArchive(data: golden)
        XCTAssertThrowsError(try archive.cachedLumaMask(for: first, maximumPixels: 5))
        XCTAssertThrowsError(try archive.cachedLumaMask(for: second))
        let drawing = try NativeMaskArchive.drawingMasks([.init(id: first, raster: mask.raster)])
        XCTAssertNil(try drawing.cachedLumaMask(for: first))
        XCTAssertNil(try drawing.lumaRangeParameters(for: first))
    }

    func testCorruptLumaChunkFailsClosedInsteadOfReturningItsDrawingCache() throws {
        let original = try XCTUnwrap(NativeMaskArchive(data: golden).lumaRangeParameters(for: first))
        for offset in [0, 4, 8, 12, 16, 20] {
            var parameters = original.data
            parameters.replaceSubrange(offset..<(offset + 4), with: [0, 0, 0x80, 0x7f])
            var data = golden
            let range = try XCTUnwrap(data.range(of: original.data))
            data.replaceSubrange(range, with: parameters)
            XCTAssertThrowsError(try NativeMaskArchive(data: data).cachedLumaMask(for: first))
        }
        var invalidBool = golden
        let range = try XCTUnwrap(invalidBool.range(of: original.data))
        invalidBool[range.lowerBound + 24] = 2
        XCTAssertThrowsError(try NativeMaskArchive(data: invalidBool).cachedLumaMask(for: first))
        var unknown = golden
        let name = try XCTUnwrap(unknown.range(of: Data("LumaRange".utf8)))
        unknown[name.lowerBound] = 0x58
        XCTAssertThrowsError(try NativeMaskArchive(data: unknown).cachedLumaMask(for: first))
    }

    private func parameters(inverted: Bool = false) throws -> NativeLumaRangeParameters {
        try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255,
                                      radius: 5, sensitivity: 70, inverted: inverted)
    }
}
