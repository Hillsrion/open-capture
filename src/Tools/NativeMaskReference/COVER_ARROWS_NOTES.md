# Native Cover Arrow Metadata Oracle

Independent bounded sidecar, not repair rendering or a reconstructed enum.
Source: `src/Tools/NativeMaskReference/cover-arrows.c`. Existing `cover.c` and
`src/Tools/NativeMaskReference/COVER_NOTES.md` are unchanged by this work.
No Swift/package/test/git writes or Swift builds were performed.

That statement describes this independent sidecar's scope. Current Swift
ownership, atomic backend edits and application regression results are in
[Native Cover Vector Ownership And Committed Edits](NATIVE_COVER_ARROW_EDIT_NOTES.md).
Metadata editing is now integrated; native repair rendering and viewer arrow
interaction remain unimplemented.

## Binary And ABI Proof Before Calls

Original bundled ImageCore arm64 LC_UUID:
`DFACE8CC-189A-3559-BF5B-A7A652FFCBBB`. Universal file SHA-256:
`6a07fa6d596384d37dd3e0c9251181bbbfd6629f4132cb18fc33c68ce0d01051`.
The executable refuses other architectures/UUIDs and verifies all resolved
exports belong to the same image as `IC_StaticInit` before calling it. This
gate follows `dlopen`; it does not sandbox dylib constructors. ImageCore remains
loaded until process exit, as in the existing reference.

Evidence inspected BEFORE the first native call:
`RawDumps/Source/Frameworks/ImageCore/ImageCore_Disassembly.S`.
These are original unslid instruction addresses, not live object accesses.

```c
typedef struct { float x, y; } Point;
typedef struct {
    uint32_t type, options;
    int32_t runtimeID;
    Point first, second;
} Arrow; // exactly 28 bytes, alignment 4

int IC_MaskCoverArrowsInsert(uint32_t input, uint32_t *output,
    uint32_t numericType, Point first, Point second, int32_t *optionalID);
int IC_MaskCoverArrowsGetInfo(uint32_t input, uint32_t capacity,
    Arrow *records, uint32_t *totalCount);
```

- Insert export `0x11da198`: `0x11da1b8..0x11da1d4` retains x3 as ID pointer,
  s0..s3 as the two float-pair HFAs, and x2/x1/x0 as type/output/input.
  `0x11da210..0x11da230` adds the real CImgCore receiver and forwards unchanged.
  InsertSimple `0x11da190` independently proves the optional ID pointer by
  zeroing x3 then tail-branching to Insert; this oracle uses nonnull ID output.
- CImgCore implementation `0x113553c`: `0x1135590..0x11355f0` copies the drawing
  item, creates a new handle, and writes it through output. This is NOT an
  in-place operation. `0x1135630..0x113563c` requires a nonzero CoverType and
  otherwise returns status60 after potentially producing an owned output;
  the oracle never attempts insertion into type0.
- `0x11356b0..0x11356cc` increments the per-buffer ID and builds exactly:
  type at+0, zero extra/options word at+4, signed integer runtime ID at+8,
  first point at+12/+16, second at+20/+24. The generated ID is written through
  the optional pointer only on success at `0x11356dc..0x11356e4`.
- `CDrawBuf::CoverArrowsInsert` at `0x125fe78` checks duplicate IDs, not an arrow
  type range. `0x125ff3c..0x125ff50` copies the 28-byte public POD and appends;
  `0x1260038..0x126003c` sets the appended ID. The full inspected function and
  its caller do not normalize/reorder the point floats or dispatch on type.
  This establishes storage semantics sufficient for bounded numeric candidates
  0/1/2, NOT enum membership or heal/clone meaning. Values beyond2 are untested.
- GetInfo export `0x11da068`, forwarding at `0x11da0c8..0x11da0d8`, establishes
  input/capacity/record-pointer/count-pointer in x0/x1/x2/x3. The CImgCore
  implementation `0x1135388` obtains the vector's 28-byte stride;
  `0x1135418..0x1135434` copies `28 * min(total, capacity)` bytes. At
  `0x11354ac` it writes TOTAL UInt32 count, even if the buffer was truncated.
  `0x1135438..0x11354a0` clears ONLY the type word of unused capacity entries.
  Other fields of those unused records are not initialized by native code.

The source statically asserts POD size/alignment/offsets. This is the exported
plain record, never a fabricated private C++ object. Existing Create/Fill,
CoverSetType/GetType/GetCount, UUID data-block, SampleInt, Save64/Load64,
GetNextMask/Free/SaveFree ABIs come from the existing Cover evidence. Only real
owned returned handles are passed. No analysis, rendering, private image/cache
structs, manually initialized native globals or internal function calls occur.

