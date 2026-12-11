import AppCoreShared
import Combine
import DataCore
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CaptureOneUI

final class DocumentXMPSynchronizationTests: XCTestCase {
    @MainActor
    func testReplacingTheOriginalReloadsExposureAndMergesEmbeddedIPTC() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("document-original-metadata-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let commands = AppCommandCenter.shared
        let controller = AdjustmentToolController.shared
        let data = DataCoreManager.shared
        let xmp = XMPManager.shared
        let preferences = UserDefaults.standard
        let preferenceKey = XMPManager.preferSidecarDefaultsKey
        let savedPreference = preferences.object(forKey: preferenceKey)
        let savedPolicy = xmp.policyValue
        let savedSession = commands.session
        let savedBrowser = commands.browser
        let savedVariant = controller.currentVariant
        defer {
            commands.session = nil
            data.closeDatabase()
            commands.session = savedSession
            commands.browser = savedBrowser
            controller.currentVariant = savedVariant
            preferences.set(savedPreference, forKey: preferenceKey)
            xmp.policyValue = savedPolicy
            try? FileManager.default.removeItem(at: directory)
        }

        preferences.set(true, forKey: preferenceKey)
        xmp.policyValue = 1
        let file = directory.appendingPathComponent("Portrait.jpg")
        try writeOriginal(file, iso: 200, creator: "Original", description: "Initial description")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 946_080_000)], ofItemAtPath: file.path)
        let sidecar = directory.appendingPathComponent("Portrait.xmp")
        let sidecarData = Data(XMPGenerator.generateXMP(metadata: XMPMetadata(
            creators: ["Sidecar"], title: "Sidecar title", keywords: ["shared", "sidecar"], city: "Sidecar city"
        )).utf8)
        try sidecarData.write(to: sidecar)

        try data.createDatabase(at: directory.appendingPathComponent("Session.cosessiondb"), for: 0)
        let writer = data.writer()
        let row = try writer.registerImportedImage(uuid: "original", path: file.path, fileName: file.lastPathComponent)
        try writer.createVariant(uuid: "variant", imagePK: row)
        commands.browser = CImageBrowser()
        commands.configure(session: SessionBase(documentUUID: "raw-metadata", type: 0, context: ObjectContext()),
                           recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        commands.selectAllDocumentImages()
        let image = try XCTUnwrap(commands.browser.dataSource.first)
        let variant = try XCTUnwrap(image.primaryVariant)
        XCTAssertEqual(image.iso, 200)
        XCTAssertEqual(Calendar(identifier: .gregorian).component(.year, from: try XCTUnwrap(image.captureDate)), 1999)
        XCTAssertEqual(variant.metadataValue(for: .creator), "Original,Sidecar")
        XCTAssertEqual(variant.metadataValue(for: .city), "Sidecar city")
        XCTAssertEqual(variant.keywords.map(\.name), ["shared", "embedded", "sidecar"])
        variant.setMetadataValue("Local title", for: .title)

        let reloaded = expectation(description: "source image metadata is reloaded in place")
        let observation = commands.browser.objectWillChange.sink {
            if image.iso == 640 { reloaded.fulfill() }
        }
        try writeOriginal(file, iso: 640, creator: "Replacement", description: "New description")
        wait(for: [reloaded], timeout: 6)
        observation.cancel()
        XCTAssertTrue(controller.currentVariant === variant)
        XCTAssertEqual(image.iso, 640)
        XCTAssertEqual(variant.metadataValue(for: .creator), "Replacement,Sidecar")
        XCTAssertEqual(variant.metadataValue(for: .description), "New description")
        XCTAssertEqual(variant.metadataValue(for: .title), "Local title")
        XCTAssertEqual(variant.metadataValue(for: .city), "Sidecar city")
        XCTAssertEqual(try Data(contentsOf: sidecar), sidecarData)
        let storedImage = try data.reader().fetchImageSettings(uuid: image.imageUUID)
        let storedVariant = try data.reader().fetchVariantRow(uuid: variant.variantUUID)
        XCTAssertEqual(storedImage["ZISO"] as? Int, 640)
        XCTAssertEqual(storedImage["ZRAWMETADATAMODIFICATIONDATE"] as? Double,
                       storedVariant["ZRAWMETADATAMODIFICATIONDATE"] as? Double)
        XCTAssertEqual(try data.reader().fetchVariantMetadata(uuid: variant.variantUUID)["ZCONTENT_DESCRIPTION"] as? String,
                       "New description")
    }

    private func writeOriginal(_ file: URL, iso: Int, creator: String, description: String) throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifISOSpeedRatings as String: [iso],
                kCGImagePropertyExifDateTimeOriginal as String: "1999:12:30 20:00:00"
            ],
            kCGImagePropertyIPTCDictionary as String: [
                kCGImagePropertyIPTCByline as String: [creator],
                kCGImagePropertyIPTCCaptionAbstract as String: description,
                kCGImagePropertyIPTCKeywords as String: ["shared", "embedded"],
                kCGImagePropertyIPTCCity as String: "Embedded city"
            ]
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        try (bytes as Data).write(to: file, options: .atomic)
    }

    @MainActor
    func testDocumentLoadsAndWatchesNativeSidecarsAndWritesOnlyInReadWriteMode() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("document-xmp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let commands = AppCommandCenter.shared
        let controller = AdjustmentToolController.shared
        let data = DataCoreManager.shared
        let xmp = XMPManager.shared
        let savedPolicy = xmp.policyValue
        let savedSession = commands.session
        let savedBrowser = commands.browser
        let savedVariant = controller.currentVariant
        defer {
            commands.session = nil
            data.closeDatabase()
            commands.session = savedSession
            commands.browser = savedBrowser
            controller.currentVariant = savedVariant
            xmp.policyValue = savedPolicy
            try? FileManager.default.removeItem(at: directory)
        }

        xmp.policyValue = 1
        let original = directory.appendingPathComponent("Portrait.NEF")
        let sidecar = directory.appendingPathComponent("Portrait.xmp")
        let legacy = directory.appendingPathComponent("Portrait.NEF.xmp")
        let secondOriginal = directory.appendingPathComponent("Without Sidecar.NEF")
        let newSidecar = directory.appendingPathComponent("Without Sidecar.xmp")
        try Data("fixture".utf8).write(to: original)
        try Data("fixture".utf8).write(to: secondOriginal)
        try XMPGenerator.generateXMP(metadata: XMPMetadata(rating: 2, creators: ["Initial creator"]))
            .write(to: sidecar, atomically: true, encoding: .utf8)
        try XMPGenerator.generateXMP(metadata: XMPMetadata(rating: 1))
            .write(to: legacy, atomically: true, encoding: .utf8)
        try data.createDatabase(at: directory.appendingPathComponent("Session.cosessiondb"), for: 0)
        let writer = data.writer()
        let imageRow = try writer.registerImportedImage(uuid: "xmp-image", path: original.path, fileName: original.lastPathComponent)
        try writer.createVariant(uuid: "xmp-primary", imagePK: imageRow)
        try writer.createVariant(uuid: "xmp-secondary", imagePK: imageRow)
        let secondRow = try writer.registerImportedImage(
            uuid: "xmp-image-2", path: secondOriginal.path, fileName: secondOriginal.lastPathComponent
        )
        try writer.createVariant(uuid: "xmp-primary-2", imagePK: secondRow)

        commands.browser = CImageBrowser()
        let session = SessionBase(documentUUID: "xmp-session", type: 0, context: ObjectContext())
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        commands.selectAllDocumentImages()
        let image = try XCTUnwrap(commands.browser.dataSource.first { $0.imageUUID == "xmp-image" })
        let primary = try XCTUnwrap(image.primaryVariant)
        let secondary = try XCTUnwrap(image.variants.last)
        controller.currentVariant = primary
        XCTAssertEqual(primary.rating, 2)
        XCTAssertEqual(primary.metadataValue(for: .creator), "Initial creator")

        primary.rating = 3
        let parser = XMPParser()
        XCTAssertEqual(try parser.parseThrowing(xmp: Data(contentsOf: sidecar))["rating"] as? Int, 2)

        let externalEdit = expectation(description: "external XMP is loaded into the displayed variant")
        let observation = commands.browser.objectWillChange.sink {
            if primary.rating == 4 { externalEdit.fulfill() }
        }
        let external = """
        <r:RDF xmlns:r="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <r:Description r:about="urn:other" xmlns:xap="http://ns.adobe.com/xap/1.0/" xap:Rating="1"/>
          <r:Description r:about="" xmlns:xap="http://ns.adobe.com/xap/1.0/"
                         xmlns:d="http://purl.org/dc/elements/1.1/" xmlns:custom="urn:studio"
                         xap:Rating="4" xap:Label="Green" custom:State="approved">
            <d:title><r:Alt><r:li xml:lang="x-default">New title</r:li></r:Alt></d:title>
          </r:Description>
        </r:RDF>
        """
        try external.write(to: sidecar, atomically: true, encoding: .utf8)
        wait(for: [externalEdit], timeout: 6)
        observation.cancel()
        XCTAssertTrue(controller.currentVariant === primary)
        XCTAssertEqual(primary.metadataValue(for: .title), "New title")
        XCTAssertEqual(primary.colorTag, .green)

        xmp.policyValue = 2
        XCTAssertFalse(FileManager.default.fileExists(atPath: newSidecar.path))
        let secondImage = try XCTUnwrap(commands.browser.dataSource.first { $0.imageUUID == "xmp-image-2" })
        let secondPrimary = try XCTUnwrap(secondImage.primaryVariant)
        secondPrimary.rating = 3
        XCTAssertEqual(try parser.parseThrowing(xmp: Data(contentsOf: newSidecar))["rating"] as? Int, 3)
        secondary.rating = 1
        XCTAssertEqual(try parser.parseThrowing(xmp: Data(contentsOf: sidecar))["rating"] as? Int, 4)
        primary.rating = 5
        primary.colorTag = .blue
        primary.setMetadataValue("Local headline", for: .headline)
        let cache = DocumentKeywordCache(session: session)
        let parent = KeywordEntry(name: "Places")
        let keyword = KeywordEntry(name: "Paris", parent: parent)
        cache.assignKeyword(keyword, to: primary)
        let sidecarData = try Data(contentsOf: sidecar)
        let written = try parser.parseThrowing(xmp: sidecarData)
        XCTAssertEqual(written["rating"] as? Int, 5)
        XCTAssertEqual(written["colorTag"] as? String, "Blue")
        XCTAssertEqual(written["title"] as? String, "New title")
        XCTAssertEqual(written["headline"] as? String, "Local headline")
        XCTAssertEqual(written["keywords"] as? [String], ["Paris"])
        XCTAssertEqual(written["hierarchicalKeywords"] as? [String], ["Places|Paris"])
        XCTAssertTrue(String(decoding: sidecarData, as: UTF8.self).contains("custom:State=\"approved\""))
        XCTAssertEqual(try parser.parseThrowing(xmp: Data(contentsOf: legacy))["rating"] as? Int, 1)
        XCTAssertEqual(try data.reader().fetchVariantMetadata(uuid: primary.variantUUID)["ZCONTENT_KEYWORDS"] as? String, "Places|Paris")

        cache.removeKeyword(keyword, from: primary)
        XCTAssertEqual(try parser.parseThrowing(xmp: Data(contentsOf: sidecar))["keywords"] as? [String], [])

        try image.renameFile(to: "Renamed")
        let renamedSidecar = directory.appendingPathComponent("Renamed.xmp")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
        primary.rating = 3
        XCTAssertEqual(try parser.parseThrowing(xmp: Data(contentsOf: renamedSidecar))["rating"] as? Int, 3)

        xmp.policyValue = 0
        primary.rating = 2
        XCTAssertEqual(try parser.parseThrowing(xmp: Data(contentsOf: renamedSidecar))["rating"] as? Int, 3)
    }
}
