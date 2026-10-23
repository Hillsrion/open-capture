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

    func testNativeRootShadowIsAcceptedButMalformedMaskUserdataFailsClosed() throws {
        var alias = fixture
        try replaceFirst(submaskID, with: parentID, in: &alias)
        // Original ImageProcessing Add actually emits this root/child alias.
        // Sibling and separate-root duplicates remain rejected by other tests.
        let archive = try NativeMaskArchive(data: alias)
        XCTAssertEqual(archive.masks[0].id, archive.masks[0].submasks[0].id)
        XCTAssertEqual(archive.serialized(), alias)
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

    func testSelectiveRepeatedClonesPlusRetainedRootMatchNativeWriterExactly() throws {
        let source = selectiveSourceFixture
        let archive = try NativeMaskArchive(data: source)
        var ids = [newParentID, newSubmaskID, secondParentID, secondSubmaskID].makeIterator()
        let result = try archive.cloningMasks(
            [parentID, parentID], preservingMaskIDs: [parentID], makeUUID: { ids.next()! }
        )
        XCTAssertEqual(result.idMaps, [
            [parentID: newParentID, submaskID: newSubmaskID],
            [parentID: secondParentID, submaskID: secondSubmaskID]
        ])
        XCTAssertEqual(result.archive.masks.map(\.id), [newParentID, secondParentID, parentID])
        XCTAssertEqual(result.archive.masks.map(\.index), [0, 1, 2])
        XCTAssertEqual(result.archive.masks.map { $0.submasks[0].id }, [newSubmaskID, secondSubmaskID, submaskID])
        // Native writer independently rebuilt all lengths/alignment/footer bytes.
        // Comparison also covers unchanged Map, Blk/dat, JSON, and unknown chunks
        // containing parent UUID decoys; this remains a container, not raster, golden.
        XCTAssertEqual(result.archive.serialized(), selectiveExpectedFixture)
        XCTAssertEqual(archive.serialized(), source)
    }

    func testRequestOrderExcludesUnusedRootsAndReindexesMasks() throws {
        let archive = try NativeMaskArchive(data: selectiveSourceFixture)
        var ids = [secondParentID, newParentID, newSubmaskID].makeIterator()
        let result = try archive.cloningMasks([unusedID, parentID], makeUUID: { ids.next()! })
        XCTAssertEqual(result.archive.masks.map(\.id), [secondParentID, newParentID])
        XCTAssertEqual(result.archive.masks.map(\.index), [0, 1])
        XCTAssertEqual(result.idMaps, [
            [unusedID: secondParentID], [parentID: newParentID, submaskID: newSubmaskID]
        ])
        XCTAssertFalse(result.archive.masks.contains { $0.id == retouchID || $0.id == unusedID })
        XCTAssertEqual(try NativeMaskArchive(data: result.archive.serialized()).masks, result.archive.masks)
    }

    func testRetouchOnlyAndEmptySelectionsPreserveSourceIDsWithoutUUIDGeneration() throws {
        let archive = try NativeMaskArchive(data: selectiveSourceFixture)
        var calls = 0
        let retained = try archive.cloningMasks([], preservingMaskIDs: [parentID, retouchID]) {
            calls += 1; return UUID()
        }
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(retained.idMaps.isEmpty)
        XCTAssertEqual(retained.archive.masks.map(\.id), [parentID, retouchID])
        XCTAssertEqual(retained.archive.masks[0].submasks[0].id, submaskID)
        XCTAssertEqual(retained.archive.masks.map(\.index), [0, 1])
        let empty = try archive.cloningMasks([]) { calls += 1; return UUID() }
        XCTAssertTrue(empty.archive.masks.isEmpty)
        XCTAssertTrue(empty.idMaps.isEmpty)
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(try NativeMaskArchive(data: empty.archive.serialized()).masks, [])
    }

    func testSeparateRetouchRootIsRetainedOnceAlongsideLocalClones() throws {
        let archive = try NativeMaskArchive(data: selectiveSourceFixture)
        var ids = [newParentID, newSubmaskID, secondParentID, secondSubmaskID].makeIterator()
        let result = try archive.cloningMasks(
            [parentID, parentID], preservingMaskIDs: [retouchID], makeUUID: { ids.next()! }
        )
        XCTAssertEqual(result.archive.masks.map(\.id), [newParentID, secondParentID, retouchID])
        XCTAssertEqual(result.idMaps.count, 2)
        XCTAssertFalse(result.idMaps.contains { $0[retouchID] != nil })
        XCTAssertTrue(result.archive.masks[2].submasks.isEmpty)
    }

    func testSubmaskPromotionAndMissingRootsFailBeforeGeneratingUUIDs() throws {
        let archive = try NativeMaskArchive(data: selectiveSourceFixture)
        var calls = 0
        let generate = { calls += 1; return UUID() }
        XCTAssertThrowsError(try archive.cloningMasks([parentID, submaskID], makeUUID: generate)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .submaskSelectionUnsupported(self.submaskID))
        }
        XCTAssertThrowsError(try archive.cloningMasks([], preservingMaskIDs: [submaskID], makeUUID: generate)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .submaskSelectionUnsupported(self.submaskID))
        }
        XCTAssertThrowsError(try archive.cloningMasks([newParentID], makeUUID: generate)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .maskNotFound(self.newParentID))
        }
        XCTAssertThrowsError(try archive.cloningMasks([], preservingMaskIDs: [newParentID], makeUUID: generate))
        XCTAssertEqual(calls, 0)
    }

    func testSelectiveCloningRejectsCollisionsWithUnselectedRootsAndOtherRequests() throws {
        let archive = try NativeMaskArchive(data: selectiveSourceFixture)
        XCTAssertThrowsError(try archive.cloningMasks([parentID]) { self.unusedID }) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .invalidReplacementID)
        }
        var ids = [newParentID, newSubmaskID, newParentID].makeIterator()
        XCTAssertThrowsError(try archive.cloningMasks([parentID, parentID], makeUUID: { ids.next()! })) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .invalidReplacementID)
        }
        XCTAssertEqual(archive.serialized(), selectiveSourceFixture)
    }

    func testSelectiveCloningRebuildsThreeDigitLengths() throws {
        let archive = try NativeMaskArchive(data: selectiveSourceFixture)
        let result = try archive.cloningMasks(Array(repeating: parentID, count: 12))
        XCTAssertGreaterThan(result.archive.serialized().count, 4095)
        XCTAssertEqual(result.archive.masks.map(\.index), Array(0..<12).map(UInt32.init))
        XCTAssertEqual(Set(result.idMaps.flatMap { $0.values }).count, 24)
        XCTAssertEqual(try NativeMaskArchive(data: result.archive.serialized()).masks, result.archive.masks)
    }

    func testReservedXConAliasStillFailsClosed() throws {
        var alias = fixture
        let header = Data([3]) + Data("Hdr".utf8) + Data([0, 0x22])
        let offset = try XCTUnwrap(alias.range(of: header)).lowerBound
        alias.replaceSubrange((offset + 1)..<(offset + 4), with: Data("REF".utf8))
        alias[offset + 4] = 0xc0
        XCTAssertThrowsError(try NativeMaskArchive(data: alias)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .unsupportedReferences)
        }
    }

    private let retouchID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let unusedID = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private let secondParentID = UUID(uuidString: "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC")!
    private let secondSubmaskID = UUID(uuidString: "DDDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD")!


    // Independent native XCon writer fixtures; native reader accepted both.
    private var selectiveSourceFixture: Data {
        Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANI" +
            "ZHIAIv8YAwAAAAgAAAAIAAAAAQAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIA" +
            "BEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIi97Im5hbWUiOiIx" +
            "MTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTEiff44/kF2CE1hc2tUeXBlACIE/wAAAP4R//8JQ29t" +
            "cFBhcmFtACL///8QAAAAAAAAAAAAAAAAAAAAAP4h//8NQ29tcG9zaXRlTWFzawAi////BAEAAAAJTWFza0luZGV4" +
            "ACL///8EAAAAAAhVc2VySW5mbwAiAARJbmZvACIkMjIyMjIyMjItMjIyMi00MjIyLTgyMjItMjIyMjIyMjIyMjIy" +
            "/i3//wROYW1lACIveyJuYW1lIjoiMTExMTExMTEtMTExMS00MTExLTgxMTEtMTExMTExMTExMTExIn3+OP5BdghN" +
            "YXNrVHlwZQAiBAIAAAD+Ef//CUNvbXBQYXJhbQAi////EAAAAAAAAAAAAAAAAAAAAAD+If//DENvbnN0YW50Rmls" +
            "bAAiBAAAgD/+Ff5DW/5DdgtVbmtub3duTWFzawAi/y0xMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTEx" +
            "MTEAAQIDBAUGBwj+PgNNYXAAAEFQAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gISIjJCUmJygpKiss" +
            "LS4vMDEyMzQ1Njc4OTo7PD0+P0BBQkNERUZHSElKS0xNTk/+QVn+SVf///8JTWFza0luZGV4ACL///8EAQAAAAhV" +
            "c2VySW5mbwAiAARJbmZvACIkMzMzMzMzMzMtMzMzMy00MzMzLTgzMzMtMzMzMzMzMzMzMzMz/i3//wROYW1lACIv" +
            "eyJuYW1lIjoiMTExMTExMTEtMTExMS00MTExLTgxMTEtMTExMTExMTExMTExIn3+OP5BdghNYXNrVHlwZQAiBAIA" +
            "AAD+Ef//CUNvbXBQYXJhbQAi////EAAAAAAAAAAAAAAAAAAAAAD+If//DENvbnN0YW50RmlsbAAiBAAAgD/+Ff5D" +
            "W////wlNYXNrSW5kZXgAIv///wQCAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0NDQ0NC00NDQ0LTQ0NDQtODQ0" +
            "NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIi97Im5hbWUiOiIxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTEx" +
            "MTExMTEiff44/kF2CE1hc2tUeXBlACIEAgAAAP4R//8JQ29tcFBhcmFtACL///8QAAAAAAAAAAAAAAAAAAAAAP4h" +
            "//8MQ29uc3RhbnRGaWxsACIEAACAP/4V/kNb/lFKBkZ1dHVyZYAi/0JIMTExMTExMTEtMTExMS00MTExLTgxMTEt" +
            "MTExMTExMTExMTExAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gISIjJCUmJygpKissLS4vMDEyMzQ1" +
            "Njc4OTo7PD0+P0BBQkNERUZHSElKS0xNTk9QUVJTVFVWV1hZWltcXV5fYGFiYwRJbmZvACIkMTExMTExMTEtMTEx" +
            "MS00MTExLTgxMTEtMTExMTExMTExMTEx/i3+Q0P///8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAAAAAAAP4Z" +
            "//8DSWR4ACL/CAAAAAAAAAAA/hEDZGF0AABBeAABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4fICEiIyQl" +
            "JicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj9AQUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVpbXF1eX2BhYmNkZWZn" +
            "aGlqa2xtbm9wcXJzdHV2d/5CQf5Cev5YRQ=="
        )!
    }

    private var selectiveExpectedFixture: Data {
        Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANI" +
            "ZHIAIv8YAwAAAAgAAAAIAAAAAQAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIA" +
            "BEluZm8AIiRBQUFBQUFBQS1BQUFBLTRBQUEtOEFBQS1BQUFBQUFBQUFBQUH+Lf//BE5hbWUAIi97Im5hbWUiOiIx" +
            "MTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTEiff44/kF2CE1hc2tUeXBlACIE/wAAAP4R//8JQ29t" +
            "cFBhcmFtACL///8QAAAAAAAAAAAAAAAAAAAAAP4h//8NQ29tcG9zaXRlTWFzawAi////BAEAAAAJTWFza0luZGV4" +
            "ACL///8EAAAAAAhVc2VySW5mbwAiAARJbmZvACIkQkJCQkJCQkItQkJCQi00QkJCLThCQkItQkJCQkJCQkJCQkJC" +
            "/i3//wROYW1lACIveyJuYW1lIjoiMTExMTExMTEtMTExMS00MTExLTgxMTEtMTExMTExMTExMTExIn3+OP5BdghN" +
            "YXNrVHlwZQAiBAIAAAD+Ef//CUNvbXBQYXJhbQAi////EAAAAAAAAAAAAAAAAAAAAAD+If//DENvbnN0YW50Rmls" +
            "bAAiBAAAgD/+Ff5DW/5DdgtVbmtub3duTWFzawAi/y0xMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTEx" +
            "MTEAAQIDBAUGBwj+PgNNYXAAAEFQAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gISIjJCUmJygpKiss" +
            "LS4vMDEyMzQ1Njc4OTo7PD0+P0BBQkNERUZHSElKS0xNTk/+QVn+SVf///8JTWFza0luZGV4ACL///8EAQAAAAhV" +
            "c2VySW5mbwAiAARJbmZvACIkQ0NDQ0NDQ0MtQ0NDQy00Q0NDLThDQ0MtQ0NDQ0NDQ0NDQ0ND/i3//wROYW1lACIv" +
            "eyJuYW1lIjoiMTExMTExMTEtMTExMS00MTExLTgxMTEtMTExMTExMTExMTExIn3+OP5BdghNYXNrVHlwZQAiBP8A" +
            "AAD+Ef//CUNvbXBQYXJhbQAi////EAAAAAAAAAAAAAAAAAAAAAD+If//DUNvbXBvc2l0ZU1hc2sAIv///wQBAAAA" +
            "CU1hc2tJbmRleAAi////BAAAAAAIVXNlckluZm8AIgAESW5mbwAiJERERERERERELUREREQtNERERC04RERELURE" +
            "RERERERERERERP4t//8ETmFtZQAiL3sibmFtZSI6IjExMTExMTExLTExMTEtNDExMS04MTExLTExMTExMTExMTEx" +
            "MSJ9/jj+QXYITWFza1R5cGUAIgQCAAAA/hH//wlDb21wUGFyYW0AIv///xAAAAAAAAAAAAAAAAAAAAAA/iH//wxD" +
            "b25zdGFudEZpbGwAIgQAAIA//hX+Q1v+Q3YLVW5rbm93bk1hc2sAIv8tMTExMTExMTEtMTExMS00MTExLTgxMTEt" +
            "MTExMTExMTExMTExAAECAwQFBgcI/j4DTWFwAABBUAABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4fICEi" +
            "IyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj9AQUJDREVGR0hJSktMTU5P/kFZ/klX////CU1hc2tJbmRleAAi" +
            "////BAIAAAAIVXNlckluZm8AIgAESW5mbwAiJDExMTExMTExLTExMTEtNDExMS04MTExLTExMTExMTExMTExMf4t" +
            "//8ETmFtZQAiL3sibmFtZSI6IjExMTExMTExLTExMTEtNDExMS04MTExLTExMTExMTExMTExMSJ9/jj+QXYITWFz" +
            "a1R5cGUAIgT/AAAA/hH//wlDb21wUGFyYW0AIv///xAAAAAAAAAAAAAAAAAAAAAA/iH//w1Db21wb3NpdGVNYXNr" +
            "ACL///8EAQAAAAlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQyMjIyMjIyMi0yMjIyLTQy" +
            "MjItODIyMi0yMjIyMjIyMjIyMjL+Lf//BE5hbWUAIi97Im5hbWUiOiIxMTExMTExMS0xMTExLTQxMTEtODExMS0x" +
            "MTExMTExMTExMTEiff44/kF2CE1hc2tUeXBlACIEAgAAAP4R//8JQ29tcFBhcmFtACL///8QAAAAAAAAAAAAAAAA" +
            "AAAAAP4h//8MQ29uc3RhbnRGaWxsACIEAACAP/4V/kNb/kN2C1Vua25vd25NYXNrACL/LTExMTExMTExLTExMTEt" +
            "NDExMS04MTExLTExMTExMTExMTExMQABAgMEBQYHCP4+A01hcAAAQVAAAQIDBAUGBwgJCgsMDQ4PEBESExQVFhcY" +
            "GRobHB0eHyAhIiMkJSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs8PT4/QEFCQ0RFRkdISUpLTE1OT/5BWf5JV/5dQgZG" +
            "dXR1cmWAIv9CSDExMTExMTExLTExMTEtNDExMS04MTExLTExMTExMTExMTExMQABAgMEBQYHCAkKCwwNDg8QERIT" +
            "FBUWFxgZGhscHR4fICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj9AQUJDREVGR0hJSktMTU5PUFFSU1RV" +
            "VldYWVpbXF1eX2BhYmMESW5mbwAiJDExMTExMTExLTExMTEtNDExMS04MTExLTExMTExMTExMTExMf4t/kND////" +
            "A0JsawAiAP8DSGRyACL/EAAAAAAAAAAAAAAAAAAAAAD+Gf//A0lkeAAi/wgAAAAAAAAAAP4RA2RhdAAAQXgAAQID" +
            "BAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyAhIiMkJSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs8PT4/QEFCQ0RF" +
            "RkdISUpLTE1OT1BRUlNUVVZXWFlaW1xdXl9gYWJjZGVmZ2hpamtsbW5vcHFyc3R1dnf+QkH+Qnr+Y30="
        )!
    }

    private func replaceFirst(_ oldID: UUID, with newID: UUID, in data: inout Data) throws {
        let range = try XCTUnwrap(data.range(of: Data(oldID.uuidString.utf8)))
        data.replaceSubrange(range, with: Data(newID.uuidString.utf8))
    }
}
