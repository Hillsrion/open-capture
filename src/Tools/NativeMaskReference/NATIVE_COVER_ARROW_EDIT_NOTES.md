# Native Cover Vector Ownership And Committed Edits

Current application integration, 2026-11-05. This extends the earlier
zero-arrow checkpoint in `COVER_ASSET_NOTES.md`. The independent original
ABI, native readback/mutation tool and evidence addresses are documented in
`COVER_ARROWS_NOTES.md`; the application never loads that private framework.

## Proven Storage And Operations

`NativeCoverArrow` owns one exact24-byte version-2 Cover/Vec record: UInt32
numeric type, four Float32 point bit patterns, and UInt32 options. Equality
compares bytes, preserving signed zero and NaN payloads. The numeric type is
NOT the legacy `RepairArrow.ArrowType`. Native GetInfo's runtime ID is absent
from Vec and regenerated on load; it is deliberately not persisted or treated
as a durable selection identity.

The strict drawing Cover reader accepts ordered Vec leaves and Cover types
0/1/2/101/102. Header count, leaf sizes/flags/alignment, version and ORIGINAL
inner/outer indices must agree. Type0 with nonempty vectors is retained.
Only type0 with zero vectors omits Cover in native Save64; an explicit
type0/count0 header is not accepted as an equivalent supported archive.
Isolation/import/selective cloning remap both indices, including retained
roots, without rewriting compressed drawing blocks or arrow point bits.

Unknown numeric Vec words/nonfinite points can be retained as raw metadata;
that does not authorize rendering or interpreting their geometry. Unsupported
Cover/Data, nested forms and per-root zone chunks are refused, not flattened.
There is no inferred32-record application limit:32 is the bounded oracle's
fixture limit, and pure Swift tests also retain257 ordered records.

`NativeMaskArchive.settingCoverArrows` is a raw copy-on-write metadata API.
`editingCoverArrows` implements independently measured native effects:

- Delete removes the selected frozen ordinal, preserving survivor order/bits.
- Clear removes all vectors; nonzero Cover type retains an empty Hdr.
- Placement replaces the selected source/destination point bits without
  normalization, preserving its numeric type and every other point/type.
- All placement modes set selected options to `(old | 0x10) & ~0x04`.
  Numeric mode1 sets bit2 of every other record; modes0/2 clear that bit.
  Other option bits are preserved. No UI meaning is assigned to mode numbers.

The original ImageProcessing bridge establishes source/destination argument
order, but not the upstream viewer/image coordinate convention. Tests compare
canonical isolated Swift output with actual native Delete/Clear/SetPlacement
Save64 output byte-for-byte, including nonzero options, multi-root selection,
partial Map/Blk storage and a chained edit sequence. Invalid ordinals throw.
Already-empty ordinary drawing Clear is a native-verified no-op.

The next higher-level source-drag contract is visible statically in original
ImageProcessing `maskByUpdatingArrowWithID:sourcePoint:placementMode:error:`
at0x6c60: it resolves a real runtime ID through `repairArrowWithID:` (28-byte
stride, ID at+8), converts the incoming Double source pair to Float at0x6c9c/
0x6ca0, loads the EXISTING destination pair at record+0x14 at0x6ca4 and forwards
both pairs to SetPlacement at0x6cd8..0x6cf4. Moving source does not translate
destination. This wrapper was inspected, not dynamically exercised here; its
upstream coordinate projection, null-point policy and viewer gestures are not
inferred from the low-level operation. The current raw placement API accepts
both explicit point pairs rather than pretending that this UI contract is wired.

Subsequent integration adds `.sourcePlacement`, preserving every destination
bit through the original source-only wrapper's measured underlying operation.
The independent source0/source1/source2 oracle compares canonical native output
for all supported fixture types, mixed multi-root edits, chained options and
genuine partial drawing blocks. `NativeCoverArrowSourceSession` stages mode1
records without touching the layer, then publishes mode0 on release with one
Undo step. Cancel/selection-only interactions do not publish. Original caller
coordinates, hits, modes and selection lifecycle are now documented in
`NATIVE_REPAIR_VIEWER_NOTES.md`; actual viewer projection/gestures still need
integration, not a guessed normalized-coordinate fallback.

## Application Transaction

`NativeCoverArrowTransaction` freezes the owned asset, explicit layer/variant,
full history snapshot, SQL binding, image/path, database generation and saved
stack before applying one edit. It rejects read-only/dead/changed contexts,
previews, legacy arrow/procedural/pixel state and mismatched native roles.
It validates that the selected SQL row belongs to the correct variant/image
and that the actual saved native root equals the frozen descriptor.

Because publication reconciles the complete local stack, selected-root checks
alone are insufficient. `LayerStackPersistenceExpectation` captures the scoped
variant row, all local/technical layer rows, metadata and relevant native roots.
It refuses an already-stale runtime stack, rechecks SQL INSIDE the write
transaction, and rechecks native roots against the exact descriptor-bound
original bytes used to prepare the file update. A sibling added/edited by
another loader or a same-UUID file-only change cannot be overwritten by this
operation. Unrelated roots appended for another variant remain allowed and
are retained. Different opaque invalid binding strings are not both nil.

