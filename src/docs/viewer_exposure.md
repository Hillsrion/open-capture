# Viewer exposure warnings

## Pixel decisions

In Capture One 16.7 arm64, ImageCore `CImgOpThreshold::SetParameters` at 0x14dcfcc converts the upper preference H to H × 256 and the lower preference L to L × 256 + 127. Its `Run` loop at 0x14dd234 uses the maximum of the three 16-bit samples. A pixel at or above the upper limit gets bit 1. A pixel at or below the lower limit gets bit 2 if shadow warnings are enabled. `CImgOpApplyAlpha` at 0x1312500 selects highlight, shadow and focus tints in that order. This matters for saturated colors and focus edges.

OpenC1 uses an encoded sRGB sample for the comparison. The half-code boundaries are equivalent to rounding each component to the nearest 16-bit value. They avoid false negatives from a linear working space conversion at the exact upper threshold. The original source alpha is preserved. Matching the threshold operation on equal RGB samples does not establish that the camera profiles, proofing pipeline or the RAW development upstream are identical.

| H | L | First highlighted code | Last shadow code |
| --- | --- | --- | --- |
| 250 | Off | 64,000 | None |
| 250 | 0 | 64,000 | 127 |
| 155 | 100 | 39,680 | 25,727 |
| 255 | 12 | 65,280 | 3,199 |

## Presentation and state

`COViewerView` takes the display settings from `COPreferenceManager` and `AppCommandCenter`. `COClippingOverlayManager` holds an immutable snapshot for each draw. `ViewerViewportPresentation` evaluates the operation on the developed graph of each side of a comparison before adding letterboxing. Core Image can request just the visible source tiles. The original graph remains the presentation identity used by the repair tools. The histogram, Navigator and export queue receive no warning tint.

The native defaults in `UserDefaults.plist` provide red at 250 with blue shadows disabled at 0. Custom RGB colors are stored as JSON strings using the keys read by AppCoreShared at 0x1aa2fc–0x1aa458. Only changed preferences are written. The command does not edit the selected variant. In `KeyboardShortcuts/Default.plist`, `toggleExposureWarningsEnabled:` is ⌘E, `openExportDialog:` is ⇧⌘D and J is assigned to annotations.

## Reproduction

Run these commands from the repository root on macOS with the Swift package dependencies installed.

```sh
swift build --package-path src
swift test --package-path src --disable-automatic-resolution -c release --filter 'ExposureWarningTests|HistogramTests|FocusMaskRendererTests|ViewerViewportPresentationTests'
```

1. On a disposable copy of a RAW, reset the exposure warning preferences and turn off comparison. Toggle the toolbar warning, then ⌘E twice. The orange button follows the state. Check that the histogram, photo settings and undo history stay unchanged.
2. With a bright area in the image, change the upper level from 250 to 200. Its warning should expand. Restore 250 and raise exposure. Enable shadows at 40, lower exposure, then increase HDR Shadows. Compare the number of colored pixels at fixed zoom and drawable size.
3. Switch variants, enable Before/After, move the divider and zoom to 100%. The two sides follow their own image. Dark margins must never acquire a shadow warning. Repeat on a large PSB. Disable the command and verify both colors disappear.
4. Save custom colors and levels, reopen preferences and verify their values. Export the same variant to two PNG files with only the display command changed. Decode and compare the pixel planes. The automated test uses a high-contrast synthetic image to isolate this invariant.
5. The local visual references are `yt_downloads/frames/nZTd0ykfs1A/frame_0010.jpg` and `frame_0045.jpg`. The transcript covers toolbar activation, the optional shadow row, color selection and threshold feedback. The full preferences window also contains other tool settings outside this ticket.
