import Foundation
import XCTest
@testable import ImageCore

final class NativeCoverArrowTests: XCTestCase {
    private typealias Tree = NativeCoverMaskTests.Tree
    private let id = NativeCoverArrowFixture.id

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
    static var cases: [(Data, UInt32, UInt32, Int, Int, Int, UInt8)] {
        [(one, 1, 0, 1, 3, 2, 0), (three, 2, 1, 3, 3, 2, 0),
         (zero, 0, 1, 3, 3, 2, 0), (filled, 102, 2, 3, 65, 70, 255)]
    }
}
