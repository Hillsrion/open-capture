import XCTest
@testable import ImageCore

final class CaptureOneProxyTests: XCTestCase {
    func testReadsSquareRootEncodedCameraRGB() throws {
        let url = try writeTemporaryPreview(makePreview())
        defer { try? FileManager.default.removeItem(at: url) }

        let plane = try XCTUnwrap(CaptureOneProxy.readFull(at: url, minimumDate: .distantPast, width: 32, height: 32))
        XCTAssertEqual(plane.width, 32)
        XCTAssertEqual(plane.height, 32)
        XCTAssertEqual(plane.data, Array(repeating: [UInt16(4096), 16384, 65535], count: 1024).flatMap { $0 })
        XCTAssertNil(CaptureOneProxy.readFull(at: url, minimumDate: .distantFuture, width: 32, height: 32))
        XCTAssertNil(CaptureOneProxy.readFull(at: url, minimumDate: .distantPast, width: 32, height: 33))
    }

    func testRejectsTileExtendingBeyondItsLevel() throws {
        var preview = makePreview()
        // The gain map starts after the block header and claims one tile,
        // but the tile's compressed byte count exceeds the map.
        let fullLevel = 84 + 196 + 16 * 16 * 6
        preview[fullLevel] = 44
        preview[fullLevel + 4] = 6
        preview.append(contentsOf: [1, 0, 0, 32, 32, 8])
        setWord(preview.count - 84, at: 0x48, in: &preview)
        let url = try writeTemporaryPreview(preview)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertNil(CaptureOneProxy.readFull(at: url, minimumDate: .distantPast, width: 32, height: 32))
    }

