import DataCore
import Foundation
import ImageCore
import XCTest
@testable import AppCoreShared

final class LayerMaskPersistenceTests: XCTestCase {
    private var root: URL!
    private var databaseURL: URL!
    private var variant: VariantBase!
    private var layer: LayerBase!
    private var file: URL { root.appendingPathComponent("CaptureOne/Settings1674/frame.nef.comask") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("LayerMaskPersistence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        databaseURL = root.appendingPathComponent("Session.cosessiondb")
        let image = root.appendingPathComponent("frame.nef")
        try Data([0]).write(to: image)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "image", path: image.path, fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = LayerBase(uuid: "painted", name: "Drawing", context: nil)
        layer.setMask(Array(repeating: 0, count: 64), width: 8, height: 8)
        variant.layers.append(layer)
        variant.isModified = true
    }

    override func tearDownWithError() throws {
        if let variant { COUndoRedoManager.shared.clearHistory(for: variant) }
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testFirstDrawingCreatesNativeAssetBeforePersistingUUIDAndReopensQuantizedPixels() throws {
        layer.setMask((0..<64).map { Float($0) / 63 }, width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let id = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        let archive = try NativeMaskArchive(data: Data(contentsOf: file))
        XCTAssertEqual(archive.masks.map(\.id), [id])
        let reopened = try savedLayer()
        XCTAssertNil(reopened.maskLoadingError)
        XCTAssertEqual(reopened.maskUUID, id.uuidString)
        XCTAssertEqual(reopened.maskSize, CGSize(width: 8, height: 8))
        XCTAssertEqual(reopened.mask, layer.mask)
        XCTAssertEqual(try archive.raster(for: id).pixels, layer.mask!.map { UInt8(($0 * 255).rounded()) })
    }

    func testSessionRAWUpgradesLegacyCOSAndMaskTogetherAndRollsBackOnFailure() throws {
        let legacy = root.appendingPathComponent("CaptureOne/Settings153", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let legacyCOS = legacy.appendingPathComponent("frame.nef.cos")
        let legacyMask = legacy.appendingPathComponent("frame.nef.comask")
        let currentCOS = file.deletingPathExtension().appendingPathExtension("cos")
        let current = "2CF67A16-D19A-4C88-B758-709D2FC83051"
        let sibling = "EF47FC44-9862-4F74-B4B5-C963C911D8DC"
        let id = try XCTUnwrap(UUID(uuidString: "7F3E16D2-4369-42B7-AB40-11096560BECB"))
        let raster = NativeMaskArchive.Raster(width: 8, height: 8, pixels: Array(repeating: 128, count: 64))
        let originalMask = try NativeMaskArchive.drawingMasks([.init(id: id, raster: raster)]).serialized()
        try originalMask.write(to: legacyMask)
        let originalCOS = Data("""
            <IMG><E K="Version" V="1530"/>
            <VAR Engine="1300"><E K="UUID" V="\(current)"/><DL/><AL><E K="Exposure" V="0.25"/></AL>
            <LA><E K="Name" V="Drawing"/><E K="MaskUUID" V="\(id.uuidString)"/><E K="Opacity" V="100"/></LA></VAR>
            <VAR Engine="1300"><E K="UUID" V="\(sibling)"/><DL/><AL><E K="Exposure" V="0.75"/></AL></VAR>
            </IMG>
            """.utf8)
        try originalCOS.write(to: legacyCOS)
        try DataCoreManager.shared.execute(query: "UPDATE ZVARIANT SET ZVARIANTUUID = '\(current)', ZPROCESSINGENGINE = 1300;")
        let record = LocalLayerRecord(rowID: nil, index: 0, name: "Drawing", opacity: 1, isVisible: true, maskUUID: id.uuidString)
        _ = try DataCoreManager.shared.writer().synchronizeLocalLayers(variantUUID: current, layers: [record], isModified: false)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = try XCTUnwrap(variant.layers.last)
        let pixels = raster.pixels.map { Float($0) / 255 }
        XCTAssertEqual(layer.mask, pixels)
        layer.opacity = 0.5

        try rejectWrites()
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: currentCOS.path))
        XCTAssertEqual(try Data(contentsOf: legacyMask), originalMask)
        XCTAssertEqual(try Data(contentsOf: legacyCOS), originalCOS)
        XCTAssertEqual(try savedLayer().opacity, 1)

        try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_mask_write;")
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), originalMask)
        XCTAssertEqual(try Data(contentsOf: legacyMask), originalMask)
        XCTAssertEqual(try Data(contentsOf: legacyCOS), originalCOS)
        let settings = try XCTUnwrap(NativeImageSettings(data: Data(contentsOf: currentCOS)))
        XCTAssertEqual(settings.variants.map(\.uuid), [current, sibling])
        XCTAssertEqual(settings.variants.first?.locals.first?.0.maskUUID, id.uuidString)
        XCTAssertEqual(settings.variants.first?.locals.first?.0.opacity, 0.5)
        XCTAssertEqual(settings.variants.first?.adjustments["ZEXPOSURE"] as? Double, 0.25)
        XCTAssertEqual(settings.variants.last?.adjustments["ZEXPOSURE"] as? Double, 0.75)
        DataCoreManager.shared.closeDatabase()
        try FileManager.default.removeItem(at: legacy)
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        XCTAssertEqual(try savedLayer().mask, pixels)
        XCTAssertEqual(try savedLayer().opacity, 0.5)
    }