## Serialized Contract

Static writer `0x126e830..0x126e878` constructs the12-byte Cover/Hdr.
`0x126e8dc..0x126e910` loads runtime type+0, point pairs+12/+20, options+4,
then writes24 bytes as Vec. Runtime ID+8 is OMITTED. Loader
`0x1273054..0x12730b4` increments its own ID counter and builds a fresh28-byte
record from the Vec before insertion. Equal IDs on these fresh roots do not
prove persisted identity: both counters start at1 in the observed fixtures.

```text
/XCon/MaskInfo/MaskIndex                  UInt32 outer index0
  UserInfo/Info                          fixed36-byte UUID
  Cover                                 EMPTY own payload
    Hdr                                 exactly12 bytes, no children
    Vec                                 exactly24 bytes, no children
    [Vec ...]                           one ordered sibling per arrow
```

Cover/Hdr/Vec each have flags0 and alignment0x22. No Data/analysis chunks occur.
The framing lengths, 0xff padding, 0xfe closing markers and encoded closing
spans are not payload fields. The tool recursively checks framing and spans
with bounded depth/nodes and checks exact Cover children/order/payloads before
loading its own save. A separate Python inspector checks all fixtures too.

| Hdr Offset | Width | Field |
| --- | --- | --- |
| +0 | UInt16 LE | version2 |
| +2 | UInt16 LE | owning outer root index0 in this single-root oracle |
| +4 | UInt32 LE | CoverType1/2/101/102, or0 after transition |
| +8 | UInt32 LE | arrow count1..3 |

| Vec Offset | Width | Field |
| --- | --- | --- |
| +0 | UInt32 LE | numeric arrow type0/1/2 |
| +4 | Float32 LE | first.x |
| +8 | Float32 LE | first.y |
| +12 | Float32 LE | second.x |
| +16 | Float32 LE | second.y |
| +20 | UInt32 LE | extra/options word, always0 here |

Fixed finite exactly representable point pairs; bit order is
first.x, first.y, second.x, second.y. These are metadata coordinates only; no
image-space interpretation, normalization or rendered orientation is claimed.

```text
arrow0: (0.125, 0.25)     (0.75, 0.875)    3e000000 3e800000 3f400000 3f600000
arrow1: (0.1875,0.3125)   (0.6875,0.8125)  3e400000 3ea00000 3f300000 3f500000
arrow2: (0.375,0.4375)    (0.5625,0.625)   3ec00000 3ee00000 3f100000 3f200000
```

For `empty-3x2-t1-a0-n1.comask`, zero-based offsets are: Cover chunk252,
empty own payload261, Hdr chunk264/payload272, Vec chunk288/payload296.
Hdr bytes: `020000000100000001000000`. Vec bytes:
`000000000000003e0000803e0000403f0000603f00000000`.
Every generated archive is native Save64 flags0, version3 XCon framing.

## Runtime Verification

Parent bridge inspection additionally establishes source/destination argument
labels without inventing a normalized coordinate space: ImageProcessing's
`LocalAdjustmentMask maskByAddingArrow:sourcePoint:destinationPoint:arrowType:error:`
converts source d0/d1 to s8/s9 at0x6b80/0x6b84, destination d2/d3 to s10/s11
at0x6b88/0x6b8c. The helper at0xa51c forwards the two float pairs and numeric
type unchanged through0xa588. There is no reordering/normalization in these
bridges; upstream coordinate conventions and arrow enum names remain unproven.

The primary matrix is144 cases: both3x2/65x70 grids, empty/filled genuine native
constant masks, CoverTypes1/2/101/102, arrow types0/1/2 and counts1/2/3. Each
fixture has one numeric arrow type throughout; mixed arrow types are untested.
An additional36 cases cover the same grids/fills/types/counts for the requested
transition from CoverType2 with arrows to CoverType0, using the proven
copy-returning SetType export. The pre-transition handle remains unchanged.

**Type0 with nonzero arrows is preserved.** All36 transition cases save an
explicit Cover with Hdr type0 and nonzero count, plus all ordered Vec siblings.
Native Load64 then returns type0 with the same count, options and point bits.
It is incorrect to drop Cover solely because type is0. In contrast, existing
zero-arrow evidence omits Cover when BOTH type and arrow count are0.

