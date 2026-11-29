# Native camera axes — measured laws (RawImageEngine TODO follow-up)

Probes: `geometry.c` modes `pixel-axes` (mapping law) and `camera-axes-dng`
(decode law), run against the original ImageCore under sandbox-exec.

## Part 1: the pixel size is INERT in the canvas mappings

`IC_ProcessSettings` carries a float pair at 0xebbc (`PIXEL_SIZE`) next to
the raw size at 0xebb4. The app stores the camera's sensor pitch there, but
the public geometry exports ignore it completely:

- `IC_CanvasSize` returns the raw size unchanged for pixel sizes
  (1, 1.25), (1, 0.8), (1.25, 1), (0.8, 1), (0.73, 0.89) and (2, 0.5).
- `IC_Raw2Canvas` / `IC_Canvas2Raw` are identity and round-trip exactly
  (error 0 at every sampled point), for both guard edges.

So the canvas grid IS the raw grid; there is no pixel-aspect scaling in the
camera-axes mappings. The aspect surfaces only outside ImageCore's geometry
(print size / export DPI). The Swift `NativeRawCanvasGeometry` unit grid is
the native behavior; do not add aspect scaling there.

## Part 2: the DNG default crop IS the decode grid

`writeFixtureDNGEx` parametrizes the DNG's DefaultCropOrigin (50719) and
DefaultCropSize (50720). Measured with `ICP_ProcessToBitmap`:

- crop 288x232 (origin 16/12): requested destination 320x256 AND 288x232
  both render with status 0, and the returned bitmap is 288x232 in both
  cases — the process REALLOCATES the destination to the crop grid.
- crop 272x216 (origin 24/20): same, actual 272x216.
- The returned stride is padded: 288-wide rows report stride 1184 (296
  32-bit lanes), 272-wide rows report 1120 (280 lanes).

The cropped render is NOT the full render shifted by the crop origin (the
placement scan over +-40 pixels found no dominant shift; only the flat
regions match at the same origin). The crop therefore feeds the RAW
pipeline itself - most plausibly the demosaic and any re-derived
adjustments run on the cropped sensor window. The exact pixel law of the
cropped render is still open; the GRID law is pinned: the developed
image for a camera-specific DNG is the DefaultCropSize, not the full
sensor.

DefaultCropOrigin's SHORT pair order follows the DNG spec
(horizontal, vertical); the grid law does not depend on it, the pixel
placement law will.

## Part 3: an inset ActiveArea is rejected at source open

Every variant with ActiveArea (50829) smaller than the sensor fails
`ICIF_Create`: the spec order (top, left, bottom, right), the swapped
order, and values valid under both readings all reject. The synthetic
camera ("Synthetic Test Camera") is unknown to the native's camera
database, so the active-area law cannot be exercised with these DNGs -
either the reader requires MaskedAreas (50810) alongside, or Capture One
sources the active area from its camera profile and refuses DNGs whose
active area contradicts the full strip. Parked until a real-camera probe.

## Swift consequences (RawImageEngine.swift's TODO)

- The "non-unit pixel aspect" half of the TODO is RESOLVED BY MEASUREMENT:
  keep the unit grid; the native mappings ignore pixel size.
- The "camera-specific active area" half resolves to the DEFAULT CROP on
  the decode side: the source grid for such DNGs is the crop size.
  VERIFIED: ImageIO's DNG decode of the same crop fixture (DefaultCropSize
  288x232, origin 16/12) reports image[0], thumbnail and
  `FullResolutionImageSource.loadWithMetadata` all at 288x232, isRAW true -
  identical to the native engine's returned bitmap grid. The Swift source
  path therefore already lands on the native grid for camera-specific DNGs.
- Open follow-ups: the inset-ActiveArea rejection (unknown-camera path or a
  missing MaskedAreas tag) and the cropped-render PIXEL law (the crop feeds
  the RAW pipeline, not a post-demosaic crop).
