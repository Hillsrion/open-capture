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
ported) and then `Compress64x64Delta` (0x126aeb0), gated by a level word
(THE SAVE PATH PASSES 60 - live-arg probe, dump_compress.py):

- level in [25, 49]: the RLE candidate RUNS (CompressTile first).
- level outside that range: the RLE candidate is SKIPPED and its size
  defaults to the raw 4096; at level >= 50 Delta then runs with the
  limit `3 * 4096 / 4 = 3072` and self-rejects unless it fits (Delta
  wins by beating three quarters of the standing candidate).
- Both candidates are round-trip verified when the debug switch at
  0x20caedc has its bit set ("RLE/Delta compression-decompression
  failed!", 0x125082c/0x12508fc).
- The winner's method byte (1 or 2) leads the block; the level word is
  also passed INTO the Delta encoder.
- The profile globals at 0x20caec8/ecc/ed0/ed4/ed8 all read ZERO at
  runtime, so the encoder's pristine-copy (w26) and second-variant
  (w28) flags are both 1.

All `mixed-vec-dng` blocks are method 2.

## The Delta pipeline (Compress64x64Delta 0x126aeb0) - BYTE-VERIFIED

1. Extract the tile from the image with the caller's row stride
   (`memcpy` when the stride is 64).
2. `Compress64x64Diff_REF` (0x1269ce8): the VERTICAL diff FIRST, rows
   63..1 backward so each row subtracts the still-RAW row above, then
   row 0 becomes the horizontal prefix diff. The order matters: the
   horizontal-first diff corrupts every later row (found via t22).
3. The 4x4 traversal (the unrolled loop at 0x126b04c..0x126b0d8): the
   command stream visits 4x4 blocks in the decoder's `order`
   ([0,1,65,64,128,192,193,129,130,194,195,131,67,66,2,3]) - the
   traversal of the live post-diff buffer matches the live FindRun
   input byte-for-byte. The buffer's byte 0 is the SEED (= diff[0] =
   the raw first pixel); `FindRunSequence` receives buffer + 1 and
   processes the remaining 4095 values (its maximum single run is
   `4095 - lookback`).
4. `CompressDeltaFindRunSequence` (0x126abc0) segments the stream -
   SOLVED, see below.
5. `PackBits_REF`/`PackBits_SSE` pack the pools: the same
   16-lane/4-lane/1-byte phases as UnpackBits, PLANE-MAJOR within each
   group (byte j bit p = group value p*lanes + j), trailing slots pad 0.
6. The 64x64 transpose (one[0]) and the transposed second variant were
   NOT used by the mixed saves (flags [0,1,0,0]).

## FindRunSequence (0x126abc0) - SOLVED, byte-verified

State: w7 = category (init 15), w21 = run length (init 0), prev = the
RECORDED BASELINE (x22; the drop stores the value, the rise keeps the
old baseline, a scan-win stores the scan min), runmax = x14, w12 = the
accumulated DP cost (init 99999, CLOBBERED by each scan-win to
counts[winning start & 31]), marker = the scan clock (init 0).

Per value v (signed), delta = v - prev:
- drop (delta < 0): d = runmax - v; cat = VALUE_CAT[d] (15 when d > 31);
  prev := v. The max does NOT move.
- rise: a stall (runmax >= v) keeps category and baseline; a rise past
  the max (runmax < v) sets cat = VALUE_CAT[delta] (15 when delta > 31),
  runmax := v; the baseline keeps the old prev.

Continuation cost = (COST_BASE[cat] + newLen)*COST_STRIDE[cat] + w12 +
(oldLen < POOL_LIMIT[cat] ? 8 : 16) + (oldLen > 127 ? 8 : 0).

The scan fires when pos >= marker (marker += period; period 4 below
level 80, 2 to 99, 1 above; bonus 6/7 at the 99 boundary; lookback 16,
24 above 99): threshold = continuation cost - bonus; candidates
j = 0..min(lookback, pos) over run [pos-j..pos] with min/max seeded to
a PHANTOM 0; range -> cat (VALUE_CAT when <= 31, else 15); candidate
cost = counts[(pos-j) & 31] + (j + COST_BASE[cat])*COST_STRIDE[cat] +
COST_STRIDE[cat] + (j < POOL_LIMIT[cat] ? 8 : 16). A candidate below
the threshold wins: newLen = j+1, cat, runmax = scan max, prev = scan
min, w12 = counts[start & 31].

Per position the run book records lengths[p+1], categories[p+1] and
counts[(p+1) & 31] = cost (a 32-slot cyclic array); the runs are the
backward chain over lengths. The level word caps a single run at
4095 - lookback (never exercised by the fixtures; the saturating reset
in the Swift port is the natural reading). Verified: 0 slot mismatches
vs the live native lengths/categories for the t21 tile (runs 3071/257/
767 exactly).

## Runs, categories, pools and the baseline trick

`FindRunSequence` sees the diff as SIGNED bytes and classifies by the
run's RANGE (max - min, with the scan's phantom 0 as a bound - the
category is the offset width):

