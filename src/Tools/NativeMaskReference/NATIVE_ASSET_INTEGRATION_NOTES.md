# Owned Native Mask Assets In Layers And History

This connects supported flat compounds (255) and cached Luma masks (257) to the
application model, source-grid Gray8 rendering inputs, snapshot history and the
existing atomic file/SQL save path. It does not complete the Luma dialog or
selected-submask editing. Production code does not call the reference binaries.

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

Legacy pixel producers now reject native graph targets before mutation/history/
preview: Standard/Magic Brush, gradients, Refine/Feather, legacy Luma replacement,
Combine Masks and replacement of existing AI feature layers. Asynchronous
callbacks also recheck target identity/asset ownership where they can publish.
Independent new AI layers remain available; an unrelated native layer must not
disable their creation. Generic drawing/gradient behavior is retained.

This is a preservation boundary, not implementation of the missing component
tools. TODOs in those paths explicitly require original selected-component
commands instead of silent graph-to-drawing conversion. A changed document
generation must still pass through the brush transaction's rollback/error path;
merely skipping publication would leave unsaved pixels and a false Undo item.

## Verification Scope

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

- Original Luma add/edit/preview/Apply/Cancel UI wiring, its distinct developed
  guide destination 23 and destination-specific original development stages.
- Component-aware brush/gradient/Refine/Invert/Fill/Clear/Rasterize commands,
  selection/name wrapper policies in the application graph editor, and native
  submask tree/interaction/keyboard/visual verification.
- Actual clipboard application transaction coordination; cross-resolution
  transforms remain refused, not guessed or silently resampled.
- Original RAW/CFA/color/ICC/GPU pixel parity, active-component preparation,
  native transient seed/cache lifecycle, face/nested graphs and safe collection
  of old roots/blocks once no history/variant/retouch owner remains.
