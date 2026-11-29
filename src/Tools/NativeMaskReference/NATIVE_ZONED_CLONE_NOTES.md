# Original weighted Clone controls

`geometry ... zoned-clone-dng` uses the existing textured synthetic
320x256 RAW input at both guard placements. It saves the single placed
Clone before adding a type-1 arrow, then paints the second arrow with
mode 103 and calls `IC_MaskCoverUpdate`. No Capture One UI or user
document is needed.

The single placed Clone control has no zone map or gain data after
CoverUpdate. Its entire developed frame is identical before and after
that call. This is a validity shortcut for the placed Clone with **no
pending stroke** (`CMaskCover::IsValid` 0x127ba48..0x127ba94), not a rule
against a zone map with one Vec.
Both two-arrow controls contain a ZoneMap, with plain type-1 Vecs
(options 16 and 0) and no gains. The original first-arrow box extends to
the soft edge of the new stroke in both cases: with no previous map,
CoverUpdate bootstraps ownership from the combined drawing before
painting in the last stroke. Even the distant stroke at (276,144) has
cells with both old and new weights. Do not substitute two independent
simple Clone passes or invent a zone for that unzoned control.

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

## Editing

`geometry ... zoned-clone-edits-dng` compares the same two-arrow base
with a source-only move, deletion, and an extension of the first arrow.
It also creates a genuinely empty Clone and draws its first brush stroke.

- A pending mode-103 stroke creates a map even for the first arrow.
  Gray8 and the independent stroke replay use the same geometry as
  Heal's mode 102. First-placement revision seeds for the distant
  append, overlapping append, extension and first stroke are 6, 16,
  20 and 34. The extension reallocates weights without changing Gray8.
- Source placement preserves Gray8 and the map in both modes. The
  committed move sets options [16,16]; mode 1 sets [20,16].
  `zoned-clone-move-golden.ndjson` records base, final and transient ARGB.
  The priority term attenuates the other Clone toward the unshifted
  color without renormalizing its weight. Swift compares the actual
  transient Viewer and released colors to those controls.
- Deleting either arrow retains a weighted map on the survivor.
  Its original bytes are identical before and after CoverUpdate.
  Clear Mask is a separate operation: the original ImageProcessing
  wrapper returns an empty type-1 layer. Swift matches the canonical
  clear bytes and the deleted coverage and weights.

The production transactions use the same atomic drawing/vector/map
publication for Clone and Heal. A .cosessiondb test checks paint, drag
and Delete with a single Undo entry per edit, Redo and reopen.

**The mixed-Vec probe (mixed-vec-dng, decoded)**: the original
ACCEPTS a foreign-type arrow in both directions (a Clone arrow in a
Heal cover and the mirror). The cover keeps its OWN type; the foreign
record carries the requested type with OPTIONS 0 (the cover-typed
arrows' 0x10 belongs to explicit placements). The weighted mode-102
stroke against the foreign arrow SUCCEEDS but paints ONLY the
coverage - the capture carries NO zone map, so the zone composition
does not run for mixed covers at stroke time: the app's raw-only
fallback IS the native semantics, not a placeholder. The fit
(IC_MaskCoverUpdate) then regenerates the zone map over the MIXED
arrow pair. The save is ASYMMETRIC: the mixed HEAL cover's saveMask
fails with status 60 until the fit regenerates the zone map (the
native logs "zone-map arrow count did not match arrow count"), while
the mixed CLONE cover saves immediately. The gains attach to the
HEAL-TYPED arrows regardless of the cover's own type: the mixed
Clone cover caches its gain at the foreign Heal arrow's ordinal
(1), the mixed Heal cover at its own arrow's (0). The captures are
the mixed-*.comask fixtures; NativeMixedVecTests replays the insert
byte-exactly and parses the fitted state. STILL OPEN: the mode-102
dab on a CLONE cover paints its deposit at the probe x+8 (the peak
at (192,156) for the drawPath x=184) with a changed region taller
than the dab footprint (x[176,205] y[136,177]) - the Clone-cover
stroke's coordinate and residue semantics need their own probe (the
Heal-cover replay is already byte-exact). Destination edits, repair
erasing on mixed covers and ordering multiple active repair layers
still require distinct original controls.
