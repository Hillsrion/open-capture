# Original ImageCore Geometry Oracle

## Result And Scope

The original public `IC_Raw2Canvas` / `IC_Canvas2Raw` ABI is callable with a
bounded, caller-owned `IC_ProcessSettings` POD. No private C++ object is created
by this tool. The settings size, field offsets, initializer, and null-resource
ownership state were established before the first ImageCore call.

`geometry.c` measures only fixed synthetic geometry and centered crop limits. It does not use the
reconstructed renderer, `ICGeometryMapping`, a photograph, a raw-file processor,
session/database state, application GUI, or user documents. It does not modify
Swift, package configuration, tests, existing oracle sources, or git state.

This is a geometry foundation, NOT evidence of whole lens-correction parity,
raw-image pixel parity, repair synthesis parity, or end-to-end viewer hit parity.
The parent task owns source-point backend implementation and UI hit/mode proof.

## Original Image Identity

Addresses below are unslid arm64 image-relative addresses, not x86_64 addresses.
The inspected binary is:

```text
Capture One.app/Contents/Frameworks/ImageCore.framework/Versions/A/ImageCore
LC_UUID DFACE8CC-189A-3559-BF5B-A7A652FFCBBB
fat-file SHA-256
6a07fa6d596384d37dd3e0c9251181bbbfd6629f4132cb18fc33c68ce0d01051
```

The loaded image must have that UUID and arm64 CPU type. All resolved exports
must have the same `dladdr` image base AND the exact inspected offsets:

| Export | Offset |
| --- | --- |
| `IC_StaticInit` | `0x11bac24` |
| `IC_GetDefaultProcessSettings` | `0x11bcb94` |
| `IC_CanvasSize` | `0x11d0308` |
| `IC_Raw2Canvas` | `0x11d08a0` |
| `IC_Canvas2Raw` | `0x11d09e4` |
| `IC_LimitCropSize` (crop-limit mode only) | `0x11d0b28` |

No private function is resolved or called. As in the existing reference tools,
UUID checks happen after `dlopen`, but before any explicit `IC_*` call. This is
not a security boundary for loading arbitrary libraries with constructors; use
only the inspected original or a trusted generated rejection fixture.

Selected disassembly instruction bytes were independently compared with the
arm64 slice in each original Mach-O: 756 ImageCore, 96 AppCoreShared, and 65
ImageProcessing instructions matched. This covered the settings initializer,
coordinate wrappers/implementations, resampler settings reader, original viewer
bridge, and original allocation/ownership callers, not merely symbol names.

## Public POD Layout Proof

The full named Objective-C encoding is present in the original ImageProcessing
binary and in
`RawDumps/Headers/Frameworks/ImageProcessing/ImageProcessing_ObjC_Structure.txt:2675`.
It starts `{IC_ProcessSettings="captureX0"i...` and includes named nested fields.
The 8,336-byte encoding was matched byte-for-byte with the original arm64 binary.

```text
ImageProcessing arm64 UUID 0B2811A9-BD3B-3016-B81F-E3A66078ED73
named encoding SHA-256
e8a95b9fc3bc27167f4bf74125d4a09d172a41b3b8285ba2071ca3f8c51b4aa5
```

A parser applied ordinary arm64 C scalar/array/aggregate alignment to the entire
encoding. Independently, C declarations were generated from the same original
encoding and compiled with Clang: `sizeof=0x12af0` (76,528), `_Alignof=8`.
Original ImageProcessing at `0x84e4..0x84f0` uses `calloc(1, 0x12af0)` and then
gets default settings at `0x8500..0x8508`; failure frees that allocation at
`0x8510..0x8514`. Copies at `0xc6cc..0xc6dc` also use exactly `0x12af0` bytes.
These independently corroborate the encoding-derived size; it is not a guessed
large allocation or a maximum observed field offset.

Fields used or validated by this oracle:

