import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskArchiveTests: XCTestCase {
    private let parentID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let submaskID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let newParentID = UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA")!
    private let newSubmaskID = UUID(uuidString: "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB")!

    // Generated in memory by the native arm64 ImageCore XCon writer, not this codec.
    // Native xconReadOpenBuffer/Chunk/ChunkDone/Close accepted all four root children.
    // Container-level fixture: compound UUID userdata, type-1 JSON, long lengths,
    // alignment padding, and an unknown subtree containing UUID-shaped decoys.
    // This is not a native IC_MaskSave64 raster/visual-equivalence golden.
    private var fixture: Data {
        Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr/" +
            "/whNYXNrSW5mbwAiAANIZHIAIv8YAQAAAAgAAAAIAAAAAQAAAAAAAAAAAAAA/iH//wlNYXNr" +
            "SW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQx" +
            "MTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIi97Im5hbWUiOiIxMTExMTExMS0x" +
            "MTExLTQxMTEtODExMS0xMTExMTExMTExMTEiff44/kF2CE1hc2tUeXBlACIE/wAAAP4R" +
            "//8JQ29tcFBhcmFtACL///8QAAAAAAAAAAAAAAAAAAAAAP4h//8NQ29tcG9zaXRlTWFzawAi" +
            "////BAEAAAAJTWFza0luZGV4ACL///8EAAAAAAhVc2VySW5mbwAiAARJbmZvACIkMjIyMjIy" +
            "MjItMjIyMi00MjIyLTgyMjItMjIyMjIyMjIyMjIy/i3//wROYW1lACIveyJuYW1lIjoiMTEx" +
            "MTExMTEtMTExMS00MTExLTgxMTEtMTExMTExMTExMTExIn3+OP5BdghNYXNrVHlwZQAi" +
            "BAIAAAD+Ef//CUNvbXBQYXJhbQAi////EAAAAAAAAAAAAAAAAAAAAAD+If//DENvbnN0YW50" +
            "RmlsbAAiBAAAgD/+Ff5DW/5Ddv5Gff5HcP//BkZ1dHVyZYAi/0JIMTExMTExMTEtMTEx" +
            "MS00MTExLTgxMTEtMTExMTExMTExMTExAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBka" +
            "GxwdHh8gISIjJCUmJygpKissLS4vMDEyMzQ1Njc4OTo7PD0+P0BBQkNERUZHSElKS0xN" +
            "Tk9QUVJTVFVWV1hZWltcXV5fYGFiYwRJbmZvACIkMTExMTExMTEtMTExMS00MTExLTgx" +
            "MTEtMTExMTExMTExMTEx/i3+Q0P+S24="
        )!
    }

    func testNativeContainerParsesCompoundUserdataAndRoundTripsExactly() throws {
        let data = fixture
        XCTAssertEqual(data.count, 752)
        let archive = try NativeMaskArchive(data: data)
        XCTAssertEqual(archive.masks.count, 1)
        XCTAssertEqual(archive.masks[0].id, parentID)
        XCTAssertEqual(archive.masks[0].index, 0)
        XCTAssertEqual(archive.masks[0].submasks.count, 1)
        XCTAssertEqual(archive.masks[0].submasks[0].id, submaskID)
        XCTAssertEqual(archive.masks[0].submasks[0].index, 0)
        XCTAssertEqual(archive.serialized(), data)
    }

    func testCloneRebindsOnlyStructuralUUIDSlotsAndPreservesAllOtherBytes() throws {
        let original = fixture
        let archive = try NativeMaskArchive(data: original)
        var ids = [newParentID, newSubmaskID].makeIterator()
        let result = try archive.cloningMaskIDs { ids.next()! }
        XCTAssertEqual(result.idMap, [parentID: newParentID, submaskID: newSubmaskID])
        XCTAssertEqual(result.archive.masks[0].id, newParentID)
        XCTAssertEqual(result.archive.masks[0].submasks[0].id, newSubmaskID)

        // The first parent occurrence and only submask occurrence are known Info
        // payloads in the native golden; later parent occurrences are decoys.
        var expected = original
        try replaceFirst(parentID, with: newParentID, in: &expected)
        try replaceFirst(submaskID, with: newSubmaskID, in: &expected)
        XCTAssertEqual(result.archive.serialized(), expected)
        XCTAssertEqual(archive.serialized(), original)
        XCTAssertEqual(result.archive.serialized().count, original.count)
        XCTAssertEqual(try NativeMaskArchive(data: expected).serialized(), expected)
    }

    func testRepeatedExportsGetDisjointIDsIncludingSubmasks() throws {
        let archive = try NativeMaskArchive(data: fixture)
        let first = try archive.cloningMaskIDs()
        let second = try archive.cloningMaskIDs()
        let original = Set([parentID, submaskID])
        let firstIDs = Set(first.idMap.values)
        let secondIDs = Set(second.idMap.values)
        XCTAssertEqual(firstIDs.count, 2)
        XCTAssertEqual(secondIDs.count, 2)
        XCTAssertTrue(firstIDs.isDisjoint(with: original))
        XCTAssertTrue(secondIDs.isDisjoint(with: original))
        XCTAssertTrue(firstIDs.isDisjoint(with: secondIDs))
    }

    func testTruncatedContainerIsRejectedAtEveryBoundary() {
        let data = fixture
        for length in 0..<data.count {
            XCTAssertThrowsError(try NativeMaskArchive(data: data.prefix(length)), "length \(length)")
        }
    }

    func testBadFooterAndTrailingBytesAreRejected() {
        var badFooter = fixture
        badFooter[badFooter.count - 1] ^= 1
        XCTAssertThrowsError(try NativeMaskArchive(data: badFooter))
        XCTAssertThrowsError(try NativeMaskArchive(data: fixture + Data([0])))
    }

    func testUnprovenMaskVersionAndEndiannessAreRejected() throws {
        var otherVersion = fixture
        let versionHeader = Data([3, 0x56, 0x45, 0x52, 0, 0, 2, 3, 0])
        let versionOffset = try XCTUnwrap(otherVersion.range(of: versionHeader)).lowerBound + 7
        otherVersion[versionOffset] = 4
        XCTAssertThrowsError(try NativeMaskArchive(data: otherVersion))
        var bigEndian = fixture
        bigEndian.replaceSubrange(8..<12, with: [0xca, 0xfe, 0xba, 0xbe])
        XCTAssertThrowsError(try NativeMaskArchive(data: bigEndian))
    }

    func testReferenceChunksFailClosedRatherThanBeingRewritten() throws {
        var reference = fixture
        let header = Data([6]) + Data("Future".utf8) + Data([0x80, 0x22])
        let flagOffset = try XCTUnwrap(reference.range(of: header)).lowerBound + 7
        reference[flagOffset] = 0x81
        XCTAssertThrowsError(try NativeMaskArchive(data: reference)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .unsupportedReferences)
        }
    }

    func testDuplicateOrMalformedMaskUserdataFailsClosed() throws {
        var duplicate = fixture
        try replaceFirst(submaskID, with: parentID, in: &duplicate)
        XCTAssertThrowsError(try NativeMaskArchive(data: duplicate)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .duplicateMaskID)
        }
        var invalid = fixture
        let offset = try XCTUnwrap(invalid.range(of: Data(parentID.uuidString.utf8))).lowerBound
        invalid[offset] = 0x47
        XCTAssertThrowsError(try NativeMaskArchive(data: invalid)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .invalidMaskID)
        }
    }

    func testInvalidCompositeCountAndNumericIndexAreRejected() throws {
        var badCount = fixture
        let compositeHeader = Data([13]) + Data("CompositeMask".utf8) + Data([0, 0x22, 0xff, 0xff, 0xff, 4])
        let countOffset = try XCTUnwrap(badCount.range(of: compositeHeader)).upperBound
        badCount[countOffset] = 2
        XCTAssertThrowsError(try NativeMaskArchive(data: badCount))
        var badIndex = fixture
        let indexHeader = Data([9]) + Data("MaskIndex".utf8) + Data([0, 0x22, 0xff, 0xff, 0xff, 4])
        let indexOffset = try XCTUnwrap(badIndex.range(of: indexHeader)).upperBound
        badIndex[indexOffset] = 7
        XCTAssertThrowsError(try NativeMaskArchive(data: badIndex))
    }

    func testReplacementCannotReuseAnySourceOrPreviouslyGeneratedID() throws {
        let archive = try NativeMaskArchive(data: fixture)
        XCTAssertThrowsError(try archive.cloningMaskIDs { self.submaskID }) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .invalidReplacementID)
        }
        XCTAssertThrowsError(try archive.cloningMaskIDs { self.newParentID }) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .invalidReplacementID)
        }
        XCTAssertEqual(archive.serialized(), fixture)
    }

    private func replaceFirst(_ oldID: UUID, with newID: UUID, in data: inout Data) throws {
        let range = try XCTUnwrap(data.range(of: Data(oldID.uuidString.utf8)))
        data.replaceSubrange(range, with: Data(newID.uuidString.utf8))
    }
}
