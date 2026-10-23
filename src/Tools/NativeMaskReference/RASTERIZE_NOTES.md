# Native Rasterize: Implementation And Evidence

`NativeMaskRasterization` implements the inspected arm64 request/bounds contract;
the Layers Rasterize command uses it through atomic mask publication and history.
The isolated operations oracle independently verifies native Rasterize output,
not just a preview or the Swift evaluator's own expected values. Request boundaries
affect both Float32 coordinates and dither noise. The original GUI and user
documents were not opened. Extreme/nonfinite/Int32 behavior, AI mask generation
and composite/face semantics remain explicit limits, not claims of complete parity.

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

## Implemented Verification

`operations.cpp` now accepts `rasterize` with the same read-only/exclusive-output,
LC_UUID and genuine owned-buffer safeguards as the other mask commands.
`NativeMaskRasterizationInteropTests` compares the 14 frozen procedural inputs,
seven image shapes across seeds 0/7/UInt32.max, 16 signed/tightened linear-bound
partitions and partial-edge constant storage. Swift-authored padded drawings are
also reloaded and rasterized by the original engine to verify their stored pixels.
A 17x13 linear fixture differs from its preview at 64 pixels, demonstrating why
preview substitution is incorrect.

`DrawingMask.zeroPadEdges` selects Rasterize's partial-block storage without
changing the existing empty-drawing Fill format/goldens. Explicit conversion
changes a procedural root's type even if its pixels are unchanged. Already-drawing
sources retain native allocation and their UUID on a genuine no-op. The new
immutable drawing is published before its SQL reference; history restores raw
procedural parameters/editable handles on Undo and the drawing on Redo. Tests
cover reopening, allocation-only dirty flags, failed publication and stale runtime
pixels still bound to a same-coverage procedural root.

Remaining native parity: compound/face/repair and cross-resolution semantics,
extreme Int32 crossings and original GUI/modal/keyboard
validation. Their absence must not be hidden by enabling unsupported targets or
assuming that successful serialization proves every rendering/UI path complete.

## AI Metadata Cleanup: Rule And Wrapper Verification

Local binary evidence and the isolated original-wrapper oracle establish the
cleanup rule without guessing or stripping arbitrary userdata. In `ImageProcessing_Disassembly.S`,
`maskByRemovingAIMetadata:` begins at `0x682c` (line 5612). It reads the generator
value, and ONLY when that value equals AISubject, AIBackground or AISkin does it
remove two keys. AISelect is intentionally not in that comparison.

The inspected arm64 `nm -g` exports and read-only Mach-O CFString data resolve:

| Symbol / Data Address | Exact String |
| --- | --- |
| COMaskMetadataKeyGenerator / 0x44a80 | MaskGenerator |
| COMaskMetadataKeySkinOptions / 0x44a88 | SkinOptions |
| COMaskMetadataValueMaskGeneratorAISelect / 0x44aa0 | AISelect |
| COMaskMetadataValueMaskGeneratorAISubject / 0x44aa8 | AISubject |
| COMaskMetadataValueMaskGeneratorAIBackground / 0x44ab0 | AIBackground |
| COMaskMetadataValueMaskGeneratorAISkin / 0x44ab8 | AISkin |

`ImageCoreHelper metadataValueForKey:handle:error:` (`0x9448`) reads userdata
type 1, deserializes it with NSJSONSerialization options 0 and requires an
NSDictionary. Thus this is structured JSON in UserInfo.Name, not the SQL layer
display name. Invalid/opaque data must not be blindly cleared: the initial
generator lookup ignores its error and a nonmatching/nil generator returns the
existing mask. Removal uses NSNull/setMetadataValue for individual keys
(`0xee1c..0xeeb4`). Each setter reparses the intermediate bytes, removes ONE key,
then serializes with writing options 1 / prettyPrinted (`0x99b0..0x99c4`).
`NativeMaskMetadata` now implements both ordered passes. It preserves unrelated
JSON values and returns exact original bytes for nonmatching/opaque input.

`metadata.mm` loads the genuine ImageProcessing helper/LocalAdjustmentMask objects
and invokes remove/Clear/Rasterize/Invert/Fill without the GUI. It gates the
inspected arm64 ImageProcessing LC_UUID `0B2811A9-BD3B-3016-B81F-E3A66078ED73`
and the existing ImageCore UUID before creating genuine ARC-owned handles. Inputs
are read-only and outputs exclusive. Native tests verify matching/nonmatching
generators, opaque blobs, allocation preservation and selection of the cleaned
copy within a multi-root pack.

Only Clear and Rasterize request cleanup during atomic publication. Metadata-only
changes append a copied root with new UUID, preserve its Map/Blk/allocation and
composition data, and mark the variant modified. Unchanged AISelect/opaque data
remain no-ops; Invert/Fill retain the original metadata. Undo/Redo, failed saves,
reopen and variants sharing the original root are covered by document tests.

The original writer can raise an Objective-C exception for negative-infinite
numbers accepted by its parser (for example -1e400). The Swift policy checks
isValidJSONObject on EACH intermediate update and reports a controlled failure
before publication rather than allowing that exception to crash the application.
The original-wrapper oracle confirms refusal without output; rollback retains
the old metadata and Redo branch. This also proves why deleting both keys first
and serializing only once would incorrectly accept invalid SkinOptions.

Compound/face/repair and other unsupported root semantics remain separate work;
this does not claim those masks or AI generation/model behavior are implemented.

The complete post-cleanup Debug run passes 1012 tests and the focused optimized
Release run passes 398, both with all eight original-reference tools enabled,
zero failures and only the external-camera RAW sample skipped (2026-10-23).
See the adjacent README for exact log paths and reproducible oracle compilation.
