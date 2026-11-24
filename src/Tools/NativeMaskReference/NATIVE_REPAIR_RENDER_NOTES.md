# Original Repair Pixel Route

The CPU arithmetic below is implemented in `NativeSimpleClone` and the
linear-pixel patch operation. The working-buffer tests and the independent
original bitmap captures verify different layers. A Cover getter or output
21 is not an independently usable repaired image.

## Analysis Versus Rendering

- ImageCore's `OutToStr` jump table at0x1ae562e maps destination 21 to
  `potHighresCover` at0x11f3d4c. `IC_MaskCoverUpdate` requests that destination
  from `ProcessHighresImage` (0x11db374..0x11db37c) and forwards the image to
  `CMaskCover::Update` (0x11db3ac..0x11db3b4).
- The developed-RGB chain takes the early conversion exit for destinations
  20 and 21 (0x1530814..0x153081c), before adding `CloneBlend`
  (0x153097c..0x1530984). Output 21 is an analysis input, not repaired pixels.
  `IC_MaskCoverGet` (0x11d9804) returns metadata.
- `CloneBlend::Run` checks the layer's zone-map pointer at+0x28 and the
  64-bit arrow count at+0x08. With no zone map and exactly one arrow, it
  calls `ApplySimple` at0x1398430. The call receives the operation, base and
  output image buffers, prepared Gray8 mask, layer parameters, two point
  references and layer index in x0..x7. A null GPU context branches to CPU
  at0x1396278. Do not construct or call those private objects.

## CPU Working Buffer

- `Run` initializes the output from the unshifted base at0x13982dc. The
  operation uses packed RGB32F (format 4, 12 bytes per pixel); coverage is
  destination-aligned Gray8 (format 12). The shifted source is read from the
  immutable base, not from the modified output (0x1396a88..0x1396a8c).
- 0x1393c80..0x1393c98 subtracts source minus destination at Float32 precision,
  widens the difference to Float64 for the scale multiply, narrows back to
  Float32 and rounds to nearest, ties away from zero. Round the difference, not
  the endpoints. For each axis, at0x13968c4..0x1396928, let `L = dimension - 1`:
  `t = abs(clamp(position + shift, -L, 2*L))`, `sample = min(t, 2*L - t)`.
  This is one bounded reflection without repeating the edge, not a periodic
  mirror or clamp to edge.
- 0x1393ffc..0x139400c reads opacity from the operation's private settings
  at0x1d4c + layer*0xca0 into the per-layer Clone record at+0x10. The CPU skips
  writes for mask byte zero (0x1396898..0x139689c); otherwise it computes
  `k = f32(opacity / 255)`, `a = f32(k * byte)`, `b = f32(1 - a)`, then
  `out = f32(f32(baseDestination * b) + f32(baseSource * a))` per channel
  (0x1396244..0x1396260, 0x1396854..0x1396878). There is no fused multiply-add,
  color conversion or clamp in that blend. The gain grid is populated for
  numeric arrow type 2, not type 1 (0x1393cf0, 0x1393d64..0x1393da4).

The normal RAW chain's prepass selects output 26 (0x1560264), neutralizes
geometry (0x15602c8..0340) and substitutes its linear buffer
(0x1560c54..0c74). The main RAW chain adds CloneBlend at0x1525774..5788,
before Resampling at0x1529d18..2c and downstream exposure/film and output
ICC at0x152b224..b3f8. The resampler derives the working-grid scale at
0x159c33c..3b4; Clone reads it at0x1393830. It is not Viewer zoom or
recipe scaling.

## Original TIFF Control

`ICP_ProcessToBitmap` (0x11c87e8) takes a real processor ID, settings, quality
and destination. Its private path selects output 0 with its final Boolean
false or 11 when true (0x113ac54..0x113ac60), not 21. With an RGB8 source from
`ICIF_CreateFromBitmap`, the function returned status zero but logged
`CTileExecuter::transferDst: missing destination buffers`. A return status and
output allocation alone do not establish a rendered frame.

