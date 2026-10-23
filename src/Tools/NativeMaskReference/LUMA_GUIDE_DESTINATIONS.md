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

`MaskRefineGuideRenderer` currently applies the full reconstructed development
chain after the common outer overrides. It has no faithful native output-20
early cut, nor a distinct output-23 destination/cache identity. Existing tests
prove source ownership, grid, caching, earlier-local settings and readback, not
the original destination-specific RAW/developed pipeline. The missing cut points
are now explicit in code; silently reusing this producer for Luma would obscure
an existing Refine guide fidelity gap rather than solve it.

Next implementation: share source acquisition/grid/locking and common override
code, but give each immutable guide source an explicit destination. Implement
the proven destination-specific stages before connecting Luma. Compare actual
original guide pixels independently for RAW, developed RGB and mono branches;
retain Apple CFA/calibration/WB, native pyramid, ICC matrix/TRC/rounding and
CPU/GPU parity as explicit gaps until measured. Builtin profile 8's native gamma
563/256 is not asserted bit-identical to the platform Adobe RGB profile.