    func testReadsNamedJPEGXLProxyFrameAndAppliesDither() throws {
        // A 4 × 4 black thumbnail followed by a 32 × 33 linear RGB frame
        // containing (0.125, 0.375, 0.75) at every pixel.
        let encoded = """
        AAAADEpYTCANCocKAAAAFGZ0eXBqeGwgAAAAAGp4bCAAAAAJanhsbAoAAAAZanhscAAAAAD/CgABPggKAMgBFK0EAAAADEMxcHYf
        AAAAAAAAI2p4bHAAAAABCCQAAEAAAYSKDq2uTQwAGABLGIsVggEAAAA6anhscIAAAAIIBK3g5N7w8gAAiABLOGmYyoP3KyiIKe7J
        /D9BHmcAWrgAAAAHAAA7PiUAAOgB
        """
        let bytes = try XCTUnwrap(Data(base64Encoded: encoded, options: .ignoreUnknownCharacters))
        let url = try writeTemporaryPreview(bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try XCTUnwrap(CaptureOneProxy.readFull(at: url, minimumDate: .distantPast))
        XCTAssertEqual(result.width, 32)
        XCTAssertEqual(result.height, 33)
        XCTAssertEqual(Array(result.data.prefix(12)), [8191, 24576, 49151, 8192, 24576, 49151,
                                                      8192, 24575, 49151, 8192, 24575, 49151])
        XCTAssertNil(CaptureOneProxy.readFull(at: url, minimumDate: .distantPast, width: 33, height: 32))
    }

    func testPickerMatchesNativeSamplesAtInteriorAndReflectedBorder() throws {
        let url = try writeTemporaryPreview(makePickerPreview())
        defer { try? FileManager.default.removeItem(at: url) }
        let proxy = try XCTUnwrap(CaptureOneProxy.readFull(at: url, minimumDate: .distantPast, width: 3840, height: 2560))
        let analysis = try XCTUnwrap(CaptureOneProxy.readForAutomaticWhiteBalance(at: url, minimumDate: .distantPast,
                                                                                 rawWidth: 6720, rawHeight: 4480))
        XCTAssertEqual(analysis.width, 960)
        XCTAssertEqual(analysis.height, 640)
        XCTAssertNil(CaptureOneProxy.readForAutomaticWhiteBalance(at: url, minimumDate: .distantPast,
                                                                 rawWidth: 4480, rawHeight: 6720))
        // Gains recorded from the native picker using this generated preview.
        let points: [(CGPoint, Int, Float, Float)] = [
            (CGPoint(x: 0.5, y: 0.5), 400, 2.992397070, 0.906379402),
            (CGPoint(x: 1, y: 0.5), 400, 2.317539692, 4.815785885),
            (CGPoint(x: 0, y: 0), 400, 7.455773830, 2.472533464),
            (CGPoint(x: 0.5, y: 0.5), 320, 3.011842966, 0.905080855)
        ]
        for (point, iso, red, blue) in points {
            let result = try XCTUnwrap(CameraRGBWhiteBalancePicker.sample(at: point, in: proxy, iso: iso))
            XCTAssertEqual(result.x, red, accuracy: 0.0002)
            XCTAssertEqual(result.y, 1)
            XCTAssertEqual(result.z, blue, accuracy: 0.0002)
        }
    }

    private func makePickerPreview() -> Data {
        let payload = 84
        let headerSize = 196
        let base = payload + headerSize
        let widths = [3840, 1920, 960, 480, 240, 120, 64, 32]
        let heights = [2560, 1280, 640, 320, 160, 80, 40, 20]
        let depth = widths.count - 1
        let firstBlock = base + 32 * 20 * 6
        var preview = Data(repeating: 0, count: firstBlock + depth * 44)
        let fields = [0x10: 27, 0x34: 3840, 0x38: 2560, 0x3c: payload, 0x48: preview.count - payload,
                      payload: 0x47504a53, payload + 4: 0xcafebabe, payload + 8: headerSize, payload + 12: 3,
                      payload + 0x10: 3840, payload + 0x14: 2560, payload + 0x18: depth]
        for (offset, value) in fields { setWord(value, at: offset, in: &preview) }
        for index in 0...depth {
            let block = index == depth ? base : firstBlock + 44 * (depth - index - 1)
            setWord(block - payload, at: payload + 0x1c + index * 4, in: &preview)
            setWord(widths[index], at: payload + 0x6c + index * 4, in: &preview)
            setWord(heights[index], at: payload + 0x94 + index * 4, in: &preview)
        }
        for index in 0..<3 { preview[payload + 0xbc + index * 2] = 32 }
        for y in 0..<20 {
            for x in 0..<32 {
                let values = [4000 + ((3 * x + 5 * y) % 13) * 1100, 11000 + ((5 * x + 3 * y) % 17) * 1200,
                              7000 + ((7 * x + 11 * y) % 11) * 1400]
                for (channel, value) in values.enumerated() {
                    let offset = base + (y * 32 + x) * 6 + channel * 2
                    preview[offset] = UInt8(truncatingIfNeeded: value)
                    preview[offset + 1] = UInt8(value >> 8)
                }
            }
        }
        return preview
    }

    private func makePreview() -> Data {
        let payload = 84
        let base = payload + 196
        let full = base + 16 * 16 * 6
        var preview = Data(repeating: 0, count: full + 44)
        let fields = [0x10: 27, 0x34: 32, 0x38: 32, 0x3c: payload, 0x48: preview.count - payload,
                      payload: 0x47504a53, payload + 4: 0xcafebabe, payload + 8: 196, payload + 12: 3,
                      payload + 0x10: 32, payload + 0x14: 32, payload + 0x18: 1,
                      payload + 0x1c: full - payload, payload + 0x20: base - payload,
                      payload + 0x6c: 32, payload + 0x70: 16,
                      payload + 0x94: 32, payload + 0x98: 16]
        for (offset, value) in fields { setWord(value, at: offset, in: &preview) }
        for index in 0..<3 { preview[payload + 0xbc + index * 2] = 32 }
        for offset in stride(from: base, to: full, by: 6) {
            preview.replaceSubrange(offset..<(offset + 6), with: [0, 64, 0, 128, 255, 255])
        }
        return preview
    }

    private func setWord(_ value: Int, at offset: Int, in bytes: inout Data) {
        var littleEndian = UInt32(value).littleEndian
        withUnsafeBytes(of: &littleEndian) { bytes.replaceSubrange(offset..<(offset + 4), with: $0) }
    }

    private func writeTemporaryPreview(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("cop")
        try data.write(to: url)
        return url
    }
}
