# Native Repair Viewer Interaction Evidence

Original caller research and the viewer's owned vector interactions. This
does not establish native repair pixel synthesis. Metadata/persistence evidence is in
`NATIVE_COVER_ARROW_EDIT_NOTES.md`; exported mutations in `COVER_ARROWS_NOTES.md`.

## Coordinate Contract

The original viewer implementation is chiefly `VariantMaskSelectionLayer`,
`VariantBrushBaseLayer`, `VariantLABaseLayer` and `VariantResponderLayer` in the
main executable, not a class named after the reconstruction's retouch controller.
Addresses below refer to the bundled arm64 executable/frameworks and their
disassemblies under `RawDumps/Source/Main/` and `RawDumps/Source/Frameworks/`.

Main `VariantResponderLayer convertToRawPointFromViewPoint:clipToBoundaries:`
at0x100f85b04 applies viewToCanvasTransform, then invokes
`rawPointFromCanvasPoint:shouldFlip:false` at0x100f85b68..0x100f85b6c. Ordinary
conversion at0x100f85afc disables boundary clipping. Reverse conversion at
0x100f85bc0 uses `canvasPointFromRawPoint:shouldFlip:false`, then canvasToView.

AppCoreShared `VariantGeometryTransformer rawPointFromCanvasPoint:shouldFlip:`
at0x26d550 supplies raw width/height and calls IC_Canvas2Raw. Before that call,
`absoluteImageCoreCanvasPointFromCanvasPoint:` at0x26da6c computes
`(canvasX, canvasHeight - canvasY)` and converts to Float. With shouldFlip false,
the resulting native raw Float pair is returned as doubles unchanged at0x26d604.
The optional raw-height flip at0x26dafc is deliberately bypassed by this viewer.

Despite its name, `normalizeRawPoint:` at0x26d610 CLAMPS to
`[0, rawWidth] x [0, rawHeight]`; it does NOT divide by dimensions.
Thus Vec points are native RAW PIXELS, not source-normalized fractions.
Do not multiply a Vec by viewer width/height or normalize it on save.
Crop/rotation/perspective require the geometry transform, not a displayed
fraction. The original diagonal DNG capture proves stored Y follows top-down
bitmap rows. The reconstructed Viewer adapts its Core Image frame coordinate
to that convention at the presentation boundary, after inverting geometry.
This does not change the low-level IC_Canvas2Raw/Raw2Canvas port or stored Vecs.

The subsequent [isolated geometry oracle](GEOMETRY_NOTES.md) now measures the
public POD/defaults and both native coordinate exports independently. Identity,
quarter/arbitrary rotation and flip samples are frozen in
`geometry-golden.ndjson`. Stored crop fields alone do NOT change the measured
native canvas mapping. Saved rotation/flip and center-only crop projection
are now wired for this subset. The original view transform below is separate
from the rendered-frame adapter; do not apply a second crop/flip.

### Original View Transform

`ViewerGeometryTransformer` chooses a constrained zoom and relative center at
0x9301c/0x93028. At 0x92e74..0x92e90 it maps that relative center to raw
pixels with `pointForRelativePoint:` (componentwise multiply by raw dimensions,
0x26d2c4), then calls the **default** `canvasPointFromRawPoint:`. That overload
passes shouldFlip true (0x26d2f0). The pan center is therefore top-left raw
relative state, unlike the unflipped bottom-left repair vectors.

From 0x92ed8..0x92fac the original canvas-to-view affine is
`viewBounds.mid + (canvasPoint - canvasPanCenter) * (zoom / backingScale)`.
`viewToCanvasTransform` inverts it at 0x93194 when the determinant is valid.
Fit chooses canvas crop size only in cropped mode (0x93264..0x93284),
measures the view in backing pixels, takes the minimum axis fit ratio
(0x931c4), divides by recipe proofing scale, and caps at 1 (0x932bc..0x932d0).
Crop participates in fit/center constraints, not as an extra subtraction
from the already full-canvas point passed to Raw2Canvas or Canvas2Raw.
These are original static call contracts; exact pan constraint and
equivalence with reconstructed frame publication still need verification.

