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

OpenC1 updates only the unpacked active plane before LibRaw demosaics it. The EOS R path expands codes by four and rounds the result back to 14 bits. The two least significant bits of an intermediate 16-bit value may be lost. The full source cache includes the immutable grid. Offline previews lack this sensor plane and cannot supply a calibrated export.

Run the command above with `CHECK_RENDER=1` to alternate two developments without correction and two with it, using each frame as its own test reference. Read three 128 × 128 regions per frame in Device RGB RGBA16 at 15%, 50% and 85% of each dimension. In Debug and Release respectively, the four pairs changed 141190, 147406, 145579 and 147033 components. All 786432 components returned to the neutral values and all 786432 repeated the corrected values in each configuration. Release first corrected reads took 1607–1656 ms and subsequent reads 10–11 ms. This checks cache isolation and reproducibility. It does not establish pixel parity after demosaicing and color conversion.