Every case verifies UUID `44444444-4444-4444-8444-444444444444`, CoverType,
arrow count, no extra root, every raw SampleInt coordinate, per-record numeric
type/options, exact four float bit patterns, positive distinct runtime IDs,
source handle immutability after each insert, and distinct returned handles.
All observed runtime IDs are1..count, including reloaded fresh roots. No code
requires equality of pre/post-load runtime IDs. Loaded bytes are re-saved and
compared byte-for-byte with the initial save before publication.

GetInfo is bounded to four public records with16-byte guards on both sides;
every verification exercises capacities0/1/2/3/4 and checks total count, exact
truncated-prefix records, untouched bytes beyond capacity, guard preservation,
and native type-only clearing of unused capacity. Capacity0 uses a nonnull
guarded pointer. No unbounded allocation is derived from a native count.

In the original generate/transition-zero modes, only the in-memory bytes just
returned by a successful Save64 are passed to Load64. The new trusted readback
mode below is an explicit exception. No hostile, malformed,
transformed, user-document or unknown-origin archive is loaded. Save size is
capped at64MiB; geometry is1..1024 per axis. Constant grids establish raw mask
preservation, not populated partial tiles or repair/cache/viewer/GPU parity.

183 independently inspected fixtures passed (180 matrix plus1x1,1024x1,1x1024
boundary cases), with one extra fresh-process byte-identical repeat. The initial
smoke plus221 scripted process checks passed. CLI negatives reject unknown or
missing/extra arguments, invalid/overflowing/signed/fractional numbers, invalid
types/counts/fill names, zero/oversize dimensions and transition from type!=2,
before library initialization. File tests cover forbidden paths, dot/dot-dot,
empty path components, symlink parents, missing parents, existing output and
existing output symlinks, preserving existing targets. Missing ImageCore is
rejected and the exclusively reserved temporary output is removed. A final
wrong-UUID dylib check also exits2 at the UUID gate before calling its init,
with no retained output. The three documented reproduction commands were
replayed against the final source-path build and reproduced all three hashes
under `/private/tmp/capture-cover-arrows-repro.NzNkEE/`.

Output paths must be literal descendants of `/private/tmp/`. Each parent is
opened relative to a retained directory FD with O_DIRECTORY/O_NOFOLLOW; no
symlink or dot/dot-dot component is traversed. Final O_EXCL/O_NOFOLLOW creation
precedes library loading, mode0600; no overwrite is possible. Failed runs remove
their own new output. Publication is not atomic and assumes no concurrent
replacement of that basename. Unique owned handles are each freed once, Save
buffers use SaveFree; cleanup failures force nonzero status. Only single roots
are generated, with no list links created. Library stays loaded through exit.

Exit0 means ALL comparisons, byte publication and cleanup succeeded; exit1 is
native/verification/output failure; exit2 is CLI/library/symbol/UUID failure.
Earlier Vec/arrow stdout lines are diagnostics, not a success indication.
Use exit status and the final `verified ... cleanup=ok` line.

## Checked Fixtures

All artifacts remain exclusively under `/private/tmp/capture-cover-arrows-sidecar`.
`manifest.json` includes SHA-256, size and full independently inspected Cover
trees for all183 fixtures. `checks.json`, `checks.log` and `run_checks.py` retain
the process matrix. The temporary driver imports the prior temporary XCon
inspector at `/private/tmp/capture-cover-sidecar/inspect.py`; the C executable's
own bounded structural checks have no such dependency.

| Fixture | Bytes | SHA-256 |
| --- | --- | --- |
| `empty-3x2-t1-a0-n1.comask` |391| `002204379cd78113ddba9bca00e20c67adcbb3a6d236981fa3f61eddbe81fd89` |
| `empty-3x2-t2-to0-a1-n3.comask` |463| `31aa9459b87e4b0f4ba4a695307e0c9347418d66c677b9e898f9a56629c1bd39` |
| `filled-65x70-t102-a2-n3.comask` |475| `f53e1ef5e16108254a99af612e892c1d6b6354ddcf3f37bc83cf22e59ceab893` |

## Reproduction And Build Tool

Verified build tool: Xcode Apple clang17.0.0 (`clang-1700.3.19.1`), target
arm64-apple-darwin24.6.0, resolved by `xcrun --find clang` to
`/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang`.
Both compilation and Clang static analysis pass `-std=c11 -Wall -Wextra -Werror`;
the analysis plist has no diagnostics. This is a standalone C build, not Swift.

