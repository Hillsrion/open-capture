# Lens cast calibration in Capture One 16.7.4.24

## Reference boundary

The local [reference executable](../Tools/NativeLCCReference/main.cpp) checks the arm64 ImageCore UUID DFACE8CC-189A-3559-BF5B-A7A652FFCBBB. Only this test process calls the original library. Pass copies of Canon EOS R frames in a known order. The script creates disposable inputs and profiles and deletes them at exit. Keep native profiles private since the Camera chunk can include a serial number.

```sh
swift test -c release --package-path src --filter 'LCCTests|LCCColorCastTests'
bash src/Tools/NativeLCCReference/run.sh "$COPIES"/{sample,portrait,check2364,check2805}.CR3
```

The implementation follows POLCCGenerator at AppCoreShared 0x1f1624. It attaches a real file to an ImageCore processor and calls ICP_CreateLCCBuffer2 at 0x1f16b0. Bit zero excludes dust analysis. Bit one selects a technical camera. The call accepts a null lens override. The application preserves profiles with status 0, 45, 46 or 47 and releases their storage with ICP_ReleaseLCCBuffer. A warning does not establish that the scene was a good reference. The isolated framework logs that no camera configuration file is loaded.

## Color cast grid

The [reader](../Sources/ImageCore/NativeLCCProfile.swift) recognizes the v6 CaptureOne LCC XCon layout. Each node with the low bit set omits the inline payload length. The Chroma/RBTable child REF points to a root DAT record containing BIN. Read lengths in big-endian six-bit groups and words in little-endian order. Check closing spans, cardinality, dimensions and table size before use. Native mask packs have stricter alias rules and retain their own reader.

[Color analysis](../Sources/ImageCore/LCCColorCast.swift) runs on the active RGGB raster, before orientation, white balance or demosaicing.

1. ImageCore 0x121b04c divides each dimension by 128 and adds one point. Center the grid on an even Bayer coordinate. The stored EOS R origin is (188, 58) including the active crop offset. The active 6720 × 4480 grid starts at (32, 0) and contains 53 × 36 gain pairs.
2. Sum each Bayer phase separately within 64 pixels of each point. Clip the half-open upper bounds to width and height minus two. Subtract the black pedestal for the number of cells before clamping each plane to zero. Average the two green sums using integer division.
3. At 0x121b600 the weight is the least of the three channel sums divided by their respective maxima. Start each accumulator and the weight sum at one. Store the weighted means relative to their minimum in thousandths.
4. Divide each channel sum by its weighted mean and add 0.00001. The two Q15 gains are the normalized green divided by normalized red or blue, multiplied by 32768, truncated and capped at 65535. A uniformly colored reference yields unity even when the channels have unequal levels.

The synthetic 320 × 256 test uses the single-strip RGGB layout in NativeMaskReference/geometry.c with a black pedestal of 64. At Bayer cell (x, y), red is 2064 + floor(2000x/159), both greens are 4064 and blue is 2064 + floor(2000y/127). The original produces a 549-byte profile with eighteen gain words and three means. The test also rejects all 549 truncated prefixes. Tests of a zero signal, unequal uniform channels and invalid dimensions are separate.

An exploratory comparison on ten generated RGGB matrices found zero unequal gain words out of 2,044. These included uniform gray, unequal channel constants, a neutral radial falloff and orthogonal red and blue ramps at seven sizes. The permanent Swift fixture covers the smallest ramp. The four real test frames are ordinary photographs used to compare arithmetic. A production calibration requires an evenly lit reference made with the matching optical setup.

### Initial Release measurements

All 15,264 Q15 entries and twelve RGBMean words matched on the four EOS R copies. The native times below cover ICP_CreateLCCBuffer2 after setting the source. OpenC1 includes file decoding. The two measurements cover different operations. Dust was excluded, the light model was present only in the native files, and no rendering times are included.

