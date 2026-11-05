# Native Cover Ownership And Transfers

The initial checkpoint implemented metadata/storage ownership for measured
version-2 zero-arrow drawing Cover roots. The current
[vector ownership and committed edits](NATIVE_COVER_ARROW_EDIT_NOTES.md) extend
this contract to ordered Vec records, including type0 with nonempty vectors,
and native-verified Delete/Clear/SetPlacement metadata effects. Native Clone/Heal
rendering, viewer arrow gestures and populated analysis remain outstanding.
The original zero-arrow tool/layout/UUID evidence is in `COVER_NOTES.md`.

## Archive And Asset Contract

`NativeMaskArchive.coverMetadata` validates one root Cover, its empty payload,
flags/alignment, unique12-byte Hdr leaf, version2, accepted numeric type,
matching ordered Vec count and agreement with the ORIGINAL outer MaskIndex. Types1/2/
101/102 are metadata values, not MaskType or reconstructed repair enum values.
Explicit type0/count0 Cover, unknown versions/types, Data, duplicate/malformed
headers, nested Cover and unproven procedural/compound/Luma forms are refused.
An unchanged structural archive can still retain opaque unsupported chunks.

`coveredDrawingRaster` is an explicitly named raw drawing-sample API; generic
`raster` and `proceduralParameters` do not reinterpret a repair as a drawing.
`NativeMaskAsset.Kind.cover` owns a canonical isolated archive, native metadata
and validated raw coverage. Map/Blk compressed data are not decoded/re-encoded
to perform a transfer. Asset construction also checks the decoded streams.

Isolation normalizes Cover/Hdr's UInt16 index with the outer UInt32 index.
Import appends at the actual destination index. Selective catalogue-export
cloning remaps cloned AND retained roots, validating source indices before the
UUID supplier is called. Index overflow is rejected, never truncated. Whole
archive UUID-only cloning leaves indices untouched. Old source roots remain
immutable and available to shared variants and history. Static native writer
evidence establishes a general ordinal; dynamic native fixtures cover0..31.

## Application Ownership

The database loader shares immutable Cover assets between variants just as it
does compound/Luma assets. Native type1 selects the proven Clone role, type2
the Heal role.101/102 retain their numeric metadata and an unsupported-role
diagnostic; they are not guessed to be Clone/Heal or ordinary adjustments.

`LayerBase.setNativeMaskAsset` retains the descriptor but leaves `mask` nil for
Cover. Its raw drawing pixels are NOT displayed/exported as repaired pixels.
The explicit diagnostic remains visible in the layer UI. Complete native repair
rendering, viewer arrows and analysis caches remain TODOs in code. History and detached
snapshot copies retain the asset/diagnostic; a detached copy has no SQL/file
binding until atomic publication assigns a fresh root UUID.

Control-only saves reuse the existing immutable root and do not rewrite the
mask pack. Transfers retain metadata and correct indices through the existing
file-before-SQL transaction. Reopen, durable Undo/Redo and rollback retain the
complete asset, not just an approximate Float mask. A known different image grid
is rejected before publication. Unsupported legacy pixel mutations cannot erase
native Cover through the generic drawing writer.

Luma and Refine guide acquisition refuse owned Cover until original repair
rendering can supply its contribution. Normal settings suppress Cover mask
previews and synthetic repair arrows even if a legacy caller injects them.
Legacy Heal/Clone target selection and arrow entry points also refuse Cover;
retouch preflight occurs BEFORE a history group starts. This avoids inventing
an editable synthetic repair, redirecting a click to another layer or recording
an empty interaction as an image edit.

## Verification

Frozen original single/pair fixtures test strict metadata, source immutability,
nonzero-index isolation, repeated imports, selective clone/retained order,
metadata-vs-render separation and malformed/unproven-form refusal. A genuine
65x70 partial Delta Map/Blk fixture tests exact storage and raw-pixel retention.
Session tests cover ownership, type/diagnostic hydration, no-op file/mtime
stability, copied fresh bindings, Undo/Redo, SQL failure, forbidden pixel edits,
unknown101/102 roles and different-grid refusal. UI tests exercise retouch
selection, both arrow APIs, actual mouse down/up, preview/arrow settings guards
and unchanged history/dirty state.

`NativeCoverMaskTests` optionally invokes `CAPTURE_NATIVE_MASK_COVER_REFERENCE`
with `CAPTURE_NATIVE_IMAGECORE`. All native inputs are known generated synthetic
fixtures or supported Swift transforms, never malformed/hostile test inputs.
Original readback checks exact root order/count/UUID/type, zero arrows and every
pixel after isolation, import, whole/selective cloning and retained-root remap.
The edge fixture compares all4550 pixels; native-generated17-root reversal
exercises indices beyond0/1. Geometry is separately checked by the Swift tests.

The reviewed focused Debug run passes111 tests without skips/failures, with all
twelve original reference executables configured:
`/private/tmp/capture-cover-native-reviewed-debug.log`. The review found a real
legacy retouch entry path enabled by role hydration; it is fixed at selection,
both arrow APIs and settings export. Its regression also exposed history opening
before preflight; that is fixed without weakening the original no-history gate.

This does not certify GetCover/GPU/viewer equivalence, native viewer arrows or
analysis Data,101/102 rendering semantics, nested graphs or cross-resolution
transformations. Those remain part of the full reconstruction goal.

The separate `COVER_ARROWS_NOTES.md` / `cover-arrows.c` oracle establishes
bounded native Hdr/Vec metadata, ephemeral IDs, Cover2-to0 arrow retention and
copy-returning native mutations. Current application integration and its newer
regression results are in `NATIVE_COVER_ARROW_EDIT_NOTES.md`; the verification
counts below record the earlier zero-arrow checkpoint, not the current total.

## Complete Regression

The final unfiltered suites pass with all twelve original reference tools
enabled (including the new Cover readback):

- Debug:1,172 tests, zero failures, one opt-in genuine RAW skip;407.473s.
  `/private/tmp/capture-cover-full-debug.log`.
- Optimized Release:1,172 tests, zero failures, the same genuine RAW skip;200.173s.
  `/private/tmp/capture-cover-full-release.log`.

All Cover native/readback/UI tests execute; none is skipped. The actual
application executable is also compiled/linked. Following these runs, only
documentation/comments change, not Swift behavior. The arrow oracle is a
separate standalone executable, not an undeclared application dependency.
