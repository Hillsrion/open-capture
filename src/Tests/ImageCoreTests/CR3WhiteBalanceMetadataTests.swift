import Foundation
import XCTest
@testable import ImageCore

final class CR3WhiteBalanceMetadataTests: XCTestCase {
    func testStillImagePresetsUseTimedMakerNotesAndNormalizeByGreen() throws {
        let reader = RawTIFFMetadata.Reader(bytes: fixture())
        let presets = try CR3WhiteBalanceMetadata.presets(reader: reader)
        XCTAssertEqual(presets.map(\.mode), CameraWhiteBalancePreset.Mode.allCases)
        XCTAssertEqual(presets.first?.gains, "2.000;1;1.500")
        XCTAssertEqual(presets[1].gains, "1.800;1;1.550")
        XCTAssertEqual(presets.last?.gains, "2.050;1;1.525")
        XCTAssertTrue(presets[0].matches(gains: "2.000000;1.000000;1.500000"))
        XCTAssertFalse(presets[0].matches(gains: "2;1;bogus;1.5"))
        XCTAssertFalse(presets[1].matches(gains: "2;1;1.5"))
    }

    func testOutOfBoundsTimedSampleAndUnsupportedColorDataAreRejected() throws {
        let corrupt = RawTIFFMetadata.Reader(bytes: fixture(offsetBeyondFile: true))
        XCTAssertThrowsError(try CR3WhiteBalanceMetadata.presets(reader: corrupt))
        let unsupported = RawTIFFMetadata.Reader(bytes: fixture(colorVersion: 18))
        XCTAssertEqual(try CR3WhiteBalanceMetadata.presets(reader: unsupported), [])
    }

    private func fixture(offsetBeyondFile: Bool = false, colorVersion: UInt16 = 17) -> Data {
        func le<T: FixedWidthInteger>(_ number: T) -> Data {
            var value = number.littleEndian
            return withUnsafeBytes(of: &value) { Data($0) }
        }
        func be<T: FixedWidthInteger>(_ number: T) -> Data {
            var value = number.bigEndian
            return withUnsafeBytes(of: &value) { Data($0) }
        }
        func atom(_ kind: String, _ contents: Data) -> Data {
            be(UInt32(8 + contents.count)) + Data(kind.utf8) + contents
        }
        var color = Array(repeating: UInt16.zero, count: 1824)
        color[0] = colorVersion
        for index in [71, 76, 136, 141, 146, 151, 156, 166] {
            color.replaceSubrange(index..<(index + 4), with: [800, 390, 410, 600])
        }
        color[76] = 720
        color[79] = 620
        color[166] = 820
        color[169] = 610
        var tiff = Data([0x49, 0x49, 42, 0]) + le(UInt32(8)) + le(UInt16(1))
        tiff += le(UInt16(0x4001)) + le(UInt16(3)) + le(UInt32(color.count)) + le(UInt32(26)) + le(UInt32(0))
        color.forEach { tiff += le($0) }
        let makerNote = le(UInt32(8 + tiff.count)) + le(UInt32(0x927c)) + tiff
        var timedSample = le(UInt32(12)) + le(UInt16(3)) + Data(repeating: 0, count: 6)
        timedSample += le(UInt32(12 + makerNote.count)) + le(UInt16(8)) + Data(repeating: 0, count: 6) + makerNote

        func movie(sampleOffset: UInt64) -> Data {
            let header = be(UInt32(0)) + be(UInt32(1))
            let description = atom("stsd", header + atom("CTMD", Data()))
            let size = atom("stsz", be(UInt32(0)) + be(UInt32(0)) + be(UInt32(1)) + be(UInt32(timedSample.count)))
            let offset = atom("co64", header + be(sampleOffset))
            let table = atom("stbl", description + size + offset)
            return atom("moov", atom("trak", atom("mdia", atom("minf", table))))
        }
        let fileType = atom("ftyp", Data("crx ".utf8) + be(UInt32(0)))
        let sampleOffset = UInt64(fileType.count + movie(sampleOffset: 0).count + 8)
        return fileType + movie(sampleOffset: sampleOffset + (offsetBeyondFile ? 200_000 : 0)) + atom("mdat", timedSample)
    }
}
