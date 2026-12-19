# EOS R development measurements for ID-60

## Reproduction

The [native host](../Tools/NativeLCCReference/develop.cpp) requires the arm64 16.7.4.24 ImageCore binary with UUID DFACE8CC-189A-3559-BF5B-A7A652FFCBBB. The [comparison host](../Tools/NativeLCCReference/precision.swift) uses the Release ImageCore build. On this workstation the installed copy of CanonEOSR-Auto.fcrv, CanonEOSR-ProStandard.icm and sRGB Color Space Profile.icm matched the reference bundle byte for byte. Use an unused private directory on a volume with at least 12 GiB free. It retains the four RAW copies, calibration archives, native pixel data, checksums and test executables.

```sh
swift test --package-path src -c release --filter LCCPrecisionTests
bash src/Tools/NativeLCCReference/precision.sh native "$WORK" \
    "$COPIES/sample.CR3" "$COPIES/portrait.CR3" "$COPIES/check2364.CR3" "$COPIES/check2805.CR3"
bash src/Tools/NativeLCCReference/precision.sh compare "$WORK"
```

The optional XCTest inputs use CAPTURE_LENS_FIXTURES with 2310.CR3 and 2420.CR3, and OPENC1_LCC_RECOVERY_FIXTURES from the [historical session check](lens_cast_calibration.md#historical-session-with-two-original-settings-files). Use 2310 as target.CR3 and generate first.lcc from that same image with flags 1 for the green-channel check.

Pair A uses 3087 as reference and 2310 as target. Pair B uses 2364 and 2805. These are ordinary photographs. Profile generation in the isolated host reports no loaded camera configuration and returns status 45 (clipping) for all four profiles. Each profile still contains a usable table for a differential test. The rendering host separately loads the bundle configuration, sets the camera defaults, disables rotation, flip and dust, and explicitly supplies the file paths and profile count. Verify the run has no fallback warnings in the rendering logs. The neutral and color-only results repeat across both grid choices. Only Uniform Light uses the finer grid.

The first two columns of measurements compare the full source-oriented RGB16 guides. Guide 20 is the early automatic mask output. Guide 23 is the later Luma Range output with the engine's fixed output profile. They describe different processing stages. The sRGB column compares the public ICP_ProcessToBitmap ARGB8 output with an explicit sRGB readback of OpenC1's export graph. The [desktop workflow](../Tools/NativeLCCReference/workflow.swift) separately exercises actual PNG files. No claim about native recipe encoding follows from a bitmap comparison.

## Results

The production code was a4794907 and the test harness was committed as eee9371d. Each cell gives **different components / maximum absolute error / median absolute error** over 90,316,800 RGB components, including exact matches. Alpha and row padding are excluded. Both guides use 16-bit units. The last column uses 8-bit units. Percentages are the requested Uniform Light amount.

| Pair | Grid | Cast | Light % | Guide 20 | Guide 23 | sRGB |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| A | standard | off | 0 | 89,278,680 / 34,908 / 26 | 90,234,860 / 52,332 / 325 | 73,325,331 / 255 / 2 |
| A | standard | off | 25 | 89,901,114 / 55,254 / 66 | 90,262,661 / 64,756 / 507 | 78,143,976 / 255 / 2 |
| A | standard | off | 100 | 83,139,795 / 65,535 / 262 | 90,248,243 / 65,535 / 471 | 75,657,798 / 255 / 2 |
| A | standard | on | 0 | 89,261,555 / 35,090 / 26 | 90,253,985 / 54,985 / 433 | 75,943,877 / 255 / 2 |
| A | standard | on | 25 | 89,896,027 / 56,230 / 65 | 90,277,746 / 64,450 / 719 | 81,063,819 / 255 / 3 |
| A | standard | on | 100 | 81,022,848 / 65,535 / 239 | 90,233,797 / 65,535 / 704 | 81,941,561 / 255 / 3 |
| A | wide | off | 0 | 89,278,680 / 34,908 / 26 | 90,234,860 / 52,332 / 325 | 73,325,331 / 255 / 2 |
| A | wide | off | 25 | 89,900,749 / 56,679 / 66 | 90,262,543 / 64,840 / 507 | 78,127,021 / 255 / 2 |
| A | wide | off | 100 | 83,152,772 / 65,535 / 263 | 90,247,443 / 65,535 / 467 | 75,542,198 / 255 / 2 |
| A | wide | on | 0 | 89,261,555 / 35,090 / 26 | 90,253,985 / 54,985 / 433 | 75,943,877 / 255 / 2 |
| A | wide | on | 25 | 89,894,699 / 55,767 / 65 | 90,277,889 / 64,552 / 720 | 81,069,705 / 255 / 3 |
| A | wide | on | 100 | 81,029,308 / 65,535 / 239 | 90,233,075 / 65,535 / 698 | 81,838,141 / 255 / 3 |
| B | standard | off | 0 | 88,329,635 / 23,239 / 163 | 89,247,695 / 56,523 / 615 | 76,757,239 / 206 / 3 |
| B | standard | off | 25 | 80,760,368 / 37,034 / 221 | 90,261,558 / 63,221 / 577 | 80,197,327 / 245 / 3 |
| B | standard | off | 100 | 65,321,542 / 65,535 / 604 | 90,270,112 / 65,535 / 310 | 78,687,721 / 255 / 1 |
| B | standard | on | 0 | 89,130,748 / 29,783 / 173 | 89,541,252 / 51,437 / 734 | 76,519,671 / 219 / 3 |
| B | standard | on | 25 | 80,852,195 / 47,461 / 225 | 89,773,300 / 61,411 / 722 | 80,949,297 / 243 / 3 |
| B | standard | on | 100 | 65,735,407 / 65,535 / 603 | 89,440,692 / 65,535 / 310 | 73,908,728 / 255 / 1 |
| B | wide | off | 0 | 88,329,635 / 23,239 / 163 | 89,247,695 / 56,523 / 615 | 76,757,239 / 206 / 3 |
| B | wide | off | 25 | 80,455,623 / 36,029 / 227 | 90,263,462 / 63,566 / 572 | 80,112,030 / 246 / 3 |
| B | wide | off | 100 | 60,077,852 / 65,535 / 522 | 90,288,621 / 65,535 / 313 | 82,574,203 / 255 / 1 |
| B | wide | on | 0 | 89,130,748 / 29,783 / 173 | 89,541,252 / 51,437 / 734 | 76,519,671 / 219 / 3 |
| B | wide | on | 25 | 80,650,045 / 46,174 / 232 | 89,820,063 / 61,962 / 713 | 80,941,481 / 245 / 3 |
| B | wide | on | 100 | 58,583,931 / 65,535 / 472 | 89,418,282 / 65,535 / 310 | 77,203,842 / 255 / 1 |

Across 24 separate processes, Viewer and export readback in OpenC1 matched for all 2,167,603,200 RGB16 components. Repeating the Viewer request within each process also reproduced the complete RGBA16 data. These are internal checks. The neutral cases already differ from ImageCore 16.7 at the earliest guide. The maximum differences include saturated codes. ID-77 covers decoding and interpolation through the early guide. ID-78 covers camera response, profile conversion and output at equal inputs.

## Timing

Times in milliseconds include rendering and readback in OpenC1. Native times cover the respective synchronous call, excluding file writes. Both series ran alongside parts of the build or test suite. Each process computed the two guides first. The first request to the Viewer starts a separate camera pipeline. Later calls share the original decode. The cached timings exclude file encoding and represent different work from a fresh native render.

| Operation | Minimum | Median | Maximum |
| --- | ---: | ---: | ---: |
| Native guide 20 | 525.298 | 707.855 | 1,483.265 |
| Native guide 23 | 589.096 | 800.847 | 1,526.287 |
| Native bitmap | 599.025 | 871.740 | 1,512.785 |
| OpenC1 guide 20 | 1,835.689 | 2,142.813 | 2,528.244 |
| OpenC1 guide 23 | 1,703.957 | 1,977.676 | 2,198.095 |
| Viewer first | 1,668.304 | 1,935.733 | 2,130.810 |
| Viewer repeat | 55.344 | 290.236 | 308.631 |
| Export graph | 57.870 | 290.832 | 303.414 |
| sRGB readback | 49.869 | 281.539 | 313.662 |

## Isolating the previous rounding step

A second Release comparison used the same Swift code including the corrected illumination placement. Only RawSensorBridge.c.o came from the parent revision. All twelve cases without Color Cast had identical error statistics. The real-image unity test also checks the actual pixels independently.

| Mean absolute error change with Color Cast | Mean change over 12 cases | Smallest | Largest | Cases closer to native |
| --- | ---: | ---: | ---: | ---: |
| Guide 20, RGB16 | −0.08822 | −0.53994 | +0.08915 | 6 |
| Guide 23, RGB16 | +1.82627 | +0.64552 | +3.15584 | 0 |
| Bitmap, sRGB8 | +0.00735 | −0.00473 | +0.01986 | 4 |

Each change subtracts the old mean absolute error from the new one. The early guide improved on pair A and worsened on pair B. Both targets had slightly lower sRGB error under color-only correction and higher error with combined illumination. Preserving sensor codes removes a measured source of quantization. It does not consistently improve the final color match. Use the complete residuals in ID-77 and ID-78 before attributing these changes to any one downstream operation.

To reproduce the control, extract RawSensorBridge.c and its header from 1b41a757 into a private directory. Compile that file with the same LibRaw installation. In a separate copy of the comparison script, replace just the path ending in RawSensorBridge.build/RawSensorBridge.c.o in the temporary link file with the absolute path of this object. Keep all other objects and the native raster directory fixed. Leave SwiftPM's products untouched.

```sh
git show 1b41a757:src/Sources/RawSensorBridge/RawSensorBridge.c > "$CONTROL/RawSensorBridge.c"
git show 1b41a757:src/Sources/RawSensorBridge/include/RawSensorBridge.h > "$CONTROL/RawSensorBridge.h"
clang -O3 -fPIC -c "$CONTROL/RawSensorBridge.c" $(pkg-config --cflags libraw_r) -o "$CONTROL/RawSensorBridge.c.o"
```
