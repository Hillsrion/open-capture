import Compression
import Foundation
import XCTest
@testable import ImageCore

final class NativeHealGainAnalysisTests: XCTestCase {
    private let width = 144, height = 120, stride = 144 * 3 + 7
    private var region: NativeHealGainAnalysis.Bounds { .init(x: 8, y: 8, width: 40, height: 96) }

    func testFitsAllNativeGainsExactlyFromCapturedCoverRGB16() throws {
        let reference = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tools/NativeMaskReference")
        let compressed = try Data(contentsOf: reference.appendingPathComponent("heal-cover-rgb16.deflate"))
        let text = try String(contentsOf: reference.appendingPathComponent("heal-gain-dng-golden.ndjson"), encoding: .utf8)
        let line = try XCTUnwrap(text.split(separator: "\n").dropFirst().first)
        let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let hex = Array(try XCTUnwrap(row["gainData"] as? String))
        XCTAssertEqual(hex.count, 2 * 148)
        guard hex.count.isMultiple(of: 2) else { return }
        let bytes = try Data(Swift.stride(from: 0, to: hex.count, by: 2).map {
            try XCTUnwrap(UInt8(String(hex[$0...($0 + 1)]), radix: 16))
        })
        let expected = try XCTUnwrap(NativeHealGainGrid(data: bytes))
        let w = 320, h = 256
        var rgb = [UInt16](repeating: 0, count: w * h * 3)
        let decodedCount = rgb.withUnsafeMutableBytes { output in
            compressed.withUnsafeBytes { input in
                guard let dst = output.bindMemory(to: UInt8.self).baseAddress,
                      let src = input.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dst, output.count, src, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        XCTAssertEqual(decodedCount, w * h * 6)
        let pixels: [UInt8] = (0..<(w * h)).map { i in
            (128..<192).contains(i % w) && (112..<176).contains(i / w) ? 255 : 0
        }
        let drawing = NativeMaskArchive.Raster(width: w, height: h, pixels: pixels)
        let zone = try XCTUnwrap(NativeRepairSimpleZone(drawing: drawing))
        let fit = try XCTUnwrap(NativeHealGainAnalysis.build(rgb16: rgb.map(UInt16.init(littleEndian:)),
            rgbRowStride: w * 3, drawing: drawing, zone: zone, bounds: zone.bounds,
            source: .init(x: 32, y: 112), destination: .init(x: 160, y: 144)))
        for y: Float in [112, 144, 176] {
            for x: Float in [128, 160, 192] {
                let point = SIMD2(x, y)
                let actual = fit.gain(atRawPixel: point), target = expected.gain(atRawPixel: point)
                XCTAssertEqual([actual.x.bitPattern, actual.y.bitPattern, actual.z.bitPattern],
                               [target.x.bitPattern, target.y.bitPattern, target.z.bitPattern], "Gain at \(point)")
            }
        }
    }

    func testRGB16ThroughFitSolveAndApplyPreservesPerChannelRatios() throws {
        let target: SIMD3<UInt16> = .init(12000, 18000, 12000)
        let source: SIMD3<UInt16> = .init(6000, 12000, 16000)
        let rgb = rgb16 { x, _ in x >= 72 ? source : target }
        let drawing = raster { x, y in (8..<48).contains(x) && (8..<104).contains(y) ? 128 : 0 }
        let simpleZone = try XCTUnwrap(NativeRepairSimpleZone(drawing: drawing))
        let grid = try XCTUnwrap(NativeHealGainAnalysis.build(rgb16: rgb, rgbRowStride: stride,
            drawing: drawing, zone: simpleZone, bounds: simpleZone.bounds,
            source: .init(x: 96, y: 24), destination: .init(x: 24, y: 24)))
        for point: SIMD2<Float> in [.init(8, 8), .init(28, 48), .init(47, 103)] {
            let gain = grid.gain(atRawPixel: point)
            XCTAssertEqual(gain.x, 2, accuracy: 0.009)
            XCTAssertEqual(gain.y, 1.5, accuracy: 0.009)
            XCTAssertEqual(gain.z, 0.75, accuracy: 0.009)
        }

        // Pass the fitted grid into the working-buffer blend rather than
        // merely asserting that a grid was allocated. Source and target
        // use the same ratios in this controlled linear buffer.
        let position = 32 * width + 24
        var coverage = [UInt8](repeating: 0, count: width * height)
        coverage[position] = 255
        let base = (0..<(width * height)).flatMap { i -> [Float] in
            i % width >= 72 ? [0.25, 0.5, 0.5] : [0.5, 0.75, 0.375]
        }
        let repaired = try XCTUnwrap(NativeSimpleClone.apply(base: base, coverage: coverage, width: width, height: height,
            rgbRowStride: width * 3, maskRowStride: width, source: .init(x: 96, y: 32), destination: .init(x: 24, y: 32),
            scale: 1, opacity: 1, healGain: grid))
        for i in 0..<3 { XCTAssertEqual(repaired[position * 3 + i], base[position * 3 + i], accuracy: 0.005) }
    }

    func testZoneWeightsChangeFitWithoutChangingTheDrawing() throws {
        let rgb = rgb16 { x, y in
            .init(repeating: x < 72 ? 12000 : (y < 56 ? 8000 : 16000))
        }
        let drawing = raster { x, y in (8..<48).contains(x) && (8..<104).contains(y) ? 120 : 0 }
        let upper = raster { x, y in (8..<48).contains(x) && (8..<40).contains(y) ? 255 : 0 }
        let lower = raster { x, y in (8..<48).contains(x) && (76..<104).contains(y) ? 255 : 0 }
        let high = try XCTUnwrap(analyze(rgb, drawing: drawing, zone: upper))
        let low = try XCTUnwrap(analyze(rgb, drawing: drawing, zone: lower))
        XCTAssertEqual(high.gain(atRawPixel: .init(24, 20)).x, 1.5, accuracy: 0.01)
        XCTAssertEqual(low.gain(atRawPixel: .init(24, 88)).x, 0.75, accuracy: 0.01)
    }

    func testUninformativeOrMalformedInputDoesNotFabricateAGrid() {
        let rgb = rgb16 { _, _ in .init(repeating: 11000) }
        let filled = raster { _, _ in 255 }
        XCTAssertNil(analyze(rgb, drawing: filled, zone: filled)) // No edges in the analysis window.
        XCTAssertNil(analyze(rgb, drawing: filled, zone: raster { _, _ in 0 }))
        XCTAssertNil(analyze(Array(rgb.dropLast()), drawing: filled, zone: filled))
        XCTAssertNil(analyze(rgb, drawing: filled, zone: .init(width: width, height: height, pixels: [])))
    }

    func testAnalysisOffsetRoundsSourceThenTruncatesSignedDifference() {
        XCTAssertEqual(NativeHealGainAnalysis.offset(32, 160), -127)
        XCTAssertEqual(NativeHealGainAnalysis.offset(160, 32), 128)
        XCTAssertEqual(NativeHealGainAnalysis.offset(1.75, 2.75), 0)
        XCTAssertEqual(NativeHealGainAnalysis.offset(6.25, 2.75), 4)
        XCTAssertNil(NativeHealGainAnalysis.offset(.infinity, 0))
    }

    func testFitClampsBoxBorderAtNarrowLastNode() throws {
        let bounds = NativeHealGainAnalysis.Bounds(x: 8, y: 8, width: 33, height: 33)
        let rgb = rgb16 { x, _ in .init(repeating: x >= 72 ? 8000 : 12000) }
        let drawing = raster { x, y in (8..<41).contains(x) && (8..<41).contains(y) ? 120 : 0 }
        let zone = try XCTUnwrap(NativeRepairSimpleZone(drawing: drawing))
        let result = try XCTUnwrap(NativeHealGainAnalysis.build(rgb16: rgb, rgbRowStride: stride,
            drawing: drawing, zone: zone, bounds: bounds,
            source: .init(x: 96, y: 24), destination: .init(x: 24, y: 24)))
        XCTAssertEqual(result.gain(atRawPixel: .init(40, 40)).x, 1.5, accuracy: 0.01)
    }

    private func analyze(_ rgb: [UInt16], drawing: NativeMaskArchive.Raster,
                         zone: NativeMaskArchive.Raster) -> NativeHealGainGrid? {
        NativeHealGainAnalysis.build(rgb16: rgb, rgbRowStride: stride, drawing: drawing, zone: zone,
            bounds: region, source: .init(x: 96, y: 24), destination: .init(x: 24, y: 24))
    }

    private func rgb16(_ value: (Int, Int) -> SIMD3<UInt16>) -> [UInt16] {
        var rgb = [UInt16](repeating: 0xffff, count: stride * height)
        for y in 0..<height {
            for x in 0..<width {
                let v = value(x, y), i = y * stride + 3 * x
                rgb[i] = v.x; rgb[i + 1] = v.y; rgb[i + 2] = v.z
            }
        }
        return rgb
    }

    private func raster(_ value: (Int, Int) -> UInt8) -> NativeMaskArchive.Raster {
        .init(width: width, height: height, pixels: (0..<height).flatMap { y in (0..<width).map { value($0, y) } })
    }
}
