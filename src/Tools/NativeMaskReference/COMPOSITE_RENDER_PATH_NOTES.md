# Compound Coverage In The Native Render Preparation Path

Static native inspection on 2026-10-23. This extends the raw Gray8 contract in
`COMPOSITE_NOTES.md`; it does not establish complete viewer or GPU pixel parity.
No GUI, user document, native oracle, Swift build or test was run for this
inspection. This note makes no application integration or regression-test claim.

## Binary And Evidence Scope

The arm64 slice of the bundled ImageCore binary was checked for LC_UUID
`DFACE8CC-189A-3559-BF5B-A7A652FFCBBB`. All addresses below are image-relative
virtual addresses, not file offsets or ASLR-adjusted process addresses.

Primary evidence:

- `RawDumps/Source/Frameworks/ImageCore/ImageCore_Disassembly.S`.
- `RawDumps/Headers/Frameworks/ImageCore/ImageCore_Symbols.txt`.
- `Capture One.app/Contents/Frameworks/ImageCore.framework/Versions/A/ImageCore`.

The inspected scope is flat type-255 compounds with supported primitive
children, their Gray8 preparation, prepared-mask cache transport, and the host
arguments of `CLKernelLocalAdjustments`. The strongest direct reduction to the
raw contract is the normal branch where the compound's signed active-component
index at `CDrawBuf+0x1f0` is negative. Active-component handling was inspected
separately; it is not a claim of complete interactive-stroke parity.

## Composition Record Is Not Layer Opacity

`IC_MaskCompositionGet` at `0x11dd72c`, specifically
`0x11dd7d0..0x11dd7d8`, copies the 16-byte record from `CDrawBuf+0x1c8`.

| Record field | Record offset | CDrawBuf offset |
| --- | --- | --- |
| enabled Bool byte | +0 | +0x1c8 |
| opaque padding | +1..3 | +0x1c9..0x1cb |
| Float32 opacity | +4 | +0x1cc |
| UInt32 blend mode | +8 | +0x1d0 |
| opaque final word | +12 | +0x1d4 |

The native initializer writes enabled=1, opacity=1 and zero mode/final word at
`0x12490bc..0x12490cc`. This default is not an evaluation-time opacity gate.
`IC_MaskCompositionSet` compares and copies the complete supplied record at
`0x11dd544..0x11dd560`, without normalizing its opacity to 1 on that copy path.
It changes the cache ID and drops cover data at `0x11dd564..0x11dd584`.
Preserving a field and invalidating a cache do not prove that pixels use it.

The separate per-layer settings scalar read at `0x11576c0` comes from the
settings record at per-layer offset `+0x1a1c`, not from `CDrawBuf+0x1cc`.
`SettingsToSettingsEx` scales adjustment parameters at `0x1157728` and subsequent
instructions. This is separate evidence about layer strength, not evidence that
`CompParam.opacity` scales compound coverage. Do not fold component opacity into
`layer.opacity`, or apply layer opacity twice, based on this note.

## Handle To Prepared Gray8 Coverage

| Native stage | Address evidence | Observed behavior |
| --- | --- | --- |
| Settings handle resolution | `0x1157558..0x1157570` | Looks up the handle in the draw-buffer manager and obtains its owned object. |
| Retained settings reference | `0x115768c..0x11576a0` | Stores the `shared_ptr<CDrawBuf>` in the extended settings. |
| Preparation dispatch | `CImgOpMaskPrepare::Run`, `0x1445aec` | The real mask-preparation operation, not the standalone raw oracle. |
| Preparation object access | `0x1445be8..0x1445bf8` | Retrieves the retained draw buffer for the layer. |
| Bounds and pixels | `0x1445c1c`, `0x1445cf4` | Calls `BoundRectScaled`, then `GetRectScaledLocked`. |
| Compound branch selection | `0x124da18..0x124da28` | Tests type255 and the signed active-component index at `+0x1f0`. |
| Normal compound preparation | `0x124dae8..0x124dafc` | A negative active-component index reaches `GetBaseRectLocked`. |
| Unit-scale reduction | `0x124e738..0x124e780` | The near-unit-scale branch tail-calls `GetRectLocked`. |
| Resized reduction | `0x124e4cc..0x124e4e0` | Reads a raw rectangle using `GetRectLocked` before resizing it. |

`CImgOpMaskPrepare::EarlyExit` at `0x144593c` tests the internal preparation
output value 10 at `0x1445940..0x144595c`.
`CTileExecutionManager::RunChainMaskPrepare` sets that value at
`0x1563270..0x1563274`; the chain lookup for `MaskPrepare` is at
`0x15636b0..0x15636c4`. Thus the preparation call above is conditional on its
actual preparation dispatch, not assumed to execute for every output mode.

For the normal branch, the coverage computation therefore reaches the existing
raw compound contract: skip disabled children, copy the first enabled child
irrespective of its mode, and blend later enabled children in order. No enabled
child gives zero coverage. Raw child-enabled reads are at `0x124bb58` and
`0x124c090`; the later-child mode is read at `0x124c098` and supplied to
`BlendBitmap` at `0x124c134`.

