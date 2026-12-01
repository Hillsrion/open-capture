# Native Mask Reference Oracle

Luma Range: [verified threshold kernel and cached type-257 assets](LUMA_RANGE_NOTES.md).
The developed-guide FeatherFast/raw-guide Refine raster stages are also verified;
original RAW/type-23 development pixels remain explicit parity gaps. The
[connected Luma session/dialog](LUMA_SESSION_NOTES.md) now uses the verified
raster stages, source-grid guide, native assets and atomic Apply/Cancel history.
The original submask tree, imported covers and exact modal/custom-control parity
are not claimed complete.

Flat type-255 compounds now have a [verified codec and six-mode raw Gray8
composition implementation](COMPOSITE_NOTES.md), including an optional tenth
oracle (`CAPTURE_NATIVE_COMPOSITE_REFERENCE`). This does not yet connect the
establish whole-viewer GPU cover/opacity parity. The Luma dialog now uses these
graph primitives rather than replacing a source mask with thumbnail coverage.
The [original ImageProcessing add/replace/remove wrapper](COMPOSITE_WRAPPER_NOTES.md)
has an eleventh optional oracle (`CAPTURE_NATIVE_COMPOSITE_WRAPPER_REFERENCE`),
including native root/child UUID alias and selection/name evidence.

Supported 255/257 assets now have [layer/history ownership and atomic native
persistence](NATIVE_ASSET_INTEGRATION_NOTES.md), including document reopen and
cross-image snapshot transfers without flattening. Luma component add/edit and
Refine/Feather on a compound or parametric selection are connected (the
measured dialog chain, Main 0x1012cfff0/0x100f14904); other selected-component
tools and original developed-guide pixels remain explicitly outstanding.
The [wrapper-compatible graph editor](COMPOSITE_WRAPPER_NOTES.md) now supports
add/replace/remove and one-step atomic application history, including attached
collapse to drawing/gradient/Luma without flattening the other components.
Committed drawings/gradients can now receive a computed Luma cache in Add,
Intersect or Subtract mode, using exact read-only SQL/native-root acquisition.
The dialog is wired. A truly new, empty layer uses an owned native empty drawing
on the source image grid, without creating a durable binding until Apply.
Arbitrary detached/dirty primitive masks and missing persisted roots remain refused.
Guide sources now have [explicit Refine-20/Luma-23 destination and cache
policies](LUMA_GUIDE_DESTINATIONS.md), with ordinary rendering kept separate.
The isolated [zero-arrow Cover oracle](COVER_NOTES.md) verifies native metadata
for types0/1/2/101/102 and indices0..31. Strict [Cover ownership and transfers](COVER_ASSET_NOTES.md)
now preserve supported descriptors through model/history/session and copy/export
remapping. [Ordered native vectors and committed metadata edits](NATIVE_COVER_ARROW_EDIT_NOTES.md)
add exact Vec ownership and native-verified Delete/Clear/SetPlacement operations,
including atomic history and whole-stack conflict protection. Moving or
deleting a selected source handle is now wired in the supported viewer path;
native repair pixel synthesis remains separate work.
Original output-20 early cuts and RAW/ICC pixel parity remain unproven; this
split does not establish original RAW/ICC pixels. The old thumbnail-based Apply,
random histogram and inert Cancel have been replaced; see the session notes.
Full vector/source-session regression (2026-11-05):1,214 tests in each unfiltered
Debug and optimized Release suite pass with all thirteen reference tools
enabled; only the opt-in genuine RAW fixture is skipped. Details/logs and the
remaining viewer/render boundaries are in `NATIVE_REPAIR_VIEWER_NOTES.md`.
The separate [native arrow oracle](COVER_ARROWS_NOTES.md) proves bounded Hdr/Vec
metadata, Cover2-to0 arrow retention and copy-returning mutation effects. It is
the thirteenth optional reference (`CAPTURE_NATIVE_MASK_COVER_ARROWS_REFERENCE`);
application integration uses independent Swift code, not native runtime calls.
The [original repair viewer caller contracts](NATIVE_REPAIR_VIEWER_NOTES.md)
establish raw-pixel coordinates, source-handle selection and mode1-drag/mode0-
release. The viewer uses a verified full-source frame and a transient source
session, without writing during preview or reusing proxy coordinates.
The [independent native geometry oracle](GEOMETRY_NOTES.md) now establishes
guarded public-settings initialization and original raw/canvas sample coordinates.
Frozen original outputs verify the Swift default-lens, unit-aspect geometry
port offline. Saved rotation, flip and raw crop center now feed the shared
renderer and controls. This does not prove native crop constraints, viewport
composition or pixel resampling equivalence.
The optional `geometry ... crop-limit` oracle separately measures the
original centered crop limiter against the rotated image footprint; the
original does not run it for every valid saved crop.
The [original Cover Clear Mask wrapper](COVER_CLEAR_NOTES.md) is verified
separately from Clear Repair Arrows and is connected to the layer inspector
for supported Cover roots. `cover-arrows.c` must be rebuilt to run its newer
`clear-mask` comparison token as well as source placement.

Optional macOS arm64 test tool. Loads the original ImageCore in an isolated
process; never launches Capture One or opens a session/catalog database. The
reconstructed application has no dependency on this tool or the private framework.

From the repository root, with the original application available:

```sh
frameworks="$PWD/Capture One.app/Contents/Frameworks"
imagecore="$frameworks/ImageCore.framework/Versions/A/ImageCore"
clang -Wall -Wextra -Werror src/Tools/NativeMaskReference/main.c \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-mask-reference
CAPTURE_NATIVE_MASK_REFERENCE=/private/tmp/capture-native-mask-reference \
CAPTURE_NATIVE_IMAGECORE="$imagecore" \
  swift test --package-path src --disable-automatic-resolution \
  --filter 'NativeMaskEngineGoldenTests|NativeMaskWriterTests|CatalogExportMaskPackageTests|LayerMaskPersistenceTests'
```

The executable needs the framework search path for the original engine's
`@rpath` dependencies. Symbols and ABI addresses are recorded in `main.c`.
The tests normally run without this engine; only the explicitly opt-in oracle
test is skipped when neither environment variable is supplied.

