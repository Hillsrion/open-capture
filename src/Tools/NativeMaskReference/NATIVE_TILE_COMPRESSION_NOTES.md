# Native Drawing Tile Compression (Save-Side)

The Gray8 drawing of every mask root is stored as 64x64 tiles in the
shared `Blk` pack (`Hdr` count, `Idx` UInt16 lengths, `dat` bytes); the
per-root `Map` chunk indexes them. `NativeMaskTileDecoder` already ports
the read side (methods 0/1/2). This note records the WRITE side decoded
from the `mixed-vec-dng` captures (the mixed Clone cover's insert/dab
saves) and the ImageCore disassembly.

## The Map entry stream (per tile, row-major)

- `[1]`: constant tile equal to the last emitted constant (the native
  writer starts from an implicit zero, so LEADING zero tiles are `[1]` -
  it never writes the Swift writer's leading `[0, 0]`).
- `[0, constant]`: a constant tile that differs from the last.
- `[8]`: block reference to `lastBlock + 1`; `[7 + width, index bytes...]`
  otherwise. The native save REBUILDS the whole table from the Map's
  referenced tiles: an UNCHANGED tile keeps its block byte-identically
  and a REPLACED tile's old block is dropped (the mixed dab's table goes
  2 -> 3 blocks, not 2 -> 4). The Swift writer currently appends
  re-encoded duplicates instead (`settingDrawingMask`'s TODO).

## The per-tile candidate selection (0x1250730..0x1250918)

The save runs `CompressTile` (the method-1 RLE, 0x12699cc - already
ported) and then `Compress64x64Delta` (0x126aeb0), gated by a level word:

- level in [25, 49]: the RLE candidate is SKIPPED (its size defaults to
  the raw 4096); only Delta runs.
- level >= 50 (or < 25): both run; Delta receives the limit
  `3 * rleSize / 4` and self-rejects unless it fits, so Delta wins only
  by beating three quarters of the RLE candidate.
- Both candidates are round-trip verified when the debug switch at
  0x20caedc has its bit set ("RLE/Delta compression-decompression
  failed!", 0x125082c/0x12508fc).
- The winner's method byte (1 or 2) is stored in the per-tile block
  header; the whole level word is also passed INTO the Delta encoder.

All `mixed-vec-dng` blocks are method 2.

## The Delta pipeline (Compress64x64Delta 0x126aeb0)

1. Extract the tile from the image with the caller's row stride
   (`memcpy` when the stride is 64).
2. `Compress64x64Diff_REF` (0x126b030 call site): row 0 becomes the
   horizontal prefix diff, every later row the vertical diff against
   the row above (the decoder's Undiff inverse).
3. The 4x4 traversal when enabled (the one-bit pool's flag one[1]):
   the command stream visits 4x4 blocks in the decoder's `order`
   ([0,1,65,64,128,192,193,129,130,194,195,131,67,66,2,3]).
4. `CompressDeltaFindRunSequence` (0x126abc0) segments the stream.
5. `PackBits_REF`/`PackBits_SSE` (0x1269... / 0x126a894's inverse) pack
   the pools: the same 16-lane/4-lane/1-byte phases as UnpackBits.
6. The 64x64 transpose (one[0]) was NOT used by the mixed saves.

## Runs, categories and the baseline trick

`FindRunSequence` sees the diff as SIGNED bytes and classifies by the
distance from the run's baseline (the tables below):

- category 0: zero runs; 1..5: pools of 1..5 bits; 15: literal bytes.
- A run's pool stores `length + 1` entries: entry 0 is the baseline and
  entry i decodes `value = pool[i] - pool[0]` in UInt8 arithmetic. The
  ENCODER's constraint is `(value + baseline) & 0xff < 2^width` - the
  byte wraparound is the trick: a 1-bit pool with baseline 1 encodes
  the value pair {255, 0} (the mixed insert's bottom tile), baseline 0
  encodes {0, 1}.
- Command codes: short form `code < 240` packs
  `category = table[code >> 3]`, `length = (code & mask[code >> 3]) + 1`
  (masks 63 / 15 / 7); long form `240 | category` then a length byte,
  or two bytes when bit 7 is set (`length - 1 = ((first & 63) << 8) |
  second`). The seed byte precedes the commands; the pools follow in
  one/two/four-bit groups, then the category-15 literals.
- The first four ONE-BIT pool entries are FLAGS (the decoder's
  one[0..3]): transpose, 4x4 traversal, two reserved zeros.

The mixed insert's two 44-byte blocks decode as: seed, `[f0 8b fe]`
(category 0, length 3071), `[f1 81 00]` (category 1, length 257),
`[f0 82 fe]` (category 0, length 767) - the 4x4 traversal folds the
16-row boundary into one 257-value 1-bit run.

## The encoder tables (ImageCore __TEXT, file offset == vmaddr)

- 0x1aeb330 value->category (32 words): 0->0, 1->1, 2-3->2, 4-7->3,
  8-15->4, 16-31->5.
- 0x1aeb2f0 cost base per category: [0,1,1,1,1,1,0,...,0].
- 0x1aeb230 cost stride per category: [0,1,2,3,4,5,0,...,0,8(15)].
- 0x1aeb270 pool limits: [64, 16, 16, 16, 16, 16, 16, 16, 8, 8, 8, 8,
  8, 8, 8, 8]; 0x1aeb2b0: [0, 0x40, 0x50, 0x60, ... 0xe8].
- The FindRunSequence cost model multiplies with 0x1869f (99999); the
  level word sets the lookback (16, or 24 above 99) and the maximum
  single run `4095 - lookback`; globals at 0x20caed0/ed4/ed8 override
  the run parameters when >= 1.
- STILL OPEN: the exact incremental cost arithmetic of
  CompressDeltaFindRunSequence (0x126ad0c..0x126ae6c: the per-value
  category update against the previous value and baseline, the
  accumulated-cost band switches at the pool limits and 127, and the
  backward split scan), the level word's value on the save path, and
  the two ldar profile switches at 0x20caec8/ecc that gate extra
  pristine-copy variants.

## Evidence

The `mixed-vec-dng` captures (`src/Tests/.../NativeHealArchive/`):
`mixed-clone-insert-{0,1}.comask` (2 blocks, 44 bytes each) and
`mixed-clone-dab-{0,1}.comask` (3 blocks: 44 reused + 60 + 251, and
44 + 62 + 253). The Swift raster replay of the dab is byte-exact at
drawing revisions 18 (edge 0) and 40 (edge 1); only the Map/Blk
bytes differ, pinned by NativeMixedVecTests.