```sh
repo=/Users/ismaelsebbane/dev/lab/apps/capture-uncompile
frameworks="$repo/Capture One.app/Contents/Frameworks"
imagecore="$frameworks/ImageCore.framework/Versions/A/ImageCore"
source="$repo/src/Tools/NativeMaskReference/cover-arrows.c"
tool=/private/tmp/capture-native-mask-cover-arrows-reference
clang -std=c11 -Wall -Wextra -Werror "$source" \
  -Wl,-rpath,"$frameworks" -o "$tool"
clang --analyze -std=c11 -Wall -Wextra -Werror "$source" \
  -o /private/tmp/cover-arrows-final-analysis.plist
out=$(mktemp -d /private/tmp/capture-cover-arrows-repro.XXXXXX)
# Native initialization needs approved unsandboxed execution in this environment.
"$tool" "$imagecore" generate "$out/one.comask" 3 2 empty 1 0 1
"$tool" "$imagecore" generate "$out/three.comask" 65 70 filled 102 2 3
"$tool" "$imagecore" transition-zero "$out/zero.comask" 3 2 empty 2 1 3
shasum -a 256 "$out"/*.comask
```

These three commands reproduce the hashes above in one/three/zero filename
order. The existing native init sandbox failure is not worked around with
fabricated global state: native runs used approved escalation, not GUI startup.

## Implementation Boundaries / TODO

Parent verification rebuilt/analyzed the final source independently and ran all
three documented fixture cases under
`/private/tmp/capture-cover-arrows-parent.Oc35Ym/`; all hashes match the table,
including Cover2-to0 with three retained arrows. The parent's original Swift
ownership implementation handled zero-arrow roots only. Parent subsequently
reports ordered raw Vec ownership in commit `e6d79976` and atomic application
edits in `9614bf87`; Swift work/tests remain outside this sidecar's write/build
scope. See `NATIVE_COVER_ARROW_EDIT_NOTES.md`; metadata
ownership does not enable Vec rendering or legacy UI arrows.

- Swift can model the proven raw numeric fields and ordered24-byte Vec records
  independently of runtime ID. It must retain explicit Cover when arrows exist,
  including type0, and validate original owning indices before any remapping.
  Original generation establishes single-root index0; the readback and mutation
  extension below additionally verifies multiple arrow-bearing roots.
- No arrow enum names/roles are reconstructed here. CoverType and arrow type
  are different fields; reconstruction `RepairArrow.ArrowType` values must NOT
  be reused as native semantic evidence. Parent bridge/role research is separate.
- Original insertion observed options0; the placement evidence below establishes
  raw bit0x10/0x04 writes without assigning semantic names. IDs are ephemeral,
  not Vec fields or stable serialized identities.
- Delete/Clear/SetPlacement now have separate exported ABI proof below. Reorder
  and type mutation are still not implemented by this sidecar. No private vector
  edits or internal C++ calls substitute for exported ABI evidence.
- No actual repair/render parity, populated analysis Data, arbitrary enum
  semantics, hostile load safety, GUI, preferences, private documents or explicit
  network operations were exercised. Raw partial Map/Blk and bounded many-root
  arrow evidence are now covered below.

## Trusted Synthetic Readback CLI

Stable command (the four root arguments repeat in exact expected root order):

```sh
tool=/private/tmp/capture-native-mask-cover-arrows-readback
"$tool" "$imagecore" check-pack PACK WIDTH HEIGHT \
  UUID coverType pixel VecHexCSV [UUID coverType pixel VecHexCSV ...]
```

`WIDTH`/`HEIGHT` are unsigned decimal 1..1024. Supply 1..32 root groups.
`UUID` is an exact 36-byte hex/hyphen string, compared case-sensitively with
native data-block0 (no normalization). `coverType` is unsigned decimal
0/1/2/101/102; these are the already-established numeric candidates, not semantic
enum names. `pixel` is unsigned decimal 0..255, or literal `pattern` ONLY at65x70:
`UInt8(truncatingIfNeeded: x*17 + y*29 + (x/16)*23 + (y/16)*37)`.

`VecHexCSV` is `-` for zero arrows, otherwise 1..32 comma-separated records,
each EXACTLY48 hex digits representing the24 serialized bytes in order:
type UInt32 LE, first.x bits UInt32 LE, first.y bits UInt32 LE, second.x bits
UInt32 LE, second.y bits UInt32 LE, options UInt32 LE. Upper/lower hex is
accepted; whitespace, empty records, trailing commas and more than32 records
are rejected. No runtimeID belongs in this argument. Numeric arrow types,
options and ALL Float bit patterns are compared as raw bits without enum or
finite-value restrictions; comparison itself performs no float arithmetic.