Use `ICIF_Create(path, NULL)` (0x11c6c30), as in AppCoreShared at0x1b402c..0x1b4030,
with an isolated synthetic TIFF instead. `geometry ... bitmap-control`
generates a 128x96 baseline uncompressed RGB8 TIFF with different left/right
red values, top/bottom green values, and a blue ramp. It checks every output
pixel against the known input and alpha 255, excluding row padding. The
bundled arm64 ImageCore reproduced **all 12,288 pixels** at both guard
placements in format 5 (byte order ARGB). The original geometry and crop-limit
captures remain byte-identical. See `GEOMETRY_NOTES.md` for the build and
isolation command; append `bitmap-control` after the framework path.

## Single-Clone Diagnostic

`geometry ... clone-bitmap` adds Gray8 coverage only over x=92..<100,
y=44..<52 and one Cover type-1, numeric arrow type-1, placed in mode 0 from
(32,48) to (96,48). It checks the returned arrow and all raw coverage bytes
after releasing the source Gray8 bitmap. The drawing, handle and Vec ABIs
are in `COVER_NOTES.md` and `COVER_ARROWS_NOTES.md`. In the public 0x12af0-byte POD,
slot `i` has its UInt32 handle at0x264+i*0xca0 and Float32 opacity at0x268+i*0xca0
(AppCoreShared 0x3f9e94 and 0x402208..0x402214). Defaults zero both fields; use
opacity 1 for a full-strength test. The ImageCore converter writes those
fields into its own private settings at+0x1a18/+0x1a1c (0x1157310..0x1157320).
No layer enable bit or Cover type is required in the public slot. The
sidecar keeps the placed handle alive through processor release; the
public settings borrow it. No Cover/Data or zone objects are supplied.

The diagnostic currently exits nonzero, not a pixel golden: the unmasked
control and mask/arrow validation pass, but the masked TIFF hits
`CImgOpResampling::AcquireMasks: missing mask` followed by
`[RGB32F] not supported by [Copy_RGB]`. It returns status 1 after step 6
(`RunChain`, 0x113adec), even with all intermediate masks held. The two
checks for exactly 64 shifted pixels and an unchanged surround remain the
acceptance criteria, not observations.

## Viewer Job Cross-Check

The original Viewer submits `ICP_BeginPackage` / `ICP_AddBitmapJob` /
`ICP_EndPackage` (AppCoreShared 0x24039c, 0x24cd60, 0x24049c), with an empty
`ICB_Create()` destination (0x19d0b4). The 0x858-byte job POD has the
callback pointer at+0x00 and 64-bit context at+0x08, then 0x838 bytes of
inline bitmap settings at+0x10. Quality, target ID and overlay are 32-bit
fields at+0x848/+0x84c/+0x850; +0x854 is zero in the original caller. The
callback receives event/value/payload/context in x0..x3. The package copies
the settings but borrows the destination (ImageCore 0x151ab40..0x151aba0);
it waits for the executors at0x151ba70/0x151ba7c. Queue acceptance or a zero
`EndPackage` status is not job success.

An isolated probe using this job and an empty destination returned status 0
from `EndPackage` in both cases. The unmasked job sent callback (3, 0) and
matched all 12,288 pixels. The masked job sent (6, 1) and logged the same
step-6 failure. Explicitly calling `IC_MaskCoverUpdate(handle, imageRef)`
(0x11db134) with the real synthetic TIFF also returned 0 without changing the
failure, on both routes. No analysis state was fabricated.

