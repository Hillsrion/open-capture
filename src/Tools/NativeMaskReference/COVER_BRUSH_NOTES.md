# Original Cover Brush Coverage

This is raw drawing coverage, not rendered Clone/Heal pixels. The standalone
tool uses a synthetic 128x96 Gray8 mask with one placed Cover-1/arrow-1 and
an existing solid 8x8 rectangle away from the dab. It does not open a photo
or document and does not call private C++ code.

## Caller Contract

- The original Viewer calls BeginPath at0x100f6bb28/0x100f6bf48 and EndPath
  at0x100f6d1d0. ImageCore exports are0x11d625c and0x11d64f4. The direct
  draw-buffer path reads two 32-bit words from the parameters at0x1250b00.
  For brush modes102/103 it resolves the high word as the runtime arrow ID
  (0x1250b18..0x1250ba8), not the ordinal or a persistent ID.
- AppCoreShared `ImageCoreBrushOperation::main` (0x245a80) builds separate
  signed 32-bit X/Y/time arrays and a 16-byte brush per sample.
  0x245ba0..0x245be4 truncates coordinates and scaled timestamps and copies
  the four brush floats without quantizing them. It calls
  `IC_MaskDrawPath(handle, flags, count, brushes, xs, ys, times, &redraw)`
  at0x245c78. The flags are 3 for a new path and 2 for a continued path
  (0x245c44..0x245c50). The export is at0x11d639c.
- The bounded mode-102 oracle uses the placed arrow's real returned ID,
  parameter words [0, ID], one sample at (80,60) with timestamp100, and
  raw brush values [7,50,100,100]. It only establishes the non-deferred
  branch on this mask. It does not infer all four UI units or the full
  parameter contract for modes2..7 and their image/settings dependencies.

## Frozen Observation

Build and isolate as in `GEOMETRY_NOTES.md`; append `cover-brush` after the
framework path. `cover-brush-golden.ndjson` records the entire 17x17
window in row-major SampleInt coordinates. The tool checks every pixel
outside it and verifies the arrow record is unchanged. Begin/Draw/End
return zero with redraw requested. Exactly 101 pixels change: 9 full
coverage and 92 partial. The two ordered guard placements differ by one
coverage level at 16 pixels; two separate isolated processes reproduced
the ordered pair byte-for-byte. The difference comes from the drawing
revision used to seed the per-tile dither, not the guard address.

## Parameter Sweep

`cover-brush-sweep` records 14 cases at each guard placement in
`cover-brush-sweep.ndjson`. Two processes reproduced the full ordered
matrix. Each run starts with the same existing rectangle, checks unchanged
coverage outside a 21x21 window, and checks that the stroke leaves the
arrow record alone. Out-of-image positions in the clipped window are
zero placeholders, not native samples.

- Field 0 changes size: 3, 7, 7.5 and 10 at field 1 = 50 changed 21,
  101, 121 and 213 pixels. The fractional size is not truncated.
- Field 1 changes the falloff: 0 and 100 at size 7 changed 193 and 37
  pixels. The hard profile is not just the soft profile with more opacity.
- Either of fields 2/3 at zero leaves coverage unchanged even though
  redraw is requested. At (25,100), (100,25) and (50,50), the dab center is
  64 instead of 255. The fields are distinct: field 2 sets the Q8 opacity
  target and field 3 scales the truncated deposit with a rounded Q10 gain.
- Time 1000 versus 100 does not change the footprint of this isolated dab.
  Existing full coverage stays full in the overlap case (51 other pixels
  change), and the dab centered at (1,1) is clipped, not translated
  (44 pixels change).

## Single-Stamp Port

- `CDrawBuf::DrawPathStroke` (0x124f024..61c) computes three radii,
  separately truncates each axis's squared distance, and interpolates the
  two adjacent Q10 falloff entries. The falloff is quadratic inside the
  midpoint and cubic outside. The wide path (0x124f7ac..800 and
  0x124f950..99c) writes Q8 coverage to scratch, not directly to Gray8.
