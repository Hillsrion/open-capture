# Native Rasterize: Evidence For The Remaining Layers Command

Static evidence from the inspected arm64 ImageCore, not a claim of implemented
or dynamically verified Rasterize parity. Do not reuse the full-image procedural
preview as the rasterized drawing: request boundaries affect both Float32
coordinates and dither noise. The original GUI and user documents were not opened.

## Call And Request Contract

- `IC_MaskRasterize` at `0x11dd8d8` has the same source-handle/output-handle
  signature as Invert/Fill/Clear. It copies with the clear flag, then calls
  `destination.Rasterize(source)` at `0x11ddaac`.
- `CDrawBuf::Rasterize` at `0x12584bc` rejects itself and non-Gray8 destinations.
  A source with an existing top raster layer uses `CopyLocked` and becomes type 0.
  Otherwise it clears the destination and asks source `BoundRect` for work bounds.
- The worker at `0x1262a60` allocates a 262144-byte scratch buffer. Its request at
  `0x12631b8..0x12631f4` is `[x,x+512,y,y+512]`, with 512-aligned origins and
  stride 512. The store at `0x1263208..0x1263210` uses compression 25 and threaded
  writes. The 64x64 storage blocks are NOT evaluation request boundaries.
- Linear/radial/constant `GetRectLocked` dispatch occurs before drawing clipping
  (`0x124b958`, `0x124bc18`, `0x124bbc4`). Even a partial image-edge request
  evaluates ALL 512 columns/rows; only `SetRectLocked` clips the stored result.
  Off-image transition pixels still advance the dither sequence between rows.
- Each request independently reloads the source seed and hashes the request
  origin (`0x124c284..0x124c340`, `0x124c8ac..0x124c968`). Seed zero is undithered.
  Preserve `.rectangle` sampling; do not use SampleInt/individual-pixel mode.
- Scheduling (`0x12585d8..0x125860c`) runs from `bounds.left/top >> 9` through
  `ceil(bounds.right/bottom / 512)`, INCLUSIVE. Extra wholly off-image stores are
  discarded and cannot influence other requests' independent noise streams.
- A caller's output pixel limit must validate the output, not reject the fixed
  internal 512x512 scratch request for a tiny image.

## Procedural Bounds

`BoundRect` starts at `0x124a248` in `ImageCore_Disassembly.S`.

- Constant type 1 returns raw Float32 value != 0, not quantized Gray8 != 0.
- Radial type 4 retains the clipped rectangle, without ellipse-bounds optimization.
  Keep the existing evaluator's native minimum-axis correction.
- Linear type 3 uses normalized linear coefficients and four integer corners
  (right-1/bottom-1). If all corner values are <= 0 it returns empty; coincident
  endpoints therefore rasterize to an empty drawing.
- Positive corner bits are TL=1, TR=2, BL=4, BR=8. A fully positive diagonal
  (`bits & 9 == 9` or `bits & 6 == 6`) retains the original bounds.
- X/Y tightening is enabled only when the corresponding squared endpoint delta
  exceeds `lengthSquared * Float(bitPattern: 0x38d1b717)`.
- Crossings use separate Float32 operations:
  `crossX(y) = x0 - (Float(y)-y0)*(ay/ax)` and
  `crossY(x) = y0 - (Float(x)-x0)*(ax/ay)`.
  Neither right corner positive: right becomes floor(max(originalLeft, eligible
  left-corner crossings))+1. Neither left corner positive: left becomes
  ceil(min(originalRight-1, eligible right-corner crossings)). Top/bottom are
  analogous. Check `0x124a5b4..0x124a7a8` against the oracle before porting.

## Storage And Integration Gates

- `UpdateBaseTile` (`0x1250598`, classification at `0x12506a4..0x12506bc` and
  `0x12509b4..0x12509bc`) examines all 4096 bytes of each 64x64 block. Partial
  edge blocks start zeroed; uniform nonzero VALID pixels need not be a uniform
  native block. Do not globally change the existing drawing writer: native Fill
  on a genuinely empty drawing takes a different constant-storage path, and its
  frozen 8x8 archive must continue to match exactly. Rasterize needs a proven
  edge-storage policy, not guessed shared behavior.
- Force procedural-to-drawing publication even when coverage is unchanged. The
  existing explicit drawing canonicalization transaction is relevant, but bounds
  alone do not describe every native storage/allocation distinction.
- In ImageProcessing, `LocalAdjustmentMask` initializes support bytes +9..+14 to
  `(coverType == 0)` at `0x3cd0..0x3ce4`; hasRasterizeMaskSupport reads +0xb at
  `0x72a0`. Do not incorrectly equate this property with linear/radial mask kind.
- `maskByRasterizingMask:` (`0x4944..0x49f0`) reloads the result and removes AI
  metadata. The native wrapper, editable target policy and missing AI metadata
  semantics must remain explicit rather than flattening unsupported roots.

Next verification: extend the isolated operations oracle with Rasterize, compare
all frozen procedural inputs plus 511/512/513 edge cases and seeded parameters,
then wire a single atomic Layers command with durable Undo/Redo and rollback.
