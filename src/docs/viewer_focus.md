# RAW Focus Mask in the Viewer and Browser

## What the reference does

The local help article *The Focus Mask* restricts the display to RAW variants and says that sharpening does not affect the mask. The 16.7 main menu item TfA-cx-Mvh has no key equivalent. FocusPrefPaneView.nib binds the threshold to 200–500 and the opacity to 0–1. UserDefaults.plist sets 250, 0.4, green and initially hidden. Preference changes do not edit the photograph.

| Reference in the arm64 build | Observable rule |
| --- | --- |
| AppCoreShared 0x17de34, POOverlayMaskSettingsFiller | Store threshold, tint and truncated opacity × 255. |
| ImageCore 0x1154b88 through 0x1154bbc | Transfer the enabled flag, threshold, color and opacity to extended settings at offsets 0xc4 to 0xd8. |
| ImageCore 0x1574b84 | Decode the high frequency JPEG as a single channel. |
| ImageCore 0x1464d6c through 0x1464d84 | Convert the integer threshold to Float and multiply by 0x3e4ccccd (0.2). |
| ImageCore 0x1468dfc through 0x1468e5c | Interpolate four neighboring bytes. Set bit 0x4000 only when the result strictly exceeds the cutoff. |
| ImageCore 0x1312500 | Exposure warning flags have priority over the focus mask. |

The .cof file is a monochrome JPEG. Feeding its bytes through an sRGB transfer function changes the result. OpenC1 decodes them as grayscale samples and uses an alpha plane to keep them independent of the working space. The camera orientation is applied once. For a native canvas the geometry mapping owns that orientation. The Viewer uses the settings of the published frame, including the temporary uncropped geometry while editing a crop. Quick Look thumbnails and offline thumbnails are upright originals, so their overlays use that same geometry. Live View keeps its separate edge detector.

A session stores the pair under CaptureOne/Cache/Proxies. A catalog uses Cache/Previews under the persisted sidecar path. The file names retain the original extension before .cof and .cop. The actor caches at most 48 signals and 48 MiB of sample data. File identity includes the original and both auxiliaries. A late reply cannot transfer the mask between images or documents.

## Reproduction on disposable data

Run `swift test --package-path src --disable-automatic-resolution -c release --filter 'FocusMask|ViewerExposureWarningTests|ViewerRenderPublicationTests'`. The tests cover the cutoff, opacity, registration, crop, mirror, rotation, pan, comparison, color persistence, invalid input and Live View edges.

1. Copy a portrait RAW and its two matching files into a temporary session, preserving the file names. Create a second copy with only the proxies. Keep the referenced original offline for the second session.
2. Decode the .cof with `djpeg -grayscale`. For the P5 output with three header lines, count each byte b in the raster where 5 × b exceeds the slider value. Use 200, 250 and 500. The count is measured on the signal grid. A window fitted to another size samples different points.
3. Enable View → Focus Mask, set green at full opacity and read the overlay at its own extent using RGBA8. Read every fourth byte starting at index 3. Use a four-byte aligned row stride. Compare the count before and after sharpening, a quarter turn, switching variants and a return to the original. Check the same sources in the Browser. Set opacity to zero, then toggle the command off.
4. Crop the central half on both axes and request 100% in the Viewer. Compare alignment against the cropped image. Switch to an RGB PSB and verify that the displayed graph has no focus overlay. Compare decoded PNG exports with the option on and off, holding recipe, scale and adjustments fixed.

## Remaining numerical work

The signal without a .cof uses differences in green from an unsharpened camera decode. Native CImgOpFindHighFreqGrey16 instead reads green samples from the sensor mosaic, includes ISO-dependent processing and writes a lossy JPEG. Reproducing that generation stage needs separate measurements. Agreement at the native .cof dimensions also leaves subpixel registration, camera-specific geometry, and interpolation at arbitrary zoom to compare with the original application's rendered frame.

On a 1000 × 667 portrait cache, the independent JPEG raster and the hosted Viewer returned 35,500, 16,915 and 24 active samples at 200, 250 and 500. Both online and offline paths gave those counts. The second cache had a maximum byte of 37 and stayed empty throughout. With its matching RAW alone the approximation produced 2,072, 1,337 and 282 samples. This is a known mismatch. Three PNG comparisons of 1,204,224 pixels each were identical across visibility changes.
