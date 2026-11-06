# Original Cover Clear Mask Reference

`cover-arrows.c` adds the bounded `mutate-pack ... ROOT 0 clear-mask ...`
operation. This is NOT the existing `clear` token (Clear Repair Arrows).
Both accept trusted generated synthetic archives only, not arbitrary files.

## Original Contract

The original inspector calls MOVariant clearMask (AppCoreShared 0x1865d8),
which calls the ImageProcessing `maskByClearingMask:` wrapper (0x4668).
Its native IC_MaskClear (ImageCore 0x11d60ec) takes an input handle and an
output UInt32 pointer; the caller owns a fresh returned handle even if a later
step fails. The raw operation creates an empty drawing, removes all vectors,
and resets CoverType to0. The wrapper restores the prior NONZERO CoverType
at0x46d8..0x4708. Type0 with no remaining vectors omits Cover entirely.

The native clear-copy skips copying CompParam (0x1249890..0x1249898), so the
new root uses initializer defaults (0x12490bc..0x12490cc), the four words
`1, 0x3f800000, 0, 0`. The bounded native nondefault-parameter probes confirm
the reset. Output keeps source dimensions and UUID, has no Map, no vectors and
an empty isolated block pack. Other roots and the original source bytes are
unchanged. This is not a pixel-only emptying operation preserving composition.

The wrapper copies Name userdata then cleans recognized AI metadata. The
two Foundation setter passes remove MaskGenerator then SkinOptions for
AISubject/AIBackground/AISkin only. Opaque data, nonmatching generators and
other properties are preserved. The oracle refuses a JSON intermediate that
Foundation cannot write rather than publishing partial cleanup. See
`metadata.mm` for the independently invoked original ImageProcessing wrapper.

The extended C oracle calls the measured ImageCore exports and reproduces the
wrapper's Foundation policy. It checks exact source identity/coverage/order,
output type/zero coverage/default composition/Name, cleanup and native
save/load/save. The separate `metadata.mm` comparator calls the actual wrapper
and verifies full output archive equality for the bounded positive cases.
No populated analysis, zone or unknown root forms are accepted by this clear
oracle. Limits on synthetic fixture counts and Name size are oracle bounds,
not original application constraints.

## Verification

Artifacts: `/private/tmp/capture-cover-clear.DFZuC7/`.

- `summary.json`:334 process checks,67 actual wrapper byte matches and67 repeat
  matches; types0/1/2/101/102;3x2 and65x70; empty/filled/pattern, finite vectors,
  multi-root selection, nondefault composition and known/opaque Name data.
- Old tokens:16 matching outputs;3 generator hashes unchanged;3 raw Clear
  comparisons separately prove the distinction from restored CoverType.
- `final-source/summary.json`:269 final-source checks,169 matching archives,
  no static analysis diagnostics. Source SHA-256
  `1bed2d8e32a5867cdbc1dd8ba2981befd677822643d3c1b85741d480df4a032c`;
  standalone binary `/private/tmp/capture-native-mask-cover-clear-reference`.
- Parent independently compiled/analyzed and cleared a genuine filled65x70
  type102 root with3 vectors. Reopened all4,550 pixels as zero, same type and
  no vectors. Source unchanged; canonical output355 bytes.
  `/private/tmp/capture-cover-clear-parent.mgFw2a/`.

The interrupted worker's artifacts were checked against the repository source
hash before publication. This checkpoint proves the native operation, not
application menu integration or original repair rendering.
