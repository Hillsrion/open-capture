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
`0x126e91c..0x126e998`. Weighted multi-ID cell opcodes and multiple Vecs
within a single stored zone map are not established by these fixtures.