    func testSessionEIPSavesCOSAndMasksAndRollsBackARejectedReplacement() throws {
        let package = root.appendingPathComponent("frame.eip")
        let raw = root.appendingPathComponent("frame.nef")
        let settings = root.appendingPathComponent("frame.cos")
        let current = "2CF67A16-D19A-4C88-B758-709D2FC83051"
        let sibling = "EF47FC44-9862-4F74-B4B5-C963C911D8DC"
        try """
            <IMG><E K="Version" V="1530"/>
            <VAR Engine="1300"><E K="UUID" V="\(current)"/><DL/><AL><E K="Exposure" V="0.25"/></AL></VAR>
            <VAR Engine="1300"><E K="UUID" V="\(sibling)"/><DL/><AL><E K="Exposure" V="0.75"/></AL></VAR>
            </IMG>
            """.write(to: settings, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 946_080_000)], ofItemAtPath: raw.path)
        let packages = EIPManager.shared
        try packages.packToEIP(rawURL: raw, settingsURL: settings, iccURL: nil, outputURL: package)
        let originalDate = try XCTUnwrap(packages.originalModificationDate(at: package))
        try DataCoreManager.shared.writer().updateImagePath(imageUUID: "image", newPath: package.path)
        try DataCoreManager.shared.execute(query: "UPDATE ZVARIANT SET ZVARIANTUUID = '\(current)', ZPROCESSINGENGINE = 1300;")
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        variant.mcVariant?.setObject(2.0, forKey: "ZEXPOSURE")
        layer.setMask(Array(repeating: 0.5, count: 64), width: 8, height: 8)
        variant.layers.append(layer)

        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let originalID = try XCTUnwrap(layer.maskUUID)
        let originalEIP = try Data(contentsOf: package)
        let originalRows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        XCTAssertEqual(try savedLayer().mask, Array(repeating: Float(128) / 255, count: 64))
        func packagedSettings() throws -> NativeImageSettings {
            let bytes = try XCTUnwrap(packages.adjustmentData(at: package, kind: .settings))
            return try XCTUnwrap(NativeImageSettings(data: bytes))
        }
        XCTAssertEqual(try packagedSettings().variants.first?.locals.first?.0.maskUUID, originalID)

        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        try rejectWrites()
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: package), originalEIP)
        XCTAssertEqual(layer.maskUUID, originalID)
        XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantLayerRows()).isEqual(to: originalRows))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasSuffix(".stage") })

        try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_mask_write;")
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertNotEqual(layer.maskUUID, originalID)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 1, count: 64))
        let archived = try LayerMaskPersistence.committedArchive(for: variant)
        XCTAssertEqual(try archived.raster(for: XCTUnwrap(UUID(uuidString: originalID))).pixels, Array(repeating: 128, count: 64))
        XCTAssertEqual(try packages.originalModificationDate(at: package), originalDate)
        let updated = try packagedSettings()
        XCTAssertEqual(updated.variants.map(\.uuid), [current, sibling])
        XCTAssertEqual(updated.variants.first?.locals.first?.0.maskUUID, layer.maskUUID)
        XCTAssertEqual(updated.variants.first?.adjustments["ZEXPOSURE"] as? Double, 0.25)
        XCTAssertEqual(updated.variants.last?.adjustments["ZEXPOSURE"] as? Double, 0.75)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        let currentMaskBytes = try packages.adjustmentData(at: package, kind: .mask)
        layer.opacity = 0.5
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try packagedSettings().variants.first?.locals.first?.0.opacity, 0.5)
        XCTAssertEqual(try packages.adjustmentData(at: package, kind: .mask), currentMaskBytes)
        variant.layers.removeAll { $0 === layer }
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertTrue(try XCTUnwrap(packagedSettings().variants.first).locals.isEmpty)
        XCTAssertEqual(try packages.adjustmentData(at: package, kind: .mask), currentMaskBytes)
    }

    func testCatalogDrawingsUseNestedPersistedSidecarLayout() throws {
        try DataCoreManager.shared.execute(query: "UPDATE ZDOCUMENTCONTENT SET ZDOCUMENTTYPE=1; UPDATE ZIMAGE SET ZSIDECARPATH='2026/10/06/1/frame.nef';")
        DataCoreManager.shared.documentType = 1
        layer.setMask(Array(repeating: 0.5, count: 64), width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let catalogFile = root.appendingPathComponent("Adjustments/LAM/2026/10/06/1/frame.nef.comask")
        XCTAssertTrue(FileManager.default.fileExists(atPath: catalogFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try savedLayer().mask, Array(repeating: Float(128) / 255, count: 64))
    }

    func testReferencedCatalogEIPPublishesAnIndependentMaskPackAndRollsBackItsFirstSave() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let originalID = try XCTUnwrap(layer.maskUUID)
        let rawURL = root.appendingPathComponent("frame.nef")
        let package = root.appendingPathComponent("frame.eip")
        try EIPManager.shared.packToEIP(rawURL: rawURL, settingsURL: nil, iccURL: nil, maskURL: file, outputURL: package)
        let sourceBytes = try Data(contentsOf: package)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: package.path)
        try DataCoreManager.shared.writer().updateImagePath(imageUUID: "image", newPath: package.path)
        try DataCoreManager.shared.execute(query: """
            UPDATE ZDOCUMENTCONTENT SET ZDOCUMENTTYPE = 1, ZIMPORTCONFLICTCOUNTER = 4;
            UPDATE ZIMAGE SET ZIMPORTDATE = 1796553600;
            """)
        DataCoreManager.shared.documentType = 1
        // A catalog can already have its stem even though its masks are still in the EIP.
        try DataCoreManager.shared.execute(query: "UPDATE ZIMAGE SET ZSIDECARPATH = '2026/12/06/1/frame.eip';")
        XCTAssertEqual(try savedLayer().maskUUID, originalID)
        try DataCoreManager.shared.execute(query: "UPDATE ZIMAGE SET ZSIDECARPATH = '';")
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = try XCTUnwrap(variant.layers.last)
        XCTAssertEqual(layer.maskUUID, originalID)
        XCTAssertEqual(layer.mask, Array(repeating: 0, count: 64))

        let stem = "2026/12/06/5/frame.eip"
        let sidecar = root.appendingPathComponent("Adjustments/LAM/\(stem).comask")
        try rejectWrites()
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        let reader = DataCoreManager.shared.reader()
        XCTAssertEqual(try reader.fetchImageSettings(uuid: "image")["ZSIDECARPATH"] as? String, "")
        XCTAssertEqual(try reader.fetchSessionInfo()["ZIMPORTCONFLICTCOUNTER"] as? Int, 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
        XCTAssertEqual(try Data(contentsOf: package), sourceBytes)

        try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_mask_write;")
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let newID = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(newID, originalID)
        XCTAssertEqual(try reader.fetchImageSettings(uuid: "image")["ZSIDECARPATH"] as? String, stem)
        XCTAssertEqual(variant.image?.mcImage?.settings["ZSIDECARPATH"] as? String, stem)
        XCTAssertEqual(try reader.fetchSessionInfo()["ZIMPORTCONFLICTCOUNTER"] as? Int, 5)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 1, count: 64))
        let archived = try LayerMaskPersistence.committedArchive(for: variant)
        XCTAssertEqual(try archived.raster(for: XCTUnwrap(UUID(uuidString: originalID))).pixels, Array(repeating: 0, count: 64))
        XCTAssertEqual(try Data(contentsOf: sidecar), try archived.serialized())
        XCTAssertEqual(try Data(contentsOf: package), sourceBytes)
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        XCTAssertEqual(try savedLayer().maskUUID, newID)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 1, count: 64))
    }

    func testManagedCatalogEIPRetainsItsMaskLocationAfterTheOriginalIsRenamed() throws {
        let directory = root.appendingPathComponent("Originals/trip", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let package = directory.appendingPathComponent("frame.eip")
        try EIPManager.shared.packToEIP(rawURL: root.appendingPathComponent("frame.nef"), settingsURL: nil, iccURL: nil,
                                       outputURL: package)
        try DataCoreManager.shared.writer().updateImagePath(imageUUID: "image", newPath: package.path)
        try DataCoreManager.shared.execute(query: """
            UPDATE ZDOCUMENTCONTENT SET ZDOCUMENTTYPE = 1;
            UPDATE ZIMAGE SET ZISINSIDECATALOG = 1, ZSIDECARPATH = 'Originals/trip/frame.eip';
            """)
        DataCoreManager.shared.documentType = 1
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        variant.layers.append(layer)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let stem = "trip/frame.eip"
        let sidecar = root.appendingPathComponent("Adjustments/LAM/\(stem).comask")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path))
        let renamed = directory.appendingPathComponent("renamed.eip")
        try FileManager.default.moveItem(at: package, to: renamed)
        try DataCoreManager.shared.writer().updateImagePath(imageUUID: "image", newPath: renamed.path)
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageSettings(uuid: "image")["ZSIDECARPATH"] as? String, stem)
        XCTAssertEqual(try images().first?.path, renamed.path)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 64))
    }

    func testBatchEIPExportEmbedsTheSelectedCatalogVariantAndItsCurrentMask() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let oldMask = try XCTUnwrap(layer.maskUUID)
        let selected = "2CF67A16-D19A-4C88-B758-709D2FC83051"
        let other = "EF47FC44-9862-4F74-B4B5-C963C911D8DC"
        let settingsURL = root.appendingPathComponent("settings.cos")
        try """
            <IMG><E K="Version" V="1530"/>
            <VAR Engine="1300"><E K="UUID" V="\(selected)"/><E K="UnknownEntry" V="preserve"/>
            <DL/><AL><E K="Exposure" V="0.25"/></AL>
            <SL><E K="Exposure" V="0.8"/><E K="Contrast" V="18"/></SL>
            <SL><E K="Exposure" V="0.9"/><E K="Saturation" V="27"/></SL>
            <LA><E K="Name" V="Drawing"/><E K="MaskUUID" V="\(oldMask)"/></LA></VAR>
            <VAR Engine="1300"><E K="UUID" V="\(other)"/><DL/><AL/></VAR>
            </IMG>
            """.write(to: settingsURL, atomically: true, encoding: .utf8)
        let package = root.appendingPathComponent("frame.eip")
        try EIPManager.shared.packToEIP(rawURL: root.appendingPathComponent("frame.nef"), settingsURL: settingsURL,
                                       iccURL: nil, maskURL: file, outputURL: package)
        let source = try Data(contentsOf: package)
        try DataCoreManager.shared.writer().updateImagePath(imageUUID: "image", newPath: package.path)
        try DataCoreManager.shared.execute(query: """
            UPDATE ZVARIANT SET ZVARIANTUUID = '\(selected)', ZPROCESSINGENGINE = 1300;
            UPDATE ZDOCUMENTCONTENT SET ZDOCUMENTTYPE = 1;
            """)
        DataCoreManager.shared.documentType = 1
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = try XCTUnwrap(variant.layers.last)
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let exportedMask = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(exportedMask, oldMask)
        variant.mcVariant?.setObject(1.25, forKey: "ZEXPOSURE")
        variant.mcVariant?.setObject("FRA", forKey: "ZIMAGE_ISOCOUNTRYCODE")

        let queue = BatchQueue()
        let recipe = OutputRecipe(name: "EIP", recipe: MCRecipe(dictionary: [:]), context: ObjectContext())
        recipe.packAsEIP = true
        recipe.fileNameTokens = "[Image Name]"
        let finished = expectation(description: "EIP exported")
        let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: root.appendingPathComponent("Export")) { job in
            XCTAssertEqual(job.status, .completed, job.errorDescription ?? "")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(try Data(contentsOf: package), source)
        let output = URL(fileURLWithPath: job.destinationPath)
        let settingsData = try XCTUnwrap(EIPManager.shared.adjustmentData(at: output, kind: .settings))
        let settings = try XCTUnwrap(NativeImageSettings(data: settingsData))
        XCTAssertEqual(settings.variants.map(\.uuid), [selected])
        let exported = try XCTUnwrap(settings.variants.first)
        XCTAssertEqual(exported.adjustments["ZEXPOSURE"] as? Double, 0.25)
        XCTAssertEqual(exported.styles.count, 2)
        XCTAssertEqual(exported.styles.first?["ZEXPOSURE"] as? Double, 0.8)
        XCTAssertEqual(exported.styles.first?["ZCONTRAST"] as? Int, 18)
        XCTAssertNil(exported.styles.first?["ZSTYLEMODIFIED"])
        XCTAssertEqual(exported.styles.last?["ZEXPOSURE"] as? Double, 1.25)
        XCTAssertEqual(exported.styles.last?["ZSATURATION"] as? Int, 27)
        XCTAssertEqual(exported.styles.last?["ZSTYLEMODIFIED"] as? Int, 1)
        XCTAssertEqual(exported.locals.first?.0.maskUUID, exportedMask)
        let xml = String(decoding: settingsData, as: UTF8.self)
        XCTAssertTrue(xml.contains("UnknownEntry"))
        XCTAssertTrue(xml.contains("Image_ISOCountryCode"))
        let data = try XCTUnwrap(EIPManager.shared.adjustmentData(at: output, kind: .mask))
        let archive = try NativeMaskArchive(data: data)
        let id = try XCTUnwrap(UUID(uuidString: exportedMask))
        XCTAssertEqual(try archive.raster(for: id).pixels, Array(repeating: 255, count: 64))
    }

    func testChangedPixelsCreateNewRootButOldUUIDKeepsOldPixelsForUndo() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let oldID = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let newID = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        XCTAssertNotEqual(oldID, newID)
        let archive = try NativeMaskArchive(data: Data(contentsOf: file))
        XCTAssertEqual(try archive.raster(for: oldID).pixels, Array(repeating: 0, count: 64))
        XCTAssertEqual(try archive.raster(for: newID).pixels, Array(repeating: 255, count: 64))
        XCTAssertEqual(try savedLayer().maskUUID, newID.uuidString)
    }

    func testOpacityOnlySaveDoesNotTouchPackBytesOrAppendVersions() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let before = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        layer.opacity = 0.4
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, before)
        XCTAssertEqual(try savedLayer().opacity, 0.4)
    }

    func testProceduralSourceSurvivesOpacityPaintingOtherVariantAndDurableUndoRedo() throws {
        let golden = NativeParametricDocumentFixture.goldens[0]
        let sourceID = NativeParametricDocumentFixture.id
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try golden.archive.write(to: file)
        layer.setMask(golden.samples, width: golden.width, height: golden.height)
        layer.maskUUID = sourceID
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        layer.opacity = 0.4
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), golden.archive)
        XCTAssertEqual(try savedLayer().mask, golden.samples)

        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "other", imagePK: imageID)
        try DataCoreManager.shared.execute(query: "INSERT INTO ZVARIANTLAYER (Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZENABLED,ZOPACITY) SELECT 23,Z_PK,0,'\(sourceID)',1,100 FROM ZVARIANT WHERE ZVARIANTUUID='other';")
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        var changed = golden.samples
        changed[0] = 1 - changed[0]
        history.performGrouped(for: variant, actionName: "Paint Procedural Mask") {
            layer.setMask(changed, width: golden.width, height: golden.height)
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        let newID = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(newID, sourceID)
        let bytes = try Data(contentsOf: file)
        let archive = try NativeMaskArchive(data: bytes)
        XCTAssertEqual(try archive.raster(for: UUID(uuidString: sourceID)!).pixels, golden.pixels)
        let other = try XCTUnwrap(try images().first?.variants.first { $0.variantUUID == "other" })
        XCTAssertEqual(other.layers.last?.mask, golden.samples)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().maskUUID, sourceID)
        XCTAssertEqual(try savedLayer().mask, golden.samples)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().maskUUID, newID)
        XCTAssertEqual(try savedLayer().mask, changed)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testSQLFailureRestoresOldAssetUUIDRowsAndLeavesNoStagingFile() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        try rejectWrites()
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantLayerRows()).isEqual(to: rows))
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 64))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).contains { $0.hasSuffix(".stage") })
    }

    func testFailedFirstSaveDoesNotPublishAnAssetOrAssignModelDatabaseIdentity() throws {
        try rejectWrites()
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(layer.maskUUID)
        XCTAssertNil(layer.databaseRowID)
        XCTAssertEqual(try images().first?.primaryVariant?.layers.count, 1)
    }

    func testUndoAndRedoRestoreDurablePixelsWithoutOverwritingOldRootVersions() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let oldID = layer.maskUUID
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        history.performGrouped(for: variant, actionName: "Paint") {
            layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        let newID = layer.maskUUID
        let bytes = try Data(contentsOf: file)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().maskUUID, oldID)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 64))
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().maskUUID, newID)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 1, count: 64))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testExistingTransactionReadOnlySourceAndCorruptPackRejectWithoutWrites() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        try DataCoreManager.shared.execute(query: "BEGIN IMMEDIATE;")
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        try DataCoreManager.shared.execute(query: "ROLLBACK;")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try Data([0, 1]).write(to: file)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), Data([0, 1]))
        XCTAssertEqual(layer.maskUUID, id)
    }

    func testOtherVariantSharingSourceUUIDKeepsItsPixelsAfterPainting() throws {
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let originalID = try XCTUnwrap(layer.maskUUID)
        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "other", imagePK: imageID)
        try DataCoreManager.shared.execute(query: "INSERT INTO ZVARIANTLAYER (Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZENABLED,ZOPACITY) SELECT 23,Z_PK,0,'\(originalID)',1,100 FROM ZVARIANT WHERE ZVARIANTUUID='other';")
        layer.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let other = try XCTUnwrap(try images().first?.variants.first { $0.variantUUID == "other" })
        XCTAssertEqual(other.layers.last?.maskUUID, originalID)
        XCTAssertEqual(other.layers.last?.mask, Array(repeating: 0, count: 64))
        XCTAssertNil(other.layers.last?.maskLoadingError)
    }

    func testNonfiniteAndDifferingResolutionDoNotCreateAnUnprovenPack() throws {
        layer.setMask(Array(repeating: Float.nan, count: 64), width: 8, height: 8)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        layer.setMask(Array(repeating: 0, count: 64), width: 8, height: 8)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: file)
        layer.setMask(Array(repeating: 0, count: 63), width: 9, height: 7)
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testOriginalEngineLoadsPublishedDrawingUsingPersistedSQLUUIDWhenConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CAPTURE_NATIVE_MASK_REFERENCE"] != nil || env["CAPTURE_NATIVE_IMAGECORE"] != nil else {
            throw XCTSkip("Optional original-engine oracle is not configured")
        }
        let oracle = try XCTUnwrap(env["CAPTURE_NATIVE_MASK_REFERENCE"])
        let framework = try XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"])
        let pixels: [Float] = (0..<128).flatMap { y in (0..<128).map { x in
            Float(UInt8(truncatingIfNeeded: x * 17 + y * 29 + (x / 16) * 23 + (y / 16) * 37)) / 255
        } }
        layer.setMask(pixels, width: 128, height: 128)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let saved = try savedLayer()
        XCTAssertEqual(saved.mask, pixels)
        let uuid = try XCTUnwrap(saved.maskUUID)
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: oracle)
        process.arguments = [framework, "check-pattern", file.path, uuid]
        process.standardOutput = output; process.standardError = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .exit)
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: bytes, as: UTF8.self))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("frame.nef")), Data([0]))
    }

    func testLinearEditorFirstSaveReopensNativeGeometryRawParametersAndPixels() throws {
        let gradient = LinearGradientMask(start: CGPoint(x: 14.0 / 17, y: 9.0 / 13),
                                          end: CGPoint(x: 2.0 / 17, y: 3.0 / 13))
        let expected = NativeMaskArchive.ProceduralParameters(kind: .linear,
            data: gradientFloats([2, 3, 14, 9, 0.5]), randomSeed: 1)
        try assertFirstGradientSave(expected) { try GradientMaskEditor.applyLinear(gradient, to: self.variant) }
    }

    func testInvertedRadialEditorFirstSaveReopensDiametersRotationRawParametersAndPixels() throws {
        let gradient = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
            radius: CGSize(width: 12.0 / 17, height: 6.0 / 13), rotation: 90, feather: 0.75, isInverted: true)
        let radians = Double.pi / 2
        let expected = NativeMaskArchive.ProceduralParameters(kind: .radial,
            data: gradientFloats([8.5, 6.5, Float(6 * cos(radians)), 6, -3, Float(3 * cos(radians)), 0.25])
                + gradientWords([1]), randomSeed: 1)
        try assertFirstGradientSave(expected) { try GradientMaskEditor.applyRadial(gradient, to: self.variant) }
    }

    func testOriginalGradientEditorNoOpsKeepArchiveUUIDRawParametersSeedAndFrozenPixels() throws {
        for golden in NativeParametricDocumentFixture.goldens.prefix(2) {
            let parameters = try installOriginalGradient(golden)
            variant.isModified = false
            XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            try reopenGradientDocument()
            XCTAssertFalse(variant.isModified)
            let history = COUndoRedoManager.shared
            history.clearHistory(for: variant)
            let itemID = history.stack(for: variant).currentItem?.id
            let before = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
            if let linear = layer.linearGradient {
                XCTAssertTrue(try GradientMaskEditor.applyLinear(linear, to: variant))
            } else {
                XCTAssertTrue(try GradientMaskEditor.applyRadial(XCTUnwrap(layer.radialGradient), to: variant))
            }
            XCTAssertEqual(try Data(contentsOf: file), golden.archive)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, before)
            XCTAssertEqual(history.stack(for: variant).currentItem?.id, itemID)
            XCTAssertFalse(variant.isModified)
            XCTAssertFalse(history.canUndo)
            XCTAssertFalse(history.canRedo)
            try assertGradientState(layer, id: NativeParametricDocumentFixture.id, parameters: parameters, pixels: golden.pixels)
            try reopenGradientDocument()
            XCTAssertFalse(variant.isModified)
            try assertGradientState(layer, id: NativeParametricDocumentFixture.id, parameters: parameters, pixels: golden.pixels)
            layer.opacity = 0.375
            XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            XCTAssertEqual(try Data(contentsOf: file), golden.archive)
            let saved = try savedLayer()
            XCTAssertEqual(saved.opacity, 0.375)
            try assertGradientState(saved, id: NativeParametricDocumentFixture.id, parameters: parameters, pixels: golden.pixels)
        }
    }

    func testIdenticalProceduralParametersCannotBypassCrossResolutionRejection() throws {
        for golden in NativeParametricDocumentFixture.goldens.prefix(2) {
            let parameters = try installOriginalGradient(golden)
            let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
            let variants = try DataCoreManager.shared.reader().fetchVariantRows()
            let history = COUndoRedoManager.shared
            let itemID = history.stack(for: variant).currentItem?.id
            for (width, height) in [(34, 13), (17, 26), (13, 17)] {
                // Reattach the same descriptor after changing dimensions; even
                // equal raw parameters and equal pixel counts cannot prove resize semantics.
                layer.setMask(Array(repeating: 0, count: width * height), width: width, height: height)
                try GradientMaskGeometry.hydrate(layer, parameters: parameters)
                XCTAssertEqual(layer.nativeProceduralParameters, parameters)
                let size = GradientMaskGeometry.Dimensions(width: width, height: height)
                XCTAssertEqual(try GradientMaskGeometry.parameters(for: layer, dimensions: size), parameters)
                XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
                XCTAssertEqual(layer.maskUUID, NativeParametricDocumentFixture.id)
                XCTAssertEqual(try Data(contentsOf: file), golden.archive)
                XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantLayerRows()).isEqual(to: rows))
                XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantRows()).isEqual(to: variants))
                XCTAssertEqual(history.stack(for: variant).currentItem?.id, itemID)
                XCTAssertFalse(history.canUndo)
                XCTAssertFalse(history.canRedo)
                try assertGradientState(try savedLayer(), id: NativeParametricDocumentFixture.id,
                                        parameters: parameters, pixels: golden.pixels)
                try assertNoGradientStagingFiles()
            }
        }
    }

    func testGradientCopyOnWritePreservesOpaqueNativeNameAndCompositionParameters() throws {
        let golden = NativeParametricDocumentFixture.goldens[1]
        let parameters = try installOriginalGradient(golden)
        let id = try XCTUnwrap(UUID(uuidString: NativeParametricDocumentFixture.id))
        let name = Data([0, 255, 13, 7, 0x81, 0x82])
        var bytes = try NativeMaskArchive.proceduralMasks([
            .init(id: id, width: 17, height: 13, parameters: parameters, nameData: name)
        ]).serialized()
        let oldComp = gradientWords([1, Float(1).bitPattern, 0, 0])
        let newComp = gradientWords([1, Float(0.375).bitPattern, 0x80000000, 7])
        let range = try XCTUnwrap(bytes.range(of: oldComp))
        bytes.replaceSubrange(range, with: newComp)
        try bytes.write(to: file)
        var gradient = try XCTUnwrap(layer.radialGradient)
        gradient.center.x += 0.125
        XCTAssertTrue(try GradientMaskEditor.applyRadial(gradient, to: variant))
        let saved = try Data(contentsOf: file)
        func occurrences(_ needle: Data) -> Int {
            var count = 0, start = saved.startIndex
            while start < saved.endIndex, let range = saved.range(of: needle, in: start..<saved.endIndex) {
                count += 1; start = range.upperBound
            }
            return count
        }
        XCTAssertEqual(occurrences(name), 2)
        XCTAssertEqual(occurrences(newComp), 2)
        XCTAssertNotEqual(layer.maskUUID, id.uuidString)
        let archive = try NativeMaskArchive(data: saved)
        XCTAssertEqual(archive.masks.count, 2)
        XCTAssertEqual(try archive.proceduralParameters(for: id), parameters)
        XCTAssertEqual(try archive.raster(for: id).pixels, golden.pixels)
        XCTAssertEqual(try savedLayer().nativeProceduralParameters, layer.nativeProceduralParameters)
    }

    func testGradientEditorCreatesImmutableVersionsAndUndoRedoRemainDurableAcrossReopens() throws {
        let golden = NativeParametricDocumentFixture.goldens[0]
        let originalParameters = try installOriginalGradient(golden)
        let originalID = NativeParametricDocumentFixture.id
        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "other", imagePK: imageID)
        try DataCoreManager.shared.execute(query: "INSERT INTO ZVARIANTLAYER (Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZENABLED,ZOPACITY) SELECT 23,Z_PK,0,'\(originalID)',1,100 FROM ZVARIANT WHERE ZVARIANTUUID='other';")

        var linear = try XCTUnwrap(layer.linearGradient)
        linear.start.x += 0.125
        linear.end.x += 0.125
        linear.middle.x += 0.125
        XCTAssertTrue(try GradientMaskEditor.applyLinear(linear, to: variant))
        let linearID = try XCTUnwrap(layer.maskUUID)
        let linearParameters = try XCTUnwrap(layer.nativeProceduralParameters)
        let radial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.8, height: 0.6),
                                        rotation: 31, feather: 0.375, isInverted: true)
        XCTAssertTrue(try GradientMaskEditor.applyRadial(radial, to: variant))
        let radialID = try XCTUnwrap(layer.maskUUID)
        let radialParameters = try XCTUnwrap(layer.nativeProceduralParameters)
        XCTAssertEqual(Set([originalID, linearID, radialID]).count, 3)
        XCTAssertEqual(linearParameters.randomSeed, originalParameters.randomSeed)
        XCTAssertEqual(radialParameters.randomSeed, originalParameters.randomSeed)
        let bytes = try Data(contentsOf: file)
        let archive = try NativeMaskArchive(data: bytes)
        XCTAssertEqual(archive.masks.count, 3)
        for (id, parameters) in [(originalID, originalParameters), (linearID, linearParameters), (radialID, radialParameters)] {
            let uuid = try XCTUnwrap(UUID(uuidString: id))
            XCTAssertEqual(try archive.proceduralParameters(for: uuid), parameters)
            XCTAssertEqual(try archive.raster(for: uuid), try parameters.raster(width: 17, height: 13))
        }
        XCTAssertEqual(try archive.raster(for: XCTUnwrap(UUID(uuidString: originalID))).pixels, golden.pixels)

        // Reload the entire model graph and database connection between history steps.
        let history = COUndoRedoManager.shared
        try reopenGradientDocument()
        try assertGradientState(layer, id: radialID, parameters: radialParameters)
        history.undo(for: variant)
        try assertGradientState(XCTUnwrap(variant.activeLayer), id: linearID, parameters: linearParameters)
        try reopenGradientDocument()
        try assertGradientState(layer, id: linearID, parameters: linearParameters)
        history.undo(for: variant)
        XCTAssertFalse(history.canUndo)
        try assertGradientState(try savedLayer(), id: originalID, parameters: originalParameters, pixels: golden.pixels)
        try reopenGradientDocument()
        try assertGradientState(layer, id: originalID, parameters: originalParameters, pixels: golden.pixels)
        history.redo(for: variant)
        try assertGradientState(try savedLayer(), id: linearID, parameters: linearParameters)
        try reopenGradientDocument()
        history.redo(for: variant)
        XCTAssertFalse(history.canRedo)
        try assertGradientState(XCTUnwrap(variant.activeLayer), id: radialID, parameters: radialParameters)
        try reopenGradientDocument()
        try assertGradientState(layer, id: radialID, parameters: radialParameters)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let other = try XCTUnwrap(try images().first?.variants.first { $0.variantUUID == "other" })
        try assertGradientState(XCTUnwrap(other.layers.last), id: originalID, parameters: originalParameters, pixels: golden.pixels)
    }

    func testGradientEditorSQLFailureRollsBackGeometryPixelsRowsArchiveAndHistory() throws {
        for golden in NativeParametricDocumentFixture.goldens.prefix(2) {
            let parameters = try installOriginalGradient(golden)
            let history = COUndoRedoManager.shared
            let itemID = history.stack(for: variant).currentItem?.id
            let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
            let variants = try DataCoreManager.shared.reader().fetchVariantRows()
            let rowID = layer.databaseRowID
            let wasModified = variant.isModified
            try rejectWrites()
            if var linear = layer.linearGradient {
                linear.start.x += 0.25
                XCTAssertFalse(try GradientMaskEditor.applyLinear(linear, to: variant))
            } else {
                var radial = try XCTUnwrap(layer.radialGradient)
                radial.center.x += 0.25
                radial.feather = 0.5
                XCTAssertFalse(try GradientMaskEditor.applyRadial(radial, to: variant))
            }
            let restored = try XCTUnwrap(variant.activeLayer)
            XCTAssertEqual(restored.databaseRowID, rowID)
            XCTAssertEqual(variant.isModified, wasModified)
            try assertGradientState(restored, id: NativeParametricDocumentFixture.id, parameters: parameters, pixels: golden.pixels)
            XCTAssertEqual(try Data(contentsOf: file), golden.archive)
            XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantLayerRows()).isEqual(to: rows))
            XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantRows()).isEqual(to: variants))
            XCTAssertEqual(history.stack(for: variant).currentItem?.id, itemID)
            XCTAssertFalse(history.canUndo)
            XCTAssertFalse(history.canRedo)
            try assertNoGradientStagingFiles()
            try reopenGradientDocument()
            try assertGradientState(layer, id: NativeParametricDocumentFixture.id, parameters: parameters, pixels: golden.pixels)
            try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_mask_write;")
        }
    }

    func testFailedFirstLinearAndRadialEditorSavesPublishNeitherIdentityAssetNorHistory() throws {
        prepareGradientCanvas()
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let itemID = history.stack(for: variant).currentItem?.id
        let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        try rejectWrites()
        for radial in [false, true] {
            if radial {
                XCTAssertFalse(try GradientMaskEditor.applyRadial(RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                    radius: CGSize(width: 0.8, height: 0.6), rotation: 23, feather: 0.5, isInverted: true), to: variant))
            } else {
                XCTAssertFalse(try GradientMaskEditor.applyLinear(
                    LinearGradientMask(start: CGPoint(x: 0.8, y: 0.5), end: CGPoint(x: 0.2, y: 0.5)), to: variant))
            }
            let restored = try XCTUnwrap(variant.activeLayer)
            XCTAssertNil(restored.maskUUID)
            XCTAssertNil(restored.databaseRowID)
            XCTAssertNil(restored.nativeProceduralParameters)
            XCTAssertNil(restored.linearGradient)
            XCTAssertNil(restored.radialGradient)
            XCTAssertEqual(restored.mask, Array(repeating: Float(0), count: 221))
            XCTAssertEqual(restored.maskSize, CGSize(width: 17, height: 13))
            XCTAssertFalse(variant.isModified)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantLayerRows()).isEqual(to: rows))
            XCTAssertEqual(history.stack(for: variant).currentItem?.id, itemID)
            XCTAssertFalse(history.canUndo)
            XCTAssertFalse(history.canRedo)
            try assertNoGradientStagingFiles()
        }
        try reopenGradientDocument()
        XCTAssertEqual(variant.layers.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testFailedGradientEditLeavesExistingRedoBranchUsableWithoutAppendingRoots() throws {
        let golden = NativeParametricDocumentFixture.goldens[0]
        let original = try installOriginalGradient(golden)
        var edited = try XCTUnwrap(layer.linearGradient)
        edited.start.x += 0.2
        XCTAssertTrue(try GradientMaskEditor.applyLinear(edited, to: variant))
        let editedID = try XCTUnwrap(layer.maskUUID)
        let editedParameters = try XCTUnwrap(layer.nativeProceduralParameters)
        let bytes = try Data(contentsOf: file)
        let history = COUndoRedoManager.shared
        history.undo(for: variant)
        let itemID = history.stack(for: variant).currentItem?.id
        XCTAssertTrue(history.canRedo)
        try rejectWrites()
        XCTAssertFalse(try GradientMaskEditor.applyRadial(RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
            radius: CGSize(width: 0.8, height: 0.6), rotation: 0, feather: 0.5), to: variant))
        XCTAssertEqual(history.stack(for: variant).currentItem?.id, itemID)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.canRedo)
        try assertGradientState(XCTUnwrap(variant.activeLayer), id: NativeParametricDocumentFixture.id,
                                parameters: original, pixels: golden.pixels)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try assertNoGradientStagingFiles()
        try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_mask_write;")
        history.redo(for: variant)
        XCTAssertFalse(history.canRedo)
        try assertGradientState(try savedLayer(), id: editedID, parameters: editedParameters)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    private func prepareGradientCanvas() {
        layer.setMask(Array(repeating: 0, count: 221), width: 17, height: 13)
        variant.activeLayerIndex = variant.layers.count - 1
        variant.isModified = false
    }

    private func assertFirstGradientSave(_ parameters: NativeMaskArchive.ProceduralParameters,
                                         apply: () throws -> Bool) throws {
        prepareGradientCanvas()
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try apply())
        let id = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotNil(layer.databaseRowID)
        XCTAssertTrue(variant.isModified)
        XCTAssertTrue(COUndoRedoManager.shared.canUndo)
        try assertGradientState(layer, id: id, parameters: parameters)
        let bytes = try Data(contentsOf: file)
        XCTAssertEqual(try NativeMaskArchive(data: bytes).masks.count, 1)
        try reopenGradientDocument()
        try assertGradientState(layer, id: id, parameters: parameters)
        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments
        XCTAssertEqual(settings.count, 16)
        let adjustment = try XCTUnwrap(settings.first)
        XCTAssertEqual(adjustment.maskData, layer.mask)
        XCTAssertEqual(adjustment.maskWidth, 17)
        XCTAssertEqual(adjustment.maskHeight, 13)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try assertNoGradientStagingFiles()
    }

    func testMaskInversionKeepsOriginalGradientsEditableAndUndoRedoDurable() throws {
        for golden in NativeParametricDocumentFixture.goldens.prefix(2) {
            let parameters = try installOriginalGradient(golden)
            let before = try Data(contentsOf: file)
            let sourceID = NativeParametricDocumentFixture.id
            XCTAssertTrue(try LayerMaskEditor.apply(.invert, to: layer, in: variant))
            let newID = try XCTUnwrap(layer.maskUUID)
            XCTAssertNotEqual(newID, sourceID)
            try assertGradientState(layer, id: newID, parameters: parameters.inverted())
            let inversePixels = try XCTUnwrap(layer.mask)
            let bytes = try Data(contentsOf: file)
            XCTAssertEqual(try NativeMaskArchive(data: bytes).raster(for: UUID(uuidString: sourceID)!).pixels, golden.pixels)
            COUndoRedoManager.shared.undo(for: variant)
            layer = try XCTUnwrap(variant.activeLayer)
            try assertGradientState(layer, id: sourceID, parameters: parameters)
            XCTAssertEqual(try savedLayer().maskUUID, sourceID)
            COUndoRedoManager.shared.redo(for: variant)
            layer = try XCTUnwrap(variant.activeLayer)
            try assertGradientState(layer, id: newID, parameters: parameters.inverted())
            XCTAssertEqual(try savedLayer().mask, inversePixels)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertNotEqual(before, bytes)
            try reopenGradientDocument()
            try assertGradientState(layer, id: newID, parameters: parameters.inverted())
        }
    }

    func testClearGradientCreatesEmptyDrawingWithDimensionsAndRestoresHandlesOnUndo() throws {
        let golden = NativeParametricDocumentFixture.goldens[0]
        let parameters = try installOriginalGradient(golden)
        let sourceID = layer.maskUUID
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        let clearID = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(clearID, sourceID)
        XCTAssertEqual(layer.maskSize, CGSize(width: 17, height: 13))
        XCTAssertEqual(layer.mask, Array(repeating: 0, count: 221))
        XCTAssertNil(layer.nativeProceduralParameters)
        XCTAssertNil(layer.linearGradient)
        XCTAssertNil(try savedLayer().nativeProceduralParameters)
        let bytes = try Data(contentsOf: file)
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        try assertGradientState(layer, id: try XCTUnwrap(sourceID), parameters: parameters)
        COUndoRedoManager.shared.redo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        XCTAssertEqual(layer.maskUUID, clearID)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 221))
        XCTAssertNil(layer.nativeProceduralParameters)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try reopenGradientDocument()
        XCTAssertEqual(layer.maskUUID, clearID)
        XCTAssertNil(layer.nativeProceduralParameters)
        XCTAssertEqual(layer.maskSize, CGSize(width: 17, height: 13))
    }

    func testClearAllZeroProceduralMaskChangesRepresentationEvenWithIdenticalPixels() throws {
        let parameters = NativeMaskArchive.ProceduralParameters(kind: .constant, data: gradientFloats([0]))
        let id = UUID()
        let archive = try NativeMaskArchive.proceduralMasks([.init(id: id, width: 8, height: 8, parameters: parameters)])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try archive.serialized().write(to: file)
        layer.maskUUID = id.uuidString
        try GradientMaskGeometry.hydrate(layer, parameters: parameters)
        variant.activeLayerIndex = variant.layers.count - 1
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertNotEqual(layer.maskUUID, id.uuidString)
        XCTAssertNil(layer.nativeProceduralParameters)
        XCTAssertNil(try savedLayer().nativeProceduralParameters)
        let result = try NativeMaskArchive(data: Data(contentsOf: file))
        XCTAssertEqual(result.masks.count, 2)
        XCTAssertEqual(try result.proceduralParameters(for: id), parameters)
        XCTAssertNil(try result.proceduralParameters(for: UUID(uuidString: layer.maskUUID!)!))
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeProceduralParameters, parameters)
        XCTAssertEqual(try savedLayer().maskUUID, id.uuidString)
    }

    func testClearReconcilesStaleProceduralBindingAfterInMemoryZeroPixelProducer() throws {
        _ = try installOriginalGradient(NativeParametricDocumentFixture.goldens[0])
        let sourceID = layer.maskUUID
        layer.setMask(Array(repeating: 0, count: 221), width: 17, height: 13)
        XCTAssertNil(layer.nativeProceduralParameters)
        XCTAssertEqual(layer.maskUUID, sourceID)
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertNotEqual(layer.maskUUID, sourceID)
        XCTAssertNil(try savedLayer().nativeProceduralParameters)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 221))
    }

    func testFillAndInvertEmptyLayerUseOriginalImageDimensionsWithoutALuminanceBuffer() throws {
        layer.setMask(nil, width: 0, height: 0)
        variant.image?.mcImage?.settings["ZWIDTH"] = 41
        variant.image?.mcImage?.settings["ZHEIGHT"] = 21
        XCTAssertNil(variant.luminanceData)
        variant.activeLayerIndex = variant.layers.count - 1
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        XCTAssertEqual(layer.maskSize, CGSize(width: 41, height: 21))
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 1, count: 861))
        let bytes = try Data(contentsOf: file)
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        XCTAssertNil(layer.maskUUID)
        XCTAssertNil(layer.mask)
        XCTAssertTrue(try LayerMaskEditor.apply(.invert, to: layer, in: variant))
        XCTAssertEqual(layer.maskSize, CGSize(width: 41, height: 21))
        XCTAssertEqual(layer.mask, Array(repeating: 1, count: 861))
        XCTAssertEqual(try NativeMaskArchive(data: Data(contentsOf: file)).masks.count, 2)
        XCTAssertNotEqual(try Data(contentsOf: file), bytes)
    }

    func testDrawingInversionComplementsStoredGray8AndNoOpFillPreservesRedo() throws {
        layer.setMask(Array(repeating: 0.5, count: 64), width: 8, height: 8)
        variant.activeLayerIndex = variant.layers.count - 1
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try LayerMaskEditor.apply(.invert, to: layer, in: variant))
        XCTAssertEqual(layer.mask, Array(repeating: Float(127) / 255, count: 64))
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        XCTAssertTrue(COUndoRedoManager.shared.canRedo)
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertTrue(COUndoRedoManager.shared.canRedo)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.activeLayer?.mask, Array(repeating: 0, count: 64))
    }

    func testFailedMaskCommandRestoresGeometryPixelsUUIDSQLAndRedo() throws {
        let golden = NativeParametricDocumentFixture.goldens[1]
        let parameters = try installOriginalGradient(golden)
        XCTAssertTrue(try LayerMaskEditor.apply(.invert, to: layer, in: variant))
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        let bytes = try Data(contentsOf: file)
        let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        let dirty = variant.isModified
        try rejectWrites()
        for operation in [LayerMaskEditor.Operation.invert, .clear] {
            XCTAssertFalse(try LayerMaskEditor.apply(operation, to: layer, in: variant))
            layer = try XCTUnwrap(variant.activeLayer)
            try assertGradientState(layer, id: NativeParametricDocumentFixture.id, parameters: parameters)
            XCTAssertEqual(variant.isModified, dirty)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantLayerRows()).isEqual(to: rows))
            XCTAssertTrue(COUndoRedoManager.shared.canRedo)
            try assertNoGradientStagingFiles()
        }
    }

    func testMaskCommandsRejectUnsupportedFillStaleLayerReadOnlyAndOpaqueMasks() throws {
        _ = try installOriginalGradient(NativeParametricDocumentFixture.goldens[0])
        let bytes = try Data(contentsOf: file)
        XCTAssertFalse(LayerMaskEditor.supports(.fill, layer: layer, variant: variant))
        XCTAssertThrowsError(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        let stale = LayerBase(uuid: layer.id, name: layer.name, context: nil)
        XCTAssertThrowsError(try LayerMaskEditor.apply(.clear, to: stale, in: variant))
        variant.isReadOnly = true
        XCTAssertThrowsError(try LayerMaskEditor.apply(.invert, to: layer, in: variant))
        variant.isReadOnly = false
        for type in [LayerBase.LayerType.background, .clone, .heal] {
            layer.type = type
            XCTAssertThrowsError(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        }
        layer.type = .adjustment
        layer.setMask(nil, width: 0, height: 0)
        XCTAssertThrowsError(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testAllocatedZeroDrawingFillCanonicalizesThenFillsAndUndoRestoresOriginalAllocation() throws {
        try installAllocatedZeroDrawing()
        try markVariantClean()
        let sourceID = try XCTUnwrap(layer.maskUUID)
        let source = try Data(contentsOf: file)
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        let firstID = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(firstID, sourceID)
        XCTAssertTrue(variant.isModified)
        XCTAssertEqual(try images().first?.primaryVariant?.isModified, true)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 4096))
        XCTAssertEqual(try NativeMaskArchive(data: Data(contentsOf: file)).drawingAllocation(for: UUID(uuidString: firstID)!), .empty)
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 1, count: 4096))
        let bytes = try Data(contentsOf: file)
        COUndoRedoManager.shared.undo(for: variant)
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        XCTAssertEqual(layer.maskUUID, sourceID)
        XCTAssertFalse(variant.isModified)
        XCTAssertEqual(try images().first?.primaryVariant?.isModified, false)
        XCTAssertEqual(try NativeMaskArchive(data: Data(contentsOf: file)).drawingAllocation(for: UUID(uuidString: sourceID)!),
                       .bounds(x: 0, y: 0, width: 64, height: 64))
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 4096))
        XCTAssertNotEqual(try Data(contentsOf: file), source)
        XCTAssertNotEqual(try Data(contentsOf: file), bytes)
    }

    func testAllocationOnlySaveFailureRestoresCleanFlagArchiveSQLAndHistory() throws {
        try installAllocatedZeroDrawing()
        try markVariantClean()
        let id = layer.maskUUID, bytes = try Data(contentsOf: file)
        try rejectWrites()
        XCTAssertFalse(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        XCTAssertFalse(variant.isModified)
        XCTAssertEqual(try images().first?.primaryVariant?.isModified, false)
        XCTAssertEqual(variant.activeLayer?.maskUUID, id)
        XCTAssertEqual(try savedLayer().maskUUID, id)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        XCTAssertFalse(COUndoRedoManager.shared.canRedo)
    }

    func testCleanCanonicalMaskNoOpPreservesDirtyFlagHistoryAndRedo() throws {
        variant.activeLayerIndex = variant.layers.count - 1
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        try markVariantClean()
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertFalse(variant.isModified)
        XCTAssertEqual(try images().first?.primaryVariant?.isModified, false)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        XCTAssertFalse(variant.isModified)
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertFalse(variant.isModified)
        XCTAssertTrue(COUndoRedoManager.shared.canRedo)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertTrue(variant.isModified)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 1, count: 64))
    }

    private func markVariantClean() throws {
        try DataCoreManager.shared.execute(query: "UPDATE ZVARIANT SET ZISMODIFIED=0 WHERE ZVARIANTUUID='variant';")
        variant.isModified = false
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    func testClearAllocatedZeroDrawingDropsAllocationBeforeNextFill() throws {
        try installAllocatedZeroDrawing()
        let id = layer.maskUUID
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertNotEqual(layer.maskUUID, id)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 4096))
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 1, count: 4096))
    }

    func testRasterizeOriginalGradientsPublishesTiledDrawingAndRestoresEditableHandlesOnUndo() throws {
        for golden in NativeParametricDocumentFixture.goldens.prefix(2) {
            let parameters = try installOriginalGradient(golden)
            let expected = try parameters.rasterized(width: golden.width, height: golden.height)
            let sourceID = try XCTUnwrap(layer.maskUUID)
            XCTAssertTrue(LayerMaskEditor.supports(.rasterize, layer: layer, variant: variant))
            XCTAssertTrue(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
            let newID = try XCTUnwrap(layer.maskUUID)
            XCTAssertNotEqual(newID, sourceID)
            XCTAssertNil(layer.nativeProceduralParameters)
            XCTAssertNil(layer.linearGradient)
            XCTAssertNil(layer.radialGradient)
            XCTAssertEqual(layer.mask, expected.pixels.map { Float($0) / 255 })
            XCTAssertTrue(LayerMaskEditor.supports(.fill, layer: layer, variant: variant))
            XCTAssertEqual(try savedLayer().maskUUID, newID)
            XCTAssertEqual(try savedLayer().mask, layer.mask)
            let bytes = try Data(contentsOf: file), archive = try NativeMaskArchive(data: bytes)
            XCTAssertEqual(try archive.proceduralParameters(for: UUID(uuidString: sourceID)!), parameters)
            XCTAssertNil(try archive.proceduralParameters(for: UUID(uuidString: newID)!))
            COUndoRedoManager.shared.undo(for: variant)
            layer = try XCTUnwrap(variant.activeLayer)
            try assertGradientState(layer, id: sourceID, parameters: parameters)
            XCTAssertFalse(LayerMaskEditor.supports(.fill, layer: layer, variant: variant))
            COUndoRedoManager.shared.redo(for: variant)
            layer = try XCTUnwrap(variant.activeLayer)
            XCTAssertEqual(layer.maskUUID, newID)
            XCTAssertNil(layer.nativeProceduralParameters)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            try reopenGradientDocument()
            XCTAssertEqual(layer.maskUUID, newID)
            XCTAssertNil(layer.nativeProceduralParameters)
            XCTAssertEqual(layer.mask, expected.pixels.map { Float($0) / 255 })
        }
    }

    func testRasterizeAllZeroProceduralRootChangesTypeAndDirtyFlagWithoutChangingPixels() throws {
        let id = UUID(), parameters = NativeMaskArchive.ProceduralParameters(kind: .constant, data: gradientFloats([0]))
        let archive = try NativeMaskArchive.proceduralMasks([.init(id: id, width: 8, height: 8, parameters: parameters)])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try archive.serialized().write(to: file)
        layer.maskUUID = id.uuidString
        try GradientMaskGeometry.hydrate(layer, parameters: parameters)
        variant.activeLayerIndex = variant.layers.count - 1
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        try markVariantClean()
        XCTAssertTrue(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        XCTAssertNotEqual(layer.maskUUID, id.uuidString)
        XCTAssertTrue(variant.isModified)
        XCTAssertEqual(layer.mask, Array(repeating: 0, count: 64))
        XCTAssertNil(try savedLayer().nativeProceduralParameters)
        XCTAssertEqual(try images().first?.primaryVariant?.isModified, true)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.maskUUID, id.uuidString)
        XCTAssertEqual(variant.activeLayer?.nativeProceduralParameters, parameters)
        XCTAssertFalse(variant.isModified)
    }

    func testRasterizeDrawingPreservesAllocatedZeroRootAndRedoRatherThanCanonicalizingIt() throws {
        try installAllocatedZeroDrawing()
        try markVariantClean()
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        XCTAssertTrue(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertFalse(variant.isModified)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        let fillID = layer.maskUUID
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        XCTAssertTrue(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertTrue(COUndoRedoManager.shared.canRedo)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.activeLayer?.maskUUID, fillID)
        XCTAssertEqual(try savedLayer().mask, Array(repeating: 0, count: 4096))
    }

    func testFailedRasterizationRestoresProceduralMaskSQLAssetAndCleanState() throws {
        let parameters = try installOriginalGradient(NativeParametricDocumentFixture.goldens[0])
        try markVariantClean()
        let bytes = try Data(contentsOf: file), id = try XCTUnwrap(layer.maskUUID)
        let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        try rejectWrites()
        XCTAssertFalse(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        layer = try XCTUnwrap(variant.activeLayer)
        try assertGradientState(layer, id: id, parameters: parameters)
        XCTAssertFalse(variant.isModified)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantLayerRows()).isEqual(to: rows))
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        try assertNoGradientStagingFiles()
    }

    func testRasterizeReconcilesDrawingPixelsStillBoundToSamePixelProceduralRoot() throws {
        let golden = NativeParametricDocumentFixture.goldens[0]
        _ = try installOriginalGradient(golden)
        let id = layer.maskUUID
        layer.setMask(golden.samples, width: golden.width, height: golden.height)
        XCTAssertNil(layer.nativeProceduralParameters)
        XCTAssertTrue(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        XCTAssertNotEqual(layer.maskUUID, id)
        XCTAssertNil(try savedLayer().nativeProceduralParameters)
        XCTAssertEqual(try savedLayer().mask, golden.samples)
    }

    func testOriginalEngineReadsRasterizedDrawingByActualPersistedSQLUUIDAmongRetainedRoots() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_MASK_OPERATIONS_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_MASK_OPERATIONS_REFERENCE for native persisted Rasterize verification")
        }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        for golden in NativeParametricDocumentFixture.goldens.prefix(2) {
            let parameters = try installOriginalGradient(golden)
            let expected = try parameters.rasterized(width: golden.width, height: golden.height)
            XCTAssertTrue(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
            let row = try DataCoreManager.shared.reader().fetchVariantLayerRows().first {
                ($0["Z_PK"] as? Int).map(Int64.init) == layer.databaseRowID
            }
            let id = try XCTUnwrap(row?["ZMASKUUID"] as? String)
            XCTAssertEqual(id, layer.maskUUID)
            let bytes = try Data(contentsOf: file)
            XCTAssertEqual(try NativeMaskArchive(data: bytes).masks.count, 2)
            let name = UUID().uuidString
            let output = root.appendingPathComponent(name + ".comask"), pixels = root.appendingPathComponent(name + ".gray8")
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            // Native CopyLocked reads the selected SAVED drawing while ignoring
            // the retained procedural root belonging to Undo/other variants.
            process.arguments = [library, "rasterize", file.path, output.path, pixels.path, "uuid=\(id)"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
            XCTAssertEqual(Array(try Data(contentsOf: pixels)), expected.pixels)
            let native = try NativeMaskArchive(data: Data(contentsOf: output))
            XCTAssertEqual(native.masks.map(\.id), [UUID(uuidString: id)!])
            XCTAssertNil(try native.proceduralParameters(for: UUID(uuidString: id)!))
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }

    func testRasterizeRefusesWrongReadOnlyOpaqueAndPreviewOwnedTargetsWithoutPublishing() throws {
        let golden = NativeParametricDocumentFixture.goldens[0]
        _ = try installOriginalGradient(golden)
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let stale = LayerBase(uuid: layer.id, name: layer.name, context: nil)
        XCTAssertThrowsError(try LayerMaskEditor.apply(.rasterize, to: stale, in: variant))
        variant.isReadOnly = true
        XCTAssertThrowsError(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        variant.isReadOnly = false
        variant.isAlive = false
        XCTAssertThrowsError(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        variant.isAlive = true
        let owner = UUID()
        XCTAssertTrue(layer.setMaskPreview(golden.samples, width: golden.width, height: golden.height, owner: owner))
        XCTAssertThrowsError(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        layer.clearMaskPreview(owner: owner)
        layer.maskLoadingError = "Unsupported native composite semantics"
        XCTAssertThrowsError(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        layer.maskLoadingError = nil
        for type in [LayerBase.LayerType.background, .clone, .heal] {
            layer.type = type
            XCTAssertThrowsError(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        }
        layer.type = .adjustment
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testMetadataOnlyClearAndRasterizePublishCleanNameWithDurableUndoRedoAndDirtyFlag() throws {
        for operation in [LayerMaskEditor.Operation.clear, .rasterize] {
            let name = Data(#"{"MaskGenerator":"AISubject","SkinOptions":{"mode":3},"Keep":{"label":"original"}}"#.utf8)
            try installDrawingMetadata(name)
            let sourceID = try XCTUnwrap(layer.maskUUID), displayName = layer.name
            let rowID = layer.databaseRowID
            XCTAssertTrue(try LayerMaskEditor.apply(operation, to: layer, in: variant))
            let newID = try XCTUnwrap(layer.maskUUID)
            XCTAssertNotEqual(newID, sourceID)
            XCTAssertEqual(layer.databaseRowID, rowID)
            XCTAssertEqual(layer.name, displayName)
            XCTAssertEqual(try savedLayer().name, displayName)
            XCTAssertEqual(layer.mask, Array(repeating: 0, count: 64))
            XCTAssertTrue(variant.isModified)
            XCTAssertEqual(try images().first?.primaryVariant?.isModified, true)
            let bytes = try Data(contentsOf: file), archive = try NativeMaskArchive(data: bytes)
            XCTAssertEqual(try archive.nameData(for: UUID(uuidString: sourceID)!), name)
            let cleaned = try archive.nameData(for: UUID(uuidString: newID)!)
            let dictionary = try XCTUnwrap(JSONSerialization.jsonObject(with: cleaned) as? [String: Any])
            XCTAssertNil(dictionary["MaskGenerator"])
            XCTAssertNil(dictionary["SkinOptions"])
            XCTAssertEqual(dictionary["Keep"] as? [String: String], ["label": "original"])
            XCTAssertTrue(try LayerMaskEditor.apply(operation, to: layer, in: variant))
            XCTAssertEqual(layer.maskUUID, newID)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            COUndoRedoManager.shared.undo(for: variant)
            layer = try XCTUnwrap(variant.activeLayer)
            XCTAssertEqual(layer.maskUUID, sourceID)
            XCTAssertFalse(variant.isModified)
            XCTAssertEqual(try savedLayer().maskUUID, sourceID)
            COUndoRedoManager.shared.redo(for: variant)
            layer = try XCTUnwrap(variant.activeLayer)
            XCTAssertEqual(layer.maskUUID, newID)
            XCTAssertTrue(variant.isModified)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            try reopenGradientDocument()
            XCTAssertEqual(layer.maskUUID, newID)
            XCTAssertEqual(try NativeMaskArchive(data: Data(contentsOf: file)).nameData(for: UUID(uuidString: newID)!), cleaned)
        }
    }

    func testMetadataOnlyRasterizePreservesAllocatedZeroDrawingBeforeFillAndHistory() throws {
        try installAllocatedZeroDrawing()
        let name = Data(#"{"MaskGenerator":"AISkin","SkinOptions":{},"Keep":true}"#.utf8)
        try setFixtureNameAndReopen(name)
        let sourceID = try XCTUnwrap(layer.maskUUID)
        XCTAssertTrue(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        let cleanID = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(cleanID, sourceID)
        let archive = try NativeMaskArchive(data: Data(contentsOf: file))
        XCTAssertEqual(try archive.drawingAllocation(for: UUID(uuidString: cleanID)!), .bounds(x: 0, y: 0, width: 64, height: 64))
        XCTAssertEqual(try archive.nameData(for: UUID(uuidString: sourceID)!), name)
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        XCTAssertEqual(layer.mask, Array(repeating: 0, count: 4096))
        XCTAssertTrue(try LayerMaskEditor.apply(.fill, to: layer, in: variant))
        XCTAssertEqual(layer.mask, Array(repeating: 1, count: 4096))
        COUndoRedoManager.shared.undo(for: variant)
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        XCTAssertEqual(layer.maskUUID, cleanID)
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        XCTAssertEqual(layer.maskUUID, sourceID)
        XCTAssertFalse(variant.isModified)
        XCTAssertEqual(try savedLayer().maskUUID, sourceID)
    }

    func testAISelectOpaqueNamesAndNonCleanupCommandsPreserveExactMetadata() throws {
        for name in [Data(#"{ "MaskGenerator":"AISelect", "SkinOptions":7, "Keep":true }"#.utf8), Data([0, 255, 7])] {
            for operation in [LayerMaskEditor.Operation.clear, .rasterize] {
                try installDrawingMetadata(name)
                let bytes = try Data(contentsOf: file), id = layer.maskUUID
                XCTAssertTrue(try LayerMaskEditor.apply(operation, to: layer, in: variant))
                XCTAssertEqual(layer.maskUUID, id)
                XCTAssertEqual(try Data(contentsOf: file), bytes)
                XCTAssertFalse(variant.isModified)
                XCTAssertFalse(COUndoRedoManager.shared.canUndo)
            }
        }
        let name = Data(#"{"MaskGenerator":"AISubject","SkinOptions":{}}"#.utf8)
        for operation in [LayerMaskEditor.Operation.invert, .fill] {
            try installDrawingMetadata(name)
            XCTAssertTrue(try LayerMaskEditor.apply(operation, to: layer, in: variant))
            XCTAssertEqual(try NativeMaskArchive(data: Data(contentsOf: file)).nameData(for: UUID(uuidString: layer.maskUUID!)!), name)
        }
    }

    func testFailedMetadataOnlyPublicationRestoresNameSQLCleanFlagAndHistory() throws {
        let name = Data(#"{"MaskGenerator":"AIBackground","Keep":"never lose this"}"#.utf8)
        try installDrawingMetadata(name)
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        try rejectWrites()
        XCTAssertFalse(try LayerMaskEditor.apply(.rasterize, to: layer, in: variant))
        XCTAssertEqual(variant.activeLayer?.maskUUID, id)
        XCTAssertFalse(variant.isModified)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try savedLayer().maskUUID, id)
        XCTAssertTrue(NSArray(array: try DataCoreManager.shared.reader().fetchVariantLayerRows()).isEqual(to: rows))
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        try assertNoGradientStagingFiles()
    }

    func testOtherVariantSharingMaskKeepsOriginalAIMetadataAfterCleanup() throws {
        let name = Data(#"{"MaskGenerator":"AISubject","SkinOptions":{},"Keep":17}"#.utf8)
        try installDrawingMetadata(name)
        let sourceID = try XCTUnwrap(layer.maskUUID)
        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "other", imagePK: imageID)
        try DataCoreManager.shared.execute(query: "INSERT INTO ZVARIANTLAYER (Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZENABLED,ZOPACITY) SELECT 23,Z_PK,0,'\(sourceID)',1,100 FROM ZVARIANT WHERE ZVARIANTUUID='other';")
        XCTAssertTrue(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertNotEqual(layer.maskUUID, sourceID)
        let other = try XCTUnwrap(try images().first?.variants.first { $0.variantUUID == "other" })
        XCTAssertEqual(other.layers.last?.maskUUID, sourceID)
        XCTAssertEqual(try NativeMaskArchive(data: Data(contentsOf: file)).nameData(for: UUID(uuidString: sourceID)!), name)
    }

    func testUnserializableAIMetadataRefusesPublicationAndPreservesOriginalAndRedo() throws {
        let name = Data(#"{"MaskGenerator":"AISubject","SkinOptions":-1e400}"#.utf8)
        try installDrawingMetadata(name)
        XCTAssertTrue(try LayerMaskEditor.apply(.invert, to: layer, in: variant))
        COUndoRedoManager.shared.undo(for: variant)
        layer = try XCTUnwrap(variant.activeLayer)
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        XCTAssertFalse(try LayerMaskEditor.apply(.clear, to: layer, in: variant))
        XCTAssertEqual(variant.activeLayer?.maskUUID, id)
        XCTAssertFalse(variant.isModified)
        XCTAssertTrue(COUndoRedoManager.shared.canRedo)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try savedLayer().maskUUID, id)
        try assertNoGradientStagingFiles()
    }

    private func installDrawingMetadata(_ data: Data) throws {
        layer.setMask(Array(repeating: 0, count: 64), width: 8, height: 8)
        variant.activeLayerIndex = variant.layers.count - 1
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        try setFixtureNameAndReopen(data)
    }

    private func setFixtureNameAndReopen(_ data: Data) throws {
        // Fixture setup only: mutation happens BEFORE history is seeded. The
        // application itself must always copy an owned root before changing Name.
        let id = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        let source = try NativeMaskArchive(data: Data(contentsOf: file))
        try source.settingNameData(data, for: id).serialized().write(to: file)
        try reopenGradientDocument()
        try markVariantClean()
    }

    private func installAllocatedZeroDrawing() throws {
        // Same native-verified synthetic zero-block fixture as the pixel oracle.
        let bytes = Data(base64Encoded: "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8YAQAAAEAAAABAAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAMJAAD+C/5CY/5DVgNCbGsAIgD/A0hkcgAi/xABAAAAAAAAAAAAAAAAAAAA/hn//wNJZHgAIv8CQgD+CwNkYXQAAEFCAQB/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39+/kFL/kF+/kZN")!
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: file)
        layer.setMask(Array(repeating: 0, count: 4096), width: 64, height: 64)
        layer.maskUUID = NativeParametricDocumentFixture.id
        variant.activeLayerIndex = variant.layers.count - 1
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try reopenGradientDocument()
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    private func installOriginalGradient(_ golden: NativeParametricDocumentFixture.Golden) throws
        -> NativeMaskArchive.ProceduralParameters {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try golden.archive.write(to: file)
        layer.setMask(golden.samples, width: golden.width, height: golden.height)
        layer.maskUUID = NativeParametricDocumentFixture.id
        let id = try XCTUnwrap(UUID(uuidString: NativeParametricDocumentFixture.id))
        let parameters = try XCTUnwrap(NativeMaskArchive(data: golden.archive).proceduralParameters(for: id))
        try GradientMaskGeometry.hydrate(layer, parameters: parameters)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        try reopenGradientDocument()
        COUndoRedoManager.shared.clearHistory(for: variant)
        try assertGradientState(layer, id: NativeParametricDocumentFixture.id, parameters: parameters, pixels: golden.pixels)
        return parameters
    }

    private func reopenGradientDocument() throws {
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        variant.activeLayerIndex = variant.layers.count - 1
        layer = try XCTUnwrap(variant.activeLayer)
    }

    private func assertGradientState(_ target: LayerBase, id: String,
                                     parameters: NativeMaskArchive.ProceduralParameters, pixels: [UInt8]? = nil,
                                     file source: StaticString = #filePath, line: UInt = #line) throws {
        let size = GradientMaskGeometry.Dimensions(width: 17, height: 13)
        let expected = try pixels ?? parameters.raster(width: 17, height: 13).pixels
        XCTAssertEqual(target.maskUUID, id, file: source, line: line)
        XCTAssertNil(target.maskLoadingError, file: source, line: line)
        XCTAssertEqual(target.nativeProceduralParameters, parameters, file: source, line: line)
        XCTAssertEqual(target.maskSize, CGSize(width: 17, height: 13), file: source, line: line)
        XCTAssertEqual(target.mask, expected.map { Float($0) / 255 }, file: source, line: line)
        if parameters.kind == .linear {
            XCTAssertEqual(target.linearGradient, try GradientMaskGeometry.linear(parameters, dimensions: size), file: source, line: line)
            XCTAssertNil(target.radialGradient, file: source, line: line)
        } else {
            XCTAssertEqual(target.radialGradient, try GradientMaskGeometry.radial(parameters, dimensions: size), file: source, line: line)
            XCTAssertNil(target.linearGradient, file: source, line: line)
        }
        let archive = try NativeMaskArchive(data: Data(contentsOf: file))
        let uuid = try XCTUnwrap(UUID(uuidString: id), file: source, line: line)
        XCTAssertEqual(try archive.proceduralParameters(for: uuid), parameters, file: source, line: line)
        XCTAssertEqual(try archive.raster(for: uuid).pixels, expected, file: source, line: line)
    }

    private func assertNoGradientStagingFiles(file source: StaticString = #filePath, line: UInt = #line) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        XCTAssertEqual(names.filter { $0.hasSuffix(".stage") }, [], file: source, line: line)
    }

    private func gradientFloats(_ values: [Float]) -> Data { gradientWords(values.map(\.bitPattern)) }

    private func gradientWords(_ values: [UInt32]) -> Data {
        Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
    }

    func testLayerSelectPointRoundTripsThroughZVariantLayer() throws {
        // The measured ZLAYERSELECTPOINT form from the real Sarah document's
        // Dodge layers: two doubles, semicolon-separated, six decimals.
        layer.layerSelectPoint = CGPoint(x: 4512.303223, y: 2191.478760)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))

        let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        let rowID = Int(layer.databaseRowID ?? -1)
        let rawValue = rows.first { ($0["Z_PK"] as? Int) == rowID }?["ZLAYERSELECTPOINT"] as? String
        XCTAssertEqual(rawValue, "4512.303223;2191.478760")

        layer.layerSelectPoint = nil
        let reloaded = try XCTUnwrap(savedLayer())
        XCTAssertEqual(reloaded.layerSelectPoint?.x ?? 0, 4512.303223, accuracy: 0.000001)
        XCTAssertEqual(reloaded.layerSelectPoint?.y ?? 0, 2191.478760, accuracy: 0.000001)

        // Clearing the point persists NULL.
        reloaded.layerSelectPoint = nil
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let cleared = try XCTUnwrap(savedLayer())
        XCTAssertNil(cleared.layerSelectPoint)
        let clearedRows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        let clearedID = Int(cleared.databaseRowID ?? -1)
        let clearedValue = clearedRows.first { ($0["Z_PK"] as? Int) == clearedID }?["ZLAYERSELECTPOINT"] as? String
        XCTAssertNil(clearedValue)
    }

    func testParseSelectPointRejectsMalformedValues() {
        XCTAssertEqual(DatabaseImageLoader.parseSelectPoint("4512.303223;2191.478760"),
                       CGPoint(x: 4512.303223, y: 2191.478760))
        XCTAssertNil(DatabaseImageLoader.parseSelectPoint(nil))
        XCTAssertNil(DatabaseImageLoader.parseSelectPoint(""))
        XCTAssertNil(DatabaseImageLoader.parseSelectPoint("4512.303223"))
        XCTAssertNil(DatabaseImageLoader.parseSelectPoint("4512.303223;abc"))
        XCTAssertNil(DatabaseImageLoader.parseSelectPoint("1;2;3"))
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil)
    }
    private func savedLayer() throws -> LayerBase {
        try XCTUnwrap(try images().first?.primaryVariant?.layers.last)
    }
    private func rejectWrites() throws {
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER reject_mask_write BEFORE UPDATE OF ZISMODIFIED ON ZVARIANT BEGIN SELECT RAISE(ABORT,'injected mask SQL failure'); END;")
    }
}
