# Capture One Feature History & Architectural Milestones

This document provides a comprehensive historical overview of Capture One's evolution. It serves as a mapping guide to identify legacy vs. modern logic during the reconstruction process.

## 1. Early Era & Core Foundations (v4 - v11)

### Capture One 4 (2007) - Modern Era Genesis
- **Redesigned UI:** Complete overhaul of the interface.
- **DSLR Expansion:** Shift from medium format only to broad DSLR support.

### Capture One 6 (2010) - Local Adjustments & Mobile
- **Local Adjustments:** First implementation of brushes and localized editing logic.
- **Capture Pilot:** Introduction of wireless iOS tethering/viewing logic.
  - *Keywords:* `CapturePilot`, `WirelessTethering`.

### Capture One 7 (2012) - The Catalog System
- **Catalogs (DAM):** Major architectural shift adding a Digital Asset Management system alongside Sessions.
  - *Keywords:* `Catalog`, `CollectionBase`, `MOCollection`.
- **Live View:** Remote sensor feed for tethered DSLRs.

### Capture One 8 (2014) - Layers & Retouching
- **Repair Layers:** Dedicated **Clone** and **Heal** layer types.
  - *Keywords:* `RepairLayer`, `CloneLayer`, `HealLayer`.
- **Film Grain:** High-quality grain simulation algorithm.

### Capture One 9 (2015) - Metadata & Engine 9
- **New Contrast Engine:** Reworked core processing algorithms.
- **Luma Curves:** Luminance-only curve adjustments.
  - *Keywords:* `LumaCurve`, `LumaAdjustment`.
- **Keyword Tool:** Rebuilt keyword management and hierarchy logic.

### Capture One 11 (2017) - Layer-Centric Architecture
- **Full Layer Compatibility:** Most adjustment tools became compatible with layers.
- **Layer Opacity:** Implementation of per-layer transparency control.
- **Annotations:** Ability to draw/write on images (metadata-linked).
  - *Keywords:* `Annotation`, `RefineMask`, `FeatherMask`.

## 2. Recent Major Milestones (v12 - v16.x)

### Capture One 12 (2018) - Advanced Masking
- **Luma Range Masking:** Parametric masking based on luminosity.
  - *Keywords:* `LumaRange`, `BrightnessMask`.
- **Plugin System:** Launch of the third-party extension architecture.
  - *Keywords:* `PluginCore`, `COPlugin`.

### Capture One 20 (2019) - Refined Color & HDR
- **Direct Color Editor:** Interaction-based color adjustments.
- **HDR Tool Expansion:** Addition of Black and White recovery logic.

### Capture One 21 (2020) - Pro Workflow & Speed
- **Speed Edit:** Hotkey-based adjustment logic.
- **ProStandard Profiles:** High-fidelity camera color science.

### Capture One 22 (2021) - Computational Photography
- **Panorama & HDR Merging:** Built-in DNG stitching and fusion.
  - *Keywords:* `PanoramaStitcher`, `HDRMerge`.
- **Auto Rotate:** AI-driven horizon leveling.

### Capture One 23 / v16.0 (2022) - Smart Automation
- **Smart Adjustments:** AI-powered Exposure/WB matching across images.
- **Cull View:** High-speed rating/tagging engine.

### Capture One 16.3+ (2023-2025) - The AI Era
- **AI Masking:** Subject and Background segmentation.
  - *Keywords:* `AISegmentation`, `SubjectDetection`, `BackgroundMask`.
- **Match Look (16.5):** AI reference-based color grading.

## 3. Core Architectural Pillars (Persistent)

### Data Management
- **Catalog vs. Session:** Two distinct modes of project management.
- **Variants:** The core non-destructive editing model (multiple versions per RAW file).

### Processing Engine
- **Engine Versions:** Legacy support for older processing engines (e.g., Engine 9, 10, 11, 12).
- **Hardware Acceleration:** Shift from OpenCL (legacy) to Metal (modern) GPU processing.

## OpenC1 reconstruction

### 2026-12-12 · Viewer exposure warnings · ID-20