| Public field | Absolute offset | Type/size |
| --- | --- | --- |
| `captureX0`, `captureX1`, `captureY0`, `captureY1` | `0, 4, 8, 0xc` | signed int32 each |
| `overlays[i].imageReference` | `0x10 + i*32`, i=0..15 | pointer, 8 |
| `imageProcessSettings` | `0xebb4` | nested POD, `0x2af0` |
| `rawWidth`, `rawHeight` | `0xebb4`, `0xebb8` | signed int32 each |
| `rawPixelWidth`, `rawPixelHeight` | `0xebbc`, `0xebc0` | float32 each |
| `cropRotation` | `0xebc4` | float32, degrees |
| `cropFlip` | `0xebc8` | signed int32 |
| `geometryKeystone` | `0xebd8` | six float32 + uint32 flags, `0x1c` |
| `geometryCanvasClipping` | `0xebf4` | signed int32 |
| `lensOpticCenter` | `0xfd14` | int32 + two float32 |
| `lensGeometricAberration` | `0x10140` | POD; first 12 bytes enable/amount/count |
| `colorFilmCurveRef` | `0x11aa8` | pointer, 8 |
| `cropIsRelative` | `0x12acc` | signed int32 |
| `cropCenterX`, `cropCenterY` | `0x12ad0`, `0x12ad4` | float32 each |
| `cropWidth`, `cropHeight` | `0x12ad8`, `0x12adc` | float32 each |
| `cropScale`, `cropScaleView` | `0x12ae0`, `0x12ae4` | float32 each |
| `verificationNumber` | `0x12ae8` | signed int32; followed by 4-byte tail padding |

The C tool uses aligned byte storage for this proven public POD and `memcpy` for
field access. Its incomplete public struct tag is only a pointer type. It does
NOT define, allocate, or pretend to initialize `IC_ProcessSettingsEx`,
`CImgCore`, `CResampler`, `VariantGeometryTransformer`, or a private vtable.

## Initializer And Ownership Proof

`IC_GetDefaultProcessSettings` at `0x11bcb94` preserves its sole pointer argument
from `x0` into `x19` at `0x11bcba4`. After checking ImageCore global state, it
passes this same pointer in `x0` at `0x11bcbe0` to
`CDefaultProcessSettings::GetForReducedSettings(IC_ProcessSettings*)`
(`0x10d3050`). This is not a C++ instance-method `this` ABI and not a hidden
aggregate result in `x8`. The exported return is integer status in `w0`: success
0, missing global state 5, null POD pointer 4. The tool calls only the export.

The initializer at `0x10d3094..0x10d309c` explicitly zeroes `0x12af0` bytes
starting at the caller's pointer. Its remaining stores and nested `bzero` calls
stay inside that interval. For example, the final verification store at
`0x10d32ac` targets `0xf224 + 0x38c4 = 0x12ae8`, width 4. Its calls are only
`bzero`; there is no allocation, resource acquisition, settings-pointer escape,
or call to a private constructor/destructor on caller memory.

Defaults are not synonymous with all-zero geometry: the original explicitly
sets keystone amount to 100 and canvas clipping to 1. The oracle validates
zero tilts/skew/focal length/aspect/flags, amount 100, clipping 1, and zero lens
geometry enable/amount/count. An initial conservative zero-default assertion
stopped before any coordinate call; it was corrected against those original
stores, not bypassed.

All overlay reference pointers and the film-curve pointer remain null and are
checked after initialization. Original `ICProcessSettings` copying retains a
NONNULL `colorFilmCurveRef` at `0xc6e0..0xc6f0`; its deallocator at
`0xc778..0xc788` releases it only if nonnull. No such resource exists in this
default-only path. Mask handles are initialized to zero and never created.
Consequently these default POD buffers need only their caller-owned memory
released. This conclusion must NOT be generalized to settings populated by a
real image, a film-curve setter, or a mask/lens resource owner.

The geometry implementations build and destroy their own internal resampler on
their own stack. In the inspected default-lens path the public settings reader
at `0x159bd38..0x159bf9c` consumes bounded scalar/nested POD fields, not external
settings-owned objects. It reads raw dimensions, pixel dimensions, capture
bounds, optic center, scale, flip, rotation, keystone and lens geometry. The
latter has count/enable zero; its disabled path does not read a spline array.
The tool never constructs the resampler itself.

