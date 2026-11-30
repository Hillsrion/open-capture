import XCTest

@testable import ImageCore

/// Tests for the decoded auto-mask internals
/// (`NativeAutoMask` - the modes 2/3 "full resolution mask" family).
///
/// Every expected value here was read off the shipped binary during the
/// decode (NATIVE_AUTO_MASK_NOTES.md): the two reference pixels come
/// from the LLDB dump of `AutoMaskGetRGB16`'s 8x8 hist2 fetch for the
/// single-dab edge stroke at (64,128) of the `auto-mask-dng` fixture -
/// pixel (0,0) is the fixture's left color, pixel (4,0) the right one
/// (the path point's side) - and their seven projection cells equal
/// the cells the segmentation's six gate planes were observed to
/// carry for those two colors.
final class NativeAutoMaskTests: XCTestCase {
    // MARK: - The quantization (AutoMaskBuildHist 0x125bdf4)

    /// The left color of the edge fixture: RGB16 (0x48f1, 0x7027,
    /// 0x3d36). The observed left cluster's cells were
    /// (87,31)/(87,35)/(87,44)/(87,32)/(87,31)/(87,38) in the six
    /// pair planes.
    func testProjectionsLeftColor() {
        let p = NativeAutoMask.Projections(r: 0x48f1, g: 0x7027, b: 0x3d36)
        XCTAssertEqual(p.luma, 87)
        XCTAssertEqual(p.blueYellow, 31)
        XCTAssertEqual(p.redCyan, 35)
        XCTAssertEqual(p.greenMagenta, 44)
        XCTAssertEqual(p.redGreen, 32)
        XCTAssertEqual(p.blueGreen, 31)
        XCTAssertEqual(p.redBlue, 38)
    }

    /// The right color (the reference side): RGB16 (0x7f76, 0x556b,
    /// 0x693a). The observed reference cluster's cells were
    /// (88,37)/(88,41)/(88,33)/(88,41)/(88,39)/(88,39).
    func testProjectionsRightColor() {
        let p = NativeAutoMask.Projections(r: 0x7f76, g: 0x556b, b: 0x693a)
        XCTAssertEqual(p.luma, 88)
        XCTAssertEqual(p.blueYellow, 37)
        XCTAssertEqual(p.redCyan, 41)
        XCTAssertEqual(p.greenMagenta, 33)
        XCTAssertEqual(p.redGreen, 41)
        XCTAssertEqual(p.blueGreen, 39)
        XCTAssertEqual(p.redBlue, 39)
    }

    /// The fixture's two flat-region means land one luma cell apart
    /// (87 vs 88) - the split the gate boundary follows. The chroma
    /// cells of a uniform offset stay put, which is why the +5000 RAW
    /// step (a brightness-only shift) is not suppressed while the edge
    /// (a chroma split: GM 44 vs 33) is.
    func testProjectionsRegionMeansSplitLumaCells() {
        let left = NativeAutoMask.Projections(r: 18713, g: 28709, b: 15708)
        let right = NativeAutoMask.Projections(r: 32672, g: 21675, b: 26671)
        XCTAssertEqual(left.luma, 87)
        XCTAssertEqual(right.luma, 88)
    }

    /// Structural anchors: black sits at luma cell 60 (log2(1024)*6),
    /// white at 96, and any neutral gray quantizes to the mid cell 37
    /// (37.5 truncated) in all six pairs - the y ratios are bounded
    /// by 1, so the values stay inside [7.5, 67.5] and never reach
    /// the structural clamps.
    func testProjectionsNeutralAnchors() {
        let black = NativeAutoMask.Projections(r: 0, g: 0, b: 0)
        XCTAssertEqual(black.luma, 60)
        let white = NativeAutoMask.Projections(r: 65535, g: 65535, b: 65535)
        XCTAssertEqual(white.luma, 96)
        for p in [black, white,
                  NativeAutoMask.Projections(r: 12345, g: 12345, b: 12345)] {
            XCTAssertEqual(p.blueYellow, 37)
            XCTAssertEqual(p.redCyan, 37)
            XCTAssertEqual(p.greenMagenta, 37)
            XCTAssertEqual(p.redGreen, 37)
            XCTAssertEqual(p.blueGreen, 37)
            XCTAssertEqual(p.redBlue, 37)
        }
    }

    /// The cell order `cells` returns is the plane order the apply
    /// reads: Blue-Yellow, Red-Cyan, Green-Magenta, Red-Green,
    /// Blue-Green, Red-Blue, each with the shared log-luma x.
    func testProjectionsCellOrder() {
        let p = NativeAutoMask.Projections(r: 0x48f1, g: 0x7027, b: 0x3d36)
        XCTAssertEqual(p.cells.map(\.pair), Array(0...5))
        XCTAssertEqual(p.cells.map(\.x), Array(repeating: 87, count: 6))
        XCTAssertEqual(p.cells.map(\.y), [31, 35, 44, 32, 31, 38])
    }

