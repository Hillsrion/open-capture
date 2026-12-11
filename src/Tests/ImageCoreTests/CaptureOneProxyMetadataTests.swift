import Foundation
import XCTest
@testable import ImageCore

final class CaptureOneProxyMetadataTests: XCTestCase {
    func testReadsExposureAndTimedPresetsFromBothProxyContainers() throws {
        let tags = tagDirectory()
        let signature = Data([0, 0, 0, 12, 0x4a, 0x58, 0x4c, 0x20, 0x0d, 0x0a, 0x87, 0x0a])
        var metadata = Data("CaptureOneProxyMetadata\0".utf8)
        metadata += littleEndian(UInt64(52 + tags.count))
        metadata += Data(repeating: 0, count: 20) + tags
        let jpegXL = signature + box("C1pv", littleEndian(UInt32(31))) + box("C1pm", metadata)

        var legacy = Data(repeating: 0, count: 104)
        legacy.replaceSubrange(0x10..<0x14, with: littleEndian(UInt32(27)))
        legacy.replaceSubrange(0x3c..<0x40, with: littleEndian(UInt32(104 + tags.count)))
        legacy.replaceSubrange(0x60..<0x64, with: littleEndian(UInt32(tags.count)))
        legacy.replaceSubrange(0x64..<0x68, with: littleEndian(UInt32(104)))
        legacy += tags

        for bytes in [jpegXL, legacy] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".cop")
            defer { try? FileManager.default.removeItem(at: url) }
            try bytes.write(to: url)
            let result = try XCTUnwrap(CaptureOneProxyMetadata.read(at: url))
            XCTAssertEqual(result.rawSize, CGSize(width: 6720, height: 4480))
            XCTAssertEqual(result.orientation, 8)
            let geometry = try XCTUnwrap(OriginalWhiteBalance(cachedProxy: url)?.cachedGeometry)
            XCTAssertEqual(geometry.size, result.rawSize)
            XCTAssertEqual(geometry.orientation, .init(rotation: 90, flip: .none))
            XCTAssertEqual(result.iso, 102_400)
            XCTAssertEqual(result.exposureIndex, 0.15625, accuracy: 1e-12)
            XCTAssertEqual(result.whiteBalance.presets.map(\.mode), CameraWhiteBalancePreset.Mode.allCases)
            XCTAssertEqual(result.whiteBalance.presets[0].gains, "2.000;1;1.500")
            XCTAssertEqual(result.whiteBalance.presets[1].gains, "1.800;1;1.500")
            try bytes.dropLast().write(to: url)
            XCTAssertNil(CaptureOneProxyMetadata.read(at: url))
        }
    }

    private func tagDirectory() -> Data {
        var color = [UInt16](repeating: 0, count: 170)
        color[0] = 17
        for index in [71, 76, 136, 141, 146, 151, 156, 166] {
            color.replaceSubrange(index..<(index + 4), with: [800, 390, 410, 600])
        }
        color[76] = 720
        let maker = directory(0x927e, "MakerNote1", tags: [tag(0x4001, 3, 170, color.reduce(into: Data()) { $0 += littleEndian($1) })])
        let omittedTag = littleEndian(UInt32(0x9000)) + littleEndian(UInt32(7))
            + littleEndian(UInt32(8)) + littleEndian(UInt32(0x80000008))
        let exif = directory(0x8769, "EXIF", tags: [
            omittedTag,
            tag(0x8827, 3, 1, littleEndian(UInt16.max)),
            tag(0x8832, 4, 1, littleEndian(UInt32(102_400))),
            tag(0x829a, 5, 1, littleEndian(UInt32(1)) + littleEndian(UInt32(1000))),
            tag(0x829d, 5, 1, littleEndian(UInt32(4)) + littleEndian(UInt32(1)))
        ], children: [maker])
        let primary = directory(0, "IFD0", tags: [
            tag(0x010f, 2, 6, Data("Canon\0".utf8)), tag(0x0110, 2, 12, Data("Canon EOS R\0".utf8)),
            tag(0x0100, 3, 1, littleEndian(UInt16(6720))), tag(0x0101, 3, 1, littleEndian(UInt16(4480))),
            tag(0x0112, 3, 1, littleEndian(UInt16(8)))
        ], children: [exif])
        let tree = directory(0, "TIFF", children: [primary])
        return littleEndian(UInt32(0xcafebabe)) + littleEndian(UInt32(12 + tree.count)) + littleEndian(UInt32(0)) + tree
    }

    private func directory(_ id: UInt32, _ name: String, tags: [Data] = [], children: [Data] = []) -> Data {
        let header = [id, UInt32(children.count), UInt32(tags.count), UInt32(name.utf8.count)]
        return header.reduce(into: Data()) { $0 += littleEndian($1) } + padded(Data((name + "\0").utf8))
            + tags.reduce(into: Data(), +=) + children.reduce(into: Data(), +=)
    }

    private func tag(_ id: UInt32, _ type: UInt32, _ count: UInt32, _ payload: Data) -> Data {
        [id, type, count, UInt32(payload.count)].reduce(into: Data()) { $0 += littleEndian($1) } + padded(payload)
    }

    private func padded(_ data: Data) -> Data {
        data + Data(repeating: 0, count: (4 - data.count % 4) % 4)
    }

    private func box(_ type: String, _ payload: Data) -> Data {
        var size = UInt32(8 + payload.count).bigEndian
        return withUnsafeBytes(of: &size) { Data($0) } + Data(type.utf8) + payload
    }

    private func littleEndian<T: FixedWidthInteger>(_ number: T) -> Data {
        var number = number.littleEndian
        return withUnsafeBytes(of: &number) { Data($0) }
    }
}
