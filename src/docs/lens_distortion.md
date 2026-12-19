# Lens distortion on Canon EOS R

## Calibration and coordinate conventions

The measurements use the arm64 build of Capture One 16.7.4.24. The 711 detached settings files had two stable sets of LensIdGuid, LensRevisionIdGuid and LensGeoAbr. The 656 RF 35 mm F1.8 files used four nodes and 0 percent. The 55 RF 85 mm F2 files used five nodes and 100 percent. This is evidence for the two recorded profiles. It does not establish a default for other cameras, lenses or revisions.

ImageCore IC_GetDefaultCameraProcessSettings reported 6720 × 4480 and 5.36 µm on both axes for four CR3 copies. Its geometry fields were disabled before applying a profile. The profile nodes measure radius and offset in micrometers. SetGeometricAberration at 0x159c3ec multiplies the offset by the dose divided by 100, adds the radius and scales both coordinates by the reciprocal root mean square pixel pitch. The single precision operations precede the conversion to double.

CSpline::SetXY receives mode 0x151. For these curves a cubic with unit slope at the origin and a shared third derivative across the final interior knot agrees with the measured mapping. The end tangent governs extrapolation. This matters at full correction on the 35 mm because the corner radius lies about 0.064 raw pixels beyond the last mapped knot. Canvas to RAW uses the spline directly and RAW to canvas solves its inverse. Neither maps the radius within one pixel of the optical center.

The canvas surrounds the curved perimeter. At full strength the 35 mm yields 6879.12061 × 4586.08057 and the 85 mm yields 6609.06885 × 4442.37061 before rotation. IC_ResetCrop returns a centered 6720 × 4480 and 6581.18555 × 4387.45703 respectively. The reset crop is distinct from the full canvas. The 85 mm corners are inside its bounding rectangle.

## Reproducing the coordinate comparison

From the repository root on Apple silicon, run the following in a shell with access to the local reference bundle. The small test executable uses synthetic settings, checks the ImageCore Mach-O UUID, and runs in a newly created directory. The application does not load the reference to compute the spline.

```sh
set -eu
work=$(mktemp -d)
frameworks="$PWD/Capture One.app/Contents/Frameworks"
clang -std=c17 -Wall -Werror -O2 -Wl,-rpath,"$frameworks" \
    src/Tools/NativeLensReference/coordinates.c -o "$work/coordinates"
(
    cd "$work"
    HOME="$work" CFFIXED_USER_HOME="$work" TMPDIR="$work" \
        ./coordinates "$frameworks/ImageCore.framework/Versions/A/ImageCore" > points.txt
)
CAPTURE_LENS_COORDINATES="$work/points.txt" \
    swift test --package-path src -c release --filter LensDistortionGeometryTests
```

Each lens has five doses, four rotations and two canvas modes. For every case the reference samples a 37 × 25 grid independently in RAW and canvas coordinates, yielding 74,000 points in each direction. With the full canvas the Debug run measured 1.82 × 10⁻¹² pixels forward, 1.49 × 10⁻⁸ pixels inverse and 0.00635 pixels on reset crop dimensions. The last figure includes the small inset of the zero-dose reference.

All 711 sidecars specified GeometryCanvasClipping 2. AppCoreShared compares the value with 2 at 0x18310c in the Hide Distorted Areas action. On these curves the inscribed rectangle comes from the nearer of the axis and corner projections. The analytic calculation differs slightly from the native crop limiter. The maximum measured errors for mode 2 are 0.00684 pixels in the extent and 0.00342 pixels in a coordinate. The exposed canvas and the centered reset crop remain distinct.

ICGeometryMapping composes inverse rotation with the spline in a single Core Image warp and uses the same curve for overlay projections. LensDistortionRenderTests encodes source coordinates into a 672 × 448 floating-point image. Across twelve combinations of lens, orientation and clipping the largest measured difference between the projected point and the rendered coordinate was 0.00202 pixels. The mask guide itself stays in sensor coordinates.

The grid covers centered optics and orthogonal rotations. It does not establish parity for arbitrary rotations, shifted centers, keystone, resampling filters, other sensors or alternative calibration revisions.

## Native settings and import

The IMG headers of the 711 samples identify Capture One 16.1.0.126 Pro Mac. These establish historical defaults on one body. The geometry measurements above use the 16.7 engine. The suggested initial amounts for fresh imports remain a hypothesis until a new 16.7 import has been measured.