    // MARK: - The AutoStroke re-stamp sizes (0x125e628)

    /// The probe's brush (size 16, hardness 50): the region histogram
    /// stroke grows to 28, the reference stroke shrinks to 16/3.
    func testReStampSizeProbeBrush() {
        XCTAssertEqual(NativeAutoMask.reStampSize(size: 16, hardness: 50, variant: 1),
                       28, accuracy: 0.0001)
        XCTAssertEqual(NativeAutoMask.reStampSize(size: 16, hardness: 50, variant: 0),
                       16 / 3, accuracy: 0.0001)
    }

    /// Both variants floor at 5, and the region variant's scale runs
    /// from 1x (hardness 100) to 2.5x (hardness 0).
    func testReStampSizeFloorAndScales() {
        XCTAssertEqual(NativeAutoMask.reStampSize(size: 2, hardness: 100, variant: 0), 5)
        XCTAssertEqual(NativeAutoMask.reStampSize(size: 2, hardness: 100, variant: 1), 5)
        XCTAssertEqual(NativeAutoMask.reStampSize(size: 60, hardness: 100, variant: 1), 60)
        XCTAssertEqual(NativeAutoMask.reStampSize(size: 60, hardness: 0, variant: 1), 150)
        XCTAssertEqual(NativeAutoMask.reStampSize(size: 60, hardness: 0, variant: 0), 20)
    }

    // MARK: - The apply gate (0x1265b18, the table at 0x1aeb210)

    func testGateTable() {
        XCTAssertEqual(NativeAutoMask.gateTable, [255, 128, 0, 0])
    }

    private func planes(default defaultValue: UInt8,
                        cells: [(pair: Int, x: Int, y: Int, value: UInt8)]) -> NativeAutoMask.GatePlanes {
        var planes = [[UInt8]](repeating: [UInt8](repeating: defaultValue,
                                                  count: NativeAutoMask.mapWidth * NativeAutoMask.mapHeight),
                               count: 6)
        for cell in cells {
            planes[cell.pair][cell.y * NativeAutoMask.mapWidth + cell.x] = cell.value
        }
        return NativeAutoMask.GatePlanes(planes: planes)
    }

    /// The combine law: the OR of the six plane values, masked to two
    /// bits, indexes [255, 128, 0, 0] - keep, half, suppress,
    /// suppress.
    func testGateCombineLaw() {
        let right = NativeAutoMask.Projections(r: 0x7f76, g: 0x556b, b: 0x693a)
        let rightCells = right.cells

        // All six planes 0 at the pixel's cells -> 255 (keep).
        XCTAssertEqual(planes(default: 0, cells: []).gate(for: right), 255)

        // A single plane 1 (no 2 anywhere) -> 128 (the half-keep band).
        XCTAssertEqual(planes(default: 0, cells: [(rightCells[2].pair, rightCells[2].x,
                                                   rightCells[2].y, 1)]).gate(for: right), 128)

        // Two planes 1 -> the OR stays 1 -> 128.
        XCTAssertEqual(planes(default: 0, cells: [(rightCells[2].pair, rightCells[2].x,
                                                   rightCells[2].y, 1),
                                                  (rightCells[3].pair, rightCells[3].x,
                                                   rightCells[3].y, 1)]).gate(for: right), 128)

        // A single plane 2 -> 0 (suppress); a value elsewhere is ignored.
        XCTAssertEqual(planes(default: 2, cells: []).gate(for: right), 0)
        XCTAssertEqual(planes(default: 0, cells: [(0, 0, 0, 2)]).gate(for: right), 255)

        // Planes 2 and 1 together -> OR 3 -> 0 (2 dominates).
        XCTAssertEqual(planes(default: 0, cells: [(rightCells[2].pair, rightCells[2].x,
                                                   rightCells[2].y, 1),
                                                  (rightCells[3].pair, rightCells[3].x,
                                                   rightCells[3].y, 2)]).gate(for: right), 0)
    }

