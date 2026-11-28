# Original Multiple Repair Layers

`geometry ... multi-layer-dng` places two independent synthetic Covers into
two public layer slots of the 320x256 diagonal DNG and renders through the
synchronous full-resolution path. Slots are filled exactly as AppCoreShared
does: handle at 0x264 + i*0xca0, Float32 opacity at +4, in layer order
(0x11750..0x11988, at most 16 layers, disabled rows skipped). The golden is
`multi-layer-dng-golden.ndjson`; two isolated processes matched byte-for-byte
at both guard placements.

## Disassembly Contract

`CImgOpCloneBlend::Run` (0x139828c..0x139844c) is added once to the RAW chain
and loops over up to 18 internal layer slots:

- `InitDst` (0x13982dc) copies the unshifted base into the output once.
- Layer i is active when the byte at op+0x70[i*0x90] is set; the per-layer
  Gray8 mask is borrowed from threadLocal+0xc8[i*8].
- A record with a zone-map pointer (+0x28) takes `ApplyZoneMap`; otherwise
  exactly one arrow (+0x8) takes `ApplySimple` (base, output, mask, record,
  two points, layer index). Any other arrow count raises
  `ICERROR "CImgOpCloneBlend::Run: no zone map [%d] and too many arrows (%d)!"`.
- `ApplySimple` reads the shifted source rows from the base's row table
  (0x1396974, [x1+0x88]), never from the modified output.

## Measured Results (edge 0 and 1 identical)

| case | field | value |
| --- | --- | --- |
| immutable-source | bDestinationVsBAlone | 0 |
| immutable-source | bDestinationVsAPainted | 5286 |
| overlap | orderedVsReversedOverlap | 958 |
| zero-opacity | fullFrameDiffVsAAlone | 0 |
| zero-opacity | fullFrameDiffVsControl | 460 |
| clone-heal | healDestinationVsHealAlone | 0 |
| clone-heal | cloneWindowVsAAlone | 0 |

Layer geometry: A clone (32,24)->(96,48) window [92,44,8,8]; B clone
(96,48)->(200,100) window [196,96,8,8] sampling A's painted region into a
disjoint destination; C clone (40,60)->(98,50) window [94,46,8,8] overlapping
A by 6x6 at [94,46]; H heal (24,32)->(200,180) window [196,176,8,8] analysed
with `IC_MaskCoverUpdate`.

- **Immutable source**: B in slot 1 renders its destination byte-identical
  to B alone (`bDestinationVsBAlone=0`) and far from A's painted pixels
  (`bDestinationVsAPainted=5286`). Every layer samples the pre-repair base.
- **Accumulated destination**: overlapping destinations differ between slot
  orders (`orderedVsReversedOverlap=958`), so each layer blends against the
  running output: `out = out_prev*(1-a) + base_src*a`. Reading both endpoints
  from the base would be order-independent; the dump shows base and output
  are distinct buffers passed to every per-layer apply.
- **Zero opacity**: an enabled slot at opacity 0 behind a full layer changes
  nothing (`fullFrameDiffVsAAlone=0`). Inert layers neither contribute nor
  suppress the stack. (The single-layer opacity-zero-alone render still
  differs from the unmasked control by 460 bytes here, 171 pixels on the
  smaller fixture, through the engaged prepass; that is an internal chain
  artifact, not a layer contribution.)
- **Clone + Heal**: a Clone in slot 0 and an analysed Heal in slot 1 each
  match their alone controls exactly. Heal analysis stays per-Cover against
  the source image and is unaffected by leading layers.

## Swift Mapping

`IC_ProcessSettings.nativeRepairLayers` returns the renderable native Covers
of visible, positive-opacity layers in order. `NativeCoverRenderOperation`
applies them sequentially: destination from the accumulated image, source
and Heal gain analysis from the immutable pipeline source
(`parameters.nativeRepairSource`). A mode-1 source-placement preview
substitutes only its owned layer. Unsupported shapes (legacy circles,
non-renderable Covers, opacity > 1) keep suppressing the stack, matching the
previous single-layer contract. Covered by `NativeMultiLayerRepairTests`.

TODO(native parity): more than two slots, non-unit working scale, GPU paths,
and tile-splitting of large sparse stacks remain untested against the
original; the original allows up to 16 application layers (18 internal slots).
