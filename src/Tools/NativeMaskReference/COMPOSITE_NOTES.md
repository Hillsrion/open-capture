# Native Flat Compound Masks

Implemented independently in `NativeMaskCompositionParameters` and the explicit
`NativeMaskArchive.compositeMask` / `composingMask` APIs. This is a codec and raw
coverage contract, not completed Luma dialog, GPU cover or document integration.

## Original Evidence

Inspected arm64 ImageCore LC_UUID: `DFACE8CC-189A-3559-BF5B-A7A652FFCBBB`.
Addresses are image-relative; the disassembly is
`RawDumps/Source/Frameworks/ImageCore/ImageCore_Disassembly.S`.

- `IC_MaskCompositionSet` at `0x11dd43c` returns a new handle, preserving the
  exact 16-byte composition record. The original input is not modified.
- `IC_MaskCompositeBuild` at `0x11dc744` calls `MakeCompositeMask` at `0x12550f0`.
  The root is type 255, containing an ordered `CompositeMask` list of primitive
  `MaskIndex` children. Nested composites are rejected by the original builder.
- `GetRectLocked` at `0x124b888` and `BlendBitmap` at `0x124cbe8` establish the
  raw Gray8 coverage contract below. Readback uses the original manager-owned
  draw buffer under its real shared mutex, not fabricated C++ objects.

`CompParam` layout: enabled Bool byte +0, opaque padding +1...3, Float32 opacity
+4, mode UInt32 +8, opaque UInt32 +12. Preserve all bytes, including signed zero.
The raw rectangle path skips disabled children and copies the first enabled
child regardless of its mode; all disabled produces zero. Subsequent enabled
children blend in list order. It does **not** multiply by component/root opacity.
The separate cover/GPU/layer-opacity path must not be inferred from this result.

For base `a`, source `b`, and nearest integer division `R(n) = (n*257+0x8080)>>16`:

| Mode | Formula |
| --- | --- |
| 0 Add | `255 - R((255-a)*(255-b))` |
| 1 Erase | `R(a*(255-b))` |
| 2 Intersect | `R(a*b)` |
| 3 Maximum | `max(a,b)` |
| 4 Minimum | `min(a,b)` |
| 5 Subtract | `max(0,a-b)` |

## Verification

`composite.cpp` loads synthetic inputs read-only, selects roots by UUID, calls
the exported composition APIs, saves and reads all raw Gray8 pixels. Every
private address is LC_UUID-gated; outputs are exclusively created. It never
opens the original GUI, user documents, preferences or session databases.

```sh
frameworks="$PWD/Capture One.app/Contents/Frameworks"
clang++ -std=c++17 -ffp-contract=off -Wall -Wextra -Werror \
  src/Tools/NativeMaskReference/composite.cpp \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-composite-reference
CAPTURE_NATIVE_COMPOSITE_REFERENCE=/private/tmp/capture-native-composite-reference \
CAPTURE_NATIVE_IMAGECORE="$frameworks/ImageCore.framework/Versions/A/ImageCore" \
  swift test --package-path src --disable-automatic-resolution \
  --filter 'NativeCompositeMaskTests|NativeCompositeMaskInteropTests'
```

CLI: `composite ImageCore load input.comask output.comask output.gray8 rootUUID`
or `composite ImageCore build input.comask output.comask output.gray8 rootUUID
childUUID composition16.bin [childUUID composition16.bin ...]`.

## Nested components are not loadable handles (measured)

`composite ImageCore list input.comask` enumerates every handle the
original's loader materializes (IC_MaskLoad64 then the IC_GetNextMask
chain), printing `UUID type` per line. On an authored compound (two
16x5 drawing primitives composed into a type-255 root) the loader
materializes EXACTLY the two retained primitives (type 0) and the
compound root (type 255) - the nested component UUIDs never appear,
and `load` by a component UUID fails (not found in the enumeration).
So the reader's `submaskSelectionUnsupported` for a component ID is
the original's own behavior; the Swift reader pins it in
`raster(for:)`'s guard comment.

Fifteen targeted Debug tests pass with zero failures/skips. Dynamic comparisons
cover all 65,536 Gray8 pairs in all six modes; disabled/first-child order;
opacities -1, 0, .125, .5, 1 and 2; 1/15/16/17/65/513-column tile boundaries;
opaque names/padding/last words; constant/drawing/cached Luma and linear/radial
children; fresh copy-on-write root/child identities. Gradient comparisons use
the effective native post-load seeds, not a guessed load-cache allocator. A
genuine 744-byte native compound is
embedded for offline decoding, byte retention and coverage tests. Log:
`/private/tmp/capture-native-composite-review-fixes.log`.

The writer retains old roots and the shared compressed block table. Sixteen
component projections are checked for identical retained block storage pointers
and valid independently reloadable serialization, not just low temporary RSS.
An explicit 72-million-pixel limit survives compound metadata copying without
allocating a raster. Component
projections retain exact primitive parameters/cache chunks; calculated Luma can
be appended to a shared pack without replacing its source. Generic drawing
APIs still reject compound roots so existing application paths cannot silently
flatten editable submasks. Unknown/face/nested graph semantics fail explicitly.

## Component editing (measured)

The geometry oracle's `compound-brush-dng`,
`compound-brush-reversed-dng` and `compound-brush-recompose-dng` modes drive a
plain mode-0 brush stroke (one dab, size 16, flow 50, hardness 100 at 8,2)
against a loaded synthetic compound (two 16x5 drawing primitives `a`/`b`
composed into a type-255 root; `a` gradient +37, `b` gradient +173). The
fixtures are frozen in `src/Tests/ImageCoreTests/Fixtures/NativeCompoundBrush/`
and pinned by `NativeCompoundBrushArchiveTests` (structure, component records
and the exact native Gray8 renders).

- `IC_MaskBeginPath` on the compound ROOT succeeds (status 0, redraw 1).
  `IC_MaskSampleInt` on the root SEGFAULTS (a type-255 mask has no Gray8
  drawing raster), so the saved archive is the observation.
- The stroke paints the raw dab into the FIRST materialized drawing handle
  (the loader chain head, archive index 0), not into a graph-resolved
  component: with the component list reversed ([d source b, c source a]) the
  dab still lands in `a` and `b` stays pristine. The component list order
  never redirects the stroke.
- The composition is blind to the stroke: the root's render is byte-identical
  to the authored compound's (`compound-root-render.gray8`), because the
  composition reads the frozen component copies stored inside the root, and
  those stay pristine in the saved archive.
- The app-level edit loop is therefore: resolve the selected component to its
  SOURCE mask handle, stroke that handle, then re-compose the root from the
  updated sources - `IC_MaskCompositionSet` per source (the children RETAIN
  their source UUIDs) + `IC_MaskCompositeBuild`, then name the new root with
  `IC_MaskSetDataBlock64(root, 0, 36, uuid)`. Only the recomposed root's
  component copies - and its render - include the stroke
  (`compound-recomposed-render.gray8` differs in 79 of 80 pixels).
- `IC_MaskCompositionSet` preserves the caller's 16-byte CompParam record
  verbatim (the wrong-endian opacity experiment rendered identically,
  re-confirming that the raw coverage path never multiplies component
  opacity). Records in archives are little-endian Float32 opacity at +4.

The port's standard brush implements the loop on top of these IC-level
laws: `LayerNativeMaskEditor.editableDrawingComponent` resolves the selected
drawing component (the root name metadata's SelectedSubmaskIndex, first
component when absent), the controller stamps the component's Gray8 lattice
with the decoded dab kernel and previews the recomposed coverage through the
transient preview channel, and the commit rewrites the child raster with
`NativeMaskArchive.settingComponentRaster` before republishing the asset.
The stroke-end auto-mask gate applies over the component raster with the
same law as the flat layer: the component's source is a plain drawing mask
handle (the recompose probe strokes it exactly like a flat layer), and the
gate is the stroke's EndPathLocked analysis over the touched region of the
edited buffer.
The cached-Luma corner of this loop is now MEASURED (the oracle's
`compound-brush-luma` mode, compound-brush-luma-golden.ndjson, 6 records:
a real archived 257 root + a plain drawing, combined by the engine's own
IC_MaskCompositeBuild): a mode-0 BeginPath is REFUSED with status 202 on a
flat 257 root AND on a compound containing a 257 child in EITHER operand
position (the luma-first and the drawing-first compounds both refuse) - the
engine's drawing mutation refuses the 257 everywhere, and any 257 child
poisons the compound's root path. This is the BRUSH chain's law; the Magic
Brush's DEPOSIT chain is the opposite (the compile ACCEPTS the 257 operand
and the flatten converts it - the luma-deposit and the
maskByReplacingComponent laws above): one layer state, two chains, two
laws. The app-level loop strokes the SELECTED component's SOURCE handle,
so the port's standard brush refuses a selected cached-Luma child at the
target resolution (applyComponentBrush's componentIsCachedLuma guard; a
selected drawing child in a luma-bearing compound still strokes normally),
pinned by CompoundBrushInteractionTests' luma refusal test.
The per-call refusal guards remain correct for direct compound-root strokes,
which the original accepts but silently orphans outside the composition, and
for the still-unprobed surfaces (refine/feather, gradients,
face replacement, previews, legacy combination).

## The Magic Brush's compound modes (measured)

The geometry oracle's `compound-automask-dng` and
`compound-automask-source-dng` modes drive BeginPath MODE 2 - the auto-mask
family the Magic Brush routes through - against a compound created at the
DNG's own 320x256 decode grid (two constant Gray8 drawing sources, 60 and
100, named before composing, composed with the native 16-byte records and
built; the stroke is one dab, size 16, flow 50, hardness 100 at 64,128, on
the fixture's x=64 color edge, image source bound, the default +0xec0c
field 1300).

1. MODE 2 ON THE COMPOUND ROOT IS REFUSED: `IC_MaskBeginPath` returns
   status 202 (deterministic across both edge guards; draw/end never run).
   Unlike mode 0, the auto-mask family cannot stroke a type-255 root at
   all - the mode-2 pipeline needs the target's own Gray8 coverage, which
   the root does not have. A direct Magic Brush stroke on a compound has no
   native path.
2. THE COMPONENT LOOP CARRIES THE MAGIC BRUSH: mode 2 on the first
   component's SOURCE handle is accepted (begin/draw/end 0, redraw 1), and
   the measured re-compose (IC_MaskCompositionSet per source +
   IC_MaskCompositeBuild + IC_MaskSetDataBlock64 name) publishes the stroke
   into the recomposed root's frozen component copies.
3. THE GATE IS VISIBLE ON THE COMPONENT SOURCE: the stroked source's dab
   starts exactly at the image's x=64 color edge - the reference color's
   side (x >= 64, the color under the stroke point) keeps the deposit
   (>200 at the core), the far color's side falls back to the pre-stroke
   value 60. The measured dab box is [64..76]x[116..140]; the flat
   auto-mask gate law carries to a compound component's source unchanged.

The captures are frozen in
`src/Tests/ImageCoreTests/Fixtures/NativeCompoundAutoMask/` (the built
compound, the stroked source, the recomposed root) and pinned by
`NativeCompoundAutoMaskArchiveTests` (structure, constant coverage 136, the
gated dab box, the recomposed child byte-equality with the saved source, and
the recomposed coverage differing from the pre-stroke compound). Freshly
created handles carry no UUID until IC_MaskSetDataBlock64 names them, and
the composed children snapshot the source identity at compose time - the
sources must be named BEFORE composing or Save64 writes empty identities.