`BitmapJob::Run` calls the same `CImgCore::ProcessToBitmap` at0x151c438.
The `AcquireMasks` warning is not evidence of an invalid public handle:
its branch has a draw buffer and valid scaled bounds, but sees a null
per-layer buffer backing pointer (0x1465d24..0x1465da4). The native preclone
stage uses output 26 and substitutes format-4 RGB32F as the input
(0x1560264, 0x156287c, 0x1560c54..0x1560c74). `Copy_RGB` only accepts
format 3 (0x12df608). The specific chain-selection precondition causing
that mismatch on this TIFF is still unknown. The TIFF control does not
establish Clone parity, nor does the result establish a general original
Viewer bug.

## Rendered RAW Reference

`geometry ... clone-bitmap-dng` uses the same supported type-1 Cover,
type-1 arrow and 8x8 drawing, now with an internally generated 320x256
16-bit RGGB DNG. It contains one uncompressed CFA strip and no preview;
no camera file is required. The RGB TIFF remains a useful negative control,
but the original synchronous DNG path returns actual repaired ARGB8 pixels.
The DNG carries an asymmetric left/right color step to distinguish the
source from an unchanged or reflected destination.

The probe renders no mask, then the same placed mask at opacity 0, 0.5 and
1. It verifies all alpha bytes and all pixels outside the destination,
and freezes all 64 source and destination pixels at each measured opacity
in `clone-bitmap-dng-golden.ndjson`. Two isolated processes matched both
guard placements byte-for-byte.

- All 64 destination pixels change between opacity 0 and 1. At opacity 1
  the shifted source matches within 2 output levels per channel; outside the
  drawing 26 pixels differ by at most 1 level. The opacity-zero layer path
  is itself not identical to the unmasked render (171 different pixels).
- The center RGB triplets at opacity 0, 0.5 and 1 are respectively
  [160,121,145], [139,138,119] and [116,153,88]. The fixture is in encoded
  output space, not the working buffer: do not linearly combine those
  ARGB values or drop the per-layer opacity.
- The diagonal fixture moves the source to (32,24) and keeps the destination
  at (96,48). In top-down output rows, shift (-64,-24) gives a summed
  absolute RGB error of 393 over 64 pixels, versus 2714 with reversed Y.
- This proves the output path for this synthetic single Clone. It does not
  prove the transfer function, tile conversion into working RGB32F,
  soft masks in the original, Heal gain, multiple arrows or GPU parity.

## Analysed Heal Control

`geometry ... heal-bitmap-dng` reuses the diagonal DNG and drawing, with a
type-2 Cover and a numeric type-2 arrow. It renders full opacity before
analysis, then calls public `IC_MaskCoverUpdate` with the real DNG image
file. Every raw Gray8 sample is checked again before the 0/0.5/1 opacity
renders. The two guard placements and two isolated processes produced
identical results in `heal-bitmap-dng-golden.ndjson`.

- Without analysis, all 64 full-opacity destination pixels match the
  diagonal Clone fixture. The analysed opacity-zero patch still matches
  the Clone opacity-zero patch byte-for-byte.
- At full strength, analysis changes 48 of the 64 pixels by up to 29
  encoded levels per channel relative to the unanalysed result, despite
  unchanged source, destination and Gray8 drawing. Outside the drawing,
  compared to the opacity-zero Heal, the largest difference is 4 levels.
- This small drawing generates a ZoneMap, but its public Save64 has no
  `Cover/Data` and a bare reload keeps its pixels. Its pixel delta alone
  does not prove nonidentity gain; zone blending is a separate effect.

`geometry ... heal-gain-dng` instead uses a repeated texture with per-channel
intensity shifts and a 64x64 drawing. Native Save64 now returns a 148-byte
`Cover/Data` for the single arrow. The public bare Load64 (flags 0, no new
analysis) renders without that correction and a second Save64 omits the block.
At (156,140), the ARGB samples are `ff757575`, `ff787d82`, `ff757575`
before analysis, after analysis, and after bare reload. All 4096 pixels of
the drawing differ between the analysed and bare-reloaded frames. The
two guard placements and isolated reproductions are saved in
`heal-gain-dng-golden.ndjson`. Do not assume application document reopen
skips analysis just because this lower-level bare load does.