## Coordinate Calling Convention And Mutation

The caller-compatible C ABI is:

```c
typedef struct { float x, y; } Point;
int IC_GetDefaultProcessSettings(IC_ProcessSettings *settings);
int IC_Raw2Canvas(IC_ProcessSettings *settings, int32_t width, int32_t height,
                  Point input, Point *output);
int IC_Canvas2Raw(IC_ProcessSettings *settings, int32_t width, int32_t height,
                  Point input, Point *output);
/* IC_SizeF is two floats in caller-owned memory; identical storage to Point. */
int IC_CanvasSize(IC_ProcessSettings *settings, int32_t width, int32_t height,
                  Point *size);
```

For mapping, `x0=settings`, `w1=width`, `w2=height`, `s0/s1=input` (two-float
HFA by value), `x3=output`, and `w0=status`. Wrapper saves at
`0x11d08b8..0x11d08d8` / `0x11d09fc..0x11d0a1c` establish these register roles.
Original AppCoreShared `0x26d5b4..0x26d5c4` independently supplies those arguments.
The internal functions receive count 1 and an address of the wrapper's saved
8-byte point. They store exactly two float32 output coordinates.

At `0x11d0900..0x11d0918` and `0x11d0a44..0x11d0a5c`, the wrappers overwrite
`settings[0xebb4,0xebbc)` with width/height if width > 0 OR height >= 1. Do not
declare caller settings immutable when supplying positive dimensions. The
oracle separately verifies this exact eight-byte mutation for both mappings
and CanvasSize, starting with deliberately different stored dimensions 7x9.
No other settings byte changes.

All measurement calls instead use stored valid dimensions and arguments 0,0.
Both guards then skip that store. The ENTIRE settings allocation is physically
read-only with `mprotect` throughout size/mapping calls and is compared with its
snapshot afterward. Input points are const caller values passed by value, not
an array the original could mutate through a supplied pointer.

CanvasSize uses `x3` for an 8-byte `IC_SizeF` output, confirmed by original
`GetCanvasSize` stores at `0x10fb654..0x10fb694`, not a double or integer size.

## Original Viewer Bridge

Original AppCoreShared arm64 UUID:
`BD12B10A-75D6-338C-A00F-A788D615B599`.

The original Objective-C method metadata identifies
`-[VariantGeometryTransformer rawPointFromCanvasPoint:shouldFlip:]` at
`0x26d550`, encoding `{CGPoint=dd}36@0:8{CGPoint=dd}16B32`.

1. At `0x26d5b0`, it calls
   `absoluteImageCoreCanvasPointFromCanvasPoint:` (`0x26da6c`).
2. That helper at `0x26da80..0x26da88` converts UI canvas `(x,y)` into float32
   `(x, canvasRect.height-y)` BEFORE Canvas2Raw. No width/height normalization,
   crop subtraction, or raw-Y flip occurs in that helper.
3. At `0x26d5c4`, it calls `IC_Canvas2Raw` with raw dimensions and its POD.
4. With `shouldFlip:false`, branch `0x26d5f4 -> 0x26d604` merely widens output
   floats to doubles and returns raw pixel coordinates. It does not divide by
   raw dimensions and does not apply a second Y flip.
5. With `shouldFlip:true`, it instead calls
   `rawPointForAbsoluteImageCoreRawPoint:` (`0x26dafc`), whose
   `0x26db10..0x26db18` computes `rawHeight-nativeRawY`.

The reverse helper `canvasPointFromAbsoluteImageCoreCanvasPoint:` at
`0x26da9c..0x26dac8` similarly converts native canvas Y to UI Y using canvas
height. `canvasPointFromRawPoint:shouldFlip:false` supplies raw floats directly
at `0x26d364..0x26d37c`, then calls that canvas helper at `0x26d3b0`.

Reproducing JUST this bridge with measured identity settings gives:

```text
UI canvas input         (128,144)
native canvas input     (128,336)  [canvas height 480]
Canvas2Raw output       (128,336)
raw shouldFlip:false    (128,336)  [pixel units, unchanged]
```

The helper reproduction is explicitly labeled in the output. No original GUI
method was invoked. These observations do not prove any particular tool's hit
dispatch, image fitting, display-crop translation, zoom, pan, or renderer
adapter. In particular, a top-left normalized current-renderer mapping is not
an oracle for this original raw-pixel contract.

## Measured Synthetic Coordinates

All main cases set public raw pixel width/height to 1 and preserve the exported
default keystone/lens state. Width/height below are full coordinate extents,
NOT last pixel indices `(W-1,H-1)`. The identity 3x2 and 65x70 cases also return
their exact input coordinates and matching canvas dimensions.

For raw size 640x480 and raw input `(128,144)`:

| Settings change | Native canvas size | Raw2Canvas result |
| --- | --- | --- |
| Identity | `(640,480)` | `(128,144)` |
| Stored absolute crop: center `(256,288)`, size `(320,240)` | `(640,480)` | `(128,144)` |
| Stored relative crop: center `(.4,.6)`, size `(.5,.5)` | `(640,480)` | `(128,144)` |
| Capture bounds: x=80..560, y=60..420 | `(640,480)` | `(128,144)` |
| `cropScale=.5`, `cropScaleView=1` | `(640,480)` | `(128,144)` |
| Rotation +90 degrees | `(480,640)` | `(336,128)` |
| Rotation -90 degrees | `(480,640)` | `(144,512)` |
| Rotation 180 degrees | `(640,480)` | `(512,336)` |
| Rotation 270 degrees | `(480,640)` | `(144,512)` |
| Rotation 17.5 degrees | `(754.717651,650.235840)` | `(223.112915,175.825577)` |
| Flip 1 | `(640,480)` | `(512,144)` |
| Flip 2 | `(640,480)` | `(128,336)` |
| Rotation +90, flip 1 | `(480,640)` | `(144,128)` |
| Rotation +90, flip 2 | `(480,640)` | `(336,512)` |

For these settings the quarter-turn/flip measurements agree, within float32
error, with +90 `(H-y,x)`, -90 `(y,W-x)`, 180 `(W-x,H-y)`, flip 1
`(W-x,y)` and flip 2 `(x,H-y)`. Combined measurements distinguish reflection in
the rotated canvas axes from blindly applying a raw-axis flip first. The tool
does not snap small errors: e.g. rotating `(0,0)` by 270 produces
`(0.00000344620184,640)`, not bit-exact `(0,640)`.

Stored crop center/size, the capture-window control, and the half-scale control
did NOT change the measured identity native canvas coordinates or canvas size.
The public resampler reader does not consume stored crop center/size here.
Do not invent an affine crop-to-viewport mapping from these controls. This
result does not say that the original viewer ignores display crop, or that
capture bounds/scale cannot affect other geometry or rendering paths.

Each case also independently calls Canvas2Raw at nine native canvas inputs,
including edges, rather than testing only Raw2Canvas-generated coordinates.
For example, +90 maps native canvas `(300,240)` to raw `(240,180)`; identity
maps `(400,180)` to raw `(400,180)`; flip 1 maps `(400,180)` to `(240,180)`.
There is no [0,1] clamp: identity outside points `(-1,-2)` and `(641,482)` pass
through unchanged.

## Isolation And Verification

The tool follows the existing StaticInit reference safety pattern: it checks
all exports first, calls the unmodified exported initializer, and leaves the
library loaded through process exit because its globals own native state.
There are no binary patches, fabricated globals, private offsets used as call
targets, image processor handles, preferences edits, or GUI actions.

Each run has a fresh `/private/tmp/capture-geometry-run.*` directory, isolated
HOME/CFFIXED_USER_HOME/TMPDIR/cache, zero core-dump limit, 30-second CPU limit,
and 60-second wall alarm. Successful runs additionally used an explicit OS
sandbox denying network access, reads under `/Users` except the original
framework directory, and writes outside `/private/tmp` (apart from `/dev/null`).
The standard app execution sandbox produced the previously documented C2PA
`system-configuration-0.5.1` NULL-object abort in StaticInit. Successful calls
used approved execution outside that outer sandbox, but INSIDE the restrictive
profile; no unrestricted network/user-document run was substituted.