| Copy | Native status | Native ms | OpenC1 ms | RGBMean |
| --- | ---: | ---: | ---: | --- |
| sample | 45 | 161.645 | 186.027 | 1472, 1996, 1000 |
| portrait | 0 | 141.475 | 192.865 | 1197, 1826, 1000 |
| check2364 | 45 | 139.506 | 187.674 | 1000, 2541, 2116 |
| check2805 | 45 | 141.680 | 176.769 | 1000, 1833, 1635 |

### Applying Color Cast

The scalar path of CImgOpApplyLCC::Run at 0x132bf98 through 0x132c07c interpolates red and blue gains with signed Q13 fractions. Compute the horizontal increments before the vertical one. Extend the first and last segments to cover the sensor edges. Round the Q15 products of the sample and the black pedestal independently before subtracting and restoring that pedestal. Green sites stay untouched.

OpenC1 updates only the unpacked active plane before LibRaw demosaics it. OpenC1CalibrateEOSR16 expands each code by four, then applies the chroma and dust passes in place. The active crop stays in that domain through LibRaw black subtraction and interpolation. The original sensor file and row padding remain untouched. The full source cache includes the immutable grid. Offline previews lack this sensor plane and cannot supply a calibrated export.

Run the command above with `CHECK_RENDER=1` to alternate two developments without correction and two with it, using each frame as its own test reference. Read three 128 × 128 regions per frame in Device RGB RGBA16 at 15%, 50% and 85% of each dimension. In Debug and Release respectively, the four pairs changed 141190, 147406, 145579 and 147033 components. All 786432 components returned to the neutral values and all 786432 repeated the corrected values in each configuration. Release first corrected reads took 1607–1656 ms and subsequent reads 10–11 ms. This checks cache isolation and reproducibility. It does not establish pixel parity after demosaicing and color conversion.

### Uniform light

GenerateLightFalloffModel at 0x121bbe4 rounds the larger dimension divided by 24 up to an even integer after integer division, with a minimum step of 64. Technical-camera mode uses 48 instead of 24. Round each dimension divided by the step to the nearest count and center the resulting lattice on even coordinates. The two EOS R grids are 24 × 16 with a 280-pixel step and 48 × 32 with a 140-pixel step.

At each point fit a plane to the green sites within one step horizontally and vertically. A sample is log2(max(1, 4G + NW + NE + SW + SE − 8 × black)) − 11, with the four diagonal green neighbors. Preserve the float logarithm and the double accumulation. Store the intercept rounded to unsigned Q13, followed by two signed Q13 slopes per grid step truncated toward zero. The top and left bounds start at 1 and the exclusive far bounds end at width or height minus 2. Compare the maximum unquantized intercept with 2 for warning 46. Warning 45 has priority if more than 100 sites exceed the clipping threshold. A synthetic 16-bit DNG with black 64 makes the transition at 61211. At 0x121c188..0x121c21c the EOS R uses unsigned 16-bit subtraction of 4390 from black. Its virtual method at offset 0x38 resolves to CRawImageRep::IsPhaseOneImage at 0x2f94b4, which returns false. Adding 30000 applies only to Phase One images with zero hardware gain. The former implementation accidentally matched the first four test cases. The fifth EOS R copy (check2411) exposed the difference. It requires status 45 even with dust disabled. The pedestal values 2040 and 8188 give thresholds 63186 and 3798. The latter can produce a clipping warning even on modest signals. A 16-bit DNG at 24064 with those two pedestals confirms the change in status.

CImgOpLensLight::Run at 0x141d77c evaluates the four neighboring planes with half the signed gradient, interpolates vertically then horizontally, and measures the difference from the largest stored intercept. Multiply the difference by the requested percentage. Above three stops the default measured path subtracts one quarter of the squared excess up to five stops, then holds the correction at four stops. Multiply camera RGB by two raised to the resulting power before the film response. The scanline provider supplies only the requested region of the gain image.