### Gain Consumption

- `GetTiledCover` at0x127dc8c reads version 1, type 2, positive grid steps,
  origin, node counts and a byte offset to row-major Float32 RGB triplets.
  The captured header is `[1,40,2,32,32,128,112,3,3,40]`.
- The simple path 0x1396a9c..0x1396be0 looks up gain at the **destination**
  canvas pixel (tile origin plus local pixel), multiplied by Float32
  `1/workingScale`. It clamps to `[origin, origin + step * count - 1]`
  before division by step. Floors choose the base node and next indices
  clamp to count-1. The zone path repeats this interpolation at
  0x1397dcc..0x1397f08 and 0x1398044..0x1398178.
- Four separately rounded products are summed in top-left, top-right,
  bottom-left, bottom-right order. Gain multiplies only the shifted source,
  before opacity and unshifted RGB are blended. `NativeHealGainGrid` and
  the working-buffer tests verify this with the captured native block.
  A production Heal still needs zone weights and the RGB16 analysis stage;
  do not treat a missing grid as a faithful Heal render.

### Gain Analysis and Diffusion

- At0x127c33c..0x127c350 `CMaskCover::Update` requires format-3 packed
  RGB16 from output 21 and a Gray8 drawing. This is not the linear RGB32F
  blend buffer. At0x127c504..0x127c6d8 only Vec type 2 is analysed.
  Intersect **occupied 64x64 drawing tile bounds**, the arrow's zone box
  and the image bounds. `CDrawBuf::BoundRectScaled` at0x124d698 calls
  `BoundRect` at0x124a248. A weighted probe with last painted pixel
  (205,177) gives drawing tile bounds [128,256,64,192] and full analysis
  ROI [164,208,136,180] for the second Vec. Using [164,206,136,178]
  incorrectly changes gain from about 1.18 to 0.89: the extra unpainted
  pixels affect local variance before Gray8 weighting.
  The grid starts at that intersection's origin and has
  `ceil(width/32)+1` by `ceil(height/32)+1` nodes. The analysis offset is
  truncation of Float32 `(source + 0.5) - destination` per axis
  (0x127c710..0x127c718), not the blend offset.
- Each node fits without an intercept over the intersection clipped to a
  64x64 window centered on that node (0x127dfac..0x127e010). The original
  uses raw Gray8 for the opacity penalty and the zone-weighted byte
  `(257 * mask * zone + 0x8080) >> 16` for the edge and its four-neighbor
  gradient (0x127f404..0x127f41c, 0x12805e8..0x12808c4).
  The weights combine that edge, the separable triangle around the
  node, a high-opacity penalty and chroma and texture penalties.
  `NativeHealGainAnalysis` now builds a grid from explicit packed RGB16,
  Gray8 drawing, zone weights and the intersected bounds.
- At0x127cbdc..0x127cc68 a total confidence below 0.01 produces no
  model. Otherwise `TiledCoverSolve` at0x1280ba8 solves each log-gain
  channel independently, then `expf` produces the stored gains
  (0x127d080..0x127d1a0). The solver coarsens 2x2 groups when both axes
  are at least 2 and the longest is at least 5. It averages log observations
  but **sums** confidences, repeating the last row/column at odd edges.
  Coarse solutions seed fine nodes by integer division of their indices.
  Jacobi steps sum valid left, up, right and down neighbors in that order.
  Confidence at least 1 pins the observation. Otherwise step to
  `c * observation + ((1-c) / degree) * neighborSum`.
  The original stops when no unpinned node changes by more than 0.001,
  or after `1000 * (cols + rows)` iterations.