`generate-empty` and `generate-filled` produce genuine `IC_MaskSave64` goldens,
315 and 327 bytes respectively, from an 8x8 draw buffer with UUID
`11111111-1111-4111-8111-111111111111`. Generated output is opened exclusively;
an existing file is never overwritten. `check-empty` / `check-filled` load a
provided synthetic mask pack read-only and require the exact ordered UUID list,
root count, constant coverage, and all 64 pixel samples per root. A wrong expected
UUID is also tested to ensure the oracle does more than accept the container.

```sh
/private/tmp/capture-native-mask-reference "$imagecore" generate-empty /private/tmp/new-empty.comask
/private/tmp/capture-native-mask-reference "$imagecore" check-empty /private/tmp/new-empty.comask \
  11111111-1111-4111-8111-111111111111
```

Native-generated fixture bytes live in `NativeMaskEngineGoldenTests.swift`.
The Swift codec's repeated-clone-plus-retained-root outputs are 627/655 bytes,
and the original engine confirms three distinct roots with unchanged pixels.
The package integration test additionally creates genuine native inputs, exports
both managed and referenced catalog packages, reopens their SQL and checks the
published archive's three fresh local roots plus retained retouch root against
those persisted UUIDs. Source archives/database bytes must remain unchanged.

`generate-pattern` / `check-pattern` additionally cover a nonconstant 128x128
Gray8 input with four native 64x64 Delta-compressed tiles. The formula is
`UInt8(x*17 + y*29 + (x/16)*23 + (y/16)*37)`. The genuine 11,519-byte save
is embedded in `NativeMaskPatternFixture.swift`; repeated clones with the
retained source use 11,855 bytes and share the original block table. Every one
of the 16,384 pixels per root is checked, including through both published
package layouts and their reopened SQL identities. The bitmap input ABI is
a narrowly inspected read-only scalar view, not a general C++ object factory.
The independent Swift decoder also restores the golden's pixels without this
framework. Package tests now reopen the application image graph and compare
the loaded local-layer Float coverage/dimensions with the same expected pixels.
`generate-edge` / `check-edge` use the same formula on a non-square 65x70
bitmap. Its 3,726-byte native save covers partial right/bottom tiles (including
a single-column tile), different compressed block lengths and clipped row strides.
All 4,550 pixels are checked by both engines, before/after cloning and through
both published package layouts. The scalar bitmap oracle refuses non-arm64 builds.

`NativeMaskWriterTests` additionally checks independently written Swift raw/RLE
packs and new roots added to genuine Delta packs, not just cloned native bytes.
Constant 8x8 Swift saves match the original save goldens byte-for-byte.
`LayerMaskPersistenceTests` checks a drawing saved through real file publication,
SQL UUID binding and application reopen before the original engine verifies all
16,384 pixels. The production writer has no dependency on this oracle. Native
Delta encoder candidate selection and stale history-block/root collection remain
pending; successful coverage reload is not compression byte parity.

Remaining parity: procedural geometry authoring, compound submasks and composite
recompilation, and face/luma masks. Supported procedural coverage is described
below; neither that coverage nor constant-mask loading establishes whole-renderer
visual equivalence. Do not replace the reconstructed renderer with calls into
this reference framework.

## Procedural Mask Oracle

`parametric.cpp` creates linear/radial masks through the exported APIs and
fractional ConstantFill masks through the UUID-gated native method on a genuinely
constructed, manager-owned draw buffer. It saves, loads, then native-saves the
effective state and evaluates its full-image rectangle under the original owned
shared mutex. No CDrawBuf objects or mutexes are fabricated. Every private call
requires arm64 LC_UUID `DFACE8CC-189A-3559-BF5B-A7A652FFCBBB`.

```sh
clang++ -std=c++17 -Wall -Wextra -Werror src/Tools/NativeMaskReference/parametric.cpp \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-parametric-mask-reference
CAPTURE_NATIVE_PARAMETRIC_MASK_REFERENCE=/private/tmp/capture-native-parametric-mask-reference \
CAPTURE_NATIVE_IMAGECORE="$imagecore" \
  swift test --package-path src --disable-automatic-resolution \
  --filter 'NativeParametricMaskTests|DatabaseNativeMaskLoaderTests|LayerMaskPersistenceTests'
```

Direct invocation: `parametric ImageCore linear|radial|constant width height
parameters.bin output.comask output.gray8 [samples] [seed=UInt32]`. Inputs are
exact-sized little-endian chunks: five Float32 linear values (two pixel-coordinate
endpoints and midpoint), seven Float32 radial values (center, two relative axis
vectors, inner ratio) plus UInt32 inversion, or one Float32 constant. Dimensions
are limited to 1...4096; output files are exclusively created. `samples` uses
independent public IC_MaskSampleInt 1x1 requests instead of a full rectangle.
These two contracts intentionally have different noise and Float coordinate
rounding. `seed=` sets the inspected effective RandSeed field under its owned
mutex after load, before native serialization/rasterization, isolating arithmetic
from the native cache allocator.

Fourteen offline original archives and every Gray8 pixel are frozen in
`NativeParametricMaskFixture.swift`: diagonal midpoint/bias/clamp paths,
degenerate endpoints, radial inversion, swapped/small axes, undithered seed-zero
branches, and fractional or unclamped constant fills. Optional tests compare 64
deterministic randomized geometries in both rectangle and point-sample modes
(128 comparisons), including
129x70, single-axis images, and seeds 0, 1, UInt32.max, 0x80000000, 7, 0x12345678.
Float32 operation order, polynomial quantization and wrapping noise state are
independent Swift code, not linked native production calls.

Document tests load original linear/radial/constant packs through session SQL into
both variants and renderer settings. The linear integration case additionally
verifies that opacity-only saves preserve exact bytes and painting creates a new
drawing UUID while the procedural source survives for other variants and durable
Undo/Redo. Authored linear/radial geometry, immutable procedural versions and
durable history across database reopens now have dedicated integration cases;
all fourteen archives are tested for conversion and retained-root pixels.
Explicit same-UUID drawing conversion
updates MaskType and removes procedural chunks instead of writing an ignored Map.