Those readers do not apply root or child `CompParam.opacity`. The normal
preparation reduction adds no such multiplication. Root composition parameters
are not an outer coverage multiplier in this traced branch; child enabled and
mode must still be honored. This does not replace upstream layer visibility or
handle-selection rules.

The active-component branch also reads child enabled at `0x124e0ac` and
`0x124e110`, later-child mode at `0x124e118`, and calls `BlendBitmap` at
`0x124e1d4`. The first-enabled-child handling is at
`0x124e1e0..0x124e220`; the active raster's enabled/type checks are at
`0x124de04..0x124de70`. No opacity consumption was identified in that composition
code. This branch includes separate active-path updates and per-child scaled
reads; it is not certified interchangeable with resizing a completed raw raster.

## Prepared Cache To GPU Host Arguments

`RunChainMaskPrepare` copies prepared coverage into its cached buffers at
`0x15640e0..0x15640f4` and `0x1564124..0x156413c`. The latter copy is skipped
for numeric output 12 at `0x15640f8..0x1564100`.

`CTileExecuterGPU::TransferMasks` starts at `0x153ea48`:

- `0x153ed50..0x153ed84` obtains the prepared mask's pixel storage and allocates
  GPU storage.
- `0x153ef84..0x153efd0` configures the pixel transfer's destination, offset and
  source storage.
- `0x153f07c..0x153f0b0` handles the separately resampled mask buffer.
- `0x153f06c..0x153f078` skips that resampled-buffer path for outputs 12 and 26.

This inspected transfer transports prepared pixels, not a compound child graph
or its 16-byte composition records.

`CLKernelLocalAdjustments::Run` starts at `0x12d9948`. Its host arguments include:

| Address | Argument |
| --- | --- |
| `0x12d99c0..0x12d99d0` | GPU mask buffer, argument 5 |
| `0x12d99dc..0x12d99ec` | 64-byte offsets, argument 6 |
| `0x12d99f8..0x12d9a08` | 16-byte `MaskDescription`, argument 7 |
| `0x12d9a14..0x12d9a24` | Float scalar, argument 8 |
| `0x12d9a34..0x12d9a44` | 64-byte adjustment coefficients, argument 9 |

The Brightness caller reaches this method at `0x13740dc`. Its coefficient
construction reads layer settings at `0x137394c..0x1373988`, not the composition
record. The inspected host interface does not send child/root `CompParam`
records to this kernel. This establishes transport and argument provenance, not
a dynamic GPU pixel comparison or a complete audit of all GPU operations.

## Scale And Cover Boundaries

- `rawRaster` is full-resolution Gray8 coverage. At exactly scale 1 the normal
  preparation branch reduces to the raw reader. The native near-unit shortcut
  is selected at `0x124e414..0x124e444`; it is not a universal resize policy.
- At other scales, normal preparation can rasterize a source rectangle and then
  resize it. Bilinear and super-resampling calls occur at `0x124e68c` and
  `0x124e960`. This note does not establish equivalence to the reconstructed
  viewer's interpolation, crop, tile padding, transform or quantization.
- Procedural children retain their effective native gradient seeds; cached Luma
  remains dependent on its stored cache. This inspection does not establish
  load-cache reseeding or developed-guide parity.
- A complete mapping of the names `GetMask` / `GetCover` to numeric output
  branches was not recovered. The numeric 12/26 branches above must not be
  relabeled from their numbers alone.
- `IC_MaskCoverGet` at `0x11d9804` retrieves repair cover type/arrows, including
  `CDrawBuf+0x150` and `+0x158` at `0x11d9904..0x11d9924`; it is not a rendered
  Gray8 mask getter.
- `GPUQueue::UploadCoverData` at `0x11809e8` reads cover data via
  `CDrawBuf+0x170` and labels its allocation `CLONE_GridData` at
  `0x1180a14..0x1180a60`. CloneBlend calls it at `0x1396298` and `0x1396e50`.
  This repair-grid transfer is not the compound mask-coverage transfer above.
- Final shader instructions and original GPU output pixels were not validated.
  Unknown `CompParam+12` meaning, unsupported/nested graphs, complete
  interactive-stroke behavior and all output-mode-specific paths remain outside
  the established result.

## Integration Conclusion

For the normal preparation branch above, `CompositeMask.rawRaster` is a justified
source of compound Gray8 coverage for arbitrary finite root/child composition
opacities supported by the codec. There is no native evidence on this branch for
restricting its use to `opacity == 1`, nor for adding component-opacity blending.
Retain the original composition bytes for structural round trips.

This supports normal viewer coverage integration without a default-opacity-only
gate. It does not make `rawRaster` a geometry-complete rendered texture, prove
all `GetMask`/`GetCover` paths, or certify final GPU/viewer pixel parity even when
all composition opacities are 1. Layer opacity remains separate. The parent owns
verification of integration call sites and documentation of the actual viewer
integration; neither is claimed completed by this evidence-only note.
