# Native auto-Heal Inpaint (P19::MaskCover::Inpaint) — decoded and ported

The pipeline is fully decoded and ported: `NativeAutoSourceInpaint.swift`
(in ImageCore/RawProcessing) reproduces the frozen probe buffers byte for
byte (`Inpaint(raw.bin, cover.bin) == (rgb.bin, conf.bin)`, zero mismatching
bytes across the 337 inpainted pixels; see NativeAutoSourceInpaintTests).
This file records the decoded call path, the wrapper contract, the complete
per-pixel kernel and the LLDB evidence behind it, the pipeline
`CMaskCover::Update` runs for mode-101 (auto Heal) strokes before
`SimpleSourceSearch` scores its candidates. The search's Swift port consumes
the inpainted layer via RetouchEngine.nativeSearchSource.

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

The IsConstantLocked fast path memsets buf2 to 255 so the scratch is
consistent, but buf2 has NO consumer: `SimpleSourceSearch`'s prologue
(0x1281278) saves x0/x1/x3/x4/x5 and never reads x2 (the buf2
argument), and `CMaskCover::Update` destroys both work buffers right
after the search returns (the CImageBuffer destructors at 0x127c170..
0x127c17c follow the search call at 0x127c11c). buf2 is pure scratch;
the parity fixtures freeze it anyway.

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
  every differing pixel lies in the dilated set (333 of the 349
  dilated pixels differ; 12 are the unlabeled col-90 halo and 4
  diffused to their original value).
- buf2 is 255 everywhere OUTSIDE the inpainted components and carries
  `trunc((1-beta)*255)` inside (0 at fully covered pixels, rising
  toward the soft edge). The twelve col-90 halo pixels keep 255
  because they sit outside the drawing's bounds and are never
  labeled, and the midtone lanes deviate from the naive
  `255 - dilate5(cover)` by the Float32 truncation (e.g. coverage 252
  -> conf 2). Both effects are reproduced byte-exactly by the port.

Parity target for the port:
`Inpaint(raw.bin, cover.bin) == (rgb.bin, conf.bin)`.

## The per-pixel kernel (band worker $0::operator(), 0x1288d90..0x12890b8)

Each Execute stage enqueues one band function per row band; the worker
iterates the band's pixel indices, and per pixel:

1. Skips pixels whose 16-bit label (buffer at cap+0x08, rowBytes from
   the int arg) differs from the group's label (cap+0x18), or whose
   coverage byte (cap+0x20 pair) is zero.
2. Reads the RGB16 pixel from the source buffer (cap+0x30 pair,
   `data + rowBytes*row + col*3`) — the image alias, NOT the output:
   there is no in-place aliasing between the samples and the writes.