Exposure warnings use the developed crop on each side of Before/After. The Viewer compares the largest encoded RGB component with 16-bit boundaries, keeps shadows optional and restores the levels and colors from preferences. The macOS default shortcuts are ⌘E for warnings and ⇧⌘D for the export dialog. See [the calculation and verification procedure](viewer_exposure.md).

### 2026-12-12 · Histogram and Levels inputs · ID-36

The Histogram panel can follow the selection while the Viewer is hidden. Levels samples its own input and keeps its RGB and individual channel tabs independent from Curves. See [sampler routing and validation](viewer_histogram.md).

### 2026-12-12 · Batch import and document switching · ID-38

Each imported image and its restored variants are committed before the browser reads them. Opening a different document stops the previous batch. A same-path reopen also invalidates pending writes. See [SQLite ownership during import](import_database.md).

### 2026-12-12 · RAW Focus Mask · ID-37

The Viewer and Browser read the grayscale focus cache in sessions and catalogs. Threshold, color, opacity and visibility persist across launches. The same signal follows a variant's geometry independently of sharpening, with exposure warnings taking priority. An uncached RAW uses an approximate detector. See [the reference comparison and limits](viewer_focus.md).

### 2026-12-12 · Thumbnail generation during batch import · ID-39

A Viewer refresh now reads the adjusted model once per main queue turn. Concurrent Quick Look and ImageIO requests for the same file version and size share one decode. Replacing the file invalidates the earlier result. See [the reproduction and delivery rules](thumbnail_requests.md).

### 2026-12-12 · EOS R Focus Mask without a cache · ID-40

For a supported EOS R original, the Viewer and Browser can now recover the 1000 × 667 signal from the RAW data when the .cof is absent. Existing caches still take precedence. The in-memory JPEG uses the same quality as the reference. See [the numerical checks and remaining sensor coverage](viewer_focus.md).

### 2026-12-12 · Tool availability · ID-22

The registry flags six disconnected tools as unavailable. Annotations and Layers now prompt for an image when selection is empty. The [mounted panel check](tool_registry.md) includes hidden tabs without changing the order of the visible ones.

### 2026-12-12 · Importer filter persistence · ID-43

Opening the filter inspector no longer saves the workspace or rescans the source folder. The panel retains the current picks on reopen. Changing a file type updates discovery. A duplicate policy change preserves the list. See [the reproduction](tool_registry.md).

### 2026-12-12 · Black & White inspector · ID-45

Changing the split toning wheels or restoring a variant no longer recursively republishes the same controls. The inspector follows undo and redo directly from the adjustment model. The [rendering check](black_and_white.md) records the remaining difference in the pixels.

### 2026-12-14 · Output adjustments and export queue · ID-28

The Export palette and the standalone window now share recipe controls and the process action. The selected recipe controls crop handling and screen or print sharpening. Checked recipes determine the jobs. The queue can be paused before the first job and is shared by the document's tools. Resampling extends the source at the edges before output sharpening. See [validation and remaining differences](export_adjustments.md).

### 2026-12-14 · Black & White split toning · ID-46

The inspector now has Color Sensitivity and Split Tones tabs. Highlight and shadow settings affect the Viewer and file output. The settings stay on the variant when a local adjustment is selected. Reset preserves unrelated adjustments. See [the reference comparison and scope](black_and_white.md).

### 2026-12-15 · Default workspace and Retouch tab · ID-44

The bundled default session includes the seventh tab and the two hidden negative-film palettes. Existing custom layouts retain their own order. The sidebar can show all seven tab icons at 200 points. The controls for teeth and eyes open from the 16.7 identifiers. Resetting those panels or the skin controls preserves exposure and crop. See [the layout comparison and unavailable panels](tool_registry.md).

### 2026-12-15 · Workspace selection and named copies · ID-53

Window > Workspace lists all eight layouts in the 16.7 order and discovers saved layouts. Existing document toolbars and secondary palette selections follow the choice. An edit resumes separately from a named copy. Leaving a focused numeric field during a workspace switch preserves the original adjustment precision and photo history. See [workspace checks](tool_registry.md).

### 2026-12-17 · Individual portrait adjustments · ID-50

