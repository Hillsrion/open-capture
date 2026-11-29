import Compression
import Foundation
import XCTest
@testable import ImageCore

final class NativeCoverBrushDabTests: XCTestCase {
    private typealias Raster = NativeMaskArchive.Raster
    private struct Capture: Decodable {
        let `case`: String
        let edge: Int
        let mode: Int
        let partial: Bool?
        let brush: [Float]
        let point: [Int]
        let window: [Int]
        let changed: Int
        let gray8: String
        let samples: [StrokeSample]?
        let split: Int?
        let rate: Int32?
    }

    private struct StrokeSample: Decodable {
        let sample: NativeCoverBrushStroke.Sample

        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            let x = try row.decode(Int32.self), y = try row.decode(Int32.self), time = try row.decode(Int32.self)
            let size = try row.decode(Float.self), hardness = try row.decode(Float.self)
            let opacity = try row.decode(Float.self), flow = try row.decode(Float.self)
            sample = .init(x: x, y: y, time: time, size: size, hardness: hardness, opacity: opacity, flow: flow)
        }
    }

    private func captures(_ fixture: String, count: Int) throws -> [Capture] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tools/NativeMaskReference/cover-brush-\(fixture).ndjson")
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, count + 1)
        return try lines.dropFirst().map { try JSONDecoder().decode(Capture.self, from: Data($0.utf8)) }
    }

    func testSeededNativeMode102MatchesEveryOriginalPixel() throws {
        for (fixture, count) in [("golden", 2), ("sweep", 28), ("blend", 4)] {
            for (i, capture) in try captures(fixture, count: count).enumerated() {
                try assertCapture(capture) { raster in
                    let p = capture.point, brush = capture.brush
                    let dab = NativeCoverBrushDab(x: Float(p[0]), y: Float(p[1]), size: brush[0],
                                                  hardness: brush[1], opacity: brush[2], flow: brush[3])
                    // Each fixture starts a fresh oracle process.
                    return try dab.applying(to: raster, seed: UInt32(5 + 7 * i))
                }
            }
        }
    }

    func testSeededPathsMatchEveryOriginalPixelIncludingContinuedBatches() throws {
        for (fixture, mode) in [("path", 102), ("path-clone", 103)] {
            var seed: UInt32 = 5
            for (i, capture) in try captures(fixture, count: 8).enumerated() {
                let samples = try XCTUnwrap(capture.samples).map(\.sample)
                XCTAssertEqual(samples.count, 4)
                let split = try XCTUnwrap(capture.split)
                XCTAssertEqual(split, [0, 2, 1, 0][i % 4])
                let dabs = try NativeCoverBrushStroke.deposits(for: samples, maximumDeposits: 20)
                XCTAssertEqual(dabs.count, [10, 10, 19, 7][i % 4])
                try assertCapture(capture, mode: mode) {
                    try NativeCoverBrushStroke.applying(samples, to: $0, seed: seed)
                }
                seed += split == 0 ? 7 : 8
            }
        }
    }

    /// The airbrush clock (a nonzero low BeginPath parameter word): a
    /// stationary hold dabs once per period, a one-pixel-per-sample move
    /// dabs on the clock instead of the spacing, and rate 0 keeps the
    /// movement-only law. The hold rates 25/60/0 emit 4/2/1 dabs, the slow
    /// move 4/2, a fast 10-pixel move 12 (the spacing band dominates, the
    /// due fraction only schedules), and a 300ms segment at rate 25 emits
    /// 12 clock-spaced dabs per sample - the frozen build-up proves the
    /// deposit approaches the falloff-scaled target per dab instead of
    /// saturating, and the due fraction merges with the fitted subdivision
    /// by taking the smaller one.
    func testSeededAirbrushClockDabsMatchEveryOriginalPixel() throws {
        let expectedDabs = ["hold-rate25": 4, "hold-rate60": 2, "hold-rate0": 1,
                            "slow-move-rate25": 4, "slow-move-rate0": 2,
                            "fast-move-rate25": 12, "slow-clock-move": 37]
        var seed: UInt32 = 5
        for capture in try captures("airbrush", count: 14) {
            let samples = try XCTUnwrap(capture.samples).map(\.sample)
            XCTAssertEqual(samples.count, 4)
            XCTAssertEqual(capture.split, 0)
            let rate = try XCTUnwrap(capture.rate)
            let dabs = try NativeCoverBrushStroke.deposits(for: samples, rate: rate, maximumDeposits: 64)
            XCTAssertEqual(dabs.count, try XCTUnwrap(expectedDabs[capture.case]), capture.case)
            try assertCapture(capture) {
                try NativeCoverBrushStroke.applying(samples, to: $0, seed: seed, rate: rate)
            }
            seed += 7
        }
    }

    private func assertCapture(_ capture: Capture, mode: Int = 102, apply: (Raster) throws -> Raster) throws {
        let width = 128, height = 96
        let p = capture.point, rect = capture.window, hex = capture.gray8
        let name = "\(capture.case) edge \(capture.edge)"
        guard p.count == 2, capture.brush.count == 4, rect.count == 4 else {
            return XCTFail("Bad \(name) reference")
        }
        XCTAssertEqual(capture.mode, mode, name)
        let mask: [UInt8] = (0..<(width * height)).map { index in
            Self.initialCoverage(x: index % width, y: index / width, center: capture.partial == true ? p : nil)
        }
        var expected = mask
        var start = hex.startIndex
        for y in rect[1]..<(rect[1] + rect[3]) {
            for x in rect[0]..<(rect[0] + rect[2]) {
                let end = try XCTUnwrap(hex.index(start, offsetBy: 2, limitedBy: hex.endIndex))
                let value = try XCTUnwrap(UInt8(hex[start..<end], radix: 16))
                if (0..<width).contains(x), (0..<height).contains(y) {
                    expected[y * width + x] = value
                } else {
                    XCTAssertEqual(value, 0, name)
                }
                start = end
            }
        }
        XCTAssertEqual(start, hex.endIndex, name)
        let result = try apply(.init(width: width, height: height, pixels: mask))
        XCTAssertEqual(result.width, width, name); XCTAssertEqual(result.height, height, name)
        let mismatches = result.pixels.indices.filter { result.pixels[$0] != expected[$0] }
        let examples = mismatches.prefix(5).map { index in
            "\(index % width),\(index / width): \(result.pixels[index]) != \(expected[index])"
        }
        XCTAssertTrue(mismatches.isEmpty, "\(name): \(mismatches.count) mismatches, first \(examples)")
        XCTAssertEqual(zip(mask, result.pixels).filter { $0 != $1 }.count, capture.changed, name)
    }

    private static func initialCoverage(x: Int, y: Int, center: [Int]?) -> UInt8 {
        if (92..<100).contains(x), (44..<52).contains(y) { return 255 }
        guard let center else { return 0 }
        let dx = x - center[0], dy = y - center[1]
        guard abs(dx) <= 9, abs(dy) <= 9 else { return 0 }
        let pattern = (dx + 9) * 17 + (dy + 9) * 31
        return UInt8(1 + pattern % 254)
    }

    func testFractionalStampAndClippedOrOffImageCoordinates() throws {
        let mask = Raster(width: 7, height: 5, pixels: .init(repeating: 0, count: 35))
        let centered = NativeCoverBrushDab(x: 0, y: 0, size: 3, hardness: 100, opacity: 100, flow: 100)
        let shifted = NativeCoverBrushDab(x: 0.5, y: 0, size: 3, hardness: 100, opacity: 100, flow: 100)
        let offImage = NativeCoverBrushDab(x: -100, y: 0, size: 3, hardness: 100, opacity: 100, flow: 100)
        let first = try centered.applying(to: mask, seed: 1)
        let second = try shifted.applying(to: mask, seed: 1)
        XCTAssertEqual(first.pixels[0], 255)
        XCTAssertGreaterThan(second.pixels[8], first.pixels[8])
        XCTAssertEqual(try offImage.applying(to: mask, seed: 1).pixels, mask.pixels)
    }

    func testRejectsMalformedBufferAndNonFiniteParameters() throws {
        let valid = Raster(width: 1, height: 1, pixels: [0])
        let malformed = Raster(width: Int.max, height: Int.max, pixels: [])
        let dab = NativeCoverBrushDab(x: 0, y: 0, size: 3, hardness: 50, opacity: 100, flow: 100)
        let nonFinite = NativeCoverBrushDab(x: .infinity, y: 0, size: 3, hardness: 50, opacity: 100, flow: 100)
        let invalidHardness = NativeCoverBrushDab(x: 0, y: 0, size: 3, hardness: .nan, opacity: 100, flow: 100)
        XCTAssertThrowsError(try dab.applying(to: malformed, seed: 1))
        XCTAssertThrowsError(try dab.applying(to: valid, seed: 1, maximumPixels: 0))
        XCTAssertThrowsError(try nonFinite.applying(to: valid, seed: 1))
        XCTAssertThrowsError(try invalidHardness.applying(to: valid, seed: 1))
    }

    func testPathBudgetsFailWithoutReturningPartialCoverage() throws {
        let mask = Raster(width: 16, height: 16, pixels: .init(repeating: 0, count: 256))
        let samples: [NativeCoverBrushStroke.Sample] = [0, 15].map {
            .init(x: $0, y: 8, time: 0, size: 3, hardness: 0, opacity: 100, flow: 100)
        }
        XCTAssertThrowsError(try NativeCoverBrushStroke.applying(samples, to: mask, seed: 5, maximumDeposits: 2)) {
            XCTAssertEqual($0 as? NativeMaskArchive.RasterError, .pixelLimitExceeded)
        }
        XCTAssertThrowsError(try NativeCoverBrushDab.applying(samples.map(\.dab), to: mask, seed: 5,
                                                               maximumPixels: 256, maximumWorkPixels: 1))
        XCTAssertEqual(try NativeCoverBrushStroke.applying([], to: mask, seed: 5).pixels, mask.pixels)
    }

    // MARK: - The Heal stroke mask stamp (the zone-replay deposit)

    private func inflateAutoSourceFixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "bin.deflate",
                                                  subdirectory: "NativeAutoSource"))
        let packed = try Data(contentsOf: url)
        var output = [UInt8](repeating: 0, count: 4 * 1024 * 1024)
        let size = compression_decode_buffer(&output, output.count,
                                              (packed as NSData).bytes,
                                              packed.count, nil, COMPRESSION_ZLIB)
        XCTAssertGreaterThan(size, 0, "inflate \(name)")
        return Data(output[0..<size])
    }

    func testStrokeMaskStampReproducesTheFrozenHealStrokeMasks() throws {
        // The `SStroke.mask` the native hands to the automatic Heal source
        // search is the dab's zone-replay coverage - the decoded
        // `DrawPathStroke` stamp at the corner distance convention, quantized
        // as `(weightQ20 * 255) >> 20` with no dither. The three frozen probe
        // masks (brush sizes 7, 26 and 70, falloff 50, opacity and flow 100)
        // must reproduce byte-exactly.
        let cases: [(fixture: String, size: Float, box: Int, stride: Int,
                     center: (x: Float, y: Float))] = [
            (fixture: "mask", size: 7, box: 16, stride: 32, center: (8, 8)),
            (fixture: "big-mask", size: 26, box: 48, stride: 48, center: (24, 24)),
            (fixture: "huge-rawmask", size: 70, box: 128, stride: 128, center: (64, 64)),
        ]
        for probe in cases {
            let data = try inflateAutoSourceFixture(probe.fixture)
            let stamp = NativeCoverBrushDab.strokeMaskStamp(
                size: probe.size, hardness: 50, opacity: 100, flow: 100,
                width: probe.box, height: probe.box,
                centerX: probe.center.x, centerY: probe.center.y)
            XCTAssertEqual(stamp.count, probe.box * probe.box)
            var mismatched = 0
            for y in 0..<probe.box {
                for x in 0..<probe.box {
                    if stamp[y * probe.box + x] != data[y * probe.stride + x] {
                        mismatched += 1
                    }
                }
            }
            XCTAssertEqual(mismatched, 0, "\(probe.fixture) must be byte-exact")
        }
    }

    func testStrokeMaskStampReproducesTheBoxSweepWindows() throws {
        // The `heal-auto-source-box-sweep` probe (15 brush sizes/positions,
        // both guard variants) dumps the raw SStroke.mask planes at the
        // search entry. The native allocates the UNCLIPPED quantized stroke
        // box and the clipped bbox is a window into it, so corner strokes
        // exercise the stamp with the dab center at or beyond the window
        // edge and planes larger than - even non-square beyond - the box
        // (26@(5,7): plane 52x48, window 32x32). All 30 dumped windows are
        // byte-exact against the stamp; these three freeze the tiny size
        // (3), the 70@(0,0) corner (center on the window corner) and the
        // non-square 26@(5,7) corner.
        let cases: [(fixture: String, size: Float, width: Int, height: Int,
                     center: (x: Float, y: Float))] = [
            (fixture: "boxsweep3-rawmask", size: 3, width: 8, height: 8, center: (4, 4)),
            (fixture: "boxsweep70corner-rawmask", size: 70, width: 64, height: 64, center: (0, 0)),
            (fixture: "boxsweep26corner-rawmask", size: 26, width: 32, height: 32, center: (5, 7)),
        ]
        for probe in cases {
            let data = try inflateAutoSourceFixture(probe.fixture)
            let stamp = NativeCoverBrushDab.strokeMaskStamp(
                size: probe.size, hardness: 50, opacity: 100, flow: 100,
                width: probe.width, height: probe.height,
                centerX: probe.center.x, centerY: probe.center.y)
            XCTAssertEqual(data, Data(stamp), "\(probe.fixture) must be byte-exact")
        }
    }

    func testStrokeMaskStampScalesWithOpacityAndFlowAndRejectsInvalidBrushes() throws {
        // Opacity and flow follow the zone-replay deposit: the value scales
        // with the rounded Q8 target and the rounded Q10 rate. Zero opacity
        // or flow leaves the mask empty, as does an invalid size.
        let full = NativeCoverBrushDab.strokeMaskStamp(
            size: 26, hardness: 50, opacity: 100, flow: 100,
            width: 48, height: 48, centerX: 24, centerY: 24)
        let halfOpacity = NativeCoverBrushDab.strokeMaskStamp(
            size: 26, hardness: 50, opacity: 50, flow: 100,
            width: 48, height: 48, centerX: 24, centerY: 24)
        XCTAssertEqual(full[24 * 48 + 24], 255)
        XCTAssertEqual(halfOpacity[24 * 48 + 24], 128)  // Int(127.5 + 0.5) Q8 target
        XCTAssertGreaterThan(halfOpacity[24 * 48 + 24], 0)
        let empty = [UInt8](repeating: 0, count: 48 * 48)
        XCTAssertEqual(NativeCoverBrushDab.strokeMaskStamp(
            size: 26, hardness: 50, opacity: 0, flow: 100,
            width: 48, height: 48, centerX: 24, centerY: 24), empty)
        XCTAssertEqual(NativeCoverBrushDab.strokeMaskStamp(
            size: .nan, hardness: 50, opacity: 100, flow: 100,
            width: 48, height: 48, centerX: 24, centerY: 24), empty)
    }

    /// The PLAIN Draw Mask (mode 0) and its erase (mode 1) store the
    /// DITHERED drawing - the same EndPathLocked tile-blend deposit as the
    /// repair brush - unlike the auto-mask family (mode 2/3), whose stored
    /// coverage is the undithered zone-replay stamp (the +0xec0c=7 sweep row
    /// equals `strokeMaskStamp` byte-exactly). The `auto-mask-law-dng`
    /// probe's plain variants (brush 16/50/100/100, one dab at (64,128))
    /// freeze the row, the column and the erase over a 128 prefill; the
    /// dither seed is the probe's process-wide stroke-revision counter (the
    /// 11 auto strokes before the first plain one advance it by two each,
    /// so the draw row lands on seed 22, the column stroke on 25 and the
    /// erase on 26 - each row byte-exact across both 64-px tiles it spans).
    func testPlainModeZeroDepositMatchesTheAutoMaskLawRows() throws {
        let drawRow = [5, 16, 38, 74, 128, 183, 223, 247, 255, 255, 255, 255, 255, 255, 255, 255, 255,
                       247, 223, 183, 128, 74, 38, 16, 5]
        let column = [5, 16, 38, 74, 127, 183, 223, 247, 255, 255, 255, 255, 255, 255, 255, 255, 255,
                      247, 223, 183, 127, 74, 38, 16, 5]
        let eraseRow = [125, 120, 109, 91, 64, 36, 16, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                       4, 16, 36, 64, 91, 109, 120, 126]
        let dab = NativeCoverBrushDab(x: 64, y: 128, size: 16, hardness: 50, opacity: 100, flow: 100)
        func deposit(seed: UInt32, prefill: UInt8, erasing: Bool) throws -> Raster {
            try NativeCoverBrushDab.applying(
                [dab], to: Raster(width: 320, height: 256,
                                  pixels: [UInt8](repeating: prefill, count: 320 * 256)),
                seed: seed, maximumPixels: 320 * 256, erasing: erasing)
        }
        func row(_ raster: Raster) -> [Int] {
            (52...76).map { Int(raster.pixels[128 * 320 + $0]) }
        }
        func columnSamples(_ raster: Raster) -> [Int] {
            (116...140).map { Int(raster.pixels[$0 * 320 + 64]) }
        }
        XCTAssertEqual(row(try deposit(seed: 22, prefill: 0, erasing: false)), drawRow,
                       "the mode-0 draw row must be byte-exact")
        XCTAssertEqual(columnSamples(try deposit(seed: 25, prefill: 0, erasing: false)), column,
                       "the mode-0 column must be byte-exact")
        XCTAssertEqual(row(try deposit(seed: 26, prefill: 128, erasing: true)), eraseRow,
                       "the mode-1 erase row must be byte-exact")
    }
}
