# Automatic Heal Source Search (SimpleSourceSearch)

The automatic source for a mode-101 Heal stroke is produced by
`P19::MaskCover::SimpleSourceSearch` (0x1281278) inside `CMaskCover::Update`
(0x127bc28, mode 101 only). The function was decoded end to end from
`RawDumps/Source/Frameworks/ImageCore/ImageCore_Disassembly.S` and every stage
below was validated live: an LLDB trace of the shipped binary
(`ComparePatch`, `SearchLayer`, the spiral store, the final reduction)
matches a from-scratch reimplementation on the dumped native buffers to six
significant digits, and the resulting source positions match the frozen
goldens (`heal-auto-source-dng-golden.ndjson`,
`heal-auto-source-textured-dng-golden.ndjson`).

## Inputs (CMaskCover::Update, mode 101)

- `Inpaint(image, buf1, buf2, drawBuf)` fills `buf1` (RGB16, "format 3",
  6 bytes/pixel) with the image where the damaged (covered) area is
  inpainted; `buf2` (Grey8, "format 12", 1 byte/pixel) is scratch.
- `SimpleSourceSearch(stroke, buf1, buf2, zoneMap, drawBuf, &out)`:
  `SStroke` = `{ CImageBuffer* mask; int x, y, w, h; int _; int mode }`
  (verified live: a one-sample stroke at (200,100) carries the bbox
  (192, 92, 16, 16) - the brush stamp extends 8 px around the sample).
- The drawBuf's coverage mask is rasterized into an image-sized Grey8
  buffer via `GetRectScaledLocked(1.0, ...)` ("Get mask").

## CImageBuffer layout (as used here)

- `+0x18` SRegion `{ int x, y, w, h }`, `+0x28` EPixelFormat, `+0x38`
  rowBytes, `+0x40` data pointer, `+0xb8` scale factor (SPyramidLayer).
- `SetFormatEx(w, h, border, fmt, flags)`: content dims at `+0x10/+0x14`
  include `2*border`; region = `(border, border, w, h)`; rowBytes =
  bpp * (w + 2*border) rounded UP to a multiple of `flags` (0x20 = 32
  here; a 16-wide Grey8 buffer therefore has stride 32).
- EPixelFormat: 3 = "RGB16" (bpp 6), 12 = "Grey8" (bpp 1) - names and bpp
  confirmed in `CPixelFormat::GetPixelFormatInfo`.

## Pyramid

`nLevels = clamp(frintx(log2((min(strokeW, strokeH)+1)/16)), 1, 4)`.
Level 0 aliases the inpainted RGB16 image (SetReference); levels 1..3 are
`ICPP_ResizeSuper_16u_C3R` half-size copies with scale factors 2, 4, 8.

**ResizeSuper at scale 0.5, decoded and byte-verified**: the plain 2x2 box
average with round-half-up - `out = (a+b+c+d+2) / 4` per channel (RGB16)
or per sample (Grey8). `resizeSuperHalf(big-rgb) == big-l1-rgb` and
`resizeSuperHalf(big-cover) == big-l1-cover` with 0 mismatched samples.
(An earlier note ruled the 2x2 box out - that was a measurement bug, the
probe script indexed single bytes instead of UInt16 samples.)

**Scale 4 (the second halving), decoded and byte-verified on the huge
probe** (brush size 70 -> a 128x128 stroke, nLevels = 3): the RGB16
layer pyramid CASCADES - level 2 is the half-size copy of level 1
(`resizeHalf(resizeHalf(L0)) == the level-2 layer`, 0 of 15360 samples
mismatch, while a direct 4x4 box of level 0 mismatches 4563+) - but the
cover and the mask patch are resampled DIRECTLY from the full-resolution
buffers at the level's scale, an NxN box with round-half-up
(`(sum + n^2/2) / n^2`): `resize4(cover0) == the level-2 cover` (0 of
5120; the cascade mismatches 145) and
`boxBlur(resize4(rawMask)) == the level-2 patch` (0 of 1024; the cascade
mismatches 142). At scale 2 the direct resample and the cascade agree,
which is why the two-level probe could not separate them.