- BeginPath saves the drawing revision at0x1250ae4..af8 (the 32-bit
  field at drawBuf+0x14, copied to the path slot at +0xd4). The
  revision counter itself is a SHARED atomic behind the pointer at
  drawBuf+0x18: `CDrawBuf::EndPathAuto` (0x1250c28..c3c) saves the
  old value, `ldaddal`-adds one, and stores old+1 back into
  drawBuf+0x14 - so BeginPath captures the CURRENT counter and each
  committed stroke's EndPath advances it for the next stroke (a
  continuation call's recursion consumes one more; the counter is
  process-wide and not serialized with the Cover). The app mirrors
  it with RetouchEngine's shared counter: `drawingRevision()`
  captured at the stroke's BeginPath analog,
  `advanceDrawingRevision()` at the committed stroke's EndPath
  analog (the repair gesture's finish, the standard brush's
  finishOpenStrokeIfNeeded). EndPath hashes
  that revision with the 64-pixel tile origins (X then Y;
  0x1264ef0..f18 and 0x12664fc..65a8). The Draw branch of
  `BlendDither16` (0x1248364..8418) restores precision to an old partial
  byte, combines the old coverage and the deposit, then dithers when
  returning to Gray8. It advances the two sequences even for zero/full
  pixels, and restarts at each tile's origin with its own seed.
- `cover-brush-blend` starts with a second synthetic panel of 1..254
  coverage centered on each dab. It exercises the existing-byte branch,
  crossing both tile axes at (64,63) and clipping to a corner at (126,94).
  Two independent processes produced the same four reference captures.
- The synthetic runs start at revision 5 and advance by seven per case.
  These values are inferred from the ordered captures with the recovered
  seed formula; they are not wire-format constants. The Swift test
  compares the whole mask against the two single-dab, 28 sweep and four
  partial-overlap captures (including unchanged pixels outside each
  frozen window).

## Sampled Paths

`cover-brush-path` records eight original Gray8 paths. Each has four raw
samples (X, Y, time, and the four brush values). A nonzero `split` sends
that many samples in the first call with flags3 and the rest with flags2.
The scenarios cover short segments, a turn across four base tiles,
changing brush values and a timestamp that moves backwards. Two isolated
processes agree byte-for-byte, and the oracle also checks every pixel
outside the 45x45 window and verifies that the arrow has not changed.
With this exact probe ordering the observed BeginPath revisions are
5, 12, 20, 28, 35, 42, 50 and 58; a continuation call consumes one extra
revision but leaves the current path's captured seed unchanged.

- `CDrawBuf::DrawPath` (0x1252144..21ec, 0x125289c..28cc) initializes
  or restores the previous sample, carried distance and spacing band.
  For the tested mode102 parameter word 0 there is no airbrush clock;
  out-of-order timestamps are still discarded (0x1252270..2294).
- The nominal spacing ratio from 0x1252598..25f4 is
  0.5 - 0.0025 * hardness, with a further quadratic reduction above
  hardness80. Clamp the nominal pixel gap to at least 0.75, then derive
  the 0.98x/1.045x spacing band (0x1252634..2680).
  0x1252794..2824 fits a subdivision to that band: it is not a fixed
  stride or unconditional endpoint stamp. Interpolate all four brush
  values at the fitted fraction, not independently of the coordinates.
- Successive stamps approach each stamp's opacity target in the same
  Q8 scratch. Where existing scratch is already at or above the new
  target the body does nothing; otherwise the stamp affects only the
  difference (0x124f7ac..800). Only when the path ends is the scratch
  blended with the old Gray8 mask. Repeated single-stamp Gray8 blends
  differ from this pipeline.

The Swift path accepts the concatenated samples for this timer-disabled
mode. The same eight paths run as Clone mode103 via `cover-brush-path-clone`:
two independent runs matched, and the Gray8 output is identical to mode102
with the same initial mask and seed. Both dispatch entries use Draw blend
0 (0x124fd98..c4). The Swift rasterizer matches both sets and can publish final coverage
and an explicit Vec atomically on the transaction's frozen source mask,
without allocating an arrow for an unchanged drawing. The original writer
places Map before Cover (0x126e738..0x126e7b4).

