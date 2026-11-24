# Original weighted Clone controls

`geometry ... zoned-clone-dng` uses the existing textured synthetic
320x256 RAW input at both guard placements. It saves the single placed
Clone before adding a type-1 arrow, then paints the second arrow with
mode 103 and calls `IC_MaskCoverUpdate`. No Capture One UI or user
document is needed.

The single Clone control has no zone map or gain data after CoverUpdate.
Its entire developed frame is identical before and after that call.
Both two-arrow controls contain a ZoneMap, with plain type-1 Vecs
(options 16 and 0) and no gains. The original first-arrow box extends to
the soft edge of the new stroke in both cases: with no previous map,
CoverUpdate bootstraps ownership from the combined drawing before
painting in the last stroke. Even the distant stroke at (276,144) has
cells with both old and new weights. Do not substitute two independent
simple Clone passes or invent a zone for the tested single-Clone case.

The three first-placement archives are bundled in
`ImageCoreTests/Fixtures/NativeCloneArchive`. The four records in
`zoned-clone-dng-golden.ndjson` record x, y, Gray8, then four ARGB
samples: no repair, single before CoverUpdate, single after it, and
two-arrow Clone. The render changes in the weighted overlap at
(177,145) and stays unchanged outside the drawing at (15,15).

`CloneBlend::Run` routes any layer with a zone map to `ApplyZoneMap`
(0x139832c, 0x13983fc). It takes the same ordered slots, weights,
background RGB, and once-applied Gray8 opacity as Heal. The parameter
setup at 0x1393d1c..0x1393da4 only supplies a gain grid for Vec type 2.
The reconstructed Viewer and export use that weighted path for Clone
without requiring a Heal analysis source. DNG tests compare the RGB
change against both captured controls and check that a crop does not
restrict the raw source patch. This checks the repair contribution, not
identical absolute RGB across the two RAW decoders.
