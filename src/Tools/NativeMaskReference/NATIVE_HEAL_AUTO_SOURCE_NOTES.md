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
  both guard placements. The offsets differ ((+15,+1) vs (+11,0)), so the
  source is content-derived, not a fixed offset; on this fixture it stays
  within the destination's color quadrant (the DNG's left/right and
  top/bottom steps).
- A Save64 while the deferred path is still open fails:
  `CDrawBufManager::saveDrawBuf: path in progress` - the deferred stroke
  closes when `IC_MaskCoverUpdate` resolves it.

## Open Work

The source-search algorithm inside `CMaskCover::Update` (0x127c33c area:
the analysis route that resolves the deferred stroke) is not yet traced:
its search window, cost function and tie-breaking remain to be decoded
before the Swift port. The Swift side also still needs the mode-101
deferred stroke (coverage without a Vec) and the auto-pick after image
analysis, plus the Layers inspector's "Auto-Pick Source" action. This
file freezes the contract those changes must reproduce.
