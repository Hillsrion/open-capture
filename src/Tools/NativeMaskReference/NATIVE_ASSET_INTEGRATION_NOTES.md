# Owned Native Mask Assets In Layers And History

This connects supported flat compounds (255) and cached Luma masks (257) to the
application model, source-grid Gray8 rendering inputs, snapshot history and the
existing atomic file/SQL save path. Add/replace/remove graph commands are now
available through `LayerNativeMaskEditor`; the Luma dialog now uses the real
source-grid compute/preview/Apply/Cancel path. Native development pixel parity
and other component-aware tools remain incomplete. Production code does not
call the reference binaries.

## Representation And Lossless Transfer

`NativeMaskAsset` owns one immutable native root, its exact parameters/metadata,
referenced compressed blocks, root UUID and derived raster. Its equality uses
the owned canonical native data, not just visible pixels. Parameter/name changes
with identical pixels remain real history changes; unrelated shared-pack roots
do not make an unchanged asset appear different.

`NativeMaskArchive.isolatingMask` selects one supported root and remaps only its
block references to first-use order. `importingMask` appends a fresh root and
child identities into a target pack, merging only byte-identical compressed
blocks. Neither operation decompresses/recompresses tiles or discards hidden
partial-block storage. Structural transfer may retain an opaque corrupt stream;
the runtime asset constructor decodes/validates it before publication.

The target's previous roots, blocks, unknown chunks and reserved block-header
bytes survive imports. Unknown source-global data is not transferred as if owned
by the selected root; it stays in the source pack. Unsupported root semantics,
nested graphs, UUID collisions and cross-resolution transfers fail explicitly.
The proven native root/immediate-child UUID alias is retained by cloning and
the returned identity map continues to name the actual root SQL must bind.

## Model And Publication

`LayerBase.nativeMaskAsset` carries the graph; `mask` is its derived Gray8 cache.
Installation and history restoration reattach the asset after pixel/UUID setters.
Explicit pixel mutation invalidates the descriptor rather than claiming the
pixels still describe the old graph. The database loader uses the native APIs,
not generic drawing APIs that intentionally reject 255/257.

`COHistoryStack` captures, restores and compares the native asset, including for
detached snapshot copies whose runtime/SQL identities are regenerated. A copy
owns its data independently of the original image pack; destination persistence
imports it under fresh native identities. Actual clipboard UI transaction
coordination remains separate from this snapshot/storage contract.

`LayerMaskPersistence` reuses an existing root only when its owned compressed
content matches. Changed assets become fresh immutable versions, even when the
incoming graph reused a prior drawing UUID. The existing `NativeMaskFileUpdate`
publishes the staged pack before SQL COMMIT. Runtime bindings change only after
success. SQL/filesystem failure rolls back the pack, and `MaskEditPersistence`
restores the complete snapshot, including its native descriptor. Undo/Redo reuse
retained old/new roots without recomputing a guide or continually appending roots.

Saving opacity/visibility/name or another independent drawing must not flatten
or rewrite an unchanged native graph. Layer opacity is distinct from component
CompParam opacity. The [traced native preparation path](COMPOSITE_RENDER_PATH_NOTES.md)
supports the normal compound Gray8 coverage input for arbitrary finite component
opacities; it does not prove whole-viewer geometry/resampling/GPU equivalence.

Shared per-image UUID bindings reuse one immutable native byte/raster snapshot
across variants. No-op persistence compares exact isolated content without
developing/rasterizing it again. A separate 20-test loading/persistence run
passes without skips/failures, including pointer-identity checks for shared
storage: `/private/tmp/capture-native-asset-shared-loading.log`.

## Editing Boundary

Legacy pixel producers reject native graph targets before mutation/history/
preview: Standard/Magic Brush, gradients, legacy Luma replacement,
Combine Masks and replacement of existing AI feature layers. Asynchronous
callbacks also recheck target identity/asset ownership where they can publish.
Independent new AI layers remain available; an unrelated native layer must not
disable their creation. Generic drawing/gradient behavior is retained.
Refine/Feather has left the refusal list: the compound layer is now a measured
PRODUCER whose session targets the SELECTED component (see the Refine/Feather
section below).

