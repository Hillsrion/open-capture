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

## Open questions before implementation

- Which odd mode does the original Viewer actually use when the Erase
  brush targets a repair layer (trace the Viewer's BeginPath call site
  with an active Cover), and what parameter words accompany it?
- What does the erase blend do to the Cover's zone map and Vecs: pure
  Gray8 subtraction, zone reattribution like a deletion, or an
  updateCover-triggered refit?
- Does an erase stroke that clears a dab's entire coverage remove the
  arrow (the delete path) or leave an empty-box Vec like the overwrite
  decode?
- Measurement plan: extend the cover-brush oracle with an erase-mode
  beginPath/drawPath/endPath on the analysed two-arrow fixtures,
  freeze the Gray8 + zone archives and rendered pixels per stroke, then
  port the subtraction to the stroke-zone authoring path.
