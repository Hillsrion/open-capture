# Native Cover Arrow Metadata Oracle

Independent bounded sidecar, not repair rendering or a reconstructed enum.
Source: `src/Tools/NativeMaskReference/cover-arrows.c`. Existing `cover.c` and
`src/Tools/NativeMaskReference/COVER_NOTES.md` are unchanged by this work.
No Swift/package/test/git writes or Swift builds were performed.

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

Only the in-memory bytes just returned by a successful Save64 are ever passed
to Load64. There is no input-file/readback mode. No hostile, malformed,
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
including Cover2-to0 with three retained arrows. The parent's Swift ownership
implementation still handles zero-arrow roots only. See `COVER_ASSET_NOTES.md`;
this new evidence does not silently enable Vec rendering or legacy UI arrows.

- Swift can model the proven raw numeric fields and ordered24-byte Vec records
  independently of runtime ID. It must retain explicit Cover when arrows exist,
  including type0, and validate original owning indices before any remapping.
  This oracle establishes single-root index0; previous Cover notes separately
  establish bounded root index behavior, not new many-root arrow evidence.
- No arrow enum names/roles are reconstructed here. CoverType and arrow type
  are different fields; reconstruction `RepairArrow.ArrowType` values must NOT
  be reused as native semantic evidence. Parent bridge/role research is separate.
- The extra/options word is observed zero only; no nonzero option contract or
  setter ABI is claimed. IDs are ephemeral, not Vec fields or stable identities.
- TODO delete/reorder/placement/type mutations: omitted because a separate
  exported ABI and its ownership/identity semantics were not fully established
  for this bounded task. No private vector edits or internal C++ calls substitute.
- No actual repair/render parity, analysis Data, mixed raster tiles, arbitrary
  enum values, larger arrow vectors, multiple arrow-bearing roots, hostile load
  safety, GUI, preferences, private documents or network were exercised.
