import Compression
import CoreGraphics
import XCTest
@testable import ImageCore

final class RetouchAutoSourceTests: XCTestCase {
    // MARK: - The decoded native search on the UI raster

    func testNativeSearchStaysOnSameSideOfColorBoundary() throws {
        let width = 80
        let height = 40
        var rgba = solidRGBA(width: width, height: height, value: 70)
        fill(&rgba, width: width, rect: CGRect(x: 40, y: 0, width: 40, height: 40), value: 220)
        // Keep the whole stroke box (12x12 at (20, 16) for this brush) on
        // the dark side, so the destination patch is pure dark content.
        let target = CGPoint(x: 0.3, y: 0.5)

        let source = try XCTUnwrap(RetouchEngine.nativeSearchSource(
            target: target,
            brushRadius: 0.05,
            hardness: 1,
            opacity: 1,
            existingArrows: [],
            drawingRevision: 0,
            rgba: rgba,
            width: width,
            height: height
        ))

        // The search never crosses to the bright side of the boundary. The
        // native pipeline inpaints the covered area before the search (now
        // wired through NativeAutoSourceInpaint), which blends the
        // destination's boundary-adjacent pixels toward the far side, so
        // the boundary column itself can become the best source here.
        XCTAssertLessThanOrEqual(source.x, 0.5)
        // The spiral's innermost ring is at rf * minDim, and the refinement
        // grid never reaches the destination itself.
        XCTAssertGreaterThan(hypot(source.x - target.x, source.y - target.y), 0.01)
    }

    func testNativeSearchReusesAnExistingArrowTranslation() throws {
        let width = 96
        let height = 64
        // A smooth gradient, not noise: the native stroke-mask stamp
        // (`NativeCoverBrushDab.strokeMaskStamp`) weights the patch's
        // falloff ring about a thousand times over its 255 core, so the
        // reuse candidate's score is dominated by the ring's inpaint
        // mismatch. On a smooth gradient the inpaint is near identity at
        // the ring and the copied patch stays a near-zero-variance match.
        var rgba = gradientRGBA(width: width, height: height)
        // Copy the destination's 20x20 patch (the stroke box, top-left
        // (32, 24)) to (70, 20) so the reuse candidate there scores near
        // zero against the gradient.
        for offsetY in 0..<20 {
            for offsetX in 0..<20 {
                let destinationIndex = ((24 + offsetY) * width + 32 + offsetX) * 4
                let matchIndex = ((20 + offsetY) * width + 70 + offsetX) * 4
                rgba[matchIndex] = rgba[destinationIndex]
                rgba[matchIndex + 1] = rgba[destinationIndex + 1]
                rgba[matchIndex + 2] = rgba[destinationIndex + 2]
            }
        }
        let target = CGPoint(x: 40.0 / 96.0, y: 32.0 / 64.0)
        // An arrow whose translation (+38, -4 px) lands the reuse candidate
        // exactly on the copied patch; its own destination sits far from both
        // patches so its cover disc interferes with neither.
        let arrow = RetouchEngine.ExistingArrow(
            source: CGPoint(x: 58.0 / 96.0, y: 24.0 / 64.0),
            destination: CGPoint(x: 20.0 / 96.0, y: 28.0 / 64.0),
            radius: 0.05,
            hardness: 1,
            opacity: 1
        )

        let source = try XCTUnwrap(RetouchEngine.nativeSearchSource(
            target: target,
            brushRadius: 0.08,
            hardness: 1,
            opacity: 1,
            existingArrows: [arrow],
            drawingRevision: 0,
            rgba: rgba,
            width: width,
            height: height
        ))

        // The reuse pass scores the arrow's translation with the 0.333
        // multiplier, so the copied match beats the gradient's spiral
        // candidates (every one of which sits on different gradient
        // content). The arrow destination is the clipped stroke BOX CENTER
        // (42, 34) - not the stroke point (40, 32); the +1 max-edge law
        // shifts the box - so the reused source center = (42 + 38, 34 - 4).
        XCTAssertEqual(source.x, 80.0 / 96.0, accuracy: 0.01)
        XCTAssertEqual(source.y, 30.0 / 64.0, accuracy: 0.01)
    }

