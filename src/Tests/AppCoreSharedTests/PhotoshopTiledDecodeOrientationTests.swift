import AppKit
import CoreGraphics
import CoreImage
import ImageIO
import XCTest
@testable import AppCoreShared
@testable import ImageCore

/// The tiled Photoshop reader must place every tile's rows and columns where
/// ImageIO, the independent reader, places them.
final class PhotoshopTiledDecodeOrientationTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoshopTiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testTiledDecodeMatchesImageIOAcrossTileBoundaries() throws {
        let width = 700
        let height = 500
        let url = root.appendingPathComponent("quadrants.psd")
        try writeQuadrants(at: url, version: 1, width: width, height: height)
        let source = try XCTUnwrap(PhotoshopImageDocument.imageSource(at: url, options: nil))
        let reference = try pixels(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
        let tiled = try pixels(try XCTUnwrap(CIContext().createCGImage(
            try XCTUnwrap(PhotoshopImageDocument.detailImage(at: url, applyOrientation: false)),
            from: CGRect(x: 0, y: 0, width: width, height: height)
        )))
        XCTAssertEqual(reference.count, tiled.count)
        var mismatches = 0
        var first: String?
        for index in stride(from: 0, to: reference.count, by: 4) {
            let a = Array(reference[index..<(index + 3)])
            let b = Array(tiled[index..<(index + 3)])
            if zip(a, b).contains(where: { abs(Int($0) - Int($1)) > 1 }) {
                mismatches += 1
                if first == nil {
                    first = "pixel \(index / 4 % width), \(index / 4 / width): ImageIO \(a) tiled \(b)"
                }
            }
        }
        XCTAssertEqual(mismatches, 0, first ?? "")
    }

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &rgba, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return rgba
    }

    /// Left half red, top half green, a 64-pixel blue checkerboard: every
    /// quadrant and every tile reads differently.
    private func writeQuadrants(at url: URL, version: UInt16, width: Int, height: Int) throws {
        var file = Data(capacity: 44 + width * height * 3)
        func field<T: FixedWidthInteger>(_ value: T) {
            var bigEndian = value.bigEndian
            withUnsafeBytes(of: &bigEndian) { file.append(contentsOf: $0) }
        }
        func plane(_ sample: (Int, Int) -> Int) {
            var bytes = [UInt8](repeating: 0, count: width * height)
            for y in 0..<height {
                for x in 0..<width { bytes[y * width + x] = UInt8(sample(x, y)) }
            }
            file.append(contentsOf: bytes)
        }
        file.append(Data("8BPS".utf8))
        field(version)
        file.append(Data(count: 6))
        field(UInt16(3))
        field(UInt32(height))
        field(UInt32(width))
        field(UInt16(8))
        field(UInt16(3))
        field(UInt32(0))
        field(UInt32(0))
        file.append(Data(count: version == 1 ? 4 : 8))
        field(UInt16(0))
        plane { x, _ in x < width / 2 ? 255 : 0 }
        plane { _, y in y < height / 2 ? 255 : 0 }
        plane { x, y in ((x / 64 + y / 64) % 2) * 255 }
        try file.write(to: url)
    }
}