Remaining parity: original transient cache-ID reseeding during gradient load
(MakeLinearGradient 0x1256814...6820, radial 0x125782c...7838), full original
document lifecycle/visual validation, composite/face/luma evaluation, Gray16/Float, and extreme axes
whose derived coefficients overflow. Serialized effective seeds are evaluated
deterministically; native load-order cache state is not invented. Pixel edits
flatten only the changed mask into a new drawing version; unchanged parameters
are retained. Unsupported semantics fail explicitly and remain documented in code.

Procedural-reader baseline on 2026-10-09 with the optional original-engine oracles enabled:
full Debug suite 861 tests, one external RAW fixture skip, zero failures;
focused Release mask/persistence/refinement suite 171 tests, zero failures.
Independent read-only review found no actionable regressions in this slice.

### Editable Procedural Masks

`NativeMaskArchive.ProceduralParameters` retains the exact payload, effective
seed, signed zeros and arbitrary radial inversion word. The native v3 writer
reproduces all fourteen frozen archives byte-for-byte. It can append or replace
procedural roots in mixed drawing/procedural packs without discarding unrelated
chunks or compressed drawing blocks. Copy-on-write edits preserve source userdata
and composition parameters while keeping the old root available for shared
variants and history.

`parametric ImageCore check-linear|check-radial|check-constant width height
expectedparams.bin input.comask output.gray8 [samples] [seed=UInt32] [uuid=UUID]`
loads a synthetic Swift-authored pack read-only. It checks the selected native
UUID, type, dimensions and all raw parameter bytes using native getters, then
returns every Gray8 pixel. Wrong parameters, UUIDs or dimensions must fail before
creating output. Seed override isolates arithmetic from transient native load-ID
reseeding; it is not evidence of original cache-allocation lifecycle parity.

`GradientMaskGeometry` restores source-normalized editable handles from native
parameters. Linear start/end are 100%/0%; radial `radius` carries normalized
diameters. No-op edits preserve raw parameters. Translation preserves untouched
linear midpoint and radial axis/ratio words; radial rotations retain original
axes except when native minimum-axis correction requires the effective ellipse.
Pixel painting explicitly rasterizes only the changed mask.

Gradient previews use the native-equivalent evaluator asynchronously without
changing committed pixels, history, exports or disk. Superseded, cancelled,
failed or wrong-target results cannot publish stale coverage. Release commits one
transaction, publishes a fresh immutable root and SQL UUID, and rolls back the
model/file/history on failure. The viewer projects handles and sampled radial
guides through the exact ImageCore geometry pipeline, including crop, flips,
rotation, keystone, fit margins, zoom and pan; off-image handles are not clamped.

TODO(original UI/performance parity): native modifier semantics and arbitrary
axis resizing, original visual/modal/keyboard validation, mask-cache seed
allocation, GPU/cooperative preview cancellation, composite/face/luma and
cross-resolution transforms remain explicit code comments. The original GUI and
user documents/preferences are never opened or modified by these checks.

Editable-gradient verification on 2026-10-09: the complete Debug suite passes
938 tests with zero failures; only the explicitly external-camera RAW fixture
is skipped. All six original-engine reference tools are enabled. The focused
gradient/writer/loader/document suite passes 96 tests without skips or failures.
Regressions cover stationary asymmetric clicks, nearest overlapping handles,
coincident feather controls, immutable file/SQL versions, failed-save rollback,
raw midpoint/axis/ratio/flag retention and same-UUID graph/document invalidation.
Zoom, pan, viewer size and all geometry inputs invalidate captured drag mappings.
Logs: `/private/tmp/capture-gradient-final-debug.log` and
`/private/tmp/capture-gradient-final-focused.log`.
The optimized Release mask/gradient/refinement/guide/history suite also passes
324 tests with zero failures and the same external RAW skip, with all six native
oracles enabled (`/private/tmp/capture-gradient-final-release.log`). Unverified
native hit-target tolerance and coincident-handle affordances remain code TODOs,
not claims of original visual parity.

## Native Invert / Fill / Clear Commands

`operations.cpp` calls exported `IC_MaskInvert`, `IC_MaskFill` and
`IC_MaskClear` on a read-only synthetic archive. It selects a unique root
(optionally `uuid=UUID`), owns all returned handles, and exclusively creates the
resulting archive and full-rectangle Gray8 raster. The optional source seed
override isolates native load-cache reseeding while testing whether each command
preserves that seed. Private manager/draw-buffer access is guarded by the same
inspected arm64 LC_UUID as the parametric oracle. No original GUI, preferences or
user document is opened or changed.

```sh
clang++ -std=c++17 -Wall -Wextra -Werror \
  src/Tools/NativeMaskReference/operations.cpp \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-mask-operations-reference
/private/tmp/capture-native-mask-operations-reference "$imagecore" \
  invert synthetic.comask new-inverse.comask new-inverse.gray8 \
  uuid=11111111-1111-4111-8111-111111111111 seed=7
CAPTURE_NATIVE_MASK_REFERENCE=/private/tmp/capture-native-mask-reference \
CAPTURE_NATIVE_MASK_OPERATIONS_REFERENCE=/private/tmp/capture-native-mask-operations-reference \
CAPTURE_NATIVE_IMAGECORE="$imagecore" \
  swift test --package-path src --disable-automatic-resolution \
  --filter 'NativeMaskOperationTests|NativeParametricMaskWriterTests|LayerMaskPersistenceTests'
```

Recovered semantics, independently checked against the original:

- `CDrawBuf::Invert` (0x125333c) complements drawing Gray8 bytes. It preserves
  procedural masks: swaps linear endpoints and replaces the raw Float32 midpoint
  with `1 - midpoint`; complements the raw constant Float32; normalizes and
  toggles radial UInt32 inversion flags. Other raw axis/ratio words and the seed
  remain unchanged. Dithered inverse coverage is not generally `255 - oldPixels`.
- `CDrawBuf::Fill` (0x1253bfc) fills grayscale holes inside drawing contours,
  preserving boundary coverage. `BoundRect` uses 64x64 subblock bounds. The
  eight-connected propagation performs at most six directional sweeps, scanning
  each row in both directions, with early exit after two stable sweeps. A winding
  channel fixture distinguishes this cap from an unlimited flood-fill. Only an
  empty drawing becomes fully opaque. Procedural types 1/3/4 reject Fill with
  error 202; `MOVariant` checks `hasFillMaskSupport` before dispatching it.
