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

The actual controller/view wiring and Luma-specific developed-guide exclusion
are the next integration step. Native RAW/CFA/WB/ICC/NR pixels, output20's early
cut, native histogram binning and full original modal/keyboard/visual parity
remain separate unproven contracts; this session does not assert them complete.