This mode loads ONLY caller-known valid synthetic Swift/native-generated packs.
The caller must establish provenance, framing/indices/geometry validity and
bounded root/arrow counts BEFORE invocation. File guards require a nonempty
regular file <=64MiB, reject a symlink final component with O_NOFOLLOW, and use
O_NONBLOCK so FIFOs cannot hang. They reject short reads/growth but do not
protect against concurrent same-length content changes. Parent-directory
symlinks are not prohibited for INPUT. No hostile/malformed/unknown-origin
nativeLoad experiment is permitted: these guards and CLI limits are NOT a
nativeLoad validation/security claim. The library UUID/export gate is unchanged.

Readback enumerates the full bounded list before comparing expectations,
requires exact root count/order/UUID/CoverType/arrow count, and samples EVERY
coordinate. Dimensions are caller expectations, not independently queried from
native geometry. Each root exercises exported GetInfo capacities0..33 with
fixed33-record buffers and16-byte pre/post guards, exact Vec-bit comparisons,
positive distinct per-root runtime IDs, untouched out-of-capacity records and
type-only clearing of spare entries. Runtime IDs need not be distinct ACROSS
roots, and are not compared with IDs from before serialization. All known
root links are detached before unique owned handles are freed. No output file
is written by check-pack. Only exit0 plus final `verified ... cleanup=ok`
indicates complete success; CLI/library gate failures exit2 and other failures
exit1. Wrong expectations are safe negative checks on VALID synthetic packs;
they are not malformed archive tests.

Build and static analysis (standalone C only):

```sh
clang -std=c11 -Wall -Wextra -Werror "$source" \
  -Wl,-rpath,"$frameworks" -o /private/tmp/capture-native-mask-cover-arrows-readback
clang --analyze -std=c11 -Wall -Wextra -Werror "$source" \
  -o /private/tmp/cover-arrows-readback-analysis.plist
```

## Exported Mutation ABI Proof

The following ORIGINAL arm64 unslid addresses were inspected before invocation,
in `RawDumps/Source/Frameworks/ImageCore/ImageCore_Disassembly.S`. The UUID and
same-image export gate also cover these new exports. These are public exported
functions and the public Point POD, not private C++ object fabrication.

```c
int IC_MaskCoverArrowsDelete(uint32_t input, uint32_t *output, int32_t runtimeID);
int IC_MaskCoverArrowsClear(uint32_t input, uint32_t *output);
int IC_MaskCoverArrowsSetPlacement(uint32_t input, uint32_t *output,
    int32_t runtimeID, Point first, Point second, uint32_t numericMode);
```

- Delete export `0x11da560`: `0x11da578..0x11da580` retains x2/x1/x0 as
  runtimeID/output/input. It calls copyDrawBufToItem at`0x11da5d4`, publishes
  the new handle through output at`0x11da624`, and passes the retained ID to
  CDrawBuf::CoverArrowsDelete at`0x11da70c..0x11da714`. Return status is w0.
- Clear export `0x11da2f0`: x1/x0 are output/input at`0x11da308..0x11da30c`.
  It calls copyDrawBufToItem at`0x11da360`, writes the output at`0x11da3b0`,
  then calls CoverSetArrows(receiver, 0, NULL) at`0x11da494..0x11da4a0`.
  On success it additionally clears/releases the zone-map pointer at
  `0x11da4e0..0x11da50c`. No ID or geometry argument is accepted.
- Placement export `0x11da9e8`: `0x11daa0c..0x11daa28` retains x3 as mode,
  s0..s3 as first.x/first.y/second.x/second.y, x2 as ID, x1 as output and x0 as
  input. It creates a copied item at`0x11daa7c`, publishes its handle
  at`0x11daacc`, and forwards ID/points/mode into CDrawBuf at
  `0x11dabc0..0x11dabdc`. The exact point-pair HFA ABI matches Insert.

All three are copy-returning operations. A nonzero returned handle may already
exist before a later native error; cleanup retains unique owned outputs even
on failure. Native operations receive a positive real runtimeID obtained via
GetInfo at the requested ordinal, NEVER the ordinal itself or a persisted ID.

### Exact Raw Effects