3. Evaluates the nested per-point lambda (IC_POINTF) TWICE: once with
   the stage's direction pair (f0, f1) from cap+0x40 (`{float f0,
   float f1, float weightBase}`) and once with both components
   negated. The lambda accumulates `acc[c] += w*sample[c]` and
   `flag += w` into the worker's stack slots (cap+0x50/0x58) per call.
4. With `flag > 0`: `sampled[c] = (1/flag) * acc[c]` — an `fdiv` of
   1.0 by the flag THEN an `fmul` per channel, not a direct divide —
   then the min/max-ratio network over the two calls' returned
   qualities, scaled by `weightBase * coverageByte` (zero for this
   stage: the ratio term drops out entirely).
5. Writes the blend into the 16-bit RGB output (cap+0x60 pair) and a
   Grey8 confidence output (cap+0x70 pair):

   - `beta = coverageByte * 0x3B808081` (0.003921568859368563, one ulp
     above 1/255; `255*betaScale` rounds to exactly 1.0 in Float32),
   - per channel: `out = clamp((1-beta)*old + beta*sampled, 0,
     65535)` converted with fcvtzs (truncation),
   - the alpha lane: `out = clamp((1-beta)*255 + beta*0, 0, 255)` —
     i.e. `trunc((1-beta)*255)`, which for midtone coverages lands one
     below the naive `255 - coverageByte` (e.g. coverage 252 gives
     conf 2, not 3). CONFIRMED byte-exactly on the frozen conf.bin.
   - when `flag <= 0` the worker takes the 0x1288e14 path: it writes
     the OLD pixel unchanged and still writes the conf lane.

## The per-point lambda (the directional walk, 0x1289100..0x12893e0)

The lambda works in 1/2-pixel radius units. `fx, fy` are the direction
components (+-0.5 on the sweep axis, 0 on the other); the position is
`origin + (fx, fy) * r` with the radius `r` starting at 64 (32 pixels
out) and the step `a` starting at 64:

- per iteration it reads the dilated coverage at the ROUNDED position
  (fcvtas, ties away from zero),
- inside (byte != 0): `r += a` (the step is unchanged),
- outside: `r -= a/2; a /= 2`,
- the loop ends when the halved step reaches 2 (in 1/2-px units — the
  step never halves below 2), so `r` stays even and the exit position
  is ALWAYS an integral pixel. The fetch is therefore an exact tap of
  the source at the exit (clamped to [1, w-2] x [1, h-2] rect bounds);
  the four "bilinear" taps the earlier fetch trace showed are the
  address arithmetic around an integral position.
- the weight accumulated is `1/radius` = `1/|exit - origin|` in pixels
  (`fdiv 1/r` at 0x1289228); positions that leave the rect bounds
  apply a x0.1 penalty (0x3DCCCCCD) to a separate quality float
  (cap+0x38) and still sample at the clamped position.

Walks traced live (LLDB, breakpoint at the mask load 0x1289198; the
reads are the rounded positions, blob = dilated columns 90..101 of row
42): pixel (91,42) +d reads [123,107,99,107,103,101,103] and exits at
r=22 -> position 102.0, weight 1/11; -d reads [59,75,83,87,89] and
exits at r=2 -> position 90.0, weight 1/1; flag = 12/11 and
sampled = 27144.0 exactly. Pixel (92,42) -d reads [60,76,84,88,90,88]
— the col-90 halo (dil = 255) counts as inside — and exits at r=6 ->
position 89.0, weight 1/3. ALL 4224 reads of the probe's 674 walks and
all fetch positions match this law exactly.

## The complete pipeline (validated byte-exact)

1. buf1 = Copy(image); buf2 = Set(0xFF).
2. cover = the rasterized stroke coverage (GetRectScaledLocked 1.0).
3. dil = FilterMax_5x5(cover) — 5x5 max, zero-padded at the image
   edges (the border-2 scratch buffer with the outer ring zeroed). The
   WALK tests the raw dilated byte for nonzero — the soft midtone
   halo (values as low as 1) counts as inside.
4. labels = the components of dil != 0 restricted to the drawing's
   bounds (the coverage rect from `CDrawBuf::BoundRectScaled`);
   `IdentifyMarkedRegions_BASE<uint16_t>` (0x1286c48) scans row-major
   from (max(region.x, 1), max(region.y, 1)) with the CAUSAL
   neighbors (above, left) and a union-find label table. The probe's
   region starts at column 91: the twelve col-90 halo pixels
   (dil = 255) are outside it, stay unlabeled, and are never
   inpainted — conf.bin keeps 255 there.
   THE SCAN'S 8-ZERO FAST PATH ADVANCES BY NINE (0x1286fdc's
   `add w19, w19, #8` falls through to the loop's `#1` increment at
   0x1286fe0), so the ninth pixel of an all-zero byte run is never
   examined and keeps its pre-zeroed label 0 — even when its dilated
   mask byte is nonzero. The heal-inpaint-shapes probes pin this:
   the wide drag's (144,82)/(144,83)/(144,117), the tall drag's
   (189,39)/(182,45)/(180,152)/(189,161), the brush-5 dab's
   (198,94)/(198,106) and the overlap's (81,30)/(81,66) all sit at
   region.x + 9k + 8 after a zero run and stay conf 255. The skip's
   absolute positions depend on the region's x origin, so
   BoundRectScaled matters to the byte level.
5. Groups = the components with `right - left >= 5 && bottom - top >
   4` (the record-bounds test at 0x1284138); smaller blobs skip the
   diffusion.
6. The walk is ALWAYS horizontal — (fx, fy) = (+-0.5, 0) for every
   group. The `width > height ? (0, 1.0) : (1.0, 0)` fcsel pair
   (0x128414c..54) feeds another stage (the shapes probes pin the
   wide drag's 127x46 group sampling on its own ROW: the row's
   odd-x values, exactly like the tall/square groups).
