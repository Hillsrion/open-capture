# Authoring native Heal zones

`geometry ... heal-stroke-zones-dng` runs only on the synthetic textured
DNG, with explicit arrow IDs and nondelayed mode 102. The capture uses
a 22/25/100/100 dab (size, hardness, opacity, flow) at (184,156)
and adds the second Vec from (250,46) without SetPlacement.

* On the analysed one-arrow layer, Save64 returns 60 both after insertion
  and after EndPath: the two Vecs do not yet match the zone header.
  CoverUpdate reconciles the zone and fits both Vecs. The new Vec
  retains options 0; the existing Vec retains options 16.
* Extending the first Vec with a 9/50/67/100 dab at (178,149) leaves
  **every Gray8 pixel unchanged**. EndPath clears both gain grids, but
  leaves the packed zone unchanged until CoverUpdate. After CoverUpdate,
  the weighted block changes even though the Gray8 drawing and both
  arrow records remain identical.
* On an unanalysed, initially empty layer, the first and second strokes
  can be saved with Gray8 and Vecs alone. CoverUpdate then creates a map.
  The first Vec's box includes some of the second stroke in this case:
  native bootstrapping assigns the combined drawing to the first Vec and
  paints in the last retained stroke. This sequence is not equivalent to
  fitting after every stroke.

The drawing-stage `stroke-heal-*.comask` fixtures are first-placement originals.
The status file records both guard placements. See `CalculateSimpleZoneMap` / `PaintZone` calls in
the pinned `CMaskCover::Update`, offsets 0x127bd98 and 0x127c1a8.

The retained stroke comes from `CDrawBuf::GetPreviousStroke` (0x124fa00).
It draws directly into Gray8, not into the Q8 scratch buffer used for the
committed drawing. Native replay bytes are saved for the append and
extension: (160,132,52,52) and (168,140,20,20), respectively. The drawing
revisions before BeginPath are 8, 12, 20, 23 and 28 on the first placement.
`PaintZone` (0x128a600) compares the replay sum N against the post-EndPath
drawing sum M in each 2x2 quadrant. The new contributor gets
`M * (N / max(M, N, 1))`; the old contributors share the remaining
mass according to their weights. The reducer keeps the three strongest
contributor slots across the four quadrants; normalization assigns the
rounding remainder to the first slot.

The final size-100 hard dab fully covers both previous zones. The original
retains both Vecs with zero BBoxes and gives the new Vec the entire covered
area; no ordinal is compacted. The actual ImageProcessing Clear Mask
wrapper emits the same 355-byte result from all three fitted fixtures with
the `6666...` UUID, retaining type 2 and discarding the drawing, gains and
zone pack. Swift checks the decoded cells and drawing bytes, exact Clear
bytes, shared-root isolation and history across a session reopen.

Swift stores the updated map without the stale gain grids. The renderer
fits against the current image. [Explicit Clone](NATIVE_ZONED_CLONE_NOTES.md)
uses the same mode-103 geometry without gain fitting. Automatic source
mode 101, airbrush and destination edits need their own probes. Per-arrow deletion
has [separate native coverage and topology rules](NATIVE_REPAIR_DELETE_NOTES.md).