POD and output buffers each have inaccessible pages on both sides. Two complete
passes place the exact logical beginning, then the exact logical end, against
a guard page. The opposite side's page-rounding slack has checked canaries.
This combines exact-edge read/write fault coverage across placements with
logical-buffer overwrite checks; it does not claim both logical edges can
simultaneously be page boundaries for a non-page-multiple POD. Both original
default initializations start with different poison bytes and yield identical
complete PODs, including padding, without damaging canaries.

Final validation:

- Warning-clean standalone C11 compile: `-Wall -Wextra -Werror`.
- Clang static analysis: empty diagnostics.
- 16 fixed cases x 2 exact-edge placements; all statuses zero.
- 288 raw/forward/inverse samples plus 288 independent Canvas2Raw samples.
- 32 viewer-bridge samples, each with a native reverse check.
- Maximum raw round-trip error: `0.000011060044` pixels, below enforced 0.001.
- 270 independent analytic identity/quarter-turn/flip/control comparisons pass
  within 0.00002 canvas pixels; arbitrary-angle outputs remain actual readings.
- All 177 records per guard placement match after removing the placement label.
- Two fresh native processes produce byte-identical 355-line NDJSON output.
- Bad CLI, missing library, and generated wrong-UUID dylib reject. The latter's
  StaticInit body calls `abort`; it was not called (normal exit 1, UUID message).

All generated binaries, temporary source helpers, outputs, and analysis are in:

```text
/private/tmp/capture-geometry.onTdjt/
  coordinates.ndjson
  repeat.ndjson
  coordinates.stderr
  repeat.stderr
  abi-proof.c
  abi-layout.txt
  analysis.plist
  oracle.sb
  manifest.json
```

Coordinate-output SHA-256 (both fresh runs):
`6def8f47858b6a5771f06e9c8214452b67c5ea9b71a1661bb4a7872844bc7a73`.
Source SHA-256:
`2d489575a51e19ab263daed97e313d3576fe3bcbde7f06de6825077c20675bd4`.

Parent independently compiled/analyzed the committed source and reproduced all
355 records with the exact coordinate hash above. `geometry-golden.ndjson`
freezes that original output in the repository (both guard placements, settings
mutation audits and point samples); it is not generated by ICGeometryMapping.
The standalone tool is not yet a Swift test reference or production dependency.
The portable `geometry.sb` profile below retains the original restricted
framework-only user-directory read exception without embedding a private
absolute developer path. Its parent reproduction matches the same output hash.

Standalone reproduction, with outputs outside the repository:

```sh
repo=/Users/ismaelsebbane/dev/lab/apps/capture-uncompile
frameworks="$repo/Capture One.app/Contents/Frameworks"
out=$(mktemp -d /private/tmp/capture-geometry-repro.XXXXXX)
xcrun clang -std=c11 -Wall -Wextra -Werror \
  "$repo/src/Tools/NativeMaskReference/geometry.c" \
  -Wl,-rpath,"$frameworks" -o "$out/geometry"
xcrun clang --analyze -std=c11 -Wall -Wextra -Werror \
  "$repo/src/Tools/NativeMaskReference/geometry.c" -o "$out/analysis.plist"
/usr/bin/sandbox-exec -D FRAMEWORKS="$frameworks" \
  -f "$repo/src/Tools/NativeMaskReference/geometry.sb" \
  "$out/geometry" "$frameworks/ImageCore.framework/Versions/A/ImageCore" \
  > "$out/coordinates.ndjson" 2> "$out/native.stderr"
```

Supply the exact original framework directory as FRAMEWORKS, never a broader
user/home/repository directory. An outer execution sandbox may still require
approval for StaticInit, as it does for the existing tools.

## Still Unproven