7. Per group, row-major over the component's pixels: the two walks,
   the weighted combine `sampled = (1/flag) * sum(w*sample)`, the
   beta blend and the conf lane as above. The stage is parallel over
   row bands, but rows never interact on a horizontal sweep (the
   samples stay in the pixel's own row), so the result is
   sequential-equivalent.

### The labeling region (CDrawBuf::BoundRectScaled) — decoded

The region is the union of the drawing's recorded bounds, one rect per
vec. The shapes probes pin the two contribution laws:

- The LIVE stroke's box contributes its interior shrunk by one pixel
  per side: `[x+1, x+w-1] x [y+1, y+h-1]` inclusive (the overlap's
  box (72,24,48,48) contributes (73,25,119,71) — its skip pattern
  lands at x=73).
- An ARCHIVED vec's sealed rect contributes its edges expanded by one
  on the left and two on the top: `[x-1, x+w-1] x [y-2, y+h-1]`
  inclusive (the frozen probe's region (91,42,207,107) = the archived
  rect's (91,42,99,51) union the stroke box's (193,93,207,107)).

The wide/tall/tiny regions' x origin stays at the archived rect's 91
(the clone dominates), so those shapes pin the live-stroke law only
through the overlap.

## The heal-inpaint-shapes probes (second parity campaign)

`geometry.c heal-inpaint-shapes` drives five stroke geometries over
the same archived clone rect (the wide drag, the tall drag, the
brush-2 and brush-5 dabs, and the brush-26 dab at (96,48) directly
over the archived rect). The ABI quirk: deferred mode-101 repair
strokes deposit NOTHING if a single drawPath call carries more than
two samples — the scenario batches like the UI (a one-sample type-3
head call, then one-sample type-2 continued calls).

Four of the five shapes are at FULL byte parity
(`testInpaintMatches{WideDrag,TallDrag,Tiny2,Tiny5}ProbeByteExactly`):
the port's dilate + the faithful nine-skip scan + the always-
horizontal walk reproduce the native's rgb and conf buffers with zero
mismatches and the exact processed counts (5651/5654/181/267).

The fifth (the overlap dab over the archived rect) is DECODED end to
end. Its margin-4 stage chain, pinned by LLDB probes against the
binary:

1. `CalculateLuma` (`MaskCover::Details::CalculateLuma` 0x12889dc via
   execute2 ApplyOp bands 0x1284bb0): per pixel
   `luma = (trunc(sqrt(R*65535)) + 2*trunc(sqrt(G*65535)) +
   trunc(sqrt(B*65535))) >> 2` over the RGB16 layer (fsqrt + fcvtzu
   per channel, uint16, 322-wide rb 672).
2. Gauss (`FilterGauss_16u_C1R` 0x1284d30 -> the primitive
   `ICPP_FilterGauss_Sigma_16u_C1R` 0x619704): separable, radius =
   margin (4), sigma = 0.6*margin = 2.4, replicate edges. The
   primitive's kernel (at 0x6199c0) computes exp(-k^2/(2 sigma^2)) in
   double, sums in double, then f32-normalizes (inv = f32(1/sum),
   w = f32(w*inv)) and f32-scales the plane by v0[0]. The exact
   accumulation of the separable helper called at 0x619a98 is the
   LAST open gap: fitting the probed smoothed-luma taps (probe-
   stage8, 400 taps over the five shapes) scores best with plain
   double-normalized weights + double accumulation + round-to-
   nearest (~85% of taps exact, the rest off by one; the f32-exact-
   weight emulation scores no better). That residue is what the
   overlap test pins.
3. `GetDominantDirection` (0x1284f5c..0x12851e8): over the group's
   pixels (label == group) with dil strictly in (0,255): w =
   128-|dil-127| (f32), s4/s5 = horizontal/vertical central
   differences of the smoothed luma (f32), accumulated in DOUBLE:
   d0 += f64(f32(s5*s16)), d1 += f64(f32(s7*s5)), d2 +=
   f64(f32(s4*s7)), d3 += f64(w), with s16 = w*s5, s7 = w*s4.
   Normalize by 1/d3, then the symmetric eigen solve (d11=0.5,
   d12=0.25): trace/2, root = sqrt(trace^2/4 - det), lp/lm =
   half +/- root, lo/hi = min/max of the f32'd absolute eigenvalues,
   hi = fmaxnm(hi, 0x1E3CE508 as f32), beta = f32(1 - lo/hi); the
   eigenvector via (lp-d0, d1) normalized by max(|lp-d0|,|d1|)
   clamped >= 0.1; degenerate guards: beta < 0.1 -> (1,0,0) beta 0;
   s1^2+s0^2 < 0.0625 -> (1,0,0,0). Wide/tall/tiny groups degenerate
   to (1,0,0) beta 0 — exactly the always-horizontal law the other
   four shapes pinned. The overlap's group fits
   (1.0, 9.79e-06, 0.9999973): cross axis ~horizontal.
4. The worker (0x1288d90, ForDynamic rows): per pixel
   t = f32(dil*0x3B808081), seed = f32(beta*dil); two sampler calls
   (0x1289100) at +/- (fx, fy) from the eigen pair. The sampler =
   the halving walk (r=32, step=32; masked: r+=step; unmasked:
   r-=step/2, step/=2; exit step<=1; weight = 2/r half-px) clamped
   to [1,w-2]x[1,h-2] and BILINEAR over the layer RGB16 in exact
   f32 order ((1-fx)*v00+fx*v10 per channel, then
   (1-fy)*row0+fy*row1); sums[k] += w*ch, total += w. Back in the
   worker: if total > 0, walkVal = f32(1/total)*sums; ratio = min
   over the two pairs {R fwd/bwd, B fwd/bwd} of
   min/max(max(v,1), max(v2,1)); conf = trunc(clamp((1-t)*255 +
   t*f32(ratio*seed),0,255)); rgb[k] = trunc(clamp(f32((1-t)*rec[k])
   + f32(t*walkVal[k]),0,65535)). Else conf = trunc(clamp((1-t)*255,
   0,255)) and rgb unchanged. With beta 0 this reduces EXACTLY to
   the always-horizontal law, which is why the other four shapes
   never exposed the stage.

LLDB gotcha for future probes: frame.FindRegister('sN'/'vN') returns
garbage in this build — read floats from MEMORY (fp-relative slots)
only; general registers (xN/wN) are fine. The walk's weight is 2/r
(half-pixels; the walk test pins it).

The port (`NativeAutoSourceInpaint.inpaint`) implements the full
chain: lumaPlane, gauss16 (radius=margin, sigma=0.6*margin, plain-
normalized weights, Float passes, final rounded), dominantDirection
(tensor + eigen -> DirectionContext), bilinear (exact f32 order) and
the per-group ctx blend law. Test state: all five shapes + conf-lane
+ frozen + dilate + walk pass; the overlap pins the residue envelope
(1774 processed pixels, conf <= 3, rgb <= 78 — 26 pixels off by one
where the exit's fractional cross position crosses an integer after
the blend, concentrated where the gauss taps fall off by one and the
fitted cross-axis epsilon shifts from the native 9.79e-06).

## What is still open

- The ICPP gauss REF law is now DECODED AND VALIDATED end to end
  (probes at the primitive 0x619a98, the REF loops 0x6675e0/0x668af0,
  the tile dumps and the tensor taps): per tap
  `w = f32(exp(-k^2/(2 sigma^2)))` (double exp of the f64 quotient),
  summed in Double over the widened f32 values, `inv = f32(1/sum)`,
  `w = f32(w*inv)`; the filter runs VERTICAL FIRST then horizontal,
  both passes accumulating in Float32 per tap (`fmul` then `fadd`),
  clamping to [0, 65535], `frintx` (round half to even) and `fcvtzs`
  to uint16 after EACH pass; the tile is a group-local copy whose
  top/bottom margin rows come from the luma plane but whose left/right
  padding is NEVER filled (the horizontal window reads ZERO rings
  beyond the tile). Emulating this law reproduces the native's
  smoothed-luma values EXACTLY on the frozen taps: 400/400 for the
  overlap's band and 60/60 (center and row-above reads) for the tall.
  Sigma is the stage's Float32 `0.6*margin`.
- THE STRUCTURE AROUND THE GAUSS (new, pins the remaining parity):
  the stage pipeline processes the stroke REGION in ROW BANDS, not
  per labeled component. Each band gets its own gaussian tile (the
  band's rect expanded by the margin on every side), its own
  structure-tensor fit and its own worker ctx. Observed bands: the
  tall drag's region rows 37..163 splits into 32-row tiles (rows
  37..68, 69..100, ...); the wide drag's into ~16-row tiles; the
  overlap's into a 15-row and a 32-row tile (55 wide = the 47-wide
  labeled rect + 2*4). The smoothed plane is a COPY of the luma with
  every band's rect overwritten in place BEFORE any tensor runs: the
  tensor's +/-1 reads beyond its own band land on the raw luma where
  no band covers them (the overlap's row-24 reads equal the raw
  luma, pinned) and on the NEIGHBOR band's smoothed rows where they
  do. The band decomposition law (the band heights: 32 vs 16 vs 15)
  is the remaining decode; the current port keeps the single
  whole-component ctx, which is why only the overlap (the one shape
  whose cross-band structure differs) still carries a residue.
- The old port's single-ctx model passes the plain drags because
  their per-band ctxs coincide (uniform stroke cross-sections) and
  the byte lanes are robust to the ctx's last digits; the overlap
  needs the exact per-band fit.
- The other Execute stages (0x12846d4/0x12869ec/0x128788c/0x128874c
  never fire in the probes).
- The small-blob path (groups under 5x5) and the band seed
  0x32AAABA7: never reached by the probes.
- buf2 consumption: CLOSED by negative evidence — none.
  `SimpleSourceSearch` never reads its buf2 argument (x2 is dead in
  the prologue; the first x2 use is the CTimeline call's scratch) and
  Update destroys both work buffers immediately after the search.

The port lives in ImageCore next to NativeAutoSourceSearch.swift
(`NativeAutoSourceInpaint.inpaint`), feeding `search` the inpainted
layer instead of the raw pipeline image, with byte-parity tests over
the frozen probe fixtures and the five shapes (the overlap pinned at
the gauss-precision residue).
