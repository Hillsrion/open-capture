# Automatic Heal Source (Mode 101)

`geometry ... heal-auto-source-dng` probes the original's default Heal
brush mode through the public ABI. The golden is
`heal-auto-source-dng-golden.ndjson`; two isolated processes and both
guard placements are byte-identical.

## Mode Selection (main binary)

`-[VariantBrushLayer brushModeForCursorTool:]` (0x101284038) maps the
cursor tool to the BeginPath mode: cursor 45 (Heal) becomes **101 by
default** and 102 when an explicit source flag is set; cursor 46 (Clone)
becomes 103. Mode 101 is therefore the ordinary "paint a Heal without
picking a source" path, not an exotic variant.

`CImgCore::MaskBeginPath` (0x1135730) routes a type-3 repair draw buffer
through `CDeferredStroke::Begin` (0x1248490): with a parameters arrow ID
>= 1 it copies the target Vec's source/destination (modes 102/103); with
ID 0 it defers, storing the mode. `CDrawBuf::BeginPath` (0x1250a6c) only
resolves an arrow ID for modes 102/103 (`mode & ~1 == 0x66`).

## Measured Behavior

A placed single Heal (source (32,24), destination (96,48), 8x8 coverage,
diagonal 320x256 DNG) receives one mode-101 stroke (brush [7,50,100,100],
one sample at the probed destination):

- begin=0, draw=0, end=0, redraw=1: the stroke is accepted.
- **No Vec is created**: GetInfo still reports the one placed arrow with
  its original options 0x10. The coverage deposit is real (101 coverage
  pixels change, the same dithered footprint as the explicit modes).
- `IC_MaskCoverUpdate(handle, image)` afterwards returns 0 and **inserts
  the pending Vec**: count 1 -> 2. The new Vec has runtime id 2,
  options **0x08** (not the 0x10 of explicit placements), the stroke
  point as destination, and an **automatically computed source**:
  - stroke at (200,100) -> source (215,101)
  - stroke at (100,180) -> source (111,180)
  Both results are identical for the bare and pre-analysed cover and at
  both guard placements. Five probed destinations freeze the behavior:
  (200,100)->(215,101), (100,180)->(111,180), (10,10)->(25,10),
  (300,240)->(311,240), (160,128)->(171,128). The offsets differ, so the
  source is content-derived, not a fixed offset.

  The `heal-auto-source-textured-dng` variant runs the identical probe on
  the textured DNG (same five destinations, bare and analysed, both
  guards) and the sources MOVE with the image content:
  (200,100)->(171,98), (100,180)->(65,212), (10,10)->(42,10),
  (300,240)->(288,208), (160,128)->(185,160) - offsets spanning roughly
  -35..+32 on both axes. The automatic source is therefore a real
  texture-driven search, not a geometric rule. Both goldens are
  byte-identical across isolated runs.
- A Save64 while the deferred path is still open fails:
  `CDrawBufManager::saveDrawBuf: path in progress` - the deferred stroke
  closes when `IC_MaskCoverUpdate` resolves it.

## Resolution Chain

`CImgCore::MaskEndPath` (0x1135e88) calls `CDeferredStroke::End`
(0x1248ddc), which frees the temporary buffer and REPLAYS the stored
stroke through `MaskBeginPath` (mode, image rep, parameters and the
settings snapshot cached by BeginPath at drawBuf+0x138/+0x148). With
cached settings, EndPath builds a "Highres image processor" and renders
the analysis image before the resolution; a bare EndPath without
settings completes without a Vec, and the later `IC_MaskCoverUpdate`
resolves the pending stroke instead - both routes are frozen in the
goldens.

## Open Work

