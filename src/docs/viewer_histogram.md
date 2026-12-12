# Histogram inputs in the Viewer and Levels

## Selecting the image

The arm64 executable in the 16.7 reference creates an `ICPackageHistogramJob` for each inspector. These jobs share the same count and normalization code but select different images.

| Inspector | Main call site | Histogram type | ImageCore input |
| --- | --- | --- | --- |
| Histogram | 0x100f8a664 | 4 | Final sampler, stack slot +0x18 |
| Levels, RGB tab | 0x1010f1fa8 | 0 | Common Levels input, +0x38 |
| Levels, individual color | 0x1010f1fa8 | 2 | Separate Levels input, +0x48 |
| Curves | 0x1010ee3f8 | From histogramType | Separate inspector |
| Exposure Evaluation | 0x101116730 | 5 | Capture sampler |

The call at 0x1010f1ff4 reads `levelsChannelMode`. It converts any nonzero channel into type 2 before calling `setHistogramType:`. In ImageCore, follow the jump table of `CTileExecutionManager::GetPreviewHistogram` at 0x1aff394 back to the destination pointers passed into `GetSamplerImages` at 0x156a838. The individual processing path passes output 13 at 0x1555aa8 and 14 at 0x15563cc. The `CUtil::OutToStr` table at 0x1ae562e identifies these as `potSamplerLevelsSeparate` and `potSamplerLevels`. The alternate path derives several results from one source with LUTs.

The values 256 and 256 passed by `HistogramJob::Run` at 0x151c798 describe the histogram width and height. They do not determine the resolution of the sampled photograph.

## OpenC1 data flow

A visible Viewer provides its developed crop to the Histogram panel before display transformations. At pixel zoom, the provider requests the overview to avoid flattening a large tiled PSB. With the Viewer hidden, the workspace mounts a sampler that develops the selection independently. A missing original can use the existing session or catalog proxy. If neither source is available the independent sampler clears its result.

Levels uses a different observable owned by the same adjustment controller. Its tab is local UI state. Changing it leaves the curve channel and history alone. Both Levels inputs preserve the geometry and exposure of a snapshot. The RGB input keeps separate channel adjustments. The individual channel input removes those adjustments as well. Both omit the common adjustment, downstream curves, color corrections and output proofing. These overrides apply to an analysis copy. The render and export settings remain intact.

Each observable accepts one background computation and one replaceable pending job. Requests in a single main queue turn share the last requested source. A variant change clears both models. Generation, selection, image path and document checks reject obsolete work. Publication updates the observing tools without invalidating the adjustment controller.

## Reproduction on macOS

```sh
swift build --package-path src
swift test --package-path src -c release --filter 'HistogramTests|ColorLUTLevelsTests|ViewerRenderPublicationTests|ExposureWarningTests'
```

1. On a disposable RAW copy, compare the four planes in Fit and at 100%, then change exposure and commit a crop. Only exposure and the accepted crop should change the distribution. Split comparison should leave the adjusted histogram intact. Repeat on a large PSB.
2. Hide the Viewer. With Levels on RGB, change the common midtone to 1.5. The final histogram should move while the Levels input holds. Change the red midtone to 0.6. Both should move. Undo and redo must recover both previous distributions.
3. Switch Levels to Red. Its input should now match the original separate input. Verify the Curves tab is unchanged. Choose another variant, switch back and immediately choose the second one again. Check the last result and clear the selection.
4. Repeat with a copied session preview under `Capture/CaptureOne/Cache/Proxies/<filename>.CR3.cop` and no corresponding original. Use a disposable session. Remove the preview from the test fixture and verify a new selection has no histogram.

## Scope of the comparison

The native bin comparison uses identical RGB8 samples for both implementations. OpenC1 currently renders sRGB samples with a maximum long edge of 512 pixels and ignores fully transparent pixels. The stage routing above is established from the original job types. The precise upstream color transform, sampler dimensions, resampling filter and interactions with local layers still require native frame comparisons. In particular, the tests of undo and channel isolation compare OpenC1 states and cannot measure the original RAW development error. The Curves and Exposure Evaluation rows describe reference behavior only.
