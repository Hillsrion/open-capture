# Native repair erasing (reconnaissance)

Not yet measured end to end; this file records the decoded brush-mode to
blend-mode dispatch that any erase port must build on.

## CDrawBuf::BlendModeFromBrushMode (0x124fd88..0x124fdfc)

`cmp w0, #0x67` (103) at 0x124fd98 rejects brush modes above 103. In
range, a 104-entry byte table at 0x1ae9e1c (`adrp` 0x1ae9000 + 0xe1c)
selects one of three blocks (`adr x11` base 0x124fdc0, entry =
base + byte*4):

- byte 0 -> `mov w8, #0; ret` at 0x124fdc0: **blend 0 (Draw)** for
  modes 0, 2, 4, 6, 101, 102, 103.
- byte 2 -> `mov w0, #1; ret` at 0x124fdc8: **blend 1 (Erase)** for
  modes 1, 3, 5, 7 - the ODD low modes.
- byte 4 -> 0x124fdd0: `ICERROR "CDrawBuf::BlendModeFromBrushMode:
  unknown brush-mode [%i]"` then blend 0, for modes 8..100; the
  `b.hi` sends >103 there too.

So every valid brush family is a draw/erase pair (0/1, 2/3, 4/5, 6/7),
and the repair modes 101 (auto Heal), 102 (Heal), 103 (Clone) are
draw-only. There is NO repair-specific erase mode above 103: erasing
from a repair layer must enter through one of the odd low modes, with
the erase blend subtracting from the Cover's Gray8 drawing.

The low modes' parameter contract is partially known
(COVER_BRUSH_NOTES: modes 2..7 with image/settings dependencies); the
airbrush clock is reported absent for mode 102 parameter word 0.

## Measured contract (repair-erase-dng, frozen golden)

`geometry ... repair-erase-dng` brushes single dabs through the odd low
modes onto a freshly built analysed two-arrow Heal (zones + gains,
arrow 1's 32 px dab at (160,144), arrow 2's zone dab at (184,156)).
Six strokes: a partial hole in arrow 1's dab, a stroke covering arrow
2's entire dab, a no-coverage control, and the same partial hole in
modes 1, 5 and 7. `repair-erase-dng-golden.ndjson` is deterministic
across two isolated runs and both guard edges.

1. All four odd modes (1, 3, 5, 7) erase IDENTICALLY: beginPath,
   drawPath and endPath all succeed with redraw requested. Any of them
   is a valid erase entry; the decoded blend table's byte-2 block is
   one shared path.
2. The erase subtracts from the Gray8 drawing: the partial stroke takes
   (160,144) from 255 to 0 while (184,156) stays 255; the covering
   stroke takes (184,156) to 0; the empty-area stroke changes nothing.
3. The erased area renders as the RAW image: after the erase and
   updateCover, the healed pixel at the erased center equals the
   unmasked base exactly (ff767a7f at (160,144) partial,
   ff83878d at (184,156) full-second). The drawing, not the Vec,
   decides where the repair renders - the same rule the destination
   move measured.
4. The Vecs are bit-unchanged by the erase: both records keep their
   ids, options 0x10, sources and destinations, even when a dab's
   coverage is erased ENTIRELY. A full-coverage erase does not delete
   the arrow - unlike the explicit delete-arrow path.
5. The erase REWRITES the zone map (unlike the placement, which leaves
   it untouched): the after-stroke archive shrinks (5702 -> 5542
   partial, 5458 full-second) because the erased pixels' attribution
   clears out of the compressed zone tiles.
6. updateCover succeeds after every erase (status 0) and re-fits; the
   updated archive (5870 partial / 5706 full-second) carries the
   re-analysed zones and gains. The re-fit renders show the same
   +-1-per-channel analysis jitter already recorded for cross-session
   drift, now also visible between in-process re-analyses of
   different strokes; the erase contract itself is unaffected.

## Still to port

- The erase blend's exact subtraction kernel in the stroke-zone
  authoring path (the existing draw pipeline is Q8 opacity-target
  based; the erase target needs its own blend 1 port).
- The zone reattribution after an erase: whether it is the same
  renormalization the delete path uses, applied per erased pixel.
- The Viewer's Erase brush entry: which odd mode and parameter words
  the original passes for a repair layer (the probe used [0, arrowID]
  like the draw modes; the low-mode parameter contract for modes 2..7
  is only partially known from COVER_BRUSH_NOTES).