The Retouch palette now presents All and one thumbnail per detected face. Each variant keeps its own target and independent adjustments. Undo, redo, reset, session and catalog reopen, and PNG export are covered by the [portrait selection checks](portrait_selection.md). OpenC1 stores its own companion and reconstructs feature masks from landmarks. ID-52 tracks native segmentation and document compatibility. Saved EOS R rotation and crop now use the same scanline convention online and offline.

### 2026-12-18 · Per-face masks and visibility · ID-52

The Retouch palette now routes the selected person's eyes, teeth and skin through separate region masks. A visibility control preserves the settings when hiding or showing corrections. The [portrait checks](portrait_selection.md) cover seven EOS R copies, individual eyes, a closed mouth, history, session and catalog reopen and PNG output. Full-resolution mask refinement, effect curves and document interchange remain under ID-58 and ID-59.

### 2026-12-19 · Lens cast calibration · ID-51

The Browser and the LCC tool in the Film Negative palette generate a profile from a Canon EOS R reference. Color Cast corrects the mosaic before demosaicing. Uniform Light has a separate switch and amount. [Calibration checks](lens_cast_calibration.md) cover XCon archives, the two image operations, history, profile transfer between variants, session and catalog reopen, EIP and PNG export. ID-60 tracks precision after the mosaic operation, ID-61 covers dust and ID-62 covers interchange and crash recovery.

### 2026-12-19 · Session creation and post-import selection · ID-64

New Session prepares the database and portable folder roles before publishing a project. Manual lists and two-level counter sequences create folders inside Capture. Rating and color history now writes per variant, and the Viewer follows the visible selection after filtering. The [session workflow](session_creation.md) checks two RAW imports and a full close and reopen from Recents.

### 2026-12-19 · Lens cast calibration dust removal · ID-61

The LCC creation dialog can include dust information from an EOS R reference. Dust Removal on a variant applies the recorded gains independently of Color Cast and Uniform Light. The Viewer, mask guides and export queue use the same map. Session, catalog and EIP settings retain the switch and its profile. The [calibration guide](lens_cast_calibration.md) describes the detector, the three warnings and native comparisons.

### 2026-12-19 · RGB16 mask guides · ID-67

Refine and Luma Range now read the rendered guide into an RGBA16 buffer. On macOS 27.3 the previous CGImage conversion changed up to 32 levels in opaque RGB16 TIFF and PNG ramps. The new path preserves encoded samples before any earlier layer contributes, reads rows in source order and waits for render errors before caching a guide. Run `swift test --package-path src -c release --filter MaskGuideDestinationTests` to check all 65,536 levels, EXIF orientation, the 8-bit expansion and both guide destinations. ID-68 tracks the separate question of which ICC transforms precede readback in the original application.

### 2026-12-19 · Lens distortion · ID-63

The Lens Correction panel resolves two calibrated Canon EOS R profiles and stores the profile, distortion amount and Hide Distorted Areas per variant. The Viewer, repair points, masks and exports use the same [lens geometry](lens_distortion.md). The correction can be copied with LCC, undone and restored after reopening a session, catalog or EIP. The proposed amounts on fresh imports come from 16.1 settings. The coordinate comparisons use the 16.7 engine.

### 2026-12-19 · LCC persistence and catalog transfer · ID-62

A save interrupted between a companion file rename and SQLite commit can now [recover on reopen](lens_cast_calibration.md#interrupted-adjustment-saves) at the same location. Migrating a session's COS keeps profiles for other variants, including disabled ones. The [catalog package writer](catalog_export_parity.md) preserves registered profile names, checks both hashes and shares one verified copy across originals. The Library commands and direct document exchange with Capture One still require separate validation.

### 2026-12-20 · EOS R calibration precision · ID-60

Color Cast and Dust Removal now preserve the 16-bit mosaic through LibRaw black subtraction and interpolation. The automatic mask guide receives Uniform Light on the same sensor grid as Luma Range, Viewer and export. The [full-frame comparison](lcc_development_measurements.md) measures both guides and sRGB on two pairs of real originals. Remaining differences start on the uncorrected RAW. ID-77 and ID-78 track the camera and color stages.
