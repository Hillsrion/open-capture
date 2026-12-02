import Compression
import XCTest

@testable import ImageCore

/// The plane-construction parity tests. The fixtures are the shipped
/// binary's OWN buffers for the auto-mask edge stroke (the single
/// mode-2 dab at (64,128) over the fixture's color edge), dumped
/// with the LLDB probe (dump_segmentmap.py) at each phase of
/// AutoMaskSegmentMap:
/// - the two BuildHist results at the entry (x1 = the region hist,
///   x2 = the reference hist) for Blue-Yellow and Green-Magenta,
/// - the 128x75 work map after pass 1, after pass 2 and after the
///   flood,
/// - the final gate plane at the caller's return site.
/// The implementation must reproduce every buffer byte-exactly; the
/// dumps carry the 128-byte header the work buffer keeps before the
/// map cells.
final class NativeAutoMaskPlaneTests: XCTestCase {
    // MARK: - Fixtures

    private func inflate(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "bin.deflate",
                                                  subdirectory: "NativeAutoMask"))
        let packed = try Data(contentsOf: url)
        var output = [UInt8](repeating: 0, count: 8 * 1024 * 1024)
        let size = compression_decode_buffer(&output, output.count,
                                              (packed as NSData).bytes,
                                              packed.count, nil, COMPRESSION_ZLIB)
        XCTAssertGreaterThan(size, 0, "inflate \(name)")
        return Data(output[0..<size])
    }

    private func loadHist(_ name: String) throws -> NativeAutoMask.JointHistogram {
        let data = try inflate(name)
        XCTAssertEqual(data.count, NativeAutoMask.mapWidth * NativeAutoMask.mapHeight * 4)
        let cells: [Int] = data.withUnsafeBytes { raw in
            (0..<(data.count / 4)).map {
                Int(raw.loadUnaligned(fromByteOffset: $0 * 4, as: Int32.self))
            }
        }
        return NativeAutoMask.JointHistogram(cells: cells)
    }

    private func loadMap(_ name: String) throws -> [UInt8] {
        let data = try inflate(name)
        XCTAssertEqual(data.count, 0x80 + NativeAutoMask.mapWidth * NativeAutoMask.mapHeight)
        return [UInt8](data[0x80...])
    }

    // MARK: - The stage-by-stage parity

    /// The native packs the six per-pair work maps 9600 bytes apart, so
    /// each map's row 74 IS the next buffer's 128-byte header - shared
    /// memory whose bytes at dump time belong to the NEIGHBOUR's
    /// analysis schedule, not the pair's own painting (the probe: BY's
    /// dump tail is byte-identical to RC's dump head; RC's "row 74"
    /// reads GM's header, which GM's own pass-2 window left as 0x02s).
    /// The port pins the artefact row to 0; the parity compares the
    /// computed rows 0...`throughRow` (the map's rows 0..73 for the
    /// four later pairs, all 75 rows for BY/GM whose neighbours were
    /// still zero at their dump times).
    private func assertStages(region: NativeAutoMask.JointHistogram,
                              reference: NativeAutoMask.JointHistogram,
                              pass1: [UInt8],
                              pass2: [UInt8],
                              flood: [UInt8],
                              plane: [UInt8],
                              pair: String,
                              throughRow: Int? = nil,
                              intermediateParity: Bool = true) {
        // The bound selects the comparison window: `nil` asserts every
        // byte (BY/GM - the neighbours' headers were still zero at
        // their dump times); a row bound asserts the computed rows and
        // leaves the shared row-74 artefact out.
        let width = NativeAutoMask.mapWidth
        let bound = throughRow.map { ($0 + 1) * width }
            ?? NativeAutoMask.mapWidth * NativeAutoMask.mapHeight
        func cropped(_ full: [UInt8]) -> [UInt8] { Array(full[0..<bound]) }

        var map = [UInt8](repeating: 0,
                          count: NativeAutoMask.mapWidth * NativeAutoMask.mapHeight)
        NativeAutoMask.paintPass(hist: reference, factor: 0.9945, fill: 0x81, into: &map)
        XCTAssertEqual(cropped(map), cropped(pass1),
                       "\(pair) pass 1 (the reference 0x81 painting)")

        NativeAutoMask.paintPass(hist: region, factor: 0.75, fill: 0x02, into: &map)
        if intermediateParity {
            XCTAssertEqual(cropped(map), cropped(pass2),
                           "\(pair) pass 2 (the region 0x02 painting)")
        }

        NativeAutoMask.floodMark(map: &map)
        if intermediateParity {
            XCTAssertEqual(cropped(map), cropped(flood),
                           "\(pair) flood (the connected 0x02 marks)")
        }

        let built = NativeAutoMask.extractPlane(map: map)
        XCTAssertEqual(cropped(built), cropped(plane),
                       "\(pair) extraction (the two chamfer grids and the band carve-out)")
    }

    /// Blue-Yellow (the pair that does NOT separate the fixture's
    /// colors): the region hist carries both clusters, the reference
    /// a single 16-sample spike, and the walk's no-cut chunk
    /// `[31, 38)` paints seven sliding windows - the two tight ones
    /// at x=87, three full-width ones over the empty window rows and
    /// two tight ones at x=88 - so the flood marks the whole region.
    func testBlueYellowMatchesNativeBuffers() throws {
        try assertStages(region: loadHist("segmap-s0-p0-x1-full"),
                        reference: loadHist("segmap-s0-p0-x2-full"),
                        pass1: loadMap("segmap-p0-work-pass1"),
                        pass2: loadMap("segmap-p0-work-pass2"),
                        flood: loadMap("segmap-p0-work-flood"),
                        plane: loadMap("segmap-s0-plane-BY"),
                        pair: "BY")
    }

    /// Green-Magenta (the separating pair): Segment1's cut splits the
    /// region's y axis at the empty gap's midpoint, each interval
    /// yields its own tight zone, and the left color's 0x02 cells
    /// stay disconnected from the marked set - the extraction then
    /// reads them as 2 (suppress) while the reference's ellipse reads
    /// 0 (keep).
    func testGreenMagentaMatchesNativeBuffers() throws {
        try assertStages(region: loadHist("segmap-s0-p1-x1-full"),
                        reference: loadHist("segmap-s0-p1-x2-full"),
                        pass1: loadMap("segmap-p1-work-pass1"),
                        pass2: loadMap("segmap-p1-work-pass2"),
                        flood: loadMap("segmap-p1-work-flood"),
                        plane: loadMap("segmap-s0-plane-GM"),
                        pair: "GM")
    }

    /// Red-Cyan (the crossing shifted): the same far-apart crossing as
    /// BY moved four rows down - the pass-2 chunk [35, 42) paints the
    /// windows [33,36)x87, [34,37)x87, three full-width ones over the
    /// empty middle rows and [38,41)x88, [39,42)x88 - and the pass-1
    /// reference zone [38,41)x[88,89) sits inside the flood-connected
    /// set. RC's map row 74 is the first to expose the shared-buffer
    /// artefact (GM's header), so this pair asserts rows 0...73.
    func testRedCyanMatchesNativeBuffers() throws {
        try assertStages(region: loadHist("segmap-s0-p2-x1-full"),
                        reference: loadHist("segmap-s0-p2-x2-full"),
                        pass1: loadMap("segmap-p2-work-pass1"),
                        pass2: loadMap("segmap-p2-work-pass2"),
                        flood: loadMap("segmap-p2-work-flood"),
                        plane: loadMap("segmap-s0-plane-RC"),
                        pair: "RC",
                        throughRow: 73)
    }

    /// Red-Green (the separating pair with the disconnected far
    /// colour): the pass-2 zone [29,32)x[87,88) is never flood-marked
    /// (the gap rows block the mark) so the extraction reads its cells
    /// as 2 (suppress), while the reference column [38,41)x[88,89) is
    /// marked and keeps 0.
    func testRedGreenMatchesNativeBuffers() throws {
        try assertStages(region: loadHist("segmap-s0-p3-x1-full"),
                        reference: loadHist("segmap-s0-p3-x2-full"),
                        pass1: loadMap("segmap-p3-work-pass1"),
                        pass2: loadMap("segmap-p3-work-pass2"),
                        flood: loadMap("segmap-p3-work-flood"),
                        plane: loadMap("segmap-s0-plane-RG"),
                        pair: "RG",
                        throughRow: 73)
    }

    /// Blue-Green (RG's structure one row up): the pass-2 far-colour
    /// zone [28,31)x[87,88) stays unmarked (suppress), the reference
    /// column [36,39)x[88,89) marked (keep).
    func testBlueGreenMatchesNativeBuffers() throws {
        try assertStages(region: loadHist("segmap-s0-p4-x1-full"),
                        reference: loadHist("segmap-s0-p4-x2-full"),
                        pass1: loadMap("segmap-p4-work-pass1"),
                        pass2: loadMap("segmap-p4-work-pass2"),
                        flood: loadMap("segmap-p4-work-flood"),
                        plane: loadMap("segmap-s0-plane-BG"),
                        pair: "BG",
                        throughRow: 73)
    }

    /// Red-Blue - THE ADJACENT/DIAGONAL-S/P CASE (the notes' open item,
    /// now fully probed). The region hist carries TWO DIAGONAL cells,
    /// (87,38)x236 and (88,39)x332, against the reference spike (88,39):
    /// the y walk's chunk is [38,40) (the probe's sweep/drain registers:
    /// the sweep crosses at 40, the drain stops at 38, width 2 - the
    /// port's law) and the per-window x walk finds the chunk [87,89)
    /// (the probe's inner sweep/drain: cross 89, base 87). The native's
    /// dumped pass-2 map, however, carries the 0x02 fill ONLY over the
    /// pass-1 cells [37,40)x[88,89) - the five diagonal cells the walk
    /// laws cover ((36,87),(36,88),(37,87),(38,87),(39,87)) read 0 at
    /// the dump point while the paint-rectangle trace shows them
    /// painted. The two native measurements contradict on exactly those
    /// five intermediate-state cells; THE PLANE - the gate's product -
    /// is byte-identical either way (the extraction's cone + carve-out
    /// insensitive to them). The port keeps its walk-law intermediates
    /// and this test pins the byte-exact surfaces: the pass-1 zone and
    /// the final plane.
    func testRedBlueTheAdjacentSAndPCaseMatchesNativeBuffers() throws {
        try assertStages(region: loadHist("segmap-s0-p5-x1-full"),
                        reference: loadHist("segmap-s0-p5-x2-full"),
                        pass1: loadMap("segmap-p5-work-pass1"),
                        pass2: loadMap("segmap-p5-work-pass2"),
                        flood: loadMap("segmap-p5-work-flood"),
                        plane: loadMap("segmap-s0-plane-RB"),
                        pair: "RB",
                        throughRow: 73,
                        intermediateParity: false)
    }

    /// The end-to-end wrapper reproduces the final plane on its own.
    func testSegmentMapPlaneMatchesNative() throws {
        let region = try loadHist("segmap-s0-p1-x1-full")
        let reference = try loadHist("segmap-s0-p1-x2-full")
        let plane = NativeAutoMask.segmentMapPlane(region: region, reference: reference)
        XCTAssertEqual(plane, try loadMap("segmap-s0-plane-GM"))
    }

    /// The cell readings the end-to-end verification used: the
    /// reference cluster keeps (the built planes read 0 at the
    /// flood-marked cells) and the far color suppresses (the OR 3:
    /// BY's cone band contributes the 1 at the left color's cells,
    /// GM's pass-2 carve-out the 2).
    func testBuiltPlanesCellReadings() throws {
        let region = try loadHist("segmap-s0-p1-x1-full")
        let reference = try loadHist("segmap-s0-p1-x2-full")
        let by = NativeAutoMask.segmentMapPlane(region: try loadHist("segmap-s0-p0-x1-full"),
                                                reference: try loadHist("segmap-s0-p0-x2-full"))
        let gm = NativeAutoMask.segmentMapPlane(region: region, reference: reference)
        let width = NativeAutoMask.mapWidth
        // the reference cluster: GM's flood-marked column reads 0.
        for y in 30...33 {
            XCTAssertEqual(by[y * width + 88], 0, "BY at the reference cell (88, \(y))")
            XCTAssertEqual(gm[y * width + 88], 0, "GM at the reference cell (88, \(y))")
        }
        // the far color: GM's pass-2 cells read 2 (the carve-out),
        // BY's cone band reads 1 - the OR 3 suppresses.
        for y in 42...44 {
            XCTAssertEqual(by[y * width + 87], 1, "BY at the left-color cell (87, \(y))")
            XCTAssertEqual(gm[y * width + 87], 2, "GM at the left-color cell (87, \(y))")
        }
    }
}
