import AppCoreShared
import CoreGraphics
import ImageIO
import XCTest

final class ExportEngineTests: XCTestCase {
    private var context: ObjectContext!
    private var variant: VariantBase!
    private var queue: BatchQueue!
    private var tempDir: URL!
    private var sourceURL: URL!

    override func setUpWithError() throws {
        context = ObjectContext()
        queue = BatchQueue()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-one-export-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        sourceURL = tempDir.appendingPathComponent("source.png")
        try makeSourceImage(at: sourceURL, width: 80, height: 60)

        let image = ImageBase(imageUUID: "export-img", path: sourceURL.path, context: context)
        variant = VariantBase(variantUUID: "export-var", image: image, context: context)
        variant.mcVariant = MCVariant(dictionary: ["ZEXPOSURE": 0.25, "ZCONTRAST": 5.0])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testJPEGExportProducesDecodableScaledImage() throws {
        let recipe = OutputRecipe(name: "JPEG High", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .jpeg
        recipe.jpegQuality = 90
        recipe.fileNameTokens = "[Image Name]_web"
        recipe.scaleType = .width
        recipe.scaleValue = 40
        recipe.neverUpscale = true

        let finished = expectation(description: "Export Completion")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed)
            XCTAssertNil(job.errorDescription)
            finished.fulfill()
        }

        wait(for: [finished], timeout: 5)
        XCTAssertEqual(job.progress, 1)
        XCTAssertEqual(URL(fileURLWithPath: job.destinationPath).pathExtension, "jpg")

        let outputURL = URL(fileURLWithPath: job.destinationPath)
        let imageSource = try XCTUnwrap(CGImageSourceCreateWithURL(outputURL as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any])
        XCTAssertEqual((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, 40)
        XCTAssertEqual((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, 30)
    }

    func testPNGExportPreservesOriginalSizeInFixedMode() throws {
        let recipe = OutputRecipe(name: "PNG", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .png
        recipe.fileNameTokens = "[Image Name]"
        recipe.scaleType = .fixed

        let finished = expectation(description: "PNG completion")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: job.destinationPath) as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, 80)
        XCTAssertEqual((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, 60)
    }

    func testPSDExportWritesFlattenedPhotoshopDocument() throws {
        let recipe = OutputRecipe(name: "PSD 16-bit", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .psd
        recipe.bitsPerChannel = 16
        recipe.fileNameTokens = "photoshop"
        recipe.scaleType = .width
        recipe.scaleValue = 40

        let finished = expectation(description: "PSD completion")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)

        let data = try Data(contentsOf: URL(fileURLWithPath: job.destinationPath))
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "8BPS")
        XCTAssertEqual(readBigEndianUInt16(data, at: 4), 1)
        XCTAssertEqual(readBigEndianUInt32(data, at: 14), 30)
        XCTAssertEqual(readBigEndianUInt32(data, at: 18), 40)
        XCTAssertEqual(readBigEndianUInt16(data, at: 22), 16)
        XCTAssertEqual(readBigEndianUInt16(data, at: 24), 3)
        XCTAssertGreaterThan(data.count, 26 + 40 * 30 * 3 * 2)
    }

    func testDNGExportWritesLinearDNGTagsAndPixels() throws {
        let recipe = OutputRecipe(name: "Linear DNG", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .dng
        recipe.fileNameTokens = "linear"
        recipe.scaleType = .width
        recipe.scaleValue = 40

        let finished = expectation(description: "DNG completion")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)

        let data = try Data(contentsOf: URL(fileURLWithPath: job.destinationPath))
        XCTAssertEqual(Array(data.prefix(4)), [0x49, 0x49, 0x2A, 0x00])
        let tags = littleEndianTIFFTags(in: data)
        XCTAssertEqual(tags[256]?.value, 40)
        XCTAssertEqual(tags[257]?.value, 30)
        XCTAssertEqual(tags[262]?.value, 34_892)
        XCTAssertEqual(tags[277]?.value, 3)
        XCTAssertEqual(tags[50_706]?.count, 4)
        XCTAssertEqual(tags[50_706]?.inlineBytes, [1, 4, 0, 0])
        XCTAssertGreaterThan(tags[279]?.value ?? 0, 40 * 30 * 3)
        XCTAssertGreaterThan(data.count, 40 * 30 * 6)
    }

    func testMissingSourceMarksJobFailedAndDoesNotCreateOutput() {
        variant.image?.path = tempDir.appendingPathComponent("missing.raw").path
        let recipe = OutputRecipe(name: "JPEG", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .jpeg

        let finished = expectation(description: "Failure completion")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .failed)
            XCTAssertNotNil(job.errorDescription)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)

        XCTAssertFalse(FileManager.default.fileExists(atPath: job.destinationPath))
    }