The test-only host opens each generated calibration using IC_OpenLCCBuffer and runs the inspected arm64 CPU operation at scale one on three constant float RGB tiles. Each 96 × 96 tile starts at (3312i, 2192i), i = 0, 1, 2 in top-down camera coordinates. It checks amounts 25 and 100. OpenC1 reads the corresponding regions via its Core Image provider in RGBAf with no color transformation. This isolates the spatial correction from RAW demosaicing, camera conversion and destination tone mapping.

All 23,040 light words, 30,528 color gains and 24 mean words matched across eight profiles. Debug and Release both matched the native operation exactly on 1,327,104 RGB float components. These observations cover the isolated operation in the local framework configuration. The application uses a half-float working context in its normal viewer.

### Archive identity

The writer reconstructs the version 6 XCon hierarchy from the decoded mosaic and the Canon metadata. In a CR3, the Canon uuid atom under moov contains EXIF in CMT2 and FileInfo in CMT3. Use DateTimeOriginal with its recorded UTC offset. Values in Lens/Par hold the aperture and focal length in thousandths and the integer mean of FileInfo words 20 and 21 in centimetres, converted to millimetres. This interpretation has been checked at four finite distances on the EOS R with a 35 mm lens. Missing time offsets, other bodies, infinity and manual lens metadata still need fixtures.

POBitmapImageRep::ComputeBitmapMD5 at 0x317e68 hashes one active row per iteration. At 0x30a558 it takes the MD5 of those binary digests in row order. RAW/hash stores the resulting 16 bytes. The uppercase hexadecimal form used by IC_GetLCCBitmapHash is separate from the SHA-1 over profile data for sidecar registration. Neither is used for authentication.

Align payloads and children relative to their containing chunk. Alias chunks omit the inline length and start directly after the previous chunk. Padding the LightFalloff alias at offset 293 shifted the end of the first prototype by four bytes. The regression test checks the archive lengths 10,362 and 17,280 and the native reference script checks every byte.

Use `CHECK_EIP=1 CHECK_RENDER=1` with the script to exercise the same RAW member in a temporary uncompressed EIP. The comparison target remains the native profile generated from that CR3. The archive is private even if the calibration scene is synthetic because the EXIF body serial is copied when available. Do not retain profile output in source control.

### Persisting one calibration

The ModelCoreCommon strings at 0xe8ad4–0xe8ce4 and 0xe992c map the COS fields to the native layer columns. The 648 copied COS files confirm the spelling of the switches. No populated LCC registration was available in the copied session. The round trip below tests OpenC1's reader and writer together. Interchange with a session populated by the original application still needs an independent check.

| COS | SQLite |
| --- | --- |
| LccID | ZLENSLCC |
| LensLccBitmapHash | ZLENSLCCBITMAPHASH |
| ColorCastCorrection | ZLENSCOLORCASTENABLED |
| LensLccLightFalloff | ZLENSLCCLIGHTFALLOFF |
| LensLccLightFalloffAmount | ZLENSLCCLIGHTFALLOFFAMOUNT |
| LensLCCDustRemovalEnabled | ZLENSDUSTREMOVALENABLED |

LCCAdjustment keeps the immutable XCon bytes alongside the switches in each history snapshot. Its storage key is distinct from the user-facing name. New profiles use a UUID. The sidecar registration records a SHA-1 over all bytes. Hydration also compares the separate RAW/hash hex string if present. A missing, unsupported or substituted calibration leaves an unresolved reference in the adjusted render request. The Before request discards it. A disabled profile remains associated with the variant across reopen.

For session originals the companion lives under CaptureOne/Settings1674 with the suffix .<id>.lcc added to the complete filename. Catalogs store Adjustments/LCC/<id>.lcc under the database directory. In a session EIP, the versioned File/LCCs/LCCPath element binds LccID to the internal member. Reopening the staged archive verifies the RAW entry, settings, masks and requested calibration before publication. Legacy OpenC1 documents without registration columns retain their existing schema and display the storage key on reopen.

