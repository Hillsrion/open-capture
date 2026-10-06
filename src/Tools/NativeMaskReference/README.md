# Native Mask Reference Oracle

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

Remaining parity: gradients, compound
submasks and composite recompilation, and face masks. Constant-mask loading
does not establish visual equivalence or cover those cases. Do not replace the
reconstructed renderer with calls into this reference framework.