- `NativeHealGainDiffusion` reproduces the original Float32 result bits
  for a 2x2 grid, a recursive odd 5x3 grid and a 1x4 strip. The sidecar
  `heal-solve.cpp` calls only the pinned scalar solver with fixed
  synthetic float arrays and a result pointer, not private image objects.
  Build it with `xcrun clang++ -std=c++17 -Wall -Wextra -Werror` and the
  same rpath, ImageCore path and restricted `geometry.sb` wrapper as the
  other probes. Compare stdout with `heal-solve-golden.ndjson`.

#### Node Fit

Use raw byte `M0`, zone-weighted byte `M`, `D = RGB16(destination)`,
`S = RGB16(reflect(destination + analysisOffset))`, and
`delta = S - D`. The scalar path uses Float32 per-pixel products and
Float64 sums (0x127fe9c, 0x12805e8..0x12808c4). Although the diff pass
populates a four-pixel reflected halo (0x127faac..0x127fb74), the boxes
operate on the active ROI only (0x127e800..0x127e9d8). The scalar filter
replicates that ROI's boundary: first accumulate vertical Float32 sums,
then slide horizontally, adding the entering sample before the mean and
subtracting the departing one afterward (0x64b620..0x64b950). Rebuilding
each sum from scratch disagrees by one ULP on the textured oracle;
sampling through the reflected halo disagrees by up to 0.00249 in gain.

```text
edge = max(0, min(M, 245 - M), 4 * (max5(M) - min5(M)) - 4)
spatial = (32 - abs(x - nodeX)) * (32 - abs(y - nodeY))
maskWeight = clamp(1 + (M0 * (1/255) - 0.9) * -9.999998, 0.01, 1)
V = box9x9(sum(delta[c]^2)) - sum(box9x9(delta[c])^2)
A = (1 + sum(D[c]^2))^2
textureWeight = A / (A + (1000 * V)^2)
r[c] = delta[c] / max(1, min(S[c], D[c]))
C = 6.6666665 * sum(r[c]^2) - 2.2222223 * sum(r[c])^2
chromaWeight = 1 / (1 + C^2)
w = ((spatial * edge * Float32(bits: 0x33a47b86)) * maskWeight * chromaWeight) * textureWeight
W = sum(w)
P = Float32(max(0, Float64(Float32(0.01)) - W))
gain[c] = clamp((sum(w * S[c] * D[c]) + P) / (sum(w * S[c]^2) + P), 1/16, 16)
observation[c] = logf(gain[c])  # gain 1 if denominator is not positive
confidence = Float32(min(W, 1))
```

Synthetic tests exercise fit, diffusion and linear blend together,
including distinct RGB ratios, zone selection and insufficient confidence.
More directly, the grid built from the original textured RGB16 buffer
matches **all 27 Float32 gain bits** from the matching native Save64.
It does not establish that the application's RAW decoder yet produces
the same cover-analysis RGB16 colors.

The opt-in `cover-rgb16.cpp` sidecar runs the same output-21 request as
`IC_MaskCoverUpdate` (0x11db364..0x11db37c), retaining the genuine
image buffer until its active format-3 rows are copied unchanged. It
accepts only the dimensions and contiguous result of the fixed synthetic
case. See the standard isolated geometry command above; compile with:

```sh
repo="$(git rev-parse --show-toplevel)"
ref="$repo/src/Tools/NativeMaskReference"
frameworks="$repo/Capture One.app/Contents/Frameworks"
out="$(mktemp -d /private/tmp/capture-heal-rgb16.XXXXXX)"
xcrun clang -std=c11 -Wall -Wextra -Werror -DCAPTURE_COVER_RGB16 \
  -c "$ref/geometry.c" -o "$out/geometry.o"
xcrun clang++ -std=c++17 -Wall -Wextra -Werror \
  "$out/geometry.o" "$ref/cover-rgb16.cpp" -Wl,-rpath,"$frameworks" \
  -o "$out/geometry"
/usr/bin/sandbox-exec -D FRAMEWORKS="$frameworks" -f "$ref/geometry.sb" \
  "$out/geometry" "$frameworks/ImageCore.framework/Versions/A/ImageCore" \
  heal-gain-dng > "$out/gains.ndjson" 2> "$out/original.stderr"
```

