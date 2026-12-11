import CoreImage
import ImageIO
import XCTest
@testable import ImageCore

final class MaskGuideDestinationTests: XCTestCase {
    func testNormalRenderingKeepsGeometrySharpeningProofAndRecipeOutput() {
        var settings = neutral()
        settings.geometry.rotation = 90
        settings.sharpening.amount = 75
        settings.outputProfileID = "recipe.icc"
        settings.isSoftProofingEnabled = true
        let normal = chain(settings, .normal)
        XCTAssertTrue(normal.contains { $0 is GeometryOperation })
        XCTAssertTrue(normal.contains { $0 is SharpenOperation })
        XCTAssertTrue(normal.contains { $0 is SoftProofingOperation })
        XCTAssertFalse(normal.contains { $0 is ICCOutputOperation })
        settings.isSoftProofingEnabled = false
        XCTAssertTrue(chain(settings, .normal).contains { $0 is ICCOutputOperation })
        for destination: IC_RenderDestination in [.automask20, .computedLuma23] {
            let guide = chain(settings, destination)
            XCTAssertFalse(guide.contains { $0 is GeometryOperation || $0 is SharpenOperation })
            XCTAssertFalse(guide.contains { $0 is SoftProofingOperation || $0 is ICCOutputOperation })
        }
    }

    func testLumaGuideRetainsDevelopmentAndEarlierLocalsInsteadOfUsingAutomaskEarlyCut() {
        var settings = neutral()
        settings.exposure = 1
        settings.brightness = 4
        settings.levels.levelsRGB.midtone = 1.2
        settings.noiseReduction.luminance = 30
        settings.localAdjustments[0].maskData = [1]
        settings.localAdjustments[0].maskWidth = 1
        settings.localAdjustments[0].maskHeight = 1
        settings.localAdjustments[0].settings.sharpening.amount = 42
        settings.localAdjustments[0].repairArrows = [.init(source: CGPoint(x: 0.2, y: 0.5),
            destination: CGPoint(x: 0.8, y: 0.5), kind: .clone, radius: 0.1, hardness: 1, opacity: 1)]
        let guide = chain(settings, .computedLuma23)
        XCTAssertTrue(guide.contains { $0 is ExposureOperation })
        XCTAssertTrue(guide.contains { $0 is ColorControlsOperation })
        XCTAssertTrue(guide.contains { $0 is ColorLUTOperation })
        XCTAssertTrue(guide.contains { $0 is NoiseReductionOperation })
        XCTAssertTrue(guide.contains { $0 is LocalAdjustmentsOperation })
        XCTAssertTrue(guide.contains { $0 is RepairOperation })
        XCTAssertEqual(settings.localAdjustments[0].settings.sharpening.amount, 42)
    }

    func testOnlyGlobalColorEditorCorrectionsAreRemovedNotLevelsAndCurves() {
        var settings = neutral()
        settings.colorCorrectionList.count = 1
        XCTAssertTrue(chain(settings, .normal).contains { $0 is ColorLUTOperation })
        XCTAssertFalse(chain(settings, .computedLuma23).contains { $0 is ColorLUTOperation })
        settings.levels.levelsRGB.midtone = 1.3
        XCTAssertTrue(chain(settings, .computedLuma23).contains { $0 is ColorLUTOperation })
        XCTAssertEqual(settings.colorCorrectionList.count, 1)
    }

    func testDestinationIsPartOfCacheIdentityEvenForIdenticalOperationLists() {
        let settings = neutral()
        let normal = chain(settings, .normal)
        let automask = chain(settings, .automask20)
        let luma = chain(settings, .computedLuma23)
        func names(_ operations: [ImageOperation]) -> [String] { operations.map { String(describing: type(of: $0)) } }
        XCTAssertEqual(names(normal), names(automask))
        XCTAssertEqual(names(automask), names(luma))
        let context = CIContext()
        let pipeline = RawImageEngine.RenderPipeline(sourceImage: CIImage(color: .black), context: context)
        let keys = Set([IC_RenderDestination.normal, .automask20, .computedLuma23].map {
            pipeline.operationSignature(for: normal, destination: $0)
        })
        XCTAssertEqual(keys.count, 3)
    }

