# Portrait selection and persistence

## Reference and scope

The 16.7.4.24 bundle contains the numbered thumbnail strip and All option in `enhanced_tooltip_retouch_selector.tiff`. The English strings include “Retouch Face Selector”, “Reset individual adjustments” and the exclusion of individual settings from styles. The local transcript `DovekbJytRQ.en.srt` at 01:53–02:38 shows a blemish edit on the first person followed by skin evening and texture on the second.

[Measured native structures](../Tools/NativeMaskReference/COMPOSITE_NOTES.md) describe the per-face list at ModelCore variant key 4, the 32-face bound at AppCoreShared 0x119b4, sixteen group fields and the individual overrides. These determine the precedence and routing tests. The native segmentation bitmaps, exact effect kernels, face ranking and storage format remain open under ID-52. The measured file and panel behavior below applies to OpenC1.

## How an edit reaches the image

1. The fixed panel requests an oriented thumbnail with a 1600-pixel maximum edge. The 16.7 face models run off the main thread with a Vision fallback when inference is unavailable. An empty successful prediction remains empty. A response belongs to a request ID, a database generation, a variant, an image and a path. A changed owner invalidates the response.
2. The UI presents up to 32 targets ordered by horizontal center. Each retains its original record index. The selected rectangle belongs to the variant's transient inspection state. Opening the panel or clicking a thumbnail leaves history, adjustment fields and files untouched.
3. At the first adjustment the controller stores geometry. Changing targets flushes pending edits on the old target. Comparing the edited fields against the last displayed values prevents a change to exposure from replacing independent skin or teeth amounts. All updates the changed field across faces. Reset individual removes the selected record's overrides so group values take effect again.
4. The builder resolves record values before group values and emits the active mask roles separately. The resulting operations accompany the sixteen editable local slots. Before excludes these operations. The two eye-specific amounts sum with the common value and clamp at 100. The current mask generator uses landmark ellipses, so the teeth region can include lips.
5. The camera conversion feeds a common Core Image intermediate for masked and unmasked Canon frames. Before this change, enabling a mask changed the rounding of unmasked pixels by up to 2/255. The intermediate can also change rounding on an unedited frame relative to the preceding build. Native mask guide destinations keep their own precision path.
6. With a saved pose, the Canon decoder and cached proxy provide top-down sensor rows. Both require a rotation sign conversion and a vertical reflection of the raw crop center for Core Image. The mask is transformed from the upright preview into sensor coordinates before the stored geometry. In the absence of a stored pose, the online decoder already applies EXIF. The offline proxy supplies its own EXIF fallback.

## OpenC1 document companion

The two inspected session schemas and 648 legacy settings files did not establish a native 16.7 per-face record encoding. Each edited variant uses a versioned JSON file at `.<database filename>.OpenC1/Portraits/<SHA-256 of variant UUID>.json` next to the database. Move this directory with its database and keep their names paired. Geometry includes normalized facial landmarks. Treat the companion as sensitive photo data. It contains no RAW or thumbnail bytes.

The loader accepts the expected version, variant, field set, range and geometry. An unreadable companion surfaces a warning while other images remain accessible. The transaction verifies the original bytes, stages the new payload and publishes it alongside mask and settings changes. A failed SQL write rolls back the file. Undo and redo publish the restored snapshot using the latest successful file revision. This protects against observed edit conflicts and write errors. A process crash between file publication and database commit still needs a recovery protocol. Native document interchange, catalog packaging and renaming do not yet transfer the companion automatically.

## Reproducing the checks on Apple silicon

Run from the checkout root with Xcode and the project's native libraries available. Use a local test directory containing copies of EOS R files 0D2A2856, 0D2A2835 and 0D2A2900 named `2856.CR3`, `2835.CR3` and `2900.CR3`. All three have EXIF orientation 8. The corresponding session variants 547, 526 and 591 have rotation 270 and no flip. Keep the photos out of source control.

```sh
swift test --package-path src -c release --filter 'Portrait|Retouch|VariantCanvasGeometryTests|ToolRegistryTests|ViewerProcessSettingsTests|DatabaseImageLoaderTests|StylesTests'
bash src/Tools/RetouchSelectorCheck/run.sh "$COPIES"
```