Delete implementation `0x1260104`: matching searches record+8 runtimeID at
`0x1260160..0x12601e0`. In the no-zone-map synthetic case, it memmoves remaining
28-byte PODs down one slot and shortens the vector at`0x12601ec..0x1260214`.
Survivor order, numeric types, point bits, options and runtime IDs are preserved.
The populated-zone-map branch at`0x1260174..0x12601b0` calls RemoveZone; it is
NOT exercised and establishes no rendered/raw-pixel claim for real repair data.

Clear's CoverSetArrows implementation `0x125ea74` handles count0 at`0x125eb98`;
`0x125ec24..0x125ec28` sets vector end to begin. Nonempty-to-empty changes
invalidate cover-analysis data at`0x125eba4..0x125ebc4`. Already-empty clear
short-circuits this invalidation path, but the export still clears its zone map.

Placement implementation `0x12604ec` searches runtimeID at
`0x1260534..0x12605a0`. It stores both point pairs UNCHANGED at
`0x126054c..0x1260550`, then ORs selected options with0x10 at
`0x1260554..0x126055c`. There is no point normalization or source/destination
swap. `0x1260560` compares numeric mode with1:

| Mode | Selected Record Options | Every Other Record Options |
| --- | --- | --- |
| 0 | `(old | 0x10) & ~0x04` | `old & ~0x04` |
| 1 | `(old | 0x10) & ~0x04` | `old | 0x04` |
| 2 | `(old | 0x10) & ~0x04` | `old & ~0x04` |

Mode1's scalar bit insertion is at`0x1260694..0x12606b0`; its >=4-record
unrolled path is at`0x1260608..0x1260674`. Non1 clears bit2 at
`0x1260744..0x1260754` and in the corresponding unrolled loop. Thus0 and2
have equal observed raw effects; no UI meaning or semantic enum labels are
deduced. ONLY bounded numeric0/1/2 are exposed. All other option bits and
all other records' point/type/ID fields remain unchanged.

Delete `0x1260258..0x1260278` and placement `0x1260758..0x1260778` advance the
cache revision and clear/release the shared cover-analysis data pointer. The
associated native log string is "CDrawBuf::MaskChanged: dropped cover data".
This is STATIC cacheData invalidation evidence, not a populated Data runtime
test. All fixtures deliberately lack Cover/Data and analysis setters are not
called. Source/destination application semantics and actual repair pixels
remain outside this proof. No detached primitive ownership is invented here.

### Mutation CLI

```sh
"$tool" "$imagecore" mutate-pack PACK /private/tmp/OUT WIDTH HEIGHT \
  ROOT ARROW OP \
  UUID coverType pixel VecHexCSV [UUID coverType pixel VecHexCSV ...]
```

OP is exactly one of `delete`, `clear`, `place0`, `place1`, `place2`, `source0`,
`source1`, `source2`. The repeated groups describe the complete INPUT pack
exactly as check-pack does. ROOT and
ARROW are zero-based ordinals. Clear requires ARROW0, including empty roots;
other operations require an existing arrow. The `placeN` operations use
deliberately asymmetric fixed points `(0.0625,0.9375)` then `(0.8125,0.1875)`; arbitrary
coordinate parsing and coordinate-space interpretation are intentionally absent.
The `sourceN` operations use the same fixed source `(0.0625,0.9375)` but forward
the selected existing destination's EXACT Float32 storage, with numeric mode N.
Their option-bit effects are identical to `placeN`, not option preservation.
Caller provenance requirements are identical to check-pack and additionally
require synthetic roots with no populated Cover/Data/zone analysis.

Output is ONLY the selected root's new owned native copy, NOT a replacement
for the entire input pack. Native Save64 remaps its owning Hdr index to0. The
original source pack is native-saved before/after and required byte-identical;
selected source and destination are separately checked by getters/every-pixel
sampling. Survivor/source runtime IDs must remain equal within that live
process, but freshly reloaded IDs are checked only for positivity/distinctness.
The destination's own native save is structurally inspected for exact Hdr/Vec
order/bytes (including option bits), reloaded and required save/load/save
byte-identical. When CoverType0 loses its final arrow, native save omits Cover;
nonzero CoverType with zero arrows retains an explicit Hdr/count0.

Only exclusive fresh files under literal `/private/tmp/` with nonsymlink
parents may be created. The empty exclusive file is reserved before mutation;
bytes are written only after comparisons. Cleanup failures force nonzero
status; as with generate, publication is non-atomic and
assumes no concurrent replacement of the fresh output basename. The final
`verified mode=mutate-pack ... cleanup=ok` reports complete source-pack readback
and successful mutation output cleanup. Root lines describe the INPUT pack.

## Extension Verification