    func testNativeSearchRejectsDegenerateInputs() {
        let rgba = solidRGBA(width: 20, height: 20, value: 100)
        XCTAssertNil(RetouchEngine.nativeSearchSource(
            target: CGPoint(x: -0.1, y: 0.5),
            brushRadius: 0.05,
            hardness: 1,
            opacity: 1,
            existingArrows: [],
            drawingRevision: 0,
            rgba: rgba,
            width: 20,
            height: 20
        ))
        XCTAssertNil(RetouchEngine.nativeSearchSource(
            target: CGPoint(x: 0.5, y: 0.5),
            brushRadius: 0,
            hardness: 1,
            opacity: 1,
            existingArrows: [],
            drawingRevision: 0,
            rgba: rgba,
            width: 20,
            height: 20
        ))
        XCTAssertNil(RetouchEngine.nativeSearchSource(
            target: CGPoint(x: 0.5, y: 0.5),
            brushRadius: 0.05,
            hardness: 1,
            opacity: 1,
            existingArrows: [],
            drawingRevision: 0,
            rgba: [UInt8](repeating: 0, count: 10),
            width: 20,
            height: 20
        ))
        XCTAssertNil(RetouchEngine.nativeSearchSource(
            target: CGPoint(x: 0.5, y: 0.5),
            brushRadius: 0.05,
            hardness: 1,
            opacity: 1,
            existingArrows: [],
            drawingRevision: 0,
            rgba: [UInt8](repeating: 255, count: 8 * 8 * 4),
            width: 8,
            height: 8
        ))
    }

    // MARK: - The stroke box

    /// The recorded stroke box for a dab, frozen from the
    /// `heal-auto-source-box-sweep` probe on the 320x256 DNG fixture
    /// (falloff 50), plus the big/huge-probe corner strokes and the
    /// hardness-100 boxes the search tests' strokes record.
    func testStrokeBoxMatchesNativeSweep() {
        let cases: [(size: Float, falloff: Float, x: Float, y: Float,
                    box: (x: Int, y: Int, w: Int, h: Int))] = [
            (3, 50, 200, 100, (196, 96, 8, 8)),
            (5, 50, 200, 100, (192, 92, 16, 16)),
            (7.5, 50, 200, 100, (192, 92, 16, 16)),
            (10, 50, 200, 100, (188, 88, 24, 24)),
            (14, 50, 200, 100, (184, 84, 32, 32)),
            (20, 50, 200, 100, (180, 80, 40, 40)),
            (26, 50, 200, 100, (176, 76, 48, 48)),
            (40, 50, 200, 100, (164, 64, 72, 72)),
            (52, 50, 200, 100, (152, 52, 96, 96)),
            (70, 50, 200, 100, (136, 36, 128, 128)),
            (26, 50, 10, 10, (0, 0, 36, 36)),
            (40, 50, 10, 10, (0, 0, 48, 48)),
            (7, 50, 300, 240, (292, 232, 16, 16)),
            (70, 50, 0, 0, (0, 0, 64, 64)),
            (26, 50, 5, 7, (0, 0, 32, 32)),
            // The big- and huge-probe corner strokes (same fixture).
            (26, 50, 300, 240, (276, 216, 44, 40)),
            (70, 50, 10, 10, (0, 0, 76, 76)),
            // The giant-brush probe (brush 150, falloff 50) - the stroke
            // boxes that exposed the +1 max-edge law.
            (150, 50, 200, 100, (68, 0, 252, 236)),
            (150, 50, 100, 180, (0, 48, 236, 208)),
            (150, 50, 10, 10, (0, 0, 144, 144)),
            (150, 50, 300, 240, (168, 108, 152, 148)),
            (150, 50, 160, 128, (28, 0, 268, 256)),
            // Falloff 100: outer collapses to the midpoint. These are
            // computed, not observed (the search tests' hardness-1
            // strokes); the +1 max edge makes them wider than the
            // falloff-50 law of the same sizes.
            (15.36, 100, 40, 32, (32, 24, 20, 20)),
            (8, 100, 36, 20, (32, 16, 12, 12)),
        ]
        for testCase in cases {
            let box = RetouchEngine.strokeBox(
                centerX: testCase.x, centerY: testCase.y,
                brushSize: testCase.size, falloff: testCase.falloff,
                width: 320, height: 256)
            XCTAssertEqual(box?.x, testCase.box.x,
                           "size \(testCase.size) falloff \(testCase.falloff)")
            XCTAssertEqual(box?.y, testCase.box.y,
                           "size \(testCase.size) falloff \(testCase.falloff)")
            XCTAssertEqual(box?.w, testCase.box.w,
                           "size \(testCase.size) falloff \(testCase.falloff)")
            XCTAssertEqual(box?.h, testCase.box.h,
                           "size \(testCase.size) falloff \(testCase.falloff)")
        }
        // Degenerate sizes and centers fully outside the image record nothing.
        XCTAssertNil(RetouchEngine.strokeBox(
            centerX: 160, centerY: 128, brushSize: 0, falloff: 50,
            width: 320, height: 256))
        XCTAssertNil(RetouchEngine.strokeBox(
            centerX: .nan, centerY: 128, brushSize: 26, falloff: 50,
            width: 320, height: 256))
        XCTAssertNil(RetouchEngine.strokeBox(
            centerX: -1000, centerY: -1000, brushSize: 7, falloff: 50,
            width: 320, height: 256))
    }