When no VAR is supplied, POImporter and folder discovery pass the embedded camera and lens identities from the existing metadata read to NativeImageSettings. An exact match on a CR3 or EIP seeds DL and the combined row. EXIF fields from a sidecar cannot select a calibration. An existing VAR takes precedence, including an empty one. The live RAW or cached proxy camera profile must match the calibrated sensor before processing.

| Native key | ZVARIANTLAYER column | Representation |
| --- | --- | --- |
| LensIdGuid | ZLENSIDGUID | Profile UUID |
| LensRevisionIdGuid | ZLENSREVISIONIDGUID | Calibration revision UUID |
| LensGeoAbr | ZLENSDISTORTION | Radius and delta pairs, amount, enable flag, scale and crop type separated by pipes |
| GeometryCanvasClipping | ZGEOMETRYCANVASCLIPPING | 2 hides distorted areas, 1 exposes the canvas |

A recognized calibration requires all the nodes to match at Float32 precision. The writer widens each Float32 and formats it with the nonlocalized printf conversion %.15g. The localized formatter changes the final digit for two control points. Unknown curves remain in their native layer and give no geometric correction. The legacy scalar applies only in the absence of a native profile.

Edits change the last style supplying each key or the adjustment layer when no style supplies it. Reset removes the overrides and exposes DL again. Both Before and Adjusted preserve lens geometry. The projected crop maps only its stored RAW center and keeps the width and height in canvas pixels.

To run LensAdjustmentTests with the real document cases, set CAPTURE_LENS_FIXTURES to a detached directory containing 2310.CR3 and 2420.CR3 plus settings/0D2A2310.CR3.cos and settings/0D2A2420.CR3.cos. The tests copy the originals again into disposable session, catalog and EIP directories. They exercise two variants per file, undo and redo, tool reset, immutable queued EIP export, reopening and a rejected SQLite transaction.

## Mask coordinates, history and the panel

A fresh import of either calibration keeps the EXIF pose in the default layer. For EXIF orientation 8 the settings use Rotation 270 and Flip 0, as in the paired COS files. VariantCanvasGeometry converts that pose to −270° on the top-down sensor raster. Keeping the sensor axes until the geometry operation lets local masks and repair arrows use the same coordinates on fresh and restored imports. Applying EXIF in the decoder would turn 6720 × 4480 into 4480 × 6720 before the mask graph. A portrait export alone cannot detect that difference.

LensCorrectionToolView shows the calibrated profile, Hide Distorted Areas and Distortion. The numeric field and the slider publish a single edit on commit. The slider displays the drag value locally while the pointer is down. The preview and overlay refresh on commit. Applying the Lens Correction tool transfers the selected curve, dose and canvas choice. The general clipboard includes an explicit override in Details and leaves an automatic calibration on its original image. If the selection includes LCC, the two groups share the scalar and companion file transaction. Undo restores both.

The other corrections remain unavailable on the production RAW path. ID-69 covers chromatic aberration, ID-70 diffraction and peripheral sharpness, ID-71 lens falloff, ID-72 movement and ID-73 fresh-import defaults and the disable preference.

## Production workflow check

Run the following on macOS with a graphical login, after building the test bundle in the same configuration. The harness registers a disposable workspace before creating SwiftUI views. It stages private copies, uses POImporter, clicks the hidden panel, switches variants, exercises the clipboard, injects a failed session write, reopens the documents and compares the produced PNG rasters. Each input pair must contain the RF 35 mm image followed by the RF 85 mm image, both portrait EOS R files with EXIF orientation 8. The restored run expects the corresponding COS files in the settings folder described above.

```sh
export CONFIGURATION=release
bash src/Tools/NativeLCCReference/workflow.sh --lens \
    "$CAPTURE_LENS_FIXTURES/2310.CR3" "$CAPTURE_LENS_FIXTURES/2420.CR3"
LENS_RESTORE=1 bash src/Tools/NativeLCCReference/workflow.sh --lens \
    "$CAPTURE_LENS_FIXTURES/3087.CR3" "$CAPTURE_LENS_FIXTURES/2714.CR3"
```

Per document the harness compares ten development states across the two images. Five 128 × 128 windows at projected mask coordinates are compared in RGBA16 between the normal Viewer, its native repair frame and the full export graph. The three graphs share OpenC1 processing. Agreement establishes internal consistency. Native 16.7 geometry is assessed separately by the coordinate oracle above. Establishing agreement on final developed RGB against Capture One still requires the upstream color and demosaic measurements.
