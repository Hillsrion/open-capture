import Compression
import XCTest

@testable import ImageCore

/// Tests for the ported automatic Heal source search
/// (`P19::MaskCover::SimpleSourceSearch`).
///
/// The end-to-end fixtures are the exact buffers the shipped binary passed to
/// its `ComparePatch` for the `heal-auto-source-dng` probe (stroke (200,100),
/// bare, 16x16 - the level-0 `ComparePatch` input is the RAW stroke mask),
/// plus the `heal-auto-source-big-dng` probe's two-level pyramid buffers
/// (brush size 26 -> a 48x48 stroke, nLevels = 2). The expected winners are
/// the goldens' `(215, 101)` and `(245, 100)`.
final class NativeAutoSourceSearchTests: XCTestCase {
    // MARK: - Fixtures

    private func inflate(_ name: String) throws -> Data {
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

    private func loadNativeRun() throws -> (mask: NativeAutoSourceSearch.Grey8Plane,
                                            cover: NativeAutoSourceSearch.Grey8Plane,
                                            layer: NativeAutoSourceSearch.RGB16Plane) {
        let maskData = try inflate("mask")
        XCTAssertEqual(maskData.count, 512) // 16x16 Grey8, stride 32
        let mask = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](maskData), width: 16, height: 16,
                                                     stride: 32)
        let coverData = try inflate("cover")
        XCTAssertEqual(coverData.count, 320 * 256)
        let cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](coverData), width: 320, height: 256,
                                                      stride: 320)
        let rgbData = try inflate("rgb")
        XCTAssertEqual(rgbData.count, 320 * 256 * 6)
        let samples = rgbData.withUnsafeBytes { raw -> [UInt16] in
            var values = [UInt16](repeating: 0, count: rgbData.count / 2)
            for index in 0..<values.count {
                values[index] = raw.load(fromByteOffset: index * 2, as: UInt16.self)
            }
            return values
        }
        let layer = NativeAutoSourceSearch.RGB16Plane(data: samples, width: 320, height: 256)
        return (mask, cover, layer)
    }

    /// The `heal-auto-source-big-dng` probe's dumped buffers (brush size 26 ->
    /// a 48x48 stroke at (176, 76), nLevels = 2): the level-0 inpainted layer,
    /// cover and RAW stroke mask, plus the level-1 ResizeSuper copies the
    /// native built for the coarse search pass.
    private func loadBigRun() throws -> (mask: NativeAutoSourceSearch.Grey8Plane,
                                         cover: NativeAutoSourceSearch.Grey8Plane,
                                         layer: NativeAutoSourceSearch.RGB16Plane,
                                         level1Mask: NativeAutoSourceSearch.Grey8Plane,
                                         level1Cover: NativeAutoSourceSearch.Grey8Plane,
                                         level1Layer: NativeAutoSourceSearch.RGB16Plane) {
        let maskData = try inflate("big-mask")
        XCTAssertEqual(maskData.count, 48 * 48) // the raw SStroke.mask, unpadded
        let mask = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](maskData), width: 48, height: 48,
                                                     stride: 48)
        let coverData = try inflate("big-cover")
        XCTAssertEqual(coverData.count, 320 * 256)
        let cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](coverData), width: 320, height: 256,
                                                      stride: 320)
        let rgbData = try inflate("big-rgb")
        XCTAssertEqual(rgbData.count, 320 * 256 * 6)
        let samples = rgbData.withUnsafeBytes { raw -> [UInt16] in
            var values = [UInt16](repeating: 0, count: rgbData.count / 2)
            for index in 0..<values.count {
                values[index] = raw.load(fromByteOffset: index * 2, as: UInt16.self)
            }
            return values
        }
        let layer = NativeAutoSourceSearch.RGB16Plane(data: samples, width: 320, height: 256)

        let level1MaskData = try inflate("big-l1-mask")
        XCTAssertEqual(level1MaskData.count, 24 * 32) // 24x24 Grey8, stride 32
        let level1Mask = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](level1MaskData),
                                                           width: 24, height: 24, stride: 32)
        let level1CoverData = try inflate("big-l1-cover")
        XCTAssertEqual(level1CoverData.count, 160 * 128)
        let level1Cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](level1CoverData),
                                                             width: 160, height: 128, stride: 160)
        let level1RgbData = try inflate("big-l1-rgb")
        XCTAssertEqual(level1RgbData.count, 160 * 128 * 6)
        let level1Samples = level1RgbData.withUnsafeBytes { raw -> [UInt16] in
            var values = [UInt16](repeating: 0, count: level1RgbData.count / 2)
            for index in 0..<values.count {
                values[index] = raw.load(fromByteOffset: index * 2, as: UInt16.self)
            }
            return values
        }
        let level1Layer = NativeAutoSourceSearch.RGB16Plane(data: level1Samples, width: 160, height: 128)
        return (mask, cover, layer, level1Mask, level1Cover, level1Layer)
    }

    // MARK: - The spiral ring

    func testSpiralMatchesNativeTracePositions() throws {
        // The native's spiral candidate trace for the stroke box (192, 92, 16, 16)
        // in a 320x256 layer: 1917 stored candidates. The original LLDB trace
        // (breakpoint on the in-place store at 0x1281890) reported 1915, but the
        // candidate vector starts with capacity 512 (malloc(0x1800) / 12 bytes)
        // and doubles on growth; stores that trigger a growth go through the
        // reallocation path and land at 0x1281998 instead. A breakpoint there
        // shows exactly two extra stores, in sequence:
        //   GROWSTORE #1 (216,74)   -> candidate #513
        //   GROWSTORE #2 (228,103)  -> candidate #1025
        // so the full native sequence is the 1917 candidates below.
        let candidates = NativeAutoSourceSearch.spiralCandidates(
            strokeX: 192, strokeY: 92, patchWidth: 16, patchHeight: 16, minDimension: 16)
        XCTAssertEqual(candidates.count, 1917)
        let heads = candidates.prefix(10).map { [$0.x, $0.y] }
        XCTAssertEqual(heads, [[200, 92], [200, 94], [200, 97], [200, 100], [197, 100],
                               [194, 100], [192, 100], [190, 100], [187, 100], [184, 100]])
        let tails = candidates.suffix(5).map { [$0.x, $0.y] }
        XCTAssertEqual(tails, [[236, 87], [236, 88], [236, 89], [236, 90], [236, 91]])
        // The two growth-path stores, at their exact positions in the sequence.
        XCTAssertEqual([candidates[512].x, candidates[512].y], [216, 74])
        XCTAssertEqual([candidates[1024].x, candidates[1024].y], [228, 103])
        // Square-ring geometry: max(|dx|, |dy|) == radiusFactor * minDimension.
        XCTAssertEqual(Set(candidates.map { max(abs($0.x - 192), abs($0.y - 92)) }),
                       Set([8, 12, 16, 20, 24, 28, 32, 36, 40, 44]))
    }

    // MARK: - ComparePatch

    func testComparePatchHandComputedValues() throws {
        // 1x1 patch, mask 74 (near the weight peak), no cover, channel
        // differences (10, -20, 30): var_c = d^2 - (0.5 d)^2 = 0.75 d^2.
        let mask = NativeAutoSourceSearch.Grey8Plane(data: [74], width: 1, height: 1, stride: 1)
        let cover = NativeAutoSourceSearch.Grey8Plane(width: 4, height: 4)
        var layer = NativeAutoSourceSearch.RGB16Plane(data: [UInt16](repeating: 0, count: 4 * 4 * 3),
                                                     width: 4, height: 4)
        for channel in 0..<3 { layer.data[(1 * 4 + 1) * 3 + channel] = 0 }
        for channel in 0..<3 { layer.data[(2 * 4 + 2) * 3 + channel] = 0 }
        layer.data[(1 * 4 + 1) * 3 + 0] = 10
        layer.data[(1 * 4 + 1) * 3 + 1] = 1000 - 20
        layer.data[(1 * 4 + 1) * 3 + 2] = 0
        layer.data[(2 * 4 + 2) * 3 + 0] = 0
        layer.data[(2 * 4 + 2) * 3 + 1] = 1000
        layer.data[(2 * 4 + 2) * 3 + 2] = 30
        let score = NativeAutoSourceSearch.comparePatch(
            maskPatch: mask, coverMask: cover, layer: layer,
            destination: (1, 1), candidate: (2, 2))
        XCTAssertEqual(score, 1050.0, accuracy: 0.001)
    }

    func testComparePatchOverlapAccumulatesCoverBytesAndScalesScore() throws {
        // 2x2 patch, mask 74 everywhere, one cover byte of 100 under the
        // candidate: the covered pixel joins only the overlap sum.
        let mask = NativeAutoSourceSearch.Grey8Plane(data: [74, 74, 74, 74], width: 2, height: 2,
                                                     stride: 2)
        var cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](repeating: 0, count: 16),
                                                         width: 4, height: 4, stride: 4)
        cover.data[(2 * 4 + 2)] = 100
        var layer = NativeAutoSourceSearch.RGB16Plane(data: [UInt16](repeating: 0, count: 4 * 4 * 3),
                                                      width: 4, height: 4)
        // Uniform difference of 10 on channel 0 across the patch.
        for y in 0..<4 {
            for x in 0..<4 {
                layer.data[(y * 4 + x) * 3 + 0] = UInt16(1000 + (x < 2 && y < 2 ? 0 : 10))
            }
        }
        for y in 0..<2 {
            for x in 0..<2 {
                layer.data[(y * 4 + x) * 3 + 0] = 1000
            }
        }
        let score = NativeAutoSourceSearch.comparePatch(
            maskPatch: mask, coverMask: cover, layer: layer,
            destination: (0, 0), candidate: (2, 2))
        // var = 0.75 * 10^2 = 75; score = (1 + (K/4) * 100) * 75.
        XCTAssertEqual(score, 7427.9419, accuracy: 0.01)
    }

    func testComparePatchRejectsHeavilyCoveredCandidates() throws {
        // A 2x2 patch rejects when overlap > 255 * 4 / 4 = 255.
        let mask = NativeAutoSourceSearch.Grey8Plane(data: [74, 74, 74, 74], width: 2, height: 2,
                                                     stride: 2)
        var cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](repeating: 0, count: 16),
                                                         width: 4, height: 4, stride: 4)
        // The candidate's 2x2 patch at (2,2): cover pixels (2,2), (3,2), (2,3), (3,3).
        for index in [10, 11, 14, 15] { cover.data[index] = 64 } // 256 total
        let layer = NativeAutoSourceSearch.RGB16Plane(data: [UInt16](repeating: 0, count: 4 * 4 * 3),
                                                      width: 4, height: 4)
        let score = NativeAutoSourceSearch.comparePatch(
            maskPatch: mask, coverMask: cover, layer: layer,
            destination: (0, 0), candidate: (2, 2))
        XCTAssertEqual(score, NativeAutoSourceSearch.floatMax)

        // At exactly the threshold (255) the candidate survives.
        for index in [10, 11, 14] { cover.data[index] = 85 }
        cover.data[15] = 0
        let boundary = NativeAutoSourceSearch.comparePatch(
            maskPatch: mask, coverMask: cover, layer: layer,
            destination: (0, 0), candidate: (2, 2))
        XCTAssertEqual(boundary, 0.0, accuracy: 0.001)
    }

    func testComparePatchSkipsMaskBelowTwoAndUncoveredInterior() throws {
        // Mask values 0 and 1 are skipped; a fully-zero mask leaves no weight.
        let mask = NativeAutoSourceSearch.Grey8Plane(data: [0, 1, 255, 74], width: 2, height: 2,
                                                     stride: 2)
        let cover = NativeAutoSourceSearch.Grey8Plane(width: 4, height: 4)
        let layer = NativeAutoSourceSearch.RGB16Plane(data: [UInt16](repeating: 500, count: 4 * 4 * 3),
                                                      width: 4, height: 4)
        let score = NativeAutoSourceSearch.comparePatch(
            maskPatch: mask, coverMask: cover, layer: layer,
            destination: (0, 0), candidate: (2, 2))
        // Identical content: zero variance, zero overlap.
        XCTAssertEqual(score, 0.0, accuracy: 0.0001)

        let empty = NativeAutoSourceSearch.Grey8Plane(data: [0, 0, 0, 0], width: 2, height: 2,
                                                      stride: 2)
        let rejected = NativeAutoSourceSearch.comparePatch(
            maskPatch: empty, coverMask: cover, layer: layer,
            destination: (0, 0), candidate: (2, 2))
        XCTAssertEqual(rejected, NativeAutoSourceSearch.floatMax)
    }

    // MARK: - The pipeline on the native buffers

    func testSearchReproducesNativeAutoSourceOnDumpedBuffers() throws {
        let planes = try loadNativeRun()
        let result = try XCTUnwrap(NativeAutoSourceSearch.searchWithPreparedMask(
            strokeX: 192, strokeY: 92, strokeWidth: 16, strokeHeight: 16,
            layer: planes.layer, coverMask: planes.cover, maskPatch: planes.mask,
            arrows: [NativeAutoSourceSearch.ArrowOffset(dx: -64, dy: -24)]))
        // The golden: {"type":2,"options":8,"id":2,"source":[215,101],
        // "destination":[200,100]} - the source is 15 px right and 1 px down
        // of the stroke sample, and the LLDB trace's final best was (207, 93)
        // with score 4257.53.
        XCTAssertEqual(result.sourceX, 215)
        XCTAssertEqual(result.sourceY, 101)
        XCTAssertEqual(result.destinationX, 200)
        XCTAssertEqual(result.destinationY, 100)
        XCTAssertEqual(result.score, 4257.53, accuracy: 0.01)
        XCTAssertNil(result.reusedArrow)
    }

    func testBoxBlurInsetsAndTruncates() throws {
        // The coarse-patch blur keeps the 2 px border ring raw and averages
        // the interior with truncating division (sum / 25).
        let raw = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](repeating: 255, count: 16 * 32),
                                                    width: 16, height: 16, stride: 32)
        let blurred = NativeAutoSourceSearch.boxBlurInset5x5(raw)
        XCTAssertEqual(blurred.pixel(x: 0, y: 0), 255, "border ring stays raw")
        XCTAssertEqual(blurred.pixel(x: 15, y: 15), 255, "border ring stays raw")
        XCTAssertEqual(blurred.pixel(x: 8, y: 8), 255, "uniform mask blurs to itself")
        var mixed = raw
        mixed.data[8 * 32 + 8] = 0
        let soft = NativeAutoSourceSearch.boxBlurInset5x5(mixed)
        XCTAssertEqual(soft.pixel(x: 8, y: 8), 244) // 24 * 255 / 25, truncating
        XCTAssertEqual(soft.pixel(x: 5, y: 8), 255, "outside the kernel stays raw")
    }

    // MARK: - The pyramid (the big-brush probe, nLevels = 2)

    func testResizeSuperHalfReproducesTheNativeLevel1Layer() throws {
        // ICPP_ResizeSuper_16u_C3R at scale 0.5, decoded: the 2x2 box
        // average with round-half-up. Byte-exact against the level-1 layer
        // the native handed to ComparePatch.
        let big = try loadBigRun()
        let resized = NativeAutoSourceSearch.resizeSuperHalf(big.layer)
        XCTAssertEqual(resized.width, 160)
        XCTAssertEqual(resized.height, 128)
        XCTAssertEqual(resized.data, big.level1Layer.data, "level-1 layer must be byte-exact")
    }

    func testResizeSuperHalfReproducesTheNativeLevel1Cover() throws {
        // The Grey8 ResizeSuper follows the same 2x2 box law.
        let big = try loadBigRun()
        let resized = NativeAutoSourceSearch.resizeSuperHalf(big.cover)
        XCTAssertEqual(resized.width, 160)
        XCTAssertEqual(resized.height, 128)
        var mismatched = 0
        for y in 0..<128 {
            for x in 0..<160 {
                if resized.pixel(x: x, y: y) != big.level1Cover.pixel(x: x, y: y) { mismatched += 1 }
            }
        }
        XCTAssertEqual(mismatched, 0, "level-1 cover must be byte-exact")
    }

    func testCoarseMaskPatchComposesResizeThenBlur() throws {
        // The coarse mask patch: ResizeSuper the RAW stroke mask, then the
        // 5x5 truncating box blur on the inset region. Byte-exact against
        // the level-1 patch the native handed to ComparePatch.
        let big = try loadBigRun()
        let composed = NativeAutoSourceSearch.boxBlurInset5x5(
            NativeAutoSourceSearch.resizeSuperHalf(big.mask))
        XCTAssertEqual(composed.width, 24)
        XCTAssertEqual(composed.height, 24)
        var mismatched = 0
        for y in 0..<24 {
            for x in 0..<24 {
                if composed.pixel(x: x, y: y) != big.level1Mask.pixel(x: x, y: y) { mismatched += 1 }
            }
        }
        XCTAssertEqual(mismatched, 0, "level-1 mask patch must be byte-exact")
    }

    func testSearchRunsTheTwoLevelPyramidAndMatchesTheBigGolden() throws {
        // The big-brush probe (stroke box (176, 76, 48, 48), nLevels = 2):
        // the spiral runs at the coarse level, a 4x4 refinement runs per
        // level down to full resolution, and the arrow reuse happens at full
        // resolution. The golden: {"type":2,"options":8,"id":2,
        // "source":[245,100],"destination":[200,100]}.
        let big = try loadBigRun()
        let result = try XCTUnwrap(NativeAutoSourceSearch.search(
            strokeX: 176, strokeY: 76, strokeWidth: 48, strokeHeight: 48,
            layer: big.layer, coverMask: big.cover, strokeMaskPatch: big.mask,
            arrows: [NativeAutoSourceSearch.ArrowOffset(dx: -64, dy: -24)]))
        XCTAssertEqual(result.sourceX, 245)
        XCTAssertEqual(result.sourceY, 100)
        XCTAssertEqual(result.destinationX, 200)
        XCTAssertEqual(result.destinationY, 100)
        // The from-scratch reimplementation of the pipeline on these buffers
        // scores the final best (221, 76) at 1572.98.
        XCTAssertEqual(result.score, 1572.98, accuracy: 0.5)
        XCTAssertNil(result.reusedArrow)
    }

    func testSearchMatchesEveryBigProbeGolden() throws {
        // The big probe's five stroke positions, bare and analysed (the
        // analysed variants carry the clone repair's rendered coverage and
        // healed pixels, so the layer and cover differ). The inputs are the
        // level-0 ComparePatch buffers dumped per case; the expected sources
        // are the goldens in heal-auto-source-big-dng-golden.ndjson (edge
        // 0). The arrow-reuse zone test is live-verified: the bare variants
        // carry the zone grown with the new stroke (the clone disc bbox
        // union the stroke box), the analysed variants the sealed
        // clone-only zone (92..100, 44..52) which does NOT overlap the new
        // stroke, so the arrow is skipped there. Case 6 - the bare stroke
        // clipped into the image corner - is the one probe case where the
        // ARROW REUSE wins (its 1/3-multiplied score beats the search
        // best): the native attaches the stroke to the existing clone
        // arrow and appends no new one (its refit count stays at 1).
        struct ProbeCase {
            let index: Int
            let strokeX: Int
            let strokeY: Int
            let maskRegion: (x: Int, y: Int, w: Int, h: Int)
            let maskBufferHeight: Int
            let zone: (minX: Int, maxX: Int, minY: Int, maxY: Int)?
            let expected: (x: Float, y: Float)?
            let expectedReuse: Int?
        }
        let sealedZone: (minX: Int, maxX: Int, minY: Int, maxY: Int) = (92, 100, 44, 52)
        let cases = [
            // bare (200,100): zone grown with the stroke (176..224, 76..124)
            ProbeCase(index: 0, strokeX: 176, strokeY: 76,
                      maskRegion: (0, 0, 48, 48), maskBufferHeight: 48,
                      zone: (92, 224, 44, 124), expected: (245, 100), expectedReuse: nil),
            ProbeCase(index: 1, strokeX: 176, strokeY: 76,
                      maskRegion: (0, 0, 48, 48), maskBufferHeight: 48,
                      zone: sealedZone, expected: (245, 100), expectedReuse: nil),
            // bare (100,180): stroke (76..124, 156..204)
            ProbeCase(index: 2, strokeX: 76, strokeY: 156,
                      maskRegion: (0, 0, 48, 48), maskBufferHeight: 48,
                      zone: (76, 124, 44, 204), expected: (146, 180), expectedReuse: nil),
            ProbeCase(index: 3, strokeX: 76, strokeY: 156,
                      maskRegion: (0, 0, 48, 48), maskBufferHeight: 48,
                      zone: sealedZone, expected: (145, 180), expectedReuse: nil),
            // bare (10,10): stroke (0..36, 0..36), clipped mask buffer
            ProbeCase(index: 4, strokeX: 0, strokeY: 0,
                      maskRegion: (16, 16, 36, 36), maskBufferHeight: 52,
                      zone: (0, 100, 0, 52), expected: (47, 18), expectedReuse: nil),
            ProbeCase(index: 5, strokeX: 0, strokeY: 0,
                      maskRegion: (16, 16, 36, 36), maskBufferHeight: 52,
                      zone: sealedZone, expected: (47, 18), expectedReuse: nil),
            // bare (300,240): the corner-clipped stroke (276..320, 216..256):
            // the arrow reuse wins; the stroke attaches to the clone arrow.
            ProbeCase(index: 6, strokeX: 276, strokeY: 216,
                      maskRegion: (0, 0, 44, 40), maskBufferHeight: 48,
                      zone: (92, 320, 44, 256), expected: (234, 212), expectedReuse: 0),
            ProbeCase(index: 7, strokeX: 276, strokeY: 216,
                      maskRegion: (0, 0, 44, 40), maskBufferHeight: 48,
                      zone: sealedZone, expected: (199, 161), expectedReuse: nil),
            // bare (160,128): stroke (136..184, 104..152)
            ProbeCase(index: 8, strokeX: 136, strokeY: 104,
                      maskRegion: (0, 0, 48, 48), maskBufferHeight: 48,
                      zone: (92, 184, 44, 152), expected: (205, 128), expectedReuse: nil),
            ProbeCase(index: 9, strokeX: 136, strokeY: 104,
                      maskRegion: (0, 0, 48, 48), maskBufferHeight: 48,
                      zone: sealedZone, expected: (205, 128), expectedReuse: nil),
        ]
        for probe in cases {
            let maskData = try inflate("bigcase\(probe.index)-rawmask")
            XCTAssertEqual(maskData.count, 64 * probe.maskBufferHeight)
            let offset = probe.maskRegion.y * 64 + probe.maskRegion.x
            let mask = NativeAutoSourceSearch.Grey8Plane(
                data: [UInt8](maskData[offset...]),
                width: probe.maskRegion.w, height: probe.maskRegion.h, stride: 64)
            let coverData = try inflate("bigcase\(probe.index)-cover")
            XCTAssertEqual(coverData.count, 320 * 256)
            let cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](coverData), width: 320,
                                                          height: 256, stride: 320)
            let rgbData = try inflate("bigcase\(probe.index)-rgb")
            XCTAssertEqual(rgbData.count, 320 * 256 * 6)
            let samples = rgbData.withUnsafeBytes { raw -> [UInt16] in
                var values = [UInt16](repeating: 0, count: rgbData.count / 2)
                for index in 0..<values.count {
                    values[index] = raw.load(fromByteOffset: index * 2, as: UInt16.self)
                }
                return values
            }
            let layer = NativeAutoSourceSearch.RGB16Plane(data: samples, width: 320, height: 256)
            let arrow = NativeAutoSourceSearch.ArrowOffset(dx: -64, dy: -24, zone: probe.zone)
            let result = try XCTUnwrap(NativeAutoSourceSearch.search(
                strokeX: probe.strokeX, strokeY: probe.strokeY,
                strokeWidth: probe.maskRegion.w, strokeHeight: probe.maskRegion.h,
                layer: layer, coverMask: cover, strokeMaskPatch: mask,
                arrows: [arrow]), "case \(probe.index)")
            if let expected = probe.expected {
                XCTAssertLessThan(result.score, NativeAutoSourceSearch.floatMax,
                                  "case \(probe.index) must be a real pick")
                XCTAssertEqual(result.sourceX, expected.x, "case \(probe.index) source x")
                XCTAssertEqual(result.sourceY, expected.y, "case \(probe.index) source y")
            }
            XCTAssertEqual(result.reusedArrow, probe.expectedReuse,
                           "case \(probe.index) reuse")
        }
    }

    func testArrowZoneKeepTestDropsNonOverlappingArrows() throws {
        // The keep test decoded from 0x1282158..0x12821bc and verified live:
        // the arrow's zone bbox must overlap the new stroke's bbox, with
        // strict inequalities on the far edges.
        let zone: (minX: Int, maxX: Int, minY: Int, maxY: Int) = (92, 100, 44, 52)
        // Overlapping: kept.
        XCTAssertTrue(NativeAutoSourceSearch.arrowZoneOverlapsStroke(
            zone, strokeX: 96, strokeY: 40, strokeWidth: 16, strokeHeight: 16))
        // Disjoint in x: dropped.
        XCTAssertFalse(NativeAutoSourceSearch.arrowZoneOverlapsStroke(
            zone, strokeX: 176, strokeY: 40, strokeWidth: 16, strokeHeight: 16))
        // Touching the zone's right edge exactly (maxX == strokeX): dropped.
        XCTAssertFalse(NativeAutoSourceSearch.arrowZoneOverlapsStroke(
            zone, strokeX: 100, strokeY: 40, strokeWidth: 16, strokeHeight: 16))
        // Contained: kept.
        XCTAssertTrue(NativeAutoSourceSearch.arrowZoneOverlapsStroke(
            zone, strokeX: 94, strokeY: 46, strokeWidth: 4, strokeHeight: 4))
        // Nil zone: kept (no zone information).
        XCTAssertTrue(NativeAutoSourceSearch.arrowZoneOverlapsStroke(
            nil, strokeX: 500, strokeY: 500, strokeWidth: 4, strokeHeight: 4))
    }

    // MARK: - The three-level pyramid (the huge-brush probe, nLevels = 3)

    /// The `heal-auto-source-huge-dng` probe's dumped buffers (brush size 70
    /// -> a 128x128 stroke at (136, 36), nLevels = 3): the level-0 buffers
    /// plus the level-2 (scale 4) ComparePatch inputs.
    private func loadHugeRun() throws -> (mask: NativeAutoSourceSearch.Grey8Plane,
                                          cover: NativeAutoSourceSearch.Grey8Plane,
                                          layer: NativeAutoSourceSearch.RGB16Plane,
                                          level2Mask: NativeAutoSourceSearch.Grey8Plane,
                                          level2Cover: NativeAutoSourceSearch.Grey8Plane,
                                          level2Layer: NativeAutoSourceSearch.RGB16Plane) {
        let maskData = try inflate("huge-rawmask")
        XCTAssertEqual(maskData.count, 128 * 128) // the raw SStroke.mask
        let mask = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](maskData), width: 128,
                                                     height: 128, stride: 128)
        let coverData = try inflate("huge-cover")
        XCTAssertEqual(coverData.count, 320 * 256)
        let cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](coverData), width: 320,
                                                       height: 256, stride: 320)
        let layer = try loadRGB16("huge-rgb", width: 320, height: 256)
        let level2MaskData = try inflate("huge-coarseA")
        XCTAssertEqual(level2MaskData.count, 32 * 32)
        let level2Mask = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](level2MaskData),
                                                           width: 32, height: 32, stride: 32)
        let level2CoverData = try inflate("huge-coarseB")
        XCTAssertEqual(level2CoverData.count, 64 * 96) // 80x64 Grey8, stride 96
        let level2Cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](level2CoverData),
                                                            width: 80, height: 64, stride: 96)
        let level2Layer = try loadRGB16("huge-coarseC", width: 80, height: 64)
        return (mask, cover, layer, level2Mask, level2Cover, level2Layer)
    }

    private func loadRGB16(_ name: String, width: Int, height: Int) throws
        -> NativeAutoSourceSearch.RGB16Plane {
        let rgbData = try inflate(name)
        XCTAssertEqual(rgbData.count, width * height * 6)
        let samples = rgbData.withUnsafeBytes { raw -> [UInt16] in
            var values = [UInt16](repeating: 0, count: rgbData.count / 2)
            for index in 0..<values.count {
                values[index] = raw.load(fromByteOffset: index * 2, as: UInt16.self)
            }
            return values
        }
        return NativeAutoSourceSearch.RGB16Plane(data: samples, width: width, height: height)
    }

    func testHugePyramidLevel2LayerCascadesTheHalving() throws {
        // The RGB16 layer pyramid halves ITERATIVELY: level 2 is the
        // half-size copy of level 1 (which is a half-size copy of level 0),
        // NOT a direct scale-4 resample of level 0. Byte-exact against the
        // level-2 layer the native handed to ComparePatch.
        let huge = try loadHugeRun()
        let cascaded = NativeAutoSourceSearch.resizeSuperHalf(
            NativeAutoSourceSearch.resizeSuperHalf(huge.layer))
        XCTAssertEqual(cascaded.width, 80)
        XCTAssertEqual(cascaded.height, 64)
        XCTAssertEqual(cascaded.data, huge.level2Layer.data, "level-2 layer must be byte-exact")
    }

    func testHugePyramidLevel2CoverResamplesFromFullResolution() throws {
        // The cover is resampled from the FULL-RESOLUTION buffer at the
        // level's scale (a 4x4 box with round-half-up here), not cascaded:
        // the cascade mismatches 145 of 5120 samples on this fixture.
        let huge = try loadHugeRun()
        let resampled = NativeAutoSourceSearch.resizeSuper(huge.cover, scale: 4)
        XCTAssertEqual(resampled.width, 80)
        XCTAssertEqual(resampled.height, 64)
        var mismatched = 0
        for y in 0..<64 {
            for x in 0..<80 {
                if resampled.pixel(x: x, y: y) != huge.level2Cover.pixel(x: x, y: y) {
                    mismatched += 1
                }
            }
        }
        XCTAssertEqual(mismatched, 0, "level-2 cover must be byte-exact")
    }

    func testHugePyramidLevel2PatchComposesFromFullResolution() throws {
        // The coarse mask patch: resample the RAW stroke mask at the level's
        // scale, then the 5x5 truncating box blur. Byte-exact against the
        // level-2 patch the native handed to ComparePatch.
        let huge = try loadHugeRun()
        let composed = NativeAutoSourceSearch.boxBlurInset5x5(
            NativeAutoSourceSearch.resizeSuper(huge.mask, scale: 4))
        XCTAssertEqual(composed.width, 32)
        XCTAssertEqual(composed.height, 32)
        var mismatched = 0
        for y in 0..<32 {
            for x in 0..<32 {
                if composed.pixel(x: x, y: y) != huge.level2Mask.pixel(x: x, y: y) {
                    mismatched += 1
                }
            }
        }
        XCTAssertEqual(mismatched, 0, "level-2 mask patch must be byte-exact")
    }

    func testSearchRunsTheThreeLevelPyramidAndMatchesTheHugeGolden() throws {
        // The huge-brush probe (stroke box (136, 36, 128, 128), nLevels =
        // 3): the spiral runs at the 1/4-scale level, a 4x4 refinement runs
        // per level down to full resolution, and the arrow reuse happens at
        // full resolution. The golden: the new arrow's source is (132, 100).
        let huge = try loadHugeRun()
        let arrow = NativeAutoSourceSearch.ArrowOffset(
            dx: -64, dy: -24,
            zone: (92, 264, 36, 164))  // the clone zone grown with the stroke box
        let result = try XCTUnwrap(NativeAutoSourceSearch.search(
            strokeX: 136, strokeY: 36, strokeWidth: 128, strokeHeight: 128,
            layer: huge.layer, coverMask: huge.cover, strokeMaskPatch: huge.mask,
            arrows: [arrow]))
        XCTAssertEqual(result.sourceX, 132)
        XCTAssertEqual(result.sourceY, 100)
        XCTAssertEqual(result.destinationX, 200)
        XCTAssertEqual(result.destinationY, 100)
        XCTAssertNil(result.reusedArrow)
    }

    // MARK: - The four-level pyramid (the giant-brush probe, nLevels = 4)

    /// The `heal-auto-source-giant-dng` probe (brush 150 -> a 252x236
    /// stroke box at (68, 0), levelCount 4, coarsest scale 8): the stroke
    /// covers nearly the whole 320x256 image, so every spiral and
    /// refinement candidate is out of bounds at every level. The native
    /// still appends an arrow: the search returns the LEVEL-0 SEED
    /// (w/4, h/4) as the pick with a FLT_MAX score, and the arrow
    /// destination is the clipped stroke box center (194, 118) - not the
    /// stroke point (200, 100). The golden: source (189, 177),
    /// destination (194, 118) for the (200,100) bare case.
    ///
    /// The pick is pure geometry - no candidate is ever scored, so the
    /// layer, cover and patch CONTENTS cannot influence it (verified
    /// against the dumped buffers); synthetic zero buffers with the right
    /// dimensions reproduce it.
    func testGiantStrokeLandsOnTheLevelZeroSeed() throws {
        let layer = NativeAutoSourceSearch.RGB16Plane(
            data: [UInt16](repeating: 0, count: 320 * 256 * 3), width: 320, height: 256)
        let cover = NativeAutoSourceSearch.Grey8Plane(width: 320, height: 256)
        let patch = NativeAutoSourceSearch.Grey8Plane(
            data: [UInt8](repeating: 0, count: 252 * 236), width: 252, height: 236, stride: 252)
        let arrow = NativeAutoSourceSearch.ArrowOffset(dx: -64, dy: -24,
                                                        zone: (28, 320, 0, 236))
        let result = try XCTUnwrap(NativeAutoSourceSearch.search(
            strokeX: 68, strokeY: 0, strokeWidth: 252, strokeHeight: 236,
            layer: layer, coverMask: cover, strokeMaskPatch: patch, arrows: [arrow]))
        XCTAssertEqual(result.sourceX, 189, accuracy: 0.001)
        XCTAssertEqual(result.sourceY, 177, accuracy: 0.001)
        XCTAssertEqual(result.destinationX, 194, accuracy: 0.001)
        XCTAssertEqual(result.destinationY, 118, accuracy: 0.001)
        XCTAssertEqual(result.score, NativeAutoSourceSearch.floatMax, accuracy: 0)
        XCTAssertNil(result.reusedArrow)
    }

    /// The `heal-auto-source-giant-dng` probe's (100,180) bare case: the
    /// stroke box (0, 48, 236, 208), levelCount 4. The level-0 buffers (the
    /// raw SStroke mask window, the GetRectScaledLocked cover, the
    /// inpainted RGB16 layer) plus the level-2 and level-3 (scale 8)
    /// ComparePatch inputs.
    private func loadGiantRun() throws -> (mask: NativeAutoSourceSearch.Grey8Plane,
                                           cover: NativeAutoSourceSearch.Grey8Plane,
                                           layer: NativeAutoSourceSearch.RGB16Plane,
                                           level2Mask: NativeAutoSourceSearch.Grey8Plane,
                                           level2Cover: NativeAutoSourceSearch.Grey8Plane,
                                           level3Mask: NativeAutoSourceSearch.Grey8Plane,
                                           level3Cover: NativeAutoSourceSearch.Grey8Plane) {
        let maskData = try inflate("giantcase2-rawmask")
        XCTAssertEqual(maskData.count, 236 * 208)
        let mask = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](maskData),
                                                      width: 236, height: 208, stride: 236)
        let coverData = try inflate("giantcase2-cover")
        XCTAssertEqual(coverData.count, 320 * 256)
        let cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](coverData),
                                                      width: 320, height: 256, stride: 320)
        let layer = try loadRGB16("giantcase2-rgb", width: 320, height: 256)
        let l2MaskData = try inflate("giantcase2-l2A")
        XCTAssertEqual(l2MaskData.count, 64 * 52)
        let l2Mask = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](l2MaskData),
                                                       width: 59, height: 52, stride: 64)
        let l2CoverData = try inflate("giantcase2-l2B")
        XCTAssertEqual(l2CoverData.count, 96 * 64)
        let l2Cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](l2CoverData),
                                                        width: 80, height: 64, stride: 96)
        let l3MaskData = try inflate("giantcase2-coarseA")
        XCTAssertEqual(l3MaskData.count, 32 * 26)
        let l3Mask = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](l3MaskData),
                                                        width: 30, height: 26, stride: 32)
        let l3CoverData = try inflate("giantcase2-coarseB")
        XCTAssertEqual(l3CoverData.count, 64 * 32)
        let l3Cover = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](l3CoverData),
                                                        width: 40, height: 32, stride: 64)
        return (mask, cover, layer, l2Mask, l2Cover, l3Mask, l3Cover)
    }

    func testGiantPyramidLevel2ResamplesFromFullResolution() throws {
        // The level-2 laws on the giant's buffers (integer scale 4): the
        // cover and the blurred patch resample directly from level 0.
        let giant = try loadGiantRun()
        let s = NativeAutoSourceSearch.self
        let cover = s.resizeSuper(giant.cover, scale: 4)
        XCTAssertEqual(cover.width, 80)
        XCTAssertEqual(cover.height, 64)
        var coverMismatched = 0
        for y in 0..<64 {
            for x in 0..<80 where cover.pixel(x: x, y: y) != giant.level2Cover.pixel(x: x, y: y) {
                coverMismatched += 1
            }
        }
        XCTAssertEqual(coverMismatched, 0, "level-2 cover must be byte-exact")
        let patch = s.boxBlurInset5x5(s.resizeSuper(giant.mask, scale: 4))
        XCTAssertEqual(patch.width, 59)
        XCTAssertEqual(patch.height, 52)
        var patchMismatched = 0
        for y in 0..<52 {
            for x in 0..<59 where patch.pixel(x: x, y: y) != giant.level2Mask.pixel(x: x, y: y) {
                patchMismatched += 1
            }
        }
        XCTAssertEqual(patchMismatched, 0, "level-2 mask patch must be byte-exact")
    }

    func testGiantPyramidLevel3UsesTheFractionalAreaResample() throws {
        // The level-3 (scale 8) laws on the giant's buffers: the cover
        // resamples at the INTEGER scale 8 (a plain box), but the mask
        // patch resamples 236x208 -> 30x26 - xRed = 7.8667, the first
        // non-integer scale in any probe - so the generic Super kernel's
        // fractional area weights are active. Both byte-exact against the
        // level-3 ComparePatch inputs.
        let giant = try loadGiantRun()
        let s = NativeAutoSourceSearch.self
        let cover = s.resizeSuper(giant.cover, scale: 8)
        XCTAssertEqual(cover.width, 40)
        XCTAssertEqual(cover.height, 32)
        var coverMismatched = 0
        for y in 0..<32 {
            for x in 0..<40 where cover.pixel(x: x, y: y) != giant.level3Cover.pixel(x: x, y: y) {
                coverMismatched += 1
            }
        }
        XCTAssertEqual(coverMismatched, 0, "level-3 cover must be byte-exact")
        let patch = s.boxBlurInset5x5(s.resizeSuper(giant.mask, scale: 8))
        XCTAssertEqual(patch.width, 30)
        XCTAssertEqual(patch.height, 26)
        var patchMismatched = 0
        for y in 0..<26 {
            for x in 0..<30 where patch.pixel(x: x, y: y) != giant.level3Mask.pixel(x: x, y: y) {
                patchMismatched += 1
            }
        }
        XCTAssertEqual(patchMismatched, 0, "level-3 mask patch must be byte-exact")
    }

    func testSearchRunsTheFourLevelPyramidAndMatchesTheGiantGolden() throws {
        // The giant (100,180) bare case: the spiral runs at the 1/8-scale
        // level (the first levelCount-4 fixture), the refinements walk down
        // to full resolution, and the golden pick is (177, 156) with the
        // arrow destination at the clipped box center (118, 152). Every
        // refinement candidate at levels 1 and 0 is out of bounds, so the
        // position rides the level-2/3 chain with a FLT_MAX score - the
        // native still appends the arrow.
        let giant = try loadGiantRun()
        let arrow = NativeAutoSourceSearch.ArrowOffset(dx: -64, dy: -24,
                                                        zone: (0, 236, 44, 256))
        let result = try XCTUnwrap(NativeAutoSourceSearch.search(
            strokeX: 0, strokeY: 48, strokeWidth: 236, strokeHeight: 208,
            layer: giant.layer, coverMask: giant.cover, strokeMaskPatch: giant.mask,
            arrows: [arrow]))
        XCTAssertEqual(result.sourceX, 177, accuracy: 0.001)
        XCTAssertEqual(result.sourceY, 156, accuracy: 0.001)
        XCTAssertEqual(result.destinationX, 118, accuracy: 0.001)
        XCTAssertEqual(result.destinationY, 152, accuracy: 0.001)
    }

    func testSearchReturnsNilForEmptyOrOutOfBoundsStrokes() throws {
        let planes = try loadNativeRun()
        XCTAssertNil(NativeAutoSourceSearch.search(
            strokeX: 310, strokeY: 250, strokeWidth: 16, strokeHeight: 16,
            layer: planes.layer, coverMask: planes.cover,
            strokeMaskPatch: planes.mask, arrows: []))
        XCTAssertNil(NativeAutoSourceSearch.search(
            strokeX: 100, strokeY: 100, strokeWidth: 0, strokeHeight: 16,
            layer: planes.layer, coverMask: planes.cover,
            strokeMaskPatch: planes.mask, arrows: []))
    }
}
