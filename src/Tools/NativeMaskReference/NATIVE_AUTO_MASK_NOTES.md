# Automatic Mask (Modes 2 / 3)

`geometry ... auto-mask-dng` and `geometry ... auto-mask-law-dng` probe
the Auto-Mask brush through the public ABI. The goldens are
`auto-mask-dng-golden.ndjson` and `auto-mask-law-dng-golden.ndjson`;
both poison-guard placements and repeated isolated runs are
byte-identical.

## Mode Selection (main binary)

`-[VariantBrushLayer brushModeForCursorTool:]` (0x101284038) maps the
cursor tool to the BeginPath mode: tool 29 (Draw Mask) becomes
**(autoMask ? 2 : 0)**, tool 31 (Erase Mask) becomes
**(autoMask ? 3 : 1)**. The odd mode keeps the erase polarity; the
autoMask flag swaps the paint family, not the polarity.

## Engagement (ImageCore)

`CImgCore::MaskBeginPath` (0x1135730) routes modes 2..7 as the "full
resolution mask" family:

- The image AND the settings are REQUIRED (0x11357d0..0x1135870, the
  error "Full resolution mask requires an image and settings"). The
  image becomes the drawBuf's guide/AutoImage at +0x140;
  `CDrawBuf::AutoMaskGetRGB16` reads it (0x125b514) and EndPathLocked
  refuses to run the analysis when it is NULL (0x1250fc8).
- The settings field at **+0xec0c** is range-checked
  (0x11358c4: `ldr w9, [x21, #0xec0c]; sub w9, #0x320; cmn w9, #0x317;
  b.hi -> return 0x33`): the accepted domain is **[0..9] union
  [0x320..infinity]**; values in [10, 799] fail BeginPath with status
  51 (0x33). The DEFAULTS carry **1300** at +0xec0c.
- A copy of the settings is kept on the drawBuf
  (0x11359f8..0x1135a18: a fresh 0x12af0 malloc + memcpy).
