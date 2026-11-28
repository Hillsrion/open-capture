import Compression
import XCTest

@testable import ImageCore

/// Tests for the ported automatic Heal source search
/// (`P19::MaskCover::SimpleSourceSearch`).
///
/// The end-to-end fixtures are the exact buffers the shipped binary passed to
/// its `ComparePatch` for the `heal-auto-source-dng` probe (stroke (200,100),
/// bare), dumped with LLDB: the 16x16 blurred stroke-mask patch, the Cover's
/// Grey8 coverage mask and the RGB16 analysis image. The expected winner is
/// the golden's `(215, 101)`.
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

    func testSearchAppliesBoxBlurToRawStrokeMask() throws {
        // The public entry takes the RAW stroke mask; on the native fixture
        // the exact blurred patch is known, so verify the blur inset logic:
        // the border ring stays raw, the interior is averaged.
        let raw = NativeAutoSourceSearch.Grey8Plane(data: [UInt8](repeating: 255, count: 16 * 32),
                                                    width: 16, height: 16, stride: 32)
        let blurred = NativeAutoSourceSearch.boxBlurInset5x5(raw)
        XCTAssertEqual(blurred.pixel(x: 0, y: 0), 255, "border ring stays raw")
        XCTAssertEqual(blurred.pixel(x: 15, y: 15), 255, "border ring stays raw")
        XCTAssertEqual(blurred.pixel(x: 8, y: 8), 255, "uniform mask blurs to itself")
        var mixed = raw
        mixed.data[8 * 32 + 8] = 0
        let soft = NativeAutoSourceSearch.boxBlurInset5x5(mixed)
        XCTAssertEqual(soft.pixel(x: 8, y: 8), 245) // (24*255 + 0 + 12) / 25
        XCTAssertEqual(soft.pixel(x: 5, y: 8), 255, "outside the kernel stays raw")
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