Artifacts are under `/private/tmp/capture-cover-arrows-readback-work/`.
The stable binary remains `/private/tmp/capture-native-mask-cover-arrows-readback`.
Standalone clang17 compilation and static analysis use
`-std=c11 -Wall -Wextra -Werror`; the analysis plist has zero diagnostics.

Readback `checks.json` records268 passing process checks: all183 original
arrow fixtures; every native root count1..32; five known valid synthetic
Cover wrappers of the genuine65x70 partial-tile pattern; a new32-root pack
created ONLY through proven native exports; expectation and CLI/file-guard
negatives. No intentionally malformed archive reaches nativeLoad. The native
fixture has arrow counts0..30 and32, mixed numeric types0/1/2 and float storage
including signed zero, both infinities, quiet/signaling NaN payloads and
subnormals. GetInfo preserves their exact serialized bits. Deleting from its
32-arrow root additionally verifies31 arrows. Parent independently reports
13 Swift/native oracle cases including raw mixed words and partial Map/Blk.

`mutations-verified/mutation-checks.json` records1262 passing process checks
for631 mutation outputs plus separate readback. The matrix covers all five
operations, CoverTypes0/1/2/101/102, counts1/3, numeric arrow types0/1/2,
both3x2/65x70 grids and both empty/filled native raw masks. Additional cases
select roots0/1/3/15/31 from the32-root special-float pack, including full32
arrows and scalar/unrolled option-bit paths; clear already-empty roots,
including genuine65x70 pattern Map/Blk; and chain placement1 -> placement2 ->
delete-middle -> placement0 -> clear on native-produced nonzero option words.
Each source archive remains byte-identical. An independent structural
inspector compares exact raw Map subtrees and all non-Cover/non-UserInfo root
metadata before/after every output; all are unchanged. This is raw mask and
metadata preservation, NOT original repair pixel parity or appRender support.

The initial mutation harness completed627 valid outputs before rejecting its
own erroneous inherited constant-pixel expectation in a chained case; the
corrected complete rerun above passed. This was an expectation failure on a
valid native save, not a native loader or implementation failure.

Final source-path build at the stable binary path replays all268 readback
checks successfully (`final-readback/checks.json`). An additional33 final
regression checks pass (`final-smokes/checks.json`), covering all original
documented generator hashes, all mutation operation tokens, strict selector/
mode/output-path negatives, exclusive-file and output-symlink refusal, and
direct native readback of mutation outputs. The final static-analysis plist
`/private/tmp/cover-arrows-readback-analysis.plist` contains no diagnostics;
`git diff --check` reports no whitespace issues for the two scoped files.
No Swift/package/test/git writes/builds or commits were performed by this
sidecar. Every generated artifact is under `/private/tmp`.

## Bounded Source-Only Extension

### Original Wrapper Evidence

Inspected BEFORE editing/invocation in
`RawDumps/Source/Frameworks/ImageProcessing/ImageProcessing_Disassembly.S`:
`-[LocalAdjustmentMask maskByUpdatingArrowWithID:sourcePoint:placementMode:error:]`
starts at original unslid `0x6c60`. It preserves the supplied ID at `0x6c8c`,
resolves it via `repairArrowWithID:` at `0x6c94`, and branches to the nil result
path if absent at `0x6c98`. `0x6c9c/0x6ca0` convert the supplied Double source
components to Float. `0x6ca4` loads the EXISTING selected destination components
from returned POD+0x14 into s10/s11; there is no destination conversion or point
arithmetic. `0x6cd8..0x6ce4` forward the new source in s0/s1 and that destination
in s2/s3, with the retained ID/mode, to
`setRepairArrowPlacement:source:destination:placementMode:handle:error:` at
`0x6cf4`. The helper starts at `0xa6f4` and forwards ID, both Float pairs and
numeric mode at `0xa744..0xa760` to exported `IC_MaskCoverArrowsSetPlacement`.
Its exported ABI and exact option writes are independently proven above in
the ORIGINAL ImageCore disassembly (`0x11da9e8`, `0x126054c..0x1260560`).

This bounded oracle calls ONLY that proven native export. It does NOT
dynamically invoke the Objective-C wrapper, create Objective-C mask/helper
objects, or establish wrapper lifetime/error behavior. The fixed source
components are exactly representable as both Double and Float; this does not
test arbitrary Double-to-Float conversion. No coordinate convention, endpoint
transformation, renderer behavior or semantic placement-mode name is guessed.

### Byte Contract

