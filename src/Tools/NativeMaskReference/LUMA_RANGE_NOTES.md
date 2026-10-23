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
verification: 8 tests, 0 skips/failures, including 172 actual original-engine
calls across 1/3/4-column SIMD thresholds, 256x64 tile edges, crossed/narrow
falloffs, inversion, and 65,536 grayscale/chromatic samples. Log:
`/private/tmp/capture-native-luma-first.log`.

Build the isolated oracle from the repository root:

```sh
clang++ -std=c++17 -Wall -Wextra -Werror \
  src/Tools/NativeMaskReference/luma.cpp \
  -Wl,-rpath,"$PWD/Capture One.app/Contents/Frameworks" \
  -o /private/tmp/capture-native-luma-reference
CAPTURE_NATIVE_LUMA_REFERENCE=/private/tmp/capture-native-luma-reference \
CAPTURE_NATIVE_IMAGECORE="$PWD/Capture One.app/Contents/Frameworks/ImageCore.framework/Versions/A/ImageCore" \
swift test --package-path src --disable-automatic-resolution --filter NativeLumaRange
```

## Remaining Full-Operation Work

The threshold stage is NOT the full `IC_MaskRangeLumaCompute` operation. Its
public API needs the original processed full-resolution RGB guide. The current
thumbnail-luminance UI service and its guessed box-blur blending are not native
equivalents. Do not wire the new threshold stage as if it completed that API.

After thresholding, `0x11dc3f0...0x11dc48c` computes Float32
`sigma = radius * ((sensitivity * -0.01 + 1) * 0.1)` and, if sigma > 0.01,
calls `CDrawBuf::FeatherFast` on a copy. This is NOT the already-implemented
ordinary `CDrawBuf::Feather` radius mapping.

If radius > 0.01, `0x11dc4c0...0x11dc648` creates another copy: sensitivity
<0.5 calls FeatherFast(radius*1.25); otherwise it invokes `CDrawBuf::Refine`
with radius and epsilon
`max(32, exp2(sensitivity/-50 + 1)*6 [see below], ...)`.
The exact disassembled expression must be transcribed and tested before use:
`max(32, exp2((sensitivity / -50 + 1) * 6) * 4096 + exp2(-sensitivity) * 1000000)`.
Refine's final Bool is false, unlike the existing ordinary Refine API's true
sqrt-guide mode. Do not reuse the latter without exposing/verifying this mode
and its distinct epsilon. The result's type 257 and raw parameters are restored
at `0x11dc55c...0x11dc570`.

Further required: original ImageProcessing wrapper composition with the source
mask, non-destructive compound representation, immutable native asset/SQL
publication, transaction/history/cancel ownership and live viewer overlay.
Native RAW/developed-guide parity and GUI screenshot validation remain unproven.