The [hosted check](../Tools/RetouchSelectorCheck/main.swift) isolates the workspace before opening an offscreen AppKit window. Each copy is imported into a fresh working document with two variants. The test clicks the first thumbnail, changes teeth brightness from 0 to 92, exports via BatchQueue, resets to zero and checks undo and redo. Vision independently locates the faces in the baseline PNG. The test compares decoded sRGB pixels at 800 × 1200, then closes and reopens the database, exports again and checks the other variant. Finally it exercises the transcript's two-person edit sequence and an individual reset.

Baseline on d3bbbcb8 with Vision and elliptical masks

| Copy | Document | Pixels changed inside first face | Second face | Outside both | Maximum RGB difference on 8-bit scale |
| --- | --- | ---: | ---: | ---: | ---: |
| 2856 | Session | 333 | 0 | 0 | 59 |
| 2835 | Catalog | 237 | 0 | 0 | 63 |
| 2900 | Session | 141 | 0 | 0 | 60 |

All three zeroed exports matched their original pixels. All three reopened exports matched their edited pixels. The first Release run took 1788, 453 and 388 ms to show the faces, including run loop waits. The initial exports took 3357, 1795 and 1727 ms. Warm edited exports took 133, 128 and 126 ms. Reopened exports took 128, 128 and 135 ms in the same process. These times depend on the machine, Vision warmup and the source cache. The test measures spatial isolation and repeatability. A Capture One 16.7 reference run is still required for numerical portrait parity.

## Comparing the detector to 16.7.4.24

The [detector](../Sources/ImageCore/AI/PortraitDetector.swift) uses the local FaceDetectionFP16-640 and FaceDetectionFP16-1080 compiled models in ImageCore/Resources. These resources are ignored by Git. The app uses Core ML directly. Only the [reference executable](../Tools/RetouchSelectorCheck/reference.mm) loads the original frameworks. The shell checks their arm64 UUIDs. The two processes read the same copies via ImageIO with orientation applied and the longest edge capped at 1600. The comparison uses a private binary file in a temporary directory, removed at exit.

```sh
bash src/Tools/RetouchSelectorCheck/run.sh --detector \
    "$COPIES"/{2856,2835,2900}.CR3 "$SINGLES"/{2418,2482,2575,2600}.CR3 "$THUMBS"/*.cot
```

The optional additional inputs are four copied 0D2A frames and 65 JPEG thumbnails from the same EOS R shoot. Passing the three duo copies alone checks 114 fields. Each face has 19 binary32 values in IC_DetectFacesInBitmapV2 order, including both mouth corners, the inferred head center, confidence, importance and scale. The thumbnail strip keeps its horizontal ordering independent of the inference order. Persisting the landmarks and face scale allows old Vision records and new model records to coexist without another detection pass.

### Reconstruction details

- The arm64 getFaceBoxes path at 0x101a23c uses the original bitmap dimensions to test for a box wider or taller than 200 pixels. In the absence of such a box it retries at 1080. The port skips identical passes for inputs already within 640. A 1067 × 1600 thumbnail produces a 427 × 640 or 720 × 1080 raster, padded at right and bottom.
- FaceDetectionProcessing uses planar RGB with mean (0.485, 0.456, 0.406) and standard deviation (0.229, 0.224, 0.225) at 0x1ae7240 and 0x1ae7260. The detector uses two anchors per cell at strides 8, 16 and 32. The 1080 grid includes partial cells. At 0x120a460 scores must exceed 0.2. At 0x120ae28 overlaps greater than 0.3 suppress candidates using inclusive pixel areas. The two native sorts favor lower anchor indices on ties. Reversing this choice changed 187 fields on the first 68 inputs.
- The head center and scale are derived before normalizing the coordinates. Scale is the largest of the eye spacing divided by 0.46 and the two distances from each eye to the mouth midpoint divided by 0.54, relative to the longest raster edge. The raw comparison includes candidates outside the image. Only fully contained rectangles enter the selector.

### Measurements before semantic masking

The Release comparison on Apple silicon found 85 detections across 72 images, with no difference in any of 1,615 fields. Ten inputs had empty results. This measures agreement with the reference, including its false positives. Median detection time on the 65 thumbnails was 68.71 ms for the original API and 32.32 ms for Swift. On the first three CR3s those times were 192.13, 289.62 and 35.35 ms for the original and 176.91, 309.26 and 39.81 ms for Swift. Timings exclude ImageIO, include different bitmap preparation work and depend on model warmup.

The selector check changed 418, 393 and 185 pixels inside the selected face after replacing Vision. No changes were observed on the other face or the background. Resets, undo, redo and reopen passed. Face localization alone does not establish correct segmentation of teeth, eyes or skin.