`source0/source1/source2` require an existing selected ordinal and resolve its
positive live runtimeID through GetInfo, exactly as `place0/place1/place2` do.
They copy the selected existing second Point with `memcpy` into the native HFA
argument and into the expected POD; no arithmetic/classification/cast evaluates
its components. Only the selected first Point changes to the fixed source.
Every destination pair, all other first Points, record types/order and live
runtimeIDs remain unchanged. Selected options become `(old | 0x10) & ~0x04`;
mode1 sets bit0x04 on other records, while modes0/2 clear it. All unrelated
option bits remain unchanged. Existing byte comparisons cover GetInfo, every
serialized Vec, source-pack before/after equality and output save/load/save.
No additional export, archive format, numeric input, loader entry point or
relaxation of CLI/file/count/UUID gates is introduced. Existing operation
tokens and generator outputs remain unchanged.

### Source Extension Verification

Final standalone binary:
`/private/tmp/capture-native-mask-cover-arrows-source-reference`.
Fresh artifacts, native fixture generator, independent structural inspection
driver, process stdout/stderr, exact mutation hashes and summary:
`/private/tmp/capture-cover-arrows-source-verified.HC4URe/` (`verify.py`,
`native-fixtures.c`, `checks.json`, `mutations.json`, `summary.json`,
`verification.log`). The temporary driver reuses only the prior read-only XCon
inspector at `/private/tmp/capture-cover-sidecar/inspect.py`. It never rewrites
archive bytes: all input fixtures are freshly generated by proven native
exports and successful native Save64. No malformed input reaches nativeLoad.

All166 process checks pass, including72 mutation outputs and separate readback
of every output:54 `sourceN` outputs and18 old delete/clear/place outputs.
The matrix includes every existing arrow in the three freshly regenerated
documented one/three/zero fixtures, both3x2 and65x70 geometries, empty/filled
raw masks, CoverType0 retaining arrows, all three source modes, and a fresh
native32-root fixture with ordered mixed numeric arrow types and32 arrows in
the last root. Source-only selection in roots3/15/31 and first/middle/last
ordinals exercises scalar/unrolled option paths. A chain of place1, delete,
source0, source1, source2 also exercises nonzero options and a gap in live IDs.
The three original generator SHA-256 hashes above are unchanged.

Selected existing destination storage was verified EXACTLY across native HFA
forwarding, GetInfo and save/load/save for positive/negative zero, both
infinities, subnormals, quiet NaN payload `0x7fc12345` and signaling NaN payload
`0x7f812345`, including a selected destination containing BOTH NaNs. Signaling
NaNs did not become quiet NaNs; negative zero did not become positive zero.
These are storage-preservation results on valid metadata-only native fixtures,
not usable render coordinates or arbitrary floating-point arithmetic claims.
All source-pack saves remain byte-identical. Independent inspection confirms
all Map subtrees and non-Cover/non-UserInfo root metadata remain unchanged;
UUID, raw pixels, exact Vecs, single-root ownership remapping and runtimeID
rules are additionally checked by the oracle/readback. Invalid source tokens,
empty/out-of-range selectors, dimensions and output-path guards remain rejected;
exclusive existing-output refusal preserves its bytes.

Build and static analysis both pass `-std=c11 -Wall -Wextra -Werror`:

```sh
repo=/Users/ismaelsebbane/dev/lab/apps/capture-uncompile
frameworks="$repo/Capture One.app/Contents/Frameworks"
source="$repo/src/Tools/NativeMaskReference/cover-arrows.c"
tool=/private/tmp/capture-native-mask-cover-arrows-source-reference
clang -std=c11 -Wall -Wextra -Werror "$source" \
  -Wl,-rpath,"$frameworks" -o "$tool"
clang --analyze -std=c11 -Wall -Wextra -Werror "$source" \
  -o /private/tmp/cover-arrows-source-analysis.plist
```

`/private/tmp/cover-arrows-source-analysis.plist` has zero diagnostics. Native
initialization again aborts inside the sandbox's restricted system-configuration
access; successful native runs used approved escalation, not fabricated globals
or GUI startup. An initial temporary-driver run completed all72 outputs but
failed its own incorrectly indexed exclusive-output negative check; corrected
argument indices and a fresh-directory full rerun produced the166 passing
checks above. Neither issue required an oracle change. No Swift/package/test
or git writes/builds/commits, network operations or private-document access
were performed by this extension. Repository edits remain ONLY this notes
file and `cover-arrows.c`; all standalone artifacts are under `/private/tmp`.