- category 0: zero runs; 1..5: pools of 1..5 bits; 15: literal bytes.
- A run's pool keeps `length + 1` entries: entry 0 is the baseline and
  entry i decodes `value = pool[i] - pool[0]` in UInt8 arithmetic
  (FormDeltaSequence 0x126bb40). The ENCODER's law (byte-verified on
  every mixed dab block): runMin = min(0, the run's signed values) -
  the PHANTOM 0 anchors the baseline - entry 0 = `-runMin` and entry
  i = `value_i - runMin` (all mod 2^w). The byte wraparound is the
  trick: the run {255, 0} (signed {-1, 0}) encodes with baseline 1 and
  entries {0, 1} in ONE BIT, and the run {0, 1} with baseline 0.
- The pools are PER-CATEGORY CONCATENATIONS in command order (the
  decoder's prefix law: pools[1] = one.prefix, pools[3] = the cat3
  entries start at one[counts[1]] etc.): one = the 4 flag bits +
  all cat1 entries + all cat3 low bits + all cat5 low bits; two = all
  cat2 entries + all cat3 bits 1..3; four = all cat4 entries + all
  cat5 bits 2..6. Interleaving per run is WRONG (the t21/t22 blocks
  cannot distinguish; the dab blocks can).
- Command codes: short form `code < 240` packs
  `category = table[code >> 3]`, `length = (code & mask[code >> 3]) + 1`
  (masks 63 / 15 / 7); long form `240 | category` then a length byte,
  or two bytes when bit 7 is set (`length - 1 = ((first & 63) << 8) |
  second`). The seed byte precedes the commands; the pools follow in
  one/two/four-bit groups, then the category-15 literals.
- The first four ONE-BIT pool entries are FLAGS (the decoder's
  one[0..3]): transpose, 4x4 traversal, two reserved zeros - the
  mixed blocks carry [0, 1, 0, 0].

The mixed insert's two 44-byte blocks decode as: seed 0, `[f0 8b fe]`
(category 0, length 3071), `[f1 81 00]` (category 1, length 257),
`[f0 82 fe]` (category 0, length 767) - the 4x4 traversal folds the
16-row boundary into one 257-value 1-bit run; the run's pool starts
with the baseline 1 and alternates entry pairs {0,0,1x12,0,0} per
block (the interleaved 255/0 boundary values).

## The encoder tables (ImageCore __TEXT, file offset == vmaddr)

- 0x1aeb330 value->category (32 words): 0->0, 1->1, 2-3->2, 4-7->3,
  8-15->4, 16-31->5.
- 0x1aeb2f0 cost base per category: [0,1,1,1,1,1,0,...,0].
- 0x1aeb230 cost stride per category: [0,1,2,3,4,5,0,...,0,8(15)].
- 0x1aeb270 pool limits: [64, 16, 16, 16, 16, 16, 16, 16, 8, 8, 8, 8,
  8, 8, 8, 8]; 0x1aeb2b0: [0, 0x40, 0x50, 0x60, ... 0xe8].
- The FindRunSequence cost model multiplies with 0x1869f (99999); the
  level word sets the lookback (16, or 24 above 99), the scan period and
  bonus (4/6 below 80, 2/6 to 99, 1/7 above) and the maximum single
  run `4095 - lookback`; globals at 0x20caed0/ed4/ed8 override the run
  parameters when >= 1 (all zero at runtime).

## The save-side writer laws (byte-verified end to end)

- The Map writer's implicit constant starts at 0 (like the reader):
  a leading constant-0 tile emits tag 1, not `[0, 0]`.
- The save REBUILDS the block table from the retained maps: blocks
  referenced only by the replaced root's discarded map are dropped,
  survivors keep their relative order, and new tiles append (the dab
  save: 2 -> 3 blocks, not 2 -> 4). Compaction must stay proven-only:
  every top-level chunk known, every retained root's maps parsed, the
  ZoneBlk table untouched (zone maps index it one-based).
- `NativeMaskTileEncoder` ports the whole candidate selection; the
  mixed-clone dab save now serializes BYTE-IDENTICAL to the native
  archives for both edges (NativeMixedVecTests pins the full archive).

## Evidence

The `mixed-vec-dng` captures (`src/Tests/.../NativeHealArchive/`):
`mixed-clone-insert-{0,1}.comask` (2 blocks, 44 bytes each) and
`mixed-clone-dab-{0,1}.comask` (3 blocks: 44 reused + 60 + 251, and
44 + 62 + 253). The Swift raster replay of the dab is byte-exact at
drawing revisions 18 (edge 0) and 40 (edge 1); only the Map/Blk
bytes differ, pinned by NativeMixedVecTests.

### The unsupported delta categories (the read side)

Categories 6...14 cannot occur in an original-written archive: the
encoder never emits the code slots that map to them, and the
original's own decode-offset table carries ZERO entries for them.
Measured with a crafted probe - a one-byte patch of the real
`clone-first-painted.comask` delta block (block 0, method 2): the
first command code changed from 240 to 144 (slot 18, category 6),
lengths preserved. The unpatched control loads cleanly through the
composite oracle; the patched archive makes the original's tile
decode ABORT (SIGABRT, exit 134) while the port's reader fails
explicitly with `unsupportedDeltaCategory(6)` - pinned by
`testUnsupportedCompressionAndUnprovenDeltaCategoriesFailExplicitly`.
The port's typed refusal is the safe equivalent of the original's
crash on corrupt input.
