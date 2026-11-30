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
///    ten iterations), and the extraction builds TWO 16-bit chamfer
///    distance grids over the map rows - grid `a` seeded from the
///    flood-marked cells, grid `b` from the pass-2-painted cells -
///    assigning 0 where `a < 9` (the radius-8 ball), 1 where `a <
///    37`, 2 where `a > 75`, and carving the 37..75 band back to 2
///    wherever `b <= 8`. The nested segmentation runs
///    `AutoMaskSegment1` (0x125c81c) twice per pass (the y-axis
///    sums, then per zone the 128-bin accumulated row), with the
///    noise floor min(total/50, 500) and per interval the threshold
///    trunc(mass * factor). Every stage is parity-proven
///    byte-exact against the shipped binary's own dumped buffers
///    (NativeAutoMaskPlaneTests).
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

    // MARK: - The plane construction (AutoMaskSegmentMap 0x125d9d0)

    /// One pair's joint 128x75 histogram: `AutoMaskBuildHist` adds
    /// one per re-stamped sample whose projections land in the
    /// cell - the pair `p` counts each sample's `(luma, axisP)`
    /// cell (`Projections.cells[p]`).
    package struct JointHistogram: Sendable {
        let cells: [Int]

        package init(cells: [Int]) {
            precondition(cells.count == NativeAutoMask.mapWidth * NativeAutoMask.mapHeight)
            self.cells = cells
        }

        /// The BuildHist law for one pair.
        package init(samples: [Projections], pair: Int) {
            var cells = [Int](repeating: 0,
                              count: NativeAutoMask.mapWidth * NativeAutoMask.mapHeight)
            for sample in samples {
                let cell = sample.cells[pair]
                cells[cell.y * NativeAutoMask.mapWidth + cell.x] += 1
            }
            self.init(cells: cells)
        }
    }

    /// Segment1 (0x125c81c): a right-first DFS over the pieces. A
    /// candidate must span at least nine bins and carry twice the
    /// noise floor `min(total/50, 500)`; the valley DP below locates
    /// the cut, accepted only when both pieces reach the floor,
    /// finalizing the left piece and re-queueing BOTH sides - the
    /// right remainder first, then the left piece on the backtrack -
    /// so every qualifying piece is bisected recursively until the
    /// leaves fail the guards. The original emits up to 49 cuts per
    /// call ("Automask trimmed due to overflow." at 0x125cdb0). The
    /// pieces cover `[0, n)` with the cut bin excluded from both
    /// neighbours (every start after the first sits at its edge + 1),
    /// each carrying its prefix mass; a candidate that fails a guard
    /// is dropped, merging into the last emitted piece.
    package static func segmentIntervals(sums: [Int]) -> [(start: Int, end: Int, mass: Int)] {
        let n = sums.count
        var prefix = [Int](repeating: 0, count: n + 1)
        for i in 0..<n {
            prefix[i + 1] = prefix[i] + sums[i]
        }
        let total = prefix[n]
        guard total > 0,
              let first = sums.firstIndex(where: { $0 != 0 }),
              let lastNonZero = sums.lastIndex(where: { $0 != 0 }) else {
            return [(0, n, total)]
        }
        let noiseFloor = min(total / 50, 500)
        var cuts: [Int] = []
        var pending: [(start: Int, end: Int)] = [(first, lastNonZero + 1)]
        while cuts.count < 49, let candidate = pending.popLast() {
            let start = candidate.start
            let end = candidate.end
            guard end - start >= 9,
                  prefix[end] - prefix[start] >= 2 * noiseFloor else {
                continue
            }
            // The w13 refinement: the DP re-runs on the narrowed
            // region [w9, w10), then left-anchored, then
            // right-anchored, until the region converges to at most
            // three bins or the states run out - the cut exists only
            // when at least one pass produced a live alt chain
            // (B >= 1), and is the region's midpoint.
            var w9 = start
            var w10 = end
            var state = 0
            var found = false
            var firstPass = true
            while true {
                if !firstPass, w9 + 3 >= w10 { break }
                firstPass = false
                guard state <= 2 else { break }
                let interval: (start: Int, end: Int)
                switch state {
                case 1: interval = (start, w10)
                case 2: interval = (w9, end)
                default: interval = (w9, w10)
                }
                state += 1
                let dp = valleyChain(sums: sums, start: interval.start, end: interval.end)
                if dp.B >= 1 {
                    found = true
                    let t = dp.tail
                    if t > w9 {
                        let b = dp.bp[t - 1 - interval.start]
                        if w10 > b {
                            w9 = max(b, w9)
                            w10 = min(t, w10)
                            state = 0
                        }
                    }
                }
            }
            guard found,
                  prefix[w10] - prefix[start] >= noiseFloor,
                  prefix[end] - prefix[w9] >= noiseFloor else {
                continue
            }
            cuts.append((w9 + w10) >> 1)
            pending.append((start, (w9 + w10) >> 1))
            pending.append(((w9 + w10) >> 1, end))
        }
        guard !cuts.isEmpty else {
            return [(0, n, total)]
        }
        // The bookends 0 and n bracket the sorted cuts; the assembly
        // mirrors the original's final loop (0x125ce00): every piece
        // after the first starts one bin past its edge (the cut bin
        // belongs to neither side).
        var pieces: [(start: Int, end: Int, mass: Int)] = []
        let edges = [0] + cuts.sorted() + [n]
        for piece in 0..<(edges.count - 1) {
            let start = piece == 0 ? 0 : edges[piece] + 1
            let end = edges[piece + 1]
            pieces.append((start: start, end: end,
                           mass: prefix[end] - prefix[start]))
        }
        return pieces
    }

    /// The valley chain DP of one Segment1 pass (the passes A/B/C at
    /// ImageCore 0x125ca64..0x125cbbc). Returns the alt chain's
    /// accumulated value at the last bin, the chain tail there and
    /// the back-pointer array - the w13 machine's narrowing inputs.
    private static func valleyChain(sums: [Int], start: Int, end: Int)
        -> (B: Int, tail: Int, bp: [Int]) {
        let count = end - start
        // Pass A: the running max of the 3-bin sliding-window sums
        // (a 4-bin warm-up; the subtract keeps [i-2, i] from the
        // fifth bin on).
        var fw = [Int](repeating: 0, count: count)
        var acc = 0
        var runMax = 0
        for i in start..<end {
            acc += sums[i]
            if i > start + 3 {
                acc -= sums[i - 3]
            }
            runMax = max(acc, runMax)
            fw[i - start] = runMax
        }
        // Pass B: walking 3-bin windows from the right, overwrite
        // with the hysteresis value min(forwardMax, backwardMax)/3 -
        // 2*bin - positive at valleys, negative on clusters.
        var hyst = [Int](repeating: 0, count: count)
        var window = 0
        var backwardMax = 0
        var x = end
        while x >= start + 1 {
            window += sums[x - 1]
            if x <= end - 3 {
                window -= sums[x + 2]
            }
            backwardMax = max(window, backwardMax)
            // The original stores one slot past the end too (dead -
            // pass C never reads it).
            if x < end {
                hyst[x - start] = min(backwardMax, fw[x - start]) / 3 - 2 * sums[x - 1]
            }
            x -= 1
        }
        // The walk stops one past the start, so the first slot keeps
        // pass A's running max - the alt chain's hysteresis subtract
        // reads it when the tail sits two bins past the start.
        hyst[0] = fw[0]
        // Pass C: the chain walk over the hysteresis array. A is the
        // best chain, B the alt chain (seeded at the minimum), bp the
        // back-pointer, tail the chain tail. The alt candidate
        // subtracts hysteresis at cur-2 once the tail is three bins
        // past the start and wins when it reaches the default.
        var best = [Int](repeating: 0, count: count)
        var alt = [Int](repeating: 0, count: count)
        var bp = [Int](repeating: 0, count: count)
        var tail = [Int](repeating: 0, count: count)
        best[0] = fw[0]
        alt[0] = Int.min
        bp[0] = start
        tail[0] = start
        var altAcc = fw[0]
        for i in (start + 1)..<end {
            let cur = i - 1
            let cand1 = best[cur - start] + hyst[i - start]
            best[i - start] = cand1
            bp[i - start] = bp[cur - start]
            alt[i - start] = alt[cur - start]
            tail[i - start] = tail[cur - start]
            altAcc += hyst[i - start]
            if cur - 2 >= start {
                altAcc -= hyst[cur - 2 - start]
                if altAcc >= cand1 {
                    best[i - start] = altAcc
                    bp[i - start] = cur - 1
                }
            }
            if best[cur - start] >= alt[cur - start] {
                alt[i - start] = best[cur - start]
                tail[i - start] = i
            }
        }
        return (alt[end - 1 - start], tail[end - 1 - start], bp)
    }

    /// The threshold walk (0x125d0fc..0x125d188, mirrored at
    /// 0x125d504..0x125d580 for the per-window x axis): chunk the
    /// interval's sums and keep the TIGHTEST chunk. The sweep
    /// accumulates from the previous chunk's end (carrying the
    /// remaining at the drain's last safe point - the failed
    /// subtraction is discarded); the drain subtracts from a
    /// persistent cursor while the remaining stays >= threshold.
    /// For a single spike at c the chunk is `[c, c+1)`.
    package static func tightestChunk(sums: [Int], start: Int, end: Int,
                                      threshold: Int) -> (left: Int, right: Int)? {
        guard threshold > 0, end > start else { return nil }
        var accumulated = 0
        var sweep = start
        var drainCursor = start
        var best: (left: Int, right: Int)?
        var bestWidth = Int.max
        while sweep < end {
            repeat {
                accumulated += sums[sweep]
                sweep += 1
            } while sweep < end && accumulated < threshold
            guard accumulated >= threshold else { break }
            while drainCursor < sweep {
                let remaining = accumulated - sums[drainCursor]
                if remaining < threshold { break }
                accumulated = remaining
                drainCursor += 1
            }
            let width = sweep - drainCursor
            if width < bestWidth {
                bestWidth = width
                best = (drainCursor, sweep)
            }
        }
        return best
    }

    /// One Segment2 pass (0x125cf2c): segment the y axis, and per
    /// interval paint the sliding three-row windows OR'd with `fill`.
    /// The chunk `[C_L, C_R)` becomes the windows `[w, w+3)` for
    /// `w = C_L-2 ... C_R-3` (their union is the observed zone
    /// `[C_L-2, C_R)`); each window's x axis runs the SAME Segment1
    /// on its 128-int row sum (0x125d490: AutoMaskSegment1(128,
    /// rowSums, &out) - the x axis gets the recursive bisection and
    /// the valley DP, so a multi-cluster row emits one zone per
    /// cluster), then per x interval the threshold walk paints
    /// `[xL, xR)` with the per-interval threshold
    /// `trunc(mass * factor)` - and a ZERO threshold paints the
    /// FULL width (the ccmp's nzcv 0x4 sets Z, so `b.gt` falls
    /// through to the whole-interval paint).
    package static func paintPass(hist: JointHistogram, factor: Float,
                                  fill: UInt8, into map: inout [UInt8]) {
        let width = NativeAutoMask.mapWidth
        let height = NativeAutoMask.mapHeight
        var sums = [Int](repeating: 0, count: height)
        for y in 0..<height {
            var total = 0
            for x in 0..<width {
                total += hist.cells[y * width + x]
            }
            sums[y] = total
        }
        for interval in segmentIntervals(sums: sums) {
            let threshold = Int(Float(interval.mass) * factor)
            guard threshold > 0, interval.end > interval.start,
                  let chunk = tightestChunk(sums: sums, start: interval.start,
                                            end: interval.end, threshold: threshold) else {
                continue
            }
            var windowStart = max(chunk.left - 2, 0)
            let lastWindow = chunk.right - 3
            while windowStart <= lastWindow {
                if windowStart + 3 <= height {
                    var rowSum = [Int](repeating: 0, count: width)
                    for y in (windowStart + 1)..<min(windowStart + 4, height) {
                        for x in 0..<width {
                            rowSum[x] += hist.cells[y * width + x]
                        }
                    }
                    for xInterval in segmentIntervals(sums: rowSum) {
                        let windowThreshold = Int(Float(xInterval.mass) * factor)
                        // The x guard (0x125d4ec..0x125d500): a ZERO
                        // threshold (or a degenerate interval) paints
                        // the interval whole - the ccmp's nzcv 0x4
                        // sets Z, so b.gt falls through to the direct
                        // paint - while a positive threshold runs the
                        // walk and skips the interval when no chunk
                        // reaches it.
                        var xRange = xInterval.start..<xInterval.end
                        if windowThreshold > 0, xInterval.end > xInterval.start {
                            guard let xChunk = tightestChunk(sums: rowSum,
                                                            start: xInterval.start,
                                                            end: xInterval.end,
                                                            threshold: windowThreshold) else {
                                continue
                            }
                            xRange = xChunk.left..<xChunk.right
                        }
                        for y in windowStart..<(windowStart + 3) {
                            for x in xRange {
                                map[y * width + x] |= fill
                            }
                        }
                    }
                }
                windowStart += 1
            }
        }
    }

    /// The flood (0x125da2c..0x125db38): mark (bit 7) every value-2
    /// cell connected to an already-marked cell (the up/left pass,
    /// then the down/right pass), repeated until stable, at most ten
    /// rounds. The 0x81 fills are pre-marked; the previous-column
    /// read wraps across the row boundary (the flat buffer's byte
    /// before the cell, exactly like the native).
    package static func floodMark(map: inout [UInt8]) {
        let width = NativeAutoMask.mapWidth
        let height = NativeAutoMask.mapHeight
        for _ in 0..<10 {
            var changed = false
            for y in 1..<height {
                for x in 0..<width {
                    let index = y * width + x
                    let value = map[index]
                    guard value & 0x82 == 2 else { continue }
                    let above = map[index - width]
                    let before = map[index - 1]
                    if above & 0x80 != 0 || before & 0x80 != 0 {
                        map[index] = value | 0x80
                        changed = true
                    }
                }
            }
            for y in (1..<height).reversed() {
                for x in (0..<width).reversed() {
                    let index = y * width + x
                    let value = map[index]
                    guard value & 0x82 == 2 else { continue }
                    let below = map[index + width]
                    let after = index + 1 < map.count ? map[index + 1] : 0
                    if below & 0x80 != 0 || after & 0x80 != 0 {
                        map[index] = value | 0x80
                        changed = true
                    }
                }
            }
            if !changed { break }
        }
    }

    /// The chamfer distance grid (0x125db38..0x125e5a0): 16-bit
    /// distances from the seed set over the map rows `0..<height-1`
    /// (the native seeds 75 rows whose first is the work header -
    /// all zeros, hence infinite - and sweeps the remaining 74; the
    /// last map row never enters a grid). Weights: horizontal 4,
    /// vertical 8, the main diagonals 9 (the anti-diagonals are not
    /// in the kernel). The sweeps are edge-restricted exactly like
    /// the native's unrolled pairs: the forward pass (top-down)
    /// writes only columns `1..<width` - so no downward vertical in
    /// column 0 - and the backward pass (bottom-up) writes rows
    /// `0...height-3`, columns `0..<width-1` - so no upward vertical
    /// in the last column and no up-left diagonal into it. The pairs
    /// repeat at most five times; the first four stop early when a
    /// full pair changed nothing, the fifth is peeled and last.
    static func chamferGrid(map: [UInt8], isSeed: (UInt8) -> Bool) -> [UInt16] {
        let width = NativeAutoMask.mapWidth
        let rows = NativeAutoMask.mapHeight - 1
        var grid = [UInt16](repeating: .max, count: width * rows)
        for index in 0..<(width * rows) where isSeed(map[index]) {
            grid[index] = 0
        }
        // the native adds the weights in 32-bit and compares BEFORE
        // the 16-bit store, so an infinite neighbor (0xFFFF) plus a
        // weight never wraps into the grid; the Int arithmetic here
        // reproduces that.
        func forward(tracksChange: Bool) -> Bool {
            var changed = false
            for r in 0..<rows {
                for c in 1..<width {
                    let index = r * width + c
                    var value = Int(grid[index])
                    if r > 0 {
                        value = Swift.min(value,
                                         Int(grid[index - width]) + 8,
                                         Int(grid[index - width - 1]) + 9)
                    }
                    value = Swift.min(value, Int(grid[index - 1]) + 4)
                    if value < Int(grid[index]) {
                        grid[index] = UInt16(value)
                        changed = true
                    }
                }
            }
            return tracksChange && changed
        }
        func backward(tracksChange: Bool) -> Bool {
            var changed = false
            for r in stride(from: rows - 2, through: 0, by: -1) {
                for c in stride(from: width - 2, through: 0, by: -1) {
                    let index = r * width + c
                    let value = Swift.min(Int(grid[index]),
                                         Int(grid[index + width]) + 8,
                                         Int(grid[index + 1]) + 4,
                                         Int(grid[index + width + 1]) + 9)
                    if value < Int(grid[index]) {
                        grid[index] = UInt16(value)
                        changed = true
                    }
                }
            }
            return tracksChange && changed
        }
        for pair in 0..<4 {
            let changed = forward(tracksChange: true)
            let changedBackward = backward(tracksChange: true)
            if !changed && !changedBackward { break }
        }
        // the peeled fifth pair: no change tracking.
        _ = forward(tracksChange: false)
        _ = backward(tracksChange: false)
        return grid
    }

    /// The extraction (0x125e3d8): the plane reads two chamfer
    /// grids - `a` seeded from the flood-marked cells (bit 7) and
    /// `b` from the pass-2-painted cells (`value & 0x82 == 2`) -
    /// and maps `a` to the gate value: `a < 9` (the chamfer ball of
    /// radius 8 - the plus) is 0, `a < 37` is 1, `a > 75` is 2, and
    /// the outer band `37...75` is carved back to 2 wherever `b <=
    /// 8` (the pass-2 region suppresses the cone tail). The last
    /// row is never written by the native's assignment loop; it
    /// keeps the work map's leftover bytes.
    package static func extractPlane(map: [UInt8]) -> [UInt8] {
        let width = NativeAutoMask.mapWidth
        let height = NativeAutoMask.mapHeight
        let gridA = NativeAutoMask.chamferGrid(map: map, isSeed: { $0 & 0x80 != 0 })
        let gridB = NativeAutoMask.chamferGrid(map: map, isSeed: { $0 & 0x82 == 2 })
        var plane = [UInt8](repeating: 0, count: width * height)
        for r in 0..<(height - 1) {
            for c in 0..<width {
                let a = Int(gridA[r * width + c])
                let b = Int(gridB[r * width + c])
                let value: UInt8
                if a < 9 {
                    value = 0
                } else if a < 37 {
                    value = 1
                } else if a > 75 {
                    value = 2
                } else {
                    value = b <= 8 ? 2 : 1
                }
                plane[r * width + c] = value
            }
        }
        for c in 0..<width {
            plane[(height - 1) * width + c] = map[(height - 1) * width + c]
        }
        return plane
    }

    /// The whole plane construction for one pair
    /// (`AutoMaskSegmentMap`): pass 1 segments the REFERENCE hist
    /// with 0.9945 and OR-paints the pre-marked 0x81; pass 2 segments
    /// the REGION hist with 0.75 and OR-paints 0x02; the flood marks
    /// the connected 0x02 cells; the extraction dilates the marked
    /// set into the tri-valued gate plane.
    package static func segmentMapPlane(region: JointHistogram,
                                        reference: JointHistogram) -> [UInt8] {
        var map = [UInt8](repeating: 0,
                          count: NativeAutoMask.mapWidth * NativeAutoMask.mapHeight)
        paintPass(hist: reference, factor: 0.9945, fill: 0x81, into: &map)
        paintPass(hist: region, factor: 0.75, fill: 0x02, into: &map)
        floodMark(map: &map)
        return extractPlane(map: map)
    }

    // MARK: - The stroke analysis (EndPathLocked's apply)

    /// The image plane the analysis samples: interleaved RGB16, the
    /// pixel at the integer position (the native's
    /// `AutoMaskGetRGB16` fetches the rendered pixel; the app feeds
    /// its developed raster).
    package struct RGB16Plane: Sendable {
        package let pixels: [UInt16]
        package let width: Int
        package let height: Int

        package init?(rgba8: [UInt8], width: Int, height: Int) {
            guard width > 0, height > 0, rgba8.count == width * height * 4 else { return nil }
            var pixels = [UInt16](repeating: 0, count: width * height * 3)
            var source = 0
            var destination = 0
            for _ in 0..<(width * height) {
                // 8-bit scaled to the 16-bit domain the projections
                // were decoded against.
                pixels[destination] = UInt16(rgba8[source]) * 257
                pixels[destination + 1] = UInt16(rgba8[source + 1]) * 257
                pixels[destination + 2] = UInt16(rgba8[source + 2]) * 257
                source += 4
                destination += 3
            }
            self.pixels = pixels
            self.width = width
            self.height = height
        }

        /// Nearest-pixel sample at the normalized position; nil
        /// outside the plane.
        package func sample(normalizedX: Double, normalizedY: Double) -> Projections? {
            guard normalizedX >= 0, normalizedX <= 1, normalizedY >= 0, normalizedY <= 1 else {
                return nil
            }
            let x = min(width - 1, max(0, Int((normalizedX * Double(width)).rounded(.down))))
            let y = min(height - 1, max(0, Int((normalizedY * Double(height)).rounded(.down))))
            let index = (y * width + x) * 3
            return Projections(r: pixels[index], g: pixels[index + 1], b: pixels[index + 2])
        }
    }

    /// The gate planes for one finished stroke: the six opponent
    /// pairs' planes built from the reference samples (the stroke's
    /// dab chain at the re-stamped radius `size / 2`, variant 0) and
    /// the region samples (the same chain at
    /// `size * (2.5 - 0.015 * hardness) / 2`, variant 1) - the
    /// rasterized footprints `footprintSamples` produces.
    package static func gatePlanes(referenceSamples: [Projections],
                                   regionSamples: [Projections]) -> GatePlanes {
        var planes: [[UInt8]] = []
        planes.reserveCapacity(6)
        for pair in 0..<6 {
            planes.append(segmentMapPlane(
                region: JointHistogram(samples: regionSamples, pair: pair),
                reference: JointHistogram(samples: referenceSamples, pair: pair)))
        }
        return GatePlanes(planes: planes)
    }

    /// The stroke's analysis samples (`AutoMaskBuildHist`'s
    /// rasterization, probe-pinned): the re-stamped chain keeps the
    /// stroke's OWN dab positions - `AutoStroke` rewrites each
    /// sample's brush, not its spacing - and the histogram takes
    /// every pixel whose CENTER lies within the dab's
    /// coverage->=0.5 radius. The counts this reproduces: the single
    /// 5.33-sized reference dab at a pixel corner -> 16 samples
    /// (the 4x4 of centers within 2.17), the 28-sized region dab ->
    /// 568 (pi * 13.5^2), and a multi-dab chain -> the capsule
    /// footprint. Each pixel counts once (the rasterized union).
    ///
    /// The dabs and the radius are in the analysis plane's pixel
    /// space (the plane preserves the image aspect); the caller
    /// passes `(size / 2 - 0.5) * scale` - the coverage->=0.5 disk.
    package static func footprintSamples(plane: RGB16Plane,
                                         dabs: [(x: Double, y: Double)],
                                         radius: Double) -> [Projections] {
        let squared = max(0, radius) * max(0, radius)
        var samples: [Projections] = []
        var seen = Set<Int>()
        for dab in dabs {
            let minX = max(0, Int((dab.x - radius).rounded(.down)))
            let maxX = min(plane.width - 1, Int((dab.x + radius).rounded(.up)))
            let minY = max(0, Int((dab.y - radius).rounded(.down)))
            let maxY = min(plane.height - 1, Int((dab.y + radius).rounded(.up)))
            for y in minY...maxY {
                for x in minX...maxX {
                    let dx = Double(x) + 0.5 - dab.x
                    let dy = Double(y) + 0.5 - dab.y
                    guard dx * dx + dy * dy <= squared else { continue }
                    let index = y * plane.width + x
                    guard seen.insert(index).inserted else { continue }
                    samples.append(Projections(
                        r: plane.pixels[index * 3],
                        g: plane.pixels[index * 3 + 1],
                        b: plane.pixels[index * 3 + 2]))
                }
            }
        }
        return samples
    }
}