- The settings copy must carry the render's RAW/pixel size fields: with
  RAW size 0 the RGB16 fetch fails ("CDrawBuf::AutoMaskGetRGB16:
  Unexpected input format") and the stroke degrades to the plain
  stamp. `auto-mask-dng` sets RAW_SIZE = the 320x256 fixture and
  PIXEL_SIZE = 1.

## The Analysis (EndPathLocked 0x1250f40..0x1251170)

The auto-mask runs at the stroke's END, inlined into
`CDrawBuf::EndPathLocked`:

- `AutoStroke(path, 1)` and `AutoStroke(path, 0)` (0x1251028/0x1251064)
  subsample the committed path; `AutoMaskBuildHist` histograms each
  subsampling's RGB16 (fetched via `AutoMaskGetRGB16`) into a 56-byte
  result holding seven `int` arrays (six histograms + an alias,
  0x125ba24..0x125ba80).
- The colors are projected onto SIX opponent-channel pairs, each
  segmented by `AutoMaskSegmentMap(map, w, h, histA, histB)`
  (0x12510b8..0x1251128) into a joint 2D map: **Blue-Yellow**,
  **Green-Magenta**, **Red-Cyan**, **Red-Green**, **Blue-Green**,
  **Red-Blue** (the ICDEBUG labels between the calls). The maps live
  in one `calloc(1, 0xe100)` = six 9600-byte planes; the
  `autoMaskMap_t` is `{int w; int h; void* maps[6]}` with the
  dimensions packed in a literal constant.
- `AutoMaskSegmentMap` contains the flood fill ("AutoMask: coloring
  stopped after %i iteration(s)", 0x125db30);
  `AutoMaskApply` reports "inner edge failed" / "outer edge failed"
  (0x1267180/0x12671ac).
- Modes 4..7 (`mode & ~3 == 4`) additionally warn "Missing guide image
  for flood fill" (0x1250fb8); modes 2..3 run silently with the image
  set.

`IC_MaskSampleMask` is SEALED while a path is open: every sample
between DrawPath and EndPath returns failure. The suppression is
therefore observed only after the release.

## Measured Behavior (the law)

All coverage windows below are Gray8 samples through the mask handle
after EndPath, on the diagonal 320x256 DNG fixture (the hard color edge
at RAW x=64: pigments {13000,23000,10000} left vs {27000,16000,21000}
right; vertical RAW offsets y<40 +8500, y>=64 +5000, and a (y/16)*100
band ramp). Brush [16,50,100,100]; both guard placements identical.

### The gate is the path's colors, not the dab area

- **Single dab ON the edge** (spot (64,128)): the stored coverage is
  zeroed for x<64 and kept byte-exact (the plain stamp's values within
  +-1) for x>=64. The reference is the PATH POINT's color (the edge
  pixel belongs to the right side), and the gate is per-pixel color
  similarity: the boundary sits exactly at the color transition, not
  at the dab center.
- **Dab offset past the edge** (spot (72,128)): the suppression
  boundary stays at x=64; the kept values are the plain stamp's values
  at those positions (127, 183, 223, 247 rising into the plateau).
- **A stroke whose path samples BOTH sides paints BOTH sides**: the
  3-point strokes (48,64,80), (50,80,100) and the reversed
  (80,64,48) all paint the full dab union with NO suppression
  (order-independent). The reference set is the UNION of the colors
  under the path samples; a pixel is suppressed only when its color
  falls outside every sampled cluster. The classic auto-mask use -
  paint up to an edge without crossing it - is the offset case: the
  path stays on one side and the dab's far half is dropped.

### The threshold

- The **+8500** RAW step (a dab at (100,44) straddling y=40):
  suppressed above the step, kept below; the boundary is pixel-exact
  at y=40.
- The **+5000** step (dab at (100,64)) and the **+100** band ramp
  (dab at (100,84)): NO suppression - the full plain stamp. The
  similarity threshold lies between the +5000 and +8500 RAW steps
  for this pipeline; strokes CROSSING those steps paint fully
  (cross5000, cross8500) because both sides' colors are sampled.
- The exact RGB16 metric and quantization (a 1024.0f scale appears in
  AutoMaskBuildHist) are not yet dumped; the six opponent-pair
  projections above bound it.

### The erase (mode 3)

On a mask prefilled with 128, a single mode-3 dab at (64,128):

- x<64: **untouched** (128 stays); the auto-mask region gates the
  erase exactly as it gates the draw.
- x>=64: `erased = initial * (1 - stampAlpha)` with the same rounding
  as the draw compose - measured [0,0,0,0,0,4,16,36,64,91,109,120,126]
  over x=64..76, matching 128*(1-{255,255,255,255,255,247,223,183,
  127,73,37,15,4}/255) exactly.

### The +0xec0c selector

Sweeping the field with a single dab at (64,128):

| value | behavior |
|-------|----------|
| 0..6  | the standard suppression (identical rows) |
| 7     | OFF: the plain stamp, no analysis (falloff +-1 off mode 0) |
| 8     | suppression with a boundary leak: x=63 -> 48 |
| 9     | suppression with a boundary leak: x=63 -> 41 |
| 10..799 | BeginPath fails with status 51 |
| >= 800 | the default family (1300) = the standard suppression |

Values 8/9 look like a more tolerant boundary variant (the "inner /
outer edge" pair of AutoMaskApply); their exact semantics are open.

### The plain modes' storage law (the recon, settled)

The `auto-mask-law-dng` probe now also strokes the PLAIN Draw Mask
(mode 0) and its erase (mode 1) - brush 16/50/100/100, one dab at
(64,128), the row, the column and the erase over a 128 prefill. The
two families store DIFFERENT rasters:

- **Mode 2/3 (the auto-mask family) store the UNDITHERED zone-replay
  stamp**: the +0xec0c=7 sweep row [4, 15, 37, 73, 127, 183, 223,
  247, 255...] equals `NativeCoverBrushDab.strokeMaskStamp` (the
  `(weightQ20 * 255) >> 20` closed form) byte-exactly - no dither.
- **Mode 0/1 (the plain draw/erase) store the DITHERED drawing**: the
  plain row is [5, 16, 38, 74, 128, 183, 223, 247, 255...] - the same
  profile lifted +1 at the five outer falloff positions, and the
  COLUMN of the same dab reads 127 where the row reads 128 (a pure
  radial law cannot do that; the per-pixel dither of
  `BlendDither16` can). The row, the column and the erase row
  reproduce BYTE-EXACT through `NativeCoverBrushDab.applying` - the
  repair brush's EndPathLocked tile-blend deposit - at the stroke's
  drawing-revision seeds (22/25/26 in the probe's first pass: the 11
  auto strokes before them advance the process-wide counter by two
  each; the exact per-mode advance of the plain strokes themselves
  stays open, but the edge=1 twins land in the same law's seed range,
  ~67-71). The erase row [125, 120, 109, 91, 64, 36, 16, 4, 0...] is
  the subtractive branch over the 128 prefill - the Porter-Duff
  destination-out of the same blend, rounding the outermost falloff
  down to 2 where the draw's dither rounds its own up to 5.

So the plain mode-0 deposit IS the repair brush's pipeline (the
16-bit per-tile scratch accumulation, then the dithered
`BlendDither16` onto the stored Gray8) - the origin question of the
mode-0 rasterization is settled, pinned by
`testPlainModeZeroDepositMatchesTheAutoMaskLawRows`. The app side
now follows the measured law: `COStandardBrushController`'s stamp
rasterizes the three-radii profile through
`NativeCoverBrushDab.strokeWeight`/`strokeOuterRadius` (the Q10 LUT
at the app's mask lattice, the offsets rescaled per axis into the
source-pixel stroke space) and deposits in the quantized Gray8
domain (`delta = (weightQ20 * (cap - current)) >> 20`, then
`current += (delta * rate + 512) >> 10`, the per-stroke cap
quantized onto the same lattice). The EndPath dither itself is a
storage artifact of the native's tile blend; the app keeps the
undithered quantized deposit - the same choice as the auto-mask
family's stored law - so the app's mask matches the native's stored
coverage within the +-1 dither noise. The full
StandardBrushInteractionTests suite passes unchanged under the
migrated law.


## The RGB16 Internals (the LLDB dump)

An LLDB probe (the anchor `_ZNK8CDrawBuf16AutoMaskGetRGB16EiiiiPti`,
slide = PC - 0x125b4d4; the return-site bps at 0x125bcf4,
0x1251040, 0x125107c, 0x125112c) dumps the live buffers during
`auto-mask-dng`. Findings for the single-dab edge stroke at (64,128):

- `AutoMaskGetRGB16` fetches **packed RGB16** (3 channels, 2 bytes
  each; the stride arg = 6 x width, set at 0x125bcd4 as
  `(3*w)<<1`). Four distinct fetch shapes appear:
  - **hist1**: a 31x31 rect at the dab box origin (48,112) - the
    whole stroke box, ~568 weighted samples containing BOTH edge
    colors (332 right + 236 left).
  - **hist2**: an 8x8 rect at the path point minus 4 (60,124) - the
    reference. Its 16 samples are ALL the path point's own side of
    the edge (identical cells to a flat stroke's reference): the
    reference is a tight block at the point, not the full 8x8.
  - **apply**: four 88x88 tiles (x = -12 and 52, y = 52 and 116;
    the x origin is allowed to go negative) after the segmentation.
- The `autoMaskMap_t` dimensions are **128x75** (the 9600-byte
  planes); the hist result = six int arrays of 128*75 (one joint 2D
  histogram per pair) plus a seventh aliasing the first.
- The 2D cell layout: `index = y*128 + x`. In every pair's hist both
  fixture colors share x = 87 (left) / 88 (right): the **x axis is a
  global log-luma** and the y axis carries the pair's chroma.
- **The quantization (decoded and pixel-verified)** - the
  AutoMaskBuildHist loop (0x125bdf4..0x125bf64) computes per sample,
  from the RGB16 (R, G, B) plus a +1024 offset per channel:
  - `x = clamp(trunc(6 * log2((R + 2G + B + 4096) / 4)), 0, 127)` -
    six octaves of log2 luma (the constant 6/ln2 at 0x410a7fac;
    fcvtzs truncation; the clamps are the map dims - 1).
  - Blue-Yellow:   `y = clamp(trunc(37.5 + 30*(B - Y)/(B + Y + 2048)), 0, 74)`, `Y = (R+G)/2`
  - Red-Cyan:      `y = clamp(trunc(37.5 + 30*(R - C)/(R + C + 2048)), 0, 74)`, `C = (G+B)/2`
  - Green-Magenta: `y = clamp(trunc(37.5 + 30*(G - M)/(G + M + 2048)), 0, 74)`, `M = (R+B)/2`
  - Red-Green:     `y = clamp(trunc(37.5 + 30*(R - G)/(R + G + B + 3072)), 0, 74)`
  - Blue-Green:    `y = clamp(trunc(37.5 + 30*(B - G)/(R + G + B + 3072)), 0, 74)`
  - Red-Blue:      `y = clamp(trunc(37.5 + 30*(R - B)/(R + G + B + 3072)), 0, 74)`

  The +2048/+3072 are the per-channel +1024 offsets surviving in the
  denominators (they do NOT cancel; Green-Magenta's observed 33/44
  cells pin them). Applying the formulas to every pixel of the dumped
  31x31 box places all 5766 pixel-pair projections inside the
  observed hist1 cells with zero exceptions, and the 8x8's compatible
  half is exactly the path point's own side of the edge (raw x
  64..67): the reference samples are drawn from the point's side.
- The segmentation output (`am-*-maps.bin`, six 128x75 byte planes
  in the order Blue-Yellow, Red-Cyan, Green-Magenta, Red-Green,
  Blue-Green, Red-Blue) is the apply's gate table. The planes are
  tri-valued (0/1/2): the reference cluster's cells read **0 in all
  six planes**; the other edge color reads 0 in Blue-Yellow,
  Red-Cyan and Red-Blue (those pairs do not separate the fixture's
  colors) and **2** in Green-Magenta, Red-Green and Blue-Green - so
  2 marks the outside of the segmented region and the separation
  comes from the pairs whose chroma distance crosses the
  segmentation's edge. The Red-Blue plane is entirely 0 (degenerate:
  both colors at adjacent cells). The wide value-1 bands are the
  flood fill's second region (the "inner edge" of AutoMaskApply).
  AutoMaskApply fetches each tile EXPANDED by 12 px
  (0x126509c: `sub w1, w8, #0xc`, w/h + 0x18) and recomputes the
  per-pixel projections before consulting the maps.