- Native allocation is not recoverable from pixels alone. A referenced all-zero
  block counts toward `BoundRect`, unlike an absent or constant-zero tile. The
  first Fill leaves its coverage zero but canonicalizes allocation; a SECOND
  Fill then produces opaque coverage. `drawingAllocation(for:)` reads validated
  Map tags, and the editor retains that source allocation when runtime coverage
  still matches the persisted drawing. Clear/Fill publish canonical allocation
  changes even if every resulting pixel is unchanged. A native-verified zero-block
  fixture checks both operations, successive Fill and durable Undo/Redo.
- `IC_MaskClear` (0x11d60d8) copies the buffer with the clear flag: dimensions
  survive, the result is an empty type-0 drawing, not a missing mask UUID.

`LayerMaskEditor` exposes the commands through the Layers context menu with
read-only/live-object/unsupported-target and preview-ownership guards. Attached
edits publish a fresh immutable root before SQL, inherit native userdata and
composition metadata, and commit one history group. Clear forces a representation
change even for an all-zero procedural source. Runtime pixel no-ops still reconcile
attached bindings: another pixel-only producer may have cleared the descriptor
without yet changing the persisted root. Genuine no-ops retain UUID/archive bytes
and the Redo branch; failed publication restores model, file, SQL and history.
An empty local layer uses source dimensions, never a preview/luminance sample count.
Representation-only changes also set `ZISMODIFIED`, even if coverage is identical.
SQL receives that flag in the publication transaction; the runtime dirty flag is
set only after success. Clean genuine no-ops and failed saves remain clean, and
Undo restores the previous dirty flag together with the original allocation.

Remaining original parity is intentionally explicit in code: compound/face
submask selection, repair-arrow payloads, differing
mask resolutions, native gesture/modifier behavior and original visual/modal
validation. Unknown userdata is retained rather than guessed or blindly stripped.
The application does not depend on the original framework or these optional tools.
The Rasterize command has separate evidence and verification in
`RASTERIZE_NOTES.md`; neither a full-rectangle preview nor a guessed 64x64
evaluation is an acceptable substitute for its native 512x512 request contract.

Final mask-command verification on 2026-10-23: the complete Debug suite passes
961 tests, and the optimized Release mask/gradient/refinement/guide/history suite
passes 347 tests. Both runs enable all SEVEN native reference tools and report
zero failures. Each skips only the explicitly opt-in external-camera RAW sample.
The focused command/writer/document suite passes 59 tests without skips or failures.
Regression coverage includes native allocation-only edits, clean dirty-flag
publication, failed-save rollback, repeated Fill, procedural Clear, editable
inversion and durable Undo/Redo. Logs:
`/private/tmp/capture-mask-commands-final-debug.log`,
`/private/tmp/capture-mask-commands-final-release.log` and
`/private/tmp/capture-mask-commands-final-focused.log`.
These baseline checks predate the Rasterize implementation below. They prove
their tested command/persistence contracts, not original GUI visual parity or
full application completion.

## Rasterize Pixel Oracle And Layers Command

`operations.cpp` also accepts `rasterize`. It invokes actual `IC_MaskRasterize`
before native save/full-rectangle reads of the resulting DRAWING, never merely
returning a procedural preview. `NativeMaskRasterization` independently ports
procedural BoundRect, fixed 512x512 requests with source-origin seed resets, and
stride-512 copying clipped only at storage boundaries. The existing `raster()`
method remains the full-rectangle preview evaluator. A caller's small output
limit does not incorrectly reject the required 262144-pixel internal scratch.

`DrawingMask.zeroPadEdges` models classification over full 64x64 storage blocks,
including off-image zero padding. This is deliberately distinct from Fill on an
empty drawing, whose exact constant-Map save goldens remain unchanged. Explicit
Rasterize changes a procedural root to type 0 even for identical coverage; an
already-drawing source is a CopyLocked/no-op and retains its allocation flags.

The Layers command creates a new immutable drawing/SQL binding, restores editable
native parameters on Undo, reapplies the stored drawing on Redo and survives
document reopen. Dirty flags include representation-only edits. Failed saves
restore model/SQL/file/history; stale, read-only, opaque, repair/background and
preview-owned targets are refused before publication. This is the supported
adjustment-layer slice, not inferred completion of native AI generation/face/composite or
repair metadata, cross-resolution transforms or original GUI/modal behavior.

Original-engine comparisons cover all 14 procedural goldens, 511/512/513 edges,
zero/nonzero/max seeds, signed/tightened bounds, native constant wrapping and padded
edge storage. Original CopyLocked reads also verify Swift-authored drawing blocks.
The document test reads the ACTUAL `ZVARIANTLAYER.ZMASKUUID` and selects that root
from the published multi-root pack through the original engine, checking every
pixel while retaining the old procedural root for Undo and other variants.

Rasterize verification on 2026-10-23: the complete Debug suite passes 983 tests
and the optimized Release mask/gradient/refinement/guide/history suite passes
369 tests, with all seven original-reference tools enabled. Both report zero
failures and skip only the explicit external-camera RAW sample. The initial
focused engine/writer/document suite passes 88 tests; the final document suite
passes 40, including the actual SQL-UUID/native multi-root read and target guards.
Logs: `/private/tmp/capture-native-rasterize-final-debug.log`,
`/private/tmp/capture-native-rasterize-final-release.log`,
`/private/tmp/capture-native-rasterize-focused.log` and
`/private/tmp/capture-native-rasterize-sql-focused.log`.
This baseline predates the AI cleanup verification below. It verifies the covered
rendering/storage/transaction contracts, not unsupported mask kinds or original
GUI visual/modal parity.

## Native AI Metadata Wrapper Oracle

`metadata.mm` additionally loads the original ImageProcessing framework and
invokes actual LocalAdjustmentMask wrappers, not a reimplementation of their JSON
policy. Both inspected arm64 LC_UUIDs are checked before private Objective-C calls;
genuine ICMaskHandle instances own their native handles through ARC. No original
GUI or user document is opened. Input archives are bounded/read-only; output
archives and type-1 metadata files are exclusively created.

