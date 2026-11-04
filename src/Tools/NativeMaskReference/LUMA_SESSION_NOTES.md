# Luma Range Session And Publication

`LumaRangeSession` owns a frozen native source, committed variant snapshot,
layer/image object identity, source path and document generation. Worker requests
hold only immutable graph/parameter/guide values. They compute a new type-257
cache and complete composed asset off the UI thread, not thumbnail luminance.
The guide must be explicitly computedLuma23 and match the source grid.

Only the current request can show its transient preview. Wrong-result/request
pairs, superseded failures, changed selection/settings/image/document, deleted
layers, Undo and dismissal cannot publish. Cancel clears only its own preview;
it does not restore an old snapshot over newer user work. Apply validates the
source again and publishes the prepared native asset through the existing
atomic file/SQL transaction and one `Luma Range Mask` history group. It does not
recompute a guide or rerasterize the graph on the UI thread just to publish it.

Dialog-only mask visibility now suppresses adjustment observers synchronously,
before their debounce queues model/history writes. Preview display is not an
image adjustment. The display session still restores only the state it owns.

## Additional Original Evidence

Arm64 Main copies `_COLumaMaskDefaultParameters` for new presentation at
0x1000a03bc..0x1000a03d0. ImageProcessing 0x44910 points through the chained fixup
to the 28-byte record at 0x4b578: start20/end235/falloff0..255/radius0/sensitivity50,
invert=false. Radius uses log2(value+1)/exp2(value)-1 slider transformers
(Main 0x10009ff54/0x10009ffa8), range0..300, one fractional digit; sensitivity
is0..100 with integer display. Display Mask is explicitly on at opening
(Main 0x1000a1084..0x1000a108c), regardless of the nib's saved state.

For Add to a compound, AC 0x3d27f0..0x3d280c restores the original numeric
SelectedSubmaskIndex after IP's generic wrapper resets root metadata. The
Luma-specific attachment helper now applies that additional policy. Arbitrary
root sentinel fields are not copied. Generic graph Add remains the separately
verified IP wrapper policy.

Edit resolves operation class11 (AC 0x3d1854..0x3d1884, IP 0x5b1c). With an
indexed selection it must be that child and type257; no fallback to another
Luma child. Negative selection falls back root-first, then ascending children
(IP0x5630/0x5688/0x56e0/0x57e4), not the last Luma. However Main's edit presenter
also requires activeSubmask (0x1000a0218..0x1000a0224). A standalone257 resolves
in the factory but has no active child; IP replacement itself is a no-op with
no children (0x5f34/0x5f68/0x5ff0). The session therefore edits explicit Luma
children and does not invent standalone-root replacement semantics.

Luma guide exclusion differs from Refine: IC0x11dc238..0x11dc2a8 clears a
current/later handle only after resolution and when CDrawBuf+0x150 (cover type)
is zero. Refine clears all current/later handles. Do not silently reuse the
unconditional Refine policy; the runtime cover mapping must be established.

## Verification Boundary

The core focused Debug run passes67 tests, no failures/skips, with all eleven
original-reference tools rebuilt/configured after their temporary executables
were removed: `/private/tmp/capture-luma-session-core-debug.log`. It includes
session cancellation/supersession/provenance, three composition modes, edited
raw parameters, atomic Apply/rollback/reopen/UndoRedo, missing and real cached
PNG guides, native default bytes and restored compound selection, plus native
Luma raster comparisons and existing persistence/initial-attachment tests.

## Dialog Integration

`COLumaRangeViewController` now runs cancellable serialized jobs against the
frozen output23 guide, with busy/error state and current-request publication.
`LumaRangeToolView` opens the session explicitly as a dialog; the registered
inline inspector now contains only a launcher. Merely mounting the inspector
does not acquire a preview, compute an image or change shared mask visibility.
The Layers menu exposes explicit Add/Intersect/Subtract and Luma child targets.

The resource's392x257 content grid and control alignment are reproduced. Radius
is0..300 with the native log2(value+1) transform and one fractional digit;
sensitivity is0..100 with integer display, and arrow/Shift-arrow increments
are1/10. Four numeric fields and the independent inversion Bool retain loaded
parameter bytes/padding. Return/Escape perform Apply/Cancel; outside dismissal
invalidates pending work. A real transfer curve replaces the fake random
histogram. Offscreen AppKit/SwiftUI rendering was inspected at the original size
(`/private/tmp/capture-luma-range-dialog.png`); no original GUI was launched.