## Selection And Gestures

Main `VariantMaskSelectionLayer mouseDown:` at0x100f11384 iterates real28-byte
GetInfo records, reading ID at+8 and SOURCE at+12. A successful source-handle hit
at0x100f11764 establishes draggedArrowID at0x100f118a4; it does not pick the
first arrow unconditionally. The inspected path does not test destination
handles or the connecting line. `VariantLABaseLayer mouseAt:overPoint:ofRadius:`
at0x1013b2dac compares raw-space distance with a viewToCanvas-transformed radius.
Original AppCoreShared constants at0x4a35fc/0x4a3600 are12.0 source radius and
6.0 drag threshold; the inspected subtype1 threshold accumulates
`abs(deltaX) + abs(deltaY)` and requires exceeding6.0.

`handleArrowSelection` at0x100f11bd4 toggles selection/ownership of event
handling. Selecting a different source clears old selection/manual source at
0x100f118d8/0x100f118e8. Drag cleanup at0x100f13084 clears only the transient
dragged ID, not the selected ID. The keyboard handler at0x100f10f40 checks
character0x7f at0x100f10fa8, validates the target, deletes the selected ID at
0x100f11008..0x100f1101c and clears selection in the common cleanup at0x100f1114c.
The reconstructed viewer uses its focused Delete command on a valid selection;
the selection is tied to the exact live layer/asset/order, not serialized as a
supposed persistent GetInfo ID. For zoned Heal it publishes the
[measured deletion residue and remapped zones](NATIVE_REPAIR_DELETE_NOTES.md)
through the same transaction.

`dragActionPoint:` at0x100f12830 constrains the pointer to canvas boundaries and
converts it to raw at0x100f12d0c. Event type6 selects mode1 at0x100f12fb4 before
the source update; event type2 selects mode0 at0x100f12d60 on release. Both use
draggedArrowID. Keyboard helper0x100f10cf4 independently supplies
`placementMode = isFinal XOR 1`; key-up passes isFinal true at0x100f112b8.
No mode2 viewer caller was established. These numbers have proven caller roles,
not invented general enum semantics.

The nudge handler takes Unicode arrow-key values0xf700..0xf703 and chooses
1 view point normally or 5 with Shift (mask0x20000, 0x100f110a4..0x100f110b0).
At0x100f10d78..0x100f10d9c the helper projects the selected source from raw
to view, adds the directional view delta, and converts back with boundary
clipping enabled. It does not add a raw-pixel delta. AppKit view Y increases
upward for these events, unlike the reconstruction's top-left view adapter.
The key-up call uses **zero** view delta on the current transient source and
isFinal true at0x100f112a4..0x100f112b8, then commits the temporal group with
the label `Move Mask Selection Point` (0x100f112e4..0x100f11310).
The reconstructed focused Viewer (macOS 14+) now shares the source
transaction with pointer drags. A key-down and repeats update the
overlay and, for renderable repairs, the transient image in mode 1.
The arrow-key release reprojects the transient source with
zero delta and commits in mode 0 as one named history item. An unfocused
Viewer or an invalid selection does not capture arrows. Focus loss or an
invalidated frame cancels rather than handing the release to a new target.

Original ImageProcessing source update at0x6c60 resolves the selected runtime
ID, converts the incoming Double source to Float and forwards the existing
destination pair unchanged at0x6ca4..0x6cf4. A source drag must not translate
destination or mutate its Float bits. The new Swift `.sourcePlacement` edit
implements this through the independently verified placement operation.
The oracle's source0/source1/source2 use the same existing-destination contract;
they do not dynamically invoke this Objective-C wrapper.

## Creation And Lifecycle