When a session writes a new COS over an older settings generation, the next reader selects Settings1674. The save therefore stages the profiles named by the new COS alongside the masks before publishing the settings. This includes siblings and inactive corrections in default, adjustment, style and local layers. A different file at the chosen destination, an unexpected bitmap or a changed registration aborts the transaction. Existing older files stay in place. The tests move a two-variant fixture to Settings153, edit exposure or LCC, reject a collision and replay a failed SQL update.

## Interrupted adjustment saves

LayerStackPersistence registers profiles and stages companions before publishing COS. Reset retains companion bytes for history and other variants. A queued job keeps its own selected profile even when no file sits beside the source RAW.

DataCore serializes a save against replacement of its connection. When a save needs companion files, the SQL transaction records the settings modification date on the owning ZIMAGE. The date uses Unix seconds, consistent with all 856 dated rows in the inspected 16.1 session. The before and after values must be distinguishable. A missing date column or ambiguous row stops the write. This recovery protocol belongs to OpenC1. It adds no tables to the document.

Before the first rename, OpenC1 synchronizes the staged files, directories and a private journal in the user's Application Support/OpenC1/Recovery folder. Temporary documents under the user's temporary directory use an isolated store under that directory. The journal binds the database, image, variant, settings dates, parent directories, filenames and file versions. It holds an exclusive lock through commit and backup cleanup. A handled SQL error still rolls the publication back immediately.

An interrupted save is resolved before the next OpenC1 document load. SQLite first recovers the database. The old date means the files must be rolled back in reverse publication order. The new date means committed files stay in place and obsolete stages can be removed. Recovery checks the complete set before changing any file and recognizes already completed steps. An unrelated date, replaced database, changed file, symlink or missing required backup stops recovery. Retain the journal, document, companion files and stages together. Restore the expected files to their original locations before retrying. Do not delete the journal to force the document open.

The journal is indexed by the canonical database path on this Mac. Reopen on the same account, host, volume and path before renaming a project, transferring it to another machine or opening it in another application. Version checks use device, inode, size and nanosecond modification time. They cannot detect an in-place rewrite with all four values preserved. The tests cover process termination on APFS. They do not measure power loss or automatic recovery across network volumes. An interruption during initial staging can leave an unpublished temporary file with no live reference.

### Reproducing the interruption tests

Run `swift test --package-path src --filter 'AdjustmentRecoveryTests|LCCPersistenceTests.testAbruptExit'`. The first suite exercises individual renames, repeated cleanup, conflicts and concurrent open. The second runs six child processes, each stopped with _exit from a SQLite hook immediately before commit or after WAL commit. Reopen the session, catalog and EIP twice and compare both variants, registrations, settings and original bytes.

For a real-image run, set OPENC1_LCC_RECOVERY_FIXTURES to a detached directory containing target.CR3, first.lcc and second.lcc. The reference executable from NativeLCCReference/run.sh produced the two profiles from EOS R copies with flags 1 and 3. The second image returned warning 45. The tests retain the serialized profiles regardless of the scene suitability warning. This validates interchange with the profile encoder. Direct document exchange with the Capture One application remains a separate test.

Run `swift test --package-path src --filter LCCPersistenceTests` to exercise this boundary. The fixtures construct a synthetic EOS R grid and short placeholder originals. They cover storage, manifest references, failed SQL writes, history, two variants, reset modes and EIP output independently of RAW decoding.

### Historical session with two original settings files

Use a closed, detached 16.1 session with two EOS R CR3 copies and their COS files under Capture/CaptureOne/Settings153. Each image needs a unique filename, a relative Capture location, one variant and no applied LCC. The supplied profile paths refer to two uncompressed XCon calibrations generated by the reference tool. The test creates a fresh private directory and copies the database, RAWs and settings into it before opening the database. It exercises application, undo, redo, reopening and selected-variant EIP export. It compares the complete RAW member, embedded profile, original files and older COS bytes.

The following example uses two CR3 copies in a directory specified by COPIES. Set SESSION, FIRST and SECOND to the copied database filename and the two CR3 filenames, including extensions. Run from the repository root after building Release tests on Apple silicon.

