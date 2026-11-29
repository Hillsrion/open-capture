import AppCoreShared
import AppKit
import CoreImage
import DataCore
import ImageCore
import XCTest
import SwiftUI
@testable import CaptureOneUI

@MainActor
final class LumaRangeControllerTests: XCTestCase {
    private var directory: URL!
    private var databaseURL: URL!
    private var imageURL: URL!
    private var variant: VariantBase!
    private var layer: LayerBase!
    private var controller: AdjustmentToolController!
    private var oldVariant: VariantBase?
    private var oldMode = 2
    private var oldOverlay = false
    private var dialog: COLumaRangeViewController?
    private var maskURL: URL { directory.appendingPathComponent("CaptureOne/Settings1674/frame.png.comask") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LumaDialog-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        databaseURL = directory.appendingPathComponent("Session.cosessiondb")
        imageURL = directory.appendingPathComponent("frame.png")
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let source = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6)).cropped(to: CGRect(x: 0, y: 0, width: 9, height: 5))
        try CIContext().writePNGRepresentation(of: source, to: imageURL, format: .RGBA8, colorSpace: space)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "image", path: imageURL.path, fileName: imageURL.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = LayerBase(uuid: "drawing", name: "Drawing", context: nil)
        layer.setMask((0..<45).map { Float($0 * 5) / 255 }, width: 9, height: 5)
        variant.layers.append(layer); variant.activeLayerIndex = 1
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        controller = AdjustmentToolController.shared
        oldVariant = controller.currentVariant; oldMode = controller.maskVisibilityMode; oldOverlay = controller.showMaskOverlay
        controller.bind(to: variant)
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    override func tearDownWithError() throws {
        dialog?.cancel(); dialog = nil
        COUndoRedoManager.shared.clearHistory(for: variant)
        controller.currentVariant = oldVariant
        controller.setTransientMaskDisplay(mode: oldMode, overlay: oldOverlay)
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: directory)
    }

    func testOpeningUsesNativeDefaultsAndDisplayToggleIsNotAnAdjustment() async throws {
        let original = COVariantHistorySnapshot(variant: variant)
        let bytes = try Data(contentsOf: maskURL)
        let operation = open()
        try await settled(operation)
        XCTAssertNil(operation.processingError)
        XCTAssertEqual(try operation.currentParameters(), .nativeDefault)
        XCTAssertTrue(operation.isDisplayingMask)
        XCTAssertNotNil(layer.maskPreviewOwner)
        XCTAssertNil(layer.nativeMaskAsset)
        operation.isDisplayingMask = false
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(original.isEquivalent(to: COVariantHistorySnapshot(variant: variant)))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        operation.cancel()
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertTrue(operation.isFinished)
        XCTAssertTrue(original.isEquivalent(to: COVariantHistorySnapshot(variant: variant)))
    }

    func testApplyUsesLatestControlsAndPersistsEditableParametersWithOneUndoStep() async throws {
        let oldID = layer.maskUUID
        let operation = open()
        operation.rangeMin = 33; operation.rangeMax = 211
        operation.radius = 1.2; operation.sensitivity = 70; operation.isInverted = true
        operation.apply() // Apply while the initial preview is still in flight.
        try await settled(operation)
        XCTAssertNil(operation.processingError)
        XCTAssertTrue(operation.isFinished)
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let child = try XCTUnwrap(asset.archive.compositeMask(for: asset.id)?.components.last)
        let params = try XCTUnwrap(child.archive.cachedLumaMask(for: child.id)?.parameters)
        // The measured apply names the incoming Luma mask before the add
        // (uniqueSubmaskName:targetMask: over the SUBMASK_LUMA template).
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: child.nameData), "Luma Range 1")
        XCTAssertEqual(params.start, 33); XCTAssertEqual(params.end, 211)
        XCTAssertEqual(params.radius, 1.2); XCTAssertEqual(params.sensitivity, 70); XCTAssertTrue(params.inverted)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, asset)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertNil(variant.layers.last?.nativeMaskAsset)
        XCTAssertEqual(try savedLayer().maskUUID, oldID)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(try savedLayer().nativeMaskAsset, asset)
    }

    func testEditingLoadsSavedRawParametersAndRetainsPaddingWithoutReflectingThresholds() async throws {
        let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
        var raw = NativeLumaRangeParameters.nativeDefault.data
        raw.replaceSubrange(25..<28, with: [0x12, 0x34, 0x56])
        let params = try NativeLumaRangeParameters(data: raw)
        let mask = NativeMaskArchive.CachedLumaMask(id: UUID(), raster: .init(width: 9, height: 5,
            pixels: Array(repeating: 128, count: 45)), parameters: params)
        XCTAssertTrue(try LayerNativeMaskEditor.addLuma(mask, mode: .subtract, using: source, to: layer, in: variant))
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let component = try XCTUnwrap(asset.archive.compositeMask(for: asset.id)?.components.last)
        let operation = open(.edit(component.id))
        try await settled(operation)
        XCTAssertEqual(try operation.currentParameters(), params)
        operation.isInverted = true
        let changed = try operation.currentParameters()
        XCTAssertEqual(changed.start, params.start); XCTAssertEqual(changed.end, params.end)
        XCTAssertEqual(changed.data.suffix(3), Data([0x12, 0x34, 0x56]))
        XCTAssertTrue(changed.inverted)
        operation.cancel()
    }

    func testCancelOrVariantSwitchCannotPublishQueuedApply() async throws {
        let bytes = try Data(contentsOf: maskURL)
        let operation = open()
        operation.apply(); operation.cancel()
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        let next = open()
        controller.currentVariant = nil
        XCTAssertTrue(next.isFinished)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testMissingSourceReportsFailureRatherThanSavingThumbnailFallback() async throws {
        try FileManager.default.removeItem(at: imageURL)
        let bytes = try Data(contentsOf: maskURL)
        let operation = open()
        try await settled(operation)
        XCTAssertNotNil(operation.processingError)
        XCTAssertFalse(operation.canApply)
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testDisplayModeThreeHasNativeGrayscaleTitleAndRestoresWithoutHistory() async throws {
        controller.setTransientMaskDisplay(mode: 3)
        let snapshot = COVariantHistorySnapshot(variant: variant)
        let operation = open()
        try await settled(operation)
        XCTAssertEqual(operation.maskDisplayTitle, "Display Grayscale Mask")
        operation.isDisplayingMask = false
        XCTAssertFalse(controller.showMaskOverlay)
        operation.cancel()
        XCTAssertEqual(controller.maskVisibilityMode, 3)
        XCTAssertTrue(controller.showMaskOverlay)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(snapshot.isEquivalent(to: COVariantHistorySnapshot(variant: variant)))
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testFreshControllerViewportSetupCannotQueueAnAdjustmentOverFirstBoundVariant() async throws {
        let handler = COTetherCaptureService.shared.onVariantIngested
        defer { COTetherCaptureService.shared.onVariantIngested = handler }
        let fresh = AdjustmentToolController()
        fresh.bind(to: variant)
        let snapshot = COVariantHistorySnapshot(variant: variant)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(snapshot.isEquivalent(to: COVariantHistorySnapshot(variant: variant)))
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
        fresh.currentVariant = nil
    }

    func testDialogRendersOffscreenAtOriginalContentSize() throws {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: LumaRangeToolView(adjustmentController: controller))
        host.frame = CGRect(x: 0, y: 0, width: 392, height: 257)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, 392, accuracy: 1)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(bytes.count, 1000)
        try bytes.write(to: URL(fileURLWithPath: "/private/tmp/capture-luma-range-dialog.png"))
    }

    func testInspectorMountDoesNotAcquirePreviewOrChangeMaskDisplay() async throws {
        let snapshot = COVariantHistorySnapshot(variant: variant)
        let mode = controller.maskVisibilityMode, overlay = controller.showMaskOverlay
        let host = NSHostingView(rootView: LumaRangeInspectorLauncher(adjustmentController: controller))
        host.frame = CGRect(x: 0, y: 0, width: 392, height: 40); host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(controller.maskVisibilityMode, mode); XCTAssertEqual(controller.showMaskOverlay, overlay)
        XCTAssertTrue(snapshot.isEquivalent(to: COVariantHistorySnapshot(variant: variant)))
    }

    func testRealPendingAdjustmentIsFlushedBeforeLumaAndHasSeparateUndoStep() async throws {
        controller.exposure = 1.25
        let operation = open()
        operation.apply()
        try await settled(operation)
        XCTAssertNil(operation.processingError)
        XCTAssertNotNil(layer.nativeMaskAsset)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertNil(variant.layers.last?.nativeMaskAsset)
        XCTAssertEqual((variant.layers.last?.mcLayer?.objectForKey("ZEXPOSURE") as? Float), 1.25)
        XCTAssertTrue(COUndoRedoManager.shared.canUndo)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertNil(variant.layers.last?.mcLayer?.objectForKey("ZEXPOSURE"))
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testSecondDialogCannotReserveSourceOrChangeFirstDialogsDisplay() async throws {
        let first = open()
        XCTAssertNotNil(layer.maskPreviewOwner) // Reservation precedes worker completion.
        let second = COLumaRangeViewController(adjustmentController: controller)
        second.begin()
        XCTAssertNotNil(second.processingError)
        XCTAssertFalse(second.canApply)
        second.cancel()
        try await settled(first)
        XCTAssertNil(first.processingError)
        XCTAssertTrue(controller.showMaskOverlay)
        XCTAssertNotNil(layer.maskPreviewOwner)
        first.cancel()
        XCTAssertNil(layer.maskPreviewOwner)
    }

    func testNewHardwareLikeAdjustmentInvalidatesApplyBeforeItsDebouncedCommit() async throws {
        let bytes = try Data(contentsOf: maskURL)
        let mode = controller.maskVisibilityMode, overlay = controller.showMaskOverlay
        let operation = open()
        operation.apply()
        controller.exposure = 1.75
        XCTAssertTrue(operation.isFinished) // Synchronous, not after the16ms timer.
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(controller.maskVisibilityMode, mode)
        XCTAssertEqual(controller.showMaskOverlay, overlay)
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZMASK_VISIBILITY_MODE") as? Int, mode)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZSHOW_MASK_OVERLAY") as? Bool, overlay)
        XCTAssertEqual(layer.mcLayer?.objectForKey("ZEXPOSURE") as? Float, 1.75)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertNil(variant.layers.last?.mcLayer?.objectForKey("ZEXPOSURE"))
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testNewEmptyLayerHasOnlyTransientBlankSourceUntilNativeApplyThenDurableUndoRedo() async throws {
        let empty = LayerBase(uuid: "empty", name: "New Empty Layer", context: nil)
        variant.layers.append(empty); variant.activeLayerIndex = 2; layer = empty
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        controller.refreshToolValues(); COUndoRedoManager.shared.clearHistory(for: variant)
        let oldBytes = try Data(contentsOf: maskURL)
        let source = try LayerNativeMaskEditor.source(for: empty, in: variant)
        XCTAssertEqual(try source.raster(for: source.masks[0].id).pixels, Array(repeating: 0, count: 45))
        XCTAssertEqual(try LayerNativeMaskEditor.source(for: empty, in: variant).serialized(), source.serialized())
        let preview = open()
        try await settled(preview)
        XCTAssertNil(preview.processingError)
        XCTAssertNil(empty.mask); XCTAssertNil(empty.maskUUID)
        XCTAssertEqual(try Data(contentsOf: maskURL), oldBytes)
        preview.cancel()
        XCTAssertNil(empty.maskPreviewOwner)
        let apply = open()
        apply.apply(); try await settled(apply)
        XCTAssertNil(apply.processingError)
        let asset = try XCTUnwrap(empty.nativeMaskAsset)
        XCTAssertTrue(asset.raster.pixels.contains { $0 > 0 })
        let reopened = try XCTUnwrap(try images().first?.primaryVariant?.layers.last)
        XCTAssertEqual(reopened.nativeMaskAsset, asset)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertNil(variant.layers.last?.mask)
        XCTAssertNil(try images().first?.primaryVariant?.layers.last?.maskUUID)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(try images().first?.primaryVariant?.layers.last?.nativeMaskAsset, asset)
    }

    func testEmptyRuntimeLayerCannotOverwriteASavedBindingThatChangedBehindIt() throws {
        let oldID = try XCTUnwrap(layer.maskUUID)
        let empty = LayerBase(uuid: "empty", name: "Empty", context: nil)
        variant.layers.append(empty); variant.activeLayerIndex = 2
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
        let source = try LayerNativeMaskEditor.source(for: empty, in: variant)
        XCTAssertNotNil(source.masks.first)
        let rowID = try XCTUnwrap(empty.databaseRowID)
        let bytes = try Data(contentsOf: maskURL)
        try DataCoreManager.shared.execute(query: "UPDATE ZVARIANTLAYER SET ZMASKUUID='\(oldID)' WHERE Z_PK=\(rowID);")
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: empty, in: variant))
        XCTAssertNil(empty.mask); XCTAssertNil(empty.maskUUID)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    private func open(_ attachment: NativeLumaRangeMask.Attachment = .add(.add)) -> COLumaRangeViewController {
        dialog?.cancel()
        let result = COLumaRangeViewController(adjustmentController: controller, operation: attachment)
        dialog = result; result.begin(); return result
    }
    private func settled(_ operation: COLumaRangeViewController) async throws {
        for _ in 0..<300 {
            if !operation.isBusy { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("The bounded Luma worker did not finish")
    }
    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil)
    }
    private func savedLayer() throws -> LayerBase {
        try XCTUnwrap(try images().first?.primaryVariant?.layers.first { $0.type != .background })
    }
}
