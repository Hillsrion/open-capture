# Native auto-Heal Inpaint (P19::MaskCover::Inpaint) — reconnaissance

Not yet ported. This file records the decoded call path, the wrapper
contract and the measured stage sequence of
`P19::MaskCover::SimpleInpaintingLocked`, the "simple inpainting" that
`CMaskCover::Update` runs for mode-101 (auto Heal) strokes before
`SimpleSourceSearch` scores its candidates. The search's Swift port
currently consumes the RAW pipeline image; the inpainted interior is
the remaining native-parity gap recorded in
NATIVE_AUTO_SOURCE_SEARCH_NOTES.md.

## Call path

`CMaskCover::Update(const CImageBuffer* image, CDrawBuf* drawBuf)`
(0x127bc28) reads the previous stroke's brush kind via
`CDrawBuf::GetPreviousStroke(SStroke&, int&)` and dispatches at
0x127c000 on `SStroke+0x18`:

- kind 0 (any even low mode 0/2/4/6): `PaintZonet` at 0x127c198.
- kind 1 (any odd low mode 1/3/5/7 - the erase family):
  skips PaintZone entirely (w23 = 0 at 0x127c184) - consistent with the
  measured erase leaving the zone map untouched.
- kind 101 (auto Heal): falls through to the Inpaint setup at
  0x127c01c.
- kinds 102/103 (explicit Heal/Clone): `PaintZonet` via 0x127c18c
  (`sub #0x66`, valid range 0..1).
- anything else: `ICERROR "IC_MaskCoverUpdate: Unsupported brush mode"`
  and error 4.

So the stroke kind stored by BeginPath is normalized for the low
modes (draw/erase), while the repair modes keep their numeric values.
The erase probe's mode 3/5/7 strokes therefore reach kind 1 and
updateCover succeeds - matching the frozen golden.

For kind 101 Update sets up two work CImageBuffers via SetFormatEx
(`Setup work buffers` timeline stamp at 0x127c074):

- buf1: RGB16 ("format 3", 6 bytes/pixel), full image dims, border 0.
- buf2: Grey8 ("format 12"), full image dims, border 0.

then calls `P19::MaskCover::Inpaint(image, buf1, buf2, drawBuf)` at
0x127c0b4 (`CMaskCover::Update: Inpaint` stamp) and afterwards
`SimpleSourceSearch(stroke, buf1, buf2, zoneMap, drawBuf, &out)` at
0x127c11c.

## P19::MaskCover::Inpaint wrapper (0x1283b40..0x1283ce0)

`Inpaint(const CImageBuffer* image, CImageBuffer* workRGB16,
CImageBuffer* workGrey8, CDrawBuf* drawBuf)`:

1. Validates `[drawBuf] == 12` (Grey8 drawing), `image.format == 3`
   (RGB16), `workRGB16.format == 3`, `workGrey8.format == 12`;
   `ICERROR "P1::MaskCover::Inpaint: Unsupported mask format."` /
   `"...Unsupported image format."` otherwise.
2. Validates all three buffers share width/height, else
   `ICERROR "P1::MaskCover::Inpaint: buffers must have identical
   dimensions."`.
3. Takes the drawBuf's shared mutex and calls
   `CDrawBuf::IsConstantLocked(uint8_t* flag, float*)`. When it
   reports a constant drawing (flag byte set):
   - `CopyRect(workRGB16 <- image)` - the output is the image itself.
   - `memset(workGrey8.data, 0xFF, workGrey8.dataSize)` - buf2 all 255.
   - returns 0 without running the pipeline.
4. Otherwise calls `SimpleInpaintingLocked(image, workRGB16, workGrey8,
   drawBuf)` under the shared lock and returns its status.

The IsConstantLocked fast path implies buf2 carries a per-pixel
validity/confidence byte for the search (255 = fully valid), which the
real pipeline must produce equivalently.

## SimpleInpaintingLocked stage sequence (0x1283ce4..)

Return values: 0 success; 1 for null/aliased arguments or an empty
coverage rect (0x1283d40..54, 0x1283de8..0x1283e00); 4 on unsupported
label formats (0x12858ac).

1. Guards: image != workRGB16, no null pointers (else return 1).
2. `ICPP::Copy(image -> workRGB16)` - the output starts as the image
   (0x1283d68); `ICPP::Set_8u(0xFF, workGrey8)` - buf2 starts fully
   valid (0x1283d78).
