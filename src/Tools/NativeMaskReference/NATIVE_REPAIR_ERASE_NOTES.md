# Native repair erasing (reconnaissance + port)

Measured end to end against `repair-erase-dng` and frozen archive pairs;
the storage-layer port is in ImageCore/AppCoreShared with byte-parity
tests in `NativeHealEraseTests`.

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
draw-only. Erasing from a repair layer enters through one of the odd
low modes, with the erase blend subtracting from the Cover's Gray8
drawing. The low modes' parameter contract is partially known
(COVER_BRUSH_NOTES: modes 2..7 with image/settings dependencies); the
airbrush clock is reported absent for mode 102 parameter word 0.

## Measured contract (repair-erase-dng, frozen golden + archive pairs)

`geometry ... repair-erase-dng` brushes single dabs through the odd low
modes onto a freshly built analysed two-arrow Heal (zones + gains,
arrow 1's 32 px dab at (160,144), arrow 2's zone dab at (184,156)).
Six strokes: a partial hole in arrow 1's dab, a stroke covering arrow
2's entire dab, a no-coverage control, and the same partial hole in
modes 1, 5 and 7. `repair-erase-dng-golden.ndjson` is deterministic
across two isolated runs and both guard edges. The frozen
`erase-{partial,full-second,empty}-{base,after}-{0,1}.comask` pairs
(mode 3) are the byte-parity fixtures for the port.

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
5. The erase CLEARS THE CACHED GAINS and leaves the zone map
   untouched. The after-stroke archive shrinks (5702 -> 5542 partial,
   5458 full-second, 5374 empty at edge 0) because EndPath drops the
   Cover subtree's fitted-gain payload, not because zone tiles lose
   attribution: the stored zone map (boxes, tiles, every cell's ids
   and weights) is byte-identical after each erase, including the
   full-dab erase of arrow 2 and the no-coverage stroke. Stale
   ownership under an erased hole is harmless because the drawing
   gates where the repair renders (point 3).
6. updateCover succeeds after every erase (status 0) and re-fits; the
   updated archive carries the re-analysed zones and gains. The re-fit
   renders show the +-1-per-channel analysis jitter already recorded
   for cross-session drift; the erase contract itself is unaffected.

## Decoded erase blend (BlendDither16 branch 1, 0x12482c8..0x1248344)

`BlendBitMapMethod::BlendDither16` selects its inner loop on the blend
mode at 0x124828c (`cmp w3, #1`): blend 1 falls through to
0x12482c8, everything else jumps to the draw loop 0x1248364. Both
loops share the per-tile PRNG seeding (EndPathLocked), the
`first`/`second` 18000/30903 multipliers, the dithered prior
(`prior = old<<8 + (first&127)-63` for 0 < old < 255) and the
saturating intersection (`(prior*d + 128)>>8`, `*257`, `+(>>16)`,
`+0x7f80`). The erase differs in exactly two operations:

- the Q16 deposit is clamped: `d = min(deposit, 0xff00)`,
- the union is subtractive (Porter-Duff destination-out):
  `union = prior - (intersection >> 16)` instead of the draw's
  `prior + deposit - (intersection >> 16)`.

The rounding tail is shared: `rounding = (union-65 <u 0xfe7f) ?
65 + (second&127) : 128`, result `(union + rounding) >> 8` - so the
erased byte floors at zero and the deposit pipeline (stamp, spacing,
opacity target, flow rate) is the draw pipeline unchanged. The
destination-out union can never exceed the prior, so unlike draw the
erase cannot raise a byte.

## Port (storage layer)

- `NativeCoverBrushDab.erasing(from:seed:)` / `applying(..., erasing: true)`
  and `DrawBlend.erase(old:deposit:)` implement the decoded branch; the
  deposit pipeline is shared with draw.
- `NativeMaskArchive.erasingExplicitRepairStroke(for:samples:seed:)`
  publishes drawing + gains invalidation: `replacingCoverVectors` drops
  the fitted gains (measured even when no pixel changes, point 5) and
  `settingDrawingMask` writes the subtracted drawing; Vecs and the
  stored zone map are never touched.
- `NativeCoverArrowTransaction.eraseStroke(samples:seed:)` commits the
  edit as "Erase Repair Stroke".
- `NativeRepairBrushGesture.Target.erasing` routes a finished gesture
  through `eraseStroke`; the arrow selection cannot change on erase.
  The Viewer's cursor-tool surface that picks between drawing and
  erasing is not yet measured and stays a TODO at
  `nativeRepairBrushTarget` (COViewerView).
- `NativeHealEraseTests` proves byte parity against the frozen pairs
  (drawing, Vecs, gains, boxes/tiles, zoned-Heal renderability) plus
  the kernel semantics. The parity seeds (13/115 partial, 30/132
  full-second at edges 0/1) are the native drawing revisions captured
  at BeginPath for those fixture pairs, unique over 0..<256 - the same
  convention as the draw-stroke tests' 1/0/23.

## Still to port

- The Viewer's Draw/Erase brush toggle for a repair layer: which
  cursor-tool state the original distinguishes (the probe used [0,
  arrowID] parameter words like the draw modes; the low-mode parameter
  contract for modes 2..7 is only partially known from
  COVER_BRUSH_NOTES), and how the session's stroke seed/revision is
  surfaced to the gesture.
