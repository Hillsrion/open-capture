# Native Zero-Arrow Cover Reference

For the separate bounded nonempty-arrow experiment, see
`COVER_ARROWS_NOTES.md`. Application zero-arrow ownership and verified Swift
transfers are documented in `COVER_ASSET_NOTES.md`. Current ordered vector
ownership and atomic metadata edits are in `NATIVE_COVER_ARROW_EDIT_NOTES.md`;
none of these establishes native repair rendering or viewer gesture parity.

Bounded synthetic oracle for the original 16.7.4 arm64 ImageCore. This is evidence
for subsequent reader/model work, not a Swift implementation or completed cover
rendering/repair model. The reference is isolated from the Swift package; it
does not modify application documents, settings or native libraries.

## ABI Evidence And Safety

Inspected arm64 LC_UUID: `DFACE8CC-189A-3559-BF5B-A7A652FFCBBB`.
The universal ImageCore file SHA-256 is
`6a07fa6d596384d37dd3e0c9251181bbbfd6629f4132cb18fc33c68ce0d01051`.
The x86_64 UUID is different and is not accepted. Evidence comes from
`RawDumps/Source/Frameworks/ImageCore/ImageCore_Disassembly.S` and the matching
bundled binary, not inferred C++ object layouts.

Proven exported ABI (all return integer status, zero on success):

```c
int IC_MaskCoverSetType(uint32_t input, uint32_t *output, uint32_t type);
int IC_MaskCoverGetType(uint32_t input, uint32_t *type);
int IC_MaskCoverArrowsGetCount(uint32_t input, uint32_t *count);
```

- Setter entry `0x11d9c68`: x2 -> x19, x1 -> x20, x0 -> x22 at
  `0x11d9c80..0x11d9c88`. The validation at `0x11d9cc0..0x11d9cd0`
  accepts only unsigned values `{0,1,2,101,102}`. Invalid types return 4 at
  `0x11d9dc8`, before copying or writing the output pointer.
- `copyDrawBufToItem` is called at `0x11d9cf0`; the fresh handle is written
  through the second argument at `0x11d9d40`. Even setting 0 on a fresh type-0
  mask returns a distinct owned handle. This is NOT an in-place setter.
- On a different type, `0x11d9de8..0x11d9e60` follows the original cover-cache
  invalidation path; `0x11d9e68` stores w19 at draw buffer +0x150. The oracle
  never reads/writes that offset or allocates a private cache itself.
- Getter entry `0x11d9ac0`: x1 is retained as the output pointer; at
  `0x11d9b64..0x11d9b68` the same +0x150 word is loaded and stored through it.
- Arrow count entry `0x11d9f58` forwards `(handle, uint32_t *)` to the named
  `CImgCore::MaskCoverArrowsGetCount(unsigned int, unsigned int *)` at
  `0x1135270`. The implementation's UInt32 store is at `0x11352f0`.
- Static Save writer `0x126e778..0x126e878` emits `Cover` when the type is
  nonzero OR the arrow vector is nonempty. Header stores at
  `0x126e830..0x126e844` and the 12-byte write at `0x126e874..0x126e878`
  establish the header below.

`cover.c` uses only real handles returned by Create, Fill, SetType and Load64,
and exported Free/SaveFree. It verifies the arm64 LC_UUID before calling
`IC_StaticInit`, and checks that every resolved export belongs to that same
image. ImageCore stays loaded until process exit. No private C++ objects,
cache/mutex stand-ins, GUI, preferences, documents, sessions or web are used.
Like the existing oracles, the UUID check is after `dlopen`, not a claim to
sandbox dynamic-library constructors.

Generation submits only bytes just returned by successful native Save64 to
Load64. The new `check-pack` mode additionally reads TRUSTED GENERATED SYNTHETIC
fixtures and valid transformations of those fixtures, for independent native
readback of the parent's Swift transformations. It is NOT an arbitrary-archive
validator: no malformed, hostile, user-document or unknown-origin input may be
submitted. File guards do not prove provenance or make the native loader safe.
Only valid synthetic archives have been loaded in this experiment; rejection
checks change CLI expectations, not archive bytes. Dimensions are bounded to
1..1024 on each axis; numbers are digit-only decimal UInt32 (leading zeros are
accepted); roots are bounded to 1..32; Save64 output/input are capped at 64 MiB.
`check-pack` refuses empty files, symlinks and non-regular files before opening
ImageCore; it reads a bounded snapshot, but callers must keep inputs immutable.
Outputs
use `fopen(..., "wbx")` and cannot overwrite an existing file or symlink. A
failed new-file write can leave a partial new file; publication is not atomic.