    func testExistingOutputGetsCollisionSuffix() throws {
        let recipe = OutputRecipe(name: "PNG", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .png
        recipe.fileNameTokens = "same-name"
        try Data([0]).write(to: tempDir.appendingPathComponent("same-name.png"))

        let finished = expectation(description: "Collision completion")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(URL(fileURLWithPath: job.destinationPath).lastPathComponent, "same-name-1.png")
    }

    func testTranslatorCarriesRecipeOutputSettings() {
        let recipe = OutputRecipe(name: "TIFF", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .tiff
        recipe.bitsPerChannel = 16
        recipe.tiffCompression = .zip
        recipe.scaleType = .widthAndHeight
        recipe.scaleValue = 1200
        recipe.scaleHeight = 800
        recipe.neverUpscale = false
        recipe.resolution = 240
        recipe.includeGPSMetadata = true
        recipe.includeCameraMetadata = false

        let (_, output) = ExportTranslator().translate(variant: variant, recipe: recipe)
        XCTAssertEqual(output.format, 1)
        XCTAssertEqual(output.bitsPerChannel, 16)
        XCTAssertEqual(output.compression, 8)
        XCTAssertEqual(output.scaleMode, 5)
        XCTAssertEqual(output.scaleValue, 1200)
        XCTAssertEqual(output.scaleHeight, 800)
        XCTAssertFalse(output.neverUpscale)
        XCTAssertEqual(output.resolution, 240)
        XCTAssertTrue(output.includeGPSMetadata)
        XCTAssertFalse(output.includeCameraMetadata)
    }

    func testTranslatorSnapshotsCompleteVariantAndLayerAdjustments() {
        variant.mcVariant = MCVariant(dictionary: [
            "ZEXPOSURE": 1.25,
            "ZKELVIN": 6_200,
            "ZHIGHLIGHTS": -22,
            "ZSHARP_AMOUNT": 145,
            "ZNR_LUMINANCE": 35,
            "ZLENS_DISTORTION": 18,
            "ZBW_ENABLED": true,
            "ZDEHAZE_AMOUNT": 12,
            "ZLEVELS_MIDTONE_RGB": 0.85,
            "ZCURVE_POINTS_RGB": [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.65), CGPoint(x: 1, y: 1)]
        ])
        let layer = LayerBase(uuid: "layer-1", name: "Local", type: .adjustment, context: context)
        layer.opacity = 0.65
        layer.isVisible = true
        layer.mask = [0, 0.5, 1]
        layer.mcLayer = MCAdjLayer(dictionary: [
            "ZEXPOSURE": -0.75,
            "ZCLARITY_AMOUNT": 20,
            "ZMOIRE_AMOUNT": 15
        ])
        variant.layers.append(layer)

        let recipe = OutputRecipe(name: "JPEG", recipe: MCRecipe(dictionary: [:]), context: context)
        let (settings, _) = ExportTranslator().translate(variant: variant, recipe: recipe)

        XCTAssertEqual(settings.exposure, 1.25)
        XCTAssertEqual(settings.kelvin, 6_200)
        XCTAssertEqual(settings.highlight, -22)
        XCTAssertEqual(settings.sharpening.amount, 145)
        XCTAssertEqual(settings.noiseReduction.luminance, 35)
        XCTAssertEqual(settings.lensCorrection.distortion, 18)
        XCTAssertTrue(settings.blackAndWhite.enabled)
        XCTAssertEqual(settings.dehazeAmount, 12)
        XCTAssertEqual(settings.levels.levelsRGB.midtone, 0.85)
        XCTAssertEqual(settings.gradationCurves.curveX.count, 3)
        XCTAssertEqual(settings.localAdjustments[0].opacity, 0.65)
        XCTAssertEqual(settings.localAdjustments[0].settings.exposure, -0.75)
        XCTAssertEqual(settings.localAdjustments[0].settings.clarity.amount, 20)
        XCTAssertEqual(settings.localAdjustments[0].settings.moire.amount, 15)
        XCTAssertEqual(settings.localAdjustments[0].maskData ?? [], [0, 0.5, 1])
    }

    func testOutputRecipeWritesOriginalModelCoreKeys() {
        let model = MCRecipe(dictionary: [:])
        let recipe = OutputRecipe(name: "Archive", recipe: model, context: context)
        recipe.isEnabled = false
        recipe.fileNameTokens = "[Image Name]-[Recipe Name]"
        recipe.scaleType = .widthAndHeight
        recipe.scaleValue = 2_000
        recipe.scaleHeight = 1_500
        recipe.neverUpscale = true
        recipe.bitsPerChannel = 16
        recipe.tiffCompression = .zip
        recipe.includeCameraMetadata = false

        XCTAssertEqual(model.objectForKey("MCRecipeKeyRecipeName") as? String, "Archive")
        XCTAssertEqual(model.objectForKey("MCRecipeKeyRecipeUniqueIdentifier") as? String, recipe.id)
        XCTAssertEqual(model.objectForKey("MCRecipeKeyRecipeEnabled") as? Bool, false)
        XCTAssertEqual(model.objectForKey("MCRecipeKeyFileName") as? String, "[Image Name]-[Recipe Name]")
        XCTAssertEqual((model.objectForKey("MCRecipeKeyScalingMethod") as? NSNumber)?.intValue, 5)
        XCTAssertEqual((model.objectForKey("MCRecipeKeyScalingWidth") as? NSNumber)?.doubleValue, 2_000)
        XCTAssertEqual((model.objectForKey("MCRecipeKeyScalingWidthByHeight") as? NSNumber)?.doubleValue, 1_500)
        XCTAssertEqual(model.objectForKey("MCRecipeKeyScalingNeverUpscale") as? Bool, true)
        XCTAssertEqual((model.objectForKey("MCRecipeKeyTiffBitDepth") as? NSNumber)?.intValue, 16)
        XCTAssertEqual((model.objectForKey("MCRecipeKeyTiffCompressionMethod") as? NSNumber)?.intValue, 8)
        XCTAssertEqual(model.objectForKey("MCRecipeKeyMetadataIncludeCameraData") as? Bool, false)
    }

    func testRecipeManagerPersistsIdentityOrderAndEnabledState() throws {
        let first = OutputRecipe(name: "First", recipe: MCRecipe(dictionary: [:]), context: context)
        let second = OutputRecipe(name: "Second", recipe: MCRecipe(dictionary: [:]), context: context)
        first.isEnabled = false
        second.format = .tiff
        let manager = OutputRecipeManager()
        manager.addRecipe(first)
        manager.addRecipe(second)
        manager.moveRecipes(fromOffsets: IndexSet(integer: 1), toOffset: 0)

        let url = tempDir.appendingPathComponent("recipes.plist")
        try manager.saveRecipes(to: url)
        let restored = OutputRecipeManager()
        try restored.loadRecipes(from: url, context: context)

        XCTAssertEqual(restored.recipes.map(\.name), ["Second", "First"])
        XCTAssertEqual(restored.recipes.map(\.id), [second.id, first.id])
        XCTAssertEqual(restored.recipes.map(\.sortIndex), [0, 1])
        XCTAssertEqual(restored.recipes[0].format, .tiff)
        XCTAssertFalse(restored.recipes[1].isEnabled)
        XCTAssertTrue(restored.primaryRecipe === restored.recipes.first)
    }

    func testMCRecipeStringRoundTrip() throws {
        let original = MCRecipe(dictionary: [
            "MCRecipeKeyRecipeName": "Web",
            "MCRecipeKeyJpegQuality": 92,
            "MCRecipeKeyRecipeEnabled": true
        ])
        let serialized = try XCTUnwrap(original.recipeToString())
        let restored = try XCTUnwrap(MCRecipe.recipeFromString(serialized))
        XCTAssertEqual(restored.objectForKey("MCRecipeKeyRecipeName") as? String, "Web")
        XCTAssertEqual((restored.objectForKey("MCRecipeKeyJpegQuality") as? NSNumber)?.intValue, 92)
        XCTAssertEqual(restored.objectForKey("MCRecipeKeyRecipeEnabled") as? Bool, true)
    }

    func testImageWatermarkIsCompositedIntoExport() throws {
        let watermarkURL = tempDir.appendingPathComponent("watermark.png")
        try makeSourceImage(
            at: watermarkURL,
            width: 10,
            height: 10,
            color: CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        )
        let recipe = OutputRecipe(name: "Watermarked", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .png
        recipe.fileNameTokens = "watermarked"
        recipe.watermarkType = .image
        recipe.watermarkImagePath = watermarkURL.path
        recipe.watermarkOpacity = 100
        recipe.watermarkScale = 25
        recipe.watermarkPlacementH = 1
        recipe.watermarkPlacementV = 1

        let finished = expectation(description: "Watermark completion")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: job.destinationPath) as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let pixel = try pixel(atX: image.width / 2, y: image.height / 2, in: image)
        XCTAssertGreaterThan(pixel.red, pixel.blue)
        XCTAssertGreaterThan(pixel.red, 180)
    }

    func testPausedQueueKeepsImmutableJobSettingsUntilResume() {
        variant.mcVariant?.setObject(0.5, forKey: "ZEXPOSURE")
        let recipe = OutputRecipe(name: "Queued", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .png
        recipe.jpegQuality = 70
        queue.pause()

        let finished = expectation(description: "Resumed completion")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed)
            finished.fulfill()
        }
        XCTAssertTrue(queue.isPaused)
        XCTAssertNil(queue.activeJob)
        XCTAssertEqual(queue.pendingJobs.count, 1)

        variant.mcVariant?.setObject(2.0, forKey: "ZEXPOSURE")
        recipe.jpegQuality = 10
        XCTAssertEqual(job.processSettings.exposure, 0.5)
        XCTAssertEqual(job.exportSettings.quality, 70)

        queue.resume()
        wait(for: [finished], timeout: 5)
        XCTAssertFalse(queue.isPaused)
    }

