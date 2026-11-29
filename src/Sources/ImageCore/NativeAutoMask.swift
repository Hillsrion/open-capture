import Foundation

/// The Auto-Mask brush (modes 2 and 3), decoded from ImageCore. The
/// mode selection lives in the main binary:
/// `-[VariantBrushLayer brushModeForCursorTool:]` (0x101284038) maps
/// tool 29 (Draw Mask) to (autoMask ? 2 : 0) and tool 31 (Erase Mask)
/// to (autoMask ? 3 : 1) - the odd mode keeps the erase polarity and
/// the flag swaps the paint family.
///
/// Modes 2..7 are the "full resolution mask" family:
/// `CImgCore::MaskBeginPath` (0x1135730) requires the image (the
/// drawBuf's guide/AutoImage at +0x140) and a settings copy, and
/// range-checks the field at +0xec0c (accepting 0..9 and >= 0x320;
/// the defaults carry 1300; 7 disables the analysis and 8/9 add a
/// boundary softening the default never runs). The analysis runs at
/// the stroke's END, inlined in `CDrawBuf::EndPathLocked`
/// (0x1250f40..0x1251170):
///
/// 1. `AutoStroke(path, 1)` and `AutoStroke(path, 0)` (0x125e628)
///    copy the path and rewrite each sample's brush
///    (`reStampSize`), `AutoMaskBuildHist` (0x125b990) rasterizes the
///    modified stroke and histograms the RGB16 under the re-stamped
///    dab chain - the samples land in small blocks at the dab
///    centers, so the reference is the union of the colors under the
///    whole chain (a crossing stroke's reference carries both edge
///    colors and its gate keeps both sides).
/// 2. The colors project onto six 128x75 opponent-pair histograms
///    (`Projections`), and `AutoMaskSegmentMap` (0x125d9d0) builds
///    each pair's gate plane: pass 1 segments the REFERENCE hist
///    (factor 0.9945) and OR-paints the fill 0x81 over the zone
///    rectangles (pre-marked, bit 7); pass 2 segments the REGION
///    hist (factor 0.75) and OR-paints 0x02; a bidirectional flood
///    then marks the 0x02 cells connected to a marked cell (up to
///    ten iterations), and the extraction dilates the marked set
///    with fixed kernels - a plus (±2 x, ±1 y) for the value-0
///    region and a fixed point-symmetric cone (y-radius 9, x-radius
///    18) for the value-1 band - leaving 2 elsewhere. The nested
///    segmentation runs `AutoMaskSegment1` (0x125c81c) twice per
///    pass (the y-axis sums, then per zone the 128-bin accumulated
///    row), with the noise floor min(total/50, 500) and per interval
///    the threshold trunc(mass * factor). The walk's exact zone-edge
///    iteration semantics are still being pinned, so the plane
///    construction is not implemented here.
/// 3. `AutoMaskApply` (the 0x12650c4 loop) recomputes the per-pixel
///    projections, reads the six gate planes, OR-s the values and
///    indexes the literal table at 0x1aeb210 = [255, 128, 0, 0]
///    (`gateTable` and `GatePlanes.gate`).
///
/// The behavioral law is frozen in the oracle goldens
/// `auto-mask-dng-golden.ndjson` and `auto-mask-law-dng-golden.ndjson`
/// (NATIVE_AUTO_MASK_NOTES.md): a single dab on a color edge keeps
/// only its point's side with the boundary pixel-exact at the
/// transition, a stroke whose chain samples both sides paints both,
/// the erase subtracts initial * (1 - stamp) on the kept side only,
/// and the similarity threshold sits between the fixture's +5000 and
/// +8500 RAW steps.
package enum NativeAutoMask {
    /// The gate table at 0x1aeb210: the OR of the six plane values,
    /// masked to two bits, indexes the coverage scale.
    static let gateTable: [UInt8] = [255, 128, 0, 0]

    /// The joint map dimensions (the literal at 0x1ae9d58).
    static let mapWidth = 128
    static let mapHeight = 75

    /// One sample's seven quantized projections: the log-luma x cell
    /// and the six pair y cells (Blue-Yellow, Red-Cyan,
    /// Green-Magenta, Red-Green, Blue-Green, Red-Blue). Verified
    /// pixel-exact against the dumped 31x31 box fetch: all 5766
    /// pixel-pair projections land inside the observed hist cells,
    /// and the edge stroke's stored coverage follows.
    ///
    /// The +1024 per-channel offsets survive in the denominators
    /// (+2048 for the opponent pairs, +3072 for the channel pairs) -
    /// Green-Magenta's observed 33/44 cells pin them. The
    /// truncation is toward zero (fcvtzs) and the clamps are the map
    /// dimensions minus one.
    package struct Projections: Sendable, Equatable {
        let luma: Int
        let blueYellow: Int
        let redCyan: Int
        let greenMagenta: Int
        let redGreen: Int
        let blueGreen: Int
        let redBlue: Int

        package init(r: UInt16, g: UInt16, b: UInt16) {
            let rf = Float(r), gf = Float(g), bf = Float(b)
            luma = Self.clamp(Self.trunc(6 * Foundation.log2((rf + 2 * gf + bf + 4096) / 4)),
                              max: NativeAutoMask.mapWidth - 1)
            let yellow = (rf + gf) / 2, cyan = (gf + bf) / 2, magenta = (rf + bf) / 2
            let sum = rf + gf + bf
            blueYellow = Self.clamp(Self.trunc(37.5 + 30 * (bf - yellow) / (bf + yellow + 2048)),
                                    max: NativeAutoMask.mapHeight - 1)
            redCyan = Self.clamp(Self.trunc(37.5 + 30 * (rf - cyan) / (rf + cyan + 2048)),
                                 max: NativeAutoMask.mapHeight - 1)
            greenMagenta = Self.clamp(Self.trunc(37.5 + 30 * (gf - magenta) / (gf + magenta + 2048)),
                                      max: NativeAutoMask.mapHeight - 1)
            redGreen = Self.clamp(Self.trunc(37.5 + 30 * (rf - gf) / (sum + 3072)),
                                  max: NativeAutoMask.mapHeight - 1)
            blueGreen = Self.clamp(Self.trunc(37.5 + 30 * (bf - gf) / (sum + 3072)),
                                   max: NativeAutoMask.mapHeight - 1)
            redBlue = Self.clamp(Self.trunc(37.5 + 30 * (rf - bf) / (sum + 3072)),
                                 max: NativeAutoMask.mapHeight - 1)
        }

        /// The six (pair, x, y) cells in the plane order Blue-Yellow,
        /// Red-Cyan, Green-Magenta, Red-Green, Blue-Green, Red-Blue.
        package var cells: [(pair: Int, x: Int, y: Int)] {
            [(0, luma, blueYellow), (1, luma, redCyan), (2, luma, greenMagenta),
             (3, luma, redGreen), (4, luma, blueGreen), (5, luma, redBlue)]
        }

        /// fcvtzs: truncation toward zero (the clamps make any
        /// negative pre-clamp value collapse to 0 identically).
        private static func trunc(_ value: Float) -> Int {
            Int(value)
        }

        private static func clamp(_ value: Int, max: Int) -> Int {
            Swift.min(Swift.max(value, 0), max)
        }
    }

    /// The AutoStroke re-stamp sizes (0x125e628): both variants force
    /// the hardness, opacity and flow to 100 and rewrite the size.
    ///   variant 1 (the region histogram): max(size * (2.5 - 0.015 * hardness), 5)
    ///   variant 0 (the reference): max(size / 3, 5)
    ///
    /// The probe's brush (size 16, hardness 50) becomes 28 for the
    /// region and 5.33 for the reference.
    package static func reStampSize(size: Float, hardness: Float, variant: Int) -> Float {
        let scaled = variant == 0 ? size / 3 : size * (2.5 - 0.015 * hardness)
        return max(scaled, 5)
    }

    /// The six joint gate planes (one per opponent pair) as
    /// `AutoMaskSegmentMap` produces them: 0 = the reference's inner
    /// region (the marked set dilated by the fixed plus kernel), 1 =
    /// the fixed cone band around it, 2 = outside. The gate combines
    /// them per pixel (`gate`).
    ///
    /// The plane construction - the threshold walk's exact zone-edge
    /// iteration semantics - is not yet fully pinned
    /// (NATIVE_AUTO_MASK_NOTES.md), so planes enter from the outside
    /// (the LLDB dumps provide the native's own for the probe
    /// cases).
    package struct GatePlanes: Sendable {
        let planes: [[UInt8]]

        package init(planes: [[UInt8]]) {
            self.planes = planes
        }

        /// The gate byte for one pixel's projections: the OR of the
        /// six plane values at its cells, masked to two bits, indexes
        /// the literal table at 0x1aeb210 (0x1265b18..0x1265b80).
        package func gate(for projections: Projections) -> UInt8 {
            var combined: UInt8 = 0
            for (pair, x, y) in projections.cells {
                combined |= planes[pair][y * NativeAutoMask.mapWidth + x]
            }
            return NativeAutoMask.gateTable[Int(combined & 3)]
        }
    }
}