```sh
set -eu
work=$(mktemp -d)
frameworks="$PWD/Capture One.app/Contents/Frameworks"
build="$PWD/src/.build/arm64-apple-macosx/release"
clang++ -O2 -std=c++17 -framework Foundation -Wl,-rpath,"$frameworks" \
    -I src/Sources/RawSensorBridge/include -L "$(pkg-config --variable=libdir libraw_r)" -lraw_r \
    "$build/RawSensorBridge.build/"{RawSensorBridge,Focus,LCCDust}.c.o \
    src/Tools/NativeLCCReference/main.cpp -o "$work/reference"
engine="$frameworks/ImageCore.framework/Versions/A/ImageCore"
"$work/reference" "$engine" "$COPIES/Capture/$FIRST" "$work/first.lcc" 1
"$work/reference" "$engine" "$COPIES/Capture/$SECOND" "$work/second.lcc" 3
CONFIGURATION=release bash src/Tools/NativeLCCReference/workflow.sh --legacy \
    "$COPIES/$SESSION" "$COPIES/Capture/$FIRST" "$work/first.lcc" \
    "$COPIES/Capture/$SECOND" "$work/second.lcc"
cp "$COPIES/Capture/$FIRST" "$work/target.CR3"
cp "$COPIES/Capture/$SECOND" "$work/other.CR3"
OPENC1_LCC_RECOVERY_FIXTURES="$work" swift test --package-path src -c release \
    --filter 'AdjustmentRecoveryTests|LCCPersistenceTests'
```

The measured version 1600 database was authored by 16.1.0.126 Pro Mac. Its 856 image rows had no registered LCCs. Both selected images retained their calibrated variants and their original COS files. This is a compatibility check on an existing schema with two newly assigned calibrations. It does not establish how 16.7 itself registers, displays or migrates those profiles.

## End-to-end checks

The arm64 reference host requires a local 16.7.4.24 bundle with the UUID above and matching SwiftPM build products. Only pass private copies. The desktop host creates another copy inside its temporary document. A standalone process mounts the inspector in a disposable workspace. The first file is the reference and the second is the target. For a useful photographic correction, use a flat, evenly lit frame shot at the same lens settings. The files used for the numerical comparisons were ordinary photographs, so these checks measure agreement and repeatability.

```sh
swift test --package-path src -c release --filter 'LCC|ToolRegistryTests'
CHECK_EIP=1 CHECK_RENDER=1 bash src/Tools/NativeLCCReference/run.sh "$COPIES"/{sample,portrait,check2364,check2805}.CR3
bash src/Tools/NativeLCCReference/workflow.sh "$COPIES"/{sample,portrait}.CR3
bash src/Tools/NativeLCCReference/workflow.sh "$COPIES"/{check2364,check2805}.CR3
```

### Measuring the color operation

The test calls CImgOpApplyLCC::Run at 0x132b6e4 on a buffer of type 13. The camera test double supplies the active area 6720 × 4480 and offsets (156, 58). SetParameters at 0x132b5ec uses the supplied pedestal in mode 7. Check the parameter copied from offset 0x102b0 into the operation before each measurement. The first probe had a wrong offset and its results were discarded. The test uses an explicit input level to isolate the correction. Whether the application's upstream stage chooses that same level in every engine mode is open.

For each measured grid the probe tests nine 128 × 128 tiles across the sensor at black levels 0, 2048 and 8192. It also checks the entire real active plane with the metadata-derived level. All eight real comparisons (four files and two grid spacings) matched at 16 bits, including the green sites, for 240,844,800 values. The native operation took 41.8–42.9 ms and the C bridge took 33.7–35.2 ms in the initial Release comparison. These times exclude decoding and model construction. The native and reconstructed operations receive identical inputs decoded by OpenC1.

| Copy | Black | Values changed by conversion to 14 bits per run | Maximum loss in 16-bit units |
| --- | ---: | ---: | ---: |
| sample | 8192 | 11,292,473 | 2 |
| portrait | 2040 | 11,301,677 | 3 |
| check2364 | 8188 | 11,289,659 | 3 |
| check2805 | 8192 | 11,346,967 | 3 |

