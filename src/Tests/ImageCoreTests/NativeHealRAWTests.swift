import Compression
import CoreImage
import Foundation
import XCTest
@testable import ImageCore

final class NativeHealRAWTests: XCTestCase {
    private let reference = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tools/NativeMaskReference")
    private let source = NativeCoverArrow.Point(x: 32, y: 112)
    private let destination = NativeCoverArrow.Point(x: 160, y: 144)
    private let drawing = NativeMaskArchive.Raster(width: 320, height: 256, pixels: (0..<(320 * 256)).map { i in
        (128..<192).contains(i % 320) && (112..<176).contains(i / 320) ? 255 : 0
    })

    func testFullRAWDecodePreparesGainsCloseToTheOriginal() throws {
        let url = try writeTexturedDNG()
        let decoded = try FullResolutionImageSource.loadWithMetadata(from: url)
        XCTAssertTrue(decoded.isRAW)
        let zone = try XCTUnwrap(NativeRepairSimpleZone(drawing: drawing))
        let prepared = try XCTUnwrap(NativeHealAnalysisPreparation.analyze(image: decoded.image,
            drawing: drawing, zone: zone, bounds: zone.bounds, source: source, destination: destination))
        let actual = try XCTUnwrap(prepared.gain)
        let expected = try readReferenceGain()
        for y: Float in [112, 144, 176] {
            for x: Float in [128, 160, 192] {
                let point = SIMD2(x, y)
                let a = actual.gain(atRawPixel: point), b = expected.gain(atRawPixel: point)
                // Independent original capture. Apple's demosaic differs,
                // but a display gamma/profile here materially changes the fit.
                for c in 0..<3 { XCTAssertEqual(a[c], b[c], accuracy: 0.004) }
            }
        }
    }

    private func writeTexturedDNG() throws -> URL {
        let data = try Data(contentsOf: reference.appendingPathComponent("heal-cover-textured.dng.deflate"))
        var bytes = [UInt8](repeating: 0, count: 164534)
        let count = bytes.withUnsafeMutableBufferPointer { output in
            data.withUnsafeBytes { input in
                guard let dst = output.baseAddress,
                      let src = input.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dst, output.count, src, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        XCTAssertEqual(count, bytes.count)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("heal-cover-\(UUID()).dng")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try Data(bytes).write(to: url)
        return url
    }

    private func readReferenceGain() throws -> NativeHealGainGrid {
        let text = try String(contentsOf: reference.appendingPathComponent("heal-gain-dng-golden.ndjson"), encoding: .utf8)
        let line = try XCTUnwrap(text.split(separator: "\n").dropFirst().first)
        let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let hex = Array(try XCTUnwrap(row["gainData"] as? String))
        let bytes = try Data(Swift.stride(from: 0, to: hex.count - 1, by: 2).map {
            try XCTUnwrap(UInt8(String(hex[$0...($0 + 1)]), radix: 16))
        })
        return try XCTUnwrap(NativeHealGainGrid(data: bytes))
    }
}
