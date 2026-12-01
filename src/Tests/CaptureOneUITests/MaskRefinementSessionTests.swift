import AppCoreShared
import CoreGraphics
import DataCore
import ImageCore
import ImageIO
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

    func testComputedLumaGuideCannotBeUsedByRefineOrLeaveItsPreviewBehind() throws {
        let source = MaskRefineGuideRenderer.Source(url: root.appendingPathComponent("not-read.png"),
            width: 9, height: 5, settings: IC_ProcessSettings(), destination: .computedLuma23)
        let session = try makeSession()
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        let bytes = try Data(contentsOf: file)
        XCTAssertNil(session.request(mode: .refine, amount: 1, applying: true, luminanceGuide: nil, guideSource: source))
        XCTAssertTrue(session.isFinished)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.mask, original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        // The native rounded-zero branch does not read any guide, so retain its
        // existing geometry/source bypass rather than forcing a decode here.
        let zero = try request(makeSession(), mode: .refine, amount: 0, guideSource: source)
        XCTAssertEqual(try zero.processChecked(), original)
    }

    func testReadOnlySourceCannotOpenOrPublishAPendingRefine() throws {
        variant.isReadOnly = true
        XCTAssertNil(MaskRefinementSession(variant: variant, layer: layer))
        variant.isReadOnly = false
        let session = try makeSession()
        let work = try request(session, applying: true)
        let bytes = try Data(contentsOf: file)
        variant.isReadOnly = true
        XCTAssertEqual(session.apply(work.process(), for: work), false)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(layer.mask, original)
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

    func testNativeRGBRefineGoldenSurvivesPreviewApplyUndoRedoAndDatabaseReopen() throws {
        try exerciseNativeRGBRefine(radius: 1, pixels: rgbRefineGolden())
    }

    func testNativeSparseDownsampledRGBGoldenSurvivesPreviewApplyUndoRedoAndReopen() throws {
        // CDrawBuf sparse output differs from static Run at radius 8. This
        // freezes original pixels and proves the document selects that path.
        let pixels = try XCTUnwrap(Data(base64Encoded:
            "GhobHBwcGxoZGhscHB0cHBsaGxwdHR0dHBwbHBwdHh4eHRwbHB0dHh4eHRwbHBwdHh4eHRwbGxwcHR0dHBsbGhscHBwcGxsaGRobGxsbGxoZ"))
        try exerciseNativeRGBRefine(radius: 8, pixels: pixels)
    }

    private func exerciseNativeRGBRefine(radius: Double, pixels: Data) throws {
        try installRGBRefineSource()
        let expected = pixels.map { Float($0) / 255 }
        let source = try XCTUnwrap(original)
        let sourcePixels = source.map { UInt8(($0 * 255).rounded()) }
        let originalID = try XCTUnwrap(layer.maskUUID)
        let originalBytes = try Data(contentsOf: file)
        let rgb = [UInt16](repeating: 8192, count: 81 * 3)
        let session = try makeSession()
        let preview = try request(session, mode: .refine, amount: radius, guideRGB16: rgb)
        let processedPreview = preview.process()
        XCTAssertEqual(processedPreview, expected)
        XCTAssertEqual(try preview.processChecked(), expected)
        XCTAssertTrue(session.showPreview(processedPreview, for: preview))
        XCTAssertEqual(layer.renderingMask, expected)
        XCTAssertEqual(layer.mask, source)
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)
        try assertPublishedMask(sourcePixels, maskUUID: originalID)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)

        let apply = try request(session, mode: .refine, amount: radius, applying: true, guideRGB16: rgb)
        XCTAssertEqual(apply.mask, source) // Apply starts from the original, not preview.
        XCTAssertEqual(apply.process(), expected)
        XCTAssertEqual(session.apply(apply.process(), for: apply), true)
        XCTAssertNil(session.apply(expected, for: apply))
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.mask, expected)
        let appliedID = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(appliedID, originalID)
        try assertPublishedMask(Array(pixels), maskUUID: appliedID)
        let appliedBytes = try Data(contentsOf: file)
        XCTAssertNotEqual(appliedBytes, originalBytes)

        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.mask, source)
        try assertPublishedMask(sourcePixels, maskUUID: originalID)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo) // Exactly one Apply history step.
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.mask, expected)
        try assertPublishedMask(Array(pixels), maskUUID: appliedID)
        XCTAssertEqual(try Data(contentsOf: file), appliedBytes)

        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        try assertPublishedMask(Array(pixels), maskUUID: appliedID)
        let reopenedVariant = try XCTUnwrap(try images().first?.primaryVariant)
        let reopenedLayer = try XCTUnwrap(reopenedVariant.layers.last)
        let reopenedSession = try XCTUnwrap(MaskRefinementSession(variant: reopenedVariant, layer: reopenedLayer))
        let reopenedRequest = try request(reopenedSession, mode: .refine, amount: radius, guideRGB16: rgb)
        XCTAssertEqual(reopenedRequest.mask, expected)
        reopenedSession.cancel()
        XCTAssertEqual(try Data(contentsOf: file), appliedBytes)
    }

    func testRGBRefineRequestFreezesMaskAndBothGuideArrays() throws {
        try installRGBRefineSource()
        var callerMask = try XCTUnwrap(original)
        layer.setMask(callerMask, width: 9, height: 9)
        var rgb = [UInt16](repeating: 8192, count: 81 * 3)
        var luminance = [Float](repeating: 0.25, count: 81)
        let session = try makeSession()
        let snapshot = try XCTUnwrap(session.request(mode: .refine, amount: 1, applying: false,
                                                     luminanceGuide: luminance, guideRGB16: rgb))
        callerMask[0] = 1
        rgb[0] = 65535
        rgb.removeLast()
        luminance[0] = .nan
        luminance.removeLast()
        XCTAssertEqual(snapshot.mask, original)
        XCTAssertEqual(snapshot.guideRGB16, [UInt16](repeating: 8192, count: 81 * 3))
        XCTAssertEqual(snapshot.luminanceGuide, [Float](repeating: 0.25, count: 81))
        XCTAssertEqual(snapshot.process(), try rgbRefineGolden().map { Float($0) / 255 })
        XCTAssertTrue(session.showPreview(snapshot.process(), for: snapshot))
        session.cancel()
        XCTAssertEqual(layer.mask, original)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testRGBRefineRequestsAcceptNativeRadiusRangeWithoutWideningLegacyUI() throws {
        let rgb = [UInt16](repeating: 8192, count: 45 * 3)
        let session = try makeSession()
        for amount: Double in [0, 0.49, 100, 100.01, 150, 300] {
            let snapshot = try request(session, mode: .refine, amount: amount, guideRGB16: rgb)
            XCTAssertEqual(snapshot.amount, amount)
            XCTAssertEqual(snapshot.guideRGB16, rgb)
        }
        session.cancel()
        for mode: MaskRefinementSession.Mode in [.refine, .feather] {
            let legacy = try makeSession()
            XCTAssertNotNil(legacy.request(mode: mode, amount: 100, applying: false, luminanceGuide: nil))
            XCTAssertNil(legacy.request(mode: mode, amount: 100.01, applying: false, luminanceGuide: nil))
            XCTAssertTrue(legacy.isFinished)
        }
        let featherWithRGB = try makeSession()
        XCTAssertNil(featherWithRGB.request(mode: .feather, amount: 150, applying: false,
                                           luminanceGuide: nil, guideRGB16: rgb))
        for amount: Double in [-1, 300.01, .nan, .infinity] {
            let invalid = try makeSession()
            XCTAssertNil(invalid.request(mode: .refine, amount: amount, applying: false,
                                        luminanceGuide: nil, guideRGB16: rgb))
            XCTAssertTrue(invalid.isFinished)
        }
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testInvalidRGBRequestsRejectPreviewAndApplyWithoutPublicationOrHistory() throws {
        let bytes = try Data(contentsOf: file)
        let id = layer.maskUUID
        let rgb = [UInt16](repeating: 8192, count: 45 * 3)
        for applying in [false, true] {
            for invalid: [UInt16] in [[], [8192], Array(rgb.dropLast()), rgb + [8192]] {
                let session = try makeSession()
                let preview = try request(session, mode: .refine, amount: 1, guideRGB16: rgb)
                XCTAssertTrue(session.showPreview(preview.process(), for: preview))
                XCTAssertNotEqual(layer.renderingMask, original)
                XCTAssertNil(session.request(mode: .refine, amount: 1, applying: applying,
                                             luminanceGuide: nil, guideRGB16: invalid))
                XCTAssertTrue(session.isFinished)
                XCTAssertFalse(session.isApplying)
                XCTAssertFalse(session.showPreview(preview.process(), for: preview))
                XCTAssertEqual(layer.mask, original)
                XCTAssertEqual(layer.renderingMask, original)
                XCTAssertNil(layer.maskPreviewOwner)
                XCTAssertEqual(layer.maskUUID, id)
                XCTAssertEqual(try savedLayer().mask, original)
                XCTAssertEqual(try savedLayer().maskUUID, id)
                XCTAssertEqual(try Data(contentsOf: file), bytes)
                XCTAssertFalse(COUndoRedoManager.shared.canUndo)
            }
        }
    }

    func testRGBRefineRoundedCopyRequestDoesNotReadMalformedGuide() throws {
        let bytes = try Data(contentsOf: file)
        let session = try makeSession()
        for radius: Double in [0, 0.1, Double(Float(0.5).nextDown)] {
            let preview = try request(session, mode: .refine, amount: radius, guideRGB16: [])
            XCTAssertEqual(preview.process(), original)
            XCTAssertTrue(session.showPreview(preview.process(), for: preview))
            XCTAssertEqual(layer.renderingMask, original)
        }
        session.cancel()
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testMissingGuideSourceCheckedFailureClearsOwnedPreviewWithoutPublicationOrHistory() throws {
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let source = guideSource()
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.url.path))
        for applying in [false, true] {
            let session = try makeSession()
            let preview = try request(session)
            XCTAssertTrue(session.showPreview(try preview.processChecked(), for: preview))
            XCTAssertNotEqual(layer.renderingMask, original)
            XCTAssertNotNil(layer.maskPreviewOwner)
            let failed = try request(session, mode: .refine, amount: 1, applying: applying,
                                     guideSource: source)
            XCTAssertEqual(session.isApplying, applying)
            XCTAssertThrowsError(try failed.processChecked()) {
                XCTAssertEqual($0 as? FullResolutionImageSource.LoadError, .missingFile(source.url))
            }
            XCTAssertTrue(session.isCurrent(failed))
            XCTAssertTrue(session.fail(failed))
            XCTAssertFalse(session.fail(failed))
            XCTAssertTrue(session.isFinished)
            XCTAssertFalse(session.isApplying)
            XCTAssertNil(session.apply(original, for: failed))
            XCTAssertFalse(session.showPreview(original, for: failed))
            XCTAssertEqual(variant.layers.last?.mask, original)
            XCTAssertEqual(layer.renderingMask, original)
            XCTAssertEqual(layer.maskSize, CGSize(width: 9, height: 5))
            XCTAssertNil(layer.maskPreviewOwner)
            XCTAssertEqual(layer.maskUUID, id)
            XCTAssertEqual(try savedLayer().mask, original)
            XCTAssertEqual(try savedLayer().maskUUID, id)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertFalse(COUndoRedoManager.shared.canUndo)
            XCTAssertFalse(COUndoRedoManager.shared.canRedo)
            session.cancel()
            XCTAssertEqual(layer.renderingMask, original)
        }
    }

    func testNonthrowingGuideFailureCannotPublishAnUnchangedSuccessfulEdit() throws {
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let session = try makeSession()
        let apply = try request(session, mode: .refine, amount: 1, applying: true, guideSource: guideSource())
        let result = apply.process()
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(session.apply(result, for: apply), false)
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(layer.mask, original)
        XCTAssertEqual(try savedLayer().maskUUID, id)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testStaleGuideSourceFailureCannotClearNewerPreview() throws {
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let session = try makeSession()
        let stale = try request(session, mode: .refine, amount: 1, guideSource: guideSource())
        let latest = try request(session, amount: 5)
        let expected = try latest.processChecked()
        XCTAssertTrue(session.showPreview(expected, for: latest))
        let owner = try XCTUnwrap(layer.maskPreviewOwner)
        XCTAssertThrowsError(try stale.processChecked())
        XCTAssertFalse(session.fail(stale))
        XCTAssertFalse(session.isFinished)
        XCTAssertTrue(session.isCurrent(latest))
        XCTAssertEqual(layer.maskPreviewOwner, owner)
        XCTAssertEqual(layer.renderingMask, expected)
        XCTAssertEqual(layer.mask, original)
        XCTAssertEqual(try savedLayer().maskUUID, id)
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        session.cancel()
        XCTAssertNil(layer.maskPreviewOwner)
    }

    func testDismissedGuideSourceFailureCannotClearAnotherSessionsPreview() throws {
        let first = try makeSession()
        let stale = try request(first, mode: .refine, amount: 1, applying: true,
                                guideSource: guideSource())
        first.cancel()
        let second = try makeSession()
        let latest = try request(second, amount: 5)
        let expected = try latest.processChecked()
        XCTAssertTrue(second.showPreview(expected, for: latest))
        let owner = try XCTUnwrap(layer.maskPreviewOwner)
        XCTAssertThrowsError(try stale.processChecked())
        XCTAssertFalse(first.fail(stale))
        XCTAssertEqual(layer.maskPreviewOwner, owner)
        XCTAssertEqual(layer.renderingMask, expected)
        XCTAssertTrue(second.isCurrent(latest))
        XCTAssertFalse(second.isFinished)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        second.cancel()
        XCTAssertEqual(layer.renderingMask, original)
    }

    func testGuideSourceGeometryMismatchCancelsBeforePreviewOrApplyWithoutPublication() throws {
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        for applying in [false, true] {
            for dimensions in [(5, 9), (9, 6), (0, 5), (16385, 5)] {
                let session = try makeSession()
                let preview = try request(session)
                XCTAssertTrue(session.showPreview(try preview.processChecked(), for: preview))
                let source = guideSource(width: dimensions.0, height: dimensions.1)
                XCTAssertNil(session.request(mode: .refine, amount: 0.5, applying: applying,
                                             luminanceGuide: nil, guideSource: source))
                XCTAssertTrue(session.isFinished)
                XCTAssertFalse(session.isApplying)
                XCTAssertFalse(session.isCurrent(preview))
                XCTAssertEqual(layer.renderingMask, original)
                XCTAssertNil(layer.maskPreviewOwner)
                XCTAssertEqual(layer.mask, original)
                XCTAssertEqual(layer.maskUUID, id)
                XCTAssertEqual(try savedLayer().mask, original)
                XCTAssertEqual(try savedLayer().maskUUID, id)
                XCTAssertEqual(try Data(contentsOf: file), bytes)
                XCTAssertFalse(COUndoRedoManager.shared.canUndo)
            }
        }
    }

    func testGuideSourceRoundedCopyDoesNotLoadMissingOrMismatchedGuide() throws {
        let bytes = try Data(contentsOf: file)
        let source = guideSource(width: 5, height: 9)
        for applying in [false, true] {
            for radius: Double in [0, 0.1, Double(Float(0.5).nextDown)] {
                let session = try makeSession()
                let snapshot = try request(session, mode: .refine, amount: radius, applying: applying,
                                           guideSource: source)
                XCTAssertTrue(snapshot.guideSource === source)
                XCTAssertEqual(try snapshot.processChecked(), original)
                XCTAssertEqual(snapshot.process(), original)
                XCTAssertEqual(session.isApplying, applying)
                if applying {
                    // Exercise checked Apply requests without publishing a no-op.
                    XCTAssertTrue(session.fail(snapshot))
                    XCTAssertFalse(session.isApplying)
                } else {
                    XCTAssertTrue(session.showPreview(try snapshot.processChecked(), for: snapshot))
                }
                session.cancel()
                XCTAssertEqual(layer.renderingMask, original)
                XCTAssertNil(layer.maskPreviewOwner)
            }
        }
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testFeatherWithGuideSourceIgnoresMissingGuideInBothProcessingPaths() throws {
        let pixels = try XCTUnwrap(Data(base64Encoded: "FRgfJikmHxgVFRggJyonIBgVFRggJyonIBgVFRggJyonIBgVFRgfJikmHxgV"))
        let expected = pixels.map { Float($0) / 255 }
        let bytes = try Data(contentsOf: file)
        let source = guideSource(width: 5, height: 9)
        let session = try makeSession()
        let preview = try request(session, guideSource: source)
        XCTAssertTrue(preview.guideSource === source)
        XCTAssertEqual(try preview.processChecked(), expected)
        XCTAssertEqual(preview.process(), expected)
        XCTAssertTrue(session.showPreview(try preview.processChecked(), for: preview))
        let apply = try request(session, applying: true, guideSource: source)
        XCTAssertEqual(try apply.processChecked(), expected)
        XCTAssertEqual(apply.process(), expected)
        XCTAssertTrue(session.isApplying)
        session.cancel()
        XCTAssertFalse(session.isApplying)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.renderingMask, original)
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testDecodedPNGGuideGeometryMismatchFailsCheckedApplyWithoutPublication() throws {
        let url = try writeGuidePNG(width: 5, height: 9)
        // The declared guide grid matches the mask, but the actual PNG does not.
        let source = guideSource(url: url)
        let bytes = try Data(contentsOf: file), id = layer.maskUUID
        let session = try makeSession()
        let preview = try request(session)
        XCTAssertTrue(session.showPreview(try preview.processChecked(), for: preview))
        let apply = try request(session, mode: .refine, amount: 1, applying: true, guideSource: source)
        XCTAssertTrue(session.isApplying)
        XCTAssertThrowsError(try apply.processChecked()) {
            XCTAssertEqual($0 as? MaskRefineGuideRenderer.Failure, .sourceDimensionsMismatch)
        }
        XCTAssertTrue(session.fail(apply))
        XCTAssertTrue(session.isFinished)
        XCTAssertFalse(session.isApplying)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.renderingMask, original)
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertEqual(try savedLayer().mask, original)
        XCTAssertEqual(try savedLayer().maskUUID, id)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testPNGGuideCheckedPreviewApplyReusesCacheAndSurvivesGroupedUndoRedoAndReopen() throws {
        try installRGBRefineSource()
        let url = try writeGuidePNG(width: 9, height: 9)
        let settings = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: layer))
        let guide = MaskRefineGuideRenderer.Source(url: url, width: 9, height: 9, settings: settings)
        let source = try XCTUnwrap(original)
        let sourcePixels = source.map { UInt8(($0 * 255).rounded()) }
        let originalID = try XCTUnwrap(layer.maskUUID)
        let originalBytes = try Data(contentsOf: file)
        let session = try makeSession()
        let preview = try request(session, mode: .refine, amount: 1, guideSource: guide)
        XCTAssertTrue(preview.guideSource === guide)
        XCTAssertNil(preview.guideRGB16)
        let processed = try preview.processChecked()
        let rendered = try guide.load()
        XCTAssertEqual(rendered.width, 9)
        XCTAssertEqual(rendered.height, 9)
        XCTAssertEqual(rendered.rgb16.count, 81 * 3)
        XCTAssertGreaterThan(Set(rendered.rgb16).count, 3)
        let expectedPixels = try NativeDrawingMaskRefine.refineDrawing(
            NativeMaskArchive.Raster(width: 9, height: 9, pixels: sourcePixels),
            guideRGB16: rendered.rgb16, radius: 1
        ).pixels
        let expected = expectedPixels.map { Float($0) / 255 }
        XCTAssertEqual(processed, expected)
        XCTAssertNotEqual(processed, source)
        XCTAssertEqual(preview.process(), expected)
        XCTAssertTrue(session.showPreview(processed, for: preview))
        XCTAssertEqual(layer.renderingMask, expected)
        XCTAssertEqual(layer.mask, source)
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)
        try assertPublishedMask(sourcePixels, maskUUID: originalID)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)

        // Later slider and Apply requests must share the first decoded guide.
        try FileManager.default.removeItem(at: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try guide.load().rgb16, rendered.rgb16)
        let latest = try request(session, mode: .refine, amount: 2, guideSource: guide)
        XCTAssertTrue(latest.guideSource === guide)
        XCTAssertTrue(session.showPreview(try latest.processChecked(), for: latest))
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)
        let apply = try request(session, mode: .refine, amount: 1, applying: true, guideSource: guide)
        XCTAssertTrue(apply.guideSource === guide)
        XCTAssertEqual(apply.mask, source)
        XCTAssertTrue(session.isApplying)
        XCTAssertEqual(try apply.processChecked(), expected)
        XCTAssertEqual(session.apply(try apply.processChecked(), for: apply), true)
        XCTAssertNil(session.apply(expected, for: apply))
        XCTAssertTrue(session.isFinished)
        XCTAssertFalse(session.isApplying)
        XCTAssertNil(layer.maskPreviewOwner)
        let appliedID = try XCTUnwrap(layer.maskUUID)
        XCTAssertNotEqual(appliedID, originalID)
        XCTAssertEqual(layer.mask, expected)
        try assertPublishedMask(expectedPixels, maskUUID: appliedID)
        let appliedBytes = try Data(contentsOf: file)
        XCTAssertNotEqual(appliedBytes, originalBytes)

        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.mask, source)
        try assertPublishedMask(sourcePixels, maskUUID: originalID)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        XCTAssertTrue(COUndoRedoManager.shared.canRedo)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(variant.layers.last?.mask, expected)
        try assertPublishedMask(expectedPixels, maskUUID: appliedID)
        XCTAssertFalse(COUndoRedoManager.shared.canRedo)
        XCTAssertEqual(try Data(contentsOf: file), appliedBytes)

        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        try assertPublishedMask(expectedPixels, maskUUID: appliedID)
        let reopenedVariant = try XCTUnwrap(try images().first?.primaryVariant)
        let reopenedLayer = try XCTUnwrap(reopenedVariant.layers.last)
        let reopenedSession = try XCTUnwrap(MaskRefinementSession(variant: reopenedVariant, layer: reopenedLayer))
        let reopened = try request(reopenedSession, mode: .refine, amount: 0, guideSource: guide)
        XCTAssertEqual(reopened.mask, expected)
        XCTAssertEqual(try reopened.processChecked(), expected)
        reopenedSession.cancel()
        XCTAssertEqual(try Data(contentsOf: file), appliedBytes)
    }

    func testUnsupportedRGBRasterGeometryCancelsBeforeApplyWithoutPublishing() throws {
        let bytes = try Data(contentsOf: file)
        let id = layer.maskUUID
        let pixels = [Float](repeating: 0.1234, count: 16385)
        layer.setMask(pixels, width: 16385, height: 1)
        let session = try makeSession()
        XCTAssertNil(session.request(mode: .refine, amount: 1, applying: true,
                                    luminanceGuide: nil,
                                    guideRGB16: [UInt16](repeating: 8192, count: pixels.count * 3)))
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(layer.mask, pixels)
        XCTAssertEqual(layer.maskUUID, id)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testRGBRefineFailedSQLPublicationRestoresOriginalFileAndCreatesNoUndoStep() throws {
        try installRGBRefineSource()
        let session = try makeSession()
        let rgb = [UInt16](repeating: 8192, count: 81 * 3)
        let bytes = try Data(contentsOf: file)
        let id = try XCTUnwrap(layer.maskUUID)
        let source = try XCTUnwrap(original)
        let preview = try request(session, mode: .refine, amount: 1, guideRGB16: rgb)
        XCTAssertTrue(session.showPreview(preview.process(), for: preview))
        XCTAssertNotEqual(layer.renderingMask, source)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER deny_rgb_refine BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT, 'RGB refine denied'); END;")
        let apply = try request(session, mode: .refine, amount: 1, applying: true, guideRGB16: rgb)
        XCTAssertEqual(apply.process(), try rgbRefineGolden().map { Float($0) / 255 })
        XCTAssertEqual(session.apply(apply.process(), for: apply), false)
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(variant.layers.last?.mask, source)
        try assertPublishedMask(source.map { UInt8(($0 * 255).rounded()) }, maskUUID: id)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        XCTAssertNotNil(AppCommandCenter.shared.notice)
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

    // MARK: - The measured compound/parametric parity (Main presentDialog +
    // closeDialogIfPossible + refreshMaskWith{Refine,Feather})

    private func installCompoundFixture(gradientChild: Bool) throws
        -> (asset: NativeMaskAsset, composedBefore: [Float],
            rasterA: NativeMaskArchive.Raster, rasterB: NativeMaskArchive.Raster) {
        let compoundRoot = UUID(), sourceA = UUID(), sourceB = UUID(),
            copyA = UUID(), copyB = UUID()
        let rasterA = NativeMaskArchive.Raster(width: 9, height: 5,
            pixels: (0..<45).map { UInt8(30 + $0 % 97) })
        let rasterB = NativeMaskArchive.Raster(width: 9, height: 5,
            pixels: Array(repeating: 200, count: 45))
        var archive: NativeMaskArchive
        if gradientChild {
            // The measured gradient-child fixture (the magic-brush
            // procedural compound): a linear-gradient primitive child in
            // front of a drawing child - the gradient is the SELECTED
            // first component (maskType 3, isParametric).
            let words: [Float] = [2, 3, 14, 9, 0.5]
            let parameters = NativeMaskArchive.ProceduralParameters(
                kind: .linear, data: Data(words.flatMap { value in
                    (0..<4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) } }))
            archive = try NativeMaskArchive.drawingMasks([.init(id: sourceA, raster: rasterA)])
            archive = try archive.settingProceduralMask(.init(id: sourceB, width: 9, height: 5,
                                                              parameters: parameters))
            archive = try archive.composingMask(compoundRoot, components: [
                .init(sourceID: sourceB, id: copyB),
                .init(sourceID: sourceA, id: copyA)
            ])
        } else {
            archive = try NativeMaskArchive.drawingMasks([
                .init(id: sourceA, raster: rasterA), .init(id: sourceB, raster: rasterB)])
            archive = try archive.composingMask(compoundRoot, components: [
                .init(sourceID: sourceA, id: copyA),
                .init(sourceID: sourceB, id: copyB, composition: .init(opacity: 0.5, mode: .add))
            ])
        }
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: archive, id: compoundRoot))
        variant.isModified = true
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        COUndoRedoManager.shared.clearHistory(for: variant)
        // The native persistence re-stamps every root and component UUID on
        // each save (cloningMaskIDs, LayerMaskPersistence 0x75), so every
        // post-save graph assertion reads the LIVE asset's own identifiers.
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        return (asset, try XCTUnwrap(layer.mask), rasterA, rasterB)
    }

    /// A compound layer's flat `mask` is only its derived coverage; the
    /// session's input is the SELECTED component (selectedMaskForOperationClass
    /// 6/7), and Apply rewrites THAT component through the archive
    /// (maskByUpdatingOrAddingComponent:) - the other children keep their
    /// coverage and the recomposed root replaces the layer's asset.
    func testCompoundFeatherRefinesTheSelectedComponentThroughTheArchive() throws {
        let (assetBefore, composedBefore, rasterA, rasterB) = try installCompoundFixture(gradientChild: false)
        let graphBefore = try XCTUnwrap(try assetBefore.archive.compositeMask(for: assetBefore.id))
        let selectedBefore = try graphBefore.components[0].archive
            .raster(for: graphBefore.components[0].id).pixels
        XCTAssertNotEqual(composedBefore, selectedBefore.map { Float($0) / 255 },
                          "the flat coverage is the composition, not the selected component")

        let session = try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
        let apply = try request(session, applying: true)
        let processed = apply.process()
        XCTAssertEqual(session.apply(processed, for: apply), true)

        let assetAfter = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(assetAfter, assetBefore)
        let graph = try XCTUnwrap(try assetAfter.archive.compositeMask(for: assetAfter.id))
        XCTAssertEqual(graph.components.count, 2)
        XCTAssertEqual(try graph.components[0].archive.raster(for: graph.components[0].id).pixels,
                       processed.map { UInt8((min(1, max(0, $0)) * 255).rounded()) },
                       "the selected component carries the refined raster")
        XCTAssertEqual(try graph.components[1].archive.raster(for: graph.components[1].id).pixels, rasterB.pixels,
                       "the other component keeps its coverage")
        XCTAssertNotEqual(layer.mask, composedBefore)
        XCTAssertEqual(layer.mask, assetAfter.raster.pixels.map { Float($0) / 255 })
        XCTAssertTrue(COUndoRedoManager.shared.canUndo)
        // The published stack reopens with the refined asset.
        XCTAssertEqual(try savedLayer().mask, layer.mask)
        COUndoRedoManager.shared.undo(for: variant)
        // The undo restores the stack as NEW runtime objects (the native
        // persistence re-stamps UUIDs per save), so the restored asset is
        // compared canonically: the composed coverage and the components'
        // pre-refine rasters.
        let restored = try XCTUnwrap(variant.layers.last?.nativeMaskAsset)
        XCTAssertEqual(restored.raster.pixels, assetBefore.raster.pixels)
        let restoredGraph = try XCTUnwrap(try restored.archive.compositeMask(for: restored.id))
        XCTAssertEqual(restoredGraph.components.count, 2)
        XCTAssertEqual(try restoredGraph.components[0].archive
            .raster(for: restoredGraph.components[0].id).pixels, selectedBefore)
        XCTAssertEqual(try restoredGraph.components[1].archive
            .raster(for: restoredGraph.components[1].id).pixels, rasterB.pixels)
        XCTAssertEqual(try savedLayer().mask, composedBefore)
    }

    /// The compound PREVIEW shows the composed coverage with the refined
    /// component substituted; the canonical mask and the immutable asset
    /// stay untouched, and a cancellation clears the preview.
    func testCompoundPreviewShowsComposedCoverageAndCancelLeavesAssetUntouched() throws {
        let (assetBefore, composedBefore, _, rasterB) = try installCompoundFixture(gradientChild: false)

        let session = try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
        let preview = try request(session)
        let processed = preview.process()
        XCTAssertTrue(session.showPreview(processed, for: preview))
        // The composed substitution law (the first enabled child copies,
        // each subsequent enabled child blends in list order).
        let refinedA = processed.map { UInt8((min(1, max(0, $0)) * 255).rounded()) }
        let expectedComposed = try NativeMaskCompositionParameters.blending(
            rasterB.pixels, over: refinedA, mode: .add)
        XCTAssertEqual(layer.renderingMask, expectedComposed.map { Float($0) / 255 })
        XCTAssertEqual(layer.mask, composedBefore, "the canonical mask is not the preview")
        XCTAssertEqual(layer.nativeMaskAsset, assetBefore, "the immutable asset is untouched")
        session.cancel()
        XCTAssertEqual(layer.renderingMask, composedBefore)
        XCTAssertEqual(layer.nativeMaskAsset, assetBefore)
        XCTAssertEqual(try savedLayer().mask, composedBefore)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    /// The measured Apply gate for a parametric SELECTION (isParametric: the
    /// {3,4} gradient kinds only): a DECLINE runs the cancel branch with no
    /// write, a PROCEED converts the gradient child into a drawing carrying
    /// the refined raster.
    func testCompoundGradientSelectionApplyDeclinesWithoutWritingAndProceedsThroughConversion() throws {
        let (assetBefore, _, rasterA, _) = try installCompoundFixture(gradientChild: true)
        let graphBefore = try XCTUnwrap(try assetBefore.archive.compositeMask(for: assetBefore.id))
        XCTAssertEqual(graphBefore.components[0].maskType, 3, "the selected child is a linear gradient")

        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = {
            LocalAdjustmentsAlertResult(proceed: false, alertDisplayed: true)
        }
        defer { LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil }
        let declining = try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
        let declined = try request(declining, applying: true)
        XCTAssertEqual(declining.apply(declined.process(), for: declined), false,
                       "a declined rasterize alert writes nothing")
        XCTAssertEqual(layer.nativeMaskAsset, assetBefore)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, assetBefore)

        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = {
            LocalAdjustmentsAlertResult(proceed: true, alertDisplayed: true)
        }
        let session = try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
        let apply = try request(session, applying: true)
        let processed = apply.process()
        XCTAssertEqual(session.apply(processed, for: apply), true)

        let assetAfter = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(assetAfter, assetBefore)
        let graph = try XCTUnwrap(try assetAfter.archive.compositeMask(for: assetAfter.id))
        XCTAssertEqual(graph.components[0].maskType, 0, "the gradient child converted into a drawing")
        XCTAssertEqual(try graph.components[0].archive.raster(for: graph.components[0].id).pixels,
                       processed.map { UInt8((min(1, max(0, $0)) * 255).rounded()) },
                       "the drawing child carries the refined raster")
        XCTAssertEqual(try graph.components[1].archive.raster(for: graph.components[1].id).pixels, rasterA.pixels)
        XCTAssertTrue(COUndoRedoManager.shared.canUndo)
        COUndoRedoManager.shared.undo(for: variant)
        // The restored stack's asset re-stamps its UUIDs per save; compare
        // the restored gradient child canonically.
        let restored = try XCTUnwrap(variant.layers.last?.nativeMaskAsset)
        let restoredGraph = try XCTUnwrap(try restored.archive.compositeMask(for: restored.id))
        XCTAssertEqual(restoredGraph.components[0].maskType, 3, "undo restores the gradient child")
        XCTAssertEqual(try restoredGraph.components[0].archive
            .raster(for: restoredGraph.components[0].id).pixels,
                       try graphBefore.components[0].archive
            .raster(for: graphBefore.components[0].id).pixels)
        XCTAssertEqual(try restoredGraph.components[1].archive
            .raster(for: restoredGraph.components[1].id).pixels, rasterA.pixels)
    }

    /// The flat parametric primitive takes the same measured gate: the
    /// silent coverage feeds the preview, Apply asks the rasterize alert, a
    /// decline writes nothing, and a proceed replaces the gradient WITH the
    /// refined drawing - the parametric editing state clears so the next
    /// gradient evaluation cannot wipe the refine off the layer.
    func testFlatGradientFeatherAsksRasterizeAlertAndClearsParametricStateOnProceed() throws {
        variant.activeLayerIndex = variant.layers.count - 1
        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.8, y: 0.4), end: CGPoint(x: 0.1, y: 0.3)),
            to: variant))
        let parameters = try XCTUnwrap(layer.nativeProceduralParameters)
        XCTAssertNotNil(layer.linearGradient)
        COUndoRedoManager.shared.clearHistory(for: variant)
        let gradientCoverage = try XCTUnwrap(layer.mask)

        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = {
            LocalAdjustmentsAlertResult(proceed: false, alertDisplayed: true)
        }
        defer { LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil }
        let declining = try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
        let declined = try request(declining, applying: true)
        XCTAssertEqual(declining.apply(declined.process(), for: declined), false,
                       "a declined rasterize alert writes nothing")
        XCTAssertEqual(layer.nativeProceduralParameters, parameters)
        XCTAssertNotNil(layer.linearGradient)
        XCTAssertEqual(layer.mask, gradientCoverage)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)

        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = {
            LocalAdjustmentsAlertResult(proceed: true, alertDisplayed: true)
        }
        let session = try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
        let apply = try request(session, applying: true)
        XCTAssertEqual(session.apply(apply.process(), for: apply), true)
        XCTAssertNil(layer.nativeProceduralParameters, "the parametric state cleared")
        XCTAssertNil(layer.linearGradient)
        XCTAssertNil(layer.radialGradient)
        XCTAssertEqual(layer.mask?.count, gradientCoverage.count)
        XCTAssertTrue(COUndoRedoManager.shared.canUndo)
        COUndoRedoManager.shared.undo(for: variant)
        let restored = try XCTUnwrap(variant.layers.last)
        XCTAssertEqual(restored.nativeProceduralParameters, parameters, "undo restores the gradient")
        XCTAssertEqual(restored.linearGradient != nil, true)
        XCTAssertEqual(restored.mask, gradientCoverage)
    }

    /// A Cover layer's asset is not a refinable mask selection: the session
    /// refuses (the measured coverMetadata seam; the original's repair
    /// layers carry their own editing surface).
    func testCoverLayerSessionIsRefused() throws {
        let bytes = try XCTUnwrap(Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbyAiAANIZHIAIv8Y" +
            "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTEx" +
            "MTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
            "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAIA//4K////BUNvdmVyACIA////A0hkcgAi/wwCAAAA" +
            "AgAAAAAAAAD+Ff4j/kNJ/kN8//8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA" +
            "/gj+N/5FbQ=="))
        let id = try XCTUnwrap(UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
        let archive = try NativeMaskArchive(data: bytes).clearingCoverDrawing(for: id)
        let asset = try NativeMaskAsset(archive: archive, id: id)
        XCTAssertNotNil(asset.coverMetadata)
        let coverVariant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: nil)
        let coverLayer = LayerBase(uuid: UUID().uuidString, name: "Heal", type: .heal, context: nil)
        coverLayer.setNativeMaskAsset(asset)
        coverVariant.layers.append(coverLayer)
        coverVariant.activeLayerIndex = 0
        XCTAssertNil(MaskRefinementSession(variant: coverVariant, layer: coverLayer))
    }

    private func makeSession() throws -> MaskRefinementSession {
        try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
    }

    private func request(_ session: MaskRefinementSession, mode: MaskRefinementSession.Mode = .feather,
                         amount: Double = 3, applying: Bool = false,
                         guideRGB16: [UInt16]? = nil,
                         guideSource: MaskRefineGuideRenderer.Source? = nil) throws -> MaskRefinementSession.Request {
        try XCTUnwrap(session.request(mode: mode, amount: amount, applying: applying,
                                     luminanceGuide: nil, guideRGB16: guideRGB16, guideSource: guideSource))
    }

    private func guideSource(url: URL? = nil, width: Int = 9, height: Int = 5) -> MaskRefineGuideRenderer.Source {
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        return MaskRefineGuideRenderer.Source(url: url ?? root.appendingPathComponent("missing-guide.png"),
                                             width: width, height: height, settings: settings)
    }

    private func writeGuidePNG(width: Int, height: Int) throws -> URL {
        var pixels = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                pixels.append(contentsOf: [UInt8(32 + x * 12), UInt8(48 + y * 10), UInt8(160 - x * 8), 255])
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8,
                                         bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let url = root.appendingPathComponent("guide-\(UUID().uuidString).png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func installRGBRefineSource() throws {
        // Native packs share one image geometry. Seed this temporary fixture
        // afresh at 9x9 rather than trying to resize its existing 9x5 archive.
        try FileManager.default.removeItem(at: file)
        layer.maskUUID = nil
        original = [Float](repeating: 0, count: 81)
        for y in 3...5 {
            for x in 3...5 { original[y * 9 + x] = 1 }
        }
        layer.setMask(original, width: 9, height: 9)
        variant.isModified = true
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    private func rgbRefineGolden() throws -> Data {
        // Independent original-engine reference, not Request.process() output:
        // 9x9 central 3x3 Gray8=255, RGB16=8192 in all channels, radius 1.
        let pixels = try XCTUnwrap(Data(base64Encoded:
            "AAAAAAAAAAAAAAMJExYTCQMAAAkcOUI5HAkAABM5cYRxORMAABZChJqEQhYAABM5cYRxORMAAAkcOUI5HAkAAAMJExYTCQMAAAAAAAAAAAAA"))
        XCTAssertEqual(pixels.count, 81)
        return pixels
    }

    private func assertPublishedMask(_ pixels: [UInt8], maskUUID: String) throws {
        let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows()
        XCTAssertEqual(rows.filter { $0["ZMASKUUID"] as? String == maskUUID }.count, 1)
        let archive = try NativeMaskArchive(data: Data(contentsOf: file))
        let raster = try archive.raster(for: XCTUnwrap(UUID(uuidString: maskUUID)))
        XCTAssertEqual(raster.width, 9)
        XCTAssertEqual(raster.height, 9)
        XCTAssertEqual(raster.pixels, pixels)
        let saved = try savedLayer()
        XCTAssertEqual(saved.maskUUID, maskUUID)
        XCTAssertEqual(saved.mask, pixels.map { Float($0) / 255 })
        XCTAssertEqual(saved.maskSize, CGSize(width: 9, height: 9))
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
                                          context: ObjectContext())
    }

    private func savedLayer() throws -> LayerBase {
        try XCTUnwrap(try images().first?.primaryVariant?.layers.last)
    }
}