The table quantifies the former conversion to 14 bits. The reference host now compares the packed 16-bit plane and the production conversion independently with the original operation. It computes the old rounding error separately as the distance to four times min(16383, (code + 2) >> 2).

### Black levels and interpolation

LibRaw 0.21.4 restores its working color metadata from rawdata.color at the start of dcraw_process. OpenC1 scales only that snapshot, only for a chroma grid or dust map. The white level becomes 65532. The base black and four channel offsets also increase fourfold. On the ISO 100 copy 2310 the base is 509 and the additions are [1, 0, 0, 1]. On the ISO 1000 copy 2420 the base is 2048 and all four additions are zero. Substituting Canon's average pedestal for each channel would change even a neutral correction.

The camera RGB conversion after AHD still uses the original range 16383 minus the Canon average black. A controlled red gain of 5/4 on 2420 produces five expanded steps per code above black. At 86,890 sampled red photosites with a fractional result, the previous 14-bit round trip changed 79,215 values by up to three levels. The new path matches the expected scaled red samples at every measured site. On 2310 a unity grid supplied with an in-memory original produces the same 120,422,400 RGBA16 values as an uncorrected file. These controls check precision through LibRaw. ID-77 tracks the difference between this interpolator and the reference development.

The RAW operation list contains LensLight at 0x1529794 before the output-20 conversion at 0x15298f8. On 2310 the native guide changed at 90,315,955 RGB16 components with Uniform Light at 100 on a profile generated from that image. A repeat without correction was bit-exact. OpenC1 now applies the illumination map in source coordinates to the automatic mask guide as well as to the ordinary development and Luma Range guide. LCCPrecisionTests samples the green channel against a separate evaluation of the gain map. The tolerance accounts for one fractional level lost before applying the gain to the neutral guide and one output truncation.

The [development measurements](lcc_development_measurements.md) cover 24 configurations on two reference and target pairs, from the automatic mask guide to the public sRGB bitmap. They include a control linked to the old decoder, identical upstream settings, absolute errors and timing. A neutral source already differs from the native guides. The correction of the intermediate loss does not guarantee a closer final color match.

### Dust detection and packing

[The detector](../Sources/RawSensorBridge/LCCMeasureDust.c) implements GenerateDustRemovalModel for a single RGGB plane. Each 1000 × 1000 tile owns the central 800 × 800 seeds. Six tiles at most are processed concurrently. Merging follows raster order, so output never depends on the worker completion order.

1. CreateLumaImage_REF at 0x12286d8 reflects the boundaries, convolves with [1,2,1] in both directions, rounds once, then subtracts the pedestal in unsigned arithmetic.
2. Four linear fits predict the next sample from the preceding observations. After the first six samples the residual sets an outlier weight and previous moments decay by 0.933. Filter the accumulated weighted predictions and confidence separately using a 41-tap Gaussian, then divide. Each pass accumulates in Float32 in increasing source order.
3. Compute a relative tolerance from the sum of absolute differences and their squared values divided by the prediction. Skip tiles above 0.25. Filter the resulting scores with an 11-tap Gaussian. Exclude the outer four pixels of the image. Grow regions from scores at least 0.75 using a max-heap and four neighbors. Stop after two weak sites per strong one. Require at least five strong sites, width plus height at most 400, and total absolute gain change of at least 0.5.
4. Calculate each gain as (prediction + 32) / (luma + 32). Two chamfer scans feather weak sites. More than ten gains above four within one accepted region set warning 47, with lower priority than 45 and 46. Keep the stronger intersecting region across tile boundaries. Keep up to 500 records in decreasing strength and include the first region that reaches 500000 cumulative pixels. Exact ordering of equal-strength candidates in different parallel tiles remains unverified.
5. CLCCData::PackDust at 0x1219490 stores log2 of the gain clamped to [0.25,4], scaled by 4096. Choose the smallest integer step starting at the ceiling of the range divided by 255, at least one, for which the rounded extrema span at most 255. Round ties away from zero.

