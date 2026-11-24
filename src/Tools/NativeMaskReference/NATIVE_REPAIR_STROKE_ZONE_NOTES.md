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

The eight `stroke-heal-*.comask` fixtures are first-placement originals
and reproduce byte-for-byte in a second process. The status file records
both guard placements. See `CreateSimpleZoneMap` / `PaintZone` calls in
the pinned `CMaskCover::Update`, offsets 0x127bd98 and 0x127c1a8.
