import Foundation
import XCTest
@testable import ImageCore

final class NativeCoverMaskTests: XCTestCase {
    private let first = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let second = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    // Native Save64 pair:3x2, empty cover1 + filled cover102. SHA-256
    // e6170a9a7571857a8ba220f4495e9dfa3eefe304a358af244636c4e87763de73
    private let pair = Data(base64Encoded:
        "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
        "AgAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTEx" +
        "MTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
        "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAQAAAAAAAAD+Ff4j" +
        "/kJ9/wlNYXNrSW5kZXgAIv///wQBAAAACFVzZXJJbmZvACIABEluZm8AIiQyMjIyMjIyMi0yMjIyLTQyMjItODIyMi0yMjIy" +
        "MjIyMjIyMjL+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/" +
        "AAAAAAAAAAD+IQNNYXAAAAIA//4K////BUNvdmVyACIA////A0hkcgAi/wwCAAEAZgAAAAAAAAD+Ff4j/kNJ/kZ8//8DQmxr" +
        "ACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5IbQ=="
    )!

    func testNativeMetadataAndRawDrawingAreNotGenericRepairRasterSemantics() throws {
        let source = try NativeMaskArchive(data: pair)
        XCTAssertEqual(source.serialized(), pair)
        for (id, index, type, pixel) in [(first, 0, 1, UInt8(0)), (second, 1, 102, UInt8(255))] {
            let metadata = try XCTUnwrap(source.coverMetadata(for: id))
            XCTAssertEqual(metadata.maskIndex, UInt16(index))
            XCTAssertEqual(metadata.type, UInt32(type))
            XCTAssertEqual(metadata.arrowCount, 0)
            XCTAssertThrowsError(try source.raster(for: id))
            XCTAssertThrowsError(try source.proceduralParameters(for: id))
            let raw = try source.coveredDrawingRaster(for: id)
            XCTAssertEqual(raw.width, 3); XCTAssertEqual(raw.height, 2)
            XCTAssertEqual(raw.pixels, Array(repeating: pixel, count: 6))
            let asset = try NativeMaskAsset(archive: source, id: id)
            XCTAssertEqual(asset.coverMetadata?.type, UInt32(type))
            XCTAssertEqual(asset.coverMetadata?.maskIndex, 0)
            XCTAssertEqual(asset.raster, raw)
            XCTAssertEqual(asset.archive.masks.map(\.index), [0])
            XCTAssertEqual(try asset.archive.isolatingMask(id).serialized(), asset.data)
        }
    }

    func testOrdinaryDrawingHasNoCoverMetadataAndRemainsAnOrdinaryRaster() throws {
        let drawing = try NativeMaskArchive.drawingMasks([.init(id: first,
            raster: .init(width: 3, height: 2, pixels: [0, 0, 0, 0, 0, 0]))])
        XCTAssertNil(try drawing.coverMetadata(for: first))
        XCTAssertEqual(try drawing.raster(for: first).pixels, Array(repeating: 0, count: 6))
        XCTAssertThrowsError(try drawing.coveredDrawingRaster(for: first))
    }

    func testIsolationAndRepeatedImportRemapCoverSeparatelyFromUUIDAndMapBlocks() throws {
        let source = try NativeMaskArchive(data: pair)
        var target = try source.isolatingMask(first)
        for index in 1...5 {
            let previous = target.serialized()
            let imported = try target.importingMask(from: source, id: second)
            let id = try XCTUnwrap(imported.idMap[second])
            XCTAssertNotEqual(id, second)
            XCTAssertEqual(try imported.archive.coverMetadata(for: id)?.maskIndex, UInt16(index))
            XCTAssertEqual(try imported.archive.coverMetadata(for: id)?.type, 102)
            XCTAssertEqual(try imported.archive.coveredDrawingRaster(for: id).pixels, Array(repeating: 255, count: 6))
            XCTAssertEqual(target.serialized(), previous)
            target = imported.archive
        }
        XCTAssertEqual(try target.coverMetadata(for: first)?.type, 1)
        XCTAssertEqual(source.serialized(), pair)
    }

