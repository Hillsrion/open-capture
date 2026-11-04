# Distinct Automask (20) And Computed-Luma (23) Guides

Static original arm64 ImageCore evidence. Addresses below are image-relative;
lines refer to `RawDumps/Source/Frameworks/ImageCore/ImageCore_Disassembly.S`.
This establishes differing chains/cache identities, not original guide pixel
equivalence for any camera or CPU/GPU path. No original GUI was launched.

The jump table at `0x1ae0730` routes outputs 20 and 23 through `0x1139e50`
(line 4566079). Both receive the same outer source-grid, geometry, global
sharpening and builtin-profile-8 overrides. Those shared overrides do **not**
mean that their RGB guides are interchangeable:

| Path | Output 20 | Output 23 |
| --- | --- | --- |
| Color RAW, `0x15298f8` (line 5604384) | Converts 32f to 16 and exits early | Continues resampling/post-resampling |
| Developed RGB, `0x1530814` (line 5611499) | `(output-20)<2` direct conversion | Keeps spot-removal and later stages |
| Mono RAW, `0x152c304` (line 5607077) | Same 20/21 early branch | Keeps later stages |
| Post-resampling, `0x152b174...0x152b410` (line 5605952) | Already exited | Exposure, levels, brightness/contrast, curves and conditional ICC/color stages |
| Output finishing, `0x152b704` (line 5606308) | Already exited | 22/23 exit after ICC-out and normalized RGB16 conversion, before ordinary export finishing |

`ProcessUsingGPU` at `0x156fa00...0x156fa24` (line 5676437) accepts output set
{1,2,22,23,26,27} before its remaining quality/device checks; 20 is excluded.
Both guides use the high-resolution cache array selected at `0x113a528`, but
the cache key includes the output type (`":%i"` at `0x11f30fc...0x11f3110`,
line 4757212). Format table `0x1aff329` sends both to RGB16 format 3; matching
format does not establish matching pixels. Inference: non-neutral tonal/color
settings or repair operations can make the resulting guides differ.

## Reconstruction Boundary

`MaskRefineGuideRenderer.Source` now has an immutable explicit destination,
automask20 (default for existing callers) or computedLuma23. It carries that
destination through render, process parameters, operation-chain selection and
the cache signature. Identical operation lists no longer imply identical cache
identity. Each source continues to own its settings snapshot and lazy RGB16 data.

The guide-23 control policy preserves exposure, brightness/contrast, levels,
curves, repairs, eligible earlier locals and conditional NR. It excludes variant
geometry, global sharpening, global color-editor corrections and screen proofing/
recipe output profiles. A single fixed Adobe RGB RGB16 readback substitutes for
native builtin 8; no ordinary export-finishing path is called. Normal rendering
retains its previous geometry/sharpening/proofing/output-profile behavior. Refine
rejects an explicitly output-23 source before computation/preview publication
(the native rounded-zero no-guide shortcut is retained).

This is a destination/control-flow split, NOT a new claim of native development
pixel parity. The legacy output-20 path still uses the reconstructed development
chain and lacks its native source-dependent early cut; for now the two guide
destinations may produce identical pixels for the same source/settings. Splitting
their immutable ownership/cache identity does not pretend to fix that gap.

The dialog now explicitly requests computedLuma23 and applies the distinct
zero-cover-only current/later exclusion policy; it does not reuse Refine's
unconditional removal of later clone/heal contributions. Original cover roles
are described in `LUMA_SESSION_NOTES.md`.

Still required for original development pixel parity: retain source provenance for
RAW/mono/developed branch cuts, implement native stage placement and compare actual
original guide pixels independently for RAW, developed RGB and mono branches;
retain Apple CFA/calibration/WB, native pyramid, ICC matrix/TRC/rounding and
CPU/GPU parity as explicit gaps until measured. Builtin profile 8's native gamma
563/256 is not asserted bit-identical to the platform Adobe RGB profile.

## Verification

The focused Debug run passes 73 tests, zero failures and the one opt-in genuine
RAW fixture skipped: `/private/tmp/capture-mask-guide-destinations-debug.log`.
All eleven reference tools are configured. Tests cover guide operation policy,
normal geometry/sharpen/proof/output-profile retention, retained development/
repairs/locals/NR, global-color-editor-only suppression, destination cache keys
even for identical operation lists, fixed-profile RGB16/source-grid readback,
separate immutable guide caches and Refine's wrong-destination refusal. Existing
full-resolution/synthetic RAW, Refine session/settings and retouch tests pass.
These are reconstruction policy/ownership tests, not original guide-pixel goldens.
The subsequent complete Debug run passes 1,124 tests and the optimized Release
mask/guide/persistence/history run passes 510, zero failures with only the opt-in
genuine RAW sample skipped in each. Logs and exact scope are recorded in
`NATIVE_ASSET_INTEGRATION_NOTES.md`.
