import CoreImage
import XCTest
@testable import ImageCore

final class RetouchRenderingTests: XCTestCase {
    private let context = CIContext(options: [.useSoftwareRenderer: true])

    func testCloneCopiesSourcePatchToDestination() {
        let input = makeImage(redValues: [0.1, 0.2, 0.3, 0.4, 0.8, 0.8, 0.8, 0.8])
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].repairArrows = [IC_RepairArrow(
            source: CGPoint(x: 0.25, y: 0.5),
            destination: CGPoint(x: 0.75, y: 0.5),
            kind: .clone,
            radius: 0.2,
            hardness: 1,
            opacity: 1
        )]

        let output = RepairOperation().execute(
            input: input,
            settings: settings,
            parameters: SImageOperationAllParameters(settings: settings, quality: .render)
        )
        let values = renderRed(output, width: 8)

        XCTAssertEqual(values[0], 0.1, accuracy: 0.03)
        XCTAssertLessThan(values[6], 0.55)
        XCTAssertGreaterThan(abs(values[6] - 0.8), 0.15)
    }

    func testHealTransfersDetailWithoutUsingSyntheticNoOp() {
        let input = makeImage(redValues: [0.1, 0.9, 0.1, 0.9, 0.6, 0.6, 0.6, 0.6])
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].repairArrows = [IC_RepairArrow(
            source: CGPoint(x: 0.25, y: 0.5),
            destination: CGPoint(x: 0.75, y: 0.5),
            kind: .heal,
            radius: 0.22,
            hardness: 1,
            opacity: 1
        )]

        let output = RepairOperation().execute(
            input: input,
            settings: settings,
            parameters: SImageOperationAllParameters(settings: settings, quality: .render)
        )
        let values = renderRed(output, width: 8)

        XCTAssertEqual(values[0], 0.1, accuracy: 0.03)
        XCTAssertGreaterThan(abs(values[6] - 0.6), 0.03)
    }

    func testSkinEveningActuallySmoothsMaskedTexture() {
        var source = [Float](repeating: 0.2, count: 25)
        source[12] = 1
        let input = makeImage(redValues: source, width: 5)
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].maskData = [Float](repeating: 1, count: 25)
        settings.localAdjustments[0].maskWidth = 5
        settings.localAdjustments[0].maskHeight = 5
        settings.localAdjustments[0].settings.retouching.skinEveningAmount = 100
        settings.localAdjustments[0].settings.retouching.skinEveningTexture = 0

        let output = LocalAdjustmentsOperation().execute(
            input: input,
            settings: settings,
            parameters: SImageOperationAllParameters(
                settings: settings,
                quality: .render,
                fullSize: CGSize(width: 5, height: 5)
            )
        )
        let values = renderRed(output, width: 5, height: 5)

        XCTAssertLessThan(values[12], 0.85)
        XCTAssertGreaterThan(values[11], 0.2)
    }

    func testTeethWhiteningBrightensMaskedPixels() {
        let input = makeImage(redValues: [0.35, 0.35])
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].maskData = [1, 1]
        settings.localAdjustments[0].maskWidth = 2
        settings.localAdjustments[0].maskHeight = 1
        settings.localAdjustments[0].settings.retouching.teethWhiteningBrightness = 100

        let output = LocalAdjustmentsOperation().execute(
            input: input,
            settings: settings,
            parameters: SImageOperationAllParameters(
                settings: settings,
                quality: .render,
                fullSize: CGSize(width: 2, height: 1)
            )
        )

        XCTAssertGreaterThan(renderRed(output, width: 2)[0], 0.5)
    }

    func testCroppedPortraitCoverageMatchesFullGridBeforeAndAfterScaling() {
        let tile: [Float] = [1, 0, 0.75, 0.25, 0, 1]
        // Include a patch spanning the horizontal and vertical boundaries
        // of a provider tile, with partial tiles on both outer edges.
        for (columns, rows, x, y, scale) in [(8, 5, 2, 1, 1), (8, 5, 2, 1, 3), (533, 517, 255, 255, 1)] {
            var full = [Float](repeating: 0, count: columns * rows)
            for row in 0..<2 {
                let i = (y + row) * columns + x
                full.replaceSubrange(i..<(i + 3), with: tile[(3 * row)..<(3 * row + 3)])
            }
            let w = columns * scale, h = rows * scale
            let input = makeImage(redValues: [Float](repeating: 0.35, count: w * h), width: w)
            func render(cropped: Bool) -> [Float] {
                var layer = IC_LocalAdjustCfg(layerId: 16)
                layer.maskWidth = cropped ? 3 : columns
                layer.maskHeight = cropped ? 2 : rows
                layer.maskData = cropped ? tile : full
                if cropped { layer.portraitPlacement = .init(x: x, y: y, width: columns, height: rows) }
                layer.settings.retouching.teethWhiteningBrightness = 100
                var settings = IC_ProcessSettings()
                settings.portraitAdjustments = [layer]
                let output = LocalAdjustmentsOperation().execute(
                    input: input, settings: settings,
                    parameters: SImageOperationAllParameters(settings: settings, quality: .render,
                                                             fullSize: CGSize(width: w, height: h)))
                return renderRed(output, width: w, height: h)
            }
            let reference = render(cropped: false)
            let result = render(cropped: true)
            XCTAssertGreaterThan(reference.max() ?? 0, 0.4)
            XCTAssertTrue(result == reference, "Mask changed on a \(w) × \(h) render")
        }
    }

    func testEyeBrighteningAffectsOnlyTheLayerMask() {
        let input = makeImage(redValues: [0.25, 0.25])
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].maskData = [1, 0]
        settings.localAdjustments[0].maskWidth = 2
        settings.localAdjustments[0].maskHeight = 1
        settings.localAdjustments[0].settings.retouching.eyeBrightBothIrisAmount = 100

        let output = LocalAdjustmentsOperation().execute(
            input: input,
            settings: settings,
            parameters: SImageOperationAllParameters(
                settings: settings,
                quality: .render,
                fullSize: CGSize(width: 2, height: 1)
            )
        )
        let values = renderRed(output, width: 2)

        XCTAssertGreaterThan(values[0], 0.28)
        XCTAssertEqual(values[1], 0.25, accuracy: 0.03)
    }

    func testBothIrisFoldsIntoEachEyeByAdditionClampedTo100() {
        // Measured in TranslateToICRetouchingSettings: the per-eye
        // amount fed to the engine is min(100, max(0, perEye + both))
        // - so left 60 + both 40 saturates at the same strength as
        // both 100, and both must exceed the old max()-style read of
        // a 40-only amount.
        func render(left: Float, both: Float) -> [Float] {
            let input = makeImage(redValues: [0.25, 0.25])
            var settings = IC_ProcessSettings()
            settings.localAdjustments[0].maskData = [1, 1]
            settings.localAdjustments[0].maskWidth = 2
            settings.localAdjustments[0].maskHeight = 1
            settings.localAdjustments[0].settings.retouching.eyeBrightLeftIrisAmount = left
            settings.localAdjustments[0].settings.retouching.eyeBrightBothIrisAmount = both

            let output = LocalAdjustmentsOperation().execute(
                input: input,
                settings: settings,
                parameters: SImageOperationAllParameters(
                    settings: settings,
                    quality: .render,
                    fullSize: CGSize(width: 2, height: 1)
                )
            )
            return renderRed(output, width: 2)
        }

        let folded = render(left: 60, both: 40)
        let saturated = render(left: 0, both: 100)
        let bothOnly = render(left: 0, both: 40)

        XCTAssertEqual(folded[0], saturated[0], accuracy: 0.01)
        XCTAssertGreaterThan(folded[0], bothOnly[0] + 0.02)
        XCTAssertGreaterThan(folded[0], 0.28)
    }

    func testLayerOpacityScalesSkinFieldsButLeavesTeethAndEyesAbsolute() {
        // Measured in TranslateToICRetouchingSettings: ZRETOUCHINGOPACITY
        // (default 100) multiplies only the five skin amounts; teeth and
        // the eye amounts keep their absolute values at any opacity.
        func renderSkin(opacity: Float) -> Float {
            var source = [Float](repeating: 0.2, count: 25)
            source[12] = 1
            let input = makeImage(redValues: source, width: 5)
            var settings = IC_ProcessSettings()
            settings.localAdjustments[0].maskData = [Float](repeating: 1, count: 25)
            settings.localAdjustments[0].maskWidth = 5
            settings.localAdjustments[0].maskHeight = 5
            settings.localAdjustments[0].settings.retouching.skinEveningAmount = 80
            settings.localAdjustments[0].settings.retouching.layerOpacity = opacity

            let output = LocalAdjustmentsOperation().execute(
                input: input,
                settings: settings,
                parameters: SImageOperationAllParameters(
                    settings: settings,
                    quality: .render,
                    fullSize: CGSize(width: 5, height: 5)
                )
            )
            return renderRed(output, width: 5, height: 5)[12]
        }

        let full = renderSkin(opacity: 100)
        let half = renderSkin(opacity: 50)
        let zero = renderSkin(opacity: 0)

        XCTAssertLessThan(full, 0.85)
        XCTAssertGreaterThan(half, full + 0.02)
        XCTAssertEqual(zero, 1, accuracy: 0.03)

        func renderFlat(teeth: Float, iris: Float, opacity: Float) -> [Float] {
            let input = makeImage(redValues: [0.25, 0.25])
            var settings = IC_ProcessSettings()
            settings.localAdjustments[0].maskData = [1, 1]
            settings.localAdjustments[0].maskWidth = 2
            settings.localAdjustments[0].maskHeight = 1
            settings.localAdjustments[0].settings.retouching.teethWhiteningBrightness = teeth
            settings.localAdjustments[0].settings.retouching.eyeBrightBothIrisAmount = iris
            settings.localAdjustments[0].settings.retouching.layerOpacity = opacity

            let output = LocalAdjustmentsOperation().execute(
                input: input,
                settings: settings,
                parameters: SImageOperationAllParameters(
                    settings: settings,
                    quality: .render,
                    fullSize: CGSize(width: 2, height: 1)
                )
            )
            return renderRed(output, width: 2)
        }

        let teethFull = renderFlat(teeth: 100, iris: 0, opacity: 100)
        let teethZero = renderFlat(teeth: 100, iris: 0, opacity: 0)
        XCTAssertGreaterThan(teethFull[0], 0.5)
        XCTAssertEqual(teethFull[0], teethZero[0], accuracy: 0.01)

        let irisFull = renderFlat(teeth: 0, iris: 100, opacity: 100)
        let irisZero = renderFlat(teeth: 0, iris: 100, opacity: 0)
        XCTAssertGreaterThan(irisFull[0], 0.28)
        XCTAssertEqual(irisFull[0], irisZero[0], accuracy: 0.01)
    }

    func testFaceRecordsBoundTheRetouchEffectsToTheirRects() {
        // Measured: every per-face struct carries the FaceInfo rect and
        // the engine bounds each effect by its face (the per-face crop).
        // The port carries the rects in the mask space (normalized
        // top-left) and constrains the retouched result to their union -
        // a spike OUTSIDE the face rect stays untouched even under a
        // full-frame layer mask.
        func render(faces: [IC_RetouchFace]) -> [Float] {
            var source = [Float](repeating: 0.2, count: 25)
            source[11] = 1
            source[13] = 1
            let input = makeImage(redValues: source, width: 5)
            var settings = IC_ProcessSettings()
            settings.localAdjustments[0].maskData = [Float](repeating: 1, count: 25)
            settings.localAdjustments[0].maskWidth = 5
            settings.localAdjustments[0].maskHeight = 5
            settings.localAdjustments[0].settings.retouching.skinEveningAmount = 80
            settings.localAdjustments[0].settings.retouching.faces = faces

            let output = LocalAdjustmentsOperation().execute(
                input: input,
                settings: settings,
                parameters: SImageOperationAllParameters(
                    settings: settings,
                    quality: .render,
                    fullSize: CGSize(width: 5, height: 5)
                )
            )
            return renderRed(output, width: 5, height: 5)
        }

        // The face covers columns 0..2 (normalized x < 0.6): index 11
        // (row 2, col 1) is inside, index 13 (row 2, col 3) is outside.
        var face = IC_RetouchFace()
        face.rect = CGRect(x: 0, y: 0, width: 0.6, height: 1)
        let bounded = render(faces: [face])
        let unbounded = render(faces: [])

        XCTAssertLessThan(bounded[11], 0.85)
        XCTAssertEqual(bounded[13], 1, accuracy: 0.03)
        XCTAssertLessThan(unbounded[11], 0.85)
        XCTAssertLessThan(unbounded[13], 0.85)
        XCTAssertGreaterThan(bounded[13], unbounded[13] + 0.1)
    }

    func testPerFaceAmountsOverrideTheMirrorsWithinTheirRects() {
        // THE MEASURED PER-FACE CONTRACT: each face's record amounts
        // override the variant mirrors (the GetRetouchingLayerValue
        // precedence) and render within the face's rect. Face 1 carries
        // skinEveningAmount 100; face 2 carries 0 - the flat mirror 80
        // would smooth BOTH spikes, so an untouched second spike proves
        // the per-face override.
        var source = [Float](repeating: 0.2, count: 25)
        source[11] = 1
        source[13] = 1
        let input = makeImage(redValues: source, width: 5)
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].maskData = [Float](repeating: 1, count: 25)
        settings.localAdjustments[0].maskWidth = 5
        settings.localAdjustments[0].maskHeight = 5
        settings.localAdjustments[0].settings.retouching.skinEveningAmount = 80

        var strongFace = IC_RetouchFace()
        strongFace.rect = CGRect(x: 0, y: 0, width: 0.4, height: 1)
        strongFace.skinEveningAmount = 100
        var disabledFace = IC_RetouchFace()
        disabledFace.rect = CGRect(x: 0.6, y: 0, width: 0.4, height: 1)
        disabledFace.skinEveningAmount = 0
        settings.localAdjustments[0].settings.retouching.faces = [strongFace, disabledFace]

        let output = LocalAdjustmentsOperation().execute(
            input: input,
            settings: settings,
            parameters: SImageOperationAllParameters(
                settings: settings,
                quality: .render,
                fullSize: CGSize(width: 5, height: 5)
            )
        )
        let values = renderRed(output, width: 5, height: 5)

        // Column 1 (index 11) sits under the strong face: smoothed.
        XCTAssertLessThan(values[11], 0.85)
        // Column 3 (index 13) sits under the disabled face: untouched.
        XCTAssertEqual(values[13], 1, accuracy: 0.03)
    }

    /// THE MEASURED PROTECTION LAW (the IC tail's blemishProtectionMask
    /// handle at +0x1f04; the native tooltip: "Brush over areas to keep them
    /// protected from blemish removal"): the variant-owned protection
    /// coverage suppresses the blemish effect - a fully protected spike
    /// keeps its original value while every unprotected spike still gets the
    /// median. The protection raster shares the grids' identity alignment
    /// with the input and rendered arrays (row 0 = the image's TOP row), so
    /// the coverage sample at raster index 16 (row 3, col 1) protects the
    /// spike rendered at output index 16.
    func testBlemishProtectionSuppressesTheBlemishEffectUnderItsCoverage() {
        var source = [Float](repeating: 0.2, count: 25)
        source[16] = 1
        source[8] = 1
        let input = makeImage(redValues: source, width: 5)

        func render(protection: [Float]?) -> [Float] {
            var settings = IC_ProcessSettings()
            settings.localAdjustments[0].maskData = [Float](repeating: 1, count: 25)
            settings.localAdjustments[0].maskWidth = 5
            settings.localAdjustments[0].maskHeight = 5
            settings.localAdjustments[0].settings.retouching.blemishRemovalAmount = 80
            if let protection {
                settings.localAdjustments[0].settings.retouching.blemishProtectionMask =
                    (5, 5, protection)
            }
            let output = LocalAdjustmentsOperation().execute(
                input: input,
                settings: settings,
                parameters: SImageOperationAllParameters(
                    settings: settings,
                    quality: .render,
                    fullSize: CGSize(width: 5, height: 5)
                )
            )
            return renderRed(output, width: 5, height: 5)
        }

        var protection = [Float](repeating: 0, count: 25)
        protection[16] = 1
        let protected = render(protection: protection)
        let plain = render(protection: nil)

        // The protected spike keeps its original value; the unprotected one
        // (and both without any protection) still gets the median.
        XCTAssertEqual(protected[16], 1, accuracy: 0.03)
        XCTAssertLessThan(protected[8], 0.9)
        XCTAssertLessThan(plain[16], 0.9)
        XCTAssertLessThan(plain[8], 0.9)
    }

    private func makeImage(redValues: [Float], width: Int? = nil) -> CIImage {
        let imageWidth = width ?? redValues.count
        precondition(redValues.count.isMultiple(of: imageWidth))
        var pixels: [Float] = []
        for red in redValues { pixels.append(contentsOf: [red, red, red, 1]) }
        return CIImage(
            bitmapData: Data(bytes: pixels, count: pixels.count * MemoryLayout<Float>.size),
            bytesPerRow: imageWidth * 4 * MemoryLayout<Float>.size,
            size: CGSize(width: imageWidth, height: redValues.count / imageWidth),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
    }

    private func renderRed(_ image: CIImage, width: Int, height: Int = 1) -> [Float] {
        var pixels = [Float](repeating: 0, count: width * height * 4)
        context.render(
            image,
            toBitmap: &pixels,
            rowBytes: width * 4 * MemoryLayout<Float>.size,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }
    }
}