Original `VariantBrushBaseLayer dragBrushWithCursor:...` at0x100f6ab34 converts
the event destination to raw at0x100f6ae2c..0x100f6ae54 and takes the manual
source from the variant at0x100f6aeac. Add at0x100f6aecc returns an ID selected
at0x100f6af0c. Manual source is consumed/cleared at0x100f6afb8, even on add
failure. `VariantLABaseLayer click:` converts a manual source pick to raw at
0x1013b36ec, stores it at0x1013b37d8 and clears selection at0x1013b37e0 when the
source-pick modifier and heal/clone cursor branch apply. The modifier is
AppCoreShared `COBrushSettingsSrcPointPickModifier` at0x4a35e8, whose arm64
constant bytes decode to0x80000 (Option). The click compares it for equality
after masking with0xfffe0000 and admits cursor IDs45/46 at0x1013b3720..0x1013b3740.
It rounds the converted local view coordinates to nearest, ties away from
zero in Float32 before the raw projection (0x1013b36c8..0x1013b36ec). This
does not establish insertion/analysis behavior or authorize a metadata write
on Option-click in the reconstruction.

The Viewer now holds an Option-click as a transient raw point on the
verified image and exact owned Cover, including an empty Cover. It does
not modify the layer, files or history. The AppKit Y rounding precedes the
top-left adapter and the pick clears arrow selection. An Option drag,
invalidated frame, replacement layer/file, or click outside the displayed
image cannot create a source. The temporary ring is not a verified skin.

The Add call is not itself a render. AppCoreShared
`POLocalAdjLayer addRepairArrow:sourcePoint:destinationPoint:arrowType:error:`
at0x1f8484 forwards to the copy-returning mask wrapper, takes the new runtime
ID at0x1f850c..0x1f8514, and marks/installs the result at0x1f8518..0x1f852c.
ImageProcessing `ImageCoreHelper addRepairArrow:source:destination:arrowType:handle:error:`
forwards to the verified `IC_MaskCoverArrowsInsert` export at0xa588. That
proves where Vec insertion fits; it does not prove the surrounding brush
stroke, role/type choice, auto-source policy, or native analysis update.

The independent archive edit can append an explicit Vec to an already
typed, supported Cover and publish it with normal layer history. The
original's `cover-arrows.c generate` produced the 3x2 filled one-/two-arrow
Clone and Heal fixtures in `Tests/ImageCoreTests/Fixtures/NativeCoverInsert`.
The offline comparison checks the entire archive, including unchanged
coverage and options zero on the appended record. The Viewer commits it
with coverage, never as a standalone handle for an empty stroke.
The first isolated native dab, including its partial-coverage bytes and
caller ABI, is recorded in [Cover Brush Coverage](COVER_BRUSH_NOTES.md).

AppCoreShared active layer/submask change clears manual source/selection at
0xeb214/0xeb21c. Mask replacement checks whether the selected ID still exists
at0xea414..0xea43c. Clear Mask clears selection at0x1866e0. Main variant departure
clears manual source/selection at0x100f10590/0x100f105b0. Cursor change clears
selection when incompatible with the current layer, not for every cursor, at
0x100f10cb0..0x100f10cc8.

## Clear Mask Is Not Clear Arrows

Original inspector `clearMask:` at0x10127ad90 schedules a block0x101282204 that
calls MOVariant clearMask at0x101282224. MOVariant clearMask at0x1865d8 opens
temporal changes, calls `maskByClearingMask:`, clears selection and commits.
ImageProcessing wrapper0x4668 calls IC_MaskClear, then restores the previous
NONZERO Cover type at0x46d8..0x4708. This original action is not drawing-only.