    /// The single-dab edge stroke's observed gate semantics: the
    /// dumped planes carry 0 at the reference (right) cluster's cells
    /// in all six pairs, and 0 at the left cluster's cells in
    /// Blue-Yellow, Red-Cyan and Red-Blue but 2 in Green-Magenta,
    /// Red-Green and Blue-Green - the pairs whose chroma distance
    /// crosses the segmentation's edge. The gate therefore keeps the
    /// path point's side (255) and suppresses the other side (0).
    /// (A stroke whose reference samples both sides - the cross
    /// stroke - carries 0 at both clusters' cells in all six planes
    /// and keeps both.)
    func testGateEdgeStrokeSemantics() {
        let right = NativeAutoMask.Projections(r: 0x7f76, g: 0x556b, b: 0x693a)
        let left = NativeAutoMask.Projections(r: 0x48f1, g: 0x7027, b: 0x3d36)
        let rightCells = right.cells
        let leftCells = left.cells

        // The observed plane values: the reference cluster reads 0
        // everywhere; the left cluster reads 2 in GM/RG/BG.
        var observed: [(pair: Int, x: Int, y: Int, value: UInt8)] = []
        for cell in rightCells {
            observed.append((cell.pair, cell.x, cell.y, 0))
        }
        for (index, cell) in leftCells.enumerated() {
            observed.append((cell.pair, cell.x, cell.y, [0, 0, 2, 2, 2, 0][index]))
        }
        let gate = planes(default: 2, cells: observed)

        XCTAssertEqual(gate.gate(for: right), 255)
        XCTAssertEqual(gate.gate(for: left), 0)
    }

    /// The planes CONSTRUCTED from the samples reproduce the edge
    /// stroke's gate law end-to-end (the parity tests prove the
    /// construction byte-exact against the native's own buffers; this
    /// pins the behavioral consequence): the reference carries only
    /// the path point's color (the fixture's 16 samples) and the
    /// region the dab's footprint (the fixture's 332 right + 236
    /// left), so the six segmentMapPlane builds keep the reference
    /// cluster (255) and suppress the far color (0) - the measured
    /// single-dab law, built rather than observed.
    func testConstructedPlanesReproduceEdgeStrokeGate() {
        let right = NativeAutoMask.Projections(r: 0x7f76, g: 0x556b, b: 0x693a)
        let left = NativeAutoMask.Projections(r: 0x48f1, g: 0x7027, b: 0x3d36)
        let reference = [NativeAutoMask.Projections](repeating: right, count: 16)
        let region = [NativeAutoMask.Projections](repeating: right, count: 332)
            + [NativeAutoMask.Projections](repeating: left, count: 236)
        let gate = NativeAutoMask.gatePlanes(referenceSamples: reference,
                                             regionSamples: region)
        XCTAssertEqual(gate.gate(for: right), 255)
        XCTAssertEqual(gate.gate(for: left), 0)
    }

    /// The analysis sampling law (`AutoMaskBuildHist`'s
    /// rasterization, probe-pinned): the re-stamped chain keeps the
    /// stroke's own dab positions and the histogram takes the pixel
    /// CENTERS within the dab's coverage->=0.5 radius. The single
    /// reference dab (the re-stamped size 5.33 at the pixel corner
    /// (64,128)) yields EXACTLY the 16 samples the native's reference
    /// hist carries; the region dab (the size 28) yields 560 on the
    /// same grid (the native's 568 - the anti-aliased coverage
    /// integral's edge differs by a percent), and overlapping dabs
    /// deduplicate to the rasterized union.
    func testFootprintSampleCounts() throws {
        let rgba = [UInt8](repeating: 0x80, count: 320 * 256 * 4)
        let plane = try XCTUnwrap(NativeAutoMask.RGB16Plane(rgba8: rgba, width: 320, height: 256))
        let dab = (x: 64.0, y: 128.0)

        // The reference variant (size 16, hardness 50): re-stamped
        // 5.33 -> the coverage radius 5.33/2 - 0.5 = 2.165.
        let reference = NativeAutoMask.footprintSamples(
            plane: plane, dabs: [dab], radius: 5.33 / 2 - 0.5)
        XCTAssertEqual(reference.count, 16)

        // The region variant: re-stamped 28 -> the radius 13.5.
        let region = NativeAutoMask.footprintSamples(
            plane: plane, dabs: [dab], radius: 28.0 / 2 - 0.5)
        XCTAssertEqual(region.count, 560)

        // Two overlapping dabs: the rasterized union, not the sum.
        let union = NativeAutoMask.footprintSamples(
            plane: plane, dabs: [dab, (x: 66.0, y: 128.0)], radius: 28.0 / 2 - 0.5)
        XCTAssertGreaterThan(union.count, region.count)
        XCTAssertLessThan(union.count, region.count * 2)
    }

    // MARK: - The segmentation (AutoMaskSegment1 0x125c81c)

    /// The guards: a populated span under nine bins returns the single
    /// trivial piece (measured: the candidate is dropped without a cut).
    func testSegmentIntervalsShortSpanStaysWhole() {
        let pieces = NativeAutoMask.segmentIntervals(sums: [10, 10, 10])
        XCTAssertEqual(pieces.map(\.start), [0])
        XCTAssertEqual(pieces.map(\.end), [3])
        XCTAssertEqual(pieces.map(\.mass), [30])
    }