    func testRetryCreatesNewCollisionSafeJob() {
        let recipe = OutputRecipe(name: "Retry", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .png
        recipe.fileNameTokens = "retry"
        let firstFinished = expectation(description: "First completion")
        let first = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { _ in
            firstFinished.fulfill()
        }
        wait(for: [firstFinished], timeout: 5)

        let retryFinished = expectation(description: "Retry completion")
        let retried = queue.retry(first) { job in
            XCTAssertEqual(job.status, .completed)
            retryFinished.fulfill()
        }
        wait(for: [retryFinished], timeout: 5)

        XCTAssertNotEqual(first.id, retried.id)
        XCTAssertNotEqual(first.destinationPath, retried.destinationPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: retried.destinationPath))
    }

    private func makeSourceImage(
        at url: URL,
        width: Int,
        height: Int,
        color: CGColor = CGColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 1)
    ) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func pixel(atX x: Int, y: Int, in image: CGImage) throws -> (red: UInt8, green: UInt8, blue: UInt8) {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: CGFloat(-x), y: CGFloat(-y))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (bytes[0], bytes[1], bytes[2])
    }

    private func readBigEndianUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
    }

    private func readBigEndianUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset]) << 24
            | UInt32(data[offset + 1]) << 16
            | UInt32(data[offset + 2]) << 8
            | UInt32(data[offset + 3])
    }

    private struct TIFFTag {
        let count: UInt32
        let value: UInt32
        let inlineBytes: [UInt8]
    }

    private func littleEndianTIFFTags(in data: Data) -> [UInt16: TIFFTag] {
        func uint16(at offset: Int) -> UInt16 {
            UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
        }
        func uint32(at offset: Int) -> UInt32 {
            UInt32(data[offset])
                | UInt32(data[offset + 1]) << 8
                | UInt32(data[offset + 2]) << 16
                | UInt32(data[offset + 3]) << 24
        }

        let ifdOffset = Int(uint32(at: 4))
        let entryCount = Int(uint16(at: ifdOffset))
        var result: [UInt16: TIFFTag] = [:]
        for index in 0..<entryCount {
            let offset = ifdOffset + 2 + index * 12
            let tag = uint16(at: offset)
            let type = uint16(at: offset + 2)
            let count = uint32(at: offset + 4)
            let bytes = Array(data[(offset + 8)..<(offset + 12)])
            let value: UInt32
            if type == 3, count == 1 {
                value = UInt32(uint16(at: offset + 8))
            } else {
                value = uint32(at: offset + 8)
            }
            result[tag] = TIFFTag(count: count, value: value, inlineBytes: bytes)
        }
        return result
    }
}
