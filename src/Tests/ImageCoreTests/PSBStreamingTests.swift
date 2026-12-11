import CoreImage
import XCTest
@testable import ImageCore

final class PSBStreamingTests: XCTestCase {
    /// Set OPENC1_LARGE_PSB=1 to exercise offsets beyond signed 32-bit file positions.
    func testPlanarBandsAndTiledReadback() throws {
        let large = ProcessInfo.processInfo.environment["OPENC1_LARGE_PSB"] == "1"
        let width = large ? 32_000 : 4_105
        let height = large ? 11_250 : 135
        let planeSize = width * height * 2
        let directory = FileManager.default.temporaryDirectory
        if large {
            let free = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
            try XCTSkipUnless((free ?? 0) > 3 * planeSize + 1_500_000_000, "Insufficient temporary disk space")
        }
        let url = directory.appendingPathComponent("PSBBands-\(UUID().uuidString).psb")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = CIContext(options: [.cacheIntermediates: false])
        let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let bottomRows = height / 3
        let boundary = 4097
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: bounds)
        let green = CIImage(color: CIColor(red: 0, green: 1, blue: 0))
            .cropped(to: CGRect(x: boundary, y: 0, width: width - boundary, height: height))
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1))
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: bottomRows))
        let image = blue.composited(over: green.composited(over: red))
        try PSBWriter.write(image: image, context: context, colorSpace: rgb, depth: 16, to: url,
                            xmp: nil, resolution: 300, annotations: nil, separateLayer: false, masks: [])

        // Walk the file independently of the importer's offsets. Compare every row,
        // including the last short band, without loading even one full color plane.
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        func read(_ length: Int) throws -> Int {
            let data = try XCTUnwrap(file.read(upToCount: length))
            XCTAssertEqual(data.count, length)
            return data.reduce(0) { ($0 << 8) | Int($1) }
        }
        XCTAssertEqual(try read(4), 0x38425053)
        XCTAssertEqual(try read(2), 2)
        XCTAssertEqual(try read(6), 0)
        XCTAssertEqual(try read(2), 3)
        XCTAssertEqual(try read(4), height)
        XCTAssertEqual(try read(4), width)
        XCTAssertEqual(try read(2), 16)
        XCTAssertEqual(try read(2), 3)
        XCTAssertEqual(try read(4), 0)
        let resources = try read(4)
        try file.seek(toOffset: UInt64(34 + resources))
        XCTAssertEqual(try read(8), 0)
        XCTAssertEqual(try read(2), 0)
        let start = try file.offset()
        let end = try file.seekToEnd()
        XCTAssertEqual(end, start + UInt64(3 * planeSize))
        if large { XCTAssertGreaterThan(end, UInt64(Int32.max)) }
        try file.seek(toOffset: start)
        let zero = Data(count: width * 2)
        let full = Data(repeating: 255, count: width * 2)
        let rows = [full.prefix(boundary * 2) + zero.dropFirst(boundary * 2),
                    zero.prefix(boundary * 2) + full.dropFirst(boundary * 2), zero]
        for channel in 0..<3 {
            for y in 0..<height {
                let expected = y < height - bottomRows ? rows[channel] : (channel == 2 ? full : zero)
                guard try file.read(upToCount: width * 2) == expected else {
                    return XCTFail("Incorrect channel \(channel) on row \(y)")
                }
            }
        }
        XCTAssertEqual(try file.offset(), end)
        let detail = try XCTUnwrap(PhotoshopImageDocument.detailImage(at: url, applyOrientation: false))
        XCTAssertEqual(detail.extent, bounds)
        var sample = [UInt8](repeating: 0, count: 4)
        context.render(detail, toBitmap: &sample, rowBytes: 4,
                       bounds: CGRect(x: width - 1, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: rgb)
        XCTAssertEqual(sample, [0, 0, 255, 255])
    }
}
