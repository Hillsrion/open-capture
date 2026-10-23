# Native Luma Range Evidence

The oracle loads only the inspected arm64 ImageCore binary (LC_UUID
`DFACE8CC-189A-3559-BF5B-A7A652FFCBBB`). No application GUI, preferences,
session, catalog or real photo is opened. Inputs are bounded synthetic RGB16
buffers. Outputs are exclusive temporary files.

## Verified Threshold Stage

`CDrawBuf::MaskFromLumaRange` at `0x1257160` clears its destination and computes
256x64 tiles from an RGB16 guide. It writes type `257` and the original 28-byte
parameter record, including opaque trailing padding. `IC_MaskRangeLumaGet`
at `0x11dbe2c` returns exactly that record. Native save writes both `LumaRange`
and the cached drawing Map / Blk; it is not a gradient evaluated from coordinates.

The record is six Float32 values (`start`, `end`, `falloffStart`, `falloffEnd`,
`radius`, `sensitivity`), one inversion Bool byte, then three padding bytes.
Finite crossed/out-of-UI-range handles are not reordered or clamped.

`ComputeMaskFromLuma_REF` (`0x127b574`) and SIMD4 (`0x127af7c`) use exact Float32
RGB weights `0x3a987e08`, `0x3b15aff2`, `0x39e89045`. White maps to luma 255.
Widths greater than 0.1 use slopes +255/(start-falloffStart) and
-255/(falloffEnd-end); all other widths use +2550 and -2550. SIMD inverts
the unquantized value, then converts nearest-even and saturates. REF saturates
and converts nearest-even, then complements the byte. Native dispatch uses REF
on the final tile when fewer than four columns remain. An inverted 127.5 sample
is consequently 128 in SIMD tiles and 127 in the narrow final tile.

`NativeLumaRangeMask.thresholdMask` reproduces this stage independently. Debug
initial verification: 8 tests, 0 skips/failures, including 172 actual original-engine
calls across 1/3/4-column SIMD thresholds, 256x64 tile edges, crossed/narrow
falloffs, inversion, and 65,536 grayscale/chromatic samples. Log:
`/private/tmp/capture-native-luma-first.log`.

Build the isolated oracle from the repository root:

```sh
clang++ -std=c++17 -ffp-contract=off -Wall -Wextra -Werror \
  src/Tools/NativeMaskReference/luma.cpp \
  -Wl,-rpath,"$PWD/Capture One.app/Contents/Frameworks" \
  -o /private/tmp/capture-native-luma-reference
CAPTURE_NATIVE_LUMA_REFERENCE=/private/tmp/capture-native-luma-reference \
CAPTURE_NATIVE_IMAGECORE="$PWD/Capture One.app/Contents/Frameworks/ImageCore.framework/Versions/A/ImageCore" \
swift test --package-path src --disable-automatic-resolution --filter NativeLumaRange
```

## Cached Native Assets

`NativeMaskArchive.cachedLumaMask` validates the type-257 record and decodes its
persisted Gray8 Map/Blk without requiring the developed guide. The independent
writer emits the raw `LumaRange` record plus a zero-padded native drawing cache.
An original-engine 392-byte compressed 3x2 golden is frozen in the unit tests.
Metadata-only edits and immutable root copies preserve the exact parameter
padding, cache and old roots. The oracle's `load` mode verifies authored assets
with `IC_MaskLoad64`, `IC_MaskRangeLumaGet` and the real GetRectLocked reader;
`uuid=UUID` selects an exact root in a shared pack (all loaded handles are freed).

Generic `proceduralParameters`, `raster` and drawing mutation APIs intentionally
still refuse type 257, rather than exposing an apparently editable mask whose
source graph cannot be recomputed. Cached coverage is an explicit separate API.
Unknown chunks, non-finite parameters and invalid Bool bytes fail closed.