SpotRemoval/Hdr contains three little-endian 32-bit integers for version 1, entry count and byte count. SpotList and SpotData resolve to DAT records 6 and 7. Each 16-byte entry stores four unsigned 16-bit rectangle fields, a 32-bit byte offset and two 16-bit values for the last positive code and the step. The payloads are concatenated dense byte rasters. Empty maps omit the whole subtree. The reader validates all offsets and rectangle bounds before applying any region.

### Dust application and controls

[The gain operation](../Sources/RawSensorBridge/LCCDust.c) decodes a byte above the positive limit by subtracting 256. Multiply the result by the step. Convert the logarithmic value to a Q12 gain with the two Float32 constants at CLCCData::LoadLCC 0x1219120. At CImgOpApplyLCC::Run 0x132baa4 the test sensor supplies origin (156,58). Subtract this and any tile offset, clip each rectangle, then apply records in order. With pixel p, black b and gain g, compute b − floor(b × g / 4096) + floor(p × g / 4096) and saturate to UInt16 after each record. Color Cast precedes Dust Removal. The decoder retains the full 16-bit result of both passes.

The following paths require the same Release products as the color probe. The fixture option needs NumPy and tifffile. All source images must be copies. The workflow pairs require maps with measurable regions on the first frame.

```sh
CHECK_FIXTURES=1 CHECK_DUST=1 CHECK_RENDER=1 CHECK_EIP=1 bash src/Tools/NativeLCCReference/run.sh "$COPIES"/{sample,portrait,check2364,check2805,check2411}.CR3
CHECK_DUST=1 bash src/Tools/NativeLCCReference/workflow.sh "$COPIES"/{sample,portrait}.CR3
CHECK_DUST=1 bash src/Tools/NativeLCCReference/workflow.sh "$COPIES"/{check2364,check2805}.CR3
```

The six synthetic fixtures cover flat data, two black levels, hard edges, graded dips and a severe spot. The 24 combinations check statuses, records and gains against the local 16.7 engine. The real-image probe compares whole archives, full sensor planes, 27 ramp tiles per setting and the actual production conversion to LibRaw codes. It also checks for changes outside the union of clipped dust rectangles. The photographs exercise complex content. Their detected regions do not establish that the camera had physical dust.

With CHECK_DUST, the session host cancels and then confirms the creation dialog using isolated preferences, clicks Dust Removal in a 264-point inspector and samples both full-resolution mask guides. All three document types exercise the individual controls, undo, redo, sibling isolation, reset and reopening. The viewer probes include a region centered on the first dust rectangle. PNG comparisons exercise the OpenC1 pipeline. They do not measure native final RGB equivalence after demosaicing.

### Using the tool

The Browser command uses the clicked variant. The inspector follows its controller's current variant. The creation dialog follows LCCCreateWindowController.nib. Holding Option while clicking Create LCC reopens suppressed options. Wide Angle uses the finer grid. Include Dust Removal Information controls analysis. The separate Dust Removal adjustment is available only for profiles with regions. Creation leaves this adjustment off until selected. This initial switch position is an OpenC1 choice awaiting a direct comparison. The creation preference is saved only on confirmation. Cancelling discards the result. A background operation also discards its result after a change of source version, document, selection or calibration.

The session test clicks Color Cast off and on, enables Uniform Light and moves the slider to 65 in a 264-point inspector. The catalog uses the finer grid. The EIP case modifies the embedded settings. Each document has two images with two variants apiece. The host checks five 1200 × 800 PNGs per document, reads three 128 × 128 RGBA16 Viewer regions, checks the sibling, resets, undoes, redoes and reopens. A missing catalog file must prevent both calibrated development and PNG creation. The Viewer reports a failure in place of its ordinary thumbnail fallback. ID-62 tracks cross-application interchange and recovery after interruption.