Port status: the app-level Magic Brush flow (which layer/handle the
original's mouse path resolves) remains unprobed, but because the 202 law
leaves the component loop as the ONLY accepted native stroke for the
auto-mask family, the port's controller now takes it directly - a Magic
Brush gesture on a compound resolves `editableDrawingComponent` and
publishes through the same surgical child rewrite + re-compose +
history/persistence transaction as the standard brush, wrapped in its own
"Magic Brush" undo group. The selection UNIONS onto the selected
component's coverage (draw) or subtracts from it (erase) - the measured
AI Select commit modes 3 and 5; see "The AI Select commit (measured)".
A procedural selection resolves a
target (the no-op rewrite probe passes) but the commit's surgical rewrite
refuses the non-drawing child and the gesture no-ops without redirect.
The coverage semantics are now MEASURED - see "The AI Select commit
(measured)" below; the draw is a maximum-union, not a replace.

## The AI Select commit (measured)

The Magic Brush's app-level commit, decoded from the AppCoreShared dump
(`-[MOVariant(LocalAdjustmentsLayer) addToOrCreateLayerWithMask:erase:brushSettingsManager:alertUserProvider:]`
wrapping `addMask:toLayer:erase:alertUserProvider:`), with the IC back-end
probed by the geometry oracle's `compound-combine-dng` mode:

1. THE GESTURE SHELL: `switchToOrCreateAppropriateLayerForCursorTool:`
   with tool 0x30 (AI Select) / 0x31 (AI Eraser) resolves or creates the
   target layer, `beginTemporalChanges` opens the transaction, and a
   successful commit closes it with the undo action
   "CURSOR_TOOLTIP_AI_SELECT_TITLE" / "CURSOR_TOOLTIP_AI_ERASER_TITLE"
   (a failure calls `cancelTemporalChanges`).
2. THE TARGET: `[layer.mask selectedMaskForOperationClass:10 error:]`
   resolves the edit target (class 10 = the auto-mask family; a failure
   logs "Error getting mask for Auto Mask" and refuses). The resolution
   is now measured end to end (ImageProcessing 0x584c..0x5b1c): with
   submasks AND a selection, the class-10 test block is `index ==
   selectedSubmaskIndex` (the block invoke at 0x5b9c) - the SELECTED
   child resolves REGARDLESS OF ITS TYPE, a cached-Luma (257) child
   included; with NO submasks or NO selection the test block is
   `MaskType < 255` (the topmost child passing it, skipping luma
   children); a nil found (or a found equal to self) returns SELF - the
   root mask itself - and a found child returns its OWN loaded mask
   (loadMaskWithHandle). A parametric target prompts
   `runRasterizeMaskAlert` first and takes `maskByRasterizingMask:` on
   proceed.
3. THE RECORD: the incoming selection mask gets
   `setMaskCompositionParameters:handle:` with the 16-byte record
   (enabled, opacity 1.0, mode = erase ? 5 : 3, opaque 0) - mode 3 is
   MAXIMUM (draw unions), mode 5 is SUBTRACT.
4. THE COMMIT: `compileCompositeMask(@[targetHandle, incomingHandle])`
   builds a mini-compound, `rasterizeMask:` flattens it, so the coverage
   is blend(incoming, over: target, mode) on the native Gray8 lattice.
   The rasterized result inherits the TARGET's userData (AppCoreShared
   0x1cbe68..0x1cbfd4: userDataForType:0 and :1 read from the resolved
   target's handle - type 0 the UUID, type 1 the name - and are set on
   the result; that is why the replaced child keeps the selected
   submask's own identity). Then:
   - a COMPOUND layer mask: `maskByReplacingComponent:withComponent:`
     replaces the compound's SELECTED component with the rasterized
     combination (the layer keeps its compound; this flow is where the
     "replaced child carries the incoming's UUID" storage law comes
     from);
   - a flat layer mask: `loadMaskWithHandle:` + `setMask:` + the mask
     becomes the single rasterized combination.
5. THE COMBINE BACK-END (the oracle's `compound-combine-dng`):
   `IC_MaskCompositeBuild` over RAW operand handles (the
   `compileCompositeMask` shape) is accepted and produces a new type-255
   root whose children are the operands verbatim, each with the DEFAULT
   record (enabled, 1.0, mode 0). A type-255 compound operand is REFUSED
   with status 4 in every position - ImageCore logs "IC_MaskCompositeBuild
   does not currently support nested composite masks" - so no combine
   ever nests or flattens a compound operand.

6. THE LAYER RESOLUTION (measured): the gesture resolves its target
   through `switchToOrCreateAppropriateLayerForCursorTool` ->
   `findAppropriateLayerForCursorTool`, which takes the ACTIVE layer if
   `isAppropriateLayer` holds (enabled +
   `[CursorToolImageCoreUtil isCursorToolValid:forLayerType:]` - the
   validity table: tools {29, 30, 32, 36, 37, 48, 49, 50, 51} are valid
   ONLY for layer type 0, tool 45 for type 2, tool 46 for type 1, tool 31
   for ANY type) and otherwise the FIRST appropriate local adjustment
   layer - the resolution IS the redirect
   (`setActiveLocalAdjustmentLayer`). With no appropriate layer the tool
   creates a new one named `defaultLayerNameForCursorTool`: tool 0x1e
   (the Magic Brush) = MAGIC_BRUSH_MASK_LAYER_NAME, tool 0x30 (AI
   Select) = AI_MASK_LAYER_NAME, 0x24/0x25 the gradient names, 0x2d
   HEAL_LAYER_NAME, 0x2e CLONE_LAYER_NAME. The submask names follow the
   same table (`defaultSubmaskNameForCursor`: SUBMASK_MAGIC_BRUSH,
   SUBMASK_AI_SELECT, ...). Note the tool-id distinction the names
   reveal: 0x1e is the Magic Brush and 0x30 the AI Select - two separate
   cursor tools that share the addMask commit and the adjustment-only
   validity.

Port status: COMagicBrushController now carries the measured arithmetic.
The component path's draw is blend(selection, over: component, maximum)
and its erase blend(selection, over: component, subtract), both through
`NativeMaskCompositionParameters.blending` (the measured Gray8 law); the
flat path's draw unions the resampled selection onto the layer's current
coverage (maximum) instead of replacing it, and the flat erase keeps the
subtract. The measured layer resolution is ported: the gesture resolves
the active adjustment-type layer, redirects to the first one when the
active layer is not appropriate, and creates a "Magic Brush Mask" layer
(the MAGIC_BRUSH_MASK_LAYER_NAME leg) when none exists. A resolved
COMPOUND target routes through the measured component loop (above). A
resolved COVER target (a repair layer's drawing with Cover metadata)
is REFUSED BY THE ENGINE, now measured by the geometry oracle's
`cover-deposit` mode (cover-deposit-golden.ndjson): the original's
selectedMaskForOperationClass:10 ACCEPTS a cover drawing (the class-10
test block is just "MaskType < 255", ImageProcessing 0x5bd8), but the
deposit's IC_MaskCompositeBuild on [cover, incoming-with-record]
fails with status 4 and its own log line - "IC_MaskCompositeBuild does
not currently support clone/heal layers inside of a composite mask" -
so the rasterize never runs and the cover keeps its type and arrows.
The port's flat refusal of cover targets is the faithful app-level
analog of this engine refusal (the original fails the deposit at the
compile step; the port refuses earlier with the same untouched-layer
outcome).
The measured parametric rasterize-alert flow is ported
(`addMask:toLayer:erase:alertUserProvider:`, AppCoreShared 0x1cbc14..
0x1cbc78): a deposit whose target mask is parametric asks the alert
provider first (`runRasterizeMaskAlert` -> AlertResult.proceed), and on
proceed rasterizes the target (`maskByRasterizingMask:`, the port's
`LayerNativeMaskEditor.rasterizeProceduralMask`) before the deposit
continues; cancel aborts with no change, and a nil provider rasterizes
silently (the measured `cbz x21` branch). The PROVIDER's own law is
measured too (Main's CaptureOne.LocalAdjustmentsAlertUserProvider
`runRasterizeMaskAlert`, 0x100246a14): while the
WarnWhenRasterizingParametricMask user default is on - its factory
registration (AppCoreShared `-[NSUserDefaults(Warnings)
registerWarningsUserDefaults]` 0x49e78, the 31-entry dictionary, all
kCFBooleanTrue, this key at index 27) is ON out of the box - it shows a
modal alert ("Do you want to rasterize the mask?" / "This operation
requires the mask to be rasterized. This means that you will not be
able to edit the parametric mask any longer.", Rasterize/Cancel, a
suppression button whose checked state on the Rasterize answer writes
the key back OFF); a disabled warning proceeds silently with
alertDisplayed false. The Warnings preferences pane's "Warn when
rasterizing a parametric mask" checkbox (WarningsPrefPaneView.nib,
bound to values.WarnWhenRasterizingParametricMask) is the other
switch. A compound whose SELECTED
child is procedural takes the SAME gate: the target submask resolves
(selectedMaskForOperationClass accepts it), the alert fires, and on
proceed the child copy is converted in place into a drawing with its
evaluated coverage (the port's NativeMaskArchive.rasterizingComponent -
the archive-side maskByRasterizingMask), so the deposit strokes the
converted child through the ordinary component loop; cancel aborts the
gesture, and undo reverts the conversion together with the stroke.
The AI Select flows take the SAME gate: ICSegmentationMaskApplier's
deposit (AppCoreShared 0x29da5c, its block context carrying the
(provider, brushSettingsManager) pair captured from
init(alertUserProvider:brushSettingsManager:)) calls the measured
wrapper addToOrCreateLayerWithMask:erase:brushSettingsManager:
alertUserProvider: (0x1cc288), which calls addMask:toLayer:erase:
alertUserProvider: - one gate for the Magic Brush, the AI Eraser and
the segmentation deposits alike; the port's single deposit path
(COMagicBrushController) is that gate.
The original's layer enabled flag (ZENABLED)
is ported: persisted, the eye UI, undo, and the render pipeline all
respect it.
`MagicBrushCompoundTests` pins the compound draw/erase, the
SelectedSubmaskIndex routing, the document
persist/undo/redo round-trip, the flat draw union and erase subtract
(the port's first flat Magic Brush interaction pins), the measured
resolution: the redirect to the first adjustment layer and the
"Magic Brush Mask" create leg, and the parametric rasterize-alert flow
at BOTH targets (the flat layer primitive and the compound's selected
procedural child: the alert-gated rasterize on proceed, the silent
nil-provider branch, the cancel abort, the child-conversion archive law
with the unchanged recomposed coverage, and undo reverting the
conversion with the stroke).
The deposit target matrix's last corner is pinned by the port's own
asset model: NativeMaskAsset.init only accepts covers, compounds and
cached lumas - a flat drawing or procedural archive throws
unsupportedRaster (the reader, measured) - so a flat native layer loads
as SAMPLES plus its ZMASKUUID binding and never carries a runtime
asset. The flat deposit guard (nativeMaskAsset == nil) therefore
refuses exactly the cover (the engine refusal above), a compound that
failed its component resolution, and the cached luma (unmeasured - fail
closed), and PASSES every flat drawing or procedural target (a nil
asset) onto the samples deposit, with the persistence re-binding the
changed pixels as a new archive version. The measured class-10
resolution agrees (selectedMaskForOperationClass, ImageProcessing
0x584c): a flat layer resolves to its OWN mask (the class-10 test block
is just "MaskType < 255"), so the original's deposit onto a flat drawing
is the samples blend the port implements.
The cached-LUMA corner is now MEASURED (the oracle's luma-deposit
mode, luma-deposit-golden.ndjson, 4 records: a real archived 257 root
authored by the luma oracle's compute mode - the SetType 0x1256efc
chain, regenerated with `luma <ImageCore> compute rgb16.bin 128 96
parameters.bin out.comask out.gray8` over a diagonal RGB16 ramp guide
and the byte-range parameters start 64/end 191/falloff 10/245/radius
0/sensitivity 50 (the LumaRange record's units are 0-255 bytes, not
0-1 floats - the port's default 20/235/0/255), reloaded fresh per
variant): IC_MaskCompositeBuild ACCEPTS the
type-257 operand in BOTH operand orders (buildStatus 0, unlike the
covers' status 4), the IC_MaskRasterize flatten runs, and the flat
result is a TYPE-0 DRAWING (the archive's MaskType chunk reads 0; the
257 record and its LumaRange parameters are destroyed) with the blended
coverage flowing (the band sample 255 = max(luma, incoming)). The
app-level chain fires NO rasterize alert for this target:
LocalAdjustmentMask's isParametric is now measured at its initialization
(initWithHandle:..., ImageProcessing 0x3d04..0x3d24) as `maskType in {3,
4}` - the LINEAR and RADIAL GRADIENT types only (`subs w8, w27, #3; cmp
w8, #2; cset lo` on the maskType argument; the sibling ivars pin the
same table: type 255 -> isComposite, 257 -> hasLumaRange, 3 ->
isLinearGradient, 4 -> isRadialGradient) - so a 257 luma is NOT
parametric, and selectedMaskForOperationClass:10 resolves the layer to
its own mask (SELF) for the direct deposit. The port's Magic Brush now
takes this leg (COMagicBrushController: the guard admits the .luma asset
and LayerNativeMaskEditor.convertingLumaMaskToDrawing drops the asset
after the "Before" snapshot - the samples and the ZMASKUUID binding
stay, the stroke deposits onto the samples, the persistence re-binds
the changed pixels as a drawing archive under the same UUID, and undo
reverts the conversion with the stroke; pinned by
MagicBrushCompoundTests' luma draw/erase pair). A side note of the same
measurement: the port's compound parametric gate
(componentIsProcedural = maskType in [1, 3, 4]) is broader than the
original's by the CONSTANT kind (type 1) - unreachable in practice (the
AI submasks are authored as drawings, and no menu kind creates a
constant), but a foreign constant child selected in a compound would
get the alert in the port where the original deposits silently.
The compound's selected-LUMA-child leg is measured and ported too: the
resolution accepts the selected 257 child by its INDEX (the selection
test block above), the isParametric gate skips it (maskType in {3, 4}
only), the compile takes the 257 operand directly (the luma-deposit
golden) and the flatten REPLACES the child with a type-0 drawing at
the commit - the addMask tail's isComposite fork (AppCoreShared
0x1cc000..0x1cc044: maskByReplacingComponent:withComponent: with the
flat that inherited the child's UUID and name) - so even a stroke that
leaves the coverage unchanged (a selection inside the luma's saturated
band) still converts the child. The port takes the same law:
editableDrawingComponent accepts the 257 child (its target raster is
the cached luma coverage, no rasterize alert),
NativeMaskArchive.convertingComponentRaster is the archive-side
replace (the child's LumaRange payload and cached Map are stripped,
the type becomes 0 and the blended Map is appended, the identity and
the CompParam record untouched), and the commit's no-change guard is
skipped for the luma flag (the conversion is the change). Pinned by
the MagicBrushCompoundTests luma-child draw/erase pair (the converted
child's type/coverage, the untouched sibling, the recomposed root, the
no-alert pin and the undo restore).

## The submask menu (measured)

The Layers tool's "Add Submask" menu, decoded from the Main dump's
selector table, the relative method lists and the msgSend trampolines:

1. THE MENU MODEL: 27 actions = 9 submask KINDS x 3 OPERATIONS
   (submaskAdd/Subtract/Intersect<Kind>:). The kind enum (the
   createSubmaskWithMaskType: stubs): 0 = LumaRange, 1 = Subject,
   2 = Background, 3 = People, 4 = AiSelect, 5 = RadialGradient,
   6 = LinearGradient, 7 = Brush, 8 = MagicBrush. The operation enum:
   0 = Intersect, 1 = Add, 2 = Subtract.
2. THE OPERATION-MODE TABLE (measured at 0x101549a6c): Intersect -> 2,
   Add -> 0, Subtract -> 5 - VERBATIM the port's
   NativeMaskCompositionParameters.Mode raw values; the UI's menu
   operation maps onto the submask's CompParam mode with no translation.
3. THE DISPATCH: every menu action is a 3-instruction stub passing
   (kind, operation) to createSubmaskWithMaskType:maskOperation: on the
   menu controller, which resolves [[self selection] primaryVariant] and
   forwards to a factory singleton's
   createSubmaskWithVariant:maskType:maskOperation:uiDelegate: (the
   validation side calls validateSubmaskAction; the analytics tail is
   trackSubmaskCreationWithMaskOperation:maskType:). The factory's kind
   switch (0x100227d54):
   - Brush (7) / MagicBrush (8) / RadialGradient (5) - and by the same
     shape AiSelect (4) and LinearGradient (6) -
     `createEmptySubmaskForCursorToolWithCursor:<tool> blendMode:<mode>`
     with the tool ids 0x1d (Brush), 0x1e (MagicBrush), 0x25
     (RadialGradient): an EMPTY submask for the tool's cursor, carrying
     the operation's blend mode. The Magic Brush submask is exactly the
     tool-0x1e empty-submask leg.
   - LumaRange (0), decoded in full this pass (Main 0x100227e04..0x100227e94):
     `[variant image].isDrawingMask` (the MOImage master-mask BOOL) gates the
     action - while the image's mask is a drawing mask the factory SILENTLY
     does nothing (no dialog, no submask, no analytics); a variant without an
     image TRAPS (brk #1). Otherwise the blend mode comes from the same
     op-to-mode table and the factory calls the menu action's UI DELEGATE:
     `presentDialogForAddingNewLumaRangeSubmaskFor:blendMode:
     analyticsReporter:` - the dialog's Apply creates the submask later, so
     this path never runs trackSubmaskCreation (the empty-tool kinds do).
   - Subject (1) / Background (2) / People (3): the
     `document.segmentationMaskingJobManager` arc
     (createSkinMaskAsSubmaskFor:compositionMode:
     shouldCreateSeparateMasks:) - the AI segmentation feature, a
     separate track.
4. THE EMPTY-SUBMASK FLOW (found and measured - AppCoreShared, MOVariant;
   the earlier miss was a transcription error: the imp is 0x39d1c0, not
   0x39e0c0; the relative method-list scan is authoritative).
   -[MOVariant createEmptySubmaskForCursorToolWithCursor:blendMode:]
   (0x39d1c0 -> Swift 0x39d068): createEmptyMaskOfType:0 (an empty drawn
   mask on geometryTransformer.rawSize - the RAW grid), the name from
   +[MOVariant defaultSubmaskNameForCursor:], then
   createAndSelectSubmaskWithMaskContents:newSubmaskName:blendMode:
   selectNewSubmask:YES; on success the document's cursor manager re-arms
   the SAME tool.
   createAndSelectSubmaskWithMaskContents:... (Swift body 0x39d204), one
   beginTemporalChanges group: layer = activeLocalAdjustmentLayer (nil ->
   fail), layerMask = layer.mask, the record (enabled, opacity 1, mode,
   0), imageCoreHelper setMaskCompositionParameters, maskByAddingComponent
   (ImageProcessing 0x5cd4 - the port's graph add). submaskCount == 2
   identifies the flat-to-compound PROMOTION:
   - userRenamedLayer (not a default-stem name): the original submask
     (index 0) gets uniqueNameForOriginalSubmaskBasedOnMask: - named by
     its own MASK TYPE (defaultSubmaskNameForSubmask:, 0x1b6968: 257 ->
     SUBMASK_LUMA, 3 -> SUBMASK_LINEAR_GRADIENT, 4 ->
     SUBMASK_RADIAL_GRADIENT, type 0 with metadata MaskGenerator ->
     AISubject/AIBackground/AISkin -> SUBJECT/BACKGROUND/PEOPLE, any other
     drawn mask -> SUBMASK_BRUSH; uniquified).
   - a default-named layer: the original submask takes the LAYER's name and
     the layer is renamed to +[MOVariant uniqueLayerName:
     defaultGroupName existingLayers:] (GROUP_MASK_LAYER_NAME).
   Then the NEW submask (last index) gets +[MOVariant
   uniqueSubmaskName:targetMask:] (0x1b6f00: the non-nil submask names,
   uniqueName:existingNames:), setIsDirty:YES, the selection index
   (selectNewSubmask ? count-1 : layer.mask.selectedSubmaskIndex) -
   layer setMask: - changeActiveLocalAdjustmentLayer:newActiveSubmaskIndex:
   updateCursor:NO - setExpandSubmasks:YES -
   commitTemporalChangesWithUndoAction: with the RAW TEMPLATE name. Any
   failure -> cancelTemporalChanges (no undo item).
5. THE NAMING LAW (measured live: the probe binary in a bundle with the
   real app's Resources, linking AppCoreShared; en values from en.lproj):
   every COLocalizedStrings call site in this family passes the literal
   argument @"{i}", so ALL default layer/submask names are TEMPLATES -
   submasks: "Brush {i}", "Magic Brush {i}", "Linear Gradient {i}",
   "Radial Gradient {i}", "AI Select {i}", "Luma Range {i}", "Submask {i}";
   layers: "Brush Mask {i}", "Magic Brush Mask {i}", "Linear Gradient Mask
   {i}", "Radial Gradient Mask {i}", "AI Mask {i}", "Heal Layer {i}",
   "Clone Layer {i}", "Adjustment Layer {i}", "Filled Layer {i}",
   "Subject Mask {i}", ... ; defaultGroupName = "Mask {i}".
   uniqueNameWithTemplate:existingNames: (0x1b6b30): split at "{i}",
   NSScanner over each existing name (prefix -> integer -> suffix ->
   isAtEnd), MAX index + 1, starting at 1; a template without the marker
   is returned verbatim (probed: ["Brush 10","Brush 2"] -> "Brush 11";
   bare "Brush" never matches). uniqueName: (0x1b6dc4) appends " {i}" when
   missing. userRenamedLayer: (0x1b6fe8): hasPrefix against the 26
   default stems (the " {i}" stripped) - the group template is NOT in the
   set (probed: "Masque" counts as renamed). The layer-CREATE leg
   (createAndAddNewLocalAdjustmentLayerOfType:, 0x1cc988) ALWAYS runs
   uniqueLayerName:existingLayers:, so the first Magic Brush layer is
   "Magic Brush Mask 1" - a correction to the port's earlier
   approximation.

6. THE SEGMENTATION ARC (measured this pass; the C engine contract under
   the Swift job manager). The menu's kind switch calls
   createSubjectMaskAsSubmaskFor:compositionMode: (Subject),
   createBackgroundMaskAsSubmaskFor:compositionMode: (Background) and
   createSkinMaskAsSubmaskFor:compositionMode:shouldCreateSeparateMasks:NO
   (People) on document.segmentationMaskingJobManager
   (AppCoreShared.SegmentationMaskingJobManager, method list 0x475c70) -
   Swift/async, bottoms out in the ML models. The portable evidence is
   the ImageCore C engine (nm -gU offsets):
   IC_SegmentationSessionCreateV1 0x11e173c (const IC_ProcessSettings*
   seed - the session's settings provider derives every render from
   this seed), Preflight 0x11e21c4, IsReady 0x11e2558, FindMaskAtPoint
   0x11e25ec, FindMaskFromRectangle 0x11e2964, FindMaskForSkinV1
   0x11e2cf4, FindMaskForSubjectV1 0x11e315c (Background = subject
   inverted), Terminate 0x11e1e24, SessionFree 0x11e3558; Mask:
   GetBounds 0x11e13fc (16-byte {x,y,w,h} POD returned in x0/x1),
   GetBitmap 0x11e14d0, IsTouchingEdge 0x11e1544,
   CreateFullResolutionBitmap 0x11e15d4, Refine 0x11e35d0, Free
   0x11e1668; Analysis (contours) 0x11e02e0+.

   PREFLIGHT(session, processor, type) decoded at 11e21c4: type > 1
   (SKIN) returns 0 WITHOUT the SAM encoder; type <= 1 ->
   SAMDetector::Preflight(processor) (state gate at this+0x50: 1 ->
   return 0, 2 -> return 0x12 cancelled) ->
   SegmentationProcessSettingsProvider::GetSettings(processor,
   1000.0f, true) -> ICP_ProcessToBitmap(processor, settings, 1, buf,
   1024, 1024, 1) -> CreateImageEmbedding (the ONNX/CoreML SAM encoder;
   runs CPU-only in the sandbox). The provider's GetSettings (10588bc):
   global ImgCore processor-registry lookup (key = the processor
   handle, value+0x50 = the CRawImage attached by ICP_SetSource), then
   GetDefaultCameraProcessSettings(CRawImage&, 0x514, settings, 1),
   a SIZE GATE: fail when RAW width < 1000 AND height < 1000 (the
   1000.0f proxy), then Raw2Canvas/Canvas2Raw center prep, two 0x400
   strncpy's from the SEED settings' string slots (+0x116a4 -> the
   proxy path, +0x11ab0 -> the film curve) into the reduced settings,
   a hardcoded "sRGB IEC61966-2.1" output profile at +0x11ec8, the
   proxy block at +0x120ac8 (type 2, scale = proxySize/max(canvas
   dims)), and ICP_GetAutoAll(processor, settings, autoParams) - a
   WARNING only, unless it returns 0x12 (cancelled -> null settings).

   THE ORACLE RUN (segmentation-subject-dng, the 1280x960 fixture; the
   320x256 fixture fails the size gate with status 0x23 "Failed to
   get process settings"):
   - session created; IsReady(1) 0 -> Preflight(processor, 1) = 0 ->
     IsReady(1) = 1 (the encoder embedding ran; "AI: MaskEncoder is
     resolved with MLComputeUnitsCPUOnly").
   - FindMaskAtPoint(640,480) = 0: a real SAM mask - bounds {0,0,1024,
     960}, touchingEdge 1, Gray8 bitmap 1024x960 stride 1024 format 12,
     coverage 960679/983040 (97.7%), sum 244973145; the eSamDecoder.onnx
     loaded on CPU.
   - FindMaskFromRectangle(256,240,1000,720) = 0: bounds {0,0,1024,960},
     coverage 381784/983040 (38.8%). The mask raster is the PROXY space
     (the 1024-wide fit of the 1280x960 raw), NOT the raw grid;
     CreateFullResolutionBitmap is the upscale.
   - FindMaskForSubjectV1 (0 and inverted 1) = 21 and FindMaskForSkinV1
     = 21: SubjectDetector::FindSubjectMask ->
     FindU2NetSubjectMask(processor, ...) calls the SAME provider
     GetSettings(processor, 320.0f, false) - the U2Net/subject model's
     proxy is 320 - then CImgCore::ProcessToBitmap(processor,
     settings, quality 2, ...) which requires the DOCUMENT PROXY FILE
     ("proxy open error", status 0x15/21) - the seed settings' +0x116a4
     proxy path slot is empty in the synthetic fixture (a real document
     always has its pre-rendered proxy). The skin path fails the same
     way before its model runs.
   - Terminate = 0. Status classes measured: 0 ok, 0x12 cancelled,
     0x15/21 proxy open error, 0x23/35 settings-null (image under the
     proxy size, or the processor missing from the registry).

7. THE LUMA APPLY'S NAMING LAW (measured, AppCoreShared 0x3d2280 - the
   dialog's publish for BOTH the add and the replace/edit attachment):
   the incoming Luma mask is NAMED BEFORE the graph add -
   uniqueSubmaskName:targetMask: (0x3d2724) over the COLocalizedStrings
   SUBMASK_LUMA template ("Luma Range {i}"), then
   setSubmaskNameOnMaskHandle:newSubmaskName:error: (0x3d274c) on the
   incoming handle, THEN maskByAddingComponent (0x3d279c). After the
   add: isComposite (asked on the ORIGINAL mask, 0x3d27cc..0x3d27d8)
   routes - if the ORIGINAL was already composite,
   selectedSubmaskIndex -> setSelectedSubmaskIndex: restores the NUMERIC
   selection (0x3d27f0..0x3d280c) and no naming leg runs; if the
   ORIGINAL was NOT composite (the flat-to-compound PROMOTION), the
   apply names submask 0 and the layer keyed on +[MOVariant
   userRenamedLayer:] (0x3d24cc): a DEFAULT-named layer hands its name
   to submask 0 (maskBySettingSubmaskName:submaskIndex:0 at 0x3d2d40)
   and becomes a fresh uniquified group layer (defaultGroupName +
   uniqueLayerName:existingLayers:, 0x3d2dcc..0x3d2e18); a USER-RENAMED
   layer keeps its name (the 0x3d2a2c leg reads it) and submask 0
   takes its own mask type's template
   (uniqueNameForOriginalSubmaskBasedOnMask:, 0x3d2ca8) - the SAME law
   as the submask flow's promotion. The replace path
   (topmostMaskPassingTest: + maskByReplacingComponent:withComponent:
   error:, "Warning: It seems the luma mask we are editing has been
   deleted?" when the component vanished) never renames. The error
   strings anchor the function: "Unable to find the layer on which the
   Luma Range Window was open." / "Error replacing a Luma Range
   submask in a composite mask: ".

Port relevance: PORTED (this pass). LumaRangeSession captures the
promotion trigger at init (an .add on a non-composite source) and its
apply runs the measured naming legs: submask 0 = the layer's name
(default-named layer) or its own type template uniquified over the
compound (user-renamed layer); the layer rename rides INTO the same
"Luma Range Mask" transaction through LayerNativeMaskEditor.publish's
renamingLayerTo parameter. The edit/replace path and the compound-add
path never rename. Tests: LumaRangeSessionTests (the default-named
promotion + one-undo-both, the user-renamed own-type naming, the
compound no-rename).

8. THE MENU'S UI SURFACE (measured this pass). The 27 items live in the
   Layers tool's xib, wired to the submask<Op><Kind>: selectors and
   validated through ONE table (Main 0x101050928..0x101050c00) whose
   order is the menu's own: per operation group - Subject, Background,
   People, AiSelect, Brush, MagicBrush, RadialGradient,
   LinearGradient, LumaRange (Add group first, then Subtract, then
   Intersect). The item titles come from the app-wide menu title table
   (0x1013bc1d8..0x1013bc798): the BARE kind names - SUBMASK_SUBJECT
   "Subject", SUBMASK_BACKGROUND "Background", SUBMASK_PEOPLE
   "People", CURSOR_TOOLTIP_AI_SELECT_TITLE "AI Select", and the
   *_NO_INDEX variants "Brush" / "Magic Brush" / "Radial Gradient" /
   "Linear Gradient" / "Luma Range" (the kind list appears TWICE in
   the table, on two tag paths) - plus the section words
   SUBMASK_ADD "Add" / SUBMASK_SUBTRACT "Subtract" /
   SUBMASK_INTERSECT "Intersect" and the neighboring
   MODIFY_LUMA_RANGE / COMMAND_MOVE_BACKGROUND_ADJUSTMENTS_TO_NEW_
   LAYER titles. The submask ROW (SubmaskTableCellView.nib): 280x26,
   a composition-mode icon (intersect_selected et al.), an editable
   name field, and a 50x20 "Modify" button with
   configurationButtonAction:. A separate three-item menu (Main
   0x10127a08c) wires Add/Subtract/Intersect items with the raw
   operation tags (1/2/0) to the createSubmask: action - the
   Swift-side kind dispatch.

Port relevance: PORTED. SubmaskMenuEditor (AppCoreShared) carries the
menu model (Kind/Operation + the measured op->mode table), the naming
law (SubmaskNaming - templates, the scanner uniquifier, the
default-stem check), and the full createEmptySubmask flow over the
addSubmask back-end: the promotion naming law, the layer rename, the
selection index and the raw-template undo action. The segmentation kinds
are ported this pass: createSubmask starts the measured job
(SubjectMaskingEngine / its inversion / SkinSegmentationEngine) and the
delivered mask is authored by SubmaskMenuEditor.createAISubmask - a
drawn Gray8 raster on the layer's raw grid (bilinear resample of the
engine's float mask), type-1 userdata MaskGenerator = AISubject /
AIBackground / AISkin (NativeMaskMetadata.settingMaskGenerator, the
0x9728 setter law), through the shared createAndSelectSubmask flow with
the kind's own template ("Subject Mask {i}" / "Background Mask {i}" /
"People Mask {i}") - so the promotion naming, the selection index, the
composition mode and the raw-template undo action all follow the same
law. The People kind stores no SkinOptions metadata (only the measured
KEY is known; no session-file example fixes its JSON shape).
NativeMaskArchive.settingSubmaskName(_:at:for:) is the measured
maskBySettingSubmaskName:submaskIndex:error: (bounds-checked, other
type-1 keys preserved). The Magic Brush controller's create leg now
uniquifies MAGIC_BRUSH_MASK_LAYER_NAME. The Luma Range KIND is ported
this pass: ImageBase.isDrawingMask (the MOImage master-mask BOOL),
SubmaskMenuEditor.lumaRangeDialogPresenter (the measured UI-delegate
seam - the editor dispatches the kind-0 guard + the op-to-mode blend
mode), and the apply's naming law through
NativeLumaRangeMask.attaching(newSubmaskName:) -
LayerNativeMaskEditor.addLuma and LumaRangeSession both uniquify the
SUBMASK_LUMA template over the source's submask names before the add.
Still open (now closed by the next item, "The submask rows"):
layer.expandSubmasks had no port-side layer model field and the submask
ROWS were a future UI arc. The Layers-tool submask MENU VIEW is PORTED
this pass:
the "Add Mask" menu (ADD_SUBMASK_ACTION_NAME) in LayerInspectorView's
footer - three operation sections in the xib's Add/Subtract/Intersect
order, each with the nine kinds in the measured validation order, each
item calling SubmaskMenuEditor.createSubmask, disabled unless the
active layer is the tool's adjustment layer; the Luma Range kind's UI
delegate (the measured presentDialogForAddingNewLumaRangeSubmaskFor:
seam) is wired on the tool's appearance into the tool's existing
LumaRangeToolView popover. The rows are ported as the next item below.

## The submask rows (measured)

The Layers tool's outline rows (SubmaskTableCellView populate law
0x1000b12e8, SubmaskViewModel.initWithLayer:mask:submaskIndex:
0x1000b2404, LocalAdjustmentsInspectorTool's outline data source
0x10127e7dc..0x10127e8b4):

- The ROW CLASSIFIER (0x1000b2a0c): the submask's maskType selects
  Luma parameters first (Luma Range), the procedural kind second
  (3 = Linear Gradient, 4 = Radial Gradient), the type-1 generator
  metadata third (AISubject / AIBackground / AISkin), and everything
  else - no generator, an unknown generator, or a metadata error - is
  Brush.
- The NAME: nameOfSubmaskAtIndex: ?? "Submask"
  (SUBMASK_FALLBACK_NAME_NO_INDEX, a bare name with no {i} marker).
- The COMBINATION ICON (0x1000b1a80): byte 3 hides the view; the first
  submask (index 0) always hides it; Add 0 / Intersect 2 / Subtract 5
  carry an icon; the table maps erase 1, maximum 3, minimum 4, >5 and
  a nil helper to hidden. Ported as SubmaskRowModel.combination, a
  Mode? that is nil for every hidden case (an unrecognized raw mode
  also maps to hidden, matching the native table law).
- The TYPE ICONS: range_luma(_selected), subject_mask(_selected),
  background_mask(_selected), people_mask(_selected), and the
  cursor_tool_brush_group_* TIFFs for brush / gradient / radial.
- The MODIFY BUTTON: visible ONLY on Luma Range rows
  (COMBINE_MASKS_MODIFY_LABEL "Modify"); its action is
  changeActiveLocalAdjustmentLayer:newActiveSubmaskIndex: (the model's
  own index) + lumaRangeMask: (opens the Luma Range editor).
- THE RENAME (controlTextDidEndEditing: 0x1000b247c): trim the edited
  string; empty reverts the field; unchanged is a no-op; otherwise ONE
  "Rename Mask" transaction (RENAME_SUBMASK_ACTION_NAME) renames the
  component AND re-selects the renamed submask inside the same
  transaction (changeActiveLocalAdjustmentLayer:newActiveSubmaskIndex:
  with the model's own index, updateCursor:NO) - renaming an
  unselected row also selects it.
- THE SELECTION (changeActiveLocalAdjustmentLayer:
  newActiveSubmaskIndex: 0x101281e68): issued WITHOUT a temporal-
  change group, so selections never enter the undo history; -1 is the
  collapse reset.
- EXPAND / COLLAPSE (outlineViewItemDidExpand: 0x10127c094 /
  outlineViewItemWillCollapse: 0x10127c120): expanding sets
  layer.expandSubmasks YES; collapsing sets NO and, when the collapsed
  layer is the active layer, defers a selection reset to -1; the
  createAndSelectSubmaskWithMaskContents: commit also sets
  expandSubmasks YES, so a new submask's row is immediately revealed.
- DOUBLE-CLICK RENAME (doubleClickOutlineView: 0x10127b524): the
  row's text field only (startEditingAtRow: ->
  startEditingWithTextField:).

Port relevance: PORTED. LayerBase.expandSubmasks (the measured
LayerViewModel KVO field), SubmaskMenuEditor.SubmaskRowModel +
submaskRowModels(for:variant:) (rows exist only for compounds with
two or more components; the flat and single-component cases have no
children, matching isItemExpandable), kind(of:) (the classifier),
combinationIconMode(of:at:), renameSubmask (the trim/empty/unchanged
no-ops, the one "Rename Mask" group, the in-transaction re-select,
bounds-checked), selectSubmask(at:) (no history group), and
createAndSelectSubmask's expandSubmasks = true. The UI:
LayerInspectorView's layer stack discloses the rows per layer when
expandSubmasks, with the measured combination/type icon laws, the
editable name ("Mask name" placeholder, empty reverts), the Modify
button on Luma rows only (select + open the Luma editor), tap-to-
select, external-rename sync, and the expand/collapse toggle whose
collapse clears the active layer's selection. Known deltas: the icons
are SF-symbol stand-ins for the original TIFFs, and the deferred
startUpdatingPreviewedStyleBrushOnLayerChange (the native's preview
brush pause on collapse) is not yet modeled.

## The gradient tool's app-level commit (measured)

The original's gradient overlay (`VariantLinearGradientLayer`, methods in
the dumped range at 0x1013b660c..0x1013b9xxx) commits the tool drag through
`refreshMask:` (0x1013b6fe0), whose call chain was decoded by resolving the
objc_msgSend$selector trampolines past the dumped range (lldb disassembly
plus the chained-fixup selref decode; the technique is recorded in the
session notes):

- `activeLocalAdjustmentLayer` -> `mask` (the active layer's mask model
  object) -> `maskByRemovingAIMetadata:` ->
  **`[mask maskByUpdatingOrAddingComponent:<gradient> error:&err]`** ->
  `setEditedMaskClonedHandle:`/`editedMaskClonedHandle` -> `setMask:` on the
  layer -> `markAsNewInLAMaskCache` -> `drawControlLayer`/`invalidate`; an
  error path formats a localized user-facing string
  (localizedStringForKey:value:table:).
- `feedCreateLinearOperation:` (0x1013b8990) is only the live drag-state
  capture (dragStart/EndPointInViewCoordinate, shift key, rotation,
  convertViewPointsToRawPoints:shouldFlip:, updateLinearGradientParameters:).

THE LAW: the gradient TOOL never flattens or refuses a compound at the
commit - it routes through the MASK OBJECT'S copy-with-transform component
API, exactly the app-level mirror of the port's `NativeMaskArchive`
copy-on-write graph edits. The selector family (the mask model's API,
decoded from the binary's method-name section):
`maskByRemovingAIMetadata:`, `maskByRemovingComponent:error:`,
`maskByReplacingComponent:withComponent:error:`,
`maskByUpdatingOrAddingComponent:error:`,
`maskByUpdatingOrAddingSubmask:error:`,
`maskByUpdatingArrowsOnFileRef:updateMode:error:` - the last one is the
submask menu family's back-end (the port's `LayerNativeMaskEditor.addSubmask`
is its reconstruction).

THE UPDATE-OR-ADD POLICY (decoded from the ImageProcessing disassembly,
`-[LocalAdjustmentMask maskByUpdatingOrAddingComponent:type:error:]` at
0x65b8; the 2-argument variant resolves the incoming component's type via
getMaskType:handle:error: first, and maskByUpdatingOrAddingSubmask:error:
routes through the same core):

- COMPOSITE mask: read selectedSubmaskIndex. With a selection (>= 0), the
  target is the component AT THAT INDEX - any type; the block predicate is
  literally self.selectedSubmaskIndex == candidate index. With no
  selection, the target is the topmost component whose type matches the
  incoming's (topmostMaskPassingTest with a type predicate).
- TARGET FOUND: the incoming inherits the target's composition record
  (getMaskCompositionParameters on the target, setMaskCompositionParameters
  on the incoming) and the target is REPLACED
  (maskByReplacingComponent:withComponent:error:) - position and the full
  16-byte CompParam preserved, exactly the port's measured replace law.
- NO TARGET: the incoming is ADDED (maskByAddingComponent:error:) with the
  native default composition (enabled, opacity 1, add).
- The result's SelectedSubmaskIndex is set from the original's - the
  selection carries over.
- FLAT mask: same type (or different types both < 255) - the incoming
  loads as the new mask (replace); a type >= 255 on either side (e.g. a
  cached Luma root, 257) - the incoming is ADDED, composing the flat root
  into a compound.

The port implements the WHOLE compound dispatch plus the flat compose leg:
GradientMaskEditor's applyLinear/applyRadial route compound layers through
replace-the-selected (or the matching-kind component) /
add-with-default-composition, and a flat cached-Luma root (type 257) takes
the same ADD through the flat-add promotion - the old root becomes the
compound's first child under its own UUID (the proven root/child alias),
the Luma child readable through cachedLumaMask, the incoming gradient
carrying the default record. GradientToolCompoundTests pins the selected
replace with the composition record preserved, the kind match, the add,
the radial-only match, the Luma compose (alias + parameters + coverage),
and the durable document round-trip. Covers still refuse (their flat
dispatch is unprobed).

The drag PREVIEW is ported on the same law: the legacy preview refused
native targets while the update-or-add policy was unmeasured; now
GradientMaskEditor.toolPreviewRaster builds the SAME dispatch IN MEMORY
over the frozen committed asset (pure archive work, off the main thread)
and AdjustmentToolController.previewGradient shows its composed coverage
through setMaskPreview - never publishing, never touching the history;
covers still refuse exactly like the commit. Tests: the preview raster
EQUALS the commit's published raster on every leg (the selected
replace, the matching-kind replace, the no-match add, the flat-Luma
compose), plus the controller-level async test (the compound drag
preview shows the composed coverage with the committed asset and the
history untouched, and the commit publishes exactly the previewed
coverage).

## The layer clone flow (measured)

The app-level layer copy is measured end to end, closing the
stale-Luma-cache clone corner:

- The duplicate flow (`-[MOImage cloneMaskWithUUID:variant:clonedMasks:
  maskType:maskTypesToTrack:retouchingMaskType:]`, AppCoreShared
  0x14e818) calls `cloneWithOptions:1` - bit 0, the submask UUID remap;
  the submask NAMES stay (bit 1 is not set).
- `-[LocalAdjustmentMask cloneWithUUID:options:error:]`
  (ImageProcessing 0x4234): `maskHelper cloneMask:` -> `IC_MaskClone`
  (ImageCore 0x11d58fc - a two-instruction zero-offset tail into
  `IC_MaskCloneMove` -> `CDrawBufManager::copyDrawBufToItem`, the PURE
  draw-buffer copy) -> the per-submask type-0 UUID rewrites (when bit
  0 is set) -> `compileCompositeMask:` (0x44c0 -> `IC_MaskCompositeBuild`,
  the structural compile whose children are the operands verbatim) ->
  the clone's in-memory composition.
- NO LUMA RECOMPUTE EXISTS ANYWHERE in the clone flow: a stale
  component cache (a Luma component whose cached raster predates a
  parameter change) is PRESERVED by the original exactly like the
  port's archive-level clone preserves it. The only re-evaluation is
  the explicit Luma Range compute chain. The port's idMaps mirror the
  options-1 remap (the submask UUIDs re-bound, the names kept).

## The variant mask reshape chain (measured)

The second dimension-transform surface (besides Save64, which never
re-grids): the VARIANT-TO-VARIANT mask copy, driven by
`VariantGeometryTransformerProtocol` (AppCoreShared) - the
transform-adjustments-between-variant-geometries feature. Six anonymous
Swift closures (0x3f10f8..0x3f2bc4 region, all referencing the protocol's
metadata at 0x683000) call one shared worker (0x3f48e0) which instantiates
`VariantMaskCloner` (init 0x3165e4: imageFile, maskCreator, maskReshaper,
maskHelper, logger, configuration; Configuration = allowsEmptyAIMasks +
recalculatesAIMasks) and calls its Swift
`cloneMask(_:settingsContainer:selectionPoint:)` (0x31666c, the call at
0x3f4ac0; the ObjC entry `cloneMask:settingsContainer:selectionPoint:error:`
is 0x316c2c, `aiMaskDescriptor(fromMask:)` 0x316658). The cloner maps a
source mask onto the target variant's geometry through
`LocalAdjustmentMaskReshaper` (ImageProcessing, `reshapeMask:selectionPoint:
error:` 0xe2ac) -> `-[LocalAdjustmentMask maskByReshapingWithSize:transform:
UUID:error:]` (0x4ce4) -> `ImageCoreHelper reshapeMask:width:height:transform:
error:` (0xb9e4) -> `IC_MaskReshape` (ImageCore 0x11d55e0). The point-level
twin is `reshapePoint:size:transform:result:error:` (0x50b0) -> the helper
(0xbad4) -> `IC_MaskReshapePt` (0x11d5908 -> `CDrawBuf::ReshapePoint`
0x125641c).

IC_MaskReshape's law (called as f(rawHandle, width, height, 0, 0,
transform, 1, &out)):

- THE IDENTITY EARLY-OUT: no crop offsets, transform 0, and the target
  dims equal the mask's own dims -> a plain `IC_MaskCloneMove` - the
  identity reshape IS a pure clone and never resamples.
- Otherwise `CDrawBufManager::createDrawBuf(width, height, sourceFormat)`
  then `CDrawBuf::Reshape(newDraw, source, 0, 0, transform, mode)`
  (0x1254ba4).

CDrawBuf::Reshape - the guards first: source == destination -> warning
"unable to reshape itself" + code 4; a path in progress on the
destination (+0xd1) -> error "path in progress" + 200; a clone/heal
source (the +0x150 word non-zero) -> ICERROR "IC_MaskReshape: does not
support clone/heal layers" + code 1000 - RETOUCH LAYERS NEVER CROSS
GEOMETRIES. Then the kind dispatch on the source's +0x188 word (copied
to the destination together with the 32-byte payload at +0x190 and 16
bytes at +0x1c8):

- 0 (raster): `IsConstantLocked(&locked, &value)` - a uniform-constant
  mask re-fills via `HomogenizeLocked(value)`, NO resample; otherwise
  `ReshapeRaster`.
- 1: a silent no-op, return 0.
- 2: ICERROR "unsupported mask type (yet)", return 0.
- 3: `Reshaping::LinearGradient` (0x1255cb4) - regenerated from its
  parameters, not resampled.
- 4: `Reshaping::RadialGradient` (0x1256048) - likewise.
- 0x101-0x103 (the AI/Luma classes): a SILENT no-op, return 0 - the
  AI masks are never resampled; `Configuration.recalculatesAIMasks`
  re-evaluates them on the target instead.
- anything else: the "unsupported mask type (yet)" error, return 0.
- 0xff (compound): each child is deep-reshaped into a FRESH 584-byte
  CDrawBuf at the destination's dims (the same transform/mode, a
  recursive Reshape), the new children collected, then
  `MakeCompositeMask(newChildren)` (0x12550f0) rebuilds the flattened
  raster. The compound's own raster is NEVER resampled. (When the
  source compound's +0xd0 byte is set, every child's +0xd0 is set.)

ReshapeRaster (0x12543dc): dims < 1 -> error "mask has invalid
dimensions" + 35; the float (format 13) converters must exist ->
"Unsupported pixel type" + 1000; `ClearLocked` on the destination
(which zeroes the kind word, drops the top layer, frees the +0x170 /
+0x178 descriptor and bumps the +0x14 serial with an ICLOG event);
then `P::Parallel::For` over rows. The scale law: mode 1 = stretch
(dW/sW, dH/sH independent); mode 2 = aspect-fit (the uniform scale
picked as the axis whose |scale-1| is smaller). `IC_MaskReshapeMode`
is exactly {1: stretch, 2: aspect}; the VariantMaskCloner flow passes
mode 1 and transform 0. The work is tiled 512x512 in the destination
((dW>>9 + 1) * (dH>>9 + 1) tiles), each tile's corners inverse-mapped
through `CDrawBuf::ReshapePoint`, expanded by a border
(ceil(512/scale) + 4 pure-downscale / 6 with upscale), fetched via
`SetRectLocked` and resampled in float scratch buffers.
`IC_MaskReshapeTransform` is the orientation/dihedral group (identity
plus lane-swap transposes and the +-epsilon-exact 90-degree rotations;
ReshapePoint remaps 1->4 and 3->1 internally), with 0 = identity.
`IC_MaskReshapePt` pre-fills the out-point with its input - the
identity default - and takes the pure int path (bool 0); the raster
worker passes bool 1 with float corners for the center-relative
variant.

The LocalAdjustmentMask level (`maskByReshapingWithSize:transform:
UUID:error:`, 0x4ce4) then REBUILDS THE IDENTITY: the raw reshape ->
`getMaskType` -> a compound's `getSubmaskList` -> for each submask a
FRESH `[NSUUID UUID]` whose string is written as the type-0 data block
addressed by the OLD submask UUID (a UUID REROLL - the children were
rebuilt, so unlike the layer clone's options-1 remap they are
re-identified) -> `compileCompositeMask` -> finally the ROOT is
stamped with the CALLER's UUID as its type-0 block (the shared tail at
0x4f8c; a non-compound jumps straight there). The port's archive
already carries the type-0 UUID blocks and the compile - this chain
is their app-level writer.

The port position: no variant-geometry mask-copy flow exists in the
port yet (no VariantMaskCloner/MaskReshaper/reshapeMask). The laws to
carry when it is built: identity dims + no transform = a pure clone;
clone/heal layers REFUSE (error 1000); AI/Luma classes no-op and are
recalculated; gradients regenerate; a compound deep-reshapes its
children and recompiles, never its own raster; a uniform-constant
raster re-fills at the same value; the identity blocks are re-stamped
with fresh child UUIDs plus the caller's root UUID.

## Complete Regression Verification

Final committed implementation verified on 2026-10-23 with all eleven original
reference tools enabled, including `CAPTURE_NATIVE_COMPOSITE_REFERENCE` and
`CAPTURE_NATIVE_COMPOSITE_WRAPPER_REFERENCE`:

- Full Debug: **1,059 tests**, one explicitly external RAW sample skipped,
  zero failures; 396.918 seconds. Log:
  `/private/tmp/capture-native-composite-final-debug.log`.
- Optimized Release mask/gradient/guide/persistence/history suite: **445 tests**,
  same external RAW skip, zero failures; 176.121 seconds. Log:
  `/private/tmp/capture-native-composite-final-release.log`.

The genuine RAW opt-in variable `CAPTURE_FULL_RESOLUTION_RAW_TEST_IMAGE` is not
set; no private user photograph is substituted. Synthetic RAW tests do run.
The focused codec/compound/archive run passes 39 tests with no skips/failures;
the six wrapper tests also verify native readback of structural clones and
fresh graph copies, and replacement/removal of a root-shadow child. Independent
read-only reviews found the fixed block-storage/limit issues and then no further
actionable regressions in the reviewed projection/framing/identity scope.

## Remaining Original Parity

- [ImageProcessing wrapper policies](COMPOSITE_WRAPPER_NOTES.md) are now measured
  independently, including numeric selection, name fallback and root/child UUID
  aliases. Their application-level graph editor integration remains outstanding.
- Supported 255/257 model/history ownership, normal Gray8 render inputs and
  atomic file/SQL publication are [implemented and tested](NATIVE_ASSET_INTEGRATION_NOTES.md).
  The Luma graph editor and dialog preview/Apply/Cancel wiring remain incomplete.
- Native load-cache seed allocation: linear/radial compounds now match the
  original full rectangle using the effective post-load seeds saved by the
  oracle. The independent writer retains exact imported seeds; it does not
  invent the original transient cache-ID allocation lifecycle.
- GPU cover/layer-opacity evaluation, meaning of CompParam +12, partial-block
  allocation parity, sparse/vector performance and old-block garbage collection.
- Actual original type-23 developed guide and RAW/color equivalence, separate
  from raw compound and already-developed RGB16 Luma kernel verification.

## The retouch face tools (measured, first pass)

The Faces retouch surface, measured for the port's
CORetouchFaceDetectionManager TODO (the install flow):

- THREE inspector tools, registered after Brush/Eraser Settings in the
  shared tool-name registry (AppCoreShared ~0x6474..0x64e0):
  RETOUCH_FACE_SKIN_INSPECTOR_TOOL_NAME "Retouch Face Skin",
  RETOUCH_TEETH_INSPECTOR_TOOL_NAME "Retouch Teeth",
  RETOUCH_EYES_INSPECTOR_TOOL_NAME "Retouch Eyes". Their UI strings:
  RETOUCH_FACES_IMPACT_SLIDER_TITLE "Impact",
  RETOUCH_FACES_NO_FACE_DETECTED "No face detected",
  RETOUCH_FACES_WARNING_INDIVIDUAL_FACES_ADJUSTMENTS_NOT_SUPPORTED
  "Adjustments made to individual faces cannot be included in Styles."
- THE TEN AI-FEATURE MASK LAYER TEMPLATES (en.lproj, format marker {0},
  each with a _NO_INDEX bare form): FACE_MASK_LAYER_NAME "Face Skin Mask",
  BODY "Body Skin Mask", HAIR "Hair Mask", CLOTHES "Clothes Mask",
  EYES "Eyes Mask", EYEBROWS "Eyebrows Mask", LIPS "Lips Mask",
  SCLERA "Sclera Mask", PUPILANDIRIS "Pupil and Iris Mask",
  SKIN "Skin Mask" - all 22 templates plus the submask fallbacks are
  enumerated by allDefaultLayerNames (AppCoreShared 0x1b6068..0x1b65d8, the
  26-key set userRenamedLayer: tests; the port's
  SubmaskNaming.allDefaultLayerTemplates already carries them all).
- THE FEATURE SET MODEL (AppCoreShared 0x3c9bb8, a Swift function taking a
  64-bit mask in which each feature occupies ONE BYTE - the branch chain
  tests bits 0x0/0x8/0x10/0x18/0x20/0x28/0x30/0x38): byte0 BODY, byte1
  FACE, byte2 EYEBROWS, byte3 LIPS, byte4 HAIR, byte5 PUPILANDIRIS,
  byte6 SCLERA, byte7 CLOTHES - each byte maps to its *_MASK_LAYER_NAME_
  NO_INDEX bare name (via +[POLocalAdjLayer localAdjustmentLayers] +
  COLocalizedStrings), with PEOPLE as the no-bit default and a separate
  low flag selecting SKIN. Notably EYES is absent from this set: the
  "Retouch Eyes" tool's layers are the Pupil and Iris / Sclera masks, and
  there is NO teeth mask layer template at all (the Teeth tool creates no
  mask layer of its own).
- The feature-mask keys exist ONLY in AppCoreShared (the Main binary
  carries none of the *_MASK_LAYER_NAME strings) - the layer naming is the
  shared side's job; the tools pass descriptors. The container plumbing is
  VariantSettingsContainer containerByApplyingRetouchingLayersList:masks:
  (retouchingMasksForMaskUUID merge, 0x11227c) and the layer install is
  setMask:forLocalAdjustmentLayerAtIndex:persistChanges:newLayerName:
  oldLayerName:oldMask: (MOVariant(State) 0xea0a4 - the undo-carrying
  name/mask parameters).
- Still open (the next pass): the actual create chain - which function
  turns the segmentation engine's feature masks into layers with the
  templates above (the xref trace needs a full-binary adrp scan for the
  RETOUCH_FACE_SKIN_INSPECTOR_TOOL_NAME literal at Main vm 0x101659f60),
  the Impact slider's semantics, and the per-feature engine options.

## The RetouchFaceSkinInspectorTool and the retouch settings model (measured)

The second pass, via the adrp+add scan (the tool: /tmp/scan-adrp.py finds
code computing a cstring vm; /tmp/find-class-by-list.py maps a method
list to its owning class):

- THE TOOL CLASS: _TtC10CaptureOne28RetouchFaceSkinInspectorTool
  (class object 0x101c2ad10, method list 0x1014cba60) with the identity
  on its METACLASS (list 0x1014c59f8): +toolIdentifier "RetouchFaceSkin"
  (a Swift small-string), +displayName (the
  RETOUCH_FACE_SKIN_INSPECTOR_TOOL_NAME localization "Retouch Face
  Skin"), +helpId "retouch-face-skin", +styleSource "Retouch Face", and
  +affectedVariantKeys. Instance: -tourToolIdentifier
  "Tools_RetouchFaceSkin" (the xib identifier), -
  titleEnhancedTooltipId "tool_retouch_face_skin", -localSettingsKeys,
  -keysToResetForVariant:isTemporaryReset:, -initWithSettings:, -init,
  -initWithCoder:.
- THE TOOL'S KEY SETS: affectedVariantKeys (0x10018073c) =
  retouchingOpacity, blemishRemovalAmount, blemishRemovalIncludeNeck,
  darkCirclesReductionAmount, skinEveningAmount, skinEveningTexture,
  skinEveningIncludeNeck, faceSculptingContouring.
  localSettingsKeys (0x100180828) = retouchingOpacity,
  kRetouchingBlemishesGroup, darkCirclesReductionAmount,
  kRetouchingSkinEveningGroup, faceSculptingContouring. The keys are
  AppCoreShared Swift globals (e.g. _retouchingOpacityKey,
  _retouchingBlemishProtectionMaskUUIDKey) whose lowercase Z-string
  values live in AppCoreShared.
- THE ACTUAL DATA MODEL (AppCoreShared's Z-strings): each retouch
  feature is { maskUUID + maskCrop + amount(s) } stored on the VARIANT -
  NOT one layer per feature: blemishremoval {maskuuid, maskcrop, amount},
  darkcirclesreduction {maskuuid, maskcrop, amount}, skinevening
  {maskuuid, maskcrop, amount, texture, includeneck}, facesculpting
  {maskuuid, maskcrop, contouring, highlighting}, teethwhitening
  {maskuuid, maskcrop, brightness, desaturation}, eyebright
  left/right/both x iris/sclera {maskuuid, maskcrop, amount} - plus
  retouchingopacity, retouchinglayer, retouchingblemishprotectionmaskuuid,
  surfacesmoothnessamount, and the includeneck flags for blemish
  removal and skin evening. The masks the UUIDs reference are the
  segmentation feature masks; the Impact slider family and the
  face-sculpting highlight/contour pair live in the same settings.
- PORT RE-SCOPE: the port's installFeatureLayers (one local layer per
  feature role, float masks, a layer key) is a structural
  reconstruction - the native keeps per-feature mask UUIDs/crops and
  slider amounts in the variant settings and a single retouching layer
  link. Migrating to the measured Z-key model (with the segmentation
  feature masks referenced by UUID) is the port's next retouch arc;
  the current port's roles (darkCircles, teeth, leftEye/rightEye,
  neck) correspond to measured adjustments (darkcirclesreduction,
  teethwhitening, eyebright per-eye, the includeneck flags), and
  faceSkin corresponds to the blemish-removal/skin-evening pair.

### The settings-key migration (ported)

The port now writes the measured model: the key registry lives in
CORetouchFaceDetectionManager.SettingsKeys (AppCoreShared), whose
constants are the measured Z-string keys uppercased to the port's
column convention (the native values are lowercase, e.g.
zretouchingdarkcirclesreductionamount ->
ZRETOUCHINGDARKCIRCLESREDUCTIONAMOUNT; the neck has NO mask key). The
slider writers in AdjustmentToolController (retouchingValues) commit
the measured Z-forms; the refresh readers put the measured key first
with the legacy CamelCase/ZRETOUCH_* forms kept as fallbacks for
documents written by earlier builds. installFeatureLayers keeps the
structural per-role layers (their masks are runtime rasters, so the
port assigns each feature layer a maskUUID that persists as
ZVARIANTLAYER.ZMASKUUID) and additionally writes the measured
per-feature mask UUID references onto the variant settings: the
face-skin mask serves BOTH blemish removal (ZBLEMISHREMOVALMASKUUID)
and skin evening (ZSKINEVENINGMASKUUID), darkCircles ->
ZDARKCIRCLESREDUCTIONMASKUUID, teeth -> ZTEETHWHITENINGMASKUUID,
leftEye -> ZEYEBRIGHTLEFTSCLERAMASKUUID, rightEye ->
ZEYEBRIGHTRIGHTSCLERAMASKUUID, neck -> none (the include-neck flags
drive it). The maskCrop encoding is still unmeasured, so the crop
keys are registered but never written. Pinned by
RetouchFaceDetectionTests.testSettingsKeysMatchMeasuredNativeKeyList,
testInstallingFeatureLayersWritesPerFeatureMaskReferences and
RetouchInteractionTests.testRecoveredFaceControlsPersistWithOriginalModelKeys
plus ViewerProcessSettingsTests.testRetouchSlidersCommitMeasuredSettingsKeys.


### The retouch mask keys, the enum and the layer creator (measured, third pass)

The fat AppCoreShared embeds x86_64 AND arm64 slices (slice 2 at file
0x96c000; earlier scans read the x86_64 slice's offsets - the thin
arm64 slice is now extracted at /tmp/co-appcore-arm64, where vm==file
offset). What the arm64 slice measures:

- THE KEY SINGLETONS live in ModelCore: _MCRetouchingLayerKey{...
} for BlemishRemoval{Amount,MaskCrop,MaskUUID},
DarkCirclesReduction{...}, EyeBrightBoth{Iris,Sclera}Amount,
EyeBright{Left,Right}{Iris,Sclera}{Amount,MaskCrop,MaskUUID},
FaceSculpting{Contouring,Highlighting,MaskCrop,MaskUUID}, Face,
IncludeNeckIn{BlemishRemoval,SkinEvening}, Opacity,
SkinEvening{Amount,MaskCrop,MaskUUID,Texture},
TeethWhitening{Brightness,Desaturation,MaskCrop,MaskUUID}, plus the
_MCRetouchingLayerKeys collection. CORRECTION: iris MASK keys DO
EXIST - zeyebrightleftirismaskuuid, zeyebrightleftirismaskcrop,
zeyebrightrightirismaskuuid, zeyebrightrightirismaskcrop are in the
same AppCoreShared cstring block (0x4c79bf..0x4c7a9b in the arm64
slice); the earlier "no iris mask keys" was a scan miss, and the
port's SettingsKeys now carries all four.
- AppCoreShared.RetouchingMaskType is an 11-case Int-rawValue enum
  (rawValues 0..10) whose uuidKey/maskCropKey getters index two
  lazy-cached 11-entry tables (uuid at 0x5ccb08, crop at 0x5ccab0):
  cases 0,1 -> BlemishRemoval (the face/neck pair behind the
  include-neck flag), 2 -> DarkCirclesReduction, 3 -> FaceSculpting,
  4,5 -> SkinEvening (again a pair), 6 -> TeethWhitening,
  7 -> EyeBrightLeftIris, 8 -> EyeBrightRightIris,
  9 -> EyeBrightLeftSclera, 10 -> EyeBrightRightSclera. It also maps
  to ImageCore via imageCoreMaskType.getter: IC_RetouchingMaskType.
- MCRetouchingLayer (ModelCore) is a DICTIONARY wrapper
  (initWithDictionary:/objectForKey:/count/cloneWithDictionary:) - the
  retouching layer holds the per-key values; MCRetouchingLayerList
  wraps the list.
- AppCoreShared.RetouchingMasksCreator has:
  createRetouchingMasks(for: VariantSettingsContainer, requests:
  [RetouchingFaceMasksRequest]) throws -> [RetouchingFaceMasksResult]
  (0x3950b0) and createLayers(for:maskTypes:) -> (layers:
  [MCRetouchingLayer], masks: [LocalAdjustmentMask]) (0x395b50).
  RetouchingFaceMasksResult = { face: RetouchingFace, masks:
  [RetouchingMaskType: LocalAdjustmentMask], properties:
  [MCRetouchingLayerKey: Any] } - the detection-to-settings handoff
  carries per-type LocalAdjustmentMask objects AND the per-key
  properties (uuid + crop + amounts).
- STILL OPEN: the VALUE the MaskCrop keys store (the crop encoding).
  createRetouchingMasks builds the properties dict through outlined
  dictionary helpers; the uuid switch (0x37f1b0) is also called from
  ~0x3a545c (a redacted function building per-type key sets).


### The retouch mask creator core (measured, fourth pass)

The per-mask creation core is <redacted function 19703> at
0x3941ec..0x394c24 in AppCoreShared's arm64 slice, called from
createRetouchingLayers (0x396040) and createRetouchingMasks(for:
requests:) (0x395a68), with signature (x0, x1, x2, w3: Int32) and
d8-d11 used as a live CGRect channel:

- The prologue materializes ALL 18 per-feature key singletons into
  stack slots: the 9 MaskCrop keys (Blemish -0x1d8, DarkCircles
  -0x198, FaceSculpting -0x190, SkinEvening -0x1d0, Teeth -0x1c8,
  LeftIris -0x1f8, RightIris -0x188, LeftSclera -0x1c0, RightSclera
  -0x1f0) and the 9 MaskUUID keys - the GOT slots are
  0x5b5848..0x5b5960 in alphabetical key order.
- Per mask type it: resolves the IC mask type via the int table at
  0x4aff34 (rawValue -> IC mask type): 0->3, 1->10, 2->0, 3->2,
  4->1, 5->9, 6->8, 7->4, 8->6, 9->5, 10->7. The doubled cases map
  to DISTINCT IC types ({3,10} for the blemish pair, {1,9} for the
  skin-evening pair): the pairs are the FACE and NECK segmentation
  masks - confirming the include-neck flag model. It then makes a
  virtual call (vtable slot
  0x88) on the request's image argument; calls
  [image fullResolutionBitmap]; then
  [maskHelper createMaskWithBitmap:bitmap error:] (ImageCoreHelper,
  ImageProcessing 0x9ea4); then [image bounds] whose FOUR DOUBLES
  (CGRect x/y/w/h) are kept live in d8-d11 across the rest of the
  loop; sets the mask's user data to a NAME STRING via
  -[ImageCoreHelper setUserData:type:handle:error:] (the masks are
  NAMED); and loads/round-trips the mask through
  -[ImageCoreHelper loadMaskWithHandle:error:]. Its error literals:
  "Error creating retouching mask: " and "Error setting UUID to
  mask: " (0x4f1f70/0x4f1fa0).
- The per-request RESULT elements are stride-32 array slots:
  +0x20 stores (mask, faceIndex?), +0x30 stores the per-mask
  function's (x0, x1) return pair; the bounds (d8-d11) flow on to
  the CALLER's properties-dict construction - the exact VALUE
  encoding under the MaskCrop keys is STILL OPEN (next probes: the
  19703 epilogue, the caller's post-loop at 0x395a98+, and
  -[ImageCoreHelper setCropRect:toProcessSettings:error:] at
  ImageProcessing 0x8564).

### The MaskCrop VALUE (measured) and the port

ANSWERED (the 19703 epilogue, 0x394aec..0x394b40): after the
per-type switch loads the MaskCrop singleton (retain -> x19), the
function calls swift_allocObject with an unnamed 48-byte Swift
class's static metadata (0x5cd598; instance layout = 16-byte header
+ 4 Doubles), stores [image bounds] into the instance at +0x10
(stp d8,d9 / stp d10,d11 - the x/y/width/height kept live from the
[maskImage bounds] call), boxes it into the existential, and inserts
it into the [MCRetouchingLayerKey: Any] properties dictionary under
the per-type MaskCrop key (the dictionary assign helper at 0x2a5bd4;
the analogous UUID insert runs first with a boxed UUID via
swift_allocate_boxed_opaque_existential_1). So the crop VALUE is the
SEGMENTATION MASK BITMAP'S BOUNDS RECT - four Doubles - not a string
or a data block. The boxed-rect dictionary insert and the per-type
key select are the two switches at 0x39493c..0x3949e8 (UUID keys) and
0x394a5c..0x394ae0 (crop keys).

