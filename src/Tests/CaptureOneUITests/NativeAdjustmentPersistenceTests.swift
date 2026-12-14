import DataCore
import ImageCore
import XCTest
@testable import AppCoreShared
@testable import CaptureOneUI

final class NativeAdjustmentPersistenceTests: XCTestCase {
    @MainActor
    func testSessionEIPLocalToolEditAndResetKeepSharedMaskAndDistinctLayers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = root.appendingPathComponent("frame.nef")
        let package = root.appendingPathComponent("frame.eip")
        let sourceCOS = root.appendingPathComponent("source.cos")
        let sourceMask = root.appendingPathComponent("source.comask")
        let databaseURL = root.appendingPathComponent("Session.cosessiondb")
        let uuid = "2CF67A16-D19A-4C88-B758-709D2FC83051"
        let maskID = try XCTUnwrap(UUID(uuidString: "7F3E16D2-4369-42B7-AB40-11096560BECB"))
        let raster = NativeMaskArchive.Raster(width: 8, height: 8, pixels: Array(repeating: 128, count: 64))
        let maskData = try NativeMaskArchive.drawingMasks([.init(id: maskID, raster: raster)]).serialized()
        try maskData.write(to: sourceMask)
        try Data([0]).write(to: raw)
        let original = Data("""
            <IMG><VAR Engine="1300"><E K="UUID" V="\(uuid)"/>
            <DL><E K="UsmRadius" V="0.8"/><E K="ICCProfile" V="CanonEOSR-Generic.icm"/><E K="FilmCurve" V="CanonEOSR-Auto.fcrv"/></DL>
            <AL><E K="Exposure" V="0.25"/><E K="HighlightRecoveryEx" V="5"/></AL>
            <LA><E K="Name" V="Drawing"/><E K="MaskUUID" V="\(maskID.uuidString)"/><E K="Exposure" V="0.125"/><E K="Marker" V="first"/></LA>
            <LA><E K="Name" V="Drawing"/><E K="MaskUUID" V="\(maskID.uuidString)"/><E K="Exposure" V="0.5"/><E K="HighlightRecoveryEx" V="10"/><E K="UsmRadius" V="2"/><E K="Marker" V="second"/></LA>
            </VAR></IMG>
            """.utf8)
        try original.write(to: sourceCOS)
        let packages = EIPManager.shared
        try packages.packToEIP(rawURL: raw, settingsURL: sourceCOS, iccURL: nil, maskURL: sourceMask, outputURL: package)
        let originalPackage = try Data(contentsOf: package)
        let data = DataCoreManager.shared
        let controller = AdjustmentToolController.shared
        defer {
            controller.currentVariant = nil
            AppCommandCenter.shared.notice = nil
            data.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        try data.createDatabase(at: databaseURL, for: 0)
        let writer = data.writer()
        let pk = try writer.registerImportedImage(uuid: "image", path: package.path, fileName: package.lastPathComponent, copyIntoCatalog: false)
        _ = try NativeImageSettings.createVariants(from: NativeImageSettings(data: original), imagePK: pk, writer: writer, reader: data.reader())

        func loadVariant() throws -> VariantBase {
            try XCTUnwrap(DatabaseImageLoader.loadImages(reader: data.reader(), databaseURL: databaseURL, context: nil).first?.primaryVariant)
        }
        func loadCOS() throws -> NativeImageSettings.Variant {
            let bytes = try XCTUnwrap(packages.adjustmentData(at: package, kind: .settings))
            let xml = try XMLDocument(data: bytes, options: [.nodeLoadExternalEntitiesNever])
            let locals = xml.rootElement()?.elements(forName: "VAR").first?.elements(forName: "LA")
            XCTAssertEqual(locals?.map { NativeImageSettings.entries(in: $0)["Marker"] }, ["first", "second"])
            return try XCTUnwrap(NativeImageSettings(data: bytes)?.variants.first)
        }
        let variant = try loadVariant()
        XCTAssertEqual(variant.layers.dropFirst().map { $0.mcLayer?.objectForKey("ZEXPOSURE") as? Double }, [0.5, 0.125])
        variant.activeLayerIndex = 1
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        defer { history.clearHistory(for: variant) }
        controller.currentVariant = variant
        XCTAssertEqual(controller.exposure, 0.5)
        XCTAssertEqual(controller.highlights, 10)

        try data.execute(query: "CREATE TRIGGER reject_local_edit BEFORE UPDATE OF ZEXPOSURE ON ZVARIANTLAYER WHEN NEW.Z_ENT = 23 BEGIN SELECT RAISE(ABORT,'test local failure'); END;")
        controller.exposure = 0.75
        controller.flushPendingAdjustments()
        XCTAssertEqual(controller.exposure, 0.5)
        XCTAssertEqual(try Data(contentsOf: package), originalPackage)
        XCTAssertFalse(history.canUndo)

        try data.execute(query: "DROP TRIGGER reject_local_edit;")
        controller.exposure = 0.75
        controller.highlights = 22
        controller.flushPendingAdjustments()
        let edited = try loadCOS()
        XCTAssertEqual(edited.adjustments["ZEXPOSURE"] as? Double, 0.25)
        XCTAssertEqual(edited.adjustments["ZHIGHLIGHTRECOVERY"] as? Int, 5)
        XCTAssertEqual(edited.locals.map { $0.1["ZEXPOSURE"] as? Double }, [0.125, 0.75])
        XCTAssertEqual(edited.locals.last?.1["ZHIGHLIGHTRECOVERY"] as? Int, 22)
        XCTAssertNil(edited.locals.last?.1["ZUSMAMOUNT"])
        XCTAssertNil(edited.locals.last?.1["ZCNRAMOUNT"])
        XCTAssertEqual(try loadVariant().layers.dropFirst().first?.mcLayer?.objectForKey("ZEXPOSURE") as? Double, 0.75)

        AppCommandCenter.shared.resetTool("Exposure")
        XCTAssertEqual(controller.exposure, 0)
        let reset = try loadCOS()
        XCTAssertEqual(reset.locals.first?.1["ZEXPOSURE"] as? Double, 0.125)
        XCTAssertNil(reset.locals.last?.1["ZEXPOSURE"])
        XCTAssertEqual(reset.locals.last?.1["ZHIGHLIGHTRECOVERY"] as? Int, 22)
        history.undo(for: variant)
        XCTAssertEqual(controller.exposure, 0.75)
        history.undo(for: variant)
        XCTAssertEqual(controller.exposure, 0.5)
        XCTAssertEqual(try loadCOS().locals.last?.1["ZEXPOSURE"] as? Double, 0.5)
        history.redo(for: variant)
        history.redo(for: variant)
        XCTAssertNil(try loadCOS().locals.last?.1["ZEXPOSURE"])
        controller.exposure = 0.25
        AppCommandCenter.shared.undo()
        XCTAssertEqual(controller.exposure, 0)
        XCTAssertNil(try loadCOS().locals.last?.1["ZEXPOSURE"])
        AppCommandCenter.shared.resetTool("Sharpening")
        XCTAssertEqual(controller.sharpRadius, 0.8)
        XCTAssertEqual(try loadCOS().locals.last?.1["ZUSMRADIUS"] as? Double, 0.8)
        XCTAssertEqual(try packages.adjustmentData(at: package, kind: .mask), maskData)

        controller.currentVariant = nil
        data.closeDatabase()
        try data.openDatabase(at: databaseURL)
        let reopened = try loadVariant()
        XCTAssertNil(reopened.layers.dropFirst().first?.mcLayer?.objectForKey("ZEXPOSURE"))
        XCTAssertEqual(reopened.layers.dropFirst().first?.mcLayer?.objectForKey("ZHIGHLIGHTRECOVERY") as? Double, 22)
        XCTAssertEqual(reopened.layers.dropFirst().map(\.maskUUID), [maskID.uuidString, maskID.uuidString])

        controller.currentVariant = reopened
        XCTAssertEqual(controller.iccProfile, "CanonEOSR-Generic.icm")
        XCTAssertEqual(controller.toneCurve, "Auto")
        XCTAssertEqual(controller.toProcessSettings().toneCurveID, "CanonEOSR-Auto.fcrv")
        controller.iccProfile = "CanonEOSR-ProStandard.icm"
        controller.toneCurve = "Linear Response"
        controller.flushPendingAdjustments()
        let changed = try loadCOS()
        XCTAssertEqual(changed.adjustments["ZICCPROFILE"] as? String, "CanonEOSR-ProStandard.icm")
        XCTAssertEqual(changed.adjustments["ZFILMCURVE"] as? String, "CanonEOSR-Linear Response.fcrv")
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: try loadVariant()).toneCurveID,
                       "CanonEOSR-Linear Response.fcrv")
        history.undo(for: reopened)
        XCTAssertEqual(controller.toneCurve, "Auto")
        XCTAssertNil(try loadCOS().adjustments["ZFILMCURVE"])
        XCTAssertNil(try loadCOS().adjustments["ZICCPROFILE"])
        XCTAssertEqual(try packages.adjustmentData(at: package, kind: .mask), maskData)

        // Split tones remain a variant adjustment even with a local layer selected.
        reopened.activeLayerIndex = 1
        controller.refreshToolValues()
        controller.blackAndWhiteEnabled = true
        controller.bwRed = 22
        controller.bwSplitToneHighlightHue = 37
        controller.bwSplitToneHighlightSaturation = 8
        controller.bwSplitToneShadowHue = 241
        controller.bwSplitToneShadowSaturation = 8
        controller.flushPendingAdjustments()
        let tones = try loadCOS()
        XCTAssertEqual(tones.adjustments["ZBWLIGHTTONEHUE"] as? Int, 37)
        XCTAssertEqual(tones.adjustments["ZBWDARKTONEHUE"] as? Int, 241)
        XCTAssertNil(tones.locals.last?.1["ZBWDARKTONEHUE"])
        let reloaded = VariantProcessSettingsBuilder.makeSettings(for: try loadVariant()).blackAndWhite
        XCTAssertTrue(reloaded.enabled)
        XCTAssertEqual(reloaded.splitToneShadowSaturation, 8)
        XCTAssertEqual(reloaded.splitToneHighlightSaturation, 8)
        AppCommandCenter.shared.resetTool("BlackAndWhite")
        XCTAssertFalse(controller.blackAndWhiteEnabled)
        XCTAssertEqual(controller.bwSplitToneShadowHue, 0)
        XCTAssertEqual(controller.bwRed, 0)
        XCTAssertEqual(controller.highlights, 22)
        XCTAssertNil(try loadCOS().adjustments["ZBWDARKTONEHUE"])
        history.undo(for: reopened)
        XCTAssertEqual(controller.bwSplitToneShadowHue, 241)
        XCTAssertEqual(try loadCOS().adjustments["ZBWLIGHTTONEHUE"] as? Int, 37)
        history.redo(for: reopened)
        XCTAssertNil(try loadCOS().adjustments["ZBWLIGHTTONEHUE"])
        XCTAssertEqual(try loadCOS().adjustments["ZEXPOSURE"] as? Double, 0.25)
        XCTAssertEqual(try packages.adjustmentData(at: package, kind: .mask), maskData)
    }

    func testAscendingLegacyCOSPreservesDuplicateLayerEntriesWhenWritingNativeOrder() throws {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/layer-order.CR3", context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        variant.mcVariant = MCVariant(dictionary: [:])
        let maskID = UUID().uuidString
        let names = ["Bottom", "Drawing", "Drawing"]
        var slots: [Int64: EIPVariantExport.LocalSlot] = [:]
        for (index, name) in names.enumerated() {
            let rowID = Int64(index + 1)
            let layer = LayerBase(uuid: UUID().uuidString, name: name, type: .adjustment, context: nil)
            layer.maskUUID = maskID
            variant.savedLocalAdjustments[layer.id] = .init(rowID: rowID, fields: [:])
            slots[rowID] = .init(index: index, name: name, maskID: maskID)
            variant.layers.append(layer)
        }
        let entries = names.enumerated().map { index, name in
            """
            <LA><E K="Name" V="\(name)"/><E K="MaskUUID" V="\(maskID)"/><E K="Marker" V="\(index)"/></LA>
            """
        }.joined()
        let prior = Data("<IMG><VAR><E K=\"UUID\" V=\"\(variant.variantUUID)\"/>\(entries)</VAR></IMG>".utf8)
        let snapshot = try XCTUnwrap(EIPVariantExport(variant: variant, localSlots: slots))
        let xml = try XMLDocument(data: snapshot.settingsData(prior: prior, preservingOtherVariants: true))
        let locals = try XCTUnwrap(xml.rootElement()?.elements(forName: "VAR").first?.elements(forName: "LA"))
        XCTAssertEqual(locals.map { NativeImageSettings.entries(in: $0)["Marker"] }, ["2", "1", "0"])
    }

    @MainActor
    func testSessionToolEditResetAndHistoryPreserveNativeStyleOwnership() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = root.appendingPathComponent("CaptureOne/Settings153")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let raw = root.appendingPathComponent("frame.nef")
        try Data([0]).write(to: raw)
        let working = root.appendingPathComponent("CaptureOne/Settings1674/frame.nef.cos")
        let databaseURL = root.appendingPathComponent("Session.cosessiondb")
        let oldCOS = legacy.appendingPathComponent("frame.nef.cos")
        let uuid = "2CF67A16-D19A-4C88-B758-709D2FC83051"
        let original = Data("""
            <IMG><VAR Engine="1300"><E K="UUID" V="\(uuid)"/>
            <DL><E K="Exposure" V="0.25"/></DL>
            <AL><E K="Exposure" V="1.25"/></AL>
            <SL><E K="UUID" V="9851E8AA-1C3F-4F29-AA74-50BE1C81BFD4"/><E K="Exposure" V="0.8"/><E K="Contrast" V="18"/></SL>
            <SL><E K="UUID" V="2C3CADE4-E492-4112-8D5C-3BBAF04573C2"/><E K="Exposure" V="0.9"/><E K="Saturation" V="27"/></SL>
            </VAR></IMG>
            """.utf8)
        try original.write(to: oldCOS)
        let data = DataCoreManager.shared
        let controller = AdjustmentToolController.shared
        defer {
            controller.currentVariant = nil
            AppCommandCenter.shared.notice = nil
            data.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        try data.createDatabase(at: databaseURL, for: 0)
        let writer = data.writer()
        let pk = try writer.registerImportedImage(uuid: "image", path: raw.path, fileName: raw.lastPathComponent, copyIntoCatalog: false)
        _ = try NativeImageSettings.createVariants(from: NativeImageSettings(data: original), imagePK: pk, writer: writer, reader: data.reader())
        func loadVariant() throws -> VariantBase {
            try XCTUnwrap(DatabaseImageLoader.loadImages(reader: data.reader(), databaseURL: databaseURL, context: nil).first?.primaryVariant)
        }
        func loadCOS() throws -> NativeImageSettings.Variant {
            try XCTUnwrap(NativeImageSettings(data: Data(contentsOf: working))?.variants.first)
        }
        let variant = try loadVariant()
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        defer { history.clearHistory(for: variant) }
        controller.currentVariant = variant
        XCTAssertEqual(controller.exposure, 0.9)
        XCTAssertEqual(controller.contrast, 18)

        try data.execute(query: "CREATE TRIGGER reject_style_edit BEFORE UPDATE OF ZEXPOSURE ON ZVARIANTLAYER WHEN NEW.Z_ENT = 19 BEGIN SELECT RAISE(ABORT,'test adjustment failure'); END;")
        controller.exposure = 1.5
        controller.flushPendingAdjustments()
        XCTAssertEqual(controller.exposure, 0.9)
        XCTAssertFalse(FileManager.default.fileExists(atPath: working.path))
        XCTAssertEqual(try Data(contentsOf: oldCOS), original)
        XCTAssertFalse(history.canUndo)

        try data.execute(query: "DROP TRIGGER reject_style_edit;")
        controller.exposure = 1.5
        controller.flushPendingAdjustments()
        XCTAssertEqual(try loadVariant().mcVariant?.objectForKey("ZEXPOSURE") as? Double, 1.5)
        let edited = try loadCOS()
        XCTAssertEqual(edited.adjustments["ZEXPOSURE"] as? Double, 1.25)
        XCTAssertEqual(edited.styles.first?["ZEXPOSURE"] as? Double, 0.8)
        XCTAssertEqual(edited.styles.last?["ZEXPOSURE"] as? Double, 1.5)
        XCTAssertEqual(edited.styles.last?["ZSTYLEMODIFIED"] as? Int, 1)

        AppCommandCenter.shared.resetTool("Exposure")
        XCTAssertEqual(controller.exposure, 0.25)
        XCTAssertEqual(try loadVariant().mcVariant?.objectForKey("ZEXPOSURE") as? Double, 0.25)
        let reset = try loadCOS()
        XCTAssertNil(reset.adjustments["ZEXPOSURE"])
        XCTAssertTrue(reset.styles.allSatisfy { $0["ZEXPOSURE"] == nil && $0["ZSTYLEMODIFIED"] as? Int == 1 })

        history.undo(for: variant)
        XCTAssertEqual(controller.exposure, 1.5)
        XCTAssertEqual(try loadCOS().styles.last?["ZEXPOSURE"] as? Double, 1.5)
        history.undo(for: variant)
        XCTAssertEqual(controller.exposure, 0.9)
        XCTAssertEqual(try loadCOS().styles.last?["ZEXPOSURE"] as? Double, 0.9)
        XCTAssertNil(try loadCOS().styles.last?["ZSTYLEMODIFIED"])
        history.redo(for: variant)
        history.redo(for: variant)
        XCTAssertEqual(try loadVariant().mcVariant?.objectForKey("ZEXPOSURE") as? Double, 0.25)
        XCTAssertEqual(try Data(contentsOf: oldCOS), original)

        let savedCOS = try Data(contentsOf: working)
        try data.execute(query: "UPDATE ZVARIANTLAYER SET ZCONTRAST = 9 WHERE Z_ENT = 17;")
        controller.exposure = 1.75
        controller.flushPendingAdjustments()
        XCTAssertEqual(controller.exposure, 0.25)
        XCTAssertEqual(try Data(contentsOf: working), savedCOS)
        let rows = try data.reader().fetchVariantLayerRows(variantUUID: uuid)
        XCTAssertEqual(rows.first { $0["Z_ENT"] as? Int == 17 }?["ZCONTRAST"] as? Double, 9)
    }
}