This is a preservation boundary, not implementation of the missing component
tools. TODOs in those paths explicitly require original selected-component
commands instead of silent graph-to-drawing conversion. A changed document
generation must still pass through the brush transaction's rollback/error path;
merely skipping publication would leave unsaved pixels and a false Undo item.

## Refine/Feather on a compound or parametric mask (measured)

The dialog controllers live in the MAIN slice
(`LocalAdjustmentRefineDialogController` 0x1012cfff0..0x1012d1950,
`LocalAdjustmentFeatherDialogController` 0x100f14904..0x100f15f64), fully
decodable through the chained-fixup ObjC metadata (the session's
`/tmp/objc/` tooling). The measured chain, identical for both modes:

- `presentDialog`: the offline image refuses with an alert (refine only);
  `[variant activeLocalAdjustmentLayer]` becomes the target; `[layer mask
  selectedMaskForOperationClass:6/7 error:]` (6 = refine, 7 = feather;
  ImageProcessing 0x584c) resolves the SELECTED submask by index (the
  selection test block at 0x5b9c: `index == selectedSubmaskIndex`, with the
  loaded mask built through `maskHelper loadMaskWithHandle:`), or the mask
  itself when it has no submasks. A nil result aborts with "An error occurred
  while attempting to acquire the mask for refining/feathering.".
- `[selected isParametric]` (IP 0x7308/0x3d1c: maskType in {3, 4} - the
  linear/radial gradient kinds ONLY; not the constant fill (1), not the
  cached Luma (257), not a drawing (0)) stashes the flag; a parametric
  selection rasterizes SILENTLY for the session (`maskByRasterizingMask:`,
  `setIsDirty:` on the clone) - no alert at open.
- `[layer beginTemporalChanges]` wraps the whole dialog; the async IC
  command is `refineMask:onFileRef:withSettingsFiller:withAmount:
  onLayerIndex:completion:` (the refined handle lands on
  `*MaskClonedHandle` under `@synchronized`).
- `closeDialogIfPossible`: dialogState 1 (apply) vs 2 (cancel). APPLY: a
  wasParametric session first asks `[Alerts shared] runRasterizeMaskAlert`;
  a DECLINE runs the cancel branch (`cancelTemporalChanges`) with NO write;
  a PROCEED persists the slider value under
  `kPORefineingInitialValueKey`/`kPOFeatheringInitialValueKey` and
  `commitTemporalChangesWithUndoAction:@"Refine Mask"/@"Feather Mask"`.
  CANCEL: `cancelTemporalChanges`.
- `refreshMaskWithRefine/Feather`: the cloned handle re-enters the layer's
  mask through `maskByUpdatingOrAddingComponent:error:` + `setIsDirty:` +
  `[layer setMask:]` - the SELECTED component's surgical rewrite, never a
  flat-coverage replacement of the asset.

The port (`MaskRefinementSession`) accepts non-cover asset layers: the input
is the selected component's coverage (`editableDrawingComponent`), the
preview composes `composedCoverage(substituting:)`, and Apply rewrites the
child through the archive (`settingComponentRaster`; a 257 child through
`convertingComponentRaster`; a procedural child converts first) behind the
rasterize alert for {3,4}. The flat parametric primitive takes the same
alert, and its parametric editing state clears on Apply so the next
gradient evaluation cannot wipe the refine. Cover layers stay refused.

## Graph Commands

`NativeMaskArchive.editingGraph` implements the original wrapper's measured
add/replace/remove policies; see `COMPOSITE_WRAPPER_NOTES.md`. The application
command checks layer identity, read-only/alive/loading/preview state, document
generation and exact source graph ownership before opening one history group.
Equal pixels do not permit a stale parameter/name/composition update. Singleton
removal is a genuine no-op, with no history or pack churn.

