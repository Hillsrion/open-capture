@testable import AppCoreShared
import CoreGraphics
import ImageCore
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

    func testEIPExportCreatesSettingsForAStandaloneOriginal() throws {
        let rawURL = tempDir.appendingPathComponent("source.NEF")
        let bytes = Data("RAW fixture".utf8)
        try bytes.write(to: rawURL)
        variant.image?.path = rawURL.path
        let recipe = OutputRecipe(name: "EIP", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.packAsEIP = true
        let finished = expectation(description: "EIP exported")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)
        let output = URL(fileURLWithPath: job.destinationPath)
        let xml = try XCTUnwrap(EIPManager.shared.adjustmentData(at: output, kind: .settings))
        let selected = try XCTUnwrap(NativeImageSettings(data: xml)?.variants.first)
        XCTAssertEqual(selected.engine, 1300)
        XCTAssertEqual(selected.adjustments["ZEXPOSURE"] as? Double, 0.25)
        let unpacked = try EIPManager.shared.unpackEIP(at: output, destinationFolder: tempDir.appendingPathComponent("Unpacked"))
        XCTAssertEqual(try Data(contentsOf: unpacked), bytes)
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

    func testPhysicalBoundingBoxSurvivesRecipeReloadAndRotatesForPortraitExport() throws {
        let portrait = tempDir.appendingPathComponent("portrait.png")
        try makeSourceImage(at: portrait, width: 60, height: 80)
        variant.image?.path = portrait.path
        let recipe = OutputRecipe(name: "Print", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .tiff
        recipe.scaleType = .boundingBox
        recipe.scaleUnit = .centimeters
        recipe.scaleValue = 2.54
        recipe.scaleHeight = 1.27
        recipe.resolution = 60
        recipe.neverUpscale = false
        recipe.scaleType = .width
        XCTAssertEqual(recipe.scaleUnit, .pixels)
        recipe.scaleType = .boundingBox
        let manager = OutputRecipeManager()
        manager.addRecipe(recipe)
        let file = tempDir.appendingPathComponent("recipes.plist")
        try manager.saveRecipes(to: file)
        try manager.loadRecipes(from: file, context: context)
        let restored = try XCTUnwrap(manager.primaryRecipe)
        XCTAssertEqual(restored.scaleType, .boundingBox)
        XCTAssertEqual(restored.scaleUnit, .centimeters)
        XCTAssertEqual(restored.scaleValue, 2.54)
        XCTAssertEqual(restored.scaleHeight, 1.27)

        let finished = expectation(description: "Print export")
        let job = queue.addJob(variant: variant, recipe: restored, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: job.destinationPath) as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
        XCTAssertEqual((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, 30)
        XCTAssertEqual((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, 40)
        XCTAssertEqual((properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue, 60)
        XCTAssertEqual((properties[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue, 60)
    }

    func testRecipeSizingMatchesTheMeasuredPhysicalUnitsAndScaleLimits() {
        let portrait = CGSize(width: 4480, height: 6720)
        let a3 = ExportFileWriter.outputSize(sourceSize: portrait, mode: 7, value: 42, secondaryValue: 29.7,
            neverUpscale: false, unit: .centimeters, resolution: 300)
        XCTAssertEqual(a3, CGSize(width: 3307, height: 4961))
        let fixedAxes = ExportFileWriter.outputSize(sourceSize: portrait, mode: 5, value: 42, secondaryValue: 29.7,
            neverUpscale: false, unit: .centimeters, resolution: 300)
        XCTAssertEqual(fixedAxes, CGSize(width: 2339, height: 3508))
        for (unit, dimension) in [(ExportScaleUnit.pixels, 300.0), (.inches, 1), (.centimeters, 2.54),
                                  (.millimeters, 25.4), (.points, 72)] {
            XCTAssertEqual(ExportFileWriter.outputSize(sourceSize: portrait, mode: 1, value: dimension,
                secondaryValue: 0, neverUpscale: false, unit: unit), CGSize(width: 300, height: 450))
        }
        for (value, neverUpscale, expected) in [(0.01, false, CGSize(width: 45, height: 67)),
                                                 (400, false, CGSize(width: 11200, height: 16800)),
                                                 (400, true, portrait)] {
            XCTAssertEqual(ExportFileWriter.outputSize(sourceSize: portrait, mode: 6, value: value,
                secondaryValue: 0, neverUpscale: neverUpscale), expected)
        }
    }

    func testPSDExportWritesFlattenedPhotoshopDocument() throws {
        let recipe = OutputRecipe(name: "PSD 16-bit", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .psd
        recipe.bitsPerChannel = 16
        recipe.fileNameTokens = "photoshop"
        recipe.scaleType = .width
        recipe.scaleValue = 40
        recipe.resolution = 300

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
        // The first resource carries the recipe's 16.16 fixed-point resolution.
        XCTAssertEqual(readBigEndianUInt16(data, at: 38), 1_005)
        XCTAssertEqual(readBigEndianUInt32(data, at: 46), 300 << 16)
        XCTAssertEqual(readBigEndianUInt32(data, at: 54), 300 << 16)
    }

    func testPSDWriterPreservesSixteenBitSamplesAndICCProfile() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        let image = try sixteenBitImage(colorSpace: space)
        let url = tempDir.appendingPathComponent("samples.psd")
        try PSDWriter.write(image: image, bitsPerChannel: 16, to: url)
        let data = try Data(contentsOf: url)
        XCTAssertEqual(readBigEndianUInt16(data, at: 38), 1_039)
        let profileLength = Int(readBigEndianUInt32(data, at: 42))
        let expectedProfile = try XCTUnwrap(space.copyICCData() as Data?)
        XCTAssertEqual(Data(data[46..<(46 + profileLength)]), expectedProfile)
        let samples = stride(from: data.count - 12, to: data.count, by: 2)
            .map { readBigEndianUInt16(data, at: $0) }
        XCTAssertEqual(samples, [12_345, 3_841, 23_457, 47_989, 32_769, 51_234])
    }

    func testAnnotationRecipeWritesLayerRecordsAndPreservesQueuedStrokes() throws {
        let line = MCAnnotationsLine(points: [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.8, y: 0.3)], width: 10)
        variant.annotations.lines = [line]
        let url = tempDir.appendingPathComponent("annotated-recipe.xml")
        try Data("""
        <OR><E K="OutputFileFormat" V="5"/><E K="IncludeAnnotations" V="1"/></OR>
        """.utf8).write(to: url)
        let recipe = try OutputRecipeManager().importRecipe(from: url, context: context)
        XCTAssertTrue(recipe.includeAnnotations)
        XCTAssertTrue(recipe.annotationsAsLayer)
        recipe.iccProfile = "sRGB"
        recipe.scaleType = .width
        recipe.scaleValue = 40
        let finished = expectation(description: "Annotation exports")
        finished.expectedFulfillmentCount = 4
        func submit(_ name: String, depth: Int) -> BatchJob {
            recipe.fileNameTokens = name
            recipe.bitsPerChannel = depth
            return queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
                XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
                finished.fulfill()
            }
        }
        let eight = submit("annotations8", depth: 8)
        let sixteen = submit("annotations16", depth: 16)
        recipe.annotationsAsLayer = false
        let flat = submit("annotations-flat", depth: 8)
        recipe.includeAnnotations = false
        let excluded = submit("annotations-excluded", depth: 8)
        line.points.removeAll()
        wait(for: [finished], timeout: 10)

        func file(_ job: BatchJob) throws -> (data: Data, section: Int, composite: Int) {
            let data = try Data(contentsOf: URL(fileURLWithPath: job.destinationPath))
            let resources = 30 + Int(readBigEndianUInt32(data, at: 26))
            let section = resources + 4 + Int(readBigEndianUInt32(data, at: resources))
            let composite = section + 4 + Int(readBigEndianUInt32(data, at: section)) + 2
            return (data, section, composite)
        }
        let with8 = try file(eight)
        let with16 = try file(sixteen)
        let burned = try file(flat)
        let base = try file(excluded)
        XCTAssertEqual(readBigEndianUInt32(burned.data, at: burned.section), 0)
        XCTAssertEqual(readBigEndianUInt32(base.data, at: base.section), 0)
        XCTAssertEqual(with8.data.suffix(from: with8.composite), burned.data.suffix(from: burned.composite))
        let stroke = 9 * 40 + 20
        XCTAssertGreaterThan(with8.data[with8.composite + stroke], base.data[base.composite + stroke])
        for channel in 0..<3 {
            let start = (channel * 30 + 15) * 40
            let end = (channel + 1) * 30 * 40
            XCTAssertEqual(with8.data[(with8.composite + start)..<(with8.composite + end)],
                           base.data[(base.composite + start)..<(base.composite + end)])
        }
        XCTAssertEqual(readBigEndianUInt32(with16.data, at: with16.section + 4), 0)
        XCTAssertEqual(String(decoding: with16.data[(with16.section + 12)..<(with16.section + 20)], as: UTF8.self), "8BIMLr16")

        for (contents, layerInfo) in [(with8.data, with8.section + 8), (with16.data, with16.section + 24)] {
            XCTAssertEqual(readBigEndianUInt16(contents, at: layerInfo), 2)
            let background = layerInfo + 2
            XCTAssertEqual(readBigEndianUInt16(contents, at: background + 16), 3)
            let backgroundExtra = background + 18 + 3 * 6 + 12
            let annotation = backgroundExtra + 4 + Int(readBigEndianUInt32(contents, at: backgroundExtra))
            XCTAssertEqual(readBigEndianUInt16(contents, at: annotation + 16), 4)
            XCTAssertEqual(readBigEndianUInt16(contents, at: annotation + 18 + 3 * 6), UInt16.max)
            XCTAssertLessThan(readBigEndianUInt32(contents, at: annotation + 8), 15)
            XCTAssertNotNil(contents.range(of: Data("Annotation (Capture One)".utf8)))
        }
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
        let preview = littleEndianTIFFTags(in: data)
        XCTAssertEqual(preview[254]?.value, 1)
        XCTAssertEqual(preview[262]?.value, 2)
        XCTAssertEqual(preview[50_706]?.inlineBytes, [1, 4, 0, 0])
        XCTAssertEqual(preview[50_721]?.count, 9)

        let rawOffset = Int(try XCTUnwrap(preview[330]?.value))
        let raw = littleEndianTIFFTags(in: data, at: rawOffset)
        XCTAssertEqual(raw[254]?.value, 0)
        XCTAssertEqual(raw[256]?.value, 40)
        XCTAssertEqual(raw[257]?.value, 30)
        XCTAssertEqual(raw[262]?.value, 34_892)
        XCTAssertEqual(raw[277]?.value, 3)
        let sampleDepthOffset = Int(try XCTUnwrap(raw[258]?.value))
        XCTAssertEqual(Array(data[sampleDepthOffset..<(sampleDepthOffset + 6)]), [16, 0, 16, 0, 16, 0])
        let byteCount = Int(try XCTUnwrap(raw[279]?.value))
        XCTAssertEqual(byteCount, 40 * 30 * 6)
        let strip = Int(try XCTUnwrap(raw[273]?.value))
        XCTAssertTrue(stride(from: strip, to: strip + byteCount, by: 2).contains {
            readLittleEndianUInt16(data, at: $0) % 257 != 0
        })
    }

    func testPSDRecipeKeepsNamedMaskPlanesSeparateFromImageAndAnnotations() throws {
        let adjustment = LayerBase(uuid: "selection", name: "Lumière", context: context)
        let absent = LayerBase(uuid: "absent", name: "No mask", context: context)
        let second = LayerBase(uuid: "second", name: "空", context: context)
        let hidden = LayerBase(uuid: "hidden", name: "Hidden", context: context)
        hidden.isVisible = false
        let width = 80
        let height = 60
        let samples = (0..<(width * height)).map { index -> Float in
            index % width < 41 && index / width < 24 ? 64.0 / 255.0 : 0
        }
        adjustment.setMask(samples, width: width, height: height)
        adjustment.opacity = 0.25
        second.setMask([0], width: 1, height: 1)
        hidden.setMask([1], width: 1, height: 1)
        variant.layers = [adjustment, absent, second, hidden]
        variant.mcVariant?.setObject(CGRect(x: 0.25, y: 0, width: 0.5, height: 1), forKey: "ZCROP_RECT")
        variant.annotations.lines = [MCAnnotationsLine(points: [CGPoint(x: 0.4, y: 0.7), CGPoint(x: 0.6, y: 0.7)])]

        let preset = tempDir.appendingPathComponent("masks.xml")
        try Data("""
        <OR><E K="OutputFileFormat" V="5"/><E K="tiffBits" V="16"/>
        <E K="IncludeMasksAsAlphaChannels" V="1"/><E K="IncludeAnnotations" V="1"/></OR>
        """.utf8).write(to: preset)
        let recipes = OutputRecipeManager()
        let imported = try recipes.importRecipe(from: preset, context: context)
        let saved = tempDir.appendingPathComponent("mask-recipes.plist")
        try recipes.saveRecipes(to: saved)
        try recipes.loadRecipes(from: saved, context: context)
        let recipe = try XCTUnwrap(recipes.primaryRecipe)
        XCTAssertEqual(imported.id, recipe.id)
        XCTAssertTrue(recipe.includeMasksAsAlphaChannels)
        recipe.scaleType = .percentage
        recipe.scaleValue = 50
        recipe.fileNameTokens = "mask-channels"
        let finished = expectation(description: "Named PSD alpha channels")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { _ in finished.fulfill() }
        adjustment.name = "Renamed"
        adjustment.setMask([1], width: 1, height: 1)
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")

        let data = try Data(contentsOf: URL(fileURLWithPath: job.destinationPath))
        XCTAssertEqual(readBigEndianUInt16(data, at: 12), 5)
        XCTAssertEqual(readBigEndianUInt32(data, at: 18), 20)
        XCTAssertEqual(readBigEndianUInt32(data, at: 14), 30)
        let resourcesStart = 34 + Int(readBigEndianUInt32(data, at: 26))
        let resourcesEnd = resourcesStart + Int(readBigEndianUInt32(data, at: resourcesStart - 4))
        var resources: [UInt16: Data] = [:]
        var offset = resourcesStart
        while offset < resourcesEnd {
            let id = readBigEndianUInt16(data, at: offset + 4)
            let length = Int(readBigEndianUInt32(data, at: offset + 8))
            offset += 12
            resources[id] = data[offset..<(offset + length)]
            offset += length + length % 2
        }
        XCTAssertEqual(resources[1_006], Data([7]) + Data("Lumi?re".utf8) + Data([1, 63]))
        let unicode = try XCTUnwrap(resources[1_045])
        XCTAssertEqual(Array(unicode.prefix(4)), [0, 0, 0, 8])
        XCTAssertNotNil(unicode.range(of: Data([0x7a, 0x7a]))) // U+7A7A.
        let layerLength = Int(readBigEndianUInt32(data, at: resourcesEnd))
        XCTAssertGreaterThan(layerLength, 0)
        let pixelStart = resourcesEnd + 4 + layerLength + 2
        let planeSize = 20 * 30 * 2
        let first = pixelStart + 3 * planeSize
        XCTAssertEqual(readBigEndianUInt16(data, at: first), 64 * 257)
        XCTAssertEqual(readBigEndianUInt16(data, at: first + 10 * 2), 32 * 257)
        XCTAssertEqual(readBigEndianUInt16(data, at: first + 12 * 20 * 2), 0)
        XCTAssertEqual(data.count, pixelStart + 5 * planeSize)
        XCTAssertEqual(Set(data.suffix(planeSize)), [0])
    }

    func testNativePSBRecipeWritesLayersAndNamedAlphaAtBothDepths() throws {
        let selection = LayerBase(uuid: "selection", name: "Sélection", context: context)
        selection.setMask([0.25], width: 1, height: 1)
        variant.layers = [selection]
        variant.annotations.lines = [MCAnnotationsLine(points: [CGPoint(x: 0.4, y: 0.7), CGPoint(x: 0.6, y: 0.7)])]
        let preset = tempDir.appendingPathComponent("large-document.xml")
        try Data("""
        <OR><E K="OutputFileFormat" V="10"/><E K="tiffBits" V="16"/>
        <E K="IncludeMasksAsAlphaChannels" V="1"/><E K="IncludeAnnotations" V="1"/></OR>
        """.utf8).write(to: preset)
        let manager = OutputRecipeManager()
        try manager.importRecipe(from: preset, context: context)
        let library = tempDir.appendingPathComponent("large-document.plist")
        try manager.saveRecipes(to: library)
        try manager.loadRecipes(from: library, context: context)
        let recipe = try XCTUnwrap(manager.primaryRecipe)
        XCTAssertEqual(recipe.format, .psb)
        XCTAssertEqual(recipe.bitsPerChannel, 16)
        XCTAssertTrue(recipe.annotationsAsLayer)
        XCTAssertTrue(recipe.includeMasksAsAlphaChannels)
        recipe.scaleType = .width
        recipe.scaleValue = 40
        let finished = expectation(description: "Layered PSB exports")
        finished.expectedFulfillmentCount = 2
        let jobs = [16, 8].map { depth in
            recipe.bitsPerChannel = depth
            recipe.fileNameTokens = "large-document-\(depth)"
            return queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { _ in finished.fulfill() }
        }
        wait(for: [finished], timeout: 15)
        for (depth, job) in zip([16, 8], jobs) {
            XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
            let url = URL(fileURLWithPath: job.destinationPath)
            XCTAssertEqual(url.pathExtension, "psb")
            let data = try Data(contentsOf: url)
            XCTAssertEqual(data.prefix(6), Data([0x38, 0x42, 0x50, 0x53, 0, 2]))
            XCTAssertEqual(readBigEndianUInt16(data, at: 12), 4)
            XCTAssertEqual(readBigEndianUInt16(data, at: 22), UInt16(depth))
            let resources = 30 + Int(readBigEndianUInt32(data, at: 26))
            let section = resources + 4 + Int(readBigEndianUInt32(data, at: resources))
            let layerLength = Int(readBigEndianUInt64(data, at: section))
            XCTAssertGreaterThan(layerLength, 0)
            let layerInfo = section + (depth == 16 ? 36 : 16)
            if depth == 16 {
                XCTAssertEqual(readBigEndianUInt64(data, at: section + 8), 0)
                XCTAssertEqual(data[(section + 20)..<(section + 28)], Data("8B64Lr16".utf8))
            }
            XCTAssertEqual(readBigEndianUInt16(data, at: layerInfo), 2)
            XCTAssertNotNil(data.range(of: Data("Annotation (Capture One)".utf8)))
            XCTAssertNotNil(data[resources..<section].range(of: Data([0, 0x53, 0, 0xe9])))
            let pixelStart = section + 8 + layerLength + 2
            let planeSize = 40 * 30 * depth / 8
            XCTAssertEqual(data.count, pixelStart + 4 * planeSize)
            let firstAlpha = pixelStart + 3 * planeSize
            if depth == 16 {
                XCTAssertEqual(readBigEndianUInt16(data, at: firstAlpha), 64 * 257)
            } else {
                XCTAssertEqual(data[firstAlpha], 64)
            }
        }
    }

    func testPSBRecipeRendersAbovePSDWidthLimit() throws {
        let source = tempDir.appendingPathComponent("panorama.png")
        try makeSourceImage(at: source, width: 16_000, height: 48)
        variant.image?.path = source.path
        let recipe = OutputRecipe(name: "Panorama", recipe: MCRecipe(dictionary: [:]), context: context)
        recipe.format = .psb
        recipe.scaleType = .width
        recipe.scaleValue = 32_000
        recipe.neverUpscale = false
        recipe.iccProfile = "sRGB"
        let finished = expectation(description: "Wide PSB export")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { _ in finished.fulfill() }
        wait(for: [finished], timeout: 30)
        XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
        let data = try Data(contentsOf: URL(fileURLWithPath: job.destinationPath))
        let width = Int(readBigEndianUInt32(data, at: 18))
        let height = Int(readBigEndianUInt32(data, at: 14))
        XCTAssertEqual(width, 32_000)
        XCTAssertEqual(height, 96)
        guard width == 32_000, height == 96 else { return }
        let resources = 30 + Int(readBigEndianUInt32(data, at: 26))
        let section = resources + 4 + Int(readBigEndianUInt32(data, at: resources))
        XCTAssertEqual(readBigEndianUInt64(data, at: section), 0)
        let pixelStart = section + 10
        XCTAssertEqual(data.count, pixelStart + width * height * 3)
        let middle = pixelStart + width * (height / 2)
        XCTAssertGreaterThan(data[middle + 4095], 0)
        XCTAssertEqual(data[middle + 4095], data[middle + 4096])
        XCTAssertEqual(data[middle + 4096], data[middle + width - 32])
    }

    func testLinearDNGConvertsSRGBSamplesAndExposesXMPToImageIO() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try sixteenBitImage(colorSpace: space)
        let url = tempDir.appendingPathComponent("samples.dng")
        let xmp = Data("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
            <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="4"/>
            </rdf:RDF>
            </x:xmpmeta>
            """.utf8)
        try DNGWriter.shared.writeLinearDNG(image: image, destination: url.path, xmp: xmp)
        let data = try Data(contentsOf: url)
        let samples = stride(from: data.count - 12, to: data.count, by: 2)
            .map { readLittleEndianUInt16(data, at: $0) }
        let srgb: [Double] = [12_345, 23_457, 32_769, 3_841, 47_989, 51_234]
        for (sample, encoded) in zip(samples, srgb) {
            let linear = pow((encoded / 65_535 + 0.055) / 1.055, 2.4) * 65_535
            XCTAssertEqual(Double(sample), linear, accuracy: 3)
        }
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let preview = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(preview.width, 2)
        XCTAssertEqual(preview.bitsPerComponent, 8)
        let metadata = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
        XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(metadata, nil, "xmp:Rating" as CFString) as String?, "4")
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
        XCTAssertEqual((model.objectForKey("ExportWidthByHeightWidth") as? NSNumber)?.doubleValue, 2_000)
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

    func testNativeXMLRecipeImportPersistsAndRendersTIFF() throws {
        let xml = """
        <OR>
          <E K="uniqueIdentifier" V="native-fit-box" />
          <E K="name" V="Fit Box" />
          <E K="OutputFileFormat" V="2" />
          <E K="outputProfile" V="Adobe RGB (1998).icm" />
          <E K="resolution" V="100" />
          <E K="resolutionUnit" V="3" />
          <E K="scaleMethod" V="3" />
          <E K="cropExportMethod" V="1" />
          <E K="fixedScale" V="amount:0.33333;unit:1" />
          <E K="boundingBoxScale" V="height:0.3;width:0.4;unit:3" />
          <E K="widthScale" V="width:750;unit:0" />
          <E K="widthByHeightScale" V="height:300;width:400;unit:0" />
          <E K="neverUpscale" V="0" />
          <E K="tiffBits" V="16" />
          <E K="tiffCompression" V="2" />
          <E K="SharpeningOutputControl" V="1" />
          <E K="SharpeningOutputAmount" V="60" />
          <E K="SharpeningOutputViewingDistance" V="50" />
          <E K="SharpeningOutputViewingDistanceUnit" V="2" />
          <E K="MetadataIncludeGPS" V="0" />
          <E K="MetadataIncludeCameraData" V="0" />
          <E K="MetadataIncludeCopyright" V="1" />
          <E K="fileName" V="&lt;TokenName version=&quot;2&quot;&gt;&lt;Token Type=&quot;1&quot; /&gt;&lt;Token Type=&quot;12&quot;&gt;&lt;Value&gt;-&lt;/Value&gt;&lt;/Token&gt;&lt;Token Type=&quot;20&quot; /&gt;&lt;/TokenName&gt;" />
          <E K="destinationSubFolder" V="&lt;TokenName version=&quot;2&quot;&gt;&lt;Token Type=&quot;20&quot; /&gt;&lt;/TokenName&gt;" />
        </OR>
        """
        let xmlURL = tempDir.appendingPathComponent("recipe.xml")
        try Data(xml.utf8).write(to: xmlURL)
        let manager = OutputRecipeManager()
        let imported = try manager.importRecipe(from: xmlURL, context: context)
        XCTAssertEqual(imported.id, "native-fit-box")
        XCTAssertEqual(imported.fileNameTokens, "[Image Name]-[Recipe Name]")
        XCTAssertEqual(imported.outputSubfolder, "[Recipe Name]")
        XCTAssertEqual(imported.scaleType, .boundingBox)
        XCTAssertFalse(imported.neverUpscale)
        XCTAssertFalse(imported.includeGPSMetadata)
        XCTAssertFalse(imported.includeCameraMetadata)
        XCTAssertTrue(imported.includeCopyrightMetadata)
        XCTAssertEqual(imported.tiffCompression, .zip)
        XCTAssertNotEqual(try manager.importRecipe(from: xmlURL, context: context).id, imported.id)

        let plistURL = tempDir.appendingPathComponent("native-recipes.plist")
        try manager.saveRecipes(to: plistURL)
        let restored = OutputRecipeManager()
        try restored.loadRecipes(from: plistURL, context: context)
        let recipe = try XCTUnwrap(restored.primaryRecipe)
        XCTAssertEqual(recipe.nativeFields["SharpeningOutputControl"], "1")
        XCTAssertEqual(recipe.importNotes, imported.importNotes)
        XCTAssertTrue(recipe.importNotes.isEmpty)
        XCTAssertEqual(recipe.outputSharpening.mode, .print)
        XCTAssertEqual(recipe.outputSharpening.amount, 60)
        XCTAssertEqual(recipe.outputSharpening.viewingDistance, 50)
        XCTAssertEqual(recipe.outputSharpening.distanceUnit, .centimeters)
        recipe.scaleType = .width
        XCTAssertEqual(recipe.scaleValue, 750)
        recipe.scaleType = .widthAndHeight
        XCTAssertEqual(recipe.scaleValue, 400)
        XCTAssertEqual(recipe.scaleHeight, 300)
        recipe.scaleType = .percentage
        XCTAssertEqual(recipe.scaleValue, 33.333, accuracy: 0.0001)
        recipe.scaleType = .boundingBox
        XCTAssertEqual(recipe.scaleUnit, .centimeters)
        XCTAssertEqual(recipe.resolution, 254)

        let originalCrop = "40;30;20;20"
        variant.mcVariant?.setObject(originalCrop, forKey: "ZCROP")
        XCTAssertNotEqual(VariantProcessSettingsBuilder.makeSettings(for: variant).geometry.cropRect, .zero)

        let finished = expectation(description: "Native recipe export")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
            XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
        let outputURL = URL(fileURLWithPath: job.destinationPath)
        XCTAssertEqual(outputURL.deletingLastPathComponent().lastPathComponent, "Fit Box")
        XCTAssertEqual(outputURL.lastPathComponent, "source-Fit Box.tif")
        let imageSource = try XCTUnwrap(CGImageSourceCreateWithURL(outputURL as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any])
        XCTAssertEqual((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, 40)
        XCTAssertEqual((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, 30)
        XCTAssertEqual((properties[kCGImagePropertyDepth] as? NSNumber)?.intValue, 16)
        XCTAssertEqual((properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue, 254)
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        XCTAssertEqual((tiff[kCGImagePropertyTIFFCompression] as? NSNumber)?.intValue, 8)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZCROP") as? String, originalCrop)
        XCTAssertEqual(job.exportSettings.outputSharpening, recipe.outputSharpening)
        XCTAssertEqual(recipe.cropMethod, .ignore)
        XCTAssertEqual(job.processSettings.geometry.cropRect, .zero)
        recipe.cropMethod = .respect
        recipe.outputSharpening.mode = .disableAll
        let translated = ExportTranslator().translate(variant: variant, recipe: recipe)
        XCTAssertNotEqual(translated.0.geometry.cropRect, .zero)
        XCTAssertEqual(translated.0.sharpening.amount, 0)
        XCTAssertEqual(translated.1.outputSharpening.mode, .disableAll)
        try restored.saveRecipes(to: plistURL)
        try manager.loadRecipes(from: plistURL, context: context)
        XCTAssertEqual(manager.primaryRecipe?.outputSharpening.mode, .disableAll)
        XCTAssertEqual(manager.primaryRecipe?.cropMethod, .respect)
        XCTAssertEqual(manager.primaryRecipe?.nativeFields["cropExportMethod"], "1")
    }

    func testNativeXMLRejectsUnsupportedAndInvalidRecipesWithoutChangingLibrary() throws {
        let manager = OutputRecipeManager.defaultManager()
        let ids = manager.recipes.map(\.id)
        let xmlURL = tempDir.appendingPathComponent("invalid.xml")
        for xml in [
            "<recipes/>",
            "<OR><E K=\"OutputFileFormat\" V=\"8\"/></OR>",
            "<OR><E K=\"OutputFileFormat\" V=\"2\"/><E K=\"scaleMethod\" V=\"3\"/></OR>",
            "<OR><E K=\"OutputFileFormat\" V=\"1\"/><E K=\"OutputFileFormat\" V=\"2\"/></OR>",
            "<!DOCTYPE OR [<!ENTITY x 'test'>]><OR><E K=\"OutputFileFormat\" V=\"1\"/></OR>"
        ] {
            try Data(xml.utf8).write(to: xmlURL)
            XCTAssertThrowsError(try manager.importRecipe(from: xmlURL, context: context))
            XCTAssertEqual(manager.recipes.map(\.id), ids)
        }
    }

    func testNativeWebRecipeFiltersXMPAndLegacyMetadataAcrossRenderedFormats() throws {
        let url = tempDir.appendingPathComponent("source-metadata.jpg")
        let original = try XCTUnwrap(CGImageSourceCreateWithURL(sourceURL as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(original, 0, nil))
        let packet = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/"
              xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:exif="http://ns.adobe.com/exif/1.0/"
              xmlns:fixture="https://example.com/export-fixture/"
              xmp:Rating="2" xmp:Label="Red" exif:GPSLatitude="48,10N" fixture:Private="Vendor secret">
              <dc:subject><rdf:Bag><rdf:li>Source keyword</rdf:li></rdf:Bag></dc:subject>
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
        """
        let sourceMetadata = try XCTUnwrap(CGImageMetadataCreateFromXMPData(Data(packet.utf8) as CFData))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifExposureTime: 0.01],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Fixture Camera"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 48, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyIPTCDictionary: [
                kCGImagePropertyIPTCCopyrightNotice: "Old copyright",
                kCGImagePropertyIPTCCaptionAbstract: "Old caption"
            ]
        ]
        CGImageDestinationAddImageAndMetadata(destination, image, sourceMetadata, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        variant.image?.path = url.path
        let sidecar = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:fixture="https://example.com/export-fixture/"
            fixture:Side="Sidecar secret"/>
        </rdf:RDF></x:xmpmeta>
        """
        try Data(sidecar.utf8).write(to: url.deletingPathExtension().appendingPathExtension("xmp"))
        variant.mcVariant?.setObject("Live copyright", forKey: "ZSTATUS_COPYRIGHTNOTICE")
        variant.mcVariant?.setObject("Live caption", forKey: "ZCONTENT_DESCRIPTION")
        variant.mcVariant?.setObject("Portfolio|Portrait, Archive", forKey: "ZCONTENT_KEYWORDS")
        variant.mcVariant?.setObject(5, forKey: "ZRATING")
        variant.mcVariant?.setObject(4, forKey: "ZCOLOR_TAG")

        let recipeURL = tempDir.appendingPathComponent("native-web.xml")
        try Data("""
        <OR>
          <E K="OutputFileFormat" V="1"/>
          <E K="MetadataIncludeCopyright" V="1"/>
          <E K="MetadataIncludeAllOther" V="0"/>
          <E K="MetadataIncludeCameraData" V="0"/>
          <E K="MetadataIncludeGPS" V="0"/>
          <E K="MetadataIncludeRating" V="0"/>
          <E K="MetadataIncludeKeywords" V="0"/>
        </OR>
        """.utf8).write(to: recipeURL)
        let web = try OutputRecipeManager().importRecipe(from: recipeURL, context: context)
        let full = OutputRecipe(name: "Full Metadata", recipe: MCRecipe(dictionary: [:]), context: context)
        full.includeCopyrightMetadata = false
        full.includeRatingMetadata = true
        full.includeGPSMetadata = true
        full.format = .tiff
        full.fileNameTokens = "full"
        let allFinished = expectation(description: "Metadata exports")
        allFinished.expectedFulfillmentCount = 5
        func queueExport(_ recipe: OutputRecipe) -> BatchJob {
            queue.addJob(variant: variant, recipe: recipe, outputFolder: tempDir) { job in
                XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
                allFinished.fulfill()
            }
        }
        let jpeg = queueExport(web)
        let tiff = queueExport(full)
        web.format = .psd
        let psd = queueExport(web)
        web.format = .dng
        let dng = queueExport(web)
        variant.mcVariant?.setObject("", forKey: "ZCONTENT_KEYWORDS")
        full.format = .png
        let png = queueExport(full)
        wait(for: [allFinished], timeout: 10)

        let blockedValues = ["Old copyright", "Live caption", "Old caption", "Fixture Camera",
                             "GPSLatitude", "Portrait", "Vendor secret", "Sidecar secret"]
        func source(of job: BatchJob) throws -> CGImageSource {
            try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: job.destinationPath) as CFURL, nil))
        }
        func readXMP(from source: CGImageSource) throws -> String {
            let metadata = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
            let data = try XCTUnwrap(CGImageMetadataCreateXMPData(metadata, nil) as Data?)
            return try XCTUnwrap(String(data: data, encoding: .utf8))
        }
        let jpegSource = try source(of: jpeg)
        let jpegProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(jpegSource, 0, nil) as? [CFString: Any])
        XCTAssertNil(jpegProperties[kCGImagePropertyGPSDictionary])
        let jpegTIFF = jpegProperties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        XCTAssertNil(jpegTIFF?[kCGImagePropertyTIFFMake])
        let jpegIPTC = jpegProperties[kCGImagePropertyIPTCDictionary] as? [CFString: Any]
        XCTAssertEqual(jpegIPTC?[kCGImagePropertyIPTCCopyrightNotice] as? String, "Live copyright")
        XCTAssertNil(jpegIPTC?[kCGImagePropertyIPTCCaptionAbstract])
        let jpegPacket = try readXMP(from: jpegSource)
        XCTAssertFalse(jpegPacket.contains("xmp:Rating"))
        XCTAssertFalse(jpegPacket.contains("xmp:Label"))
        XCTAssertTrue(jpegPacket.contains("Live copyright"))
        for value in blockedValues { XCTAssertFalse(jpegPacket.contains(value), value) }

        let tiffPacket = try readXMP(from: source(of: tiff))
        for value in ["Live caption", "Portfolio|Portrait", "Vendor secret", "Sidecar secret", "Green", "GPSLatitude"] {
            XCTAssertTrue(tiffPacket.contains(value), value)
        }
        XCTAssertTrue(tiffPacket.contains("xmp:Rating=\"5\"") || tiffPacket.contains("<xmp:Rating>5</xmp:Rating>"))
        XCTAssertFalse(tiffPacket.contains("Old copyright"))
        XCTAssertFalse(tiffPacket.contains("Live copyright"))
        let pngPacket = try readXMP(from: source(of: png))
        for value in ["Portrait", "Archive", "Source keyword"] {
            XCTAssertFalse(pngPacket.contains(value), value)
        }
        for job in [psd, dng] {
            let bytes = try Data(contentsOf: URL(fileURLWithPath: job.destinationPath))
            XCTAssertNotNil(bytes.range(of: Data("Live copyright".utf8)))
            for value in blockedValues { XCTAssertNil(bytes.range(of: Data(value.utf8)), value) }
        }
    }

    func testLegacyTwoDimensionRecipeRetainsItsWidthWhenWidthModeIsEdited() {
        let model = MCRecipe(dictionary: [
            "MCRecipeKeyScalingWidth": 2_000,
            "MCRecipeKeyScalingWidthByHeight": 1_500
        ])
        let recipe = OutputRecipe(name: "Legacy", recipe: model, context: context)
        recipe.scaleType = .width
        recipe.scaleValue = 450
        recipe.scaleType = .widthAndHeight
        XCTAssertEqual(recipe.scaleValue, 2_000)
        XCTAssertEqual(recipe.scaleHeight, 1_500)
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

    private func readBigEndianUInt64(_ data: Data, at offset: Int) -> UInt64 {
        UInt64(readBigEndianUInt32(data, at: offset)) << 32 | UInt64(readBigEndianUInt32(data, at: offset + 4))
    }

    private struct TIFFTag {
        let count: UInt32
        let value: UInt32
        let inlineBytes: [UInt8]
    }

    private func readLittleEndianUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    private func sixteenBitImage(colorSpace: CGColorSpace) throws -> CGImage {
        let samples: [UInt16] = [12_345, 23_457, 32_769, .max, 3_841, 47_989, 51_234, .max]
        let bytes = samples.withUnsafeBytes { Data($0) }
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        return try XCTUnwrap(CGImage(
            width: 2, height: 1, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: 16, space: colorSpace,
            bitmapInfo: [.byteOrder16Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)],
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    private func littleEndianTIFFTags(in data: Data, at directoryOffset: Int? = nil) -> [UInt16: TIFFTag] {
        func uint32(at offset: Int) -> UInt32 {
            UInt32(data[offset])
                | UInt32(data[offset + 1]) << 8
                | UInt32(data[offset + 2]) << 16
                | UInt32(data[offset + 3]) << 24
        }

        let ifdOffset = directoryOffset ?? Int(uint32(at: 4))
        let entryCount = Int(readLittleEndianUInt16(data, at: ifdOffset))
        var result: [UInt16: TIFFTag] = [:]
        for index in 0..<entryCount {
            let offset = ifdOffset + 2 + index * 12
            let tag = readLittleEndianUInt16(data, at: offset)
            let type = readLittleEndianUInt16(data, at: offset + 2)
            let count = uint32(at: offset + 4)
            let bytes = Array(data[(offset + 8)..<(offset + 12)])
            let value: UInt32
            if type == 3, count == 1 {
                value = UInt32(readLittleEndianUInt16(data, at: offset + 8))
            } else {
                value = uint32(at: offset + 8)
            }
            result[tag] = TIFFTag(count: count, value: value, inlineBytes: bytes)
        }
        return result
    }
}
