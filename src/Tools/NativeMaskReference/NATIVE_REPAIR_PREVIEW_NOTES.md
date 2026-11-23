# Native source-placement preview

`geometry ... heal-preview-dng` creates a weighted overlapping Heal
mask with the fixed neutral Bayer DNG. The original second source is
(250,46), destination (184,156). It probes a source outside the first
destination (238,46), one partially overlapping (202,144), and one fully
overlapping (160,144). For each point the same starting mask is copied
independently via mode 1 (drag) and mode 0 (release).

`heal-preview-dng-golden.ndjson` records x, y, unmasked ARGB, mode-1
ARGB, mode-0 ARGB, then the two mode results after explicit CoverUpdate.
Two isolated runs and both guard placements reproduced the RGB samples.
`heal-preview-base.comask` is the untouched first-placement starting
mask (UUID 5555...), not the updated image or a manufactured zone.

The just-placed masks no longer have their previous gain grids. Before
CoverUpdate the two modes differ at the earlier arrow where its destination
overlaps the selected source. At raw (160,130) in the full-overlap case,
mode 1 leaves the background `ff92979d`; mode 0 applies the earlier
uncorrected arrow and returns `ff8e8d8d`. At the mixed point (177,145), the
selected arrow still contributes and mode 1 gives `ff6a6e73` instead of
`ff686a6c`. Explicit gain analysis changes the output; it is not part of
the just-placed bitmap reference.

The main Viewer forwards mode 1 and calls `setNeedsDisplay:`
(0x100f12fb4..0x100f12fe4). AppCoreShared's POLocalAdjLayer method
(0x1f8300..0x1f83d8) installs the copy returned by the placement wrapper
without an inline CoverUpdate. The ImageProcessing wrapper at
0xa760..0xa7b4 makes the placement call and wraps the returned handle.
These observations distinguish the immediate drag pixels from a later
render with a freshly fitted gain grid.