Compound/cached-Luma results use the immutable native descriptor. An attached
graph collapsing to a drawing or procedural survivor uses an explicit primitive
replacement in the same file/SQL transaction. It validates pixels, dimensions,
geometry, supported type and local layer ownership, and imports the survivor's
exact compressed cache, CompParam and Name; it does not re-encode the render
cache or copy the old compound's metadata. Runtime bindings change after commit.
Undo/Redo retain both saved roots and reuse their UUIDs without growing the pack.
Failure restores the complete prior snapshot and does not leave an Undo item.

Detached collapse to a drawing/gradient is deliberately refused: its history
does not yet own primitive raw metadata/storage independently of a document.
Initial attachment to committed ordinary drawings/gradients now uses
`LayerNativeMaskEditor.source`: read-only acquisition from the exact local SQL
row and current per-image pack, validating variant ownership, UUID, source grid,
runtime coverage and raw procedural parameters. It rejects dirty render caches,
stale row bindings, missing graph descriptors and missing/corrupt packs rather
than re-encoding Float pixels. Arbitrary detached/dirty primitive acquisition remains
refused until its raw metadata/storage has an owned representation.

`addLuma` attaches an already computed source-sized cache using the measured user
modes Add (0), Intersect (2), Subtract (5), with enabled=true, opacity=1 and final
word=0. The copy-on-write `settingCompositionParameters` changes only CompParam,
preserving cache/Name/parameters and opaque raw bytes. Existing native graph
source validation and atomic history apply equally to these initial transitions.
The connected dialog is documented in `LUMA_SESSION_NOTES.md`: it computes
complete prepared assets off-thread, reserves preview ownership at opening and
publishes them with one grouped atomic Apply. Its source is not thumbnail luma.
The renderer now has explicit immutable output-20/output-23 destinations and
destination-aware chain/cache policy; see `LUMA_GUIDE_DESTINATIONS.md` for the
remaining native stage and pixel-parity boundaries. Async callers must still
carry the captured database generation separately from the owned source archive.

## Verification Scope

Final initial-attachment/destination regression on 2026-10-24 (code snapshot
`9835a37a`), with all eleven reference tools enabled:

- Complete Debug: **1,124 tests**, zero failures, one opt-in genuine RAW sample
  skip, 401.587 seconds. `/private/tmp/capture-luma-attachment-full-debug.log`.
- Optimized Release mask/guide/persistence/history: **510 tests**, zero failures,
  the same genuine RAW skip, 177.786 seconds.
  `/private/tmp/capture-luma-attachment-focused-release.log`.

No Swift source changes followed those runs. The initial attachment was also
reviewed read-only for data-loss, stale binding, owner and history issues; no
concrete finding was reported. Guide policy tests and genuine original mask
readbacks do not establish native RAW/ICC development pixels or a finished UI.

Initial-attachment focused Debug verification passes **98 tests** without skips
or failures, all eleven oracles configured:
`/private/tmp/capture-native-initial-attachment-debug.log`. New cases cover
read-only exact acquisition, the three attachment modes with original-engine
coverage readback, source-root/unrelated-root preservation, one-step durable
history, genuine original linear/radial/constant fixtures, raw seed/geometry,
stale same-pixel metadata, wrong-variant row ownership despite an equal mask UUID,
dirty pixels/geometry, missing descriptors/assets, unsupported modes and SQL
rollback without an Undo item.

The graph-command focused Debug run on 2026-10-24 passes **113 tests** without
skips/failures, with all eleven original-reference tools enabled. It includes
the independent wrapper comparisons, native asset storage, application graph
commands, existing mask persistence and legacy mutation guards. Log:
`/private/tmp/capture-native-graph-reviewed-debug.log`. New application cases
cover one-step replacement history, flat-Luma Add, collapse to cached Luma,
drawing and each supported procedural type (linear/radial/constant), exact
drawing cache/metadata retention, SQL rollback with no Undo item, invalid owner/
coverage refusal, stale/read-only/preview/document checks and singleton no-ops.
The independent read-only production review found no concrete issue in its
transaction/history/type-transition/stale-validation scope.

Final graph-edit regression on 2026-10-24, with all eleven reference tools:

- Complete Debug: **1,106 tests**, zero failures, one opt-in genuine RAW sample
  skip, 400.133 seconds. `/private/tmp/capture-native-graph-full-debug.log`.
- Optimized Release mask/guide/persistence/history: **492 tests**, zero failures,
  the same genuine RAW skip, 177.469 seconds.
  `/private/tmp/capture-native-graph-focused-release.log`.

No Swift source changes followed these runs. The original-wrapper comparisons
and synthetic RAW cases execute; no private user image/document substitutes for
the explicitly optional RAW fixture. These results verify graph commands and
existing regression coverage at that checkpoint, before the subsequent Luma UI
and guide-destination integration described in `LUMA_SESSION_NOTES.md`.

The reviewed focused Debug run passes 173 tests without skips/failures, with all
eleven original-reference tools configured:
`/private/tmp/capture-native-asset-reviewed-focused.log`.

The complete Debug suite on 2026-10-23 passes **1,090 tests**, zero failures,
with only the explicitly external genuine RAW sample skipped; 398.138 seconds.
All eleven original-reference tools are enabled. Log:
`/private/tmp/capture-native-asset-full-debug.log`.

The optimized Release mask/guide/persistence/history suite passes **476 tests**,
zero failures, with the same external RAW skip; 174.868 seconds. All eleven
reference tools remain enabled. Log:
`/private/tmp/capture-native-asset-focused-release.log`.
Neither run substitutes a private user photograph for the opt-in RAW fixture;
the generated synthetic RAW tests execute normally.

The new storage tests include genuine native Delta/partial-block fixtures,
first-use relative-map references across constants, exact compressed-byte
deduplication, off-canvas bytes, root aliases, concurrent/repeated imports,
unknown target chunks/header retention, malformed graphs, and native-engine
readback of isolated/merged compound and Luma packs.

Application tests use temporary session databases and mask packs, not user
documents. They cover fresh bindings/reopen, metadata/parameter retention,
opacity-only byte/mtime stability, transfers into a different image's nonempty
pack, snapshot copy identities, another drawing save, equal-pixel parameter
history, durable Undo/Redo, SQL rollback, incompatible grids, refusal of legacy
flattening, and preview exclusion. UI tests cover mutation refusal and unchanged
drawing behavior. The existing attached brush test verifies generation rollback.

## Still Outstanding

The connected Luma dialog and truly new empty-layer path now pass both complete
Debug and optimized Release suites:1,155 tests each, zero failures, only the
opt-in genuine RAW fixture skipped. All eleven native references are enabled;
see `LUMA_SESSION_NOTES.md` for the2026-11-04 logs and exact verification scope.
The separate Cover oracle proves native zero-arrow drawing metadata, including
indices0..31. `COVER_ASSET_NOTES.md` now documents strict metadata ownership,
copy/export remapping and original-engine readback of the Swift transforms.
Ordered raw native vectors and atomic backend Delete/Clear/SetPlacement edits
now have [application integration](NATIVE_COVER_ARROW_EDIT_NOTES.md), including
whole-stack conflict checks and native output byte comparisons. Complete
Clone/Heal rendering and viewer arrow interaction remain outstanding;
preserving a Cover asset does not authorize displaying raw drawing pixels as
repairs.

- Destination-specific original development stages/pixel parity beyond the
  implemented guide-23 policy, and complete native modal/custom-control/focus
  fidelity beyond the connected Luma dialog and recovered layout/controls.
- Component-aware brush/gradient/Refine/Invert/Fill/Clear/Rasterize commands,
  native submask tree/interaction/keyboard/visual verification, initial attachment
  to arbitrary detached/dirty primitives and owned detached primitive history
  (truly new empty layers now have a known native empty-drawing source).
- Actual clipboard application transaction coordination; cross-resolution
  transforms remain refused, not guessed or silently resampled.
- Original RAW/CFA/color/ICC/GPU pixel parity, active-component preparation,
  native transient seed/cache lifecycle, face/nested graphs and safe collection
  of old roots/blocks once no history/variant/retouch owner remains.
