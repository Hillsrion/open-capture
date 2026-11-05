# Implementation Plan: Heal & Clone Tools Restoration

## Original-Fidelity Audit (2026-11-05)

The checked items below record the historical prototype, NOT verified original
Capture One completion. Do not use them to close the full reconstruction goal.
The current native storage, application history and source-edit session are
documented in [Native Cover Edits](../../../src/Tools/NativeMaskReference/NATIVE_COVER_ARROW_EDIT_NOTES.md)
and [Original Viewer Evidence](../../../src/Tools/NativeMaskReference/NATIVE_REPAIR_VIEWER_NOTES.md).

- Original Vec coordinates are raw pixels, not the prototype's normalized
  RepairArrow points. Native numeric types/options and ephemeral runtime IDs
  must not be replaced with the prototype's Heal/Clone enum or serialized IDs.
- The inspected original viewer moves SOURCE handles and preserves destination;
  it does not establish the prototype's draggable destination handle contract.
- Native-verified source edits now preserve destination bits and have transient
  mode1 previews, mode0 release, atomic publication and durable Undo/Redo.
  Actual native viewer geometry, selection, keyboard/manual-source gestures
  and source-hit overlay wiring remain incomplete.
- Pixel-based auto-source search and circular legacy rendering do not establish
  original repair analysis/rendering. Native Cover/Data, zone ownership and
  GetCover/GPU Clone/Heal output remain unimplemented; owned Cover stays out
  of that fallback renderer.
- The claimed Clear Manual Source Point action is not connected in the current
  source. Original manual-source/selection lifecycle evidence is now recovered,
  but its viewer implementation and native stroke creation remain outstanding.
- `RepairKernels.swift` is an unused legacy helper, not native rendering proof.
  Its Heal-to-Clone alias is not original Heal, and its Clone arithmetic needs
  separate correction/removal rather than being cited as a completed engine.

## Phase 1: Data Models & Layers (AppCoreShared)
- [x] Task: Reconstruct `RepairArrow` model (Source, Destination, Type). be80fb7
- [x] Task: Update `LayerBase` to support specialized Heal and Clone types. be80fb7
- [x] Task: Implement `addRepairArrow` logic in `VariantBase`. be80fb7
- [x] Task: Commit Phase 1. be80fb7

## Phase 2: Interactive Repair Arrows (CaptureOneUI)
- [x] Task: Reconstruct the `RepairArrowView` visual overlay (Line + Points). a5707cb
- [x] Task: Implement drag interaction for moving source and destination points. a5707cb
- [x] Task: Implement "Auto-Source" point placement logic. a5707cb
- [x] Task: Commit Phase 2. 2286570

## Phase 3: Core Engine Integration (ImageCore)
- [x] Task: Reconstruct the `Heal` blending kernel (Color/Light matching). 5636b4e
- [x] Task: Reconstruct the `Clone` copy kernel. 5636b4e
- [x] Task: Integrate retouching kernels into the `ImageCorePipeline` rendering. 5636b4e
- [x] Task: Commit Phase 3. 5636b4e

## Phase 4: UI Refinement & Validation (CaptureOneUI)
- [x] Task: Reconstruct the cursor behavior for Heal/Clone tools. a5707cb
- [x] Task: Implement "Clear Manual Source Point" UI action. a5707cb
- [x] Task: Create a test case: place heal point -> move source -> verify viewer update. a5707cb
- [x] Task: Commit Phase 4. a5707cb
