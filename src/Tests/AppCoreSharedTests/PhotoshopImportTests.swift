import AppKit
import CoreImage
import DataCore
import ImageCore
import ImageIO
import XCTest
@testable import AppCoreShared

final class PhotoshopImportTests: XCTestCase {
    private var root: URL!
    private var database: URL!
    private var source: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoshopImport-\(UUID().uuidString)")
        database = root.appendingPathComponent("Temporary.cosessiondb")
        source = root.appendingPathComponent("Source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try FileManager.default.removeItem(at: root)
    }

    func testScanAndSessionDiscoveryRecognizeBothFormatsAndPreserveViewOnlyState() throws {
        let editable = source.appendingPathComponent("editorial.PSB")
        try writeComposite(at: editable, version: 2, width: 256, height: 256, packed: true, namedSelection: true)
        let viewOnly = source.appendingPathComponent("proof.psd")
        try writeComposite(at: viewOnly, version: 1, width: 256, height: 255)
        let broken = source.appendingPathComponent("broken.psb")
        try writeComposite(at: broken, version: 2, width: 256, height: 256, packed: true)
        let handle = try FileHandle(forWritingTo: broken)
        try handle.truncate(atOffset: handle.seekToEnd() - 3)
        try handle.close()
        let scanner = ImportSourceScanner()
        var settings = ImportSettings()
        settings.includeTIFF = false
        let scan = scanner.scan(url: source, includeSubfolders: false, settings: settings)
        XCTAssertEqual(Set(scan.map(\.lastPathComponent)), ["editorial.PSB", "proof.psd"])
        settings.includePhotoshop = false
        XCTAssertTrue(scanner.scan(url: source, includeSubfolders: false, settings: settings).isEmpty)

        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        let folder = MOFolderCollection(uuid: UUID().uuidString, context: nil)
        folder.folderPath = source.path
        folder.persistDiscoveredImages = true
        try folder.syncWithFSContentsThrowing()
        let identifiers = folder.images.map(\.imageUUID)
        XCTAssertEqual(folder.images.map(\.imageFileName), ["editorial.PSB", "proof.psd"])
        XCTAssertEqual(folder.images.compactMap { $0.primaryVariant?.isReadOnly }, [false, true])
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.map(\.imageUUID), identifiers)
        XCTAssertEqual(folder.images.compactMap { $0.primaryVariant?.isReadOnly }, [false, true])
    }

    func testImportedPSBHasAThumbnailAndReexportsAtFullWidth() async throws {
        let input = source.appendingPathComponent("panorama.psb")
        try writeComposite(at: input, version: 2, width: 5400, height: 260, namedSelection: true)
        let destination = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        let importer = await MainActor.run {
            let importer = POImporter()
            importer.settings.destinationFolderType = .customFolder
            importer.settings.destinationCustomPath = destination.path
            importer.pickedState.setPicked(true, for: input)
            return importer
        }
        let completed = expectation(forNotification: .POImporterDidComplete, object: importer)
        await MainActor.run { importer.startImport() }
        await fulfillment(of: [completed], timeout: 15)
        guard case .completed(importedCount: 1) = importer.status else {
            XCTFail("Expected one imported Photoshop file, got \(importer.status)")
            return
        }
        let stored = destination.appendingPathComponent(input.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: input), try Data(contentsOf: stored))
        let images = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: database, context: nil
        )
        let variant = try XCTUnwrap(images.first?.primaryVariant)
        XCTAssertEqual(variant.image?.size, CGSize(width: 5400, height: 260))
        XCTAssertEqual(variant.layers.map(\.name), ["Background"])
        XCTAssertFalse(variant.isReadOnly)
        let detail = try XCTUnwrap(RawImageEngine.shared.developPhotoshopDetail(
            at: stored, with: VariantProcessSettingsBuilder.makeSettings(for: variant),
            viewport: CGRect(x: 0.8, y: 0.2, width: 0.1, height: 0.2)
        ))
        XCTAssertEqual(detail.extent.size, CGSize(width: 5400, height: 260))
        let region = try XCTUnwrap(CIContext().createCGImage(detail, from: CGRect(x: 5000, y: 110, width: 8, height: 8)))
        XCTAssertGreaterThan(try centerPixel(of: region)[0], 10)
        XCTAssertEqual(try centerPixel(of: region)[3], 255)

        let preview = expectation(description: "Photoshop thumbnail")
        ThumbnailManager.shared.requestThumbnail(for: stored.path, size: CGSize(width: 160, height: 160)) { image in
            XCTAssertNotNil(image)
            preview.fulfill()
        }
        let rendered = expectation(description: "Full-width TIFF")
        let recipe = OutputRecipe(name: "Proof", recipe: MCRecipe(dictionary: [:]), context: ObjectContext())
        recipe.format = .tiff
        recipe.fileNameTokens = "proof"
        let queue = BatchQueue()
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: root) { _ in rendered.fulfill() }
        await fulfillment(of: [preview, rendered], timeout: 20)
        XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
        let proof = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: job.destinationPath) as CFURL, nil))
        let frame = try XCTUnwrap(CGImageSourceCreateImageAtIndex(proof, 0, nil))
        XCTAssertEqual(frame.width, 5400)
        XCTAssertEqual(frame.height, 260)
        let rgba = try centerPixel(of: frame)
        XCTAssertGreaterThan(rgba[0], 10)
        XCTAssertEqual(rgba[3], 255)
    }

    func testMergedTransparencyIsPreservedAlongsideANamedSelection() throws {
        let url = source.appendingPathComponent("transparent.psb")
        try writeComposite(at: url, version: 2, width: 256, height: 256, namedSelection: true, transparent: true)
        let source = try XCTUnwrap(OriginalImageInput.imageSource(at: url))
        let composite = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(try centerPixel(of: composite)[3], 128)
    }

    /// The comparison tool's Before of an imported, adjusted Photoshop variant:
    /// the production builders and the zoomed Photoshop reader together give
    /// the After its adjustments and the Before the untouched document, both
    /// at the document's own resolution under one geometry.
    func testComparisonBeforeOfAnAdjustedPhotoshopVariantResetsTheAdjustmentsAndKeepsTheGeometry() async throws {
        let names = ["retouched.psd", "retouched.psb"]
        for name in names {
            try writeComposite(at: source.appendingPathComponent(name), version: name.hasSuffix("psb") ? 2 : 1,
                               width: 2560, height: 1440, patterned: true)
        }
        let destination = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        let importer = await MainActor.run {
            let importer = POImporter()
            importer.settings.destinationFolderType = .customFolder
            importer.settings.destinationCustomPath = destination.path
            for name in names { importer.pickedState.setPicked(true, for: source.appendingPathComponent(name)) }
            return importer
        }
        let completed = expectation(forNotification: .POImporterDidComplete, object: importer)
        await MainActor.run { importer.startImport() }
        await fulfillment(of: [completed], timeout: 20)
        guard case .completed(importedCount: 2) = importer.status else {
            XCTFail("Expected two imported Photoshop files, got \(importer.status)")
            return
        }
        let images = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: database, context: nil
        )
        for name in names {
            let variant = try XCTUnwrap(images.first { $0.imageFileName == name }?.primaryVariant, name)
            let stored = destination.appendingPathComponent(name)
            let viewport = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
            func raster(_ settings: IC_ProcessSettings) throws -> (extent: CGRect, pixels: [UInt8]) {
                let image = try XCTUnwrap(RawImageEngine.shared.developPhotoshopDetail(at: stored, with: settings, viewport: viewport), name)
                let frame = try XCTUnwrap(CIContext().createCGImage(image, from: image.extent), name)
                var rgba = [UInt8](repeating: 0, count: frame.width * frame.height * 4)
                let context = try XCTUnwrap(CGContext(
                    data: &rgba, width: frame.width, height: frame.height, bitsPerComponent: 8, bytesPerRow: frame.width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
                return (image.extent, rgba)
            }
            func meanLuma(_ pixels: [UInt8]) -> Double {
                var total = 0.0
                var count = 0
                for index in stride(from: 0, to: pixels.count, by: 4 * 97) {
                    count += 1
                    total += 0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1])
                        + 0.0722 * Double(pixels[index + 2])
                }
                return total / Double(count)
            }

            // An imported document has no adjustment: Before and After are one image.
            let importedAfter = try raster(VariantProcessSettingsBuilder.makeSettings(for: variant))
            let importedBefore = try raster(VariantProcessSettingsBuilder.makeBeforeSettings(for: variant))
            XCTAssertEqual(importedAfter.extent.size, CGSize(width: 2560, height: 1440), name)
            XCTAssertEqual(importedBefore.extent, importedAfter.extent, name)
            XCTAssertTrue(importedBefore.pixels == importedAfter.pixels, name)

            // Exposure, a crop and a local layer, written like the tools do.
            let crop = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
            let model = try XCTUnwrap(variant.mcVariant, name)
            model.setObject(1.0, forKey: "ZEXPOSURE")
            let exposed = try raster(VariantProcessSettingsBuilder.makeSettings(for: variant))
            let reset = try raster(VariantProcessSettingsBuilder.makeBeforeSettings(for: variant))
            XCTAssertTrue(reset.pixels == importedBefore.pixels, "exposure is a reset key")
            XCTAssertGreaterThan(meanLuma(exposed.pixels), meanLuma(reset.pixels), name)

            model.setObject(crop, forKey: "ZCROP_RECT")
            let croppedAfter = try raster(VariantProcessSettingsBuilder.makeSettings(for: variant))
            let local = LayerBase(uuid: "local-\(name)", name: "Local", type: .adjustment, context: nil)
            local.setMask([Float](repeating: 1, count: 16), width: 4, height: 4)
            local.mcLayer = MCAdjLayer(dictionary: ["ZEXPOSURE": 3.0])
            variant.layers.append(local)
            let adjustedAfter = try raster(VariantProcessSettingsBuilder.makeSettings(for: variant))
            let adjustedBefore = try raster(VariantProcessSettingsBuilder.makeBeforeSettings(for: variant))

            // Both images take the crop, the only geometry key set here.
            XCTAssertEqual(adjustedAfter.extent.size, CGSize(width: 2048, height: 1152), name)
            XCTAssertEqual(adjustedBefore.extent, adjustedAfter.extent, name)
            // The Before keeps the geometry and drops the adjustments: it is
            // the After of a variant that would carry the crop alone.
            let geometryOnly = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
            geometryOnly.mcVariant = MCVariant(dictionary: ["ZCROP_RECT": crop])
            let control = try raster(VariantProcessSettingsBuilder.makeSettings(for: geometryOnly))
            XCTAssertTrue(adjustedBefore.pixels == control.pixels, name)
            // The local layer and the exposure reach the After only.
            XCTAssertGreaterThan(meanLuma(croppedAfter.pixels), meanLuma(adjustedBefore.pixels), name)
            XCTAssertGreaterThan(meanLuma(adjustedAfter.pixels), meanLuma(croppedAfter.pixels), name)
        }
    }

    func centerPixel(of frame: CGImage) throws -> [UInt8] {
        let center = try XCTUnwrap(frame.cropping(to: CGRect(x: frame.width / 2, y: frame.height / 2, width: 1, height: 1)))
        var rgba = [UInt8](repeating: 0, count: 4)
        let pixel = try XCTUnwrap(CGContext(
            data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        pixel.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return rgba
    }

    private func writeComposite(
        at url: URL, version: UInt16, width: Int, height: Int, packed: Bool = false,
        namedSelection: Bool = false, transparent: Bool = false, patterned: Bool = false
    ) throws {
        var file = Data("8BPS".utf8)
        func field<T: FixedWidthInteger>(_ value: T) {
            var bigEndian = value.bigEndian
            withUnsafeBytes(of: &bigEndian) { file.append(contentsOf: $0) }
        }
        field(version)
        file.append(Data(count: 6))
        let samples: [UInt8] = transparent ? [65, 100, 145, 128, 0]
            : namedSelection ? [65, 100, 145, 0] : [65, 100, 145]
        field(UInt16(samples.count))
        field(UInt32(height))
        field(UInt32(width))
        field(UInt16(8))
        field(UInt16(3))
        field(UInt32(0))
        if namedSelection {
            field(UInt32(22))
            file.append(Data("8BIM".utf8))
            field(UInt16(1006))
            field(UInt16(0))
            field(UInt32(10))
            file.append(9)
            file.append(Data("Selection".utf8))
        } else {
            field(UInt32(0))
        }
        if transparent {
            // One empty layer with a negative layer count marks the first extra channel as merged opacity.
            field(UInt64(60))
            field(UInt64(48))
            field(Int16(-1))
            file.append(Data(count: 18))
            file.append(Data("8BIMnorm".utf8))
            field(UInt32(0xff000000))
            field(UInt32(12))
            file.append(Data(count: 12))
            field(UInt32(0))
        } else {
            file.append(Data(count: version == 1 ? 4 : 8))
        }
        field(UInt16(packed ? 1 : 0))
        if packed {
            XCTAssertEqual(width, 256)
            for _ in 0..<(height * samples.count) { field(UInt32(4)) }
            for sample in samples {
                for _ in 0..<height { file.append(contentsOf: [129, sample, 129, sample]) }
            }
        } else if patterned {
            for sample in samples {
                for y in 0..<height {
                    let left = y < height / 3 ? sample / 2 : sample / 3
                    file.append(Data(repeating: left, count: width / 4))
                    file.append(Data(repeating: sample, count: width - width / 4))
                }
            }
        } else {
            for sample in samples {
                file.append(Data(repeating: sample, count: width * height))
            }
        }
        try file.write(to: url)
    }
}