    func testSelectiveCloneRemapsClonedAndRetainedRootsBeforeNativeExport() throws {
        let source = try NativeMaskArchive(data: pair)
        let result = try source.cloningMasks([second, first, second], preservingMaskIDs: [first])
        XCTAssertEqual(result.idMaps.count, 3)
        XCTAssertEqual(result.archive.masks.count, 4)
        for (index, mask) in result.archive.masks.enumerated() {
            XCTAssertEqual(try result.archive.coverMetadata(for: mask.id)?.maskIndex, UInt16(index))
            XCTAssertEqual(try result.archive.coverMetadata(for: mask.id)?.type, index.isMultiple(of: 2) ? 102 : 1)
            XCTAssertEqual(try result.archive.coveredDrawingRaster(for: mask.id).pixels,
                Array(repeating: index.isMultiple(of: 2) ? 255 : 0, count: 6))
        }
        XCTAssertEqual(result.archive.masks.last?.id, first)
        XCTAssertEqual(source.serialized(), pair)
    }

    func testCoveredPartialDeltaDrawingKeepsCompressedStorageAndEveryRawPixel() throws {
        let original = try NativeMaskArchive(data: NativeMaskPatternFixture.edgeData)
        let expected = try original.raster(for: first)
        var tree = try Tree(NativeMaskPatternFixture.edgeData)
        let cover = try Tree(pair)["MaskInfo"]["MaskIndex"]["Cover"]
        tree["MaskInfo"]["MaskIndex"].children.append(cover)
        let source = try NativeMaskArchive(data: tree.encoded())
        XCTAssertEqual(try source.coveredDrawingRaster(for: first), expected)
        let asset = try NativeMaskAsset(archive: source, id: first)
        XCTAssertEqual(asset.raster, expected)
        XCTAssertEqual(try Tree(asset.data)["Blk"]["dat"].payload, tree["Blk"]["dat"].payload)
        XCTAssertEqual(try Tree(asset.data)["MaskInfo"]["MaskIndex"]["Map"].payload,
                       tree["MaskInfo"]["MaskIndex"]["Map"].payload)
    }

    func testMalformedOrUnprovenCoverCannotAcquireAnAssetOrRenumberBeforeUUIDAllocation() throws {
        let mutations: [(inout Tree) -> Void] = [
            { $0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"].payload[0] = 3 },
            { $0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"].payload[2] = 1 },
            { $0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"].payload[4] = 0 },
            { $0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"].payload[4] = 3 },
            { $0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"].payload[8] = 1 },
            { $0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"].payload.append(0) },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].payload = Data([1]) },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].flags = 0xc0 },
            { $0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"].alignment = 0 },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].children.append(Tree(name: "Vec", payload: Data(repeating: 0, count: 24))) },
            { $0["MaskInfo"]["MaskIndex"]["Cover"].children.append($0["MaskInfo"]["MaskIndex"]["Cover"]["Hdr"]) },
            { $0["MaskInfo"]["MaskIndex"].children.append($0["MaskInfo"]["MaskIndex"]["Cover"]) },
            { $0["MaskInfo"]["MaskIndex"]["MaskType"].payload = Data([1, 1, 0, 0]) }
        ]
        for mutate in mutations {
            var tree = try Tree(pair); mutate(&tree)
            let data = tree.encoded(), source = try NativeMaskArchive(data: data)
            XCTAssertEqual(source.serialized(), data)
            XCTAssertThrowsError(try source.coverMetadata(for: first))
            XCTAssertThrowsError(try NativeMaskAsset(archive: source, id: first))
            var allocated = 0
            XCTAssertThrowsError(try source.cloningMasks([first], makeUUID: { allocated += 1; return UUID() }))
            XCTAssertEqual(allocated, 0)
        }
    }

    func testNestedCoverIsNotPromotedByRootIndexNormalization() throws {
        var tree = try Tree(pair)
        tree["MaskInfo"]["MaskIndex"].children.append(Tree(name: "Unknown", children: [tree["MaskInfo"]["MaskIndex"]["Cover"]]))
        let source = try NativeMaskArchive(data: tree.encoded())
        XCTAssertThrowsError(try source.isolatingMask(first))
        XCTAssertThrowsError(try source.cloningMasks([first]))
    }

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