The source-search algorithm inside `CMaskCover::Update` (0x127bc28,
the analysis route that resolves the deferred stroke) is not yet traced:
its search window (roughly +/-35 pixels on the probed fixtures), cost
function and tie-breaking remain to be decoded before the Swift port.
The Swift side now commits the mode-101 stroke (the coverage plus the
auto-resolved Vec, options 0x08, as one history item - the app's EndPath
resolves synchronously): `NativeRepairBrushGesture.Target.auto(source:)`
routes through `NativeCoverArrowTransaction.commitAutoStroke` ->
`NativeMaskArchive.paintingExplicitRepairStroke(edit: .autoAppend)`,
`RetouchEngine.autoPickNativeSource` runs the decoded search and inpaint
with the stored zone boxes (the per-arrow ownership, exposed by
`NativeMaskAsset.storedRepairZoneBoxes`) as the sealed rects, and
COViewerView bridges the destination through
`NativeRepairViewportProjection.normalizedImagePoint`/`rawPixel` (now
on `NativeRawCanvasGeometry` itself, so the frame's raw canvas can
bridge without a viewer-sized projection). The Viewer's context-menu
"Auto-Pick Source" re-picks the selected Cover arrow the same way:
`NativeRepairAutoPickInputs.rePick` builds the analysis inputs (the
arrow's own zone box as the neutral full-falloff window, the OTHER
arrows and their boxes as the sealed rects - the original's exact
re-pick window is not decoded), and the move commits through
`NativeCoverArrowSourceSession` as one history item - from BOTH the
Viewer's context menu and the Layers inspector button: the selection
state moved to `AdjustmentToolController.nativeRepairArrowSelection`
(the original's selectedRepairArrowID surface, shared across the
views), and the controller rebuilds the raw-canvas geometry exactly as
the render pipeline does (the raster IS the raw grid; the orientation
comes from the process settings, guarded by the pipeline's own
native-geometry condition). The search and
the inpaint stages are byte-exact. The ERASED-COVER input is now
DECODED (the `heal-auto-erased-dng` and `heal-auto-erased-reload-dng`
probes, NATIVE_AUTO_SOURCE_SEARCH_NOTES): the live cover is the Cover's
DRAWING MASK - the archived Gray8 coverage with the erases'
destination-out subtractions folded in - plus the new stroke's dab. The
reload twin falsified the earlier vec-replay reading: the Save64/Load64
round-trip drops the drawBuf's erase vecs (not serialized in Cover), so
a rect-minus-erase-vec replay would come back refilled, yet the
reloaded cover still shows the hole - the cover follows the archived
drawing, which the reload preserves (the reopened mask's sample reads
0). The port feeds `NativeMaskAsset.raster` and resamples it into the
analysis raster (the decoded generic ResizeSuper kernel; no erase-vec
tracking is needed), and `RetouchAutoSourceTests.
testCoverRasterMatchesErasedProbeCover` +
`testCoverRasterMatchesErasedReloadProbeCover` pin both frozen probe
covers byte-exact (the erase stroke's own seed is unobservable there -
its residue unions never cross a byte boundary - while the new dab's
revision solves to 9 live and 16 after the reload). The MULTI-DAB
stroke footprint is DECODED (`heal-auto-multi-dab-dng` + its offset
variant, NATIVE_AUTO_SOURCE_SEARCH_NOTES): the deferred stroke's
search sees the FULL path - the stroke box is the union of the
per-dab stroke-box laws over the dab list, the mask patch is the full
dab list's zone replay (both frozen patches byte-exact), and the auto
Vec's destination is THE STROKE BOX'S CENTER (the offset variant
falsifies the samples' mean and the dabs' centroid). The port models
it in `RetouchEngine.strokeFootprint`, and the resolution follows the
native's EndPath flow end to end: the Viewer's press starts the
deferred stroke and captures the analysis context, the gesture's
release runs `RetouchEngine.autoPickNativeSource(forStroke:)` on the
committed samples, and `commitAutoStroke` publishes the auto Vec with
the BOX-CENTER destination (the multi-dab cover - the drawing plus the
full dab list's deposits at revision 7 - is frozen byte-exact in
`RetouchAutoSourceTests.testCoverRasterMatchesMultiDabProbeCover`).
Still open: the drawing-revision tracking noted in the search notes.
This file freezes the contract those changes must reproduce.
