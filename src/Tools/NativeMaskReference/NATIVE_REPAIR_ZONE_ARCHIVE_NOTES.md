# Native Heal zone archives

The synthetic `heal-cover-archive-dng` probe in `geometry.c` writes the
following native captures per guard placement. The checked-in captures under
`Tests/ImageCoreTests/Fixtures/NativeHealArchive` are the untouched first
placement. The engine UUID is the same as in `heal-gain-dng-golden.ndjson`.

| Capture | Native operation | Known root(s) | Bytes |
| --- | --- | --- | ---: |
| analysed-heal | UpdateCover with the textured DNG, then Save64 | 3333… | 4918 |
| reopened-heal | Load64 and Save64, without updating Cover | 3333… | 4754 |
| moved-heal | Move only the source from (32,112) to (37,112), mode 0 | 3333… | 4754 |
| preview-heal | Same source move, mode 1 | 3333… | 4754 |
| paired-heal | Chain two separately updated masks, then Save64 | 3333…, 4444… | 9514 |

Mode 1 produces the same archive as mode 0 (checked across two processes and
both guard placements, excluding only the reserved ZoneMap bytes), so the
preview fixture is not checked in separately. Load/save and both source
moves retain the first zone but do not emit its gain grid. A saved gain
grid is not authority for a new render; the original
recomputes it when given the matching image. The pair distinguishes the
root index from the block index and uses a second drawing at (211,92).

* `MaskIndex/ZoneMap` is a sibling of `Cover`. Its `Hdr` has little-endian
  version 2, ID base 10000, tile side 64, two reserved bytes, and a UInt32
  box count. The original does not initialize the reserved bytes on all save
  paths. They are ignored when comparing repeated native captures, never
  cleared in the captured files or by the archive reader.
* `BBox` stores (x min, x max exclusive, y min, y max exclusive) in RAW
  coordinates ordered by Vec. Each cell covers 4x4 RAW pixels. The map
  stores 64x64-cell tiles, clipped at the grid edges, in row-major order.
* Map tags 8 and 12 mean previous + 1 and previous, starting from 0.
  Tags 9 through 11 hold absolute 2–4-byte big-endian indices. Index 0 is
  an implicit background tile. Nonzero indices are one-based in the shared
  `XCon/ZoneBlk` pack, not the Gray8 `XCon/Blk` pack.
* The zone pack header holds a block count and 12 reserved bytes; repeated
  `dat` children hold the blocks. The captured simple blocks start with
  zero, then use 0 for background, 0x48 + UInt16LE for a full-weight ID, or
  0x08 to reuse the last full-weight ID. Each simple foreground ID is
  10000, local to its own mask; moving a pack index does not change this ID.
* `Cover/Data`, when present, immediately follows the owning `Vec`.
  The captured Heal payload is a version-1 positive RGB gain grid.

The native readers/writers used to verify the framing and cell grammar
are at offsets `0x126ed34`, `0x126f52c`, `0x126dabc`, `0x1272460`,
and `0x12995c4` in the pinned arm64 image; the optional Data writer is at
`0x126e91c..0x126e998`.

## Multiple arrows in one Cover

`geometry ... multi-heal-dng` uses the same restricted runtime and textured
DNG. It starts with the existing 64x64 drawing and one analysed Heal arrow,
inserts and places a second arrow, and draws its feathered deposit via
BeginPath/DrawPath/EndPath (mode 102, public runtime ID). UpdateCover fits the
two arrows. The first-placement archives are saved untouched.

* `disjoint-heal`: ID 10000 in the first packed tile, and ID 10001 in
  a truncated 16x64-cell second tile. The two map bytes `08 08` reference
  these two blocks in order. Both Vecs have separate `Data` grids.
* `overlapping-heal`: the second destination at (184,156) overlaps the first
  and leaves both IDs in weighted cells. The zone's BBox order is
  `(128,192,112,176)`, `(164,208,136,180)`. Map `08 09 00 00` points to
  one tile and one implicit background tile. One transition from the
  preceding full ID 10000 is `26 11 27 ff ff ff fd`.
* `reopened-overlapping-heal`: a bare load/save removes both `Data` grids.
  `moved-overlapping-heal` and `preview-overlapping-heal` move only the
  second source from (250,46) to (238,46). Both keep the two boxes, map,
  zone blocks and drawing, and no longer serialize either gain. Preview
  sets option bit 0x04 on the other arrow; release clears that bit.

Two isolated processes agreed on the box, map, block payloads and Vecs at
both guard placements. The probe also emits sampled native render colors
for future compositor comparisons; Gray8 brush dither can vary between
placements, so use the mask bytes from the same capture when comparing.

`CPackedZoneBlock::unpack` (0x12995c4) reads the following fields after
the tile's zero prefix, for every cell in row-major order:

| Tag field | Decoded field |
| --- | --- |
| 0 | Blank cell. Keep the three previous IDs. |
| 0x80 | Read a little-endian auxiliary UInt16, reset per cell. |
| 0x40 / 0x20 / 0x10 | Replace the previous little-endian ID of slot A / B / C. |
| tag & 0x0c | A: 0x04 reads four bytes; 0x08 means all 255; otherwise zero. |
| tag & 0x03 | B: 0x01 reads four bytes; 0x02 takes the complement of A; otherwise zero. |

For each TL/TR/BL/BR lane, C holds the residual `255 - A - B`. Its ID is
cached even when its four weights are zero. IDs start at zero on each
tile, not each row; zero denotes background. Foreground IDs map to
`10000 + Vec ordinal`, with no relation to the shared tile pack index.
The port checks byte consumption, non-overflowing weight sums, ID ranges,
and all per-Vec boxes, before attaching any stored map to an owned asset.
Unlike the original's partial read recovery (0x12973ac..0x1297434), the
port does not silently substitute a blank tile for malformed input.
