import DataCore
import Foundation
import ImageCore
import XCTest
@testable import AppCoreShared

final class NativeMaskAssetPersistenceTests: XCTestCase {
    private var directory: URL!
    private var databaseURL: URL!
    private var variant: VariantBase!
    private var layer: LayerBase!
    private var maskURL: URL { directory.appendingPathComponent("CaptureOne/Settings1674/frame.nef.comask") }
    private let a = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let b = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let root = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let c = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private let d = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("NativeAssetDocument-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        databaseURL = directory.appendingPathComponent("Session.cosessiondb")
        let image = directory.appendingPathComponent("frame.nef")
        try Data([0]).write(to: image)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "image", path: image.path, fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = LayerBase(uuid: "native", name: "Native graph", context: nil)
        variant.layers.append(layer)
        variant.activeLayerIndex = 1
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    override func tearDownWithError() throws {
        if let variant { COUndoRedoManager.shared.clearHistory(for: variant) }
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: directory)
    }

    func testNonemptyNativeCoverVectorsHydrateAndReopenWithoutLegacySyntheticArrows() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        let loaded = try savedLayer()
        XCTAssertEqual(loaded.type, .heal)
        XCTAssertEqual(loaded.nativeMaskAsset, installed)
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.arrowCount, 3)
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.arrows.last?.sourceX, 0.375)
        XCTAssertTrue(loaded.repairArrows.isEmpty)
        XCTAssertNil(loaded.mask)
        XCTAssertNotNil(loaded.maskLoadingError)
        XCTAssertTrue(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0].repairArrows.isEmpty)
        let bytes = try Data(contentsOf: maskURL)
        layer.opacity = 0.4
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testTypeZeroWithNativeVectorsCannotBecomeAnUnboundEmptyOrOrdinaryDrawingLayer() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3, zeroType: true))
        XCTAssertFalse(layer.hasUnboundEmptyMask)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let loaded = try savedLayer()
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.type, 0)
        XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.arrowCount, 3)
        XCTAssertNil(loaded.mask)
        XCTAssertNotNil(loaded.maskLoadingError)
        XCTAssertNil(VariantProcessSettingsBuilder.makeLumaRangeSettings(for: variant, layer: layer))
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: layer))
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
    }

    func testEqualRawPixelsDifferentNativeVectorsHaveDistinctDurableUndoRedo() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 1))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let changed = try nativeArrowAsset(count: 3)
        XCTAssertEqual(original.raster, changed.raster)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        history.performGrouped(for: variant, actionName: "Native Repair Vectors") {
            layer.setNativeMaskAsset(changed)
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(installed.id, original.id)
        let bytes = try Data(contentsOf: maskURL)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, installed)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testNativeVectorSnapshotCopiesKeepOrderedRecordsAndRemapOnlyOwningIndex() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let copy = try XCTUnwrap(COVariantHistorySnapshot(variant: variant)
            .makeLayerCopies(context: nil, regeneratingIdentifiers: true).last)
        XCTAssertNil(copy.maskUUID); XCTAssertNil(copy.mask)
        XCTAssertEqual(copy.nativeMaskAsset, original)
        variant.layers.append(copy)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(copy.nativeMaskAsset)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertNotEqual(installed.id, original.id)
        XCTAssertEqual(try pack.coverMetadata(for: installed.id)?.maskIndex, 1)
        XCTAssertEqual(try pack.coverMetadata(for: installed.id)?.arrows, original.coverMetadata?.arrows)
        XCTAssertEqual(installed.coverMetadata?.maskIndex, 0)
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(reopened.layers[1].nativeMaskAsset, original)
        XCTAssertEqual(reopened.layers[2].nativeMaskAsset, installed)
    }

    func testVectorSQLFailureRestoresOriginalNativeBodyAndLeavesNoHistoryEdit() throws {
        layer.setNativeMaskAsset(try nativeArrowAsset(count: 1))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        let previous = COVariantHistorySnapshot(variant: variant), changed = try nativeArrowAsset(count: 3)
        COUndoRedoManager.shared.clearHistory(for: variant)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectVector BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject vector'); END;")
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Native Repair Vectors") {
            layer.setNativeMaskAsset(changed)
            XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: previous))
        }
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, original)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    // Genuine native Save64 arrow fixtures, all empty3x2, same UUID.
    private func nativeArrowAsset(count: Int, zeroType: Bool = false) throws -> NativeMaskAsset {
        let data: Data
        switch (count, zeroType) {
        case (1, false):
            data = Data(base64Encoded:
                "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
                "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
                "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
                "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAgAAAAEAAAD+Ff//" +
                "A1ZlYwAi/xgBAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If5BR/5DYv5EVf8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAA" +
                "AAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5GRQ=="
            )!
        case (3, false):
            data = Data(base64Encoded:
                "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
                "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
                "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
                "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAgAAAAMAAAD+Ff//" +
                "A1ZlYwAi/xgBAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If//A1ZlYwAi/xgBAAAAAABAPgAAoD4AADA/AABQPwAAAAD+If//" +
                "A1ZlYwAi/xgBAAAAAADAPgAA4D4AABA/AAAgPwAAAAD+If5CT/5Eav5FXf8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAA" +
                "AAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5HTQ=="
            )!
        case (3, true):
            data = Data(base64Encoded:
                "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
                "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQ0NDQ0" +
                "NDQ0NC00NDQ0LTQ0NDQtODQ0NC00NDQ0NDQ0NDQ0NDT+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
                "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//BUNvdmVyACIA////A0hkcgAi/wwCAAAAAAAAAAMAAAD+Ff//" +
                "A1ZlYwAi/xgBAAAAAAAAPgAAgD4AAEA/AABgPwAAAAD+If//A1ZlYwAi/xgBAAAAAABAPgAAoD4AADA/AABQPwAAAAD+If//" +
                "A1ZlYwAi/xgBAAAAAADAPgAA4D4AABA/AAAgPwAAAAD+If5CT/5Eav5FXf8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAA" +
                "AAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA/gj+N/5HTQ=="
            )!
        default: throw NSError(domain: "NativeArrowFixture", code: 1)
        }
        return try NativeMaskAsset(archive: NativeMaskArchive(data: data), id: c)
    }

    func testNativeCoverHydratesOwnedMetadataWithoutPretendingRawDrawingIsRepairOutput() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertNil(layer.mask)
        XCTAssertEqual(layer.type, .heal)
        XCTAssertNotNil(layer.maskLoadingError)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(installed.coverMetadata?.type, 2)
        let reopened = try savedLayer()
        XCTAssertEqual(reopened.type, .heal)
        XCTAssertEqual(reopened.nativeMaskAsset, installed)
        XCTAssertNil(reopened.mask)
        XCTAssertNotNil(reopened.maskLoadingError)
        XCTAssertNil(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0].maskData)
        XCTAssertNil(VariantProcessSettingsBuilder.makeSettings(for: variant, includeMaskPreviews: true).localAdjustments[0].maskData)
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: layer))
        // Clearing a diagnostic must not turn retained Cover metadata into0.
        layer.maskLoadingError = nil
        let drawing = LayerBase(uuid: "drawing", name: "Drawing", context: nil)
        variant.layers.append(drawing)
        XCTAssertNil(VariantProcessSettingsBuilder.makeLumaRangeSettings(for: variant, layer: drawing))
    }

    func testCoverControlSavesAndDurableUndoRedoNeverRewriteNativePack() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let bytes = try Data(contentsOf: maskURL)
        let modified = try FileManager.default.attributesOfItem(atPath: maskURL.path)[.modificationDate] as? Date
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        history.performGrouped(for: variant, actionName: "Cover Controls") {
            layer.opacity = 0.375; layer.name = "Preserved Heal"; layer.isVisible = false
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        XCTAssertEqual(try savedLayer().opacity, 0.375)
        history.undo(for: variant)
        XCTAssertEqual(try savedLayer().opacity, 1)
        history.redo(for: variant)
        XCTAssertEqual(try savedLayer().opacity, 0.375)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: maskURL.path)[.modificationDate] as? Date, modified)
    }

    func testUnknownNumericCoverRolesArePreservedWithoutGuessingCloneOrHeal() throws {
        for type: UInt32 in [101, 102] {
            layer.setNativeMaskAsset(try coverAsset(type: type))
            XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            let loaded = try savedLayer()
            XCTAssertEqual(loaded.nativeMaskAsset?.coverMetadata?.type, type)
            XCTAssertEqual(loaded.type, .adjustment)
            XCTAssertNil(loaded.mask)
            XCTAssertNotNil(loaded.maskLoadingError)
        }
    }

    func testCoverTransferToDifferentKnownSourceGridRefusesBeforeCreatingAnyFileOrBinding() throws {
        layer.setNativeMaskAsset(try coverAsset())
        variant.image?.mcImage = MCImage(dictionary: ["ZWIDTH": 6, "ZHEIGHT": 4])
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant))
        XCTAssertFalse(FileManager.default.fileExists(atPath: maskURL.path))
        XCTAssertNil(layer.databaseRowID)
    }

    func testDetachedCoverSnapshotCopyRetainsDescriptorButGetsFreshBindingAndCorrectIndex() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let copy = try XCTUnwrap(COVariantHistorySnapshot(variant: variant)
            .makeLayerCopies(context: nil, regeneratingIdentifiers: true).last)
        XCTAssertEqual(copy.nativeMaskAsset, original)
        XCTAssertNil(copy.maskUUID); XCTAssertNil(copy.databaseRowID); XCTAssertNil(copy.mask)
        XCTAssertNotNil(copy.maskLoadingError)
        variant.layers.append(copy)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(copy.nativeMaskAsset)
        XCTAssertNotEqual(installed.id, original.id)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertEqual(try pack.coverMetadata(for: original.id)?.maskIndex, 0)
        XCTAssertEqual(try pack.coverMetadata(for: installed.id)?.maskIndex, 1)
        XCTAssertEqual(installed.coverMetadata?.maskIndex, 0)
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(reopened.layers[1].nativeMaskAsset, original)
        XCTAssertEqual(reopened.layers[2].nativeMaskAsset, installed)
        XCTAssertEqual(reopened.layers[2].type, .heal)
        XCTAssertNil(reopened.layers[2].mask)
    }

    func testCoverSQLFailureAndUnsupportedPixelEditRestoreOriginalDescriptorWithoutFlattening() throws {
        layer.setNativeMaskAsset(try coverAsset())
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset), bytes = try Data(contentsOf: maskURL)
        let snapshot = COVariantHistorySnapshot(variant: variant)
        layer.setMask(Array(repeating: 0.5, count: 6), width: 3, height: 2)
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: snapshot))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, original)
        XCTAssertNil(variant.layers.last?.mask)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectCover BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject cover'); END;")
        variant.layers.last?.opacity = 0.25
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: snapshot))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, original)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
    }

    // Native Save64, filled3x2 drawing with zero-arrow Cover type2.
    private func coverAsset(type: UInt32 = 2) throws -> NativeMaskAsset {
        var data = Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
            "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTEx" +
            "MTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
            "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAIA//4K////BUNvdmVyACIA////A0hkcgAi/wwCAAAA" +
            "AgAAAAAAAAD+Ff4j/kNJ/kN8//8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA" +
            "/gj+N/5FbQ=="
        )!
        // Parameterize only the proven fixed-width Cover type word; native
        // readback tests independently exercise the accepted numeric values.
        let header = try XCTUnwrap(data.range(of: Data([2, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0])))
        data.replaceSubrange((header.lowerBound + 4)..<(header.lowerBound + 8),
                             with: (0..<4).map { UInt8(truncatingIfNeeded: type >> ($0 * 8)) })
        return try NativeMaskAsset(archive: NativeMaskArchive(data: data), id: a)
    }

    func testCompoundAndCachedLumaPublishFreshBindingsAndReopenEditableDescriptors() throws {
        for compound in [false, true] {
            layer.setNativeMaskAsset(try asset(compound: compound))
            let original = try XCTUnwrap(layer.nativeMaskAsset)
            XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            let installed = try XCTUnwrap(layer.nativeMaskAsset)
            XCTAssertNotEqual(installed.id, original.id)
            XCTAssertEqual(installed.kind, original.kind)
            XCTAssertEqual(installed.raster, original.raster)
            let reopened = try savedLayer()
            XCTAssertNil(reopened.maskLoadingError)
            XCTAssertEqual(reopened.nativeMaskAsset, installed)
            XCTAssertEqual(reopened.maskUUID, installed.id.uuidString)
            XCTAssertEqual(reopened.mask, layer.mask)
            XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0].maskData, layer.mask)
            let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
            if compound {
                let graph = try XCTUnwrap(pack.compositeMask(for: installed.id))
                XCTAssertEqual(graph.components.count, 2)
                XCTAssertEqual(graph.components[1].composition.mode, .intersect)
                let luma = try XCTUnwrap(graph.components[0].archive.cachedLumaMask(for: graph.components[0].id))
                XCTAssertEqual(luma.parameters.data.suffix(3), Data([0x12, 0x34, 0x56]))
                XCTAssertEqual(luma.nameData, Data([0, 255, 17]))
                try verifyOriginal(pack: maskURL, root: installed.id, expected: installed.raster)
            } else {
                XCTAssertNotNil(try pack.cachedLumaMask(for: installed.id))
            }
        }
    }

    func testRootChildAliasAndNoOpSettingsSavesPreserveNativePackBytes() throws {
        layer.setNativeMaskAsset(try asset(compound: true, alias: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(installed.archive.compositeMask(for: installed.id))
        XCTAssertEqual(graph.components[0].id, installed.id)
        let bytes = try Data(contentsOf: maskURL)
        let before = try FileManager.default.attributesOfItem(atPath: maskURL.path)[.modificationDate] as? Date
        layer.opacity = 0.375
        layer.isVisible = false
        layer.name = "Renamed native graph"
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: maskURL.path)[.modificationDate] as? Date, before)
        XCTAssertEqual(layer.nativeMaskAsset, installed)
        let reopened = try savedLayer()
        XCTAssertEqual(reopened.nativeMaskAsset, installed)
        XCTAssertEqual(reopened.opacity, 0.375)
        XCTAssertFalse(reopened.isVisible)
        XCTAssertEqual(reopened.name, layer.name)
    }

    func testNativeGraphUsingPriorDrawingUUIDCreatesNewVersionRatherThanRejectingTypeTransition() throws {
        let graph = try asset(compound: true)
        layer.setMask(graph.raster.pixels.map { Float($0) / 255 }, width: graph.raster.width, height: graph.raster.height)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let drawingID = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        let oldPixels = try XCTUnwrap(layer.mask)
        var data = graph.data
        data.replaceSubrange(try XCTUnwrap(data.range(of: Data(graph.id.uuidString.utf8))), with: Data(drawingID.uuidString.utf8))
        let changed = try NativeMaskAsset(archive: NativeMaskArchive(data: data), id: drawingID)
        layer.setNativeMaskAsset(changed)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertNotEqual(layer.maskUUID, drawingID.uuidString)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertEqual(try pack.raster(for: drawingID).pixels, oldPixels.map { UInt8(($0 * 255).rounded()) })
        XCTAssertNotNil(try pack.compositeMask(for: XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))))
        XCTAssertEqual(try savedLayer().nativeMaskAsset, layer.nativeMaskAsset)
    }

    func testSharedVariantBindingsReuseOwnedNativeByteAndRasterStorage() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let id = try XCTUnwrap(layer.maskUUID)
        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "shared-variant", imagePK: imageID)
        try DataCoreManager.shared.execute(query: "INSERT INTO ZVARIANTLAYER (Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZENABLED,ZOPACITY) SELECT 23,Z_PK,0,'\(id)',1,100 FROM ZVARIANT WHERE ZVARIANTUUID='shared-variant';")
        let loaded = try XCTUnwrap(try images().first)
        let first = try XCTUnwrap(loaded.variants.first { $0.variantUUID == "variant" }?.layers.last?.nativeMaskAsset)
        let second = try XCTUnwrap(loaded.variants.first { $0.variantUUID == "shared-variant" }?.layers.last?.nativeMaskAsset)
        XCTAssertEqual(first, second)
        first.data.withUnsafeBytes { a in
            second.data.withUnsafeBytes { b in XCTAssertEqual(a.baseAddress, b.baseAddress) }
        }
        first.raster.pixels.withUnsafeBufferPointer { a in
            second.raster.pixels.withUnsafeBufferPointer { b in XCTAssertEqual(a.baseAddress, b.baseAddress) }
        }
    }

    func testDetachedSnapshotCopyKeepsSourceAndUsesDistinctRootAndChildBindings() throws {
        layer.setNativeMaskAsset(try asset(compound: true, alias: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let copy = try XCTUnwrap(COVariantHistorySnapshot(variant: variant)
            .makeLayerCopies(context: nil, regeneratingIdentifiers: true).last)
        XCTAssertEqual(copy.nativeMaskAsset, original)
        XCTAssertNil(copy.maskUUID)
        XCTAssertNil(copy.databaseRowID)
        variant.layers.append(copy)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let copied = try XCTUnwrap(copy.nativeMaskAsset)
        XCTAssertNotEqual(copied.id, original.id)
        XCTAssertEqual(copied.raster, original.raster)
        XCTAssertEqual(layer.nativeMaskAsset, original)
        let first = try XCTUnwrap(original.archive.compositeMask(for: original.id))
        let second = try XCTUnwrap(copied.archive.compositeMask(for: copied.id))
        XCTAssertTrue(Set(first.components.map(\.id)).isDisjoint(with: second.components.map(\.id)))
        XCTAssertEqual(first.components.map(\.composition), second.components.map(\.composition))
        let reopened = try XCTUnwrap(try images().first?.primaryVariant)
        XCTAssertEqual(reopened.layers.count, 3)
        XCTAssertEqual(reopened.layers[1].nativeMaskAsset, original)
        XCTAssertEqual(reopened.layers[2].nativeMaskAsset, copied)
    }

    func testNativeSnapshotTransferIntoDifferentImagePackPreservesBothDocumentsAndOldTargetDrawing() throws {
        layer.setNativeMaskAsset(try asset(compound: true, alias: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let sourceBytes = try Data(contentsOf: maskURL)
        let copy = try XCTUnwrap(COVariantHistorySnapshot(variant: variant)
            .makeLayerCopies(context: nil, regeneratingIdentifiers: true).last)
        let image = directory.appendingPathComponent("other.nef")
        try Data([1]).write(to: image)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "other-image", path: image.path, fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "other-variant", imagePK: imageID)
        let target = try XCTUnwrap(try images().flatMap(\.variants).first { $0.variantUUID == "other-variant" })
        let drawing = LayerBase(uuid: "target-drawing", name: "Target drawing", context: nil)
        let samples = original.raster.pixels.map { Float(255 - $0) / 255 }
        drawing.setMask(samples, width: original.raster.width, height: original.raster.height)
        target.layers.append(drawing)
        XCTAssertTrue(try LayerStackPersistence.synchronize(target))
        let oldDrawingID = try XCTUnwrap(drawing.maskUUID.flatMap(UUID.init(uuidString:)))
        target.layers.append(copy)
        XCTAssertTrue(try LayerStackPersistence.synchronize(target))
        let copied = try XCTUnwrap(copy.nativeMaskAsset)
        XCTAssertNotEqual(copied.id, original.id)
        XCTAssertEqual(copied.raster, original.raster)
        let destinationURL = directory.appendingPathComponent("CaptureOne/Settings1674/other.nef.comask")
        let destination = try NativeMaskArchive(data: Data(contentsOf: destinationURL))
        XCTAssertEqual(try destination.raster(for: oldDrawingID).pixels, samples.map { UInt8(($0 * 255).rounded()) })
        XCTAssertEqual(try NativeMaskAsset(archive: destination, id: copied.id), copied)
        XCTAssertEqual(try Data(contentsOf: maskURL), sourceBytes)
        XCTAssertEqual(layer.nativeMaskAsset, original)
        let reopened = try XCTUnwrap(try images().flatMap(\.variants).first { $0.variantUUID == "other-variant" })
        XCTAssertEqual(reopened.layers.last?.nativeMaskAsset, copied)
        try verifyOriginal(pack: destinationURL, root: copied.id, expected: copied.raster)
    }

    func testOtherDrawingSaveRetainsNativeGraphAndOriginalCompressedCache() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let original = try XCTUnwrap(layer.nativeMaskAsset)
        let drawing = LayerBase(uuid: "drawing", name: "Separate drawing", context: nil)
        drawing.setMask(Array(repeating: Float(0.5), count: original.raster.width * original.raster.height),
                        width: original.raster.width, height: original.raster.height)
        variant.layers.append(drawing)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        let pack = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertEqual(try NativeMaskAsset(archive: pack, id: original.id), original)
        XCTAssertNotNil(drawing.maskUUID)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, original)
    }

    func testSamePixelsDifferentLumaParametersRemainDistinctHistoryAndDurableUndoRedo() throws {
        layer.setNativeMaskAsset(try asset(compound: true, radius: 3))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let changed = try asset(compound: true, radius: 12)
        XCTAssertEqual(old.raster, changed.raster)
        history.performGrouped(for: variant, actionName: "Luma Range Mask") {
            layer.setNativeMaskAsset(changed)
            XCTAssertTrue(try! LayerStackPersistence.synchronize(variant))
        }
        let updated = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(updated.id, old.id)
        let bytes = try Data(contentsOf: maskURL)
        history.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        history.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, updated)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, updated)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testSQLFailureRollsBackWholeNativeDescriptorAndAssetWithoutStagingResidue() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let bytes = try Data(contentsOf: maskURL)
        let previous = COVariantHistorySnapshot(variant: variant)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectNative BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject native'); END;")
        layer.setNativeMaskAsset(try asset(compound: false, radius: 17))
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: previous))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(variant.layers.last?.maskUUID, old.id.uuidString)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: maskURL.deletingLastPathComponent().path).contains { $0.hasSuffix(".stage") })
    }

    func testLegacyPixelMutationCannotSilentlyFlattenAnAttachedNativeGraph() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let bytes = try Data(contentsOf: maskURL)
        let previous = COVariantHistorySnapshot(variant: variant)
        var samples = try XCTUnwrap(layer.mask)
        samples[0] = 1 - samples[0]
        layer.setMask(samples, width: old.raster.width, height: old.raster.height)
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: previous))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testCrossResolutionNativeTransferFailsWithoutChangingSavedRoot() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let bytes = try Data(contentsOf: maskURL)
        let previous = COVariantHistorySnapshot(variant: variant)
        layer.setNativeMaskAsset(try asset(compound: true, width: 3, height: 2))
        XCTAssertFalse(MaskEditPersistence.commit(variant, restoring: previous))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testPreviewAndSnapshotCopiesKeepCommittedGraphAndIgnoreUnrelatedPackHistory() throws {
        let original = try asset(compound: true)
        layer.setNativeMaskAsset(original)
        let snapshot = COVariantHistorySnapshot(variant: variant)
        let owner = UUID()
        XCTAssertTrue(layer.setMaskPreview(Array(repeating: 0, count: original.raster.pixels.count),
                                          width: original.raster.width, height: original.raster.height, owner: owner))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0].maskData, layer.mask)
        let restored = try XCTUnwrap(snapshot.makeLayerCopies(context: nil).last)
        XCTAssertNil(restored.maskPreviewOwner)
        XCTAssertEqual(restored.nativeMaskAsset, original)
        for operation in LayerMaskEditor.Operation.allCases {
            XCTAssertFalse(LayerMaskEditor.supports(operation, layer: layer, variant: variant))
        }
    }

    func testDetachedHistoryDistinguishesParameterOnlyChangeWithSameUUIDAndPixels() throws {
        variant.hasLoadedPersistedLayers = false
        let old = try asset(compound: true, radius: 3)
        let changed = try asset(compound: true, radius: 17)
        XCTAssertEqual(old.id, changed.id)
        XCTAssertEqual(old.raster, changed.raster)
        XCTAssertNotEqual(old, changed)
        layer.setNativeMaskAsset(old)
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        history.performGrouped(for: variant, actionName: "Luma parameters") { layer.setNativeMaskAsset(changed) }
        history.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        history.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, changed)
    }

    func testGraphReplacementPublishesOneUndoStepAndRetainsNativeSourceVersions() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let incoming = try asset(compound: false, radius: 17)
        let imported = try old.archive.importingMask(from: incoming.archive, id: incoming.id)
        let incomingID = try XCTUnwrap(imported.idMap[incoming.id])
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try LayerNativeMaskEditor.apply(.replace(componentID: graph.components[0].id, sourceID: incomingID),
            using: imported.archive, to: layer, in: variant, actionName: "Luma Range Mask"))
        let changed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(changed.id, old.id)
        let updated = try XCTUnwrap(changed.archive.compositeMask(for: changed.id))
        XCTAssertEqual(updated.components.map(\.composition), graph.components.map(\.composition))
        XCTAssertEqual(try updated.components[0].archive.cachedLumaMask(for: updated.components[0].id)?.parameters,
                       try incoming.archive.cachedLumaMask(for: incoming.id)?.parameters)
        let bytes = try Data(contentsOf: maskURL)
        XCTAssertEqual(try NativeMaskAsset(archive: NativeMaskArchive(data: bytes), id: old.id), old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, changed)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, changed)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, changed)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testGraphAddAndRemoveCollapseToCachedLumaWithoutFlattening() throws {
        layer.setNativeMaskAsset(try asset(compound: false))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let incoming = try asset(compound: false, radius: 17)
        let imported = try old.archive.importingMask(from: incoming.archive, id: incoming.id)
        XCTAssertTrue(try LayerNativeMaskEditor.apply(.add(sourceID: XCTUnwrap(imported.idMap[incoming.id])),
            using: imported.archive, to: layer, in: variant))
        let composed = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(composed.archive.compositeMask(for: composed.id))
        XCTAssertEqual(graph.components[0].id, composed.id)
        XCTAssertTrue(try LayerNativeMaskEditor.apply(.remove(componentID: graph.components[1].id),
            using: composed.archive, to: layer, in: variant))
        let collapsed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(collapsed.kind, .luma)
        XCTAssertEqual(collapsed.raster, old.raster)
        XCTAssertEqual(try collapsed.archive.cachedLumaMask(for: collapsed.id)?.parameters,
                       try old.archive.cachedLumaMask(for: old.id)?.parameters)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, collapsed)
    }

    func testGraphCollapseToDrawingImportsSurvivorMetadataAndUndoRedoReuseExactRoots() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let survivor = graph.components[1]
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertTrue(try LayerNativeMaskEditor.apply(.remove(componentID: graph.components[0].id),
            using: old.archive, to: layer, in: variant, actionName: "Remove Mask"))
        XCTAssertNil(layer.nativeMaskAsset)
        let drawingID = try XCTUnwrap(layer.maskUUID.flatMap(UUID.init(uuidString:)))
        XCTAssertNotEqual(drawingID, old.id)
        let bytes = try Data(contentsOf: maskURL)
        let pack = try NativeMaskArchive(data: bytes)
        let expected = try survivor.archive.raster(for: survivor.id)
        XCTAssertEqual(try pack.raster(for: drawingID), expected)
        XCTAssertEqual(try pack.nameData(for: drawingID), survivor.nameData)
        XCTAssertEqual(try pack.compositionParameters(for: drawingID), survivor.composition)
        var ownedBytes = try pack.isolatingMask(drawingID).serialized()
        ownedBytes.replaceSubrange(try XCTUnwrap(ownedBytes.range(of: Data(drawingID.uuidString.utf8))), with: Data(old.id.uuidString.utf8))
        XCTAssertEqual(ownedBytes, try old.archive.editingGraph(for: old.id, .remove(componentID: graph.components[0].id)).serialized())
        XCTAssertEqual(try NativeMaskAsset(archive: pack, id: old.id), old)
        XCTAssertEqual(try savedLayer().maskUUID, drawingID.uuidString)
        XCTAssertNil(try savedLayer().nativeMaskAsset)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.maskUUID, drawingID.uuidString)
        XCTAssertNil(variant.layers.last?.nativeMaskAsset)
        XCTAssertEqual(try savedLayer().maskUUID, drawingID.uuidString)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testGraphCommandSQLFailureRestoresDescriptorFileAndHistory() throws {
        layer.setNativeMaskAsset(try asset(compound: true))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectGraph BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject graph'); END;")
        XCTAssertFalse(try LayerNativeMaskEditor.apply(.remove(componentID: graph.components[0].id),
            using: old.archive, to: layer, in: variant))
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, old)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    func testGraphCollapseToProceduralSurvivorRetainsGeometrySeedsAndDurableHistory() throws {
        func words(_ values: [UInt32]) -> Data {
            Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
        }
        let gradients: [NativeMaskArchive.ProceduralParameters] = [
            .init(kind: .linear, data: words([Float(1).bitPattern, 0, Float(64).bitPattern,
                Float(69).bitPattern, Float(0.37).bitPattern]), randomSeed: 7),
            .init(kind: .radial, data: words([Float(32).bitPattern, Float(35).bitPattern, Float(30).bitPattern,
                0, 0, Float(25).bitPattern, Float(0.5).bitPattern, 7]), randomSeed: .max),
            .init(kind: .constant, data: words([Float(0.25).bitPattern]))
        ]
        for parameters in gradients {
            layer = try XCTUnwrap(variant.layers.last)
            let luma = try asset(compound: false)
            let primitiveID = UUID(), rootID = UUID()
            let source = try luma.archive.settingProceduralMask(.init(id: primitiveID, width: 65, height: 70,
                parameters: parameters, nameData: Data("surviving gradient".utf8)))
                .composingMask(rootID, components: [.init(sourceID: luma.id, id: UUID()), .init(sourceID: primitiveID, id: UUID())])
            layer.setNativeMaskAsset(try NativeMaskAsset(archive: source, id: rootID))
            XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
            let old = try XCTUnwrap(layer.nativeMaskAsset)
            let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
            COUndoRedoManager.shared.clearHistory(for: variant)
            XCTAssertTrue(try LayerNativeMaskEditor.apply(.remove(componentID: graph.components[0].id),
                using: old.archive, to: layer, in: variant))
            XCTAssertNil(layer.nativeMaskAsset)
            XCTAssertEqual(layer.nativeProceduralParameters, parameters)
            XCTAssertEqual(layer.linearGradient != nil, parameters.kind == .linear)
            XCTAssertEqual(layer.radialGradient != nil, parameters.kind == .radial)
            XCTAssertEqual(try savedLayer().nativeProceduralParameters, parameters)
            let id = try XCTUnwrap(layer.maskUUID)
            let bytes = try Data(contentsOf: maskURL)
            COUndoRedoManager.shared.undo(for: variant)
            XCTAssertEqual(variant.layers.last?.nativeMaskAsset, old)
            COUndoRedoManager.shared.redo(for: variant)
            XCTAssertEqual(variant.layers.last?.nativeProceduralParameters, parameters)
            XCTAssertEqual(try savedLayer().maskUUID, id)
            XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        }
    }

    func testPrimitiveReplacementRefusesWrongOwnersOrCoverageWithoutPublishing() throws {
        layer.setMask(Array(repeating: 0, count: 6), width: 3, height: 2)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: maskURL)
        let root = try NativeMaskArchive.drawingMasks([.init(id: UUID(),
            raster: .init(width: 3, height: 2, pixels: Array(repeating: 255, count: 6)))])
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant, nativePrimitiveReplacements: ["missing": root]))
        XCTAssertThrowsError(try LayerStackPersistence.synchronize(variant, nativePrimitiveReplacements: [layer.id: root]))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testSingletonRemovalNoOpHasNoHistoryOrPackChurnAndRejectsWrongDocumentGeneration() throws {
        let luma = try asset(compound: false)
        let rootID = UUID()
        let single = try luma.archive.composingMask(rootID, components: [.init(sourceID: luma.id, id: UUID())],
            nameData: Data("{\"SelectedSubmaskIndex\":0}".utf8))
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: single, id: rootID))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let edit = NativeMaskArchive.GraphEdit.remove(componentID: graph.components[0].id)
        let bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.clearHistory(for: variant)
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(edit, using: old.archive, to: layer, in: variant,
            expectedDatabaseGeneration: UUID()))
        XCTAssertTrue(try LayerNativeMaskEditor.apply(edit, using: old.archive, to: layer, in: variant))
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
        XCTAssertEqual(layer.nativeMaskAsset, old)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testGraphCommandRefusesStaleReadOnlyPreviewAndDetachedPrimitiveCollapse() throws {
        variant.hasLoadedPersistedLayers = false
        let old = try asset(compound: true)
        layer.setNativeMaskAsset(old)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let edit = NativeMaskArchive.GraphEdit.remove(componentID: graph.components[0].id)
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(edit, using: old.archive, to: layer, in: variant))
        let incoming = try asset(compound: false, radius: 17)
        let imported = try old.archive.importingMask(from: incoming.archive, id: incoming.id)
        let add = NativeMaskArchive.GraphEdit.add(sourceID: try XCTUnwrap(imported.idMap[incoming.id]))
        layer.setNativeMaskAsset(try asset(compound: true, radius: 19))
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(add, using: imported.archive, to: layer, in: variant))
        layer.setNativeMaskAsset(old)
        variant.isReadOnly = true
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(add, using: imported.archive, to: layer, in: variant))
        variant.isReadOnly = false
        XCTAssertTrue(layer.setMaskPreview(old.raster.pixels.map { Float($0) / 255 },
            width: old.raster.width, height: old.raster.height, owner: UUID()))
        XCTAssertThrowsError(try LayerNativeMaskEditor.apply(add, using: imported.archive, to: layer, in: variant))
        XCTAssertEqual(layer.nativeMaskAsset, old)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    private func asset(compound: Bool, alias: Bool = false, radius: Float = 3, width: Int = 65, height: Int = 70) throws -> NativeMaskAsset {
        var parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255,
                                                       radius: radius, sensitivity: 50).data
        parameters.replaceSubrange(25..<28, with: [0x12, 0x34, 0x56])
        let raster = NativeMaskArchive.Raster(width: width, height: height,
            pixels: (0..<(width * height)).map { UInt8(truncatingIfNeeded: $0 * 37 + ($0 / width) * 19) })
        var archive = try NativeMaskArchive.cachedLumaMasks([.init(id: a, raster: raster,
            parameters: NativeLumaRangeParameters(data: parameters), nameData: Data([0, 255, 17]))])
        if !compound { return try NativeMaskAsset(archive: archive, id: a) }
        archive = try archive.settingDrawingMask(.init(id: b, raster: .init(width: width, height: height,
            pixels: raster.pixels.reversed().map { $0 }), nameData: Data("drawing".utf8)))
        archive = try archive.composingMask(root, components: [
            .init(sourceID: a, id: c), .init(sourceID: b, id: d, composition: NativeMaskCompositionParameters(mode: .intersect))
        ], nameData: Data("{\"SelectedSubmaskIndex\":0}".utf8))
        if alias {
            var bytes = archive.serialized()
            bytes.replaceSubrange(try XCTUnwrap(bytes.range(of: Data(root.uuidString.utf8))), with: Data(c.uuidString.utf8))
            archive = try NativeMaskArchive(data: bytes)
        }
        return try NativeMaskAsset(archive: archive, id: alias ? c : root)
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil)
    }

    private func savedLayer() throws -> LayerBase {
        try XCTUnwrap(try images().first?.primaryVariant?.layers.first { $0.type != .background })
    }

    private func verifyOriginal(pack: URL, root: UUID, expected: NativeMaskArchive.Raster) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_COMPOSITE_REFERENCE"] else { return }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let output = directory.appendingPathComponent("original-\(UUID()).comask")
        let gray = output.appendingPathExtension("gray8")
        let bytes = try Data(contentsOf: pack)
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = [library, "load", pack.path, output.path, gray.path, root.uuidString]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
        XCTAssertEqual(Array(try Data(contentsOf: gray)), expected.pixels)
        XCTAssertEqual(try Data(contentsOf: pack), bytes)
    }
}