## Observed Hierarchy

The initial 20 synthetic fixtures use UUID `11111111-1111-4111-8111-111111111111`, one
root, native Save64 flags 0, and version-3 little-endian XCon framing:

```text
XCon                        payload be ba fe ca 00 02; flags c0, alignment 42
  TYPE                      "CaptureOne Mask"
  VER                       03 00
  MaskInfo
    Hdr                     count=1, width, height, format=12, remaining zero
    MaskIndex               UInt32 0
      UserInfo/Info         the fixed UUID above (36 bytes)
      UserInfo/Name         empty
      MaskType              UInt32 0 (drawing; NOT the cover type)
      CompParam             010000000000803f0000000000000000
      Map                   filled cases only; compact native coverage map
      Cover                 nonzero cover types only; EMPTY own payload
        Hdr                 exactly 12 payload bytes; no children
  Blk                       zero compressed blocks in these constant cases
```

`Cover` is a child of its `MaskIndex`, not a sibling under `MaskInfo` and not a
top-level mask type. Both `Cover` and its `Hdr` have flags `0x00`, alignment
`0x22`. Zero arrows do not remove a nonzero cover type. There are no `Vec`
children and no other `Cover` children in any of these fixtures.

Header layout (little-endian, no padding inside the payload):

| Offset | Width | Field | Observed |
| --- | --- | --- | --- |
| +0 | UInt16 | version | 2 |
| +2 | UInt16 | mask index | original outer MaskIndex ordinal; verified through 31 below |
| +4 | UInt32 | cover type | 1, 2, 101 or 102 |
| +8 | UInt32 | arrow count | 0 |

```text
type 0:   Cover omitted entirely (GetType still returns 0 after reload)
type 1:   020000000100000000000000
type 2:   020000000200000000000000
type 101: 020000006500000000000000
type 102: 020000006600000000000000
```

The Cover/Hdr bytes are identical across dimensions 3x2 and 65x70 and across
empty/filled inputs for a given nonzero type. Dimensions remain in MaskInfo/Hdr,
not Cover/Hdr. These are genuine native constant masks, not fabricated tile
payloads; they do not exercise mixed pixels or partial populated raster tiles.

For `empty-3x2-t1.comask`, zero-based file offsets are: Cover chunk 252,
its empty payload begins 261, nested Hdr chunk 264, Hdr payload 272..283,
Cover ends 288. XCon framing, padding and trailing span numbers are separate
from the 12 header bytes. Header-only `Cover` adds 40 bytes in the 3x2 fixtures;
do not hardcode that delta (65x70 filled type 0 is 331 bytes vs 367 nonzero).

Every accepted type succeeds, returns a distinct handle, preserves the source
type 0 / UUID / every pixel, and survives Save64 -> Load64 -> GetType with
zero arrows, the same UUID, and every pixel equal to 0 or 255 as appropriate.
GetNextMask reports no additional loaded roots. Raw mask samples remaining
unchanged does NOT establish GetCover/GPU/viewer equivalence.

## Bounded Many-Root And Readback API

Reusable executable: `/private/tmp/capture-native-mask-cover-reference`.
Source: `src/Tools/NativeMaskReference/cover.c`. No new native primitive/POD ABI
was introduced: generation and readback reuse the UUID-gated exports above and
the existing Create/Fill/SetData/GetData/Sample/Save/Load/link/free calls.
All commands start with the executable and the original ImageCore path:

```text
tool ImageCore generate-many output width height count
tool ImageCore check-pack input width height UUID coverType pixel [UUID coverType pixel ...]
```

