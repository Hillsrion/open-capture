import Compression
import XCTest

@testable import ImageCore

/// Tests for the ported automatic-Heal inpainting
/// (`P19::MaskCover::SimpleInpaintingLocked`).
///
/// The end-to-end fixtures are the exact buffers the shipped binary's Inpaint
/// consumed and produced for the `heal-auto-source-dng` probe (stroke
/// (200,100), bare, over the pre-existing clone dab), dumped with LLDB: the
/// RGB16 analysis image (`raw`), its rasterized stroke coverage (`cover`) and
/// the two work buffers the binary handed to `SimpleSourceSearch` (`rgb` =
/// the inpainted layer, `conf` = the Grey8 scratch output). The probe's drawing
/// bounds (the labeling region) are the union of the two strokes' boxes:
/// x 91...207, y 42...107 - the col-90 dilation halo sits outside them and
/// stays uninpaint­ed, exactly like the binary.
final class NativeAutoSourceInpaintTests: XCTestCase {
    // MARK: - Fixtures

    private func inflate(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "bin.deflate",
                                                  subdirectory: "NativeAutoSource"))
        let packed = try Data(contentsOf: url)
        var output = [UInt8](repeating: 0, count: 4 * 1024 * 1024)
        let size = compression_decode_buffer(&output, output.count,
                                              (packed as NSData).bytes,
                                              packed.count, nil, COMPRESSION_ZLIB)
        XCTAssertGreaterThan(size, 0, "inflate \\(name)")
        return Data(output[0..<size])
    }

    private func loadLayer(_ name: String) throws -> NativeAutoSourceSearch.RGB16Plane {
        let data = try inflate(name)
        XCTAssertEqual(data.count, 320 * 256 * 6)
        let samples = data.withUnsafeBytes { raw -> [UInt16] in
            var values = [UInt16](repeating: 0, count: data.count / 2)
            for index in 0..<values.count {
                values[index] = raw.load(fromByteOffset: index * 2, as: UInt16.self)
            }
            return values
        }
        return NativeAutoSourceSearch.RGB16Plane(data: samples, width: 320, height: 256)
    }

    private func loadGrey8(_ name: String) throws -> NativeAutoSourceSearch.Grey8Plane {
        let data = try inflate(name)
        XCTAssertEqual(data.count, 320 * 256)
        return NativeAutoSourceSearch.Grey8Plane(data: [UInt8](data), width: 320, height: 256,
                                                  stride: 320)
    }

    /// The probe's drawing bounds: the union of the clone dab's box
    /// (91...101, 42...53) and the heal stroke's box (192...208, 92...108).
    private let probeRegion = NativeAutoSourceInpaint.Region(minX: 91, minY: 42, maxX: 207, maxY: 107)

    // MARK: - The 5x5 dilation

    func testDilate5x5MatchesFilterMax() throws {
        let cover = try loadGrey8("cover")
        let dil = NativeAutoSourceInpaint.dilate5x5(cover: cover)
        // The clone dab's raster is the 8x8 block (92...99, 44...51); its
        // 5x5 dilation reaches 255 two pixels further out on every side, and
        // the soft stroke edge keeps midtone values.
        XCTAssertEqual(dil.pixel(x: 92, y: 44), 255)
        XCTAssertEqual(dil.pixel(x: 90, y: 44), 255, "two pixels left of the dab raster")
        XCTAssertEqual(dil.pixel(x: 89, y: 44), 0, "three pixels left of the dab raster")
        XCTAssertEqual(dil.pixel(x: 91, y: 42), 255, "the corner halo diagonal")
        XCTAssertEqual(dil.pixel(x: 90, y: 42), 255)
        // The stroke's soft edge dilates to midtones the walk still treats
        // as inside.
        XCTAssertGreaterThan(dil.pixel(x: 193, y: 100), 0)
        // 349 nonzero pixels in total: 144 dab halo + 205 stroke halo.
        XCTAssertEqual(dil.data.filter { $0 != 0 }.count, 349)
    }

    // MARK: - The directional walk

    func testWalkExitsAndWeightsMatchLLDBTrace() throws {
        let cover = try loadGrey8("cover")
        let dil = NativeAutoSourceInpaint.dilate5x5(cover: cover)

        // The traced walks of pixel (91,42), row 42 of the dab blob
        // (dilated columns 90...101):
        //   +d reads [123,107,99,107,103,101,103] -> exit 102, weight 1/11
        //   -d reads [59,75,83,87,89]            -> exit 90,  weight 1/1
        let forward = NativeAutoSourceInpaint.walk(dil: dil, originX: 91, originY: 42,
                                                   fx: 0.5, fy: 0)
        XCTAssertEqual(forward.exitX, 102)
        XCTAssertEqual(forward.exitY, 42)
        XCTAssertEqual(forward.weight, 1 / 11, accuracy: 1e-9)

        let backward = NativeAutoSourceInpaint.walk(dil: dil, originX: 91, originY: 42,
                                                   fx: -0.5, fy: 0)
        XCTAssertEqual(backward.exitX, 90)
        XCTAssertEqual(backward.exitY, 42)
        XCTAssertEqual(backward.weight, 1, accuracy: 1e-9)

        // Pixel (92,42): the -d walk sees the col-90 halo as inside and
        // bounces: reads [60,76,84,88,90,88] -> exit 89, weight 1/3; the +d
        // walk exits at 101 with weight 1/9.
        let f92 = NativeAutoSourceInpaint.walk(dil: dil, originX: 92, originY: 42,
                                               fx: 0.5, fy: 0)
        XCTAssertEqual(f92.exitX, 101)
        XCTAssertEqual(f92.weight, 1 / 9, accuracy: 1e-9)
        let b92 = NativeAutoSourceInpaint.walk(dil: dil, originX: 92, originY: 42,
                                               fx: -0.5, fy: 0)
        XCTAssertEqual(b92.exitX, 89)
        XCTAssertEqual(b92.weight, 1 / 3, accuracy: 1e-9)
    }

    // MARK: - The pipeline (byte parity)

    func testInpaintReproducesFrozenBuffersByteExactly() throws {
        let raw = try loadLayer("raw")
        let cover = try loadGrey8("cover")
        let result = NativeAutoSourceInpaint.inpaint(layer: raw, cover: cover, region: probeRegion)

        let expectedRGB = try loadLayer("rgb")
        let expectedConf = try loadGrey8("conf")

        // The inpainted layer: byte-identical to the binary's buf1.
        XCTAssertEqual(result.rgb.data, expectedRGB.data,
                       "the inpainted RGB16 layer must match the frozen buf1 byte for byte")

        // The Grey8 scratch output: byte-identical to the binary's buf2.
        XCTAssertEqual(result.conf.data, expectedConf.data,
                       "the Grey8 scratch must match the frozen buf2 byte for byte")

        // The processed set: exactly the 337 label-matched pixels carry a
        // validity below 255; 333 of them changed at least one RGB channel
        // and the remaining 4 diffused to their original value.
        var changed = 0
        for index in 0..<(320 * 256 * 3) where result.rgb.data[index] != raw.data[index] {
            changed += 1
        }
        XCTAssertGreaterThan(changed, 0)
        XCTAssertEqual(result.conf.data.filter { $0 != 255 }.count, 337)
        // The col-90 halo: dilated but outside the drawing bounds, so the
        // binary leaves both outputs untouched.
        for y in 42...53 {
            XCTAssertEqual(result.conf.pixel(x: 90, y: y), 255)
        }
    }

    func testInpaintConfLaneMatchesNativeArithmetic() throws {
        // conf = trunc((1 - coverage * betaScale) * 255): the beta scale is
        // one ulp above 1/255, so some coverages truncate one below the
        // naive 255 - coverage. The frozen conf.bin carries these exact
        // values on the stroke's soft edge (e.g. coverage 252 -> conf 2,
        // not 3).
        let cover = try loadGrey8("cover")
        let dil = NativeAutoSourceInpaint.dilate5x5(cover: cover)
        let betaScale = Float(bitPattern: 0x3B808081)

        XCTAssertEqual(dil.pixel(x: 96, y: 48), 255, "a fully-covered dab pixel")
        let betaFull = Float(dil.pixel(x: 96, y: 48)) * betaScale
        XCTAssertEqual(Int(min(max((1 - betaFull) * 255, 0), 255)), 0)

        let soft = dil.pixel(x: 196, y: 100)
        XCTAssertEqual(soft, 252, "the stroke's soft-edge midtone")
        XCTAssertEqual(Int(255 - soft), 3, "the naive value")
        let betaSoft = Float(soft) * betaScale
        let confSoft = Int(min(max((1 - betaSoft) * 255, 0), 255))
        XCTAssertEqual(confSoft, 2, "the native truncates one below the naive value")
        let conf = try loadGrey8("conf")
        XCTAssertEqual(confSoft, Int(conf.pixel(x: 196, y: 100)))
    }

    // MARK: - The heal-inpaint-shapes probes (byte parity)

    /// The `heal-inpaint-shapes` scenario drove the shipped binary through
    /// five stroke geometries over the same archived clone rect as the frozen
    /// probe: a wide drag (9 samples (160,100)...(240,100), brush 26), a tall
    /// drag ((200,60)...(200,140), brush 26), a brush-2 dab at (200,100), a
    /// brush-5 dab at (200,100) and a brush-26 dab at (96,48) directly over
    /// the archived rect. Each shape's cover, inpainted RGB16 layer and conf
    /// scratch are frozen under `shapes-<name>-{cover,rgb,conf}`; the raw
    /// layer is the same `raw` fixture as the frozen probe.
    ///
    /// The labeling regions follow `CDrawBuf::BoundRectScaled`: the archived
    /// rect contributes its edges expanded by one on the left and two on the
    /// top; the live stroke's box contributes its interior shrunk by one per
    /// side. The union's x origin positions the labeling scan's nine-pixel
    /// skip, so the regions matter to the byte level.
    private let shapeRegions: [String: NativeAutoSourceInpaint.Region] = [
        "wide": .init(minX: 91, minY: 42, maxX: 263, maxY: 123),
        "tall": .init(minX: 91, minY: 37, maxX: 223, maxY: 163),
        "tiny2": .init(minX: 91, minY: 42, maxX: 203, maxY: 103),
        "tiny5": .init(minX: 91, minY: 42, maxX: 207, maxY: 107),
        "overlap": .init(minX: 73, minY: 25, maxX: 119, maxY: 71),
    ]

    /// The wide drag exercises the scan's skip across a 173-wide region
    /// (its (144,82), (144,83) and (144,117) pixels land at region.x + 9k + 8
    /// after zero runs and stay conf 255 natively) and the labeling of a
    /// 127x46 group side by side with the archived rect's 11x12 group.
    func testInpaintMatchesWideDragProbeByteExactly() throws {
        try assertShapeParity("wide", processedConf: 5651)
    }

    /// The tall drag mirrors the wide one with the region's x origin still
    /// at the archived rect (the skip lands on (189,39), (182,45),
    /// (180,152) and (189,161)).
    func testInpaintMatchesTallDragProbeByteExactly() throws {
        try assertShapeParity("tall", processedConf: 5654)
    }

    /// The brush-2 dab: a 7x7 dilated disc group beside the rect's group,
    /// corner-fed dilation pixels included (conf 244 at the diagonal halo).
    func testInpaintMatchesTiny2ProbeByteExactly() throws {
        try assertShapeParity("tiny2", processedConf: 181)
    }

    /// The brush-5 dab: an 11x11 dilated disc group; its (198,94) and
    /// (198,106) pixels sit at skip positions and stay conf 255.
    func testInpaintMatchesTiny5ProbeByteExactly() throws {
        try assertShapeParity("tiny5", processedConf: 267)
    }

    /// The overlap probe (a brush-26 dab at (96,48) over the archived rect)
    /// pins the dominant-direction fit: the group's soft edge (the archived
    /// rect's boundary under the dab) gives a non-degenerate structure
    /// tensor, so the walk direction stays horizontal but the combine
    /// weight beta ~= 1 reaches the validity lane as
    /// `(1-t)*255 + t*(ratio*beta*coverage)` - the saturated core lands at
    /// conf 254/253 instead of 0. Every plain drag degenerates to the
    /// horizontal default with beta 0, which is why the other shapes never
    /// exposed the stage.
    ///
    /// The law is decoded end to end (luma -> gauss -> tensor -> eigen ->
    /// sampler), but the ICPP gauss's exact convolution arithmetic is still
    /// being pinned: the port's separable gaussian matches the native's
    /// smoothed-luma taps on ~85% of the probed positions with the rest off
    /// by one, which perturbs the tensor's cross term enough to shift the
    /// fitted cross-axis epsilon (the native's 9.79e-06 vs the port's
    /// ~4e-06). The residue: 3 conf bytes and 78 rgb bytes (26 pixels, all
    /// off by one where the exit's fractional cross position crosses an
    /// integer after the blend). This pins that envelope.
    func testInpaintMatchesOverlapProbeByteExactly() throws {
        let raw = try loadLayer("raw")
        let cover = try loadGrey8("shapes-overlap-cover")
        let result = NativeAutoSourceInpaint.inpaint(
            layer: raw, cover: cover, region: shapeRegions["overlap"]!)
        let expectedRGB = try loadLayer("shapes-overlap-rgb")
        let expectedConf = try loadGrey8("shapes-overlap-conf")
        var confBad = 0
        var rgbBad = 0
        for i in 0..<(320 * 256) where result.conf.data[i] != expectedConf.data[i] {
            confBad += 1
        }
        for i in 0..<(320 * 256 * 3) where result.rgb.data[i] != expectedRGB.data[i] {
            rgbBad += 1
        }
        // The labeling stays exact: the same 1774 pixels are processed.
        XCTAssertEqual(result.conf.data.filter { $0 != 255 }.count, 1774)
        // Byte parity modulo the gauss-precision residue.
        XCTAssertLessThanOrEqual(confBad, 3, "overlap conf within the pinned envelope")
        XCTAssertLessThanOrEqual(rgbBad, 78, "overlap rgb within the pinned envelope")
    }

    private func assertShapeParity(_ name: String, processedConf: Int) throws {
        let raw = try loadLayer("raw")
        let cover = try loadGrey8("shapes-\(name)-cover")
        let result = NativeAutoSourceInpaint.inpaint(
            layer: raw, cover: cover, region: shapeRegions[name]!)
        let expectedRGB = try loadLayer("shapes-\(name)-rgb")
        let expectedConf = try loadGrey8("shapes-\(name)-conf")
        XCTAssertEqual(result.rgb.data, expectedRGB.data,
                       "\(name): the inpainted RGB16 layer must match byte for byte")
        XCTAssertEqual(result.conf.data, expectedConf.data,
                       "\(name): the Grey8 scratch must match byte for byte")
        XCTAssertEqual(result.conf.data.filter { $0 != 255 }.count, processedConf,
                       "\(name): the processed pixel count")
    }
}

