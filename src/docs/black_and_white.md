# Black & White inspector and split toning

The four scalar controls on AdjustmentToolController are the editable values for the two wheels. They are read from the variant, included in adjustment history and copied into the settings used to process the image. Lightness is disabled on both wheels.

| Wheel | Stored attributes | Process settings |
| --- | --- | --- |
| Highlights | ZBW_ST_HL_HUE and ZBW_ST_HL_SAT | splitToneHighlightHue and splitToneHighlightSaturation |
| Shadows | ZBW_ST_SH_HUE and ZBW_ST_SH_SAT | splitToneShadowHue and splitToneShadowSaturation |

A wheel binding reads hue and saturation together and writes only the components that changed. The inspector observes the adjustment model directly. Its adapter shares the model's objectWillChange publisher and is cached weakly while a client retains it. No deferred callback can transfer a wheel value from a previous selection into the new one.

## Why the panel could crash unrelated tests

The earlier inspector synchronized two copies of each setting with reciprocal Combine subscriptions. Published properties send before committing a new value. The local wheel's setter could therefore trigger the scalar's setter again while the first assignment was still in progress. A strong reference in each direction also kept the inspector active after the view was removed. An undo notification from a later Levels test called refreshToolValues on other adjustment controllers. The resulting stack overflow occurred in setupSplitToningSync.

On de684314, constructing an AdjustmentToolController, retaining its blackAndWhiteController, then assigning 28 to bwSplitToneHighlightHue reproduced the cycle independently of Levels. A counter on objectWillChange stopped at nine notifications for one assignment. On the corrected path the corresponding property publishes once. The test also checks an edit to hue 32 and saturation 22, reassigning identical values, shadow edits, reset, closing a panel, switching variants and a mounted undo and redo.

Run `swift test --package-path src --disable-automatic-resolution -c release --filter 'BlackAndWhiteToolTests|ToolRegistryTests|ViewerHistogramTests'`. The registry suite mounts all panels and the subsequent Levels test exercises the original notification sequence.

## Separate rendering check

A 256 × 1 grayscale ramp in sRGB RGBA8 was passed to BlackAndWhiteOperation with black and white enabled and hue angles of 32 and 210. With saturation 0 versus 65, all 1,024 bytes remained identical in the ID-45 build. The current kernel only consumes the channel sensitivities. The render key likewise omits the four parameters. ID-46 tracks comparison with CImgOpBlackWhiteV8_splittone and integration of the corresponding color operation. Passing the inspector tests alone establishes no pixel parity.