`generate-many` creates 1..32 independently owned drawing roots. For zero-based
root `i`, UUID is `33333333-3333-4333-8333-` followed by decimal `i+1` padded to
12 digits. Type is `[0,1,2,101,102][i % 5]`; pixels are 0 on even roots, 255 on
odd roots. The first root is empty. Each source remains type0/unchanged; every
SetType result is distinct. It links only returned real handles, native-saves,
native-loads, verifies every root and every expected pixel, and exclusively
creates the output. All native Save64/Load64 flags remain0.

`check-pack` takes 1..32 expectation TRIPLES, in exact loaded root order. There
is no separate count argument; the number of triples is the exact expected
root count. UUID must have the exact 36-byte hex/hyphen layout and is compared
byte-for-byte (case is NOT normalized). coverType must be0/1/2/101/102. `pixel`
is a decimal constant0..255, or the literal `pattern`, accepted ONLY at65x70:

```c
(uint8_t)(x * 17 + y * 29 + (x / 16) * 23 + (y / 16) * 37)
```

This is the existing genuine `NativeMaskPatternFixture.edgeData` formula, not
new bitmap/private-object ABI. `check-pack` calls native Load64 directly on the
trusted input snapshot without rewriting/canonicalizing it. It enumerates the
whole bounded root chain, rejects missing/extra/cyclic/aliased roots, compares
each root's type, zero arrow count and exact36-byte UUID, and samples every
coordinate in the supplied width/height rectangle. It does not add a native
geometry getter: callers separately validate the archive dimensions and strict
structural ownership/remapping. It does not inspect native Cover/Hdr bytes;
structural header proof below is independent of the native getter readback.
There is no inferred rendering or type101/102 semantic claim.

Exit codes:0 only after every comparison AND handle cleanup succeeds;1 for
native/readback/file failures;2 for invalid CLI or library/symbol/UUID failure.
CLI validation happens before file/library opening. Input file guards precede
library loading. Successful stdout has one line per expected root followed by
one summary, for example:

```text
root index=0 uuid=33333333-3333-4333-8333-000000000001 type=0 arrows=0 pixel=0 pixels=6
verified mode=check-pack roots=1 width=3 height=2 bytes=315
```

The summary's byte count is the actual input/save size, not a fixed API value.
For the edge fixture, `pixel=pattern pixels=4550` is reported. Failures report
stderr and return nonzero; callers must use the exit status rather than parse
success text. Handles are retained until all roots are discovered, all known
links are detached before any free, and each unique owned handle is freed
once. Native Save64 bytes use SaveFree; file input uses malloc/free.

Examples (native initialization requires approved unsandboxed execution in
this environment; never launch the GUI or substitute fabricated native state):

```sh
repo=/Users/ismaelsebbane/dev/lab/apps/capture-uncompile
frameworks="$repo/Capture One.app/Contents/Frameworks"
imagecore="$frameworks/ImageCore.framework/Versions/A/ImageCore"
tool=/private/tmp/capture-native-mask-cover-reference
out=$(mktemp -d /private/tmp/capture-cover-many.XXXXXX)
"$tool" "$imagecore" generate-many "$out/many.comask" 65 70 32

# Minimal illustration with three expectations; pass ALL32 for the pack above.
"$tool" "$imagecore" generate-many "$out/three.comask" 3 2 3
"$tool" "$imagecore" check-pack "$out/three.comask" 3 2 \
  33333333-3333-4333-8333-000000000001 0 0 \
  33333333-3333-4333-8333-000000000002 1 255 \
  33333333-3333-4333-8333-000000000003 2 0

# Parent supplies a VALID synthetic Swift transformation, with its new root UUID.
# Supply the other triples too if the transformed archive has more than one root.
"$tool" "$imagecore" check-pack "$out/transformed-edge.comask" 65 70 \
  11111111-1111-4111-8111-111111111111 101 pattern
```

The original `generate-empty`, `generate-filled`, `generate-pair` and
`reject-type` positional APIs remain available. Success stdout now consistently
uses the root/summary format above (bad-type rejection retains its old line).

## General Root-Index Evidence

