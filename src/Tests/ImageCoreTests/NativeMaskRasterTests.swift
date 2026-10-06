import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskRasterTests: XCTestCase {
    private let seed = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!

    func testRawTileAndNativeInMemoryMarkerHaveIdenticalCoverage() throws {
        let expected = (0..<4096).map { UInt8(truncatingIfNeeded: $0 * 19) }
        for header: UInt8 in [0, 0x80] {
            XCTAssertEqual(try NativeMaskTileDecoder.decode(Data([header] + expected)), expected)
        }
    }

    func testRLEUsesPreviousPixelRepeatsAndLiteralCommandsNotPackBits() throws {
        var packed: [UInt8] = [1, 73]
        for _ in 0..<63 { packed.append(127) } // 63 runs of 64 previous samples.
        packed.append(0); packed.append(109) // Literal length 1; changes previous sample.
        packed.append(125) // 62 repeats -> 4096 samples exactly.
        let pixels = try NativeMaskTileDecoder.decode(Data(packed))
        XCTAssertEqual(pixels, Array(repeating: 73, count: 4033) + Array(repeating: 109, count: 63))
    }

    func testDeltaRawRunsReconstructVerticalDifferencesAndTranspose() throws {
        // Synthetic decoder edge fixture, NOT a native save/visual golden.
        // The native patterned golden separately validates traversal and bit lanes.
        let raw = Array(repeating: UInt8(1), count: 63) + Array(repeating: UInt8(64), count: 4032)
        for transpose: UInt8 in [0, 1] {
            let packed = Data([2, 0, 255, 0x8f, 0xfe, transpose] + raw)
            let pixels = try NativeMaskTileDecoder.decode(packed)
            let expected = (0..<4096).map { i in UInt8(truncatingIfNeeded: transpose == 0 ? i : (i % 64) * 64 + i / 64) }
            XCTAssertEqual(pixels, expected)
        }
    }

    func testDeltaZeroRunsDoNotReadPhantomPixels() throws {
        XCTAssertEqual(try NativeMaskTileDecoder.decode(Data([2, 38, 240, 0x8f, 0xfe, 0])), Array(repeating: 38, count: 4096))
    }

    func testUnsupportedCompressionAndUnprovenDeltaCategoriesFailExplicitly() {
        XCTAssertThrowsError(try NativeMaskTileDecoder.decode(Data([3]))) {
            XCTAssertEqual($0 as? NativeMaskArchive.RasterError, .unsupportedCompression(3))
        }
        XCTAssertThrowsError(try NativeMaskTileDecoder.decode(Data([2, 0, 246, 0x8f, 0xfe]))) {
            XCTAssertEqual($0 as? NativeMaskArchive.RasterError, .unsupportedDeltaCategory(6))
        }
    }

    func testTruncatedOverrunAndTrailingTileBytesAreRejected() throws {
        let good = Data([2, 38, 240, 0x8f, 0xfe, 0])
        for size in 0..<good.count { XCTAssertThrowsError(try NativeMaskTileDecoder.decode(good.prefix(size))) }
        for bytes: [UInt8] in [[2, 0, 240, 0x8f, 0xff, 0], [1, 0, 128], [1, 0, 63, 1], [0, 0], [2, 0, 240, 0x8f, 0xfe, 4]] {
            XCTAssertThrowsError(try NativeMaskTileDecoder.decode(Data(bytes)))
        }
        XCTAssertThrowsError(try NativeMaskTileDecoder.decode(good + Data([0])))
        let raw = Data([0] + Array(repeating: UInt8(1), count: 4096))
        XCTAssertThrowsError(try NativeMaskTileDecoder.decode(raw + Data([0])))
    }

    func testMaskDimensionsAreBoundedBeforePixelAllocation() throws {
        let archive = try NativeMaskArchive(data: NativeMaskPatternFixture.data)
        for limit in [-1, 0, 16_383] {
            XCTAssertThrowsError(try archive.raster(for: seed, maximumPixels: limit)) {
                XCTAssertEqual($0 as? NativeMaskArchive.RasterError, .pixelLimitExceeded)
            }
        }
        XCTAssertEqual(try archive.raster(for: seed, maximumPixels: 16_384).pixels.count, 16_384)
    }

    func testUnknownMaskDoesNotReturnEmptyCoverage() throws {
        let unknown = UUID()
        XCTAssertThrowsError(try NativeMaskArchive(data: NativeMaskPatternFixture.data).raster(for: unknown)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .maskNotFound(unknown))
        }
    }

    func testInvalidBlockReferencesLengthsAndMapTagsAreRejected() throws {
        // Mutate equal-length payloads in a real save, preserving XCon framing.
        for (old, new) in [
            ([9, 0, 0, 8, 8, 8], [9, 0, 4, 8, 8, 8]),
            ([9, 0, 0, 8, 8, 8], [12, 0, 0, 8, 8, 8]),
            ([0xe9, 0x0a, 0xe9, 0x0a, 0xe9, 0x0a, 0xe9, 0x0a], [1, 0, 0xe9, 0x0a, 0xe9, 0x0a, 0xe9, 0x0a])
        ] {
            var data = NativeMaskPatternFixture.data
            let range = try XCTUnwrap(data.range(of: Data(old.map(UInt8.init))))
            data.replaceSubrange(range, with: new.map(UInt8.init))
            XCTAssertThrowsError(try NativeMaskArchive(data: data).raster(for: seed))
        }
    }
}
