# Native Luma Range Attachment Contract

This is static original-binary evidence, not a claim of implemented application
integration. The subsequent [compound codec/raw coverage oracle](COMPOSITE_NOTES.md)
implements and dynamically verifies the low-level APIs separately. A read-only subagent recovered the
caller functions; the parent checked the fresh-mask creation, raw composition
fields, replacement copy and preview/Apply publication calls against the dumps.
No original GUI, application document or user database was opened.

References below are arm64 image-relative addresses and one-based lines in:

- AC: `RawDumps/Source/Frameworks/AppCoreShared/AppCoreShared_Disassembly.S`
- IP: `RawDumps/Source/Frameworks/ImageProcessing/ImageProcessing_Disassembly.S`
- IC: `RawDumps/Source/Frameworks/ImageCore/ImageCore_Disassembly.S`
- Main: `RawDumps/Source/Main/Capture One_Disassembly.S`

## Compute Separately, Then Attach

The initial creation path is NOT IP's `maskByComputingLumaRange...` at `0x6960`,
which requires an already-present topmost type-257 component. AC's exported
Swift `LumaMaskingPreviewHelper` provides the actual caller lifecycle:

| Method | Address | AC line |
| --- | --- | --- |
| createForAddingNewLumaMask(for:blendMode:analyticsReporter:) | 0x3d1460 | 1011913 |
| createForEditingExistingLumaMask(for:analyticsReporter:) | 0x3d173c | 1012096 |
| createLumaSubmaskAsync(lumaParameters:completion:) | 0x3d1c20 | 1012409 |
| previewLumaSubmask(lumaSubmask:) | 0x3d2280 | 1012817 |
| applyPreviewedLuma() | 0x3d341c | 1013944 |
| cancelLumaPreview() | 0x3d3798 | 1014167 |

`createLumaSubmaskAsync` calls `createMaskWithWidth:height:error:` at `0x3d1e34`
(AC L1012542), assigns a fresh UUID and submits the new mask to
`luminosityRangeMask:onFileRef:withSettingsFiller:withParameters:onLayerIndex:completion:`
at `0x3d21e4` (AC L1012778). It does not ask the threshold kernel to replace
the source bitmap. `ImageCoreLuminosityOperation main` at `0x416a0` (AC L65896)
then forwards the calculation to ImageCore.

## Composition And Editing

New Luma components receive a 16-byte `CompParam`: enabled Bool byte at +0,
Float32 opacity 1 at +4, requested mode at +8, and UInt32 zero at +12
(`0x3d255c...0x3d2568`, AC L1013000). The Bool's three padding bytes are opaque;
do not normalize an imported composition record into four UInt32 words.

Add calls `maskByAddingComponent:error:` at `0x3d279c` (AC L1013144).
The IP implementation at `0x5cd4` (L4876) appends to an existing component list.
For a flat source it clones the source at `0x5da8` (IP L4930), removes that
clone's submask-selection metadata, then composes source clone followed by Luma.
The wrapper reconstructs the root using its existing UUID.

Edit selects a type-257 child by UUID (`0x3d32b0`, `0x3d32f0`, `0x3d3334`,
AC L1013853/L1013869/L1013886), then calls
`maskByReplacingComponent:withComponent:error:` at `0x3d29b8` (AC L1013279).
Its IP implementation at `0x5edc` (L5007) copies the OLD raw `CompParam` onto
the newly computed handle (`0x604c`/`0x6080`, IP L5100/L5113), preserves its
position and prior name if the new name is missing, and restores selection.
The helper updates its remembered component UUID after replacement; a recomputed
Luma child need not retain the previous child UUID.

Composition goes through `IC_MaskCompositeBuild` at `0x11dc744` (IC L4733863)
and `CDrawBuf::MakeCompositeMask` at `0x12550f0` (IC L4858243). The latter writes
root type **255** at `0x1255444` (IC L4858457); nested composites are refused.
`IC_MaskCompositionSet` at `0x11dd43c` (IC L4734696) returns a NEW handle with
the copied 16-byte record, rather than mutating its input handle in place.

Recovered user modes are **0 = Add, 2 = Intersect, 5 = Subtract**. The named
Main actions are `submaskAddLumaRange:` (`0x101040dfc`, L4257423),
`submaskSubtractLumaRange:` (`0x101040e68`, L4257450), and
`submaskIntersectLumaRange:` (`0x101040ed4`, L4257477), routed through the
table at `0x101549a6c` (values 2,0,5; indexed at `0x100227e6c`, Main L561758).
Do not hardcode every Luma attachment as multiplication/intersection.

## Preview, Apply, Cancel And Removal

All three publication paths call
`setMask:forLocalAdjustmentLayerAtIndex:persistChanges:newLayerName:oldLayerName:oldMask:`:
preview at `0x3d308c` uses false (AC L1013716); Apply at `0x3d35d8` uses true
(AC L1014055); Cancel at `0x3d3910` restores the initial mask/name with false
(AC L1014261). Apply's undo action is `Luma Range Mask` at `0x3d36c4`.
The native model publication method is at `0xea0a8` (AC L242017), and its undo
at `0xea6d0` (AC L242413) reloads the saved initial mask. These establish the
original lifecycle, not proof of the reconstruction's disk/SQL atomicity.

IP `maskByRemovingComponent:error:` at `0x61f0` (L5206) clones the survivor
under the root UUID when two components become one (`0x639c`, L5314); for more
components it removes the selected child and recomposes (`0x6408`, L5341).
AC `MOVariant.deleteCurrentLayerOrSubmask()` at `0x39d97c` (L958950) wraps this
in temporal changes, commit-with-undo, or cancel on error.

## Next Verification Boundary

The [isolated ImageProcessing wrapper oracle](COMPOSITE_WRAPPER_NOTES.md) now
measures the equivalent add/replace/remove operations, including root/child UUID
shadowing, name fallback and numeric selection. The minimal public
`IC_MaskCompositionSet` / `IC_MaskCompositeBuild` APIs now have an isolated
oracle and independent Swift implementation (see `COMPOSITE_NOTES.md`). Those
codec/arithmetic foundations are implemented; supported assets now also retain
model/history ownership and atomic transaction integration (see
`NATIVE_ASSET_INTEGRATION_NOTES.md`). The wrapper-compatible graph commands now
also publish through one-step application history, including attached collapse
to supported primitives. Initial committed drawing/gradient acquisition and
computed-Luma attachment now preserve their exact native roots; user modes
0/2/5 are explicit. Guide sources now carry distinct immutable 20/23 destination
and cache identity, with the proven output-23 finishing policy (not native pixel
parity). The dialog is now connected through `LumaRangeSession` and prepared
atomic publication (see `LUMA_SESSION_NOTES.md`), retaining root/child identities,
order, full raw CompParam and native Gray8 coverage. Preserve the
source graph, not just a flattened bitmap. Retain native metadata and shared
roots, frozen guide ownership, obsolete-callback rejection and failure rollback.

Composition arithmetic rounding, cached Luma/gradient descriptors and opaque
component names are covered by that low-level oracle. The wrapper's selection
metadata is `SelectedSubmaskIndex` (numeric), not a child UUID; `SubmaskName` is
a separate field. Fresh UUIDs alone do not require index remapping. Wrapper
policy is now applied in the graph command and async dialog. Temporary-session
tests verify cancellation, superseded work, document/source changes, genuine
pending/hardware edits, shared preview ownership, final disk/SQL atomicity and
rollback. Native submask tree/index/keyboard traversal and exact modal visual
parity remain incomplete. CompParam +12's meaning remains unproven.
