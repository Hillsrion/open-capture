# Original Repair Pixel Route

This is static arm64 evidence, not an original image render or a Swift pixel
implementation. It supersedes the assumption that a Cover getter or output 21
is an independently usable repaired image.

## Analysis Versus Rendering

- ImageCore's `OutToStr` jump table at0x1ae562e maps destination 21 to
  `potHighresCover` at0x11f3d4c. `IC_MaskCoverUpdate` requests that destination
  from `ProcessHighresImage` (0x11db374..0x11db37c) and forwards the image to
  `CMaskCover::Update` (0x11db3ac..0x11db3b4).
- The developed-RGB chain takes the early conversion exit for destinations
  20 and 21 (0x1530814..0x153081c), before adding `CloneBlend`
  (0x153097c..0x1530984). Output 21 is an analysis input, not repaired pixels.
  `IC_MaskCoverGet` (0x11d9804) returns metadata.
- `CloneBlend::Run` checks the layer's zone-map pointer at+0x28 and the
  64-bit arrow count at+0x08. With no zone map and exactly one arrow, it
  calls `ApplySimple` at0x1398430. The call receives the operation, base and
  output image buffers, prepared Gray8 mask, layer parameters, two point
  references and layer index in x0..x7. The CPU branch starts at0x1396408;
  0x1393c80..0x1393c98 forms the integer sampling shift from scaled source
  minus destination. Do not construct or call those private objects.

## Minimal Oracle Follow-Up

First prove an **unmasked** in-memory render through the public bitmap path.
`ICIF_CreateFromBitmap` (0x11c6f54) takes bytes, signed 64-bit row stride,
width, height and format, and retains the byte pointer. The backing allocation
must outlive all native owners. `ICP_ProcessToBitmap` (0x11c87e8) takes a real
processor ID, settings, quality and destination, and uses output 0 rather
than 21. Confirm supported source/destination pixel formats, the exact
caller setup and ownership for both processor and `ICB_CreateAlloc` output,
and the public settings lifecycle before calling. The default geometry POD
proof alone is not proof of initialized rendering resources.

Then use a synthetic RGB fixture with distinct interior source/destination
patches, Gray8 coverage confined to the destination, and one type-1 Cover
arrow explicitly placed in mode 0. The drawing, handle and Vec ABIs are in
`COVER_NOTES.md` and `COVER_ARROWS_NOTES.md`. Confirm caller-side layer binding
in the public POD: the converter's handle/Float32 opacity reads are at
+0x1a18/+0x1a1c with stride0xca0 (0x115752c, 0x11576c0), not permission to
fabricate extended settings. Compare the output with the unmasked control;
verify the destination samples toward the selected source and pixels outside
coverage are unaffected before expanding to soft edges, multiple arrows,
Heal, zone maps and GPU/tile execution. Do not supply Cover/Data, synthetic
zone objects or fabricated analysis state to the first test.