For the probe brushes (16x16 stroke) nLevels == 1: no downsampling happens
at all, and the search runs entirely at full resolution. The big-brush
probe (48x48 stroke) has nLevels == 2 and validates the full pipeline
below end to end.

**The entry guard (measured on the crop probes)**: the search REFUSES a
mask plane whose dimensions differ from the developed image's. The
`heal-auto-source-crop-dng` (DefaultCropSize 288x232, even) and
`heal-auto-source-odd-dng` (319x251, odd) probes both run the
giant-sized mode-101 stroke through an accepted source - the coverage
plane is CROP-INVARIANT (identical `coverageChanged` to the unit run,
44853 for the (200,100) bare case, so the mask plane stays at the raw
raster grid) while the analysis raster is the crop grid, and the
native's own trace prints `SimpleSourceSearch: mask and image dimension
mismatch` at every Update: no auto arrow is appended (refitCount stays
1 in all 20 cases per probe, goldens frozen). Two consequences: (a) the
port's drawing-vs-raster resample was an invented substitute for this
refusal and is now the measured guard
(`testNativeSearchRefusesAMismatchedDrawingGrid`); (b) an odd-dim RGB16
cascade is UNREACHABLE through this pipeline (a cropped grid never
reaches the search and an inset ActiveArea is rejected at ICIF_Create),
so the odd-dim clamp of `resizeSuperHalf` stays decoded-from-disassembly
with no possible fixture.

## Stage 1: spiral candidates (coarsest level)

Around `(strokeX/scale, strokeY/scale)` with
`minDim = min(strokeW', strokeH')` (dims divided by the coarsest scale):

- 10 rings, radius factor `rf = ring/4 + 0.5`.
- Angular step: 15 deg while `rf < 1`, 0.5 deg while `rf <= 2`, else 1 deg.
- Each ring sweeps 0..360 deg (accumulated in Float32; 0x43B40000 = 360.0).
- Position: `dx = fcvtas(cos * minDim * k * rf)`, same for dy with sin,
  where the sector split and fit (0x12818c0..0x12818f4) are
  `(|sin|*patchW >= |cos|*patchH) ? patchH/(|sin|*minDim)
  : patchW/(|cos|*minDim)` - so a ring traces the patch-aspect rectangle
  with half-extents `(rf*patchW, rf*patchH)` and a square stroke traces
  square rings with `max(|dx|, |dy|) == rf * minDim` (measured: 1917 stored
  candidates for the 16x16 stroke, radii 8..44 px). Transposing patchW and
  patchH in the fit only shows on non-square strokes; the 44x40
  corner-clipped stroke verified it live (all 40 traced ComparePatch
  candidates land exactly on the corrected rings, 40/40 membership, and
  only 4/40 on the transposed law).
- Consecutive duplicates are skipped (dedup against the previous stored
  candidate only).
- The candidate vector starts with capacity 512 (`operator new(0x1800)`,
  12 bytes per `SSearchPosition`) and doubles on growth
  (`0x1281918..0x12819ec`); a store that triggers a growth writes into
  the fresh buffer at `0x1281998` instead of the in-place `stp` at
  `0x1281890`. For the probe stroke the growth stores are candidates
  #513 = (216, 74) and #1025 = (228, 103) - an LLDB breakpoint on
  `0x1281998` shows exactly `GROWSTORE #1 (216,74)` and
  `GROWSTORE #2 (228,103)`, total 1917 = 1915 in-place + 2 growth stores.
  (The first trace watched only `0x1281890` and so under-reported 1915.)
- Candidates outside `[0, layerDim - patchDim]` are kept in the list and
  rejected by the worker (score FLT_MAX).

## Stage 2: ComparePatch (the cost)

`ComparePatch(A = the destination's mask patch (Q), B = the cover's Grey8
mask at the level (P), C = the level's RGB16 image, p1 = the destination
patch top-left (the stroke position clamped so the patch fits), p2 = the
candidate top-left)`.