```sh
clang++ -std=c++17 -fobjc-arc -Wall -Wextra -Werror \
  src/Tools/NativeMaskReference/metadata.mm -framework Foundation \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-mask-metadata-reference
/private/tmp/capture-native-mask-metadata-reference "$imagecore" \
  "$frameworks/ImageProcessing.framework/Versions/A/ImageProcessing" \
  remove synthetic.comask cleaned.comask cleaned.metadata
```

Supported commands are `remove`, `clear`, `rasterize`, `invert` and `fill`, with
optional `uuid=UUID` selection for a multi-root pack. Tests opt in using
`CAPTURE_NATIVE_MASK_METADATA_REFERENCE`, `CAPTURE_NATIVE_IMAGECORE` and
`CAPTURE_NATIVE_IMAGEPROCESSING`. Document tests additionally use the existing
mask/operations reference variables; full verification enables all eight tools.

The verified rule is exact: only MaskGenerator values AISubject, AIBackground and
AISkin cause removal of the top-level MaskGenerator and SkinOptions keys. AISelect,
unknown generators, malformed/non-dictionary JSON and opaque bytes are untouched.
Two ordered Foundation pretty-printed setter round trips match the original.
Unserializable intermediate numbers are refused before publication without
exposing the original Objective-C exception to the reconstructed application.

Clear/Rasterize apply cleanup; Invert/Fill do not. Copy-on-write metadata-only
publication preserves raw drawing allocation, maps, blocks, parameters and
composition metadata rather than accidentally rasterizing them. The old source
and unrelated variants keep their exact metadata. Actual edits mark the variant
modified; genuine no-ops and failed updates preserve clean flags/history/Redo.
The metadata is UserInfo.Name, not the SQL layer display name. The original wrapper
tests, source-frame preservation tests and real temporary-session Undo/Redo/reopen
tests establish these contracts; AI generation and unsupported masks remain gaps.

AI cleanup verification on 2026-10-23: the complete Debug suite passes 1012 tests;
the optimized Release mask/gradient/refinement/guide/history suite passes 398 tests.
All eight original-reference tools are enabled; both runs have zero failures and
skip only the explicitly external-camera RAW sample. The focused suite passes
95 tests, and the final original-wrapper suite passes six, including the added
multi-root selection check. Logs:
`/private/tmp/capture-native-mask-metadata-final-debug.log`,
`/private/tmp/capture-native-mask-metadata-final-release.log`,
`/private/tmp/capture-native-mask-metadata-focused.log` and
`/private/tmp/capture-native-mask-metadata-interop.log`.
These are the supported metadata/rendering/publication contracts, not proof of
AI generation, compound/face/repair geometry or original GUI/modal equivalence.

## Feather Pixel Oracle

`feather.c` independently calls the exported `IC_MaskCreateFromBitmap`,
`IC_MaskFeather` and `IC_MaskSampleInt` APIs. It reads an exact-sized Gray8 input,
requires a distinct output handle, checks that every source pixel is unchanged,
and writes every result pixel to a new, exclusively created raw Gray8 file.
It never opens an application document. Width/height are limited to 1...2048
and radius to 0...100. The production Swift implementation uses no native calls.

```sh
clang -Wall -Wextra -Werror src/Tools/NativeMaskReference/feather.c \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-feather-reference
CAPTURE_NATIVE_FEATHER_REFERENCE=/private/tmp/capture-native-feather-reference \
CAPTURE_NATIVE_IMAGECORE="$imagecore" \
  swift test --package-path src --disable-automatic-resolution \
  --filter 'NativeDrawingMaskFeatherTests|MaskRefinementEngineTests|MaskRefinementSessionTests'
```

Direct invocation is `capture-native-feather-reference ImageCore input.gray
output.gray width height radius`. Input/output contain exactly width*height
bytes, row-major, without headers. Existing output files are never overwritten.

Seventeen offline SHA-256 goldens in `NativeDrawingMaskFeatherTests.swift`
cover every pixel of genuine original-engine outputs: small-radius branches,
filled/impulse/patterned masks, single-row/column and nonsquare borders,
radius 100, and seeded random 513x513 masks crossing native tile boundaries.
The optional oracle additionally compares all pixels of independent random
17x11 and 33x7 inputs at seventeen integer/fractional radii. Random data uses
UInt32 seed 0x12345678, wrapping LCG `seed*1664525+1013904223`, high byte first.
The large random goldens detect rare one-level Gray8 differences caused by
substituting libc erf/erfc for the native CNumUtil::erfcx approximation.

`MaskRefinementSessionTests` checks genuine nonsquare 9x5 stripe output through
viewer-only preview, real Apply/file/SQL publication, durable Undo/Redo UUIDs,
and closing/reopening the session database. Expectations are original pixels,
not outputs generated by the reconstructed kernel. Remaining parity: native
512x512 sparse-bound scheduling/SIMD performance, Gray16/Float document formats,
and RAW-guided Refine (a different operation). The dialog's upstream radius path
is now traced: original POSliderControl.value.floatValue -> requestedFeatherAmount
-> unchanged Double command argument -> Float radius (main binary
0x100f152cc..0x100f15488; AppCoreShared 0x27c498). Its default 10 and remembered
Float radius are independently reconstructed from loadWindow/applyFeather and
the nib's 0...100, one-fractional-digit settings, not inferred from blurred pixels.

## Refine Raster Characterization

`refine.cpp` invokes the private static `CRefineMask::Run` raster stage at
`0x1292bcc`, with genuine constructed/destructed CImageBuffer objects. Its
private addresses are gated by ImageCore's inspected arm64 LC_UUID
`DFACE8CC-189A-3559-BF5B-A7A652FFCBBB`. It refuses other builds before any private call.
Inputs are interleaved little-endian RGB16 (format 3) and Gray8 (format 12);
the destination is Gray8. Epsilon is 32, as in IC_MaskRefine at 0x11d6eb4;
the final true argument requests the native square-root guide transfer:
`UInt16(trunc(sqrt(Float(channel) * 65535)))` (0x129377c..0x1293788 sets
Float bits 0x477fff00; 0x1293b48..0x1293bac multiplies, sqrt then FCVTZU).
The raster executable accepts dimensions 1...2048 and radius 0...300, checks both
inputs unchanged, and exclusively creates its raw output file.

