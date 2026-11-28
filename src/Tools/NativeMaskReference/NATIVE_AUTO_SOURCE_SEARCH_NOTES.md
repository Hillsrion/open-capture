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
For the probe brushes (16x16 stroke) nLevels == 1: no downsampling happens
at all, and the search runs entirely at full resolution.

## Stage 1: spiral candidates (coarsest level)

Around `(strokeX/scale, strokeY/scale)` with
`minDim = min(strokeW', strokeH')` (dims divided by the coarsest scale):

- 10 rings, radius factor `rf = ring/4 + 0.5`.
- Angular step: 15 deg while `rf < 1`, 0.5 deg while `rf <= 2`, else 1 deg.
- Each ring sweeps 0..360 deg (accumulated in Float32; 0x43B40000 = 360.0).
- Position: `dx = fcvtas(cos * minDim * k * rf)`, same for dy with sin,
  where the ellipse fit picks
  `k = (|cos|*patchW >= |sin|*patchH) ? patchH/(|cos|*minDim)
  : patchW/(|sin|*minDim)` - so a square stroke traces square rings with
  `max(|dx|, |dy|) == rf * minDim` (measured: 1917 stored candidates for
  the 16x16 stroke, radii 8..44 px).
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

Setup inside `SearchLayer`: Q = `ResizeSuper(stroke.mask)` at the level
scale, then box-blurred (`ICPP_FilterBox_8u_C1R`, 5x5 kernel / radius 2) on
the region inset by 2 with the 2 px border ring left unblurred; P =
`ResizeSuper(drawBufGreyMask)` at the level scale.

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
   `{FLT_MAX, strokeW/4, strokeH/4, -1}`, score multiplier 1.0.
2. Refinement per level (from coarsest down to level 1): a 4x4 candidate
   grid `{x-1, x, x+1, x+2} x {y-1, y, y+2}` around the previous best
   converted to the level's coordinates; the best's score is reset to
   FLT_MAX each level (positions carry over, the previous winner is not
   re-evaluated); multiplier 1.0.
3. "Look for existing arrows to reuse" (full resolution): for each arrow
   kept by the zone-bbox overlap test, candidate =
   `clampedStrokePos + round(arrow.src - arrow.dst)` (the arrow's
   translation applied to the new stroke), extra = the arrow index,
   multiplier 1/3 (0x3EAA7EFA; `_DEBUG_TEST5` override) - reusing an
   existing source is preferred threefold.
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

## Open work (TODO natively later)

- `P19::MaskCover::Inpaint` is reconnoitered in
  NATIVE_AUTO_SOURCE_INPAINT_NOTES.md (call path, wrapper contract,
  measured stage sequence); the port runs the search on the raw
  pipeline image. The cost ring sits on the (real) pixels around the
  stroke, so the deviation is small, but the interior content differs
  until Inpaint is ported. TODO(native parity).
- Multi-level pyramid (strokes with min(w,h) >= 45): the
  `heal-auto-source-big-dng` probe (brush size 26 -> a 48x48 stroke box,
  nLevels = 2) is frozen: `heal-auto-source-big-dng-golden.ndjson` (the
  deferred arrow resolves to (245,100) for the (200,100) bare case), and
  the first ComparePatch inputs at BOTH levels are dumped under
  `Fixtures/NativeAutoSource/` as `big-rgb` (the level-0 inpainted layer,
  320x256), `big-l1-rgb` (the ResizeSuper output, 160x128),
  `big-l1-mask`/`big-l1-cover` (the level-1 patch/cover),
  `big-mask`/`big-cover` (the level-0 ones). The decode target:
  `Resize::Details::Super_16u_C3R` (0x68c84c) must satisfy
  `resizeSuper(big-rgb) == big-l1-rgb` byte-exactly. Simple candidates
  are ruled out empirically: the 2x2 box average (round or trunc) and the
  1-3-3-1 triangle both mismatch by >77k bytes (maxerr ~192). The kernel
  head (0x68c84c..) computes dst dims as ceil(src*scale) with frintp and
  dispatches on the scale factors; the resampling body is the remaining
  static decode. TODO(native parity).
- The zone-map bbox keep-test for arrow reuse
  (keep if `arrow[0] >= strokeRight || arrow[4] > strokeX` and the same
  for y) is implemented as decoded but has no native fixture exercising
  the reject branch yet.
- The GetRectScaledLocked coverage rasterization includes all Vecs of the
  Cover; the port builds the mask from the layer's own coverage bitmap.
