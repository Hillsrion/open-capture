import AppCoreShared
import DataCore
import XCTest
@testable import CaptureOneUI

@MainActor
final class MaskRefinementSessionTests: XCTestCase {
    private var root: URL!
    private var databaseURL: URL!
    private var variant: VariantBase!
    private var layer: LayerBase!
    private var original: [Float]!
    private var file: URL { root.appendingPathComponent("CaptureOne/Settings1674/frame.nef.comask") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MaskRefinement-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        databaseURL = root.appendingPathComponent("Session.cosessiondb")
        let image = root.appendingPathComponent("frame.nef")
        try Data([0]).write(to: image)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "image", path: image.path,
                                                       fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = LayerBase(uuid: "drawing", name: "Drawing", context: nil)
        original = (0..<45).map { $0 % 9 == 4 ? Float(1) : Float(0) }
        layer.setMask(original, width: 9, height: 5)
        variant.layers.append(layer)
        variant.isModified = true
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        COUndoRedoManager.shared.clearHistory(for: variant)
        AppCommandCenter.shared.notice = nil
    }

    override func tearDownWithError() throws {
        COUndoRedoManager.shared.clearHistory(for: variant)
        AppCommandCenter.shared.notice = nil
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testLatestPreviewWinsAndCancellationPreservesOriginalDimensionsAndAsset() throws {
        let session = try makeSession()
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let first = try request(session, amount: 1)
        let latest = try request(session, amount: 5)
        XCTAssertFalse(session.showPreview(first.process(), for: first))
        XCTAssertTrue(session.showPreview(latest.process(), for: latest))
        XCTAssertNotEqual(layer.renderingMask, original)
        XCTAssertEqual(layer.mask, original)
        session.cancel()
        XCTAssertEqual(layer.mask, original)
        XCTAssertEqual(layer.maskSize, CGSize(width: 9, height: 5))
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertFalse(session.showPreview(latest.process(), for: latest))
        XCTAssertNil(session.request(mode: .feather, amount: 5, applying: false, luminanceGuide: nil))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testDismissalInvalidatesPendingApplyAndAllEarlierPreviews() throws {
        let session = try makeSession()
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        let apply = try request(session, applying: true)
        let bytes = try Data(contentsOf: file)
        session.cancel() // Same lifecycle boundary as popover onDisappear.
        XCTAssertNil(session.apply(apply.process(), for: apply))
        XCTAssertFalse(session.showPreview(preview.process(), for: preview))
        XCTAssertEqual(layer.mask, original)
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testReopeningSameDatabaseInvalidatesPendingApplyBeforeHistoryOrPublication() throws {
        let session = try makeSession()
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        let apply = try request(session, applying: true)
        let bytes = try Data(contentsOf: file)
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        XCTAssertEqual(session.apply(apply.process(), for: apply), false)
        XCTAssertEqual(layer.mask, original)
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testReopeningSameDatabaseInvalidatesPreviewCompletion() throws {
        let session = try makeSession()
        let preview = try request(session)
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        XCTAssertFalse(session.showPreview(preview.process(), for: preview))
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(layer.mask, original)
    }

    func testReopeningDatabaseInvalidatesDialogVisibilityRestoreEvenIfVariantAndModeAreUnchanged() throws {
        let controller = AdjustmentToolController.shared
        let previous = controller.currentVariant, mode = controller.maskVisibilityMode, overlay = controller.showMaskOverlay
        defer {
            controller.currentVariant = previous
            controller.maskVisibilityMode = mode
            controller.showMaskOverlay = overlay
        }
        controller.currentVariant = variant
        controller.maskVisibilityMode = 0
        let display = MaskRefinementMaskDisplaySession(controller: controller)
        display.update(showMask: true)
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        display.update(showMask: false)
        XCTAssertEqual(controller.maskVisibilityMode, 1)
        display.restore()
        XCTAssertEqual(controller.maskVisibilityMode, 1)
        XCTAssertTrue(controller.showMaskOverlay)
    }

    func testApplyFreezesRequestsAndPersistsFeatherOnceWithDurableUndoRedo() throws {
        let session = try makeSession()
        let preview = try request(session, amount: 1)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        let oldID = layer.maskUUID
        let apply = try request(session, amount: 3, applying: true)
        XCTAssertTrue(session.isApplying)
        XCTAssertNil(session.request(mode: .refine, amount: 90, applying: false, luminanceGuide: nil))
        XCTAssertNil(session.request(mode: .feather, amount: 90, applying: true, luminanceGuide: nil))
        XCTAssertFalse(session.showPreview(preview.process(), for: preview))
        let expected = apply.process().map { Float(UInt8((min(1, max(0, $0)) * 255).rounded())) / 255 }
        XCTAssertEqual(session.apply(apply.process(), for: apply), true)
        XCTAssertNil(session.apply(apply.process(), for: apply))
        XCTAssertEqual(layer.mask, expected)
        XCTAssertEqual(try savedLayer().mask, expected)
        XCTAssertNotEqual(layer.maskUUID, oldID)
        let bytes = try Data(contentsOf: file)
        session.cancel()
        XCTAssertEqual(layer.mask, expected)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.mask, original)
        XCTAssertEqual(try savedLayer().mask, original)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.mask, expected)
        XCTAssertEqual(try savedLayer().mask, expected)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testRefineUsesOriginalRatherThanCumulativelyRefiningPreview() throws {
        let session = try makeSession()
        let preview = try request(session, mode: .refine, amount: 20)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        let apply = try request(session, mode: .refine, amount: 60, applying: true)
        XCTAssertEqual(apply.mask, original)
        let expected = apply.process().map { Float(UInt8(($0 * 255).rounded())) / 255 }
        XCTAssertEqual(session.apply(apply.process(), for: apply), true)
        XCTAssertEqual(try savedLayer().mask, expected)
    }

    func testNativeFeatherGoldenSurvivesApplyUndoRedoAndDatabaseReopen() throws {
        // Genuine IC_MaskFeather Gray8 output for the fixture's 9x5 vertical
        // stripe, radius 3. This expectation is not derived from Request.process().
        let pixels = try XCTUnwrap(Data(base64Encoded: "FRgfJikmHxgVFRggJyonIBgVFRggJyonIBgVFRggJyonIBgVFRgfJikmHxgV"))
        let expected = pixels.map { Float($0) / 255 }
        let source = try XCTUnwrap(original)
        let originalID = try XCTUnwrap(layer.maskUUID)
        let session = try makeSession()
        let preview = try request(session, amount: 3)
        XCTAssertEqual(preview.process(), expected)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        XCTAssertEqual(layer.renderingMask, expected)
        XCTAssertEqual(try savedLayer().mask, source)
        let apply = try request(session, amount: 3, applying: true)
        XCTAssertEqual(session.apply(apply.process(), for: apply), true)
        let appliedID = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(appliedID, originalID)
        XCTAssertEqual(try savedLayer().mask, expected)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(try savedLayer().mask, source)
        XCTAssertEqual(try savedLayer().maskUUID, originalID)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(try savedLayer().mask, expected)
        XCTAssertEqual(try savedLayer().maskUUID, appliedID)
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let reopened = try savedLayer()
        XCTAssertEqual(reopened.mask, expected)
        XCTAssertEqual(reopened.maskSize, CGSize(width: 9, height: 5))
        XCTAssertEqual(reopened.maskUUID, appliedID)
    }

    func testFailedApplyRestoresBaselineRatherThanPreviewAndDoesNotCreateHistoryStep() throws {
        let session = try makeSession()
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER deny_refine BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT, 'refine denied'); END;")
        let apply = try request(session, applying: true)
        XCTAssertEqual(session.apply(apply.process(), for: apply), false)
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(variant.layers.last?.mask, original)
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertEqual(variant.layers.last?.maskUUID, id)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        XCTAssertNotNil(AppCommandCenter.shared.notice)
        session.cancel()
        XCTAssertEqual(variant.layers.last?.mask, original)
    }

    func testOtherEditsAreNeitherOverwrittenByLateApplyNorRestoredOnDismissal() throws {
        let session = try makeSession()
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        let apply = try request(session, applying: true)
        let edited = [Float](repeating: 1, count: 45)
        layer.setMask(edited, width: 9, height: 5)
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let bytes = try Data(contentsOf: file)
        XCTAssertEqual(session.apply(apply.process(), for: apply), false)
        session.cancel()
        XCTAssertEqual(layer.mask, edited)
        XCTAssertEqual(try savedLayer().mask, edited)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testReplacedLayerWithSameUUIDIsNotMutatedByCompletionOrCancel() throws {
        let session = try makeSession()
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        let apply = try request(session, applying: true)
        let replacement = LayerBase(uuid: layer.uuid, name: layer.name, context: nil)
        let edited = [Float](repeating: 0.75, count: 45)
        replacement.setMask(edited, width: 9, height: 5)
        variant.layers[variant.layers.count - 1] = replacement
        XCTAssertEqual(session.apply(apply.process(), for: apply), false)
        session.cancel()
        XCTAssertEqual(replacement.mask, edited)
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testInvalidResultsAndDeadVariantsAreRejectedWithoutMutatingOriginal() throws {
        let session = try makeSession()
        let preview = try request(session)
        XCTAssertFalse(session.showPreview([.nan], for: preview))
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(layer.mask, original)
        let second = try makeSession()
        let apply = try request(second, applying: true)
        variant.isAlive = false
        XCTAssertEqual(second.apply(apply.process(), for: apply), false)
        XCTAssertNil(MaskRefinementSession(variant: variant, layer: layer))
        XCTAssertEqual(try savedLayer().mask, original)
    }

    func testSavingOpacityDuringPreviewCannotPublishTemporaryMaskPixels() throws {
        let session = try makeSession()
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        XCTAssertNotEqual(layer.renderingMask, original)
        XCTAssertEqual(layer.mask, original)
        layer.opacity = 0.35
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertEqual(try savedLayer().opacity, 0.35)
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        session.cancel()
        XCTAssertEqual(layer.mask, original)
        XCTAssertEqual(layer.opacity, 0.35)
    }

    func testPreviewOwnershipCannotBeTakenOrClearedByAnotherSession() throws {
        let first = try makeSession(), second = try makeSession()
        let firstRequest = try request(first), secondRequest = try request(second)
        XCTAssertTrue(first.showPreview(firstRequest.process(), for: firstRequest))
        let displayed = layer.renderingMask
        XCTAssertNil(MaskRefinementSession(variant: variant, layer: layer))
        XCTAssertFalse(second.showPreview(secondRequest.process(), for: secondRequest))
        second.cancel()
        XCTAssertEqual(layer.renderingMask, displayed)
        first.cancel()
        XCTAssertEqual(layer.renderingMask, original)
    }

    func testBackgroundApplyCompletionAfterDismissalCannotReintroducePreviewOrSave() async throws {
        let session = try makeSession()
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        let apply = try request(session, applying: true)
        let bytes = try Data(contentsOf: file)
        session.cancel()
        let completed = expectation(description: "Dismissed worker completed")
        DispatchQueue.global(qos: .userInitiated).async {
            XCTAssertFalse(Thread.isMainThread)
            let processed = apply.process()
            DispatchQueue.main.async {
                XCTAssertNil(session.apply(processed, for: apply))
                completed.fulfill()
            }
        }
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertEqual(layer.renderingMask, original)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    private func makeSession() throws -> MaskRefinementSession {
        try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
    }

    private func request(_ session: MaskRefinementSession, mode: MaskRefinementSession.Mode = .feather,
                         amount: Double = 3, applying: Bool = false) throws -> MaskRefinementSession.Request {
        try XCTUnwrap(session.request(mode: mode, amount: amount, applying: applying, luminanceGuide: nil))
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
                                          context: ObjectContext())
    }

    private func savedLayer() throws -> LayerBase {
        try XCTUnwrap(try images().first?.primaryVariant?.layers.last)
    }
}