IC_MaskCoverArrowsClear at0x11da2f0 is independently proven and supported by
the metadata backend, but no arrow-only clear-all UI caller was found in the
inspected dumps. Do not equate that operation with original UI Clear Mask or
silently route the reconstruction's Reset Retouching to it. Native Clear Mask
has its own [original wrapper proof and inspector integration](COVER_CLEAR_NOTES.md)
for drawing/Hdr/Vec roots and supported weighted Heal. Unknown forms remain
refused. This command is independent of viewer arrow editing.

## Current Session And Remaining Work

`NativeCoverArrowSourceSession` prepares one explicit frozen ordinal. It exposes
mode1 preview records and a render-only source-placement input without
changing the layer asset/SQL/files/history. The [preview renderer](NATIVE_REPAIR_PREVIEW_NOTES.md)
never replaces committed frame provenance. Mode0 publishes the final
release point through NativeCoverArrowTransaction.
Cancel discards previews. A selection-only interaction produces no edit. Failed
or changed contexts refuse publication, retain the original descriptor and
close the session. File/SQL ownership and sibling conflicts are checked again
by the existing atomic publication path, not merely by preview validation.

The Clone/Heal viewer now projects owned Cover type 1/2 vectors through the
[native raw projection and saved crop integration](GEOMETRY_NOTES.md). The
displayed native frame comes from the full, un-oriented source decoder,
matched to the variant's expected raw dimensions. The actual applied crop
and output are captured together in the render chain; the content view's
measured size excludes its bottom bar. Metal makes that generation eligible
only after the matching drawable presents, not when the lazy CIImage is
queued. The normal proxy cache (including
secondary-index fallback, resized display passes and placeholders) cannot
produce an editable frame. The full-source cache has its own file version
key and does not read/write disk proxies.

Source hits use the first source in Vec order, not the nearest arrow,
destination or line. The measured source radius is 12 view points; the
reconstructed drag accumulates L1 view travel and crosses a strict
greater-than-6 threshold. Selection only does not create an edit. Drag
samples project through the frozen frame and clamp to the **full canvas**
as in `constrainedCanvasPointForCanvasPoint:` (0x26cc44..0x26ccf8), not the
displayed crop. Mode 1 changes only the overlay; release uses mode 0
and the exact final sample. Selection is transient and bound to the
specific variant/layer/asset order; native IDs are not serialized.

Before capture, pending adjustments are flushed. Frame replacement,
changed document/tool/variant/layer/viewport, cancellation, Before/After,
read-only variants, and changed source paths or file identities refuse or
cancel publication.
The supported path is limited to the default-lens, unit-aspect geometry
subset. Exact camera active-area, proxy mapping, lens/keystone, source
analysis, native layer creation and original overlay appearance remain to
be reconstructed. The source handle changes native metadata, and the
[repair pixel route](NATIVE_REPAIR_RENDER_NOTES.md) uses it for the supported
single Clone on matching RAW data and single Heal on a verified DNG
sensor basis. Other Heal sources are still metadata-only. Owned Cover roots
never fall back to the legacy normalized circle renderer.
The [brush coverage port](COVER_BRUSH_NOTES.md) now accepts the Viewer
gesture on a matching native grid. After Option-click, a plain stroke
consumes that source, keeps the destination at mouse-down, and publishes
coverage and a new arrow together on release. `VariantBrushLayer
brushModeForCursorTool:` (0x101284038) maps explicit Heal 45 to mode102
and Clone 46 to mode103. New Vec types are 2 and 1 respectively
(0x100f6ae70..80). Mouse-up stops sampling (0x100f6b780..7a8); Shift locks
an axis from the initial view point (0x100f6b7dc..830), and tablet-point
pressure multiplies size only when enabled (0x100f6b100..124,
0x100f6b860..880). On a subsequent stroke, a still-selected arrow reuses
its ID (0x100f6af14..28), preserving the complete Vec table while
extending coverage. Explicit Heal also persists the [updated ownership
map](NATIVE_REPAIR_STROKE_ZONE_NOTES.md), independently of whether any
coverage bytes changed. The temporary source/destination marker does not
preview image synthesis. The unsupported automatic-source Heal mode101
does not fall through to the legacy brush.