No ABI/layout blocker remains for these default-only synthetic calls. The
following are deliberately outside the proof: real-image resource ownership,
lens distortion models, keystone adjustments, non-unit raw pixel aspect, crop
to displayed-viewport composition, multiframe/raw-file orientation, renderer
pixel centers/resampling, repair hit dispatch/modes, and actual repair pixels.
Do not promote this result into any of those parity claims.

## Application Translation Follow-Up

Additional original AppCoreShared evidence: `MoveRotateAndFlip` at0x4069a0
gets the rotation value at0x406a08 and stores it directly into
IC_ImageProcessSettings+0x10 at0x406a14, with no sign inversion. Its flip
translation at0x406a70..0x406a80 (also exported separately at0x40698c) retains
numeric1/2 and maps other values to0. The original database reader reads
zrotation at0xc81ec..0xc8214. This is static translation evidence, not a new
dynamic call into ModelCore.

The old reconstructed path read only UI aliases (ZROTATION_ANGLE,
ZFLIP_HORIZONTAL/ZFLIP_VERTICAL and ZCROP_RECT). That path used clockwise
rotation and raw-axis reflection before rotation. It remains the compatibility
path for variants with no original geometry values.

### Rotation Arithmetic Recovered

Original ImageCore `0x159be6c..0x159be88` reads the Float32 cropRotation,
widens it to Double, assembles `0x3f91df46a1fae711` with mov/movk, and
multiplies in Double. The alternate settings reader does the same at
`0x159c0c8..0x159c0e4`. This is exactly the Double literal `0.0174532925`,
NOT `Double.pi / 180` and not the one-ULP-higher result of computing
`3.14159265 / 180` at runtime. Native small quarter-turn residuals are real.

An independent arithmetic check against the frozen edge0 records used that
constant, Double sin/cos, rotation of the four full-extent raw corners, minus
the rotated minimum, then reflection in rotated canvas axes. After Float32
conversion, all16 canvas sizes and all144 forward point pairs match exactly.
Undoing those operations directly matches139/144 independent inverse pairs;
the remaining differences are at or near zero (below1e-12 pixels), so native
inverse evaluation order is not yet proven bit-exact.

Follow-up: the original inverse is center-relative, not an inverse of a
corner-origin affine expression. `UpdateGeo` stores center minus half extent
at 0x159c8f0..0x159c908; `canvas2warp` adds that offset, reflects around the
center, and evaluates the inverse rotation at 0x159e4b4..0x159e570.
`warp2raw` adds back the raw optic center at 0x159e61c..0x159e624.
For the frozen default cases that is:

```text
x = flipX ? -(canvasX - canvasWidth / 2) : canvasX - canvasWidth / 2
y = flipY ? -(canvasY - canvasHeight / 2) : canvasY - canvasHeight / 2
rawX = cos * x + sin * y + rawWidth / 2
rawY = cos * y - sin * x + rawHeight / 2
```

Use unrounded Double canvas dimensions in this computation, not the public
Float32 CanvasSize result. The Swift inverse now uses this center-relative
order. Standalone XCTest runs built with `-Onone` and `-O` both match all 288
inverse samples and all 288 forward-then-inverse samples in the frozen
fixture bit-for-bit. Larger dimensions, additional rotation values, and
non-default lens/optic centers are not validated by these samples.

### Reconstructed Document And Renderer

`NativeRawCanvasGeometry` ports the measured default-lens, unit-aspect affine
path without calling the original framework at runtime. Its frozen tests
verify 32 canvas sizes and all 288 forward pairs, 288 independently sampled
inverse pairs, and 288 round trips bit for bit. It exposes the original Float32
point bridge separately from the continuous affine used by Core Image.

The database loader seeds only ZROTATION/ZFLIP/ZCROP from the original
ZCOMBINEDSETTINGS snapshot (AppCoreShared writer 0xced04..0xced54) with
adjustment/default rows as fallback for missing fields. The original live
renderer merges style, adjustment and default layers separately
(0x41beac..0x41bf78); that live recomposition and native SQL writeback for UI
geometry edits are not implemented here.