The native writer's index is not a first-root special case. In the inspected
arm64 `CDrawBufManager::writeDrawBufList`,0x126dfe0 initializes the UInt32 loop
ordinal at frame offset-0x64. The four-byte MaskIndex payload is written from
that same variable at0x126e0b0..0x126e0c0. The Cover writer loads it at0x126e838
and writes its UInt16 low half into Hdr+2 at0x126e83c; the version2 store is at
0x126e830..0x126e834, type/count at0x126e844. The ordinal increments at
0x126ece0..0x126ece8 and controls the next-list-entry loop at0x126ecec..0x126ed00.
These offsets are static disassembly evidence ONLY; the oracle never accesses
private native object/frame layouts. No additional ABI was guessed.

Dynamic native generation covers EVERY count1..32 at both3x2 and65x70, with
Save64 -> Load64 -> all-root type/UUID/zero-arrow/every-pixel comparisons. An
independent Python XCon inspector validates the recursive six-bit framing and
closing spans, MaskInfo/Hdr count/geometry, consecutive UInt32 MaskIndex values,
Cover omission exactly for type0, and exact twelve-byte Cover/Hdr payloads
`UInt16(2), UInt16(i), UInt32(type), UInt32(0)` at every nonzero-type root.
Cover/Hdr flags0/alignment0x22 and child cardinality remain unchanged.
Native-generated type0 roots at multiples of5 have no Cover to inspect.

Trusted, structurally checked temporary transformations additionally reverse
all32 roots, isolate original roots17 and31 at index0, and clone16 then retain16
with fresh UUIDs and explicit outer/inner index remapping, at both grids.
All pass independent native readback. Original+reversed packs expose a nonzero
Cover/Hdr at EVERY index0..31 across the two orders. This supports the bounded
index contract, not arbitrary UInt16 values, >32 roots or nested collections.
These temporary Python transforms test the oracle, NOT the parent's Swift code.

The existing genuine65x70 edge Map/Blk fixture also passes `pattern` readback
unmodified and wrapped with each proven zero-arrow Cover type0/1/2/101/102.
Map/Blk bytes are retained; no native bitmap ABI is used. Every one of4550
pixels is compared, including partial right/bottom tile edges. This establishes
raw drawing-sample preservation for these inputs, not repair/viewer rendering.

## Extension Checks And Artifacts

Final tool compilation and Clang static analysis are warning-clean with
`-std=c11 -Wall -Wextra -Werror`. Full final regression:357 process checks,
137 structurally inspected native fixtures. An additional20 process checks
cover13 valid synthetic transforms, edge-pattern expectations and rejection
of wrong expectations/invalid pattern CLI. The earlier pre-pattern full matrix
also passed356 process checks. All20 earlier single-root fixtures remain
byte-identical, all50 two-root type/grid combinations pass, and count1/6/32
regeneration at each grid is byte-identical. Boundaries1x1,1024x1,1x1024 pass.

Negative checks never load malformed archives: they use valid saved bytes with
wrong expected UUID/type/pixel/root count, invalid numeric/UUID/command/triple
CLI, absent/wrong-UUID libraries, exclusive-output failures, and file guards
(empty, directory, FIFO, symlink, >64MiB) rejected BEFORE ImageCore is opened.
The pattern serializer is checked byte-identical on all137 native saves and
the existing edge fixture BEFORE any valid transformed fixture is loaded.
No Swift builds/tests, GUI, preferences, sessions, network, or git edits/commits
are part of this sidecar's execution.

```text
/private/tmp/capture-native-mask-cover-reference
/private/tmp/capture-cover-many-final/{checks.log,checks.json,manifest.json}
/private/tmp/capture-cover-many-final/many-{3x2,65x70}-n{1..32}.comask
/private/tmp/capture-cover-many-work/{checks.json,manifest.json,run_checks.py,run_final_checks.py}
/private/tmp/capture-cover-many-work/{transform-checks.log,transform-checks.json,transform-manifest.json,run_transforms.py}
/private/tmp/capture-cover-many-work/transform-{reverse,project-index31,project-index17,clone-and-retain}-{3x2,65x70}.comask
/private/tmp/capture-cover-many-work/edge-original-65x70.comask
/private/tmp/capture-cover-many-work/edge-cover-t{0,1,2,101,102}.comask
/private/tmp/capture-cover-many-work/{cover-analysis.plist,cover-final-analysis.plist}
```

Native32-root fixtures (same bytes in work/final directories):