The Viewer now submits explicit manual-source Heal and Clone paths, with
tablet pressure affecting size only. Its local stroke revision seeds the
same dither but is not identical to the original process-wide cache-ID
allocator. Still to port: preview rasterization, other brush modes,
native compressed tile allocation, and repair pixel synthesis.

## Airbrush Clock (DECODED and PORTED)

`CDrawBuf::BeginPath` (0x1250b10) stores the 64-bit parameter word pair
at drawBuf+0xdc: the LOW 32-bit word is the airbrush rate (the dab
period in the timestamps' unit) and the high word is the runtime arrow
ID. A rate >= 1 makes DrawPath REQUIRE the times array
("timing not provided for airbrush", 0x12520c4) and arms a clock:

- The period is `f32(max(rate, 0))` (0x1252138..40). The clock starts at
  the first sample's timestamp; after every dab the clock advances to
  the dab's time and the next dab is due at `clock + period`
  (0x1252560..2688).
- A sample emits a dab when the movement spacing is satisfied OR the
  clock's dab is due within the sample's timestamp
  (`rate > 0 && clock < due && due <= time[i]`, 0x12524e8..250c). When
  neither holds the sample still ends with the carried segment advanced
  (0x125223c) - only stale samples (timestamp below the clock) are
  discarded outright.
- When the clock's dab is due, the dab's fraction is the smaller of the
  fitted subdivision and the due-time fraction
  `(due - clock)/(time[i] - clock)` (0x1252560..257c). A stationary hold
  therefore dabs once per period at the sample position (the fit is 1
  and the clock lands on the sample), a slow move dabs at the due-time
  positions, and a fast move keeps the spacing band (the fit is
  smaller). The probes pin all three regimes: the frozen
  `cover-brush-airbrush` cases hold-rate25/60/0 (4/2/1 dabs),
  slow-move-rate25/0 (4/2), fast-move-rate25 (12 dabs at the 2.73px
  upper band) and slow-clock-move (37 dabs at the 25/300 time fraction).
- The deposit law per dab is UNCHANGED (the dab record carries no
  timestamp): the build-up while holding comes from repeated dabs
  approaching the falloff-scaled opacity target with the flow gain.

The port: `NativeCoverBrushStroke.deposits(for:rate:...)` /
`applying(..., rate:)`; rate 0 keeps the movement-only law, so all
existing call sites are unchanged.

## The rate's app-side source (decoded)

The Viewer passes the rate through the beginPathOnMask drawParameters
argument (the pair's low word). VariantBrushLayer builds it in
`drawParametersWithCursor:` (0x101284328): [[self brushSettings]
airbrushValue] ? 100 : 0 - the constant 0x64 at 0x101284358. The rate
is a FIXED 100 ms dab period, not a user slider; the settings panel
exposes only the "Airbrush Build-up Effect" checkbox (BRUSH_AIRBRUSH,
bound to brushSettings.airbrushValue, the registrar at 0x1012bdbe0).

The checkbox also switches the event feed:
`COMouseEventGeneratorWithCursorTool:event:` (0x10128436c) returns nil
without the airbrush flag, otherwise
+[COMouseEventGenerator mouseEventGeneratorWithEvent:mask:
maxWaitingTime:] (0x10147b3e0) with maxWaitingTime 0.033 s (the f64
literal at 0x101638b10) and mask 0x44 - synthetic drag events every
~30 Hz keep the stroke's timestamps advancing during a stationary
hold.

Port: BrushSettings.airbrushEnabled (the panel checkbox) ->
BrushSettings.nativeAirbrushRate (the 100/0 law) ->
NativeRepairBrushGesture.rate -> the transaction/archive stroke
publishers -> NativeCoverBrushStroke.deposits. The synthetic event
feed is ported as the hold feed: NativeRepairBrushGesture tracks the
last effective sample position and wall time,
airbrushHoldMaxWaitingTime (0.033 s) plus holdSampleIsDue/appendHoldSample
encode the generator's idle window, and COViewerView polls them on a
Timer in the .common runloop mode (the drag runs the main runloop in
event-tracking mode, where a default-mode timer would stall). A hold
sample carries the press event's pen pressure - the original's
generator clones the triggering event (it is stored at +0x8 in the
COMouseEventGenerator init, 0x101010c1c).