Successful edits use existing file-before-SQL publication and grouped history
for one durable Undo step, a fresh immutable root binding and reopen/Redo
retention. Failed SQL publication restores the snapshot/file and adds no Undo
item. No-op edits allocate no file, UUID or history item. A successful or
attempted publication finishes the transaction; it is not a reusable drag API.

Removing the last type0 vector collapses an ATTACHED layer to its exact native
drawing root, preserving Name/CompParam/storage through the primitive-replacement
path and durable history. The corresponding detached primitive collapse is
explicitly refused until in-memory primitive ownership/history can retain those
bytes. Detached Cover-to-Cover metadata edits do not invent SQL bindings.

The stack review also found a loader percentage bug: ZOPACITY uses the
original application's0...100 SQL scale, including values below1. Both loader
and expectation now divide the stored Double by100 BEFORE converting to Float.
Tests cover0.5% plus Float round-trip-sensitive values, reopen and actual edits.

Independent original evidence: AppCoreShared
`+[MOVariant(DBPrivate) databaseDictForLocalAdjLayer:]` at0xca9bc..0xca9ec
and `localAdjLayerForDatabaseDict:` at0xccc0c..0xccc3c copy between zopacity
and local-layer key0 without scaling. ModelCore at0xab460..0xab470 identifies
that key as opacity. AppCoreShared `P1::MC2ICTranslation::MoveOpacity` at
0x4021fc..0x402214 gets key0 and divides by Float32 constant100 before writing
rendering opacity. The persistence/division instructions were byte-checked
against the original bundled16.7.4.24 AppCoreShared executable; the corresponding
disassemblies are under `RawDumps/Source/Frameworks/`. Thus stored0.5 means
0.5%, not50%. The bundled SessionDocument.mom has no VariantLayer/opacity
property and is not used as schema/default evidence for this conclusion.

## Ownership Verification Checkpoint

Focused Debug:142 tests, zero failures/skips, all thirteen original reference
tools configured;13.564 seconds.
`/private/tmp/capture-native-vector-final-focused-debug.log`.

Complete unfiltered regression with all thirteen original reference tools:

- Debug:1,203 tests, zero failures, one opt-in genuine RAW fixture skip;
  419.653 seconds. `/private/tmp/capture-native-vector-full-debug.log`.
- Optimized Release:1,203 tests, zero failures, the same genuine RAW skip;
  209.156 seconds. `/private/tmp/capture-native-vector-full-release.log`.

All new native vector/readback/mutation/session tests execute in both suites;
none is skipped. Release also compiles/links the actual `CaptureOneApp`
executable. These runs verified committed Swift code at `9614bf87`, before the
subsequent source-only/session work below. Existing compiler deprecation/Sendable
warnings remain; passing tests do not mean the build is warning-free.

New codec tests cover frozen native fixtures, malformed/unproven refusal,
unknown raw words, native readback after every supported transfer, partial
tiles and original operation output. Session tests cover ownership/reopen,
same-pixel different-vector history, copy identities, one-step edits, last
type0 collapse, no-ops, rollback, context changes and sibling conflicts.
All application session/image inputs are generated temporary fixtures; no
private user photographs or documents substitute for missing fixtures.

Implementation commits: `e6d79976` (ordered vector ownership), `9f19a6f6`
(independent native operation oracle), `9614bf87` (atomic application edits,
whole-stack conflict protection and low-percent opacity).

## Current Source Session Verification

`32fc639b` adds native source-only edits and independent original mutation
comparisons. `6230f7b2` adds the prepared source session with preview/cancel,
mode0 final release and synchronous observer reentrancy guards. The final
focused Debug run passes134 tests with no failures/skips; both complete
unfiltered Debug and optimized Release runs pass1,214 tests with no failures
and only the opt-in genuine RAW skip. All thirteen native references execute.
Logs, durations, original caller evidence and remaining viewer work are in
`NATIVE_REPAIR_VIEWER_NOTES.md`. The independently measured geometry oracle and
its frozen raw/canvas coordinates are in `GEOMETRY_NOTES.md`.

## Still Outstanding

- Viewer integration: flush pending adjustments before transaction capture,
  native vector selection/hit testing, proven coordinate projection, gesture
  preview/commit/cancel, handles, keyboard commands and original visual checks.
  The backend transaction is not yet wired to those gestures.
- Native GetCover/Clone/Heal rendering, populated Cover/Data analysis/cache
  invalidation and ZoneMap/ZoneBlk evaluation. Raw drawing samples must NEVER
  be displayed/exported as repaired pixels. Existing legacy arrow tools and
  guide acquisition remain blocked for owned Cover descriptors.
- Native arrow insertion/type transitions and viewer semantics of numeric
  modes/types, beyond raw metadata replacement and the measured operations.
- Owned detached primitive history, cross-resolution transforms, unknown
  roles101/102, nested forms and safe collection of roots held by history or
  another variant. No unproven fallback is silently enabled.

These are code-level TODOs/refusals as well as documentation boundaries.
Preserving metadata and matching native mutation bytes does not establish
original repair pixels or complete the full application reconstruction goal.