- **The apply gate (decoded and end-to-end verified)**: for each
  pixel the apply recomputes the seven projections (the identical
  constants; the per-pixel scratch is int16, stride 14), reads the six
  map planes at `(luma, pair)` cells, OR-s the six values, masks with
  3 and looks up a four-byte literal table at 0x1aeb210 =
  **[255, 128, 0, 0]** (0x1265b18..0x1265b80):
  - all six planes 0 -> 255 (keep the plain stamp)
  - any plane 1 (none 2) -> 128 (the half-keep band)
  - any plane 2 -> 0 (suppress)

  The gate byte then scales the coverage. Applying the whole law to
  the dumped box RGB16 (the quantization, the six dumped maps, the
  OR, the table) predicts the edge stroke's stored coverage: the gate
  boundary lands exactly at the color edge x=64, the kept side
  matches byte-exactly from x=64..71, and the five falloff positions
  differ only by the known mode-0-vs-mode-2 stamp quantization (+-1).
  A boundary-softening pass follows the gate (a 1-2-1-style min decay
  over the gate buffer, 0x126690c..0x1266a98); it did not move this
  case's sharp boundary. The tile borders outside the image are
  padded with 0xff (keep).
- **The AutoStroke sampling (decoded)**: `AutoStroke(path, variant)`
  (0x125e628) copies the path segments and rewrites every sample's
  brush, then `AutoMaskBuildHist` rasterizes the modified stroke
  (a `DrawPathStroke` call at 0x125bcb4 writes a coverage raster)
  and histograms exactly the pixels where that raster is nonzero
  (+1 each, 0x125bd68):
  - variant 1 (hist1): `size' = max(size * (2.5 - 0.015*hardness), 5)`
    - the probe's brush (16, hardness 50) becomes 28.
  - variant 0 (hist2): `size' = max(size / 3, 5)` - becomes 5.33.
  - both force hardness, opacity and flow to 100 (the neutral full
    falloff).
  So hist1's 568 samples = the size-28 neutral re-stamp's footprint
  over the stroke box, and hist2's 16 = the size-5.33 re-stamp's
  footprint around the path points - which is why the reference is
  the path point's own side of the edge.