PORT: installFeatureLayers now writes the measured MaskCrop keys
alongside the MaskUUID keys with the mask bitmap's bounds rect. The
native's per-type masks are cropped segmentations of [image bounds];
the port's feature masks are full-frame rasters, so the port writes
the full rect (CGRect(0, 0, width, height)) for each feature - the
neck still gets NO key. The Swift class name wrapping the native rect
is redacted in the symbol table; the VALUE SEMANTICS (a 4-Double
bounds rect per feature) are what the port pins.
- ImageCoreHelper (ImageProcessing) exposes the whole C-handle mask
  API the creator rides on: readUUID:error:,
  getMaskCoverType:handle:error:, getMaskType:handle:error:,
  repairArrows:repairArrowCount:error:, setDataBlock:size:type:
  handle:error:, setCropRect:toProcessSettings:error:,
  createMaskWithSize:UUID:bitmap:error:,
  createLocalAdjustmentsMaskFromBitmapMask:UUID:error:. The retouch
  masks therefore live in the SAME native mask archive system as
  the repair/clone masks (the port's NativeMaskArchive assets), with
  LocalAdjustmentMask(MaskIO) doing the on-disk save/load
  (saveMasks:toPath:recompress:, loadMasksFromPath:...).
- SkinMaskingSettings (AppCoreShared 0x3a5c7c) =
  init(includeBodySkin:includeFaceSkin:includeEyebrows:includeLips:
  includeHair:includeIrisAndPupil:includeSclera:includeClothes:) with
  options.getter: MCSkinOptions - the measured AI skin segmentation
  options shape (backlog item: SkinOptions metadata).
- A real session database lives at the repo root ("Sarah - Outdoor
  field studio.cosessiondb", 92 variants): ZVARIANTLAYER carries
  ZSURFACESMOOTHNESSAMOUNT and ZMASKUUID but has no per-feature
  retouch columns, and its ZCOMBINEDSETTINGS blobs are plain short
  numeric strings - no retouched variants to read a stored crop
  from.


### The retouching engine contract (measured, rendering arc pass 1)

The settings-to-engine chain for the retouch effects:

- +[MC2ICSettingsFiller fillRetouchingSettings:retouchingLayers:
  adjLayer:styleLayers:maskProvider:rawSize:] (AppCoreShared
  0x3fa090) unwraps the C++ objects (cxxObject) and calls
  P1::MC2ICTranslation::ICSettingsFiller::
  TranslateToICRetouchingSettings (0x41d778) with
  (IC_RetouchingSettings&, ModelCore::List<Dictionary<Schema<
  RetouchingLayerKey, RetouchingLayerTypes>>>, Dictionary<Schema<
  AdjLayerKey, AdjLayerTypes>>, List<...AdjLayer...>,
  block_pointer (ModelCore::UUID) -> uint32_t, IC_Size,
  vector<size_t>*). The BLOCK resolves a mask UUID to an IC mask
  HANDLE (uint32) - the masks the engine blends with are referenced
  by handle, through the same archive system as repair masks.
- IC_RetouchingSettings IS AN ARRAY: the translation iterates the
  retouching-layer list (stride 0x20, max 32 layers) and fills ONE
  248-BYTE STRUCT PER LAYER (base + layerIndex * 0xF8). Measured
  layout: +0x0 int32 crop.x/y/width/height - the layer dictionary's
  crop rect (GetValue<0>; a complex value {x,y,w,h floats, and a
  fifth float at +0x48}) scaled by the rawSize-to-IC-size ratio and
  rounded (fcvtas); +0x10 float (the crop value's +0x48 field);
  +0x14 uint32 THE MASK HANDLE (GetValue<1> = the layer's mask UUID,
  passed through the provider block); +0x30 int32 x/y/w/h - a second
  rect (GetValue<2>, four floats, converted unscaled);
  +0x40.. per-feature effect amounts.
- AMOUNTS ARE NORMALIZED: the layer's opacity key
  (GetRetouchingLayerValue<RetouchingLayerKey 35, AdjLayerKey 200>,
  DEFAULT 100.0f) is divided by 100 -> s14, and each per-feature
  amount is read via GetRetouchingLayerValue<key, adjKey> then
  MULTIPLIED by s14 before storage (fmul s0, s14, s0). The 13
  per-feature amount keys: RetouchingLayerKey {3, 6, 9, 12, 15, 18,
  20, 23, 29, 30, 33, 34} with AdjLayerKey aliases 185..199 (the
  adj-layer's retouching mirror keys); the opacity is key 35.
- The ModelCore C++ side: RetouchingLayerKey/RetouchingLayerTypes is
  the MCRetouchingLayer dictionary's schema (the 36-key singleton
  set measured earlier); the filler's per-layer reads are
  Dictionary<Schema<...>>::GetValue<N> template instantiations
  (0x41e6a0 GetValue<0> = the crop value, 0x41e9ac GetValue<1> = the
  mask UUID, 0x41eb28 GetValue<2> = the second rect) plus the 14
  GetRetouchingLayerValue instantiations (0x41eca4..0x421568).

PORT CONSEQUENCES (not yet ported): the port's IC_RetouchingSettings
is a single flat struct consumed by a whole-image CI approximation
(RawImageEngine.applyRetouching) with an explicit TODO; the native
contract is per-retouching-layer {crop rect(s), mask handle,
opacity-normalized per-feature amounts}. The port's per-role layer
routing (the builder already routes per-feature amounts to the
generated feature-mask layers) is the closest existing analogue.


### The RetouchingLayerKey enum and the per-layer handle map (measured, pass 2)

THE ENUM ORDER (pinned by the ModelCore key-singleton link order -
one pointer per key at 0x1bbb18..0x1bbc30 - cross-checked against
every template argument in the translation):

  0 Face | 1 BlemishRemovalMaskUUID | 2 BlemishRemovalMaskCrop |
  3 BlemishRemovalAmount | 4 DarkCirclesReductionMaskUUID |
  5 DarkCirclesReductionMaskCrop | 6 DarkCirclesReductionAmount |
  7 EyeBrightLeftIrisMaskUUID | 8 EyeBrightLeftIrisMaskCrop |
  9 EyeBrightLeftIrisAmount | 10 EyeBrightLeftScleraMaskUUID |
  11 EyeBrightLeftScleraMaskCrop | 12 EyeBrightLeftScleraAmount |
  13 EyeBrightRightIrisMaskUUID | 14 EyeBrightRightIrisMaskCrop |
  15 EyeBrightRightIrisAmount | 16 EyeBrightRightScleraMaskUUID |
  17 EyeBrightRightScleraMaskCrop | 18 EyeBrightRightScleraAmount |
  19 EyeBrightBothIrisAmount | 20 EyeBrightBothScleraAmount |
  21 FaceSculptingMaskUUID | 22 FaceSculptingMaskCrop |
  23 FaceSculptingContouring | 24 FaceSculptingHighlighting |
  25 IncludeNeckInBlemishRemoval | 26 IncludeNeckInSkinEvening |
  27 SkinEveningMaskUUID | 28 SkinEveningMaskCrop |
  29 SkinEveningAmount | 30 SkinEveningTexture |
  31 TeethWhiteningMaskUUID | 32 TeethWhiteningMaskCrop |
  33 TeethWhiteningBrightness | 34 TeethWhiteningDesaturation |
  35 Opacity

Cross-checks that pin it: Opacity = key 35 (the <35,200> template
read with default 100); GetValue<0> = Face (the face RECT complex
value, {x,y,w,h + a fifth float at +0x48}); GetValue<1> =
BlemishRemovalMaskUUID (the mask handle); GetValue<2> =
BlemishRemovalMaskCrop. The amount pairings (corrected via llvm's
own demangling of the call sites; the earlier nm|sed extraction was
lossy): 3->185, 6->186, 9->187, 12->188, 15->189, 18->190,
19->191, 20->192, 23->193, 29->196, 30->197, 33->198, 34->199,
35->200 (AdjLayerKeys 194/195 are the include-neck mirrors).

THE BOTH-EYES COMBINE (measured at 0x41dc3c..0x41dc94): the left
iris amount = GetRetouchingLayerValue<9,187>, then
GetRetouchingLayerValue<19,191> (BothIris), then
fadd s0, s12, s0  ->  clamped: if sum > 100 -> 100; if sum < 0 -> 0
(fcsel pair against 100.0f and 0). So the per-eye amount fed to the
engine = min(100, max(0, perEyeAmount + bothAmount)) - ADDITION
with clamping, not max() as the port currently invents. The same
fold runs for the sclerae and both eyes on the right.

THE PER-LAYER MASK HANDLES (measured stores in
TranslateToICRetouchingSettings; each handle = the provider block's
uint32 for that feature's mask UUID read via GetValue<key>):
Blemish +0x14, DarkCircles +0x2c, FaceSculpting +0x44,
SkinEvening +0x60, Teeth +0x7c, LeftIris +0x98, LeftSclera +0xb0,
RightIris +0xc8, RightSclera +0xe0. The per-feature crops and the
opacity-normalized amounts interleave around them (the rect at
+0x30 with the +0x40 amount belongs to the block following the
DarkCircles handle; the exact per-block byte layout still needs a
linear read). The trailing bytes of the 248-byte struct (after
+0xe0+0x1c) hold the remaining fields, likely the two include-neck
flags.

THE MODEL: MCRetouchingLayerList carries ONE dictionary PER FACE,
each holding the face rect (key 0) and ALL features' {MaskUUID,
MaskCrop, Amount} - so IC_RetouchingSettings is a PER-FACE array;
the engine re-derives the per-feature segmentation masks per face
(ICRetouchingMaskCreator.createSegmentationMask(faceIndex:
maskType:processor:)) and the stored per-feature UUID/crop records
are the persisted copies of those masks, not engine inputs.


### The complete 248-byte per-face IC struct (measured, pass 3)

The store map of TranslateToICRetouchingSettings closes EXACTLY at
0xF8 = 248 bytes. Layout (all stores measured; each block =
{uint32 maskHandle, int32[4] cropRect, float amount [, float extra]}):

  +0x00 int32[4]  the FACE rect (scaled, fcvtas)
  +0x10 float     the face value's fifth field (its +0x48)
  +0x14 BlemishRemoval   {handle +0x14, crop +0x18, amount +0x28}
  +0x2c DarkCircles      {handle +0x2c, crop +0x30, amount +0x40}
  +0x44 FaceSculpting    {handle +0x44, crop +0x48, contouring
                          +0x58, highlighting +0x5c}   (0x1c block)
  +0x60 SkinEvening      {handle +0x60, crop +0x64, amount +0x74,
                          texture +0x78}               (0x1c block)
  +0x7c TeethWhitening   {handle +0x7c, crop +0x80, brightness +0x90,
                          desaturation +0x94 (one stp s pair)}
                                                        (0x1c block)
  +0x98 LeftIris         {handle +0x98, crop +0x9c, amount +0xac}
  +0xb0 LeftSclera       {handle +0xb0, crop +0xb4, amount +0xc4}
  +0xc8 RightIris        {handle +0xc8, crop +0xcc, amount +0xdc}
  +0xe0 RightSclera      {handle +0xe0, crop +0xe4, amount +0xf4}
  = 0xF8

The BothIris (key 19) and BothSclera (key 20) amounts are read TWICE
each - once beside each eye's flow - and fold into the per-eye
amounts (the combining code sits between the reads and the +0xac/
+0xc4/+0xdc/+0xf4 stores). The features with a second amount
(sculpt highlighting, skin-evening texture, teeth desaturation) take
0x1c-byte blocks; the rest 0x18. No include-neck fields appear in
the struct - the include-neck flags (enum 25/26) act upstream (they
select the face/neck segmentation pair of the stored masks).

THE ENGINE CONTRACT IS NOW FULLY MAPPED: IC_RetouchingSettings =
an array of these per-face structs (max 32), filled from one
MCRetouchingLayer dictionary per face, with every mask handle
resolved through the (UUID)->uint32 provider block and every amount
multiplied by the layer opacity (default 100)/100.


### The per-feature opacity semantics (measured, pass 5)

Which amounts carry the layer opacity (s14 = opacity/100, the
<35,200> read with default 100): exactly FIVE `fmul s14` sites exist
in TranslateToICRetouchingSettings - Blemish (+0x28 store),
DarkCircles (+0x40), FaceSculptingContouring (+0x58), SkinEvening
Amount (+0x74) and SkinEveningTexture (+0x78). The OTHERS go RAW
into the struct with no opacity multiply:

- TeethWhitening: <33,198> -> s12 and <34,199> -> s0 stored directly
  as ONE `stp s12, s0` pair at +0x90/+0x94 - no opacity, no clamp.
- The four eyes: per-eye + both folded by ADDITION then clamped to
  [0, 100] (fcsel against 100.0 and 0) - but NO opacity multiply.

So the layer opacity scales only the face-skin features (blemish,
dark circles, sculpting, skin evening); the teeth and eye amounts
are absolute. The eye folds DO clamp to [0,100]; the teeth pair does
not clamp at the translation level. (The port's applyLayer blends
the whole layer through its mask by opacity - a different
composition; porting this split faithfully belongs to the per-face
re-scope.)

PORTED (settings-level): IC_RetouchingSettings gained layerOpacity
(default 100); the builder reads ZRETOUCHINGOPACITY (with the
RetouchingOpacity/ZRETOUCHING_OPACITY aliases) on the flat path and
carries the global value into every generated feature-mask role;
AdjustmentToolController exposes retouchingOpacity (default 100)
which commits/reads keys.opacity, and RawImageEngine.applyRetouching
multiplies exactly the five skin amounts by layerOpacity/100
(unclamped, mirroring the single fmul) while teeth and the eye folds
stay absolute. Pinned by
RetouchRenderingTests.testLayerOpacityScalesSkinFieldsButLeavesTeethAndEyesAbsolute
and the ViewerProcessSettingsTests opacity assertions.


### The per-face data model, the render gate and the value precedence (measured, pass 6)

The per-face re-scope's missing contracts, all closed this pass:

- THE VARIANT HOLDS THE PER-FACE LIST as a complex value:
  ModelCore's converter table (DictionaryPropertyConverter<
  Dictionary<Schema<VariantKey, VariantTypes>>>::getConverter<N, T>)
  pins VariantKey 0 AND 1 = the adj-layer dictionaries
  (Dictionary<Schema<AdjLayerKey...>>), 2 = List<ADJ-LAYER
  dictionaries>, 3 = List<LOCAL-ADJ dictionaries>, 4 =
  List<Dictionary<Schema<RetouchingLayerKey, RetouchingLayerTypes>>>
  - the per-face list. POVariantSettingsFiller
  fillRetouchingLayerProcessSettings: (AppCoreShared 0x119b4) reads
  variant[MCMVariantKeys[4]] as the retouching layers.
- THE PER-FACE DICTIONARY SCHEMA (36 keys, triple-verified: enum,
  key-array, converter types): 0 Face = FaceInfo (complex {x,y,w,h
  floats + a 5th float}); {MaskUUID: UUID, MaskCrop: Crop, Amount:
  float} triplets for Blemish 1-3, DarkCircles 4-6, LeftIris 7-9,
  LeftSclera 10-12, RightIris 13-15, RightSclera 16-18; 19/20
  BothIris/BothSclera floats (NO mask); 21-24 FaceSculpting {UUID,
  Crop, Contouring, Highlighting}; 25/26 IncludeNeck bools; 27-30
  SkinEvening {UUID, Crop, Amount, Texture}; 31-34 TeethWhitening
  {UUID, Crop, Brightness, Desaturation}; 35 Opacity float.
- THE ADJ-LAYER MIRRORS (AdjLayerKey, from the GetRetouchingLayerValue
  template pairings + the key array): 185 blemish, 186 darkCircles,
  187 leftIris, 188 leftSclera, 189 rightIris, 190 rightSclera,
  191 bothIris, 192 bothSclera, 193 sculptContouring, 196
  skinEveningAmount, 197 skinEveningTexture, 198 teethBrightness,
  199 teethDesaturation, 200 opacity; 201 =
  RetouchingBlemishProtectionMaskUUID (UUID); 202/203 the include-neck
  bools.
- THE RENDER GATE (0x119b0c..0x11bc4): if variant[VariantKey 4] is
  non-nil AND non-empty -> translate it. Otherwise look up
  adjLayer[RetouchingBlemishProtectionMaskUUID] (the key object at
  MCAdjLayerKeys[240]; ZRETOUCHINGBLEMISHPROTECTIONMASKUUID): if
  nil -> SKIP the retouching fill entirely (no IC retouching fields
  written); if non-nil -> substitute an EMPTY MCRetouchingLayerList,
  so the translation fills faceCount 0 (and only the protection-mask
  handle). LAW: variant-level amounts alone NEVER render retouch
  effects - a face record is required for any effect.
- THE TRANSLATION TAIL (0x41e5c4..0x41e648): IC+0x1f00 = the face
  count actually filled (min 32); IC+0x1f04 = adjLayer[201]'s UUID
  (the blemish protection mask) resolved through the SAME
  (UUID)->handle provider block.
- THE VALUE PRECEDENCE (GetRetouchingLayerValue<K,M>, 14
  instantiations 0x41e820..0x421680): (1) the per-face dictionary
  (RB-tree, key K); (2) the adj-layer dictionary (key M); (3) a scan
  of the ADJ-LAYER LIST - each dictionary checked for key M; (4) the
  default. Per-face amounts override the variant-level mirrors.
- THE OBJC WRAPPERS (ModelCore 0x51618): MCRetouchingLayer
  initWithDictionary: converts one NSDictionary (NSString keys via
  converterForKey, the 36-key map) into the typed C++ dictionary -
  the bridge a ZRETOUCHINGLAYER row (one per face: ZVARIANT, ZFACE,
  the per-feature columns) crosses to reach the engine;
  cloneWithDictionary:/count/objectForKey:/subscript expose it;
  MCRetouchingLayerList wraps the array (initWithArray:/count/
  objectAtIndex:/allObjects). The ZRETOUCHINGLAYER table is the
  on-disk form of the per-face list.
- NEW REUSABLE TECHNIQUE (no runtime probe needed): ModelCore's
  key-object C arrays (MCMVariantKeys 0x1bf5b8, MCAdjLayerKeys
  0x1c8bc8, MCRetouchingLayerKeys 0x1bbc38; __DATA_CONST) are fully
  readable STATICALLY: xcrun dyld_info -fixups gives every element's
  rebase target (the key object address) and nm's _MC*Key<Name>
  symbols map object addresses to names. The retouching array index
  == the enum; the adj array carries non-enum-indexed entries (240 =
  enum 201's object), so trust the template args for enum values.

PORTED (this pass): the re-scope's first half landed in the port.
- CORetouchFaceDetectionManager.installFeatureLayers now writes ONE
  PER-FACE RECORD PER DETECTED FACE under ZRETOUCHINGLAYERS (the
  "RetouchingLayers" complex value's name; ZFACE = the face rect +
  the per-feature {maskUUID, maskCrop} records) instead of the
  invented GLOBAL pairs; the per-face records ARE the render gate's
  input.
- VariantProcessSettingsBuilder: the measured GATE is enforced - the
  invented global fallback (variant amounts promoted onto the first
  local layer) is REMOVED; only the generated feature-mask layers
  (the per-face record carriers) and a layer's own explicit retouch
  keys contribute. The builder reads ZRETOUCHINGLAYERS into
  IC_RetouchingSettings.faces (IC_RetouchFace.rect, max 32) and the
  role routing carries the faces with every feature-mask layer.
- RawImageEngine.applyRetouching bounds the retouched result by the
  UNION OF THE FACE RECTS (the per-face crop; CIBlendWithMask against
  a rect-union mask) - the rects live in the mask space (normalized
  top-left, the imagePoint flip convention).
- Pinned by testRetouchAmountsNeverRenderWithoutPerFaceRecords (the
  gate, incl. the protection-UUID-only case),
  testInstallingFeatureLayersWritesPerFaceRetouchingRecords + the
  rewritten per-feature-reference test (the records),
  the routing test's faces assertions, and
  testFaceRecordsBoundTheRetouchEffectsToTheirRects (the crop).
  REMAINING for the full per-face contract: per-face AMOUNTS
  (the precedence level 1 - per-face dictionary values overriding the
  variant mirrors) once the port's UI can write them, and the true
  per-effect algorithms (ImageCore C++ engine, likely BLOCKED).


### The IC retouching struct's field names + the Swift record model (measured, pass 7)

Two independent confirmations of the per-face contract, plus the
record write/transport paths:

- THE IC STRUCT'S OWN FIELD NAMES: AppCoreShared embeds the complete
  @encode-style layout string of IC_ProcessSettings, and its
  retouchingSettings member names every offset measured in the
  rendering arc: layers[32] of {person {faceRect {left, top, width,
  height} int, faceScale float}, blemishRemoval {maskHdl uint, maskRoI
  rect, amount float}, darkCirclesReduction {maskHdl, maskRoI,
  amount}, faceSculpting {maskHdl, maskRoI, contouring,
  highlighting}, skinEvening {maskHdl, maskRoI, amount, texture},
  teethWhitening {maskHdl, maskRoI, brightness, desaturation},
  eyeBrightLeft {iris {maskHdl, maskRoI, amount}, sclera {maskHdl,
  maskRoI, amount}}, eyeBrightRight {iris {...}, sclera {...}}},
  layersCount int, blemishProtectionMask uint. So the face header's
  mystery float at +0x10 IS faceScale (FaceInfo's fifth float), the
  +0x30 rect is maskRoI (the per-feature crop), the tail is
  layersCount (+0x1f00) and blemishProtectionMask (+0x1f04) - and
  the per-face entries are named "layers" (the MCRetouchingLayer
  list, one per face/person).
- THE SWIFT RECORD MODEL: AppCoreShared's Swift layer has
  RetouchingFace (field list: blemishRemovalAmount,
  darkCirclesReductionAmount, faceSculptingContouring,
  includeNeckInBlemishRemoval, includeNeckInSkinEvening,
  irisLeftAmount, irisRightAmount, irisBothAmount, opacity,
  skinEveningAmount, skinEveningTexture, scleraLeftAmount,
  scleraRightAmount, scleraBothAmount, teethWhiteningBrightness,
  teethWhiteningDesaturation - EXACTLY the per-face dictionary's
  non-mask keys: 16 amounts + the two neck bools) plus
  RetouchingFaceMasksRequest / RetouchingFaceMasksResult and a
  Combine CurrentValueSubject<(variant: MOVariant, faces:
  [RetouchingFace]?), Never>. The per-face records DO carry the
  amounts.
- THE RECORD WRITE/TRANSPORT PATHS:
  -[VariantSettingsContainer containerByApplyingRetouchingLayersList:
  masks:/masksProvider:] (0x112250) is the variant-side write: it
  builds @{[variant[MCMVariantKeys[4]]: list} and applies it via
  variant cloneWithDictionary: (the copy-on-write update under
  VariantKey 4), then rebuilds retouchingMasksForMaskUUID from the
  masks and setRetouchingMasksForMaskUUID:.
  -[VariantAdjustmentsClipboard settingsContainerFromSettingsContainer:]
  (0x266654) carries the SOURCE's retouching layers + masks to the
  clipboard's container (adjustments copy/paste transports the
  per-face records as a unit).
  A Swift flow (0x2b1678..0x2b1d88) iterates the existing list
  (allObjects), CLONES each record's dictionary (cloneWithDictionary:
  + replaceObjectAtIndex:withObject:), wraps a new
  MCRetouchingLayerList (initWithArray:) and applies it with a
  masksProvider block - the RECORDS-REFRESH flow (derived state).
  The 16-arm dictionary conversion with the full amount+neck key set
  sits at 0x30b7e8..0x30c010.
- OPEN (next pass): the refresh TRIGGER - when the Swift flow
  re-applies the records (detection snapshot, slider-commit
  reaction, or both). The CurrentValueSubject<(variant, faces)>
  pipeline suggests the records are DERIVED state rebuilt on
  variant changes; the ZRETOUCHINGLAYER amount columns persist the
  last-applied values. [CLOSED in pass 8 below.]

PORTED (this pass, the records-with-amounts + the per-face render):
- IC_RetouchFace now carries the fourteen amounts, the opacity and
  the two neck flags as optionals (nil = the record does not hold
  the value; the variant mirror then applies - the measured
  GetRetouchingLayerValue precedence).
- CORetouchFaceDetectionManager.SettingsKeys.FaceRecord holds the
  ZRETOUCHINGLAYER row's amount columns; installFeatureLayers
  SNAPSHOTS the variant's current amounts + flags into every record
  (the derived-state write at detection), and
  refreshRetouchingLayerRecords(on:values:) rewrites the record
  columns after every retouch commit (the derived-state refresh -
  called from AdjustmentToolController.commitChanges right after
  applyRetouchingValues, porting the retouchingValueObserver + the
  re-apply flow).
- The builder reads the record columns into IC_RetouchFace's fields
  (per-face dictionary first; the mirrors fill the flat settings).
- RawImageEngine.applyRetouching renders PER FACE: each face's
  effective amounts (record overrides over the flat mirrors),
  applied within the face's rect and composited over the
  accumulated result (the per-face crop + the per-face amounts in
  one pass; the old union-of-rects mask is subsumed).
- Pinned by testInstallingFeatureLayersSnapshotsTheVariantAmounts
  IntoTheRecords, testRetouchCommitRefreshesThePerFaceRecords, the
  routing test's per-face precedence assertions, and
  testPerFaceAmountsOverrideTheMirrorsWithinTheirRects (a disabled
  face record leaves its spike untouched while a strong face
  record smooths its own).
- REMAINING in the arc: per-face MASKS (the native generates
  per-face per-feature segmentations via the mask handles; the
  port's role masks remain shared across faces - documented
  approximation), and the true per-effect algorithms inside the
  ImageCore C++ engine (likely BLOCKED like IC_MaskRefine).


### The records-refresh trigger: derived state under KVO (measured, pass 8)

The open question from pass 7 - WHEN the per-face records refresh -
is closed:

- THE RETOUCHING SETTINGS CLASS (_TtC13AppCoreShared18RetouchingSettings,
  conforming to RetouchingSettingsProtocol) exposes, via its ObjC
  property list: numberOfActiveRetouchInspectorTools, delegate, event
  (the PassthroughSubject<RetouchingSettingsEventType>), facesDetected
  (the CurrentValueSubject<(variant, faces)?>), canShowSelectedFacesIn
  Viewer, selectedFaceIndex, numberOfFacesDetected, isFaceSelector
  Expanded, isAdjustingRetouchingValue, savedValueWhileDraggingOnLabel,
  selectedFaceForVariant, facesRequest, retouchingManager,
  cursorManager, retouchingValueObserver, retouchingLayersObserver,
  notificationCenterObservation. The document-controller side holds
  two Combine subscriptions: cancellableRetouchSettingsEvent and
  cancellableRetouchSettingsFacesDetected.
- THE KVO KEYPATHS exist as strings: retouchingBlemishRemovalAmount,
  retouchingDarkCirclesReductionAmount, retouchingFaceSculpting
  Contouring, retouchingOpacity, retouchingSkinEveningAmount,
  retouchingSkinEveningTexture, retouchingTeethWhiteningBrightness,
  retouchingTeethWhiteningDesaturation, the eight per-eye amounts
  (left/right/both, iris/sclera), the two neck flags - AND
  retouchingLayers (the VariantKey-4 per-face list's own keyPath).
- SO THE LAW: retouchingValueObserver watches the sixteen variant
  retouch keyPaths; retouchingLayersObserver watches the per-face
  list. The refresh flow (0x3b2164..0x3b2608: guard on the EXISTING
  list count > 0, project the Swift faces, rebuild the
  MCRetouchingLayerList + the LocalAdjustmentMask array, apply via
  containerByApplyingRetouchingLayersList:masks:) re-applies the
  records when the values change. THE PER-FACE RECORDS ARE DERIVED
  STATE kept fresh with the variant mirrors - the per-face amounts
  can never go stale against the sliders, which is why the render
  precedence (per-face dictionary first) is safe.
- The detection flow (0x38d300..0x38d430: checkOrCreateProxyFor
  Image: -> build the MCRetouchingLayerList + LocalAdjustmentMask
  arrays from the Swift state -> apply) CREATES the records.
- THE COMPLETE PORT SPEC for the records-with-amounts: the records
  carry the sixteen amounts + the two neck flags (the per-face
  schema); installFeatureLayers snapshots them at detection; the
  slider commits REFRESH them (the derived-state law); the builder
  reads the per-face amounts with the measured precedence (record ->
  mirror -> default); applyRetouching applies each face's amounts
  within the face's rect (the per-face rendering milestone).

### The per-face segmentation masks: the creator cache + the faceScale port (measured + ported, pass 9)

- ICRetouchingMaskCreator (ImageProcessing, Swift) wraps ImageCore's
  _IC_RetouchingNewMaskCreator(processor, IC_ProcessSettings*) /
  _IC_RetouchingNewMaskCreatorWithFaces(settings, [AIFace]) /
  _IC_RetouchingCreateMask(faceIndex, maskType, processor) /
  _IC_RetouchingGetDetectedFace / _IC_RetouchingGetFaceCount. Its
  surface: static create(processor:settings:), static
  create(settings:retouchingFaces:), faceCount(),
  getDetectedFace(faceIndex:) -> AIFace, createSegmentationMask
  (faceIndex:maskType:processor:) -> ICSegmentationMask.
- RetouchingMasksCreator (AppCoreShared, .shared) holds an NSCache
  keyed by an ObjC key wrapping THE IMAGE (the variant settings'
  image), the value a box holding the per-image ICRetouchingMask
  Creator. The cache-miss closure (AppCoreShared 0x39695c):
  POVariantSettingsFiller(initWithSettingsContainer:) ->
  +[ImageCoreHelper imageCoreHelper:fillProcessSettings:
  settingsFiller:result:error:] (the FULL IC settings from the
  variant; error "Failed to fill process settings") ->
  setSource:imageFileRef:proxyFileName:proxySize:error: on the
  processor (the image plus its proxy) -> the creator (the witness
  chain 0x394038/0x393e84/0x396d84). detectFaces (0x394c24) reads
  the image UUID (MCImageKeyImageUUID), resolves the cache
  (0x377624), then walks the creator through Swift-vtable dispatch
  (metadata slots 0x78/0x80 = faceCount/getDetectedFace) building
  the [AIFace] array. So THE FACE DETECTION AND THE PER-FACE
  SEGMENTATIONS BOTH LIVE BEHIND THE PER-IMAGE CREATOR (the
  compiled engine on the proxy).
- THE PER-FACE MASKS ARE ENGINE SEGMENTATIONS: each record's
  LocalAdjustmentMask is built per request entry (RetouchingFace
  MasksRequest = a count at +0x10 plus 24-byte entries {flags, an
  ICSegmentationMask, the mask type} from +0x20) via
  -[ICSegmentationMask fullResolutionBitmap] ->
  [maskHelper createMaskWithBitmap:bitmap error:] -> setUserData:
  name:type:handle: -> loadMaskWithHandle (the per-mask core,
  AppCoreShared 0x3941ec). -[ICSegmentationMask
  fullResolutionBitmap] is the ONLY implementor of that selector;
  ICSegmentationMask objects wrap the engine's C++ segmentation
  output. The masks ride the same native archive system as repair
  and clone masks; the record's per-feature crop = the segmentation
  bitmap's bounds (face-local), the UUID the created mask's.
- THE RECORD'S FACE VALUE IS AN MCFaceInfo (ModelCore):
  initWithBoundingBox:eye1:eye2:nose:mouthLeft:mouthRight:head:
  confidence:importance:faceSizeRatio: - built per detected face in
  the retouch flow (AppCoreShared 0x30cf64), the mirror of AIFace
  (rect, eye1, eye2, nose, mouthLeft, mouthRight, head, confidence,
  importance, faceSizeRatio). The translation reads ONLY the
  boundingBox (the per-face struct's int32 rect) and the
  faceSizeRatio (the +0x10 faceScale float - the FaceInfo complex
  value's fifth field); the landmark set has no render-side
  consumer in the IC struct.
- PORTED (the faceScale chain): IC_RetouchFace.faceScale (Float,
  default 1); the record's flat expansion ZFACESIZERATIO (the
  Face complex value's fifth field; the port writes the face
  rect's normalized height as the approximation of the engine's
  own face-size measure) written by installFeatureLayers and read
  by the builder into every role's faces; the records test and the
  routing test pin the write, the carry and the default. The
  per-face SEGMENTATION masks stay BLOCKED (the compiled C++
  engine, the same class as IC_MaskRefine): the per-face rect crop
  plus the shared generated role masks remain the documented
  approximation (the RawImageEngine TODO).