The two copies `cover-rgb16-0.rgb` and `cover-rgb16-1.rgb` appear only in
the isolated synthetic runtime directory printed to stderr. Both 491,520
byte buffers (and a separate process) match SHA-256
`4b90b9bb8e1dd5102b2b4d3c5e678a9c07ded92176f94de90384a3fc94a26081`.
`heal-cover-rgb16.deflate` is that exact buffer compressed as raw DEFLATE,
with no header and no row padding.

The input DNG is frozen in `heal-cover-textured.dng.deflate` (164,534
uncompressed bytes, SHA-256
`ffeb8bb8a04d09fc22e86070bde3c0da92de0b6355ea95b3573a2a7ec62eb0c7`).
Given this same RAW, the app's neutral decoder rendered to extended linear
sRGB differs from original output 21 by mean absolute normalized
0.00054/0.00050/0.00079 per channel on a stride-3 interior sample grid.
Across all 27 gain components, 16-bit quantization of that app input
differs by at most 0.00188 in gain, versus 0.01412 for linear P3 and 0.11486
for display-encoded sRGB. The tested adapter reads only the analysis
destination and its independently reflected source rectangle. It supports
the matching DNG basis only; it is not camera ICC/demosaic equality.

### Output-21 Camera Basis

- `ProcessHighresImage` applies reduced camera defaults and sets the
  three WB gains to one at0x113a31c..0x113a32c. The Bayer DNG path uses
  Stage 2 mosaic (0x1cfe7c..0x1cfe90), `BayerC1v2012_1`, then
  `SubtractBlackOffset_RGB32F`, then `BayerC1v2012_2` and
  `BayerC1v2012_3` (0x1521270..0x1521284, 0x1521e48..0x1521f44,
  0x1523b8c..0x1523df8). The black offset in this DNG is 64 in sensor
  units and is not subtracted twice by both SDK and ImageCore.
- `AlignToBayer` and `Convert32fTo16` end this path
  (0x15242b0..0x15245d4), before ICC, film curve, geometry or rendering.
  The converter at0x13c2194 saturates and truncates **already scaled**
  sensor RGB; it neither applies gamma nor multiplies by 65535. The
  reconstructed adapter restores sensor units from normalized floats.
- `heal-gain-profile-dng` changes the matrix and the as-shot neutral of
  the same pixels. The original returns byte-identical output 21 and
  gain data for both, but CIRAWFilter's linear output differs by mean
  absolute normalized 0.07001/0.00075/0.03258. Its `linearSpaceFilter`
  also sees already calibrated colors. Do not infer sensor-space
  provenance merely from a linear color space or a RAW file extension.
  The second fixture `heal-cover-textured-profile.dng.deflate` has
  uncompressed SHA-256
  `067e28978ba6728a8d27c7e188b9e3ec35817dcc05798756cc504778621be897`.

### Single-Arrow Simple Zone

- With no existing map, `CalculateSimpleZoneMap` (0x1294808) allocates
  `ceil(width/4) * ceil(height/4)` blocks and assigns all four half-grid
  samples of a block to ID 10000 if **any** of its 16 drawing bytes is
  nonzero (0x1294948..0x1295048). Empty blocks are background. The bounding
  rectangle contains whole blocks, then analysis intersects with the
  image and drawing.
- `GetZoneMask` (0x1296050) builds a cropped half-resolution Gray8 mask.
  The original zeroes its two-pixel allocation border (0x1296110,
  0x129614c..0x1296194) before filling the interior and resizing ×2
  (0x12963c8). **The resize reads the zero halo; it does not repeat crop
  edges.** Feed the rounded Gray8 result back to the fit, not the render.