    // MARK: - The cover raster (the decoded EndPathLocked blend)

    private func inflate(_ name: String) throws -> [UInt8] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "bin.deflate",
                                                  subdirectory: "NativeAutoSource"))
        let packed = try Data(contentsOf: url)
        var output = [UInt8](repeating: 0, count: 4 * 1024 * 1024)
        let size = compression_decode_buffer(&output, output.count,
                                              (packed as NSData).bytes,
                                              packed.count, nil, COMPRESSION_ZLIB)
        XCTAssertGreaterThan(size, 0)
        return Array(output[0..<size])
    }

    /// The archived clone vec's sealed rect: the stroke footprint
    /// [floor(c - outer), ceil(c + outer)) quantized to the 4-pixel grid
    /// (brush 8 falloff 100 at (96,48) -> [92,100) x [44,52)). Every frozen
    /// probe cover renders this exact rect of solid 255s with clean edges.
    private var cloneRect: (x: Int, y: Int, w: Int, h: Int) {
        RetouchEngine.sealedRect(centerX: 96, centerY: 48, brushSize: 8, falloff: 100,
                                 width: 320, height: 256)!
    }

    /// The layer coverage the search scores against: the analysed arrows'
    /// sealed rects plus the new stroke drawn through the decoded
    /// EndPathLocked blend - the dithered Q16 union with the per-tile
    /// seeded PRNG - at the drawing revision its BeginPath captured. The big
    /// probe's bare (200,100) case was drawn at revision 5 (recovered from
    /// the frozen cover by solving the two 64x64 tiles' BlendDither16 seeds
    /// and inverting the tile-origin hash). The FULL 320x256 buffer matches
    /// byte-for-byte - the clone rect, the dithered disc and all the zeros.
    func testCoverRasterMatchesBigProbeCase0() throws {
        let cover = try inflate("bigcase0-cover")
        XCTAssertEqual(cover.count, 320 * 256)
        let rect = cloneRect
        XCTAssertEqual(rect.x, 92)
        XCTAssertEqual(rect.y, 44)
        XCTAssertEqual(rect.w, 8)
        XCTAssertEqual(rect.h, 8)
        let raster = RetouchEngine.searchCoverRaster(
            sealedRects: [cloneRect],
            stroke: ([NativeCoverBrushDab(x: 200, y: 100, size: 26, hardness: 50,
                                          opacity: 100, flow: 100)], 5),
            width: 320, height: 256)
        var mismatches = 0
        for (index, value) in cover.enumerated() where raster.pixels[index] != value {
            mismatches += 1
        }
        XCTAssertEqual(mismatches, 0, "the full case-0 cover must be byte-exact")
    }

    /// The corner-clipped bare (10,10) case, drawn at revision 49. The only
    /// tile is (0,0) and the stroke box clips at the image origin; the full
    /// buffer still matches byte-for-byte.
    func testCoverRasterMatchesBigProbeCornerCase() throws {
        let cover = try inflate("bigcase4-cover")
        XCTAssertEqual(cover.count, 320 * 256)
        let raster = RetouchEngine.searchCoverRaster(
            sealedRects: [cloneRect],
            stroke: ([NativeCoverBrushDab(x: 10, y: 10, size: 26, hardness: 50,
                                          opacity: 100, flow: 100)], 49),
            width: 320, height: 256)
        var mismatches = 0
        for (index, value) in cover.enumerated() where raster.pixels[index] != value {
            mismatches += 1
        }
        XCTAssertEqual(mismatches, 0, "the full case-4 cover must be byte-exact")
    }

    /// The giant probe's brush-150 case 2: the (100,180) stroke at drawing
    /// revision 27, whose fourteen tiles' seeds all invert to that revision
    /// (the probe document's revision counter had advanced through the
    /// earlier cases' drawing operations; their strokes are gone from the
    /// layer, which carries only its current vecs - the clone rect and the
    /// new stroke). The new disc blends ONTO the clone rect where they
    /// overlap (rows 48..52). The FULL buffer matches byte-for-byte.
    func testCoverRasterMatchesGiantProbeStroke() throws {
        let cover = try inflate("giantcase2-cover")
        XCTAssertEqual(cover.count, 320 * 256)
        let raster = RetouchEngine.searchCoverRaster(
            sealedRects: [cloneRect],
            stroke: ([NativeCoverBrushDab(x: 100, y: 180, size: 150, hardness: 50,
                                          opacity: 100, flow: 100)], 27),
            width: 320, height: 256)
        var mismatches = 0
        var examples: [String] = []
        for (index, value) in cover.enumerated() where raster.pixels[index] != value {
            mismatches += 1
            if examples.count < 8 {
                examples.append("(\(index % 320),\(index / 320)) cover \(value) mine \(raster.pixels[index])")
            }
        }
        XCTAssertEqual(mismatches, 0, "the full giant cover must be byte-exact: \(examples.joined(separator: "; "))")
    }

    /// The `heal-auto-erased-dng` probe: a placed Heal analysed, its
    /// coverage erased at the same spot (brush 12 falloff 100, the odd
    /// mode-3 stroke), then a mode-101 Heal drawn over the erased area
    /// (brush 16 falloff 50). The search's live cover is the Cover's
    /// DRAWING MASK - the archived Gray8 coverage with the erase's
    /// destination-out folded in - plus the new stroke's dab: the rect
    /// corner (92,44) = 234 (the dab over the erase residue 255 -> 12 at
    /// the falloff weight 974/1024, NOT a rect-refilled 255), and the
    /// half-open max-edge pixels (100,44), (92,52), (100,52) = 233 (the
    /// dab over zero). The erase's own seed is unobservable (its residue
    /// unions never cross a byte boundary, so any seed reproduces the
    /// buffer); the new dab's drawing revision is 9. The FULL 320x256
    /// buffer matches byte-for-byte.
    func testCoverRasterMatchesErasedProbeCover() throws {
        let cover = try inflate("heal-erased0-cover")
        XCTAssertEqual(cover.count, 320 * 256)
        let erased = try NativeCoverBrushDab(x: 96, y: 48, size: 12, hardness: 100,
                                             opacity: 100, flow: 100)
            .erasing(from: rectUnionDrawing(), seed: 0)
        let raster = RetouchEngine.searchCoverRaster(
            drawing: erased,
            stroke: ([NativeCoverBrushDab(x: 96, y: 48, size: 16, hardness: 50,
                                          opacity: 100, flow: 100)], 9))
        assertCover(raster, matches: cover)
        // The residue chain the law names, pinned pointwise.
        XCTAssertEqual(Int(raster.pixels[44 * 320 + 92]), 234, "the rect corner keeps the erase residue")
        XCTAssertEqual(Int(raster.pixels[44 * 320 + 100]), 233, "the max-edge column was never covered")
        XCTAssertEqual(Int(raster.pixels[52 * 320 + 92]), 233, "the max-edge row was never covered")
        XCTAssertEqual(Int(raster.pixels[48 * 320 + 96]), 255, "the center saturates through the dab")
    }

    /// The `heal-auto-erased-reload-dng` probe: the same erased Heal, with
    /// a Save64/Load64 round-trip between the erase and the mode-101
    /// stroke. The drawBuf's erase vecs are NOT serialized in Cover, so a
    /// vec-replay cover would come back REFILLED - yet the reloaded
    /// document's search cover still shows the erased hole: the cover
    /// follows the ARCHIVED DRAWING (which the reload preserves, and whose
    /// erased state the reopened mask confirms: the sample reads 0), not a
    /// replayed vec list. The reloaded drawing revision is 16. The FULL
    /// 320x256 buffer matches byte-for-byte.
    func testCoverRasterMatchesErasedReloadProbeCover() throws {
        let cover = try inflate("heal-erased-reload0-cover")
        XCTAssertEqual(cover.count, 320 * 256)
        let erased = try NativeCoverBrushDab(x: 96, y: 48, size: 12, hardness: 100,
                                             opacity: 100, flow: 100)
            .erasing(from: rectUnionDrawing(), seed: 0)
        let raster = RetouchEngine.searchCoverRaster(
            drawing: erased,
            stroke: ([NativeCoverBrushDab(x: 96, y: 48, size: 16, hardness: 50,
                                          opacity: 100, flow: 100)], 16))
        assertCover(raster, matches: cover)
    }

    /// The `heal-auto-multi-dab-dng` symmetric stroke's COVER: the drawing
    /// plus the FULL dab list's accumulated Q8 scratch (the per-dab
    /// `((weight >> 8) * (65280 - current)) >> 12` accumulation, blended
    /// once per tile through the dithered EndPath blend). The stroke's
    /// drawing revision is 7 (solved by the tile seed scan over the four
    /// touched tiles). The FULL 320x256 buffer matches byte-for-byte.
    func testCoverRasterMatchesMultiDabProbeCover() throws {
        let cover = try inflate("heal-multidab0-cover")
        XCTAssertEqual(cover.count, 320 * 256)
        let samples: [NativeCoverBrushStroke.Sample] = [
            .init(x: 96, y: 48, time: 100, size: 16, hardness: 50, opacity: 100, flow: 100),
            .init(x: 104, y: 52, time: 130, size: 16, hardness: 50, opacity: 100, flow: 100),
            .init(x: 112, y: 56, time: 160, size: 16, hardness: 50, opacity: 100, flow: 100),
            .init(x: 120, y: 60, time: 190, size: 16, hardness: 50, opacity: 100, flow: 100)
        ]
        let dabs = try NativeCoverBrushStroke.deposits(for: samples, maximumDeposits: 65_536)
        XCTAssertEqual(dabs.count, 5)
        let raster = RetouchEngine.searchCoverRaster(
            drawing: rectUnionDrawing(),
            stroke: (dabs, 7))
        assertCover(raster, matches: cover)
    }

    /// The frozen probes' base drawing: the archived coverage of the
    /// analysed arrows, whose seeded fixture IS the sealed rect union.
    private func rectUnionDrawing() -> NativeMaskArchive.Raster {
        RetouchEngine.searchCoverRaster(sealedRects: [cloneRect], width: 320, height: 256)
    }

    private func assertCover(_ raster: NativeMaskArchive.Raster, matches cover: [UInt8]) {
        var mismatches = 0
        var examples: [String] = []
        for (index, value) in cover.enumerated() where raster.pixels[index] != value {
            mismatches += 1
            if examples.count < 8 {
                examples.append("(\(index % 320),\(index / 320)) cover \(value) mine \(raster.pixels[index])")
            }
        }
        XCTAssertEqual(mismatches, 0, "the full probe cover must be byte-exact: \(examples.joined(separator: "; "))")
    }

    /// The `heal-auto-multi-dab-dng` probe: the native resolves the
    /// deferred mode-101 stroke at EndPath, AFTER the whole path was
    /// drawn, so the search sees the FULL stroke's footprint - not the
    /// press dab. The stroke box is the UNION of the per-dab stroke-box
    /// laws over the dab list (the spacing-law deposits), the stroke's
    /// mask patch is the zone replay of the full dab list, and the auto
    /// Vec's destination is THE STROKE BOX'S CENTER. The offset variant
    /// separates the destination laws: its samples' mean is (74,53) and
    /// its dabs' centroid ~(109.9,54.6), but the box center (110,56) is
    /// what the refit reports. Both frozen mask patches match
    /// byte-for-byte (the stride-64 dumps, every sample of the windows).
    func testStrokeFootprintMatchesMultiDabProbe() throws {
        // The symmetric path: four even samples, brush 16 falloff 50,
        // no airbrush rate.
        let symmetric: [NativeCoverBrushStroke.Sample] = [
            .init(x: 96, y: 48, time: 100, size: 16, hardness: 50, opacity: 100, flow: 100),
            .init(x: 104, y: 52, time: 130, size: 16, hardness: 50, opacity: 100, flow: 100),
            .init(x: 112, y: 56, time: 160, size: 16, hardness: 50, opacity: 100, flow: 100),
            .init(x: 120, y: 60, time: 190, size: 16, hardness: 50, opacity: 100, flow: 100)
        ]
        let footprint = try XCTUnwrap(RetouchEngine.strokeFootprint(
            samples: symmetric, rate: 0, width: 320, height: 256))
        XCTAssertEqual(footprint.box.x, 80)
        XCTAssertEqual(footprint.box.y, 32)
        XCTAssertEqual(footprint.box.w, 56)
        XCTAssertEqual(footprint.box.h, 44)
        XCTAssertEqual(footprint.destination.x, 108)
        XCTAssertEqual(footprint.destination.y, 54)
        try assertMaskPatch(footprint.mask, box: footprint.box, fixture: "heal-multidab0-rawmask")

        // The offset variant: a short segment then a long one.
        let offset: [NativeCoverBrushStroke.Sample] = [
            .init(x: 96, y: 48, time: 100, size: 16, hardness: 50, opacity: 100, flow: 100),
            .init(x: 100, y: 50, time: 130, size: 16, hardness: 50, opacity: 100, flow: 100),
            .init(x: 126, y: 62, time: 160, size: 16, hardness: 50, opacity: 100, flow: 100)
        ]
        let offsetFootprint = try XCTUnwrap(RetouchEngine.strokeFootprint(
            samples: offset, rate: 0, width: 320, height: 256))
        XCTAssertEqual(offsetFootprint.box.x, 80)
        XCTAssertEqual(offsetFootprint.box.y, 32)
        XCTAssertEqual(offsetFootprint.box.w, 60)
        XCTAssertEqual(offsetFootprint.box.h, 48)
        XCTAssertEqual(offsetFootprint.destination.x, 110)
        XCTAssertEqual(offsetFootprint.destination.y, 56)
        try assertMaskPatch(offsetFootprint.mask, box: offsetFootprint.box,
                            fixture: "heal-multidab1-rawmask")
    }

    /// The frozen rawmask dumps are stride-64 planes over the stroke box.
    private func assertMaskPatch(_ patch: [UInt8], box: (x: Int, y: Int, w: Int, h: Int),
                                 fixture: String) throws {
        let dump = try inflate(fixture)
        XCTAssertEqual(dump.count, 64 * box.h)
        XCTAssertEqual(patch.count, box.w * box.h)
        var mismatches = 0
        var examples: [String] = []
        for row in 0..<box.h {
            for column in 0..<box.w {
                let got = dump[row * 64 + column]
                let mine = patch[row * box.w + column]
                if got != mine {
                    mismatches += 1
                    if examples.count < 8 {
                        examples.append("(\(box.x + column),\(box.y + row)) dump \(got) mine \(mine)")
                    }
                }
            }
        }
        XCTAssertEqual(mismatches, 0, "the frozen stroke mask patch must be byte-exact: \(examples.joined(separator: "; "))")
    }

    // MARK: - Fixtures

    func testNativeZoneBoxSearchMatchesTheRadiusRoute() throws {
        // The mode-101 native entry (the stored zone boxes as the sealed
        // rects) must agree with the radius route when the boxes carry the
        // same rects the radius law derives - on the identity raw size the
        // box [left, right, top, bottom] is the rect exactly.
        let width = 96
        let height = 64
        let rgba = gradientRGBA(width: width, height: height)
        let target = CGPoint(x: 40.0 / 96.0, y: 32.0 / 64.0)
        let arrow = RetouchEngine.ExistingArrow(
            source: CGPoint(x: 58.0 / 96.0, y: 24.0 / 64.0),
            destination: CGPoint(x: 20.0 / 96.0, y: 28.0 / 64.0),
            radius: 0.05,
            hardness: 1,
            opacity: 1
        )
        let radiusRoute = try XCTUnwrap(RetouchEngine.nativeSearchSource(
            target: target, brushRadius: 0.08, hardness: 1, opacity: 1,
            existingArrows: [arrow], drawingRevision: 0,
            rgba: rgba, width: width, height: height
        ))
        let longestEdge = CGFloat(max(width, height))
        let arrowRadius = max(1, arrow.radius * longestEdge)
        let rect = try XCTUnwrap(RetouchEngine.sealedRect(
            centerX: Float(arrow.destination.x * CGFloat(width)),
            centerY: Float(arrow.destination.y * CGFloat(height)),
            brushSize: Float(2) * Float(arrowRadius),
            falloff: arrow.hardness * 100,
            width: width, height: height))
        let zoneRoute = try XCTUnwrap(RetouchEngine.nativeSearchSource(
            target: target, brushRadius: 0.08, hardness: 1, opacity: 1,
            arrows: [(source: arrow.source, destination: arrow.destination)],
            rawZoneBoxes: [SIMD4(Int32(rect.x), Int32(rect.x + rect.w),
                                 Int32(rect.y), Int32(rect.y + rect.h))],
            rawSize: CGSize(width: width, height: height),
            drawing: RetouchEngine.searchCoverRaster(
                sealedRects: [rect], width: width, height: height),
            drawingRevision: 0, rgba: rgba, width: width, height: height
        ))
        XCTAssertEqual(zoneRoute.x, radiusRoute.x, accuracy: 1e-9)
        XCTAssertEqual(zoneRoute.y, radiusRoute.y, accuracy: 1e-9)
    }

    /// The native's search refuses a drawing on a different grid than the
    /// analysis raster: its own entry guard logs "mask and image dimension
    /// mismatch" and Update appends no auto arrow (the
    /// heal-auto-source-crop-dng probe - even 288x232 and odd 319x251
    /// DefaultCropSize crops both leave the drawing at the raw grid while
    /// the developed raster is the crop, and every mode-101 stroke returns
    /// without the arrow). The port must refuse too, not resample.
    func testNativeSearchRefusesAMismatchedDrawingGrid() throws {
        let width = 96, height = 64
        let rgba = gradientRGBA(width: width, height: height)
        let target = CGPoint(x: 40.0 / 96.0, y: 32.0 / 64.0)
        // The drawing at the raw grid (320x256) against the cropped
        // analysis raster (96x64): both search entries return nil.
        let drawing = RetouchEngine.searchCoverRaster(
            sealedRects: [(x: 20, y: 20, w: 16, h: 16)], width: 320, height: 256)
        XCTAssertNil(RetouchEngine.nativeSearchSource(
            target: target, brushRadius: 0.08, hardness: 1, opacity: 1,
            arrows: [], rawZoneBoxes: [],
            rawSize: CGSize(width: 320, height: 256),
            drawing: drawing, drawingRevision: 0, rgba: rgba, width: width, height: height))
        let samples: [NativeCoverBrushStroke.Sample] = [
            .init(x: 40, y: 32, time: 100, size: 16, hardness: 50, opacity: 100, flow: 100),
            .init(x: 44, y: 34, time: 130, size: 16, hardness: 50, opacity: 100, flow: 100)
        ]
        XCTAssertNil(RetouchEngine.nativeStrokeSearchSource(
            samples: samples, rate: 0, arrows: [], rawZoneBoxes: [],
            rawSize: CGSize(width: 320, height: 256),
            drawing: drawing, drawingRevision: 0, rgba: rgba, width: width, height: height))
    }

    private func solidRGBA(width: Int, height: Int, value: UInt8) -> [UInt8] {
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for index in 0..<(width * height) {
            result[index * 4] = value
            result[index * 4 + 1] = value
            result[index * 4 + 2] = value
        }
        return result
    }

    /// Quadratic in x and y, so any nonzero translation leaves patch variance.
    private func noisyRGBA(width: Int, height: Int) -> [UInt8] {
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let value = UInt8((x * x * 13 + y * y * 7) % 256)
                let index = (y * width + x) * 4
                result[index] = value
                result[index + 1] = value
                result[index + 2] = value
            }
        }
        return result
    }

    /// A gentle per-channel linear gradient: any nonzero translation leaves
    /// patch variance, but the inpaint at the stroke ring is near identity.
    private func gradientRGBA(width: Int, height: Int) -> [UInt8] {
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                result[index] = UInt8(min(255, 30 + 2 * x))
                result[index + 1] = UInt8(min(255, 40 + 3 * y))
                result[index + 2] = UInt8(min(255, 20 + x + y))
            }
        }
        return result
    }

    private func fill(
        _ rgba: inout [UInt8],
        width: Int,
        rect: CGRect,
        value: UInt8
    ) {
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                let index = (y * width + x) * 4
                rgba[index] = value
                rgba[index + 1] = value
                rgba[index + 2] = value
            }
        }
    }

    // MARK: - The process-wide drawing revision

    /// The native law (EndPathAuto 0x1250c28..c3c): BeginPath
    /// captures the CURRENT value of the shared counter and each
    /// committed stroke's EndPath fetch-adds one for the next
    /// stroke. The app's shared counter follows the same
    /// capture-then-advance cadence.
    func testDrawingRevisionAdvanceLaw() {
        let before = RetouchEngine.shared.drawingRevision()
        RetouchEngine.shared.advanceDrawingRevision()
        XCTAssertEqual(RetouchEngine.shared.drawingRevision(), before &+ 1)
    }
}
