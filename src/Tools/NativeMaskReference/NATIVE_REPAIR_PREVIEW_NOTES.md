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

At unit scale, `CoverGetSourceROIs` computes the selected source box by
translating its padded destination box by the rounded source displacement,
without reflecting or clipping that box (0x125f2f4..0x125f378). For each
other Vec carrying bit 0x04, CloneBlend compares its padded destination to
that source box (0x1393e84..0x1393fc8). If the axis lengths are A and B and
the distance between centers is d, the overlap is:

```text
limit = Float32(A + B) + 1
t = clamp((2*d - limit) / (Float32(max(A,B)) - limit), 0, 1)
axisOverlap = t*t*(3 - 2*t)
priority = min(xOverlap, yOverlap)
```

The sampled cases exercise priority 0, approximately 0.450074 and 1.
Priority mixes that candidate's source RGB toward the destination without
changing its zone weight; full attenuation leaves the destination as the
candidate's color. The selected Vec keeps its normal weight and displacement.
Swift compares the pixel change against the native unmasked control, not
absolute RGB equality across different color pipelines.

The port keeps the immediate-mode input separate from persisted or export
settings. A preview must match the configured layer's mask UUID and the
base frame's source version, RAW grid and crop. It shares the frozen
decoded RAW but uses its own operation chain, so it cannot block the final
render queue or reuse mutable filters. The Viewer retains the committed
image/projection and only displays a temporary replacement. A single worker
coalesces samples and rejects stale results after release, cancellation
or a changed document, layer or viewport.
