# Original Cover Brush Coverage

This is raw drawing coverage, not rendered Clone/Heal pixels. The standalone
tool uses a synthetic 128x96 Gray8 mask with one placed Cover-1/arrow-1 and
an existing solid 8x8 rectangle away from the dab. It does not open a photo
or document and does not call private C++ code.

## Caller Contract

- The original Viewer calls BeginPath at0x100f6bb28/0x100f6bf48 and EndPath
  at0x100f6d1d0. ImageCore exports are0x11d625c and0x11d64f4. The direct
  draw-buffer path reads two 32-bit words from the parameters at0x1250b00.
  For brush modes102/103 it resolves the high word as the runtime arrow ID
  (0x1250b18..0x1250ba8), not the ordinal or a persistent ID.
- AppCoreShared `ImageCoreBrushOperation::main` (0x245a80) builds separate
  signed 32-bit X/Y/time arrays and a 16-byte brush per sample.
  0x245ba0..0x245be4 truncates coordinates and scaled timestamps and copies
  the four brush floats without quantizing them. It calls
  `IC_MaskDrawPath(handle, flags, count, brushes, xs, ys, times, &redraw)`
  at0x245c78. The flags are 3 for a new path and 2 for a continued path
  (0x245c44..0x245c50). The export is at0x11d639c.
- The bounded mode-102 oracle uses the placed arrow's real returned ID,
  parameter words [0, ID], one sample at (80,60) with timestamp100, and
  raw brush values [7,50,100,100]. It only establishes the non-deferred
  branch on this mask. It does not infer all four UI units or the full
  parameter contract for modes2..7 and their image/settings dependencies.

## Frozen Observation

Build and isolate as in `GEOMETRY_NOTES.md`; append `cover-brush` after the
framework path. `cover-brush-golden.ndjson` records the entire 17x17
window in row-major SampleInt coordinates. The tool checks every pixel
outside it and verifies the arrow record is unchanged. Begin/Draw/End
return zero with redraw requested. Exactly 101 pixels change: 9 full
coverage and 92 partial. The two ordered guard placements differ by one
coverage level at 16 pixels; two separate isolated processes reproduced
the ordered pair byte-for-byte. Preserve both captures; do not assume the
dither state restarts with every mask or choose an arbitrary symmetric
average as the original result.

Still to port: recover the brush field units, subpixel stamp/falloff,
spacing and accumulation, dither sequence, time/pressure and continuation
behavior. Then commit the deposited coverage and explicit Vec together in
one Viewer transaction. Do not replace this path with legacy circle
coverage, or treat this fixture as a validation of the repair renderer.