- **The threshold walk (probe-traced; 0x125d0fc..0x125d188 for the
  y axis, 0x125d504..0x125d580 for the per-window x axis)**: the walk
  CHUNKS the interval. Each iteration sweeps forward accumulating
  the sums until the running total reaches the threshold (the
  accumulated CARRIES the previous chunk's remaining), then drains
  from a persistent cursor subtracting the sums while the remaining
  stays >= threshold; the chunk is `[lastSafeDrain+1, sweepCross+1)`
  and the TIGHTEST chunk (the smallest width) wins. For a single
  spike at c the chunk is `[c, c+1)`. The register dance: the sweep
  counter x15/x17 doubles as the drain countdown, `mov x15, x14`
  hands the sweep end to the next iteration, and the csel block
  keeps the tighter edges only when the new width is smaller.
- **The window painting (probe-traced; the second stage at
  0x125d190..)**: the chunk `[C_L, C_R)` is painted as SLIDING
  3-ROW WINDOWS `[w, w+3)` for w = C_L-2 .. C_R-3 (the `add w22,
  w9, #2` is the window's +2; the union of the windows is
  `[C_L-2, C_R)` - the observed zone law). Per window, the x-range
  comes from the SAME walk on the row sum of the NEXT three rows
  `[w+1, w+4)` (the sum rows are the painted rows shifted by one),
  with the per-window threshold `trunc(mass_w * factor)`; a window
  whose rows are empty gets threshold 0, and the zero threshold does
  NOT skip (the ccmp's nzcv 0x4 sets C, making b.gt pass) - the
  degenerate walk then paints the FULL width 0..128. The verified
  cases: BY's pass-2 chunk [31,38) -> the seven windows [29,32)..
  [35,38) with the x-ranges 87, 87, full, full, full, 88, 88 (the
  union matches the observed painting exactly); GM's pass-1 chunk
  [32,34) (the split reference spike) -> the two windows [30,33),
  [31,34) x [88,89); the pass-1 single-spike chunk [37,38) -> the
  one window [35,38) x [88,89).
  ADDRESSING NOTE (the probe's register coordinates differ from the
  map's cell coordinates): the painting loop's row base is
  `map + 0x20 + row*0x80` and the vector block addresses `[x4 -
  0x20]`, so the register rectangle (r, c) lands at the map's cell
  (r-1, c); the flood's map starts at map+0x81 (row-aligned +1). The
  NET law above is stated in the map's cell coordinates.
- **SegmentMap's structure (probe-decoded; 0x125d9d0)**: the two
  `AutoMaskSegment2` calls are NOT "one per map axis" - they process
  THE TWO HISTOGRAMS: the first call takes the REFERENCE hist
  (variant 0) with factor 0.9945 and the fill byte 0x81 (bit 0 = the
  value 1, bit 7 = pre-marked), the second takes the REGION hist
  (variant 1) with factor 0.75 and the fill 0x02 (bit 1 = the value
  2, unmarked). Each pass: sum the hist's 75 rows, Segment1 for the
  y-intervals, per interval `threshold = trunc(mass * factor)`, the
  edge walk places the zone edges, and per zone the inner Segment1
  (128 bins) + walk on the zone's accumulated row places the x-range;
  the pass then ORs its fill byte over `[xL, xR) x [yL, yR)` in the
  128x75 byte map (the map lives at the caller's per-pair work
  buffer + 0x80; the painting loop is the `orr.16b` at 0x125d614).
  The six per-pair work buffers are the stack slots 0x78 (BY), 0x88
  (GM), 0x80 (RC), 0x90 (RG), 0x98 (BG), 0xa0 (RB) in the caller
  (the pair order: Blue-Yellow, Green-Magenta, Red-Cyan, Red-Green,
  Blue-Green, Red-Blue), with x1 = the region hists array and x2 =
  the reference hists array.
- **The zone law (probe-verified on the edge stroke)**: with P = the
  first y where the prefix sum reaches the threshold and S = the
  first y where the suffix sum reaches it, a Segment1 interval's
  zone is `[S-2, P+1)` - a single spike at c gives `[c-2, c+1)`
  (BY's reference (88,37)x16, threshold 15 -> the zone [35,38)), and
  a split spike tightens it (GM's reference (88,32)x5+(88,33)x11 ->
  S=32, P=33 -> [30,34)). With Segment1's cut (the populated width
  >= 9 and both pieces >= the floor), each interval yields its own
  zone: GM's region hist (y-spikes 32:136, 33:196, 44:236) cuts at
  mid 38 into intervals of mass 332 and 236, and the per-interval
  thresholds 249/177 give the zones [30,34) and [42,45) - the
  observed paintings. The per-zone x-range comes from the same walk
  on the zone's row sum and is TIGHT (the single column of the
  zone's cells); when the row never reaches the threshold the
  degenerate x-range is the FULL width (BY's and RC's no-cut middle
  zones paint 0..127). The far-apart-crossing split into the zones
  `[S-2,S)`, `[S,P-1)`, `[P-1,P+1)` (BY: [29,31)x87, [31,36)x
  full, [36,38)x88; RC the same shifted) is RESOLVED STRUCTURALLY:
  the per-window x axis runs the SAME Segment1 (measured at
  0x125d490: `AutoMaskSegment1(128, rowSums, &out)` - the recursive
  bisection plus the valley DP on the window's 128-int row sum),
  and each x interval then does its own threshold walk - a
  two-cluster row emits one zone per cluster plus the edges
  between them. The port's paintPass now carries this
  (segmentIntervals on the row sum, then the per-interval walk);
  the measured edge-stroke probe planes reproduce, and a
  multi-cluster row paints both clusters (pinned by
  testPaintPassSplitsMultiClusterRows). The adjacent-S/P case (RB
  painted only [P-2,P+1)) and the exact off-by-ones of the window
  bounds still want a runtime trace.
- **The flood (probe-verified)**: after both passes, a bidirectional
  flood marks (bit 7) every map byte whose value & 0x82 == 2 (bit 1
  set, bit 7 clear) when the byte above or the byte before is
  already marked (the 0x81 fills are pre-marked), then the mirrored
  bottom-up/right-to-left pass, repeated up to 10 iterations until
  stable ("AutoMask: coloring stopped after %i iteration(s)"). The
  pass-2 cells connected to a pass-1 region get marked; isolated
  pass-2 regions stay unmarked (GM's left-color cells at
  (87,42..44) stay 0x02 - the gap rows 34..41 block the mark).
- **The extraction (0x125db38..0x125e5a0, decoded and parity-proven
  byte-exact)**: NOT fixed kernels - TWO 16-bit CHAMFER DISTANCE
  GRIDS over the map rows 0..73 (the native seeds 75 rows whose
  first is the all-zero work header, i.e. infinite, and sweeps the
  remaining 74; the last map row never enters a grid). Grid `a`
  seeds the flood-marked cells (bit 7), grid `b` the pass-2-painted
  cells (`value & 0x82 == 2`). The chamfer weights: horizontal 4,
  vertical 8, the MAIN diagonals 9 - the anti-diagonals are NOT in
  the kernel (so `D(dx,dy) = 4|dx| + 8|dy| - 3*min(|dx|,|dy|)` only
  when sign(dx) == sign(dy), else no diagonal saving). The sweeps
  are edge-restricted: the forward pass (top-down) writes only
  columns 1..127 - no downward vertical in column 0 - and the
  backward pass (bottom-up) writes rows 0..72, columns 0..126 - no
  upward vertical in column 127 and no up-left diagonal into it;
  each pass's min is guarded before the 16-bit store (an infinite
  neighbor plus a weight never wraps). The pairs repeat at most five
  times (the first four carry the early exit "no change", the fifth
  is peeled). The assignment (0x125e3d8): `a < 9` -> 0 (the ball of
  radius 8 - what looked like a "plus kernel"), `9 <= a < 37` -> 1,
  `a > 75` -> 2, and the outer band `37..75` is CARVED back to 2
  wherever `b <= 8` - the pass-2 region suppresses the cone tail
  (GM's far color (87,42..44): BY's cone reads 1 there, GM's
  carve-out 2 - the OR 3 suppresses). The plane's row 74 is never
  written by the assignment loop; it keeps the work map's leftover
  bytes (all 0 in every probe - the "border artifact"). The
  y-radius-9/x-radius-18 cone the earlier probes measured = the
  `a <= 75` level set; the "holes" in the bottom apex rows (d=8
  missing dx=-1, d=9 only {+2,+3}) = the b-carve-out plus the
  column-edge sweep restrictions, not kernel gaps.
- **The authoritative plane readings (the edge stroke, probe-dumped
  final planes)**: the reference cluster's cells read 0 in all six
  planes; the left color reads 0 in BY, RC, RB and 2 in GM, RG, BG
  - the OR is 0 (keep) vs 3 (&3 -> suppress). The value histograms:
  BY {0:1034, 1:2066, 2:6500}, GM {0:150, 1:495, 2:8955},
  RC {0:906, 1:2066, 2:6628}, RG {0:145, 1:451, 2:9004},
  BG {0:145, 1:449, 2:9006}, RB {0:156, 1:514, 2:8930}.
- **The probe recipe (dump_segmentmap.py)**: the anchor bp
  `_ZNK8CDrawBuf16AutoMaskGetRGB16EiiiiPti` (slide = PC - 0x125b4d4)
  arms the phase bps: the SegmentMap entry 0x125d9d0 (dump x0 = the
  work map, x1 = the region hist, x2 = the reference hist, 38400
  bytes each), post-pass-1 0x125da18 and post-pass-2 0x125da2c and
  post-flood 0x125db38 (dump x19 = the work map, x20 = the scratch),
  and the caller's return sites 0x12510bc/0x12510d8/0x12510f4/
  0x1251110/0x125112c/0x1251148 (dump the work buffer from the
  stack slots = the FINAL planes). NOTE: LLDB callbacks must be
  module-level functions; the `dict` callback parameter shadows the
  Python builtin - do not call dict() inside a callback.
- **Segment2's structure (decoded; 0x125cf2c)**: it sums the joint
  hist's rows (75 sums for the first pass, transposed for the second), calls
  `AutoMaskSegment1(75, sums, &segments)` to find the populated
  intervals (each carrying a weight), and derives per interval a
  threshold `trunc(weight * s8)` - 0.9945 for the inner pass, 0.75
  for the outer - then walks the interval's sums to place the edges.
  **The walk (decoded)**: an interval is skipped when the threshold
  is 0 or the interval is degenerate. The walk sweeps the interval's
  bins left to right, accumulating the sums until the running total
  reaches the threshold (a two-bin warm-up offset and a second,
  backward drain pass - `remaining = accumulated - sums[i]` while
  `remaining >= threshold` - refine the exact edge bin; the exact
  off-by-ones still want a runtime probe). Each edge k then makes
  Segment2 SUM THE HIST'S ROWS between consecutive edges into a
  per-zone 128-int accumulator (the row stride is 0x200 bytes in the
  first pass's layout), and the resulting zone row arrays feed the
  later map painting. The edge count per interval is capped at 0x49
  (73) with the zone buffers sized accordingly. The segmentation is
  1D per axis.
- **Segment1's structure (decoded; 0x125c81c)**: the function's
  signature is `Segment1(int n, const int* sums, Segments* out)` and
  its output struct is three parallel int arrays - starts at +4,
  ends at +0xcc, masses at +0x194, 50 slots each, with the interval
  count at +0 (an interval count above 49 logs "Automask trimmed
  due to overflow"). The full law:
  1. Prefix sums (`prefix[i+1] = sums[0..i]`), `total = prefix[n]`,
     `floor = min(total/50, 500)` (the 0x51eb851f magic, shift 36).
  2. The populated range: `first` = the first index with a nonzero
     sum, `last` = the last one. The single work candidate is
     `[first, last+1)`.
  3. The candidate qualifies iff it spans at least 9 bins
     (`end >= start+9`) and its mass (`prefix[end]-prefix[start]`)
     reaches `2*floor`.
  4. A qualifying candidate runs the valley DP (below); if it finds
     a gap (start, end) = (rightStart, leftEnd) around the deepest
     valley, the cut is accepted iff BOTH pieces reach `floor`:
     `prefix[leftEnd]-prefix[first] >= floor` and
     `prefix[last+1]-prefix[rightStart] >= floor` (1x floor, not 2x).
  5. The accepted cut is `mid = (rightStart + leftEnd) / 2` (the
     midpoint of the gap, floor-rounded for non-negative sums) -
     printed as "Cut: %i (zone: %i .. %i)" in debug builds.
  6. The cut positions land in one array that always gets the pair
     `(0, n)` appended and is then SORTED ASCENDING (a selection
     sort), so the bounds 0 and n fall into place. The emission
     loop then produces the intervals `(cuts[0], cuts[1])`,
     `(cuts[1]+1, cuts[2])`, ... - every interval after the first
     starts one bin PAST its cut, so the cut bin itself belongs to
     neither side - each carrying `mass = prefix[end]-prefix[start]`.
  7. THE SCAN IS A RIGHT-FIRST DFS, NOT A SINGLE CANDIDATE (the
     re-read corrects the earlier "at most ONE cut"): the counter
     slot [sp+0x60] and the index slot [sp+0x58] are two DIFFERENT
     cells (the old reading confused them). An accepted cut
     finalizes the left piece in its slot (`lastArr[idx] = cut`),
     parks the right remainder in the NEXT slot
     (`firstArr[counter] = cut`, `lastArr[counter] = end`,
     counter+1), and jumps back into the loop head - the next
     candidate is the RIGHT REMAINDER. A FAILING candidate
     decrements the index instead, so the DFS BACKTRACKS INTO THE
     LEFT PIECE - both sides of every cut are re-examined with the
     same guards, and **Segment1 bisects recursively: any number of
     cuts (capped at 49 by the trim)**. The acceptance order is
     right-first preorder; the final assembly sorts, so the order
     only matters for the trim. A non-cutting call still yields
     the single interval `(0, n)` with the full mass. The port's
     `segmentIntervals` now carries this law (a right-first DFS
     with both sides re-queued, pinned by the three-cluster
     regression test).
  The valley DP, FULLY DECODED (ported exactly in `valleyChain` +
  the w13 machine, replacing the widest-gap midpoint reduction; the
  measured probe gate planes reproduce): pass A = the running max
  of 3-bin sliding-window sums from the left (a 4-bin warm-up; the
  FIRST bin never leaves the accumulation - from the fifth bin
  the window is sums[first] + sums[i-2..i]). Pass B walks 3-bin
  windows from the right (the warm-up mirrored) and overwrites
  the array with the HYSTERESIS value `hyst[i] =
  min(forwardMax[i], backwardMaxDownTo(i))/3 - 2*sums[i-1]` (the
  0x55555556 division-by-3 magic) for i in [first+1, end); the
  first slot keeps fw[first] (pass B never writes it - the alt
  chain's subtract reads it). Positive at valleys - the bins
  whose LEFT NEIGHBOUR is empty, so the valley hugs the gap's
  RIGHT edge, not the gap's middle - negative on clusters. Pass
  C walks the hysteresis with the seed `A[first] = fw[first],
  B[first] = INT_MIN, bp[first] = tail[first] = first, altAcc =
  fw[first]` and per i (cur = i-1): cand1 = A[cur] + hyst[i] (the
  default: A[i] = cand1, bp[i] = bp[cur], B[i] = B[cur], tail[i]
  = tail[cur]); the alt candidate accumulates altAcc +=
  hyst[i], and once cur-2 >= first it subtracts hyst[cur-2] (the
  hysteresis subtract), winning when >= cand1 (A[i] = altAcc,
  bp[i] = cur-1); then the swap `A[cur] >= B[cur] -> B[i] =
  A[cur], tail[i] = i`. The w13 refinement: state 0 runs the DP
  on the narrowed [w9, w10), state 1 on the left-anchored
  [start, w10), state 2 on the right-anchored [w9, end) (a state
  above 2, or the convergence `w9+3 >= w10`, accepts); after
  each pass, when B[end-1] >= 1 (found - a cut exists) and
  tail[end-1] > w9 and w10 > bp[tail[end-1]-1], the region
  narrows to [max(bp[tail-1], w9), min(tail, w10)] and the state
  resets; the accepted cut = the narrowed region's midpoint
  `(w9+w10)>>1`, the pieces tested against the NARROWED edges
  (`prefix[w10]-prefix[start]` and `prefix[end]-prefix[w9]`,
  both >= floor).
  THE DEGENERATE TAIL (a measured-decode consequence, unverified
  against the original at runtime): the first swap ALWAYS fires
  (`A[first] >= INT_MIN`), so B carries fw[first] forward; on an
  interval whose hysteresis is uniformly negative (a uniform-mass
  cluster) the chain never catches up, the tail stays at
  first+1 and the narrowing pins [first, first+1] - the cut
  lands AT THE INTERVAL'S START, the empty left piece re-queues
  the same interval and the DFS burns the 49-cut budget
  ("Automask trimmed due to overflow." - the warning exists
  precisely for such a runaway). The net effect is benign: the
  zero/negative-width pieces are dropped by the downstream
  chunk walk and the final piece covers the whole interval.
  Real probe histograms (varying masses) never trip it - the
  measured gate planes reproduce exactly; synthetic uniform-mass
  clusters do (pinned by the three-cluster regression test).
- Still open: the softening kernel (fields 8/9 only - the DEFAULT
  field 1300 that brushModeForCursorTool selects has NO softening,
  so the app port does not need it; left decoded-partial on
  purpose). RESOLVED 2026-12-02 (the live-oracle probe over the
  edge stroke's four remaining pairs): the ADJACENT/DIAGONAL-S/P
  ZONE CASE (RB) and the WINDOW-BOUNDS OFF-BY-ONES (both were the
  same artifact class):
  **The row-74 "paintings" are a shared-buffer artefact, not
  painting**: the six per-pair work maps are packed 0x2580 (9600
  = 75x128) bytes apart while each dump reads 0x80+9600, so every
  map's row 74 IS the next buffer's 128-byte header - BY's dump
  tail is byte-identical to RC's dump head, and RC's "row-74
  0x02s" are GM's header bytes at RC's dump time (GM's own pass-1
  dump still shows them 0). The old "all 0 in every probe" was one
  schedule; the plane row 74 keeps whatever the neighbour left -
  never a computed value (the port pins 0; the four new pair
  tests assert rows 0..73).
  **RB (Red-Blue) - the diagonal-adjacent corner, measured end to
  end**: the region hist carries two DIAGONAL cells (87,38)x236 +
  (88,39)x332 against the reference spike (88,39)x16. The y
  walk's chunk is [38,40) (the walk probe's registers: the sweep
  crosses at 40, the drain stops at 38, width 2 - the port's law)
  and the per-window x walk finds [87,89) (the inner probe: cross
  89, base 87 - the port's law). The dumped pass-2 map, however,
  carries the 0x02 fill ONLY over the pass-1 cells [37,40)x[88,89)
  - the five walk-covered diagonal cells ((36,87),(36,88),(37,87),
  (38,87),(39,87)) read 0 at the dump point while the
  paint-rectangle trace shows them painted (rows[37,40) and
  rows[38,41) x[87,89), fill 0x02). The two native measurements
  contradict on exactly those five INTERMEDIATE-state cells; the
  PLANE - the gate's product - is byte-identical either way. The
  port keeps its walk-law intermediates and the parity test pins
  the byte-exact surfaces (the pass-1 zone + the plane; the
  intermediate maps are not byte-compared for RB - the
  `intermediateParity: false` leg).
  **The four remaining pairs pinned** (RC/RG/BG join BY/GM; all
  six pairs' hists + work maps + planes now shipped as fixtures):
  RC = the BY crossing shifted four rows down (chunk [35,42),
  windows [33,36)x87 .. [39,42)x88); RG/BG = the separating pairs
  whose far-colour zones ([29,32) / [28,31) x87) stay flood-
  unmarked (suppress 2) while the reference columns keep 0.
  RESOLVED since: the extraction's
  cone table (it was
  never a kernel table but the `a <= 75` level set of the chamfer
  distance) and the per-dab sample geometry (the rasterized
  coverage->=0.5 footprint, see the pinned bullet above),
  Segment1's traversal structure (the right-first DFS above - the
  old single-cut reading was wrong), the valley DP (the exact
  passes above, now ported in `valleyChain`), and the far-apart-
  crossing zone split (the per-window x-Segment1 at 0x125d490,
  now ported in paintPass).
- **The +0xec0c variants 8/9 (the leak decode)**: the LLDB dump of
  the field sweep shows field 8 WIDENS THE REFERENCE - hist2's 16
  samples straddle the edge (4 left-colored cells at x=87) and
  hist1's 568 samples spread over the demosaic transition - while
  field 9 keeps the DEFAULT reference (identical hist2) . Both
  produce the boundary leak (x=63 -> 48 / 41) although their maps
  still read "suppress" at the left-color cells: the leak comes from
  a SOFTENING pass that runs only in these modes (the default's
  x=63 is exactly 0). The DEFAULT field (1300) - the one
  brushModeForCursorTool selects - has NO softening, so the app port
  does not need it.

  **The softening kernel, partially decoded (the constants are
  anchored in the measured rows)**: the pass at 0x126690c (and its
  twin at 0x1266a30, guarded by 0xff instead of the zero test) is a
  MIN-DECAY over two byte buffers - a work buffer memset to 0xff
  (0x1266800..0x1266814) and a skip mask; per pixel it loads the
  skip byte (`[x15, x10]`, storing it unchanged when ZERO), then
  computes `min(center + 12 (capped: values >= 0xf3 contribute 255),
  left + 17, right + 17, below-left + 12)` over the 3-tap-plus-row
  window and stores the minimum (the byte store truncates sums past
  255). The SIMD passes at 0x1266154..0x126618c split a byte map
  into ==0xff and ==0 masks (16 bytes per iteration) - the
  binarization feeding the skip masks. The +12/+17 pair is the 3-4
  CHAMFER SCALED BY 4 (straight 3x4=12, diagonal 4x4~17), and the
  measured leak values decompose exactly into its sums: field 8's
  48 = 4 x 12, field 9's 41 = 2 x 12 + 17 (the reachable sums near
  them are 34/36/41/46/48/51/53). Still open: the buffer roles
  (which is the gate, which the distance field), the pass
  order/count per field, why the leak is exactly one pixel wide
  yet carries a multi-step chamfer value, and the field-8-vs-9
  stencil difference that selects 4x12 over 2x12+17.
- **The union law proven at the map level** (the LLDB dump of the
  `auto-mask-law-dng` sweep, 42 strokes; the dump indices shift by
  one stroke - am-2 = timing, am-7/8 = cross, am-15 = crossflat,
  am-44 = step8500, am-48 = step5000, am-116/117 = field8,
  am-122/123 = field9): the CROSS stroke's hist2 carries BOTH edge
  colors (140 samples: 76 right + 64 left - the re-stamped dab
  chain's footprint), and its six map planes read 0 at BOTH clusters'
  cells - the gate keeps both sides, matching the observed full
  paint. The crossflat stroke's reference is single-colored and
  its maps veto the far color - the offset case's mirror.
- **The sample geometry PINNED (the AutoMaskGetRGB16 arg probe)**:
  the fetch signature is `(x, y, w, h, buffer, stride)` with the
  stride = w * 6 bytes (the interleaved RGB16); BuildHist fetches
  the STROKE's padded bbox ONCE per variant (the observed boxes:
  the 8x8 at (60,124) for the single reference dab, 88x88 quadrant
  boxes, a 31x31) and histograms the RASTERIZED RE-STAMPED STROKE
  over it: `AutoStroke` rewrites each path sample's BRUSH (the
  re-stamped size), not its positions, and a sample is a pixel whose
  CENTER lies within the dab's coverage->=0.5 radius
  (size/2 - 0.5). The counts this reproduces: the single
  5.33-sized reference dab at the pixel corner (64,128) -> EXACTLY
  the observed 16 (the 4x4 of centers within 2.165); the 28-sized
  region dab -> 560 on the same grid (the native's 568: the
  anti-aliased coverage integral's edge differs by a percent); the
  cross chain -> the capsule footprint. The pixels deduplicate (the
  rasterized union). Implemented as
  `NativeAutoMask.footprintSamples`.

## App Port Status

The Swift-side foundation is in `src/Sources/ImageCore/NativeAutoMask.swift`
(pinned by `src/Tests/ImageCoreTests/NativeAutoMaskTests.swift` and the
byte-exact plane parity tests
`NativeAutoMaskPlaneTests.swift`): the exact quantization, the gate
table and the OR-combine gate, the AutoStroke re-stamp sizes, and the
COMPLETE plane construction (the two passes, the flood, the two
chamfer grids and the band carve-out) - every stage parity-proven
against the shipped binary's own dumped buffers.

The port is WIRED (`COStandardBrushController`): the stroke records
its normalized dab path and the brush's source-pixel diameter; at the
stroke's release (`finishOpenStrokeIfNeeded`, the EndPath analog) the
`autoMaskEnabled` flag routes both draw and erase through
`applyAutoMaskGateIfNeeded` - the re-stamped chains
(`reStampedDabs` at `reStampSize` variant 0/1) sample the image
(`RetouchEngine.autoMaskPlane`, the developed raster scaled to
RGB16) in 4x4 blocks at the dab centers, the six planes segment the
samples, and every touched mask pixel recomposes as
`initial + (stroke - initial) * gate/255` - the suppressed side falls
back to its pre-stroke value exactly like the native's gated
coverage, and a missing raster degrades to the plain stamp (the
native's own `AutoMaskGetRGB16` failure behavior). The behavioral
consequence is pinned by
`testConstructedPlanesReproduceEdgeStrokeGate`: samples alone -
reference = the path point's color, region = the dab footprint -
build planes that keep the reference cluster (255) and suppress the
far color (0). The end-to-end wiring is pinned by
`testAutoMaskGateSuppressesTheFarColorThroughTheControllerStroke`
(`StandardBrushInteractionTests`): a real PNG color edge stroked
through `handleMouseDown`/`handleMouseUp` with `autoMaskEnabled`
keeps the deposit on the reference color and falls back to the
pre-stroke mask on the far color, while the plain control stamp
covers both - the controller's touched-region bounds scale the
source-pixel diameter through the mask's own grid (a plane-width
division left the dab's far pixels outside the suppression loop).

Remaining approximations (all documented in the code): the sample
radius's coverage-integral edge (the center-within-radius law gives
560 samples where the native's integral gives 568 for the 28-sized
dab - a percent-level hist mass difference), the app's mask raster
is normalized (1024 long edge) while the analysis samples the
developed raster, and the plane's sample positions use the
mask-normalized coordinates rather than the native's IC-space
transform.
