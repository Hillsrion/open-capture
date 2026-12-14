# Black & White inspector and split toning

The session inspector uses the two tabs in `Base.lproj/BlackAndWhiteInspectorTool.nib/designable.nib`. The tutorial `gxN06hiR0bE` at 00:57–01:04 and `yt_downloads/frames/gxN06hiR0bE/frame_03.jpg` show the same ordering. Color Sensitivity has six signed controls ranging from −100 to 100. Split Tones places Highlights above Shadows, each with a hue in degrees and saturation in percent. Both tabs use the same enable flag. OpenC1 stores a tab click under `BlackAndWhiteInspectorToolSelectedTab` in the workspace. Mounting the view only reads that preference. The persistence key is an OpenC1 convention.

| Group | Stored attributes | Process settings |
| --- | --- | --- |
| Highlights | ZBW_ST_HL_HUE and ZBW_ST_HL_SAT | splitToneHighlightHue and splitToneHighlightSaturation |
| Shadows | ZBW_ST_SH_HUE and ZBW_ST_SH_SAT | splitToneShadowHue and splitToneShadowSaturation |

The scalar bindings edit AdjustmentToolController directly. Its compatibility adapter reads pairs of hue and saturation, writes only the components that changed and ignores lightness. The adapter shares the model's objectWillChange publisher and is cached weakly while a client retains it. These are variant settings even when a local layer is selected. Reset targets the enable flag, six sensitivities and four tint values. NativeAdjustmentPersistenceTests checks the COS inside an EIP, SQLite reload, undo and redo with a selected adjustment layer. The mask, local highlights and global exposure survive the reset.

## Why the panel could crash unrelated tests

The earlier inspector synchronized two copies of each setting with reciprocal Combine subscriptions. Published properties send before committing a new value. The local wheel's setter could therefore trigger the scalar's setter again while the first assignment was still in progress. A strong reference in each direction also kept the inspector active after the view was removed. An undo notification from a later Levels test called refreshToolValues on other adjustment controllers. The resulting stack overflow occurred in setupSplitToningSync.

On de684314, constructing an AdjustmentToolController, retaining its blackAndWhiteController, then assigning 28 to bwSplitToneHighlightHue reproduced the cycle independently of Levels. A counter on objectWillChange stopped at nine notifications for one assignment. On the corrected path the corresponding property publishes once. The test also checks an edit to hue 32 and saturation 22, reassigning identical values, shadow edits, reset, closing a panel, switching variants and a mounted undo and redo.

Run `swift test --package-path src --disable-automatic-resolution -c release --filter 'BlackAndWhiteToolTests|ToolRegistryTests|ViewerHistogramTests'`. The registry suite mounts all panels and the subsequent Levels test exercises the original notification sequence.

## Pixel path

With the ID-45 kernel, setting saturation to 65 for hues 210 and 32 changed zero bytes on an sRGB ramp. In ID-46, `BlackAndWhiteOperation` feeds the linearized gray to a 256 × 256 lookup image. The row is the high byte of the rounded 16-bit code. Core Image measures from the bottom, so the bitmap row has to be inverted. Both coordinates address pixel centers. The kernel restores premultiplied alpha. If the tool is disabled it passes the source through. With both saturations below 0.0001, it retains the existing monochrome path.

The arm64 CPU reference is `CImgOpBlackWhiteV8_splittone`. Offsets below are relative to the inspected ImageCore image base.

- `GetSplittoneParam` at 0x136e968 and `SetParameters` at 0x136ecd8 convert the two hues and saturations to RGB with a power of 2.2. The shadow pivot uses the luminance of the shadow color at 10% intensity. The upper pivot uses the largest highlight component.
- `Run` at 0x136ee30 interpolates using integer coefficients with 13 fractional bits. `ComputeTables` at 0x13701dc truncates the double-precision inverse power function. The isolated test has no upstream scaling and no destination transform. Its output uses Adobe RGB (1998), identified from the embedded profile at 0x1b03180.
- Each operation retains just the last table. All four settings participate in the stage key. Active split toning defers rasterization past the half-float tile cache. The Metal Viewer, comparison, inspection surfaces and export writer select a shared RGBAf context for toned frames. Ordinary frames keep their previous context. The working precision is independent of the bit depth of the final display or file.

## Reproduction on Apple silicon

From the repository root, use a temporary directory and a copy of the input. The test-only reference rejects a different ImageCore UUID. The application does not invoke this adapter.

```sh
out=$(mktemp -d)
frameworks="$PWD/Capture One.app/Contents/Frameworks"
clang++ -O2 -std=c++17 -Wl,-rpath,"$frameworks" src/Tools/NativeSplitToneReference/main.cpp -o "$out/tones"
"$out/tones" "$frameworks/ImageCore.framework/ImageCore" 241 8 37 8 > "$out/ramp.rgb"
shasum -a 256 "$out/ramp.rgb"
cp "$CR3" "$out/sample.CR3"
CAPTURE_FULL_RESOLUTION_RAW_TEST_IMAGE="$out/sample.CR3" swift test --package-path src --disable-automatic-resolution -c release --filter 'SplitToneTests|BlackAndWhiteToolTests|ToolRegistryTests|ViewerHistogramTests|NativeAdjustmentPersistenceTests'
```

The first digest is `5718f1c9f447ccfda6458793abb9f93969c5039d4dfb223aa478635a8c6f8f24`. The five reference runs in SplitToneTests cover 983,040 interleaved little-endian RGB16 values. They include separate shadow and highlight tints and full saturation. The production context test renders all 65,536 gray codes back to Adobe RGB16 for the first setting. The RAW test repeats the comparison on linear levels sampled from a developed copy at 512 pixels on the long side.

In the four EOS R samples, half-float processing differed by up to 67 codes out of 65,535. The RGBAf path matched all 2,101,248 channel values at the same input levels. For the hosted check, open a copied CR3, enable black and white, select Split Tones, set Highlights to 37 and 8 and Shadows to 241 and 8. Export a PNG at width 512. Set both saturations to zero in one history entry, repeat the export, undo and repeat. Compare decoded pixels and the same 256 × 256 region sampled from the Viewer graph using its rendering context. Both arrays change and then return to their initial bytes.

These comparisons isolate the tint operation at equal luminance. They do not measure sensor development, the six sensitivity responses, noise reduction, native upstream scaling or the destination ICC transform against the full application. ID-49 tracks the upstream conversion.