3. Coverage rect: SRegion{0, drawBuf.width, 0, drawBuf.height} ->
   `CDrawBuf::BoundRectScaled(1.0, in, out)` (0x1283db4); clamped
   left = max(0, rect.x), right = min(imageW, rect.w), top =
   max(0, rect.y), bottom = min(imageH, rect.h); empty width/height
   -> return 1.
4. mask = Grey8 buffer, full image dims, border 0, stride flags 0x20
   (0x1283e04..34); `ICPP::Set_8u(0, mask)`.
   `CDrawBuf::GetRectScaledLocked(1.0, &rect, mask, 0)` (0x1283f00)
   rasterizes the drawing's coverage into the rect.
5. Dilate: dil = Grey8 full image, border 2; `FillOnlyOuter(dil, 0)`
   zeroes the 2 px outer ring (0x1283f74); `ICPP::Copy(mask -> dil)`;
   `ICPP::FilterMax_8u_C1R(dil -> mask, 2)` (0x1283f90) - a 5x5
   maximum filter, so the connected-component input is the coverage
   dilated by 2 px.
6. labels = 16-bit buffer (format 13), full image dims, border 0
   (0x1283fc0..e0). The label type dispatches on the LABEL buffer's
   format (0xc -> uint8_t, 0xd -> uint16_t, 0xe -> uint32_t
   instantiation; else return 4); here `IdentifyMarkedRegions_BASE
   <uint16_t>(mask, labels, region=coverage rect)` (0x128402c) returns
   a vector of 20-byte `P19::MaskCover::Details::group_t` records.
   From the per-group loop (0x12840f8..48): group layout is
   `{ int areaOrId; int left; int right; int top; int bottom; }`
   (g[1..4] at +4..+0x10), clamped to the image bounds
   (left' = max(g[1], 0), right' = min(imageW-1, g[2]), top' =
   max(g[3], 0), bottom' = min(imageH-1, g[4])).
7. Per-group loop (stride 0x14, from the vector's data to its end;
   empty vector -> return 1 at 0x1284054):
   - width = right-left, height = bottom-top. The group takes the
     diffusion path only when `width >= 5 && height > 4`
     (`cmp w19,#5; ccmp w20,#4,#4,ge; b.gt` at 0x1284138..40);
     smaller blobs skip the stage machinery and branch straight to
     the common tail with only the direction pair computed.
   - Direction pair (s15, s10): `width > height ? (0, 1.0) :
     (1.0, 0)` (fcsel at 0x128414c..54) - a horizontal/vertical
     sweep selector (wide groups sweep along x).
   - margin = min(4, min(groupW, groupH) >> 2) (0x12841a0..b8), at
     least 1 for surviving groups.
   - refBuf = a CImageBuffer aliasing the image
     (`SetReference(image, 0, 0, 0)` at 0x1284198) with its SRegion
     (at +0x18) set to the group bbox, then expanded by margin on
     every side (`region -= {margin, margin, -2*margin, -2*margin}`
     via zip1 at 0x12842c8..d4), then `ValidateRegion` clips it to the
     image; the expanded rect is snapshotted as the working rect.
   - groupBuf = 16-bit buffer, full image dims, border 0, with its
     region set to the same expanded clipped rect.
   - Parallel banding for the Execute stages: chunk rows = the region
     height clamped to `min((h+1)/2, 16)`; when the region width <= 63
     the floor is raised to `((0x400/width) + 15) & ~15`; final chunk
     = min(chunk, regionH) (0x12843ac..0x1284404). Thread count =
     min(hardware_concurrency, ceil(regionH / chunk))
     (0x1284470..84). A stage seed `0x32AAABA7` is captured
     (0x1284450..58).
   - Six `P18::Parallel::Details::Execute(vector<function<void(int)>>)`
     sites: 0x12846d4, 0x1284bb0, 0x1285830, 0x12869ec, 0x128788c,
     0x128874c. The first two sit behind inlined
     `P1::Parallel::ICPP::ApplyOp` dimension checks
     ("buffers must have same dimensions!"). The band lambdas capture
     {seed, buffer pointers, band index, band row count, region}.
   - One stage runs `ICPP::FilterGauss_16u_C1R(sp+0x3d8, groupBuf,
     refBuf, margin, 0.6 * margin)` (0x1284d30): radius = margin,
     sigma = Float(margin) * 0x3F19999A (= 0.6), preceded by
     ValidateRegion-driven rect grow/shrink pairs on the involved
     buffers.
   - The parallel lambda `$0::operator()(int)` (0x1288d90, called
     directly at 0x12855b0 as the sequential path) exits when
     bandIndex >= bandCount and otherwise works in Float32 over the
     16-bit channels with the constants 0x3B808081 (the 1/255-ish
     reciprocal already used by NativeRepairZoneAuthoring.blend),
     255.0 (0x437F0000) and 65535.0 (0x477FFF00), converting row/column
     indices with ucvtf - float per-pixel math on RGB16.
   - The common tail (0x12851fc..) recomputes the group's base pixel
     pointers into the image ([x21+0x40] data, rowBytes at +0x38,
     bpp from the format jump table) and into workRGB16
     ([sp+0x58]), so both the diffusion path and the small-blob path
     end in shared bookkeeping that writes back into the output.

## Frozen parity fixtures (LLDB, first mode-101 Update of the probe)

Dumped at the first Inpaint/Search of `heal-auto-source-dng` (the bare
(200,100) stroke - the same run state as the existing search fixtures):

- Breakpoint 1: `P19::MaskCover::Inpaint` entry. x0 = the pipeline
  image: region {0,0,320,256}, format 3, content dims 322x258
  (a 1 px border), rowBytes 1952 = roundUp(6*322, 32). The buffer's
  data pointer anchors the region: extracting 1920 payload bytes per
  1952-byte row reproduces the region pixels, proven by the exterior
  equality below. Dumped (unpadded) as `raw.bin.deflate` in
  Fixtures/NativeAutoSource/ - the Inpaint INPUT.
- Breakpoint 2: `SimpleSourceSearch` entry. x1 = buf1 (rowBytes 1920,
  no border) and x2 = buf2 (Grey8, rowBytes 320). buf1 is
  byte-identical to the previously frozen `rgb.bin.deflate`, proving
  the probe run reproduces the earlier capture. buf2 is frozen as
  `conf.bin.deflate` - the parity target for the scratch output.

Measured contract on those buffers (cover.bin = the coverage mask):

- The probe's coverage is two blobs: the pre-existing clone dab at
  (96,48) (5x5-max-dilated to a 12x12, 144 px component) and the
  stroke at (200,100) (15x15, 205 px). Both exceed the 5x5 group
  floor and both are inpainted.
- buf1 differs from raw ONLY inside the two dilated components:
  every differing pixel lies in the dilated set (333 of 349 dilated
  pixels differ; the remaining 16 are dilated pixels whose diffused
  value happened to equal the original byte).
- buf2 is 255 everywhere OUTSIDE the inpainted components and carries
  small values inside (0 at fully covered pixels, rising toward the
  soft edge). It tracks ~254 - dilate5(cover) but not exactly: 12
  fully-dilated pixels keep 255, and the midtones deviate by a few
  counts - the diffusion's own confidence bookkeeping, to be pinned
  by the kernel decode. This is the validity map the search consumes
  alongside buf1.

Parity target for the port:
`Inpaint(raw.bin, cover.bin) == (rgb.bin, conf.bin)`.

## The per-pixel kernel (band worker $0::operator(), 0x1288d90..0x12890b8)

Each Execute stage enqueues one band function per row band; the worker
iterates the band's pixel indices, and per pixel:

1. Skips pixels whose 16-bit label (buffer at cap+0x08, rowBytes from
   the int arg) differs from the group's label (cap+0x18), or whose
   coverage byte (cap+0x20 pair) is zero.
2. Reads the RGB16 pixel from the source buffer (cap+0x30 pair,
   `data + rowBytes*row + col*3`).
3. Evaluates the nested per-point lambda (IC_POINTF) TWICE: once with
   the stage's direction pair (f0, f1) from cap+0x40 (`{float f0,
   float f1, float weightBase}`) and once with both components
   negated, then combines the two results through a min/max-ratio
   network (fdiv/fcsel/bsl on 2-lane vectors) and scales by
   weightBase * coverageByte.
4. Writes the blend into the 16-bit RGB output (cap+0x60 pair) and a
   Grey8 confidence output (cap+0x70 pair):

   - `beta = coverageByte * 0x3B808081` (exactly 1/255),
   - per channel: `out = clamp((1-beta)*old + beta*sampled, 0,
     65535)` (w20 = 0x477FFF00 = 65535.0),
   - the alpha lane: `out = clamp((1-beta)*255 + beta*0, 0, 255)`
     (w28 = 0x437F0000 = 255.0) - i.e. **255 - coverageByte**.

The confidence formula is CONFIRMED empirically on the frozen
buffers: conf.bin equals 255 - dilate5(cover.bin) for every pixel the
stages processed (the 12 exceptions are dilated pixels outside the
groups' processed set; my Python 5x5 max differs from the native's
FilterMax by one count on a few soft-edge pixels).

## The per-point lambda (the directional sample, 0x1289100..)

`operator()(IC_POINTF)` works in 1/32-subpixel units: it computes
`x = round(f0 * 32 + originX)`, `y = round(f1 * 32 + originY)` (the
origins are ints in the capture), rejects negatives and out-of-range
positions, then walks outward:

- per step it reads the coverage byte at the current position
  (cap+0x20 pair) and advances the radius by +32 when the byte is
  nonzero and -16 when it is zero (a boundary-converging ping-pong
  in 1/32 units; positions recompute as
  `origin + f * radius`),
- the walk exits when the position leaves `[1, w-1] x [1, h-1]`
  (the group rect bounds), applying a x0.1 penalty (0x3DCCCCCD) to a
  shared float accumulator (cap+0x38),
- then a bilinear fetch (fcvtms/frintm floor + fraction, four 16-bit
  taps) reads the sampled value; the lambda returns two floats
  (sampled value and quality) to the worker's combine step.

The exact walk semantics (whether the sample lands at the coverage
boundary or the rect boundary, and how the +- pair and the quality
values combine) are the remaining static ambiguity; the plan is an
LLDB trace of the lambda on the frozen case. Empirically, a plain
single-direction walk-to-outside-the-blob with beta = coverage/255
already reproduces the frozen interior to max 119/65535 per channel
(0.18%, horizontal directions fit best; vertical/diagonal are off by
up to 631) - the algorithm family is a directional outward-walk fill
along the group's sweep axis, blended by the coverage weight.

## Live trace of the directional sample (LLDB, breakpoint 0x1289260)

The fetch breakpoint (the bilinear setup, register state per hit) shows
the walk's landing positions for the probe's first blob (the clone dab
at (96,48), dilated rows y=42..53): for each processed pixel the four
fetches per pixel resolve to two bilinear positions - the taps
{101, 102} and {89, 90} on the pixel's own row, i.e. samples at x =
rightEdge + 0.5 and x = leftEdge - 0.5 of the dilated blob. The walk
is purely horizontal here (the y taps are integral), it converges to
the blob's boundary at half-pixel precision, and it samples the image
JUST OUTSIDE the dilated mask on both sides. The sample buffer's
rowBytes register reads 352 in this trace (the group's cropped alias
view, not the full-image 1920 stride).

An offline reconstruction of that rule - walk to the dilated blob's
left/right edge, bilinear-sample at edge +/- 0.5 px, combine the two
samples, blend by beta = coverage/255 - reproduces the frozen
interior to max 60/65535 per channel (0.09%), with every simple
combine (avg/min/max/pick) equivalent on this fixture because the
boundary samples are nearly equal. The residual differences come
from the exact subpixel refinement, the decoded min/max-ratio
combine, and the remaining stage passes (six Execute sites) plus the
Gaussian - all still to be pinned for the byte-exact port.

## What is still open

- The exact kernels of the six Execute stages (the diffusion sweeps,
  the order and number of passes, the band-seed use of 0x32AAABA7)
  and the per-pixel update in `$0::operator()`.
- buf2's (workGrey8) final content for the non-constant path: the
  confidence/validity map the search consumes after Inpaint (the
  constant path writes 255 everywhere).
- The constant at 0x1821000+0x5a8 (loaded as d9 at 0x12840b8) and
  the small-blob path's exact write.
- `IdentifyMarkedRegions_BASE`'s own labeling algorithm (4- or
  8-connectivity, label ids) and `group_t[0]`'s exact meaning.
- The exact walk/combine semantics of the per-point lambda (LLDB
  trace planned), the six stages' direction constants (cap+0x40
  values) and their pass count/order, and FilterGauss_16u's role.
- The buf2 bookkeeping that makes 12 fully-covered pixels keep 255
  (see the frozen-buffers section).

The port belongs in ImageCore next to NativeAutoSourceSearch.swift,
feeding `search` an inpainted layer instead of the raw pipeline image.
The frozen buffers give the byte-parity target; the six Execute-stage
kernels are the remaining decode.
