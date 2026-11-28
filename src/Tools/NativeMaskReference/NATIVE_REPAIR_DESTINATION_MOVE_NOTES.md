# Native destination motion (Heal arrow placement)

`geometry ... heal-destination-move-dng` measures what
`IC_MaskCoverArrowsSetPlacement` (0x11da9e8) does when an analysed
Heal arrow's destination changes. The fixture is the overlapping
two-arrow Heal from `runMultiHealDNG`: arrow 1 (32,112) -> (160,144)
with a 32 px initial coverage, arrow 2 (id 2) (250,46) -> (184,156) with
a deposited zone dab, both analysed (`updateCover`) so zones and gain
grids are present. Four placements leave from the same base mask:

- move 0: destination -> (168,148), inside arrow 1's coverage;
- move 1: destination -> (255,144), outside every dab;
- move 2: destination -> (160,144), exactly onto arrow 1's destination;
- move 3: the whole arrow translated by (+16,+12): source (266,58),
  destination (200,168) - the sample vector is preserved.

Each placement runs independently as mode 1 (drag/preview) and mode 0
(release/commit), and the commit is re-analysed with `updateCover`
before its render. `heal-destination-move-dng-golden.ndjson` records,
per move: the surviving arrow records, the Gray8 coverage sampled at the
old and new destination centers, the placement/update/render status
codes, and ARGB samples (unmasked base, analysed before, analysed after
the move's update). Two isolated runs produced byte-identical output.

## Measured contract

1. A changed destination is accepted in both modes
   (`previewStatus == 0`, `commitStatus == 0`, distinct handles).
2. The arrow's source does NOT follow: after moving arrow 2's
   destination the records read source (250,46) with the new
   destination. The sample vector changes; only move 3 (both ends
   moved) keeps it.
3. The Gray8 drawing does NOT move. The old destination center still
   samples 255 after the move, and move 1's new destination center
   (255,144) samples 0 - it was never painted.
4. The repair still renders at the painted pixels: at (184,156)
   (arrow 2's old, still-painted dab) the move-0/1/2 renders stay
   healed after the move and re-analysis. Move 1's new destination
   (unpainted) renders unchanged from the unmasked base: the drawing,
   not the arrow destination, decides where the repair appears.
5. `updateCover` succeeds after every move (status 0) and re-fits the
   gain grid when the vector changed: the commit archive differs from
   the base archive at the destination coordinate bits (offsets 543
   and 547, the float mantissa bytes of (184,156) vs the new spot) and
   across the 36 gain cells x 3 bytes at offsets 609..715.
   The zone map boxes are untouched - no other structural bytes
   differ.
6. Move 3 (vector preserved) re-fits to identical gain bytes: its
   commit archive differs from base ONLY at the source bits
   (offsets 535, 539) and destination bits (543, 547). The gain grid
   is a function of the sampled pair, not of the absolute position.
7. The mode-1 preview archive is 5374 bytes against the 5702-byte
   commit: the transient placement does not carry the cached gain
   grid, matching the source-placement preview decode
   (NATIVE_REPAIR_PREVIEW_NOTES.md).

## Consequences for the reconstruction

A destination drag must update the arrow's Vec destination only and
leave the drawing and the zones alone; the visible repair stays painted
where the dabs are, with the source sampling re-anchored by the new
vector. Release commits mode 0 and re-runs the analysis, which refits
the gains. An unpainted destination spot heals nothing.

## Implementation status

The archive layer implements the measured contract. The
`destinationPlacement` edit forwards the selected Vec's existing source
bits; the analysed-cover placement keeps the zone map and clears every
cached gain grid, exactly like the source placement. Verified two ways:

- Live oracle: the cover-arrows `dest0|dest1|dest2` mutate-pack
  operations place the fixed destination pair with the exact existing
  source bits; the Swift edit matches the original's saved pack
  byte-for-byte across all fixture packs, both placement modes, chained
  edits, imported roots and partial storage
  (testOriginalDestinationPlacementKeepsSourceAcrossModesRootsAndPartialStorage).
- Frozen archives: `heal-destination-base/moved/preview-{0,1}.comask`
  (the probe's move 0, both guard edges, modes 0 and 1 captured before
  re-analysis) reproduce through the Swift edit
  (testMovingOnlyAnalysedHealDestinationMatchesNativeInBothModes).

Still open:

- The Clone cover's destination placement (the probe is Heal-only; the
  zoned-clone fixture needs the equivalent probe).
- Out-of-image and clamped destinations (the probe's four moves stay
  in-image).
- The destination drag's transient mode-1 pixel preview renders through
  the shared source-preview pipeline (placingDestination re-anchors the
  sampling shift); its exact pixels are not yet frozen against a native
  mode-1 render of a destination drag.
- The keyboard nudge moves the source handle only; a destination nudge
  has no measured original behavior yet.