```sh
clang++ -std=c++17 -Wall -Wextra -Werror src/Tools/NativeMaskReference/refine.cpp \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-refine-reference
CAPTURE_NATIVE_REFINE_REFERENCE=/private/tmp/capture-native-refine-reference \
CAPTURE_NATIVE_IMAGECORE="$imagecore" \
  swift test --package-path src --disable-automatic-resolution \
  --filter 'NativeMaskRefine|NativeDrawingMaskRefine'
```

Direct usage: `capture-native-refine-reference ImageCore guide.rgb16le input.gray
output.gray width height radius`. Twenty-four genuine SHA-256 goldens freeze
all pixels across integer rounding, downsampling thresholds, the maximum radius,
RGB color boundaries and nonsquare buffers. `NativeDrawingMaskRefine` now matches
all those original pixels independently, without loading the private library.
Eighty-six additional opt-in random RGB/Gray8 cases compare every output byte
at fifteen radii across scales 1/2/4/8, single-row/column masks and all four
native tile sizes (128/256/512/1024).

The independent pipeline includes thirteen RGB moments, coefficient fitting,
both fractional/integer spatial passes, reduction and coefficient enlargement.
It retains native physical strides, contiguous-plane base alignments and buffer
swaps: even those scratch details can change the final rounded Gray8 pixel.
Resource bounds permit dimensions up to 16384 and at most 64M raster pixels;
these are application safety limits, not inferred native image-size rules.

Full `IC_MaskRefine` additionally generates the RGB guide through
ProcessHighresImage (output type 20), with the current and later layers disabled.
The reconstructed guide producer and its recovered settings contract are
described below. These synthetic RGB raster fixtures alone do not certify RAW
decoding, native guide pixels, or CDrawBuf's sparse-mask border/tile path.

### Sparse Drawing Refine

`refine.cpp` additionally supports `sparse` to invoke the actual document
`CDrawBuf::Refine` entry at 0x125a7cc, rather than the static raster `Run` entry.
It constructs/destructs two genuine 0x230-byte CDrawBuf objects with the native
0x1249490/0x1249158 functions and a live atomic cache counter; it does not fake
their mutexes or alter application-owned objects. `MaskFromImage` at 0x1252928
creates the Gray8 tiled source. `GetSampleInt` at 0x1259e1c checks every output
pixel and verifies the source is unchanged. The same UUID gate applies.

```sh
clang++ -std=c++17 -Wall -Wextra -Werror src/Tools/NativeMaskReference/refine.cpp \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-refine-sparse-reference
CAPTURE_NATIVE_SPARSE_REFINE_REFERENCE=/private/tmp/capture-native-refine-sparse-reference \
CAPTURE_NATIVE_IMAGECORE="$imagecore" \
  swift test --package-path src --disable-automatic-resolution \
  --filter NativeDrawingMaskSparseRefineTests
```

Direct usage: `capture-native-refine-sparse-reference ImageCore sparse
guide.rgb16le input.gray output.gray width height radius`. The oracle accepts
only exact-sized synthetic RGB16/Gray8 inputs and a new, exclusively created
output, with the same 1...2048 dimensions and 0...300 radius bounds as raster Run.

`NativeDrawingMaskRefine.refineDrawing` independently reproduces this tiled
Gray8 path. `refine` retains the static entry's distinct border/tile contract;
its original goldens must not be replaced with drawing-mask expectations.
The document adapter and checked dialog request use `refineDrawing`.

The sparse worker differs in three verified ways:
- Edge tiles retain their full native 128/256/512/1024 square core; only the
  final write is clipped. Internal Float planes use that full core plus the
  processing halo, not the clipped image dimensions (0x1267fdc...0x1268038).
- Mask samples mirror once without repeating the edge, then become zero
  beyond that reflection (`GetRectReflectedLocked`, 0x124d1d8). Guide samples
  mirror once then clamp (`ICPP_CopyBorder_16u_C3R`, 0x1268238).
- The constant shortcut checks the entire preparation window before reading
  RGB or shrinking the valid region (0x1268130...0x12681f8). A nonzero uniform
  document is not necessarily a constant window when its halo reaches zeros.

For an axis of length N, the one-reflection coordinate is `-t` for `t<0`,
`2*N-2-t` for `t>=N`, otherwise `t`. Invalid reflected mask coordinates read
zero; guide coordinates clamp to `0...N-1`. This is not a periodic mirror.
The distinction is observable even for a 9x9 uniform mask or a 1x1 document.
The genuine 9x9 RGB16=8192/radius=8 drawing golden is also checked through
preview, checked/nonthrowing processing, Apply/file/SQL, grouped Undo/Redo
and database reopen; it differs from the static raster golden.
Seventeen seeded random original goldens compare complete output buffers across
all four scales, all four tile sizes, single-row/column documents and right/bottom
partial tiles. The 1025x3/radius=63 case specifically crosses the 1024 core;
smaller radii at that width exercise different native tile sizes, not the 1024
boundary. Opt-in tests rerun these same cases through the sparse oracle and
compare every byte while requiring both source files to remain unchanged.

TODO(original parity): this entry covers flattened Gray8 tiled masks produced
by MaskFromImage, not native procedural/compound/face-mask evaluation or
Gray16/Float formats. The dense application representation scans constant
windows rather than retaining native 64x64 sparse block indices/BoundRect
scheduling. That storage/performance distinction must not be mistaken for
different pixel-border rules. Native RAW guide production remains separate.

### Coefficient Oracle

`capture-native-refine-reference ImageCore coefficients moments.float32le
output.float32le count` isolates the optimized REF fit entry at 0x128e27c.
The inspected ABI has no C++ this pointer despite its mangled symbol: four
mean buffers are overwritten in place, followed by nine const moment planes,
with Float32 regularization=1024 and diagonal correction=1/4096.