    func testLumaRGB16ReadbackIgnoresRecipeProfilesGeometryAndGlobalSharpening() throws {
        let source = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6))
            .cropped(to: CGRect(x: 0, y: 0, width: 7, height: 3))
        let clean = neutral()
        var dirty = clean
        dirty.geometry.rotation = 90
        dirty.geometry.cropRect = CGRect(x: 0.2, y: 0.3, width: 0.5, height: 0.5)
        dirty.flipHorizontal = true
        dirty.sharpening.amount = 200
        dirty.outputProfileID = "missing-recipe.icc"
        dirty.isSoftProofingEnabled = true
        dirty.proofingProfileID = "missing-proof.icc"
        dirty.showGamutWarning = true
        let expected = try MaskRefineGuideRenderer.render(source: source, settings: clean,
            width: 7, height: 3, destination: .computedLuma23)
        let actual = try MaskRefineGuideRenderer.render(source: source, settings: dirty,
            width: 7, height: 3, destination: .computedLuma23)
        XCTAssertEqual(actual.rgb16, expected.rgb16)
        var developed = clean
        developed.exposure = 1
        let brighter = try MaskRefineGuideRenderer.render(source: source, settings: developed,
            width: 7, height: 3, destination: .computedLuma23)
        XCTAssertNotEqual(brighter.rgb16, expected.rgb16)
    }

    func testImmutableGuideSourcesKeepDestinationAndSeparateOwnedCaches() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MaskGuideDestinations-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = CIContext()
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func write(_ color: CIColor) throws {
            try context.writePNGRepresentation(of: CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 3, height: 2)),
                to: url, format: .RGBA8, colorSpace: space)
        }
        try write(CIColor(red: 0.1, green: 0.2, blue: 0.3))
        let automask = MaskRefineGuideRenderer.Source(url: url, width: 3, height: 2, settings: neutral())
        let luma = MaskRefineGuideRenderer.Source(url: url, width: 3, height: 2, settings: neutral(), destination: .computedLuma23)
        XCTAssertEqual(automask.destination, .automask20)
        XCTAssertEqual(luma.destination, .computedLuma23)
        let first = try automask.load()
        try write(CIColor(red: 0.7, green: 0.8, blue: 0.9))
        let second = try luma.load()
        XCTAssertNotEqual(first.rgb16, second.rgb16)
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(try automask.load().rgb16, first.rgb16)
        XCTAssertEqual(try luma.load().rgb16, second.rgb16)
    }

    func testDevelopedTIFFGuidesKeepEncodedSourceChannels() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DevelopedGuide-\(UUID()).tiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let pixels: [UInt16] = [3_000, 4_000, 16_000, .max, 21_720, 22_720, 30_235, .max]
        let data = pixels.withUnsafeBytes { Data($0) }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = CGBitmapInfo.byteOrder16Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(CGImage(width: 2, height: 1, bitsPerComponent: 16, bitsPerPixel: 64,
                                          bytesPerRow: 16, space: space, bitmapInfo: bitmap, provider: provider,
                                          decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        var settings = neutral()
        settings.exposure = 1
        settings.brightness = 20
        settings.toneCurveID = "Film"
        for guide in MaskRefineGuideRenderer.Destination.allCases {
            let result = try MaskRefineGuideRenderer.render(from: url, settings: settings,
                                                            width: 2, height: 1, destination: guide)
            XCTAssertEqual(result.rgb16, [3_000, 4_000, 16_000, 21_720, 22_720, 30_235])
        }
    }

    func testEarlySensorGuideTruncatesBalancedChannelsWithoutGamma() throws {
        let pixels: [UInt16] = [6, 2, 5, .max, 8_000, 10_001, 45_000, .max]
        let source = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: 16,
                             size: CGSize(width: 2, height: 1), format: .RGBA16, colorSpace: nil)

        let result = try MaskRefineGuideRenderer.renderSensorGuide(source: source, gains: SIMD3(1.25, 1, 1.5),
                                                                   bounds: source.extent)
        XCTAssertEqual(result.rgb16, [7, 2, 7, 10_000, 10_001, .max])
    }

    private func neutral() -> IC_ProcessSettings {
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        settings.sharpening.amount = 0
        settings.noiseReduction.luminance = 0
        settings.noiseReduction.color = 0
        return settings
    }

    private func chain(_ settings: IC_ProcessSettings, _ destination: IC_RenderDestination) -> [ImageOperation] {
        OperationChainBuilder().buildChain(SImageOperationAllParameters(settings: settings, quality: .render, destination: destination))
    }
}
