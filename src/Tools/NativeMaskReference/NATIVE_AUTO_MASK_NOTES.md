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
- **SegmentMap's structure**: `AutoMaskSegmentMap` (0x125d9d0)
  runs `AutoMaskSegment2` twice - once per map axis (the first with
  threshold float 0x3f7eb852 (~0.9945) and 129 bins, the second with
  0.75 and 2) - then a flood fill over the map with bit-7 marks and
  a 10-iteration cap ("AutoMask: coloring stopped after %i
  iteration(s)"). The Segment2 edge law (how the hist pair defines
  the 0/1/2 cells) is the remaining piece.
- **Segment2's structure** (0x125cf2c): it sums the joint hist's
  rows (75 sums for the first pass, transposed for the second), calls
  `AutoMaskSegment1(75, sums, &segments)` to find the populated
  intervals (each carrying a weight), and derives per interval a
  threshold `trunc(weight * s8)` - 0.9945 for the inner pass, 0.75
  for the outer - then walks the interval's sums to place the edges.
  The segmentation is therefore 1D per axis; Segment1's interval and
  weight law is the remaining disassembly.
- **Segment1's law** (0x125c81c): prefix sums over the axis, then
  the noise floor = `min(total/50, 500)` (2 percent capped; the
  0x51eb851f magic with shift 36), and the populated range splits
  into intervals whose mass must reach twice the floor to qualify
  (for hist1's 568 total the floor is 11, so clusters under 22
  counts drop as noise). The qualifying intervals carry their masses
  as the weights Segment2 thresholds.
- **The +0xec0c variants 8/9 (the leak decode)**: the LLDB dump of
  the field sweep shows field 8 WIDENS THE REFERENCE - hist2's 16
  samples straddle the edge (4 left-colored cells at x=87) and
  hist1's 568 samples spread over the demosaic transition - while
  field 9 keeps the DEFAULT reference (identical hist2) . Both
  produce the boundary leak (x=63 -> 48 / 41) although their maps
  still read "suppress" at the left-color cells: the leak comes from
  a SOFTENING pass that runs only in these modes (the default's
  x=63 is exactly 0). The leak values fit a +12-per-step decay from
  the kept boundary (48 = 4 x 12); the exact kernel (the +12/+17
  min-decay at 0x126690c and the mask passes at 0x126615c) is open.
  The DEFAULT field (1300) - the one brushModeForCursorTool selects -
  has NO softening, so the app port does not need it.
- **The union law proven at the map level** (the LLDB dump of the
  `auto-mask-law-dng` sweep, 42 strokes; the dump indices shift by
  one stroke - am-2 = timing, am-7/8 = cross, am-15 = crossflat,
  am-44 = step8500, am-48 = step5000, am-116/117 = field8,
  am-122/123 = field9): the CROSS stroke's hist2 carries BOTH edge
  colors (140 samples: 76 right + 64 left - the re-stamped dab
  chain's footprint, about 35 spacing-law dabs x 4 samples each),
  and its six map planes read 0 at BOTH clusters' cells - the gate
  keeps both sides, matching the observed full paint. The
  per-dab sample block sits at the dab center's +x+y quadrant (the
  single edge dab's 16 samples all land on its own side); the exact
  2x2-versus-1x4 geometry is open. The crossflat stroke's reference
  is single-colored and its maps veto the far color - the offset
  case's mirror.
- Still open: Segment1's split state machine, the flood fill's mark
  propagation, the map-painting pipeline (the 0x81/0x02 fills, the
  mark strip), the per-dab sample block's exact geometry, and the
  softening kernel (fields 8/9 only).

## App Port Status

The app's layer-mask brush (`COStandardBrushController.stamp`) paints
modes 0/1 only; `BrushSettingsManager.autoMaskEnabled` exists but
never feeds the mode. The port needs:

1. The mode selection: autoMaskEnabled -> mode 2 (draw) / 3 (erase).
2. The gate: at the stroke's release, sample the image at the path
   sample positions (the union), and keep the dab coverage only where
   the pixel color is within the threshold of the sampled set - the
   draw keeps the plain stamp values on the kept side and zeroes the
   rest; the erase subtracts initial*(1-alpha) on the kept side only.
3. The exact metric/threshold: the 128x75 joint histograms above -
   the quantization loop in AutoMaskBuildHist (0x125b990..) and the
   AutoStroke sampling widths are the remaining disassembly.