The exact-sized input has thirteen planar little-endian Float32 arrays, each
of `count` samples: R, G, B, P, RR, GG, BB, RG, RB, GB, RP, GP, BP. The output
has four planes: aR, aG, aB, b. Count is limited to 1...1024. Nonfinite input
is rejected; the original const moment planes must remain unchanged. Outputs
are exclusively created. This entry checks the solve independently of uncertain
resampling, border scheduling or guide generation; it does not replace the
complete raster oracle above or link proprietary code into the application.
`coefficients-simd` selects the inspected f32x4 entry at `0x128f758`, with the
same planar format and a minimum count of four.

`NativeMaskRefineCoefficients` is now an independent finite-Float32 implementation
of that fit and nearest-even Gray8 reconstruction. Its offline five-sample golden
checks four genuine coefficient bit patterns. The opt-in coefficient tests compare
all 348 REF coefficient Float32 bit patterns in nine batches (sizes 1, 3, 4, 5, 7,
8, 9, 17, 33), covering original scalar/vector lanes/tails, constant moments and
low/high RGB ranges, plus 332 SIMD bit patterns for the seven batches of at least
four samples. They additionally reject malformed/oversized/nonfinite oracle
inputs and protect existing outputs. This certifies the moment-to-coefficient
stage under the measured default debug/FP state, not the complete Refine operation.

### Spatial Box Oracle

`capture-native-refine-reference ImageCore box padded.float32le output.float32le
width height radius [stride offset [lowerShift upperShift]]` isolates
`FilterFractionalBox_32f_C1IR` at `0x128bf5c`.
The input is a packed plane with `ceil(radius)` explicit samples of halo on
each side; output contains only the width*height valid region. Dimensions are
1...1024, radius 0...64. Nonfinite/wrong-sized inputs are refused and existing
outputs cannot be overwritten. Caller-supplied halo is not synthesized.
The optional physical Float-sample stride and origin offset keep the same
layout between passes, with an exact-sized input ending after the bottom halo.
The two optional scratch base shifts (0...3 Float elements) exercise independent
lower/upper destination alignment, as happens in native contiguous allocations.

`NativeMaskRefineSpatial` independently reconstructs the measured arm64 REF /
SIMD4 Float32 paths: small-stride 3x3 associations, two/four-stripe vertical
running sums, horizontal delta updates and the general kernel's rounded output
unscale and the add/output/subtract BASE fallback for small regions. Six offline
genuine hashes and 190 opt-in cases compare every output
Float32 bit across integer/fractional radii, alignment, widths 1...510, and the
3x3 stride threshold, including retained second-pass layouts with signed Float
values and all sixteen lower/upper scratch alignment combinations for both an
integer and fractional radius. These tests certify a spatial stage; the full
RGB raster comparisons above separately certify the assembled operation.

`NativeMaskRefinePlan` reproduces native radius rounding, scale, both distinct
halos and tile selection. The application now faithfully copies radii below 0.5
and rejects unsafe processing inputs. The real RGB16 pipeline is independent of
the legacy luminance blur. The production dialog must still obtain a faithful
ProcessHighresImage(type 20) guide before replacing that provisional UI path;
neither viewer luminance nor an already-adjusted JPEG is an equivalent input.
Refine's native default 10 and
separate `kPORefineingInitialValueKey` preference are restored for the current
0...100 UI subset; a stored native 100...300 value is preserved, not clamped or
overwritten merely by opening the dialog.

### Resampling Oracle

`resize.cpp` separately calls the UUID-gated ICPP Float/RGB16 wrappers at
`0x61e214` / `0x61eb88`, not just their scalar BASE helpers. It accepts a packed
input with one explicit halo pixel on each side and writes a packed exclusive
output. All dimensions are limited to 1...1024; Float input must be finite.
It checks unchanged source pixels, both tile descriptors and output guards.

```sh
clang++ -std=c++17 -Wall -Wextra -Werror src/Tools/NativeMaskReference/resize.cpp \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-resize-oracle
CAPTURE_NATIVE_RESIZE_REFERENCE=/private/tmp/capture-native-resize-oracle \
CAPTURE_NATIVE_IMAGECORE="$imagecore" \
  swift test --package-path src --disable-automatic-resolution \
  --filter NativeMaskRefineResampling
```

Direct usage: `capture-native-resize-oracle ImageCore float|rgb16
padded.input.le exclusive.output.le srcW srcH dstW dstH`.
The independent `NativeMaskRefineResampling` passes 350 original-wrapper cases
(74,548 scalar elements), compared bit for bit: identity, exact half-size,
odd direct scales 2/4/8, halo upsampling, widths/tails 1...33, signed Float,
subnormal/signed-zero associations and RGB16 extreme/final-tie rounding.
Five opt-in tests also reject malformed input, incorrect UUIDs, nonfinite halo
and invalid dimensions while protecting existing outputs. The observed ICPP
dispatch mask is `0x30000000000000` at `0x20cafe8`, distinct from Refine's helper
global at `0x20cad80`. Other CPU dispatch masks remain unverified.

### Application RGB Adapter

`COMaskRefinementEngine.refine` accepts an optional full-resolution RGB16 guide;
when provided it uses the independent sparse-drawing pipeline with Gray8 document
quantization and the requested native pixel radius. It does not synthesize RGB
from luminance and does not fall back to the legacy blur on a failed RGB input.
`MaskRefinementSession.Request` freezes the source mask and both guide arrays,
or holds a dialog-owned immutable `MaskRefineGuideRenderer.Source` snapshot.
Positive-radius malformed RGB requests are rejected before Apply; rounded-zero
requests retain the native copy branch without reading guide pixels.

The integration tests compare the genuine 9x9 RGB16=8192/radius=1 reference
through preview (no disk/history edit), Apply (new mask UUID, actual file/SQL
publication), one grouped Undo/Redo step and reopening the session database.
An injected SQL failure must restore the baseline file/graph without creating
history. The real dialog now uses the checked RGB guide path and Refine's native
0...300 range; Feather remains 0...100. Guide loading/rendering errors release
the owned preview without changing the document, preferences or history. An
obsolete failure cannot clear a newer preview. Compatibility nonthrowing guide
failures return an invalid empty result, never an unchanged successful edit.

### Full-Resolution Guide Contract