## Verification Checkpoint

Source-only placement: commit `32fc639b`. Prepared source session and original
viewer contract: `6230f7b2`. Independent native geometry and frozen coordinates:
`7b6be58c`. No production framework dependency or native repair rendering is
introduced by any of these commits.

Final focused Debug:134 tests, zero failures/skips,13 native references;
16.050 seconds. `/private/tmp/capture-native-source-session-final-focused-debug.log`.
The independent review caught synchronous @Published preview reentrancy; the
session now completes storage transitions before guarded, nonrecursive observer
notification. First-preview release and unconditional observer cancellation
have dedicated regression tests, along with stale-file rejection after preview.

Full unfiltered Debug:1,214 tests, zero failures, one opt-in genuine RAW skip;
416.805 seconds. `/private/tmp/capture-native-source-session-full-debug.log`.
Full optimized Release:1,214 tests, zero failures, the same RAW skip;
210.451 seconds. `/private/tmp/capture-native-source-session-full-release.log`.
All thirteen configured native references execute in both suites, including
every new vector/mutation/session test. Release compiles/links CaptureOneApp.
The geometry oracle is separately compiled/analyzed/reproduced, not a
fourteenth Swift-reference test. After these full runs, only comments/docs and
separately verified standalone reference tooling change, not Swift behavior.

The subsequent saved-geometry, EXIF proxy, rotation drag and clipboard
integration through `5d168487` passes 1,230 tests in each unfiltered Debug
and Release suite with the same one opt-in genuine RAW skip, zero failures
and the thirteen optional native references configured. Logs:
`/private/tmp/capture-native-geometry-final-full-debug.log` and
`/private/tmp/capture-native-geometry-final-full-release.log`. The later
center-relative inverse change (`68721240`) is verified by the two frozen
geometry XCTest cases in unoptimized and optimized standalone builds and
24 focused package tests each in Debug and Release. Focused logs:
`/private/tmp/capture-centered-inverse-package-debug.log` and
`/private/tmp/capture-centered-inverse-package-release.log`.

The verified-frame, source gesture and legacy ownership changes through
`4e1040b3` pass 1,244 tests in each unfiltered Debug and Release suite,
zero failures and the same one optional genuine RAW skip. All thirteen
reference tools were rebuilt and enabled. Logs:
`/private/tmp/capture-native-repair-viewer-full-debug.log` and
`/private/tmp/capture-native-repair-viewer-full-release.log`.

Focused Delete (`a574777d`): 90 tests, no failures or skips, in both
Debug and Release. The selected ordinal is removed without modifying the
survivor, Undo restores the complete asset, and neither a replacement
layer with the same UUID/asset nor a read-only variant permits deletion.
Logs: `/private/tmp/capture-native-repair-delete-debug.log` and
`/private/tmp/capture-native-repair-delete-release.log`. These are command
and transaction checks, not manual AppKit focus or visual parity tests.

The full accumulated suite (through `bfac6652`) passes 1,607 tests in each
unfiltered Debug and optimized Release run with all thirteen reference tools
rebuilt and enabled against the original frameworks: zero failures, one
opt-in genuine RAW skip. Debug: 506.942 seconds; Release: 245.923 seconds.
Skip decomposition under the reference grid: without any environment
variables 75 tests skip; with the six mask, composite, wrapper, refine,
sparse-refine and resize references 45 skip; with all thirteen only the
genuine RAW opt-in remains. That fixture requires a real camera RAW file via
`CAPTURE_FULL_RESOLUTION_RAW_TEST_IMAGE`, and the reference session's Canon
CR3 volume is offline. The same neutral-decode loader contract is covered
unconditionally by SyntheticRAWGuideTests against Apple's installed CFA
decoder. No Swift source changed in this regression; it re-verifies the
accumulated oracle-backed parity surface end to end.
