import Foundation
import XCTest
@testable import ImageCore

final class RawTIFFMetadataTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("RawTIFF-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testCFAAndLinearRawPrimaryImagesAreRecognizedAcrossTIFFByteOrders() throws {
        for big in [false, true] {
            for little in [false, true] {
                for photo: UInt64 in [32803, 34892] {
                    let result = try inspect(tiff(big: big, little: little, photometric: photo))
                    XCTAssertTrue(result.isDNG)
                    XCTAssertTrue(result.hasFullResolutionImage)
                }
            }
        }
    }

    func testRGBJPEGAndReducedCFAAreNotFullResolutionDNGImages() throws {
        for photo: UInt64 in [2, 6, 32803] {
            let result = try inspect(tiff(photometric: photo, reduced: true))
            XCTAssertTrue(result.isDNG)
            XCTAssertFalse(result.hasFullResolutionImage)
        }
        let empty = try inspect(tiff(photometric: 32803, width: 0))
        XCTAssertFalse(empty.hasFullResolutionImage)
    }

    func testFullResolutionSubIFDAndNextIFDAreInspectedWithoutReadingPixelStrips() throws {
        for big in [false, true] {
            for little in [false, true] {
                for subIFD in [false, true] {
                    let result = try inspect(tiff(big: big, little: little, photometric: 6,
                                                  reduced: true, child: true, subIFD: subIFD))
                    XCTAssertTrue(result.isDNG)
                    XCTAssertTrue(result.hasFullResolutionImage)
                }
            }
        }
    }

    func testMalformedTruncatedAndCyclicDirectoriesFailClosed() throws {
        var truncated = tiff()
        truncated.removeLast()
        XCTAssertThrowsError(try inspect(truncated))
        for big in [false, true] {
            let cycle = tiff(big: big, nextOverride: big ? 16 : 8)
            XCTAssertThrowsError(try inspect(cycle))
            let impossible = tiff(big: big, nextOverride: UInt64.max)
            XCTAssertThrowsError(try inspect(impossible))
        }
    }

    func testOrdinaryTIFFAndNonTIFFDoNotBecomeDNGFromExtension() throws {
        XCTAssertFalse(try inspect(tiff(dng: false)).isDNG)
        XCTAssertFalse(try inspect(Data("not a TIFF".utf8)).isDNG)
    }

    private func inspect(_ data: Data) throws -> RawTIFFMetadata.DNGInfo {
        let url = root.appendingPathComponent("\(UUID()).dng")
        try data.write(to: url)
        return try RawTIFFMetadata.inspectDNG(at: url)
    }

    private func tiff(big: Bool = false, little: Bool = true, photometric: UInt64 = 32803,
                      reduced: Bool = false, width: UInt64 = 13, dng: Bool = true,
                      child: Bool = false, subIFD: Bool = true, nextOverride: UInt64? = nil) -> Data {
        let offsetBytes = big ? 8 : 4, countBytes = big ? 8 : 2, entryBytes = big ? 20 : 12
        let headerBytes = big ? 16 : 8
        func bytes(_ value: UInt64, _ count: Int) -> [UInt8] {
            (0..<count).map { UInt8(truncatingIfNeeded: value >> ((little ? $0 : count - $0 - 1) * 8)) }
        }
        typealias Entry = (tag: UInt64, type: UInt64, count: UInt64, value: UInt64)
        func directory(_ entries: [Entry], next: UInt64) -> Data {
            var data = Data(bytes(UInt64(entries.count), countBytes))
            for entry in entries.sorted(by: { $0.tag < $1.tag }) {
                data.append(contentsOf: bytes(entry.tag, 2) + bytes(entry.type, 2)
                    + bytes(entry.count, big ? 8 : 4))
                let size = entry.type == 1 ? 1 : entry.type == 3 ? 2 : entry.type == 16 ? 8 : 4
                let valueBytes = Int(entry.count) * size
                let value: [UInt8] = entry.type == 1
                    ? [1, 4, 0, 0] : bytes(entry.value, valueBytes)
                data.append(contentsOf: value + Array(repeating: 0, count: offsetBytes - valueBytes))
            }
            data.append(contentsOf: bytes(next, offsetBytes))
            return data
        }
        var entries: [Entry] = [(254, 4, 1, reduced ? 1 : 0), (256, 4, 1, width),
                                (257, 4, 1, 7), (262, 3, 1, photometric)]
        if dng { entries.append((50706, 1, 4, 0)) }
        if child, subIFD { entries.append((330, big ? 16 : 4, 1, 0)) }
        let childOffset = UInt64(headerBytes + countBytes + entries.count * entryBytes + offsetBytes)
        if child, subIFD { entries[entries.count - 1].value = childOffset }
        let next = nextOverride ?? (child && !subIFD ? childOffset : 0)
        var data = Data(little ? [0x49, 0x49] : [0x4d, 0x4d])
        data.append(contentsOf: bytes(big ? 43 : 42, 2))
        if big { data.append(contentsOf: bytes(8, 2) + bytes(0, 2)) }
        data.append(contentsOf: bytes(UInt64(headerBytes), offsetBytes))
        data.append(directory(entries, next: next))
        if child {
            data.append(directory([(254, 4, 1, 0), (256, 4, 1, 31),
                                   (257, 4, 1, 19), (262, 3, 1, 32803)], next: 0))
        }
        return data
    }
}