`VariantProcessSettingsBuilder.makeMaskRefineSettings` freezes the committed
stack, preserving the 16 local slots and excluding the target and subsequent
mask handles and repairs. The native field at `settings+0x264+i*0xca0` is a UInt32
mask handle, not a visibility flag (IC_MaskRefine 0x11d6cb0...0x11d6cf4).

`MaskRefineGuideRenderer` applies the recovered type-20 purpose overrides after
that snapshot, without changing the viewer/export settings:
- Global color-correction count, flip and global unsharp amount are zeroed
  (0x1139f50...0x1139f88). The unsharp field is `+0xebfc`, copied to Ex+0xe0 at
  0x115497c and read by UnsharpMaskLinear at 0x14df150 (AllParameters+0x410).
- Final Ex rotation/keystone, geometric lens correction and crop are neutral;
  scale is one and the guide occupies the complete unoriented source grid
  (0x113a348...0x113a394). The crop branch receives false from IC_MaskRefine.
- Builtin output profile 8 is Adobe RGB (1998), forced at
  0x113a2b8...0x113a318. Viewer/proofing profiles never participate.

`FullResolutionImageSource` loads the actual full image, not the viewer's
4096-pixel thumbnail. RAW uses CIRAWFilter at full scale with decoder extras
disabled where controllable; EXIF orientation remains separate metadata so mask
rows retain source coordinates. RGB16 materialization uses a Float32 working
context and top-down scanlines. Geometry mismatches fail instead of resizing the
mask/guide. One immutable, synchronized guide is reused across slider requests.
Bounded TIFF/BigTIFF metadata inspection rejects preview-only DNGs even when
the installed CIRAWFilter misleadingly returns a valid DNG decoder/output.
Three generated 320x256 RGGB DNG tests exercise the installed RAW decoder with
no preview IFD: full-scale settings overrides, actual non-deferred RGB16 readback,
the public guide producer, and EXIF rotation retained without changing pixels.
They run without an external camera sample or opt-in, but test the source/grid
contract, not Capture One demosaic/color parity. A separate real-camera test
remains opt-in via `CAPTURE_FULL_RESOLUTION_RAW_TEST_IMAGE`.

```sh
swift test --package-path src --disable-automatic-resolution \
  --filter 'FullResolutionImageSourceTests|RawTIFFMetadataTests|SyntheticRAWGuideTests|MaskRefineGuideRendererTests|MaskRefineProcessSettingsTests|MaskRefinementDialogSettingsTests|MaskRefinementSessionTests'
```

This focused guide/dialog suite passes 72 tests (one external-camera sample
skipped). The real PNG integration also deletes the source after the first
preview to prove that Apply reuses the same immutable cached RGB guide, then
checks published mask pixels and UUIDs through grouped Undo/Redo and database
reopen. Missing/invalid guides cannot publish a file/SQL/history edit; stale
failures cannot clear another request's or dialog's preview.

TODO(original RAW/color parity): this producer implements the recovered
settings/layer/source/profile contract using Apple's CFA decoder and the
reconstructed development operations. Original camera interpolation, WB/color
matrices, pyramid prepasses and native ICC arithmetic remain unverified. The
platform Adobe RGB profile is not asserted bit-identical to builtin 8 (native
TRC gamma 563/256). Synthetic RGB raster parity does not prove RAW guide parity.
The original 347x100 modal/keyboard controls remain separate outstanding work;
the UI still uses a SwiftUI popover. Flattened Gray8 CDrawBuf sparse border/tile
pixels are now covered by the dedicated oracle above, not by RAW guide tests.

Raster-adapter baseline on the inspected arm64 build (2026-10-09), before adding
the full-resolution guide producer: the full Debug suite passed
801 tests with all five original-reference environment variables supplied.
The focused Release suite passed 90 tests (`NativeDrawingMaskRefineTests`,
`NativeMaskRefine*`, `MaskRefinementEngineTests`, `MaskRefinementSessionTests`),
including the same exact-pixel/Float-bit comparisons and real document
publication/rollback cases. Unsupported RGB raster resource geometry is refused
before Apply so a rejected kernel input cannot create a misleading saved edit.

Full-resolution guide baseline on the same build (2026-10-09), before switching
document edits to the sparse drawing entry: the complete Debug suite passed
844 tests, and the expanded focused Release suite passed 140 tests (the raster
suites above plus the guide/dialog filter).
Both runs supply all five original-reference environment variables; every
enabled native pixel/Float-bit comparison passes. Each run skips only the
explicit external-camera RAW sample test. The three synthetic CFA decoder
tests run and pass in both configurations. Logs for this verification are
`/private/tmp/capture-refine-full-debug-guide.log` and
`/private/tmp/capture-refine-release-guide.log`.

Sparse document integration verified on the same build (2026-10-09): the
complete Debug suite passes 854 tests; the focused optimized Release suite
passes 150 tests, adding `NativeDrawingMaskSparseRefineTests` to the preceding
guide/raster suites. Both runs supply all six reference environment variables,
including `CAPTURE_NATIVE_SPARSE_REFINE_REFERENCE`. All enabled original pixel
and Float-bit comparisons pass. Each run skips only the explicit external-camera
RAW sample test; the generated CFA decoder/guide tests run and pass. Logs:
`/private/tmp/capture-sparse-refine-full-debug.log` and
`/private/tmp/capture-sparse-refine-release.log`.

Remaining native parity: extend sparse storage/procedural-mask handling and
replace Apple's decoder/reconstructed guide development with the original
camera CFA/color/pyramid/ICC stages and compare actual type-20 guide pixels.
The 13 RGB moment planes, both spatial passes, scale-2/4/8 resampling, checked
application RGB path, full 0...300 control and durable grouped Apply/Undo/Redo
are implemented; their respective oracle/integration coverage is described
above rather than listed as future work. DEBUG_TEST5's slope cap,
non-default FPCR/NaN behavior, vector performance and the original modal/keyboard
control remain explicit parity gaps, not inferred completed features.

Earlier coefficient-stage baseline on 2026-10-09: the complete Debug suite
passed 758 tests with the mask,
Feather and Refine oracles enabled. The 21 coefficient tests also passed in the
repository's optimized Release build, including the original bit comparisons.
All oracle inputs and test documents are synthetic/temporary; no user session
database or original application preferences are modified by these tests.