Guide exclusion now uses `makeLumaRangeSettings`, not Refine's unconditional
policy. Proven native named roles map adjustment/filled to cover0, clone to1,
heal to2 (AC0x1cc718..0x1cc810 and table0x4a326c). Current/later clone/heal
contributions remain, even with zero arrows. Loaded native Cover/Hdr metadata
is still authoritative: type is stored at+4 in a12-byte version2 header,
including valid nonzero101/102. Supported zero-arrow drawing Covers now have
immutable metadata ownership (see `COVER_ASSET_NOTES.md`), but their raw drawing
is not the native repair result. The guide refuses owned Covers/diagnostics
instead of guessing zero cover from enum/arrows. TODO(original imported covers):
complete native repair/arrow/analysis rendering before enabling their contribution.

The session reserves its layer's preview at opening with the unchanged source
samples, before any worker returns. Refine and Luma also share an exclusive weak
viewer-display lease. A second dialog cannot change or restore over the first.
Real pending controller adjustments are committed/grouped before source capture;
debounced16/100ms callbacks become no-ops rather than crossing Luma's history
boundary. A subsequent genuine/hardware edit synchronously cancels the frozen
dialog and restores temporary display BEFORE the pending adjustment can commit.
Refine uses the same opening flush/cancellation/lease protection and refuses
read-only targets. Internal initial zoom/viewport synchronization is preserved
but cannot seed a spurious first user adjustment.

Read-only review identified the pre-opening pending-edit, during-Apply hardware,
shared display ownership and inline-mount races; these are fixed and have focused
regressions. The reviewed focused Debug run passes129 tests without skips or
failures, all eleven reference tools configured:
`/private/tmp/capture-luma-dialog-reviewed-debug.log`. It includes12 real dialog
tests,11 session tests, Refine guide/settings/display/ownership, original-mask
initial attachment, adjustments and Undo/Redo regressions. The offscreen
dialog render was inspected, not assumed correct from a green test alone.

Native RAW/CFA/WB/ICC/NR pixels, output20's early cut, imported covers,
native histogram binning, submask tree/index selection and full original modal/
custom-control/focus visual parity remain unproven. The layout/control/source
lifecycle implementation does not assert those remaining contracts complete.

## New Empty Layers

A genuinely new adjustment layer with no mask, dimensions, binding, procedural
parameters or loading error acquires a native empty drawing on the source grid.
Its temporary root UUID is stable for that layer object only; preview/Cancel
do not write pixels, dimensions, SQL or files. Apply uses the same graph and
atomic publication; reopen and durable Undo/Redo retain the result. A persisted
empty layer's SQL row is revalidated before capture/publication, so an external
binding change cannot be overwritten by a stale empty runtime model.

This is not a fallback for missing persisted masks or arbitrary dirty/detached
Float masks. Their original metadata cannot be reconstructed safely. Detached
collapse to a primitive still needs owned raw metadata/history support.

The legacy dimensioned-mask/Undo test now waits for the real asynchronous
source-grid operation instead of assuming immediate thumbnail replacement;
its original full-coverage, dimensions and Undo assertions remain. The reviewed
focused Debug run passes92 tests with no failures/skips, all eleven references
configured: `/private/tmp/capture-luma-empty-source-reviewed-debug.log`.

The subsequent unfiltered Debug suite passes1,155 tests with zero failures
(407.675s), all eleven original reference tools configured:
`/private/tmp/capture-luma-dialog-final-debug.log`. The only skip is the explicitly
opt-in genuine RAW fixture, not a native-oracle or Luma test. This verifies the
new empty-source case together with import/export, persisted masks, history,
adjustment timing, native codecs and UI regressions. It does not establish
the still-unproven RAW/ICC/Cover or native visual contracts listed above.

The unfiltered optimized Release suite also passes1,155 tests, zero failures,
one opt-in genuine RAW skip (197.917s), with all eleven reference tools enabled:
`/private/tmp/capture-luma-dialog-final-release.log`. The application executable
is compiled/linked in that run. No behavioral Swift changes follow these full
runs at that checkpoint. Subsequent Cover copy/index implementation and its
independent original-engine readback are documented in `COVER_ASSET_NOTES.md`.