Setup inside `SearchLayer`: at level 0 the patch Q is the RAW
`SStroke.mask` - no blur at all (verified live: the dumped
`SStroke.mask` at the `SimpleSourceSearch` entry equals the frozen
`mask`/`big-mask` fixtures byte for byte). At the coarser levels Q is
`ResizeSuper(stroke.mask)` at the level scale, then box-blurred
(`ICPP_FilterBox_8u_C1R`, 5x5 kernel / radius 2) on the region inset by 2
(the 2 px border ring stays raw), with truncating division `sum / 25` -
`boxBlurInset5x5(resizeSuperHalf(big-mask)) == big-l1-mask` byte-exactly.
P = `ResizeSuper(drawBufGreyMask)` at the level scale.

Per patch pixel (i, j), with `a = maskPatch[i,j]`,
`b = coverMask[p2 + (i,j)]`:

- If `a != 0 and b != 0`: the pixel is already covered at the candidate;
  it does not join the cost, it only adds `b` to `overlap`.
- Else the cost runs when `(min(a, 252) + 2) & 0xff >= 4` (i.e. a >= 2):
  `u = (255 - min(a, 252))/255`, weight `w = 4*u^2*(1-u^2)`
  (zero at a = 0 and a >= 253, peak 1 at a ~= 74.6 - the stroke's soft
  edge ring after the blur), and for each of the 3 RGB16 channels:
  `d = C16[p1+(i,j),ch] - C16[p2+(i,j),ch]`; accumulate
  `sum_wd += w*d`, `sum_wd2 += w*d^2`, `sw += w` (once per pixel).

Tail (tuning knobs `_DEBUG_TEST3`/`_DEBUG_TEST4`, both 0 in the shipped
app; defaults g = 0.5, clamp byte = -4 & 0xff = 252):

- Reject (FLT_MAX) if `overlap > 255 * pixelCount / 4` (the source must
  not sit on already-retouched pixels) or `sw <= 0`.
- Per channel: `var_c = sum_wd2/sw - (g * sum_wd/sw)^2`; `V = sum(var_c)`.
- `score = V * (1 + K * overlap / pixelCount)` with K = 0x407AFAFC
  (7.8424...).

## Stage 3: pipeline

1. Spiral pass at the coarsest level, initial best
   `{FLT_MAX, patchW'/4, patchH'/4, -1}` (the coarse patch dims), score
   multiplier 1.0.
2. Refinement per level (from coarsest down to level 0): a 4x4 candidate
   grid `{x-1..x+2} x {y-1..y+2}` around the previous best converted to the
   level's coordinates (the position doubles per halving step when moving
   to a finer level); the best's score is reset to FLT_MAX each level
   (positions carry over, the previous winner is not re-evaluated);
   multiplier 1.0.
3. "Look for existing arrows to reuse" (full resolution): each arrow's
   ZONE BBOX is looked up by the arrow index in the zone map (a 16-byte
   entry `{minX, maxX, minY, maxY}`, the union of the stroke bboxes
   recorded in that zone), and the arrow is dropped unless the zone
   overlaps the new stroke's box:
   `minX < strokeRight && maxX > strokeX && minY < strokeBottom &&
   maxY > strokeY` (0x1282158..0x12821bc). The surviving candidate =
   `clampedStrokePos + round(arrow.src - arrow.dst)` (the arrow's
   translation applied to the new stroke), extra = the arrow index,
   multiplier 1/3 (0x3EAA7EFA; `_DEBUG_TEST5` override) - reusing an
   existing source is preferred threefold.
   Live-verified on the big probe: the bare variants carry the zone
   grown with the new stroke (the clone disc bbox union the stroke box)
   and score the arrow; the analysed variants carry the sealed
   clone-only zone (92..100, 44..52), which does not overlap the new
   stroke, and skip it. When the reuse WINS (the corner-clipped bare
   stroke at (300,240) is the one probe case), the stroke attaches to the
   existing arrow and NO new arrow is appended - the golden's refit count
   stays at 1 while the analysed twin's shows the search-found
   (199,161).
4. The final best (in full-res coordinates) becomes a new arrow.