    /// A varying-mass bimodal histogram: one cut, the pieces cover
    /// `[0, n)` with the cut bin excluded and the second piece
    /// starting at cut + 1. The cut bin is the exact valley DP's
    /// output (the hysteresis positives sit at the bins whose left
    /// neighbour is empty, so the narrowed region hugs the gap's
    /// right edge) - the widest-gap midpoint reduction cut at the
    /// gap's middle; the probes' measured gate planes pick the DP.
    func testSegmentIntervalsBimodalCut() {
        var sums = [Int](repeating: 0, count: 24)
        let left = [12, 45, 80, 130, 95, 60, 22, 5]
        let right = [7, 30, 75, 120, 140, 88, 40, 9]
        for (i, v) in left.enumerated() { sums[i] = v }
        for (i, v) in right.enumerated() { sums[i + 16] = v }
        let pieces = NativeAutoMask.segmentIntervals(sums: sums)
        XCTAssertEqual(pieces.map(\.start), [0, 16])
        XCTAssertEqual(pieces.map(\.end), [15, 24])
        XCTAssertEqual(pieces.map(\.mass), [449, 509])
    }

    /// The worklist law (measured at 0x125c81c): an accepted cut
    /// finalizes the left piece and re-queues BOTH sides, so a
    /// three-cluster histogram emits a cut per gap - the old port
    /// stopped after the first. The re-qualifying sub-pieces trip
    /// the valley DP's degenerate tail on this synthetic input and
    /// burn the 49-cut budget ("Automask trimmed due to overflow."
    /// at 0x125cdb0) - the net zones (the pieces with width) are
    /// the three sane cluster boundaries and the zero/negative-width
    /// pieces are dropped downstream, exactly like the original's
    /// own overflow path.
    func testSegmentIntervalsThreeClustersCutTwice() {
        var sums = [Int](repeating: 0, count: 34)
        let c1 = [15, 50, 90, 70, 25]
        let c2 = [35, 110, 85, 40]
        let c3 = [20, 65, 130, 95, 45, 10]
        for (i, v) in c1.enumerated() { sums[i] = v }
        for (i, v) in c2.enumerated() { sums[i + 12] = v }
        for (i, v) in c3.enumerated() { sums[i + 24] = v }
        let pieces = NativeAutoMask.segmentIntervals(sums: sums)
        XCTAssertEqual(pieces.count, 50)
        let zones = pieces.filter { $0.end > $0.start }
        XCTAssertEqual(zones.count, 3)
        XCTAssertEqual(zones.first?.start, 0)
        XCTAssertEqual(zones.first?.end, 11)
        XCTAssertEqual(zones.first?.mass, 250)
        XCTAssertEqual(zones.last?.start, 24)
        XCTAssertEqual(zones.last?.end, 34)
        XCTAssertEqual(zones.last?.mass, 365)
    }

    /// The per-window x axis runs the SAME Segment1 (measured at
    /// 0x125d490: AutoMaskSegment1(128, rowSums, &out)) - a
    /// multi-cluster row paints one zone per cluster, where the old
    /// single tightest-chunk walk painted only the tighter cluster.
    /// This is the structure behind the cross-stroke probe's
    /// far-apart-crossing zone splits.
    func testPaintPassSplitsMultiClusterRows() {
        let width = NativeAutoMask.mapWidth
        let height = NativeAutoMask.mapHeight
        var cells = [Int](repeating: 0, count: width * height)
        let leftCluster = [12, 45, 80, 130, 95, 60, 22]
        let rightCluster = [7, 30, 75, 120, 140, 88, 40, 9]
        for y in 34...40 {
            for (i, v) in leftCluster.enumerated() { cells[y * width + 20 + i] += v }
            for (i, v) in rightCluster.enumerated() { cells[y * width + 92 + i] += v }
        }
        var map = [UInt8](repeating: 0, count: width * height)
        NativeAutoMask.paintPass(hist: NativeAutoMask.JointHistogram(cells: cells),
                                 factor: 0.75, fill: 0x02, into: &map)
        // A row inside the painted band: both clusters carry paint
        // and the empty middle does not.
        var leftPainted = false
        var rightPainted = false
        var middlePainted = false
        for x in 0..<width where map[37 * width + x] & 0x02 != 0 {
            if x < 60 {
                leftPainted = true
            } else if x > 60 {
                rightPainted = true
            } else {
                middlePainted = true
            }
        }
        XCTAssertTrue(leftPainted)
        XCTAssertTrue(rightPainted)
        XCTAssertFalse(middlePainted)
    }
}