- At unit scale, `ApplyZoneMap` uses the IDs from the current block and
  interpolates Float32 weights from the whole map (0x1395414..0x139590c).
  Background contributes the unshifted RGB and the repair ID contributes
  gain-corrected shifted RGB. The original normalizes this sum before
  blending with Gray8 drawing and opacity (0x1397a0c..0x1397a58). Combining
  both coefficients into a single alpha changes Float32 rounding.
- `NativeRepairSimpleZone` matches six native render samples and all 96
  bytes of a cropped mask with an internal hole. Reproduce with the
  `zone` argument to `heal-solve` and compare with
  `heal-zone-golden.ndjson`. Unit-scale zone blending is covered by the
  working-buffer tests. Non-unit zone sampling still needs a separate port.

## Runtime Binding

A single active type-1 Cover/type-1 Vec on a matching full-resolution RAW
grid is now rendered for Viewer and export. Gray8 stays separate from the
legacy adjustment and circle paths. The native patch reads the immutable
source and destination rectangles as linear Float32 RGB, applies the
measured reflection, alpha and opacity, then hands the result to finishing.
For a type-2 Cover/type-2 Vec, the same path reads the saved simple zone
when present and creates it from Gray8 otherwise. It does not reuse a saved
gain grid for rendering: it fits gains from the neutral RAW decode before
app adjustments. It admits only a single-profile Bayer DNG whose metadata
establishes that the linear-sRGB axes coincide with the unit-WB sensor
axes. Rendering applies the gain in that basis before the app's
temperature/tint transform. An insufficient-confidence analysis uses
the original zone blend without photometric gain; analysis readback
failure does not silently fall back to Clone.

Swift tests exercise both Viewer and cropped export with a source outside
the crop, session reopening for both roles, and the profile-mismatched
DNG without a repair. The Heal witness compares the change against
unanalysed Clone, not absolute bitmap equality: the app's display tone
and color pipeline differs. The archived-mask test preserves a deliberately
empty saved zone cell even where the drawing is solid.

For a saved weighted Heal map, each Vec receives a fit from its own
zero-halo analysis mask; original gain data is preserved but not trusted
for rendering. The renderer samples all candidates of the current 4x4 cell
using four half-grid taps, across cell and tile boundaries. Only candidates
in the central cell contribute, in slot order, once per ID. Sampled taps
provide each ID's weight; an ID that exists only in a neighboring cell
does not get a vote. Background contributes the unshifted destination;
each repair reads the original source with its own gain. Normalize the RGB
sum by the included weight sum before applying Gray8 and opacity once
(0x13954c0..0x13959f8 and 0x1397a0c..0x1397f68).

`multi-heal-dng-golden.ndjson` records original unmasked and retouched
ARGB samples, along with Gray8, on the disjoint and overlapping captures.
Swift compares original and recomputed per-Vec gains and the RGB change
against the unmasked control, then checks cache-free reopen and cropped
export. This is not absolute bitmap parity. TODO(native parity): general
camera-space RAW; update zones for destination edits and erasing;
render zoned Clone and mixed/multiple
Cover layers; tile large sparse repair stacks. Proxies do not receive
unscaled repair coordinates. The [original weighted Clone controls](NATIVE_ZONED_CLONE_NOTES.md)
separate that case from the unzoned single-Clone path. Explicit Heal strokes already write the
[measured weighted zones](NATIVE_REPAIR_STROKE_ZONE_NOTES.md).

Mode-1 priority is not a change to the stored cell weights. The original
`SetParameters` path at0x1393dd8..0x1393fc8 uses option bit 0x04 on an
attenuated Vec and the first other Vec without it. It compares the former
destination box with the latter source ROI independently on each axis,
takes the minimum of the two smoothed overlaps, then interpolates that
candidate's corrected RGB toward the unshifted destination **without
removing the candidate's weight**. The immediate mode-1 render, before
the gain fit, is covered by the [source-placement preview oracle](NATIVE_REPAIR_PREVIEW_NOTES.md).