| Grid | Bytes | SHA-256 |
| --- | --- | --- |
|3x2|6236|`08331976650778a856817ae4768f115e777eb0e14b5d90215d133fed3346e4ca`|
|65x70|6248|`eecdaea85f1c11633c7d1bd4c7aac29ee0280d9ae8a681f33e4d859524bf1719`|

## Reproduction

Run from the repository. Build/run artifacts belong in `/private/tmp`, not
the Swift package. `clang` compilation succeeds with all warnings as errors:

```sh
repo=/Users/ismaelsebbane/dev/lab/apps/capture-uncompile
frameworks="$repo/Capture One.app/Contents/Frameworks"
imagecore="$frameworks/ImageCore.framework/Versions/A/ImageCore"
tool=/private/tmp/capture-native-mask-cover-reference
clang -std=c11 -Wall -Wextra -Werror \
  "$repo/src/Tools/NativeMaskReference/cover.c" \
  -Wl,-rpath,"$frameworks" -o "$tool"
clang --analyze -std=c11 -Wall -Wextra -Werror \
  "$repo/src/Tools/NativeMaskReference/cover.c" \
  -o /private/tmp/capture-cover-analysis.plist

out=$(mktemp -d /private/tmp/capture-cover-fixtures.XXXXXX)
for grid in 3x2 65x70; do
  width=${grid%x*}; height=${grid#*x}
  for kind in empty filled; do
    for type in 0 1 2 101 102; do
      "$tool" "$imagecore" "generate-$kind" \
        "$out/$kind-$grid-t$type.comask" "$width" "$height" "$type"
    done
  done
done
for type in 3 100 103 4294967295; do
  "$tool" "$imagecore" reject-type 3 2 "$type"
done
shasum -a 256 "$out"/*.comask
```

CLI exit codes: 0 verified output/expected native rejection; 1 failed native
verification or output creation/write; 2 invalid command/numbers/types,
missing library/symbol or UUID mismatch. `reject-type` intentionally accepts
only types OUTSIDE the proven allowed set; it expects native status 4 and
an unchanged zero output variable, and checks the real input mask afterward.

`generate-pair output width height firstType secondType` additionally creates
two independent drawing roots: an empty first root with the UUID above and a
filled second root with UUID `22222222-2222-4222-8222-222222222222`. It sets both
cover types independently, links only the returned real handles with exported
`IC_SetNextMask`, saves the pair and reloads it. Each root's type, UUID, zero
arrows and every pixel are verified; GetNextMask must yield exactly two roots.
Links are detached before individually freeing owned handles.

The link ABI is independently established at `0x11d8720`: x1/x0 are retained in
x19/x20 at `0x11d8734..0x11d8738`; the matching handle's next word receives w19
at `0x11d8790..0x11d8798`. The reference never manipulates the private list.

```sh
"$tool" "$imagecore" generate-pair "$out/pair-3x2-t1-t102.comask" 3 2 1 102
```

## Two-Root Verification

All25 combinations of `{0,1,2,101,102}` on the two roots pass at both3x2 and
65x70:50 native Save/Load/getter/UUID/pixel cases. Independent structural
inspection of every result verifies MaskIndex payloads0/1 and, when nonzero,
exact Cover/Hdr bytes `UInt16(2), UInt16(rootIndex), UInt32(type), UInt32(0)`.
Cover omission for type0 and flags/alignment remain unchanged. In particular,
the second root with type102 has `020001006600000000000000`, not an index-zero
copy of the first root's metadata. Projection/import must account for this
index; retaining the payload unchanged across renumbering is not established.

Fixtures and a size/SHA-256 manifest are in
`/private/tmp/capture-cover-pairs.cMNnnL/manifest.json`. The independent3x2 pair
with types1/102 has559 bytes and SHA-256
`e6170a9a7571857a8ba220f4495e9dfa3eefe304a358af244636c4e87763de73`.
The extended tool also passes all48 initial CLI checks plus6 pair argument/
exclusive-output cases (`/private/tmp/capture-cover-pair-cli.xkdybng5/`), and
warning-clean compilation/static analysis. This initial pair experiment proves root indices0/1. The bounded many-root
extension below adds indices2..31; arbitrary nested/large-index collections
remain outside the evidence.