Focused verification after the codec: 96 tests, 0 skips/failures (including all
15 Luma tests and 46 document persistence tests), with all nine native oracles
configured. Every UInt16 value is tested as gray, pure red, pure green and pure
blue (262,144 pixels), in both inversion modes. The native engine also reloads
independently authored caches at 3x2, 8x8, 65x70 and 259x65, including nonzero
parameter padding, and selects original/copied roots in a shared pack. Log:
`/private/tmp/capture-native-luma-cached-final-focused.log`.

Cached-asset baseline (before FeatherFast/full compute), with all nine oracles:
1,027 tests, 1 opt-in genuine-RAW fixture skip, 0 failures (297.588s).
The skip requires `CAPTURE_FULL_RESOLUTION_RAW_TEST_IMAGE`; no substitute RAW
sample or user photograph was invented/opened. Log:
`/private/tmp/capture-native-luma-full-debug.log`.

Same baseline, optimized Release with the nine oracles: 413 focused
mask/guide/history/persistence tests, 1 identical genuine-RAW skip, 0 failures
(123.406s). This includes all 15 Luma tests, original pixel comparisons and
native reloading of authored/copied caches. Log:
`/private/tmp/capture-native-luma-focused-release.log`.

## Verified Developed-Guide Raster Pipeline

`NativeLumaRangeMask.computedMask` now reconstructs all raster steps AFTER
`IC_MaskRangeLumaCompute` obtains its developed full-resolution RGB16 guide.
The oracle's new `compute` mode executes the original threshold, copies,
FeatherFast and drawing Refine methods, then restores type 257 and raw
parameters with the original SetMaskType / SetMaskParameters. It does NOT
pretend that a synthetic buffer is an original imageFile / ProcessSettings.

After thresholding, `0x11dc3f0...0x11dc48c` computes Float32
`sigma = radius * ((sensitivity * -0.01 + 1) * 0.1)` and, if sigma > 0.01,
calls `CDrawBuf::FeatherFast` on a copy. Do not replace this with ordinary
`CDrawBuf::Feather`: the initial radius-to-sigma mapping is shared, but Fast
uses a different quantized two-box Gray8 kernel instead of Gaussian/Gray16
convolutions.

`NativeDrawingMaskFeatherFast` now reconstructs the Gray8 stage, verified by
operations.cpp's new `fast ... radius=Float` mode (real manager-owned source
and copy, UUID-gated `copyDrawBufImpl` / `FeatherFast`, no fabricated mutexes).
Its 6 focused Debug tests pass without skips/failures, including native cached
Luma/drawing sources, genuinely sparse masks, 512 tile edges, 1-column/row
images, radii through 375, and nine frozen original 3x2 goldens. Log:
`/private/tmp/capture-native-fast-verified.log`.

`FeatherFast` at `0x12596a0` computes the
same piecewise sigma (`0` below/equal 0.09, `sqrt(radius-0.09)*0.97` below 0.5,
otherwise `radius*0.7+0.3`, each operation Float32). It rounds
`sigma * Float(bitPattern: 0x401cc471)` (sqrt(6)) to an integer halo using FCVTAS
(nearest, ties away). A nonpositive halo copies the source. Its worker at
`0x1263f30` reads one reflected source rectangle with that halo around a full
512x512 tile and calls `ICPP_FilterBox_8u_C1R` twice, with radii
`floor(halo/2)` then `halo-floor(halo/2)` (`0x1264260`, `0x1264324`). Each pass
shrinks the valid region and quantizes to Gray8. The optimized arm64 box stage
uses Float32 reciprocal then truncation (`0x63abfc` / `0x63ae10`), not an integer
division or nearest-even conversion. The independent summed-area integer kernel
retains that normalization and native single-reflection/zero borders. It only
computes in-document outputs with their exact halo; original full-tile padding,
sparse BoundRect scheduling and resulting storage allocation remain separate
publication/performance work, not claimed complete by the raster comparisons.

