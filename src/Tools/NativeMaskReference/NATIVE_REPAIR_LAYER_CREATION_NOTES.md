# Native Repair Layer Creation

A new Clone or Heal layer owns a fresh **zero-arrow Cover** from creation.
This is the measured original empty-repair state, not a legacy circle and not
an invented representation.

## Measured Native Layout

`COVER_NOTES.md` freezes the original Save64 of a fresh type-1/type-2 Cover:
a child `Cover` chunk (flags 0, alignment 0x22) of the root `MaskIndex`, with
an empty own payload and one 12-byte `Hdr` leaf
`(version=2, maskIndex, coverType, arrowCount=0)`. Zero arrows do not remove
a nonzero cover type; `GetType` still reports it after Load64. The empty
drawing keeps the constant-zero native form (no Map payload in the constant
fixtures).

`NativeMaskArchive.drawingMasks(_:maximumPixels:coverType:)` now appends that
Cover chunk to a single fresh drawing root (type 1 = Clone, 2 = Heal; any
other type or root count is refused). `NativeMaskAsset` already validated
zero-arrow Cover roots, so the fresh archive loads as a `Kind.cover` asset
with `nativeRepair == nil`: it contributes no repair and does not suppress
any sibling in `IC_ProcessSettings.nativeRepairLayers`.

## Authoring Flow

`NativeRepairLayerAuthoring.createLayer(of:in:)` (AppCoreShared) creates the
layer, its owned empty-Cover asset and the persisted stack row as ONE
history item:

- COLayerManager appends the layer (named `Heal N` / `Clone N`) and makes it
  active; the asset raster is the full source image grid.
- `LayerStackPersistence.synchronize` persists the mask pack and the stack
  row through the proven cover-asset path; a failure restores the snapshot.
- Undo removes the layer with its asset; Redo restores both; a reload pass
  re-derives the layer role from the persisted Cover type (the SQL row keeps
  no layer type).

The first native stroke then works through the ordinary
`NativeCoverArrowTransaction`: `paintingExplicitRepairStroke(.append)` on the
zero-arrow Cover inserts the first Vec and creates the zone map (the measured
mode-103 first-stroke behavior). A bare `editingCoverArrows(.insert)` without
a drawing stays an unpublished intermediate, matching the native
"this value is never published alone" contract.

## UI Wiring

- The Layers inspector Add menu offers New Layer / New Clone Layer /
  New Heal Layer. The repair entries go through the authoring service; the
  original transcript evidence names "a new clone layer" as an explicit
  layers-panel action.
- With the Clone/Heal cursor tool active on a layer without a matching owned
  Cover, the Viewer auto-creates the repair layer through the same service
  instead of falling back to the legacy circle path.

TODO(native parity): the original paints the first stroke within the same
press that creates the layer; the reconstructed Viewer needs the published
frame for the new layer first, so the first stroke starts on the following
press. A synchronous first-stroke frame remains open. The exact original
auto-creation condition (which active-layer states trigger it) is also still
to be traced in the stripped main binary; the reconstruction creates the
layer whenever no matching owned Cover is active.

## Tests

`NativeRepairCoverCreationTests` (ImageCore) freezes the fresh Cover layout,
round-trip, refusals, and the first stroke/insert on a fresh Cover.
`NativeRepairLayerAuthoringTests` (AppCoreShared) covers creation, naming,
undo/redo, reload, empty-Cover non-suppression, the committed first stroke
through the transaction and its renderable settings.