In this environment a sandboxed `IC_StaticInit` aborts in its C2PA dependency
(`system-configuration-0.5.1`, `Attempted to create a NULL object`). The successful
synthetic runs used approved unsandboxed execution; no binary patch or fabricated
state was substituted. The sandbox abort happened before a fixture was written.

## Verification And Fixtures

48 CLI checks pass (20 unique generated fixtures, 4 native bad-type checks,
17 invalid command/numeric/type cases, 3 library/UUID failures, 3 output failures,
and 1 repeated-process byte comparison). The invalid-input matrix covers
missing/extra/unknown commands or arguments, zero and >1024 dimensions, negative,
fractional, whitespace-prefixed, plus-prefixed, empty and overflowing numbers,
generation with a bad type, and rejection mode with an accepted type. Invalid
arguments fail before even attempting to open a deliberately missing library.

Bad types 3, 100, 103 and UInt32.max all return native status 4 with output 0
and input unchanged. A synthetic wrong-UUID dylib exporting IC_StaticInit is
rejected before its function is invoked; a no-LC_UUID dylib is rejected by dyld
itself on this OS. Missing library, existing output, existing output symlink,
and missing output directory fail as expected. Existing target bytes and
symlink identity are unchanged. Repeating the 3x2 empty type-1 generation in
a fresh process produces byte-identical output.

Fixtures and read-only inspection/check logs remain at:

```text
/private/tmp/capture-cover-sidecar/{empty,filled}-{3x2,65x70}-t{0,1,2,101,102}.comask
/private/tmp/capture-cover-sidecar/checks.log
/private/tmp/capture-cover-sidecar/checks.json
/private/tmp/capture-cover-sidecar/fixtures.json
/private/tmp/capture-cover-sidecar/inspect.py
```

The temporary Python inspector validates the six-bit XCon lengths and closing
spans recursively; assertions check exact Cover placement, flags/alignment,
empty own payload, one Hdr child, 12-byte header fields and no Cover for type 0.
It reads only generated synthetic files. No Swift tests are run by this
sidecar; the parent's full Debug/Release runs are independent.

SHA-256 manifest (filenames relative to `/private/tmp/capture-cover-sidecar`):

```text
f545ddaec6292effbdff3a58a38ad06fbbd435fe6506537a48970c7cf6af6095  empty-3x2-t0.comask
f0d700d8c307c1cfc75350345884edbb2cd552ab2e235257c324b0b83dff1b5f  empty-3x2-t1.comask
bbae186cad873cb9bed19a70442bffb7f580e23d61cbd5dcbfad4e96c1a580a6  empty-3x2-t2.comask
259130ec02ec131eea566f5e54912e345a9c1958c91530f7b3d6b868e47b2b4d  empty-3x2-t101.comask
dd7d36ac3b515c819485477203999daac6b4ae478ae34273b8b4acac12d917a9  empty-3x2-t102.comask
6847ca88ba264e7ca1cdfa5d13b65d625efda8dec1152983f02dd4f4e6f43f86  empty-65x70-t0.comask
9d77aec28536b9f036996a20cbec2d793d7320537942d408e51223494922246c  empty-65x70-t1.comask
c4c916d01c9b9a2afc428e83e0010ac81fd0dce07a8d5f71d2c3c03926fe1a20  empty-65x70-t2.comask
1e5556fc27940d39c6a1bcde4f39d3400a78350c7aa120e4362cd216bc4fa969  empty-65x70-t101.comask
4e7912dc62245374a81578021ef6824fdccb6ecbf6f1ce36c2701fade4fd3e08  empty-65x70-t102.comask
cee8c860dbe686cc45710bdc60add69e678108df382ff3b2502299a599a8b3f3  filled-3x2-t0.comask
bb300b009f93baf93bbd3cefa3cecbdefef83037ddd71836738a1f0a182cb086  filled-3x2-t1.comask
187f908f9ab26990b6ca80508dbd686e18a4dafa5f3d9dd182a6748a1ee52411  filled-3x2-t2.comask
915eb3f2bac5b3eb7835dd23ce5c750d57c7151f6e538c464d30e26999d5e788  filled-3x2-t101.comask
3ef40e69f109160fca07ca6e9119bdf4ac330965780d30ef1773a285725b183b  filled-3x2-t102.comask
0590fb1e9a394c95001e619c79544020601f416ffdfafffbe31177e169567ffc  filled-65x70-t0.comask
05340fd3bd5d154fc0f8e041eebaa2975e44449da0d966b0eceb152882c76946  filled-65x70-t1.comask
774a49b4b5fb08c6064414c50e106574192555a441fa1e55137b29e053b13778  filled-65x70-t2.comask
088a7aeab0445024ef95188a8d6fb2c5f47cf83eb5ea91ee2b04ef813159040f  filled-65x70-t101.comask
e19e2025709f46fdfb0ff29effaa54fd15506944de9b92e66301234723926f1d  filled-65x70-t102.comask
```