If radius > 0.01, `0x11dc4c0...0x11dc648` creates another copy: sensitivity
<0.5 calls FeatherFast(radius*1.25); otherwise it invokes `CDrawBuf::Refine`
with radius and epsilon:
`max(32, exp2((sensitivity / -50 + 1) * 6) * 4096 + exp2(-sensitivity) * 1000000)`.
Refine's final Bool is false, unlike the ordinary Refine tool's true sqrt-guide
mode. The independent drawing API now exposes that flag and the native noise
epsilon (squared for coefficient fit); the ordinary 32/true defaults and
existing entry points remain unchanged. The result's type 257 and raw parameters are restored
at `0x11dc55c...0x11dc570`.

Focused developed-guide verification: 10 Debug tests, 0 skips/failures
(47.131s), including 14 frozen original full-pipeline digests, live native
comparisons at the 0.01/0.5 branch boundaries, radii through 300,
sensitivities through 100, raw-guide/variable-epsilon refinement, 1-row/column
guides, scale transitions, 512 tile edges and native reloading of authored
result caches. Log: `/private/tmp/capture-native-luma-compute-verified.log`.
This verifies post-development raster pixels and preserved raw parameters,
not full original RAW/settings development or all hidden cache allocation.

After integrating these stages, the COMPLETE Debug suite passes 1,038 tests,
with 0 failures and the same single opt-in genuine-RAW skip (357.921s). All nine
original-engine reference tools are configured, including legacy ordinary
Feather/Refine, masks, persistence and history checks. Log:
`/private/tmp/capture-native-luma-pipeline-full-debug.log`.

Optimized Release also passes all 424 selected mask/guide/persistence/history
tests with the same nine oracles, 0 failures and the same genuine-RAW opt-in
skip (137.004s). All new FeatherFast and complete-raster Luma tests run in both
configurations, including frozen goldens and live original-engine comparisons.
Log: `/private/tmp/capture-native-luma-pipeline-focused-release.log`.

## Remaining Application Work

The public native operation still needs the original processed full-resolution
guide. The current thumbnail-luminance UI service and guessed box-blur blend
are not equivalent; wire the verified computedMask API rather than treating
threshold-only output or an undeveloped RAW plane as the completed operation.

The caller-side source-mask composition contract is now recovered statically;
see [the attachment/lifecycle evidence](LUMA_RANGE_GRAPH_NOTES.md). The initial
creation path computes a fresh 257 component, then adds/replaces it in a 255
composition. Add/Intersect/Subtract and preview/Apply/Cancel must remain distinct.
Dynamic compound-wrapper verification is still required before wiring the UI.
Preserve the non-destructive compound graph,
immutable native asset/SQL
publication, transaction/history/cancel ownership and live viewer overlay.
Native RAW/developed-guide parity and GUI screenshot validation remain unproven.

Guide discovery for that integration: `IC_MaskRangeLumaCompute` requests output
**23** (`potHighresComputedLumaMask`) at `0x11dc394`, not Refine's output 20.
The real arm64 jump table bytes at `0x1ae0730` route both 20 and 23 to
`0x1139e50` (pyramid and builtin-profile flags enabled, global color-correction
count cleared); both get the common geometry/sharpening/profile-8 overrides.
The distinct output type is nevertheless passed to CJobProperties/cache and
downstream processing. Reusing the existing type-20 guide renderer verbatim
is now known to be incorrect: [destination-specific early exits, post-resampling
stages, GPU eligibility and cache keys differ](LUMA_GUIDE_DESTINATIONS.md).
The existing producer's full reconstructed chain also lacks output 20's native
early cut. It must not be relabeled as faithful type-23 development.

The original resource
`Capture One.app/Contents/Resources/Base.lproj/LocalAdjustmentLumaRangeDialogController.nib/designable.nib`
provides further UI evidence without launching the application: Radius is
0...300 (one fractional digit), Sensitivity 0...100 (zero fractional digits),
both with step 1 / Shift-step 10. Invert Range is a checkbox, not a threshold
reflection button. It also has four editable numeric range/falloff fields, a
progress indicator, Display Mask, Apply and Cancel. Runtime defaults still
require controller evidence; Interface Builder's saved checkbox state is not
proof of the effective opening state. The current SwiftUI Radius 0...50,
threshold-reflection Invert action and inert Cancel remain UI parity gaps.
