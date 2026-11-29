import AppCoreShared
import CoreImage
import DataCore
import ImageCore
import XCTest
@testable import CaptureOneUI

@MainActor
final class LumaRangeSessionTests: XCTestCase {
    private var directory: URL!
    private var databaseURL: URL!
    private var variant: VariantBase!
    private var layer: LayerBase!
    private var maskURL: URL { directory.appendingPathComponent("CaptureOne/Settings1674/frame.nef.comask") }
    private var guide: [UInt16] { (0..<45).flatMap { index in Array(repeating: UInt16(index * 1400), count: 3) } }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LumaSession-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        databaseURL = directory.appendingPathComponent("Session.cosessiondb")
        let image = directory.appendingPathComponent("frame.nef")
        try Data([0]).write(to: image)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "image", path: image.path, fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = LayerBase(uuid: "drawing", name: "Drawing", context: nil)
        layer.setMask((0..<45).map { Float($0 * 5) / 255 }, width: 9, height: 5)
        variant.layers.append(layer); variant.activeLayerIndex = 1
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    override func tearDownWithError() throws {
        COUndoRedoManager.shared.clearHistory(for: variant)
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: directory)
    }

    func testLatestPreviewOnlyAndCancelLeaveWholeDocumentUnchanged() throws {
        let snapshot = COVariantHistorySnapshot(variant: variant)
        let bytes = try Data(contentsOf: maskURL)
        let session = try makeSession()
        let first = try request(session, start: 10), latest = try request(session, start: 130)
        let firstResult = try first.process(), latestResult = try latest.process()
        XCTAssertFalse(session.showPreview(firstResult, for: first))
        XCTAssertFalse(session.showPreview(firstResult, for: latest))
        XCTAssertTrue(session.showPreview(latestResult, for: latest))
        XCTAssertNotEqual(layer.renderingMask, layer.mask)
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertTrue(snapshot.isEquivalent(to: COVariantHistorySnapshot(variant: variant)))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        session.cancel()
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.renderingMask, layer.mask)
        XCTAssertFalse(session.showPreview(latestResult, for: latest))
        XCTAssertTrue(snapshot.isEquivalent(to: COVariantHistorySnapshot(variant: variant)))
    }

    func testApplyPublishesPreparedGraphAndOneDurableUndoRedoStep() throws {
        let oldID = layer.maskUUID, pixels = layer.mask
        let session = try makeSession()
        let preview = try request(session)
        let processed = try preview.process()
        XCTAssertTrue(session.showPreview(processed, for: preview))
        let applying = try request(session, applying: true)
        let result = try applying.process()
        XCTAssertEqual(try session.apply(result, for: applying), true)
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(asset.raster, result.asset.raster)
        XCTAssertNotEqual(layer.maskUUID, oldID)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, asset)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertTrue(session.isFinished)
        let bytes = try Data(contentsOf: maskURL)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertNil(variant.layers.last?.nativeMaskAsset)
        XCTAssertEqual(variant.layers.last?.maskUUID, oldID)
        XCTAssertEqual(try savedLayer().mask, pixels)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeMaskAsset, asset)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, asset)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testAllThreeAttachmentModesUseNativeCompositionAndParameters() throws {
        for mode: NativeMaskCompositionParameters.Mode in [.add, .intersect, .subtract] {
            let session = try makeSession(operation: .add(mode))
            let work = try request(session)
            let result = try work.process()
            let graph = try XCTUnwrap(result.asset.archive.compositeMask(for: result.asset.id))
            XCTAssertEqual(graph.components[1].composition.mode, mode)
            XCTAssertEqual(try graph.components[1].archive.cachedLumaMask(for: graph.components[1].id)?.parameters, work.parameters)
            session.cancel()
        }
    }

    func testEditRetainsOldCompositionNameSelectionAndOpaqueParameterPadding() throws {
        let first = try makeSession()
        let applying = try request(first, applying: true)
        XCTAssertEqual(try first.apply(applying.process(), for: applying), true)
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(old.archive.compositeMask(for: old.id))
        let child = graph.components[1]
        let session = try makeSession(operation: .edit(child.id))
        XCTAssertEqual(session.initialParameters, try child.archive.cachedLumaMask(for: child.id)?.parameters)
        var raw = try parameters(start: 20).data
        raw.replaceSubrange(25..<28, with: [0x12, 0x34, 0x56])
        let work = try XCTUnwrap(session.request(parameters: NativeLumaRangeParameters(data: raw), applying: true))
        let result = try work.process()
        let edited = try XCTUnwrap(result.asset.archive.compositeMask(for: result.asset.id))
        XCTAssertEqual(edited.components.count, 2)
        XCTAssertEqual(edited.components[1].composition, child.composition)
        XCTAssertEqual(try edited.components[1].archive.cachedLumaMask(for: edited.components[1].id)?.parameters.data, raw)
        XCTAssertEqual(try session.apply(result, for: work), true)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, layer.nativeMaskAsset)
    }

    func testDismissalAndObsoleteFailuresCannotPublishOrClearNewPreview() throws {
        let session = try makeSession()
        let first = try request(session), latest = try request(session, start: 140)
        XCTAssertTrue(session.showPreview(try latest.process(), for: latest))
        XCTAssertFalse(session.fail(first))
        XCTAssertNotNil(layer.maskPreviewOwner)
        let applying = try request(session, applying: true)
        let result = try applying.process()
        let bytes = try Data(contentsOf: maskURL)
        session.cancel()
        XCTAssertNil(try session.apply(result, for: applying))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testChangesToSourceSelectionSettingsOrDocumentInvalidatePendingWork() throws {
        for change in 0..<4 {
            let session = try makeSession()
            let work = try request(session)
            let result = try work.process()
            switch change {
            case 0: variant.mcVariant?.setObject(Float(1), forKey: "ZEXPOSURE")
            case 1: variant.activeLayerIndex = 0
            case 2: variant.isReadOnly = true
            default: variant.image?.path = directory.appendingPathComponent("other.nef").path
            }
            XCTAssertFalse(session.showPreview(result, for: work))
            XCTAssertTrue(session.isFinished)
            variant.mcVariant?.setObject(nil, forKey: "ZEXPOSURE")
            variant.activeLayerIndex = 1; variant.isReadOnly = false
            variant.image?.path = directory.appendingPathComponent("frame.nef").path
        }
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testSQLFailureRestoresSourceAndHasNoUndoItem() throws {
        let session = try makeSession()
        let work = try request(session, applying: true)
        let result = try work.process()
        let oldID = layer.maskUUID, bytes = try Data(contentsOf: maskURL)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectLuma BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject Luma'); END;")
        XCTAssertEqual(try session.apply(result, for: work), false)
        XCTAssertEqual(variant.layers.last?.maskUUID, oldID)
        XCTAssertNil(variant.layers.last?.nativeMaskAsset)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(try savedLayer().maskUUID, oldID)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testWrongGuideDestinationOrDimensionsFailBeforeAnyPreview() throws {
        for destination: MaskRefineGuideRenderer.Destination in [.automask20, .computedLuma23] {
            let source = MaskRefineGuideRenderer.Source(url: directory.appendingPathComponent("not-read.png"),
                width: destination == .automask20 ? 9 : 5, height: destination == .automask20 ? 5 : 9,
                settings: IC_ProcessSettings(), destination: destination)
            XCTAssertThrowsError(try LumaRangeSession(variant: variant, layer: layer, operation: .add(.intersect), guideSource: source))
        }
        XCTAssertThrowsError(try LumaRangeSession(variant: variant, layer: layer, operation: .add(.intersect), guideRGB16: [0]))
        XCTAssertNil(layer.maskPreviewOwner)
    }

    func testMissingRGBGuideIsAnErrorAndCannotApplyUnchangedCoverage() throws {
        let source = MaskRefineGuideRenderer.Source(url: directory.appendingPathComponent("missing.png"),
            width: 9, height: 5, settings: IC_ProcessSettings(), destination: .computedLuma23)
        let session = try LumaRangeSession(variant: variant, layer: layer, operation: .add(.intersect), guideSource: source)
        let work = try request(session, applying: true)
        let bytes = try Data(contentsOf: maskURL)
        XCTAssertThrowsError(try work.process())
        XCTAssertTrue(session.fail(work))
        XCTAssertTrue(session.isFinished)
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testCachedRealPNGGuideSurvivesFileRemovalAcrossPreviewAndApply() throws {
        let url = directory.appendingPathComponent("guide.png")
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let color = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6)).cropped(to: CGRect(x: 0, y: 0, width: 9, height: 5))
        try CIContext().writePNGRepresentation(of: color, to: url, format: .RGBA8, colorSpace: space)
        var settings = IC_ProcessSettings(); settings.toneCurveID = "Linear"
        let guideSource = MaskRefineGuideRenderer.Source(url: url, width: 9, height: 5, settings: settings, destination: .computedLuma23)
        let session = try LumaRangeSession(variant: variant, layer: layer, operation: .add(.intersect), guideSource: guideSource)
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(try preview.process(), for: preview))
        try FileManager.default.removeItem(at: url)
        let applying = try request(session, applying: true)
        XCTAssertEqual(try session.apply(applying.process(), for: applying), true)
        XCTAssertNotNil(try savedLayer().nativeMaskAsset)
    }

    func testOriginalDefaultRecordAndCompoundAddSelectionArePreserved() throws {
        XCTAssertEqual(NativeLumaRangeParameters.nativeDefault.data,
            Data([0, 0, 0xa0, 0x41, 0, 0, 0x6b, 0x43, 0, 0, 0, 0, 0, 0, 0x7f, 0x43,
                  0, 0, 0, 0, 0, 0, 0x48, 0x42, 0, 0, 0, 0]))
        let initial = try makeSession()
        let first = try request(initial, applying: true)
        XCTAssertEqual(try initial.apply(first.process(), for: first), true)
        let old = try XCTUnwrap(layer.nativeMaskAsset)
        let selected = try old.archive.settingNameData(Data("{\"SelectedSubmaskIndex\":0,\"sentinel\":true}".utf8), for: old.id)
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: selected, id: old.id))
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let session = try makeSession(operation: .add(.add))
        let work = try request(session)
        let result = try work.process()
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: try result.asset.archive.nameData(for: result.asset.id)), 0)
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: result.asset.archive.nameData(for: result.asset.id)) as? NSDictionary)
        XCTAssertNil(metadata["sentinel"])
        XCTAssertEqual(metadata.count, 1)
        session.cancel()
    }

    // MARK: - The apply's promotion naming (measured, AppCoreShared 0x3d2ca0..0x3d2e38)

    /// The apply on a DEFAULT-named layer: the original mask hands the layer's
    /// name to submask 0 and the layer becomes a fresh uniquified group layer
    /// (defaultGroupName + uniqueLayerName:existingLayers:), both inside the
    /// one "Luma Range Mask" transaction.
    func testApplyPromotesADefaultNamedLayerIntoAGroupLayer() throws {
        layer.name = "Brush Mask 1"
        let session = try makeSession()
        let applying = try request(session, applying: true)
        XCTAssertEqual(try session.apply(applying.process(), for: applying), true)

        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(try asset.archive.compositeMask(for: asset.id))
        XCTAssertEqual(graph.components.count, 2)
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[0].nameData), "Brush Mask 1")
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[1].nameData), "Luma Range 1")
        XCTAssertEqual(layer.name, "Mask 1")
        XCTAssertEqual(try savedLayer().name, "Mask 1")
        XCTAssertEqual(try savedLayer().nativeMaskAsset, asset)

        // One undo reverts the rename and the mask together.
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.name, "Brush Mask 1")
        XCTAssertNil(variant.layers.last?.nativeMaskAsset)
    }

    /// A USER-RENAMED layer keeps its name; the original submask takes its
    /// own mask type's template (uniqueNameForOriginalSubmaskBasedOnMask:) -
    /// the fixture's flat drawn original is a Brush submask.
    func testApplyOnAUserRenamedLayerNamesSubmaskZeroByItsOwnMaskType() throws {
        layer.name = "My Holiday"
        let session = try makeSession()
        let applying = try request(session, applying: true)
        XCTAssertEqual(try session.apply(applying.process(), for: applying), true)

        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(try asset.archive.compositeMask(for: asset.id))
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[0].nameData), "Brush 1")
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[1].nameData), "Luma Range 1")
        XCTAssertEqual(layer.name, "My Holiday")
        XCTAssertEqual(try savedLayer().name, "My Holiday")
    }

    /// An apply on a layer that already holds a compound never promotes: the
    /// native's isComposite branch restores the selection and no naming leg
    /// runs - submask 0 and the layer keep their names.
    func testApplyOnACompoundNeverRenamesSubmaskZeroOrTheLayer() throws {
        let first = try makeSession()
        let firstApply = try request(first, applying: true)
        XCTAssertEqual(try first.apply(firstApply.process(), for: firstApply), true)
        let firstAsset = try XCTUnwrap(layer.nativeMaskAsset)
        let firstGraph = try XCTUnwrap(try firstAsset.archive.compositeMask(for: firstAsset.id))
        let zeroName = try XCTUnwrap(NativeMaskMetadata.submaskName(in: firstGraph.components[0].nameData))
        XCTAssertEqual(zeroName, "Brush 1")

        let second = try makeSession(operation: .add(.add))
        let applying = try request(second, applying: true)
        XCTAssertEqual(try second.apply(applying.process(), for: applying), true)

        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(try asset.archive.compositeMask(for: asset.id))
        XCTAssertEqual(graph.components.count, 3)
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[0].nameData), zeroName)
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[2].nameData), "Luma Range 2")
        XCTAssertEqual(layer.name, "Drawing")
    }

    private func makeSession(operation: LumaRangeSession.Operation = .add(.intersect)) throws -> LumaRangeSession {
        try LumaRangeSession(variant: variant, layer: layer, operation: operation, guideRGB16: guide)
    }
    private func parameters(start: Float = 64) throws -> NativeLumaRangeParameters {
        try .init(start: start, end: 192, falloffStart: 0, falloffEnd: 255)
    }
    private func request(_ session: LumaRangeSession, start: Float = 64, applying: Bool = false) throws -> LumaRangeSession.Request {
        try XCTUnwrap(session.request(parameters: parameters(start: start), applying: applying))
    }
    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil)
    }
    private func savedLayer() throws -> LayerBase {
        try XCTUnwrap(try images().first?.primaryVariant?.layers.first { $0.type != .background })
    }
}