## Deliberate Limits

- No arrow payloads are generated, decoded, mutated or claimed complete. The
  native writer's nonempty-arrow condition is static evidence, not a dynamic
  nonempty-arrow fixture. Root indices beyond31 and nested Cover are untested.
- 101 and 102 are proven accepted, persisted and reloaded numeric values only.
  Their repair/heal/clone/render semantics are NOT established by this work.
- Zero-arrow persistence is NOT evidence that cover sampling, generated cover
  cache lifetime, GPU upload, layer opacity or viewer pixels are complete.
- Native generation starts from freshly created type-0 drawing masks (empty or
  filled). Readback also covers the existing genuine65x70 edge-pattern drawing
  fixture with proven zero-arrow headers and valid synthetic root transforms.
  Parametric, Luma, compound, face and foreign-origin cover cases are untested.
- Type-0-with-arrows, transitions from an existing nonzero cover type, unknown
  header versions/types, hostile input handling and nonzero Vec records require
  separate evidence before reader/model behavior is broadened.

## Integration Follow-Up

Historical integration baseline, recorded before the parent's strict Cover
reader/ownership/remapping implementation: the following describes the original
integration gap, not the current Swift implementation's status. This sidecar
modifies no Swift/package/tests and does not certify the parent's test results.

The structural archive already preserves unknown Cover chunks byte-for-byte;
do not confuse this with supported raster/edit semantics. The closed accepted
lists in `NativeMaskArchive.proceduralParameters` and its drawing raster reader
currently reject Cover. `DatabaseImageLoader` retains the binding/diagnostic,
but does not hydrate an authoritative Cover descriptor or Clone/Heal role.
`LayerBase`, history and process settings have no equivalent immutable owner.
Opening the raster reader alone would therefore misclassify imported covers as
ordinary adjustments, and primitive rewrite helpers could lose their metadata.

Next implementation must add strict metadata ownership separately from repair
rendering, retain numeric101/102 without guessing their roles, and validate
cardinality/version/type/count/framing and the ORIGINAL outer/inner index before
any normalization. `isolatingMask`/`projectingPrimitive` set the outer index0;
`importingMask` appends roots; `cloningMasks` reorders both cloned and retained
roots. Those paths must handle Cover/Hdr indices explicitly (including catalogue
export) rather than merely retaining a stale header. UUIDs, UInt32 outer indices,
UInt16 Cover indices and Map block references are different identities.
Keep unsupported arrows/nesting/rendering refused until their contracts are
proved, and compare transformed archives with native Load/getters before
enabling application edits. Unchanged opaque archive preservation remains valid.

Static preparation for a separate arrow oracle, NOT dynamic arrow verification:
`IC_MaskCoverArrowsInsert` at0x11da198 receives handle/output/type in x0/x1/x2,
two float-pair POD points in s0..s3, and optional integer-ID output in x3. The
wrapper forwards these at0x11da210..0x11da230. The named CImgCore implementation
builds a28-byte arrow at0x11356bc..0x11356cc: type, zero word, generated ID,
then the two points. GetInfo copies28-byte records at0x1135428..0x1135434.
The Save writer at0x126e8dc..0x126e910 emits a24-byte Vec containing type,
the two point pairs, then the extra word; it omits the runtime ID. The loader
generates a new ID at0x1273054..0x127309c. Do not persist a runtime arrow ID as
though it were a saved Vec field, or infer native enum meanings from the
reconstruction's `RepairArrow.ArrowType` values. Point orientation, arrow types,
options, placement mutations and analysis Data still need their own oracle.
