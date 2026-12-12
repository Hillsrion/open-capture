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


## Generating a missing signal on the EOS R

An existing monochrome cache takes precedence. For a Canon EOS R CR3 with the validated 6720 × 4480 RGGB crop and 14-bit maximum, OriginalImageInput can pass either a file path or a RAW member of an EIP to RawSensorBridge. The detector never consumes the variant's RGB render. It reads the green at odd columns of row 8y and the green at even columns of row 8y + 1. Samples retain their black pedestal and are multiplied by four. The halo reflects 40 horizontal samples and five **packed** rows on each side.

The arm64 operation CImgOpFindHighFreqGrey16::Run at 0x13f9c90 takes an interleaved RGB16 buffer. ExtractGreen16s reads the second word of each triplet. The production implementation supplies that channel directly. The packing and scale above were inferred by comparison against matching caches. The test adapter can replay the operation independently of the app.

- SetParameters at 0x13f9070 supplies the gain and ISO factor. With unit gain, halve green values. At ISO 800 or above, apply a 3 × 3 integer mean. Missing ISO defaults to 1600.
- Form the backward horizontal absolute difference. Calculate the local mean over x − 8 through x + 7 with bias 8. Track the extrema of these means over 17 columns and three packed rows at step eight. Apply the luminance lookup, integer scaling, saturation and division by the larger of 200 and a quarter of the range.
- Filter vertically with three taps at σ = 0.6 and horizontally with 49 at σ = 14.4. Round after each pass. Keep multiplication and addition separate. Allowing fused instructions changed 16 of 15,052,800 responses in four frames.
- CImgOpResize::Run calls ICPP_ResizeBilinear_16u_C1R. For each 64 × 64 destination tile, map its half-open interval [a, b) to [floor(a × s), ceil((b + 1) × s)), clipped to the response. Use 6.72 horizontally and 6.72 / 8 vertically. Map pixel centers within this rectangle. Interpolate through adjacent rows across tile boundaries, reflecting at the frame edges only. Round positive ties upward. Rounding the frame height to 667 before computing vertical scale shifts the mask.
- CreateFileHighFreqImageProxy at 0x155abec encodes a grayscale JPEG at quality 80. The generated signal makes this round trip in memory before thresholding. No auxiliary file is created or overwritten.

### Repeating the comparison

Use an arm64 Mac with the inspected 16.7 framework. The adapter checks the Mach-O UUID. It is built separately and is never linked to the application. In a disposable Capture folder, copy only EOS R originals with matching CaptureOne/Cache/Proxies files. Set CAPTURE_FOCUS_TEST_PAIRS to that folder. From the repository root run

```sh
frameworks="$PWD/Capture One.app/Contents/Frameworks"
export CAPTURE_NATIVE_IMAGECORE="$frameworks/ImageCore.framework/Versions/A/ImageCore"
export CAPTURE_NATIVE_FOCUS_REFERENCE="$(mktemp -d)/focus"
clang++ -O2 -std=c++17 -Wall -Wextra src/Tools/NativeFocusReference/main.cpp \
  -Wl,-rpath,"$frameworks" -o "$CAPTURE_NATIVE_FOCUS_REFERENCE"
swift test --package-path src --disable-automatic-resolution -c release --filter FocusMaskGenerationTests
```

The two live comparisons require the adapter and the test folder respectively. The other three tests include frozen SHA-256 digests of the native operation and of cjpeg and djpeg output, malformed inputs and a synthetic raster across tile boundaries. For an independent check before reduction, interleave the padded green plane described above with zero red and blue in little-endian RGB16. Pipe it to the adapter with arguments `"$CAPTURE_NATIVE_IMAGECORE" 6720 560 8 1 ISO`, replacing ISO with the frame sensitivity. Compare the 7,526,400 output bytes to OpenC1FocusResponse before calling OpenC1ReduceEOSRFocus.

### Real frames

In the focused Release test, first requests through the actor took 257–373 ms per frame including RAW decode and the JPEG round trip. This measures a cold application cache with an uncontrolled OS file cache. Each of the four copied frames has EXIF orientation 8. The counts below are on the sensor-axis 1000 × 667 grid. Every decoded byte matched across 2,668,000 comparisons. The uncached 2000 ISO frame previously yielded 2,072, 1,337 and 282 active samples.

| ISO | Threshold 200 | Threshold 250 | Threshold 500 |
| ---: | ---: | ---: | ---: |
| 100 | 35,500 | 16,915 | 24 |
| 400 | 102,063 | 57,771 | 0 |
| 1250 | 13 | 0 | 0 |
| 2000 | 0 | 0 | 0 |

Other cameras and unsupported layouts still use an approximate green difference detector when no cache is available. The measurements do not establish parity for other sensitivities, camera-specific gain or ISO overrides, other orientations on real frames, or the final interpolation of the native Viewer at arbitrary zoom.