The ZCROP codec (0x1b82d0/0x1b83dc) stores four semicolon-separated Float32s:
raw center X/Y and canvas width/height. `VariantCanvasGeometry` follows
`canvasCropRect` (0x26cdbc): project the center only and subtract half the
unchanged canvas size in top-left coordinates. The shared renderer and
viewer tools consume the same mapping. A fixture with distinct SQLite layer
rows verifies snapshot selection and crop/rotation/flip together; a Core
Image pixel test verifies orientation order. Unrelated control edits do not
replace the original fields, and changing orientation reprojects an inherited
crop rather than writing its old projection over the raw center.

Native geometry uses un-oriented preview axes; the legacy ImageIO EXIF
transform and cached proxies remain separate. The preview is still not a
proof of full-raw-grid alignment. Crop clipboard application transfers or
clears the native fields and aliases together. For known different image
sizes it uses the source's normalized projection rather than blindly
copying raw pixels; original cross-grid crop transfer still needs evidence.

Original interactive crop limiting/allow-outside, lens correction, perspective,
non-unit pixel aspect, precise crop/resampler pixel behavior and mapping
resized previews onto the original raw grid are still unverified. Core
Image currently clips/rounds the projected crop window. These tests are not
original rendered-pixel or repair-gesture parity.

### Centered Crop Limit Oracle

The original public wrapper at 0x11d0b28 forwards five arguments unchanged
to 0x10fbee4 after checking initialization. Caller registers x0..x4 contain
the existing settings POD pointer, a pointer to a 16-byte Float32 box,
anchor, resize type, and a pointer to a separate 16-byte output box. Return
w0 is status. Input/output are (canvasCenterX, canvasCenterY, width, height)
in bottom-left canvas pixels. No box-pointer null check is assumed. The
callee validates settings/dimensions, constructs its own resampler on the
stack, uses the existing settings reader at 0x159bd38, and writes the output
at 0x10fc07c..0x10fc090. There is no new settings/resource ownership.

The optional `crop-limit` argument to the same executable uses the pinned
sixth export. It runs 14 synthetic cases twice with opposite guard-page
placements, read-only settings and input, and guarded writable output.
Every case uses the anchor/type pair 0,0 from AppCoreShared 0x42d5a8.
Raw2Canvas projects the input center and Canvas2Raw maps the result's
center back, as in original `CalculateConstrainCrop` (0x42d518). The
result never changes the input canvas center; an inverse round trip may
change raw center Float32 bits. No mutating `IC_SetCrop` call is made.

Under default clipping, unit aspect, and no lens/keystone, the limiter
shrinks both dimensions together against the transformed **image footprint**,
not the canvas bounding box. Fitting and exact-bounds inputs are unchanged.
A center on or outside the raw footprint gives zero size. On the identity
100x80 grid, center (20,40), size (80,40) becomes (40.0048828,20.0024414).
At +17.5 degrees, centered (100,80) becomes (75.2136612,60.170929).
The finite search at 0x15a10d0 leaves measurable subpixel differences from
an exact affine intersection and small differences after flips. Do not use
those ideal analytic sizes as exact goldens.

The normal AppCoreShared settings path calls `ConstrainCrop` (0x42d5e8)
with false at 0x41bf1c. It **does not limit a supplied saved crop** whose two
dimensions exceed 1; fallback `GetConstrainedCrop` (0x42d6a4) uses the
limiter for the dictionary crop and selects default/full if either limited
dimension is at most 1. The upgrade caller's true argument is not the
`zcropoutsideimage` preference (reader 0xc81bc, accessor 0xee5d8). The exact
interactive preference routing is still unknown, so this oracle is not
wired into normal saved-crop loading or the current crop controls.

The warning-clean build and Clang analyzer pass. Two restricted native
processes agree byte-for-byte, and the old command still emits the original
355-line geometry fixture unchanged. The new 29-line
`crop-limit-golden.ndjson` SHA-256 is
`95995b7615a8c4d92de056a6682d6d8f6888457540975ee6581ad5f424556fca`.