## The new arrow (IC_MaskCoverArrow, 28 bytes)

`{ int 2; int 8; int id; float srcX, srcY, dstX, dstY }` - type 2, options
0x08, the id from `++drawBuf[0x154]`, source center =
`strokeCenter + (best - strokeTopLeft)`, destination center = the stroke
bbox center (a one-sample stroke's center is the sample point). The arrow
is appended and `CDrawBuf::CoverSetArrows` replaces the Cover's arrow
list; `*out` = the new arrow's index. This is exactly the Vec the goldens
freeze: `{"type":2,"options":8,"id":2,"source":[215,101],
"destination":[200,100]}`.

## Live validation

LLDB trace (`/tmp/sss_trace.log` mechanics, reproduced here) on the
`heal-auto-source-dng` probe, stroke (200,100) bare:

- Spiral best `{score=4370.21, (208, 94)}`; refinement best
  `{4257.53, (207, 93)}`; arrow-reuse candidate `(128, 68)` scored
  32925.5 and lost; final `(207, 93)` -> source center (215, 101).
- A from-scratch reimplementation on the buffers dumped at the first
  `ComparePatch` call (A = 16x16 Grey8 stride 32, B = 320x256 Grey8,
  C = 320x256 RGB16 - stored under
  `src/Tests/ImageCoreTests/Fixtures/NativeAutoSource/`) reproduces the
  same scores to six digits and the same final source (215, 101), and
  the spiral candidate count (1917) and first/last positions match. The
  Swift port's candidate sequence is byte-for-byte identical to the
  native's, including the two vector-growth stores.

The two-level pyramid, validated end to end on the `big-dng` fixtures
(the (200,100) bare case, stroke box (176, 76, 48, 48)):

- The raw `SStroke.mask` dumped at the `SimpleSourceSearch` entry (48x48,
  stride 64) equals the frozen `big-mask` byte for byte, and the small
  probe's equals `mask` - so the level-0 `ComparePatch` input is the RAW
  stroke mask. The coarse patch composes as
  `boxBlur(resizeSuper(raw))` == `big-l1-mask` (0 mismatches; the
  unblurred resize mismatches 374, and resizing the blurred patch
  mismatches 374 - the order is resize-then-blur).
- The reimplementation of the full pipeline - spiral at level 1
  (2565 candidates around (88, 38), best {4.62, (112, 38)}), refinement
  at level 1 (best (111, 38)), refinement at level 0 (grid around
  (222, 76), best {1572.98, (221, 76)}), arrow-reuse candidate (112, 52)
  scoring 4410280 after the 1/3 multiplier - picks the source (245, 100),
  exactly the frozen golden. The Swift port
  (`NativeAutoSourceSearchTests.testSearchRunsTheTwoLevelPyramidAndMatchesTheBigGolden`)
  reproduces the same position and score.

## Open work (TODO natively later)

- `P19::MaskCover::Inpaint` is ported and byte-exact
  (`NativeAutoSourceInpaint.swift`,
  `NATIVE_AUTO_SOURCE_INPAINT_NOTES.md`); `RetouchEngine` inpaints the
  covered area before the search, as the native does. The remaining
  Inpaint TODOs (weightBase != 0 combine, the FilterGauss stage, the
  vertical sweep) are listed in its own notes.
- The stroke-mask rasterizer is DECODED: the `SStroke.mask` handed to the
  search is the dab's zone-replay coverage - the ported `DrawPathStroke`
  stamp law (three radii, Q10 falloff LUT, quadratic inside the midpoint /
  cubic outside) quantized as `(weightQ20 * 255) >> 20` per pixel with the
  pixel-corner distance convention, no dither and no tile blending.
  `NativeCoverBrushDab.strokeMaskStamp` reproduces the three frozen probe
  stroke masks byte-exactly (brush sizes 7, 26 and 70, falloff 50,
  opacity and flow 100), and `RetouchEngine` now synthesizes the search's
  stroke patch with it instead of the linear-disc approximation.
- The stroke BOX the search receives is DECODED FROM THE BINARY
  (`CDrawBuf::GetStrokeBBox` + `GetPreviousStroke`) and confirmed by the
  `heal-auto-source-box-sweep` and giant-brush probes. Per axis:
  `lo = floor(c - outer)` (fcvtms), `hi = ceil(c + outer) + 1` (fcvtps +
  1), then the 4-pixel grid quantization `[lo & ~3, (hi + 3) & ~3]`
  (the zone-map grid), then clipped to the image.
  `outer = max(1, (midpoint*5 - core*3) * 0.5)`, `midpoint = size*0.5`,
  `core = falloff * midpoint * 0.01` (falloff 0...100; falloff 50 gives
  `outer = 0.875 * size`; the stroke node stores the falloff negated -
  the `fadd` computes the difference). The `+1` on the max edge was the
  missing piece: the earlier `half = 4*ceil(outer/4)` law fit every
  falloff-50 bbox (the +1 is absorbed by the ceil when ceil(c+outer) is
  not grid-aligned) but failed the giant brush (150 at (200,100):
  bbox (68,0,252,236) - the old law gave h=232) and the unclipped
  planes (26@(5,7): plane [-20,32) x [-16,32) - the old law gave
  y=[-20,32)). `RetouchEngine.strokeBox` implements the corrected law;
  `RetouchAutoSourceTests.testStrokeBoxMatchesNativeSweep` freezes the
  24-case table (15 sweep + big/huge corners + 5 giant + 2 falloff-100);
  the search, the zone union and the inpaint region all use it. The
  sweep's stdout merged with the LLDB-observed bboxes is frozen as
  `heal-auto-source-box-sweep-golden.ndjson` (31 lines, both edges).
- The stroke MASK plane the box windows into is the UNCLIPPED quantized box:
  the dump of every sweep case shows the `SStroke.mask` plane larger than
  the clipped bbox (26@(5,7): plane 52x48, window 32x32 at region (20,16);
  70@(0,0): plane 128x128, window 64x64 at (64,64)), so corner strokes
  exercise the stamp with the dab center at/beyond the window edge. All 30
  dumped windows (15 cases x both guard variants, sizes 3..70, falloff 50)
  are byte-exact against `NativeCoverBrushDab.strokeMaskStamp`; the tiny
  size 3 and the two corner windows are frozen as the
  `boxsweep3/70corner/26corner-rawmask` fixtures
  (`NativeCoverBrushDabTests.testStrokeMaskStampReproducesTheBoxSweepWindows`).
- Multi-level pyramid, FOURTH level DECODED end to end (the
  `heal-auto-source-giant-dng` probe, brush 150, golden frozen): levelCount
  4 fires for min(w,h) >= ~208 (case (100,180): coarsest A = 30x26 =
  ceil(w/8) x ceil(h/8)). The RGB16 layer cascade and the direct
  from-level-0 resample laws extend to level 3, all byte-exact on the
  giant's dumped buffers:
  - The level-3 layer is the third resizeSuperHalf cascade (0/3840).
  - The level-3 cover = resizeSuper(cover0, 8): the INTEGER scale 8 plain
    box (0/1280), resampled from the level-0 GetRectScaledLocked cover
    (dumped via a bp pair around the search's GetRectScaledLocked call -
    the search-entry x2 is Inpaint's Grey8 output, NOT the cover).
  - The level-3 patch = blur5x5(resizeSuper(rawmask, 8)) where 236x208 ->
    30x26 has xRed = 7.8667 - the FIRST non-integer scale in any probe.
    The generic `Resize::Details::Super::Super_C1R_BASE` kernel (the path
    `_ICPP_ResizeSuper_8u_C1R` takes for everything but the dedicated
    scale-2 DownSampleX2) is decoded: a two-pass area resample in
    float32 - the y pass accumulates src*rowWeight into a float temp
    (boundary rows carry the partial-coverage weights), the x pass starts
    each accumulator at the area/2 round-half-up bias and adds
    temp[col] * overlap([col,col+1),[x0,x1)), and the output =
    uint8(fcvtzs(acc * dstW*dstH/(srcW*srcH))). At integer scales the
    weights collapse to 1.0 and the law degenerates to the plain NxN box
    with round-half-up - which is why every earlier fixture (scales 2
    and 4, all integer) validated as the box. `resizeSuper` now
    implements the area law directly (0/780 on the giant's fractional
    level-3 patch, 0/3068 on its level-2 patch).
  - The port reproduces the giant golden's (100,180) pick (177, 156)
    with the destination at the clipped box center (118, 152) - the
    refinements at levels 1 and 0 are fully out of bounds, so the
    position rides the level-3/2 chain with a FLT_MAX score and the
    native still appends the arrow. Frozen as the
    `giantcase2-*` fixtures
    (`testSearchRunsTheFourLevelPyramidAndMatchesTheGiantGolden`).
- The arrow appended for an ALL-OUT-OF-BOUNDS stroke: the native does NOT
  reject the FLT_MAX-seeded best. Two decoded parts:
  - The refinement at each level resets its fallback best to the LEVEL'S
    OWN SEED (patch_w/4, patch_h/4), not the parent position - the
    giant's (200,100) golden lands exactly on the level-0 seed
    (63, 59) -> source (189, 177), which the parent-chain drift would
    miss by (+1, -3). The port's refinement fallback now uses the level
    seed (`NativeAutoSourceSearchTests.testGiantStrokeLandsOnTheLevelZeroSeed`).
  - `RetouchEngine.nativeSearchSource` no longer rejects FLT_MAX-scored
    results: the native appends the arrow, so the app path returns the
    pick (the guard's "not a real pick" comment was wrong).
- The arrow DESTINATION is the clipped stroke BOX CENTER, not the stroke
  point (the giant: (194, 118) for the (200,100) stroke, (162, 128) for
  (160,128), (118, 152) for (100,180) - all box centers; the centered
  big/huge probes coincide, so this was invisible until the giant).
  The three-level pipeline remains validated end to end on the huge probe
  (`heal-auto-source-huge-dng-golden.ndjson`, brush 70: the port
  reproduces the (200,100) bare case's source (132, 100)).
- The other big-probe goldens are now all validated end to end: the
  per-case level-0 ComparePatch buffers (A/B/C) are frozen as the
  `bigcase0..9-*` fixtures and the port reproduces all ten picks,
  including the analysed twins (the sealed zone drops the arrow reuse,
  and (100,180) differs by 1 px between bare and analysed) and the
  corner-clipped (300,240) pair (the bare case reuses the clone arrow
  and appends no new arrow; the analysed twin picks (199,161)).
  The zone-map semantics the caller must supply remain an approximation:
  the port passes the zone grown with the new stroke (the un-analysed
  flow); the sealed-only zone the native hands the search when the Cover
  is already analysed/archived (the analysed twins' zone is the clone
  rect alone) is not reachable in the port's app flow yet. TODO(native
  parity).
- The ARCHIVED VEC COVERAGE reading is CORRECTED: the "sealed rect
  render" was the fixture's degeneracy. The synthetic archive's seeded
  coverage (`squareContains`, radius 4) is the HALF-OPEN box
  [c-r, c+r) per axis - exactly [92,100) x [44,52) around (96,48), the
  same extent as the vec's sealed rect - so the clean probes could not
  separate "the vec renders its rect" from "the cover IS the archived
  drawing mask". The `heal-auto-erased-reload-dng` probe resolves it:
  after a Save64/Load64 round-trip the drawBuf's erase vecs are gone
  (not serialized in Cover), yet the reloaded document's search cover
  still shows the erased hole - the cover follows the ARCHIVED DRAWING
  MASK (which the reload preserves, and whose erased state the
  reopened mask confirms: the sample reads 0), not a replayed vec
  list. The zone map's sealed zone IS still the rect (the analysed
  twins' zone (92,100,44,52)) - the zone and the drawing are separate
  structures that the fixture made identical.
- The GetRectScaledLocked coverage is DECODED, byte-exact over the FULL
  buffers: it is the Cover's DRAWING MASK - the accumulated Gray8
  coverage exactly as the archive stores it, the strokes' deposits and
  the erases' destination-out subtractions all folded in - then the new
  stroke's dab drawn through the standard
  EndPathLocked blend - the Q8
  deposit (target 65280, `((weight >> 8) * 65280) >> 12` per pixel)
  blended per 64x64 tile by `BlendDither16`, row-major from the tile
  top-left, seeded `fmix(drawingRevision, tileX, tileY)` - exactly
  `NativeCoverBrushDab.applying` on the archived coverage (a live
  stroke blends onto the drawing it overlaps; the giant's disc rows
  48..52 sit on the clone rect's 255s). The cover
  disc therefore differs from the stroke mask's zone-replay quantization
  by +1 only in the falloff band (the blend's `65 + (second & 127)`
  rounding picking up the deposit's sub-LSB bits; never -1, never +2).
  The per-tile seeds of every frozen cover were solved by constraint
  scan (each tile's `second_0` is only 16 bits) and invert to the
  stroke's drawing revision: the big probe's ten cases sit at revisions
  5, 17, 27, 39, 49, 61, 71, 82, 92, 104 (monotone, ~10-12 per case -
  the probe script's drawing operations; the analysed twins are re-drawn
  strokes, not the same raster), and the giant's brush-150 (100,180)
  case at revision 27, whose fourteen tiles include two seeds identical
  to the big probe's case-2 tiles (same script, same revision). The
  giant's cover also shows the layer carries only its own drawing (the
  clone rect plus the new stroke; the earlier probe cases' strokes are
  gone - each probe case builds a fresh handle) while the document-wide
  revision counter keeps their history.
  `RetouchEngine.searchCoverRaster` synthesizes the cover this way (the
  drawing mask first, the new stroke's dab last, at its BeginPath
  revision; the sealed-rects form remains as the probe-fixture base and
  the radius route's approximation) and `RetouchAutoSourceTests` freezes
  the FULL
  320x256 buffers byte-exact - the clone rect, the dithered disc and all
  the zeros - against the big probe's bare (200,100) case (revision 5),
  the corner (10,10) case (revision 49) and the giant's (100,180) case
  (revision 27). Remaining approximation: the
  app-side layer model does not track drawing revisions yet (the
  counter's per-operation advance in a live document is not decoded),
  so the parity tests hardcode the probe revisions; and the native runs
  the analysis at the raw grid (the probes' covers are 1:1), while the
  port resamples the drawing into the preview-raster analysis image by
  the decoded generic ResizeSuper kernel.
- The ERASED-COVER behavior is DECODED (`heal-auto-erased-dng` and its
  reload twin `heal-auto-erased-reload-dng`, the geometry.c scenarios:
  a placed Heal analysed, its coverage erased at the same spot with the
  odd mode-3 stroke - brush 12 falloff 100 - then a deferred mode-101
  stroke over the erased area - brush 16 falloff 50 - and the search
  dumped at the resolution; the reload twin inserts a Save64/Load64
  round-trip between the erase and the stroke): the cover carries the
  drawing mask's erased state. The decisive pixels (identical in both
  probes): the rect corner (92,44) = 234 - the new dab's deposit
  blended over the erase's destination-out RESIDUE (255 -> 12 at the
  falloff weight 974/1024), not a rect-refilled 255; and the half-open
  max-edge pixels (100,44), (92,52), (100,52) = 233 - the dab over
  ZERO, confirming the half-open [92,100) x [44,52) seeded coverage.
  The reload twin FALSIFIES the vec-replay reading: the round-trip
  drops the drawBuf's erase vecs (not serialized in Cover), so a
  rect-minus-erase-vec replay would come back REFILLED - yet the
  reloaded cover still shows the hole, byte-identical to the live one.
  The erase stroke's own seed is UNOBSERVABLE in
  the cover (every erase residue union stays clear of a byte boundary,
  so any revision reproduces the buffer); the new dab's tile seed
  solves to drawing revision 9 live, 16 after the reload (the reloaded
  handle's revision counter). Both full 81,920-byte buffers match the
  drawing-mask model byte-exact (`RetouchAutoSourceTests.
  testCoverRasterMatchesErasedProbeCover` and
  `testCoverRasterMatchesErasedReloadProbeCover`, the fixtures
  `heal-erased0-cover` and `heal-erased-reload0-cover`), and both runs
  resolve the auto source [127,48] -> [96,48] on both edges. The port
  feeds `NativeMaskAsset.raster` (the raw-grid archived drawing) and
  resamples it into the analysis raster; no erase-vec tracking is
  needed - the drawing mask already carries the erases.

- The MULTI-DAB STROKE FOOTPRINT is DECODED (`heal-auto-multi-dab-dng`,
  the geometry.c scenario: a placed Heal analysed, then a deferred
  mode-101 stroke with a MULTI-SAMPLE path - brush 16 falloff 50, no
  airbrush rate - resolved by IC_MaskCoverUpdate; two variants, a
  symmetric 4-sample diagonal and an offset path (a short segment then
  a long one) whose asymmetry separates the candidate destination
  laws): the native resolves the deferred stroke at EndPath, AFTER the
  whole path was drawn, so the search sees the FULL stroke, not the
  press dab.
  - The STROKE BOX is the UNION of the per-dab stroke-box laws (the
    [floor(c-outer), ceil(c+outer)+1] footprint with the 4-grid
    quantization) over the DAB LIST - the spacing-law deposits of the
    samples, NOT the samples themselves (the offset variant's last dab
    lands at (124.03,61.09), short of the last sample (126,62); its
    per-dab box's +1 max edge gives the observed x1=140 where the
    sample-extent law would give 144). The symmetric window is
    (80,32,56,44), the offset window (80,32,60,48).
  - The STROKE MASK PATCH (`SStroke.mask`, the search's rawmask input)
    is the zone replay of the FULL dab list over the stroke box: per
    dab in deposit order, per pixel
    `delta = (weightQ20 * (target - current)) >> 20` then
    `current += (delta * rate + 512) >> 10`, each dab's own
    opacity/flow target and rate - the multi-dab accumulation the
    single-dab `strokeMaskStamp` computes in closed form. BOTH frozen
    patches (the 56x44 and the 60x48 windows, stride-64 dumps) match
    the model byte-for-byte (`RetouchAutoSourceTests.
    testStrokeFootprintMatchesMultiDabProbe`, the fixtures
    `heal-multidab0-rawmask` and `heal-multidab1-rawmask`).
  - The AUTO VEC'S DESTINATION is THE STROKE BOX'S CENTER:
    the symmetric path resolves the destination [108,54]
    ((80+56/2, 32+44/2)) and the offset path [110,56]
    ((80+60/2, 32+48/2)), both EXACT. The offset variant falsifies the
    alternatives: the samples' mean is (74,53), the dabs' centroid
    ~(109.9,54.6) (a fraction off), the replay mask's weighted
    centroid ~(110.0,54.6). Both runs resolve the source on the seeded
    diagonal ([163,54] -> [108,54] symmetric, [167,56] -> [110,56]
    offset), the y tracking the box center.
  - The symmetric stroke's COVER is the drawing plus the FULL dab
    list's accumulated Q8 scratch (the per-dab
    `((weight >> 8) * (65280 - current)) >> 12` accumulation, blended
    once per tile through the dithered EndPath blend): the stroke's
    drawing revision is 7 (solved by the four-tile seed scan), and the
    FULL 320x256 buffer matches byte-for-byte (the fixture
    `heal-multidab0-cover`).
  The port models the footprint in `RetouchEngine.strokeFootprint`
  (the dab list, the box union, the mask patch, the box-center
  destination) and the resolution follows the native's EndPath flow:
  the Viewer's press starts the deferred stroke and captures the
  analysis context, the gesture's release runs
  `RetouchEngine.autoPickNativeSource(forStroke:)` on the committed
  samples (the scaled dab list, the footprint's box and patch, the
  drawing-mask cover with the full list's deposits), and the commit
  publishes the auto Vec with the BOX-CENTER destination.
