# Original ImageProcessing Compound Editing

The isolated `composite-wrapper.mm` oracle calls the genuine Objective-C
`LocalAdjustmentMask` add/replace/remove methods. Synthetic packs are read-only;
outputs are exclusively created. It never launches the GUI or opens a user
document, database or preferences. Original handles and objects own their real
state; no C++ objects, caches or mutexes are fabricated.

Both libraries and every invoked exported/method implementation are UUID-gated:
ImageCore `DFACE8CC-189A-3559-BF5B-A7A652FFCBBB`, ImageProcessing
`0B2811A9-BD3B-3016-B81F-E3A66078ED73` (arm64).

```sh
frameworks="$PWD/Capture One.app/Contents/Frameworks"
clang++ -std=c++17 -fobjc-arc -Wall -Wextra -Werror \
  -framework Foundation src/Tools/NativeMaskReference/composite-wrapper.mm \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-composite-wrapper-reference
CAPTURE_NATIVE_COMPOSITE_WRAPPER_REFERENCE=/private/tmp/capture-native-composite-wrapper-reference \
CAPTURE_NATIVE_IMAGECORE="$frameworks/ImageCore.framework/Versions/A/ImageCore" \
CAPTURE_NATIVE_IMAGEPROCESSING="$frameworks/ImageProcessing.framework/Versions/A/ImageProcessing" \
  swift test --package-path src --disable-automatic-resolution \
  --filter NativeCompositeMaskWrapperTests
```

CLI arguments after the library paths:

- `add input.comask output.comask output.metadata rootUUID incomingRootUUID`
- `replace input.comask output.comask output.metadata rootUUID childUUID incomingRootUUID`
- `remove input.comask output.comask output.metadata rootUUID childUUID`

Append `report=output.json` for native before/after types, UUIDs, component order,
raw metadata, `SubmaskName` getter results and numeric `SelectedSubmaskIndex`.
Old replacement/removal components are selected from the actual parent's
`submasks` array, not fabricated handles or roots with coincident UUIDs.

## Observed Contracts

- Flat Add clones its source **without changing its UUID**, clears only the
  clone's `SelectedSubmaskIndex`, then builds a compound under the old root UUID.
  Thus a valid original Save64 pack can have the **same UUID on a type-255 root
  and its first primitive child**. The genuine 840-byte output is frozen in
  `NativeCompositeMaskWrapperTests`; the previous global-UUID uniqueness rule
  incorrectly rejected it.
- Existing-compound Add appends to the ordered children. Fresh compilation resets
  the root's `CompParam` to its native default and its type-1 name to empty;
  arbitrary old root fields are not automatically inherited.
- Replace keeps position and the **entire old 16-byte CompParam**, including Bool
  padding and opaque final word. A missing `SubmaskName` inherits the old string;
  an explicitly empty string is present and must not inherit. Other incoming
  metadata remains incoming metadata, not an old-name blob copy. The resulting
  root restores numeric `SelectedSubmaskIndex`; the synthetic `rootSentinel`
  field is not copied by this original wrapper.
- Removing one of two children clones the survivor under the old root UUID,
  keeping the survivor's primitive type, cache, CompParam and name. Removing one
  of three recompiles the remaining ordered children, with empty root name.
- The root-shadow child can itself be removed by parent scope. Root UUID and
  child UUID equality is not an error in replace/remove targeting.

These are measured wrapper behaviors, not inferred generic JSON/alpha rules.
Six focused wrapper tests pass without skips/failures, including native reads
of structural clones/fresh copies and both replace/remove on the shadowed child.
The final full Debug and optimized Release runs are recorded in
`COMPOSITE_NOTES.md`; all eleven original-reference tools are enabled.
Private probes in `/private/tmp/native-wrapper-probe-tmtbt_gt` also record the
original before/after reports; no probe files are required at application runtime.

## Independent Reader / Copying

The Swift reader accepts the proven root/immediate-child UUID shadow only;
duplicate sibling and separate-root identities still fail closed. Unscoped
lookup selects the root. `CompositeSource.containingRootID` and scoped
`compositionParameters` explicitly select a shadowed child when needed.
Copy-on-write compound copies use scoped sources and fresh disjoint child IDs.
Structural cloning preserves the alias and maps it to one fresh UUID, rather
than overwriting the root's identity-map entry with another UUID that could be
published as the wrong SQL mask binding. This is an identity-preserving codec
contract, not a claim of full native clone-wrapper cache lifecycle equivalence.

## Independent Editing Implementation

`NativeMaskArchive.editingGraph` now applies the measured add/replace/remove
policies and returns a canonical, owned single-root pack. It retains the logical
root UUID (including flat-Add's root/child alias), incoming/component identities,
raw CompParam bytes and compressed caches; it never mutates the input or flattens
procedural/Luma components. Persistence must import that owned result as a fresh
version, not overwrite the root in a shared document pack.

Additional isolated probes established that wrong-typed incoming SubmaskName
values inherit the old string; nonnumeric selection becomes explicit -1, JSON
booleans and fractional numbers follow NSNumber.integerValue. Flat Add preserves
malformed/non-object Name bytes when its setter fails; empty bytes become a
pretty-printed empty dictionary. Removing the sole child is a successful no-op,
including root composition and metadata, rather than an empty graph.

All nine wrapper tests compare the independent output against genuine native
output recursively (identities, ordered graph, raw composition, typed parameters,
metadata and Gray8 coverage). Five independent tests also execute without any
original library. These are owned graph transformations, not UI completion.
The focused Debug run (2026-10-24) passes 40 tests without skips or failures,
with both compound oracles enabled, including native asset storage and metadata
regressions: `/private/tmp/capture-native-graph-edit-debug.log`.

`LayerNativeMaskEditor` now publishes these graph commands through one history
group and the atomic native file/SQL transaction. Attached removal can collapse
to a primitive without re-encoding its cache or copying old compound metadata;
the supported drawing/gradient descriptor is hydrated after publication.
See `NATIVE_ASSET_INTEGRATION_NOTES.md` for tests and the remaining detached
primitive/initial attachment boundaries.

The original application's "Add Submask" family was located in the Main dump:
30 `submask*` menu selectors (including `submaskAddLinearGradient:`,
`submaskSubtractLinearGradient:`, `submaskIntersectLinearGradient:`,
`submaskAddRadialGradient:` and the Luma/Subject/Background/People/AiSelect/
Brush variants) route through one validation enable path (0x101051040; dispatch
at ~0x101050a88). The port now surfaces the gradient half of that family:
`LayerNativeMaskEditor.addSubmask` imports an authored primitive at the
compound's grid (the import's fresh-UUID rebind is the graph-add target) and
`GradientMaskEditor.applyLinearSubmask/applyRadialSubmask` author the native
gradient encoding with Add/Subtract/Intersect modes. The port's add path is the
measured wrapper policy above (existing-compound Add appends; the incoming
child's CompParam is verbatim, so the mode rides on the primitive). Storage
rebinds every component UUID on save, matching the identity law.

TODO(original application integration): connect these commands to the real
submask tree UI and the Luma preview/Apply/Cancel flow. Supported graph descriptors
now survive model/history/reopen and the existing atomic file/SQL transaction;
see `NATIVE_ASSET_INTEGRATION_NOTES.md`. The low-level APIs intentionally do not perform wrapper metadata changes
implicitly. Arbitrary cross-root shared-child identities, nested/face graphs,
cover/GPU opacity, native cache allocation and developed guide output 23 remain
separate unproven contracts.
