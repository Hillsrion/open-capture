import AppCoreShared
import Combine
import ImageCore
import ImageIO
import SwiftUI
import XCTest
@testable import CaptureOneUI

final class ExportPanelTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let previous = COWorkspaceManager.persistenceDirectoryOverride
        COWorkspaceManager.persistenceDirectoryOverride = directory
        addTeardownBlock { COWorkspaceManager.persistenceDirectoryOverride = previous }
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testRecipeChangesReachSummaryAndSurviveLibraryReload() throws {
        let manager = OutputRecipeManager.defaultManager()
        let first = try XCTUnwrap(manager.primaryRecipe)
        let second = manager.recipes[1]
        var updates = 0
        let observation = manager.objectWillChange.sink { updates += 1 }
        defer { observation.cancel() }
        first.isEnabled = false
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(manager.activeRecipes.map(\.id), [second.id])
        first.outputSharpening.mode = .print
        first.outputSharpening.distanceUnit = .centimeters
        first.outputSharpening.viewingDistance = 32.5
        first.outputSharpening.amount = 140
        first.outputSharpening.threshold = 1.1
        first.cropMethod = .ignore
        XCTAssertEqual(updates, 7)
        let url = directory.appendingPathComponent("presets.plist")
        try manager.saveRecipes(to: url)
        try manager.loadRecipes(from: url)
        let loaded = try XCTUnwrap(manager.primaryRecipe)
        XCTAssertFalse(loaded.isEnabled)
        XCTAssertEqual(loaded.outputSharpening, first.outputSharpening)
        XCTAssertEqual(loaded.cropMethod, .ignore)
        XCTAssertEqual(manager.recipes[1].outputSharpening, ExportSharpening())
        let before = updates
        first.isEnabled = true
        XCTAssertEqual(updates, before)
        loaded.isEnabled = true
        XCTAssertEqual(updates, before + 1)
    }

    @MainActor
    func testSelectionUsesDocumentQueueAndSkipsUncheckedPrimary() throws {
        let commands = AppCommandCenter.shared
        let oldSelection = commands.selectedVariantsForExport
        let oldQueue = commands.batchQueue
        defer {
            commands.batchQueue = oldQueue
            commands.selectedVariantsForExport = oldSelection
        }
        let context = ObjectContext()
        let document = SessionBase(documentUUID: UUID().uuidString, type: 0, context: context)
        let other = SessionBase(documentUUID: UUID().uuidString, type: 0, context: context)
        let queue = commands.exportQueue(for: document)
        XCTAssertTrue(queue === commands.exportQueue(for: document))
        XCTAssertFalse(queue === commands.exportQueue(for: other))
        queue.pause()
        commands.batchQueue = queue
        let manager = OutputRecipeManager.defaultManager()
        for recipe in manager.recipes { recipe.outputFolder = directory.path }
        let controller = AdjustmentToolController()
        let panel = ExportProcessToolView(recipeManager: manager, batchQueue: queue, controller: controller)
        commands.selectedVariantsForExport = []
        panel.enqueue()
        XCTAssertTrue(queue.pendingJobs.isEmpty)
        let first = variant(in: context)
        let second = variant(in: context)
        controller.bind(to: first)
        commands.selectedVariantsForExport = [second, first]
        let independent = ExportProcessToolView(
            recipeManager: manager, batchQueue: commands.exportQueue(for: other), controller: controller
        )
        XCTAssertEqual(independent.variants.map(\.variantUUID), [first.variantUUID])
        manager.primaryRecipe?.isEnabled = false
        panel.enqueue()
        XCTAssertEqual(queue.pendingJobs.map(\.variant.variantUUID), [second.variantUUID, first.variantUUID])
        XCTAssertTrue(queue.pendingJobs.allSatisfy { $0.recipe === manager.recipes[1] })
        manager.recipes[1].isEnabled = false
        panel.enqueue()
        XCTAssertEqual(queue.pendingJobs.count, 2)
    }

    @MainActor
    func testExportFlushesPendingPhotoEditWithoutAddingRecipeToUndoStack() throws {
        let context = ObjectContext()
        let source = variant(in: context)
        let controller = AdjustmentToolController()
        controller.bind(to: source)
        let history = COUndoRedoManager.shared
        history.prepareHistory(for: source)
        defer { history.clearHistory(for: source) }
        let queue = BatchQueue()
        queue.pause()
        let manager = OutputRecipeManager.defaultManager()
        for recipe in manager.recipes { recipe.outputFolder = directory.path }
        let panel = ExportProcessToolView(recipeManager: manager, batchQueue: queue, controller: controller)
        controller.exposure = 0.75
        panel.enqueue()
        XCTAssertEqual(queue.pendingJobs.map(\.processSettings.exposure), [0.75, 0.75])
        manager.primaryRecipe?.outputSharpening.mode = .disableAll
        manager.primaryRecipe?.cropMethod = .ignore
        history.undo(for: source)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: source).exposure, 0)
        XCTAssertFalse(history.stack(for: source).canUndo)
        XCTAssertEqual(manager.primaryRecipe?.cropMethod, .ignore)
        XCTAssertEqual(queue.pendingJobs.map(\.processSettings.exposure), [0.75, 0.75])
        history.redo(for: source)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: source).exposure, 0.75)
    }

    @MainActor
    func testPausedTwoRecipeExportSharpensFinalPixelsAndLeavesCropUntouched() throws {
        let context = ObjectContext()
        let source = variant(in: context)
        try writeEdge(to: URL(fileURLWithPath: XCTUnwrap(source.image).path))
        let crop = CGRect(x: 0.25, y: 0, width: 0.5, height: 1)
        source.mcVariant?.setObject(crop, forKey: "ZCROP_RECT")
        let manager = OutputRecipeManager.defaultManager()
        let controller = AdjustmentToolController()
        controller.bind(to: source)
        let queue = BatchQueue()
        let panel = ExportProcessToolView(recipeManager: manager, batchQueue: queue, controller: controller)
        let sharp = manager.recipes[1]
        for (index, recipe) in manager.recipes.enumerated() {
            recipe.outputFolder = directory.path
            recipe.fileNameTokens = "edge-\(index)"
            recipe.format = .png
            recipe.scaleType = .width
            recipe.cropMethod = .ignore
        }
        for width in [128, 64] {
            queue.pause()
            for recipe in manager.recipes { recipe.scaleValue = Double(width) }
            sharp.outputSharpening.mode = .screen
            sharp.outputSharpening.amount = 150
            sharp.outputSharpening.radius = 1.5
            panel.enqueue()
            let pending = queue.pendingJobs
            XCTAssertEqual(pending.count, 2)
            XCTAssertTrue(pending.allSatisfy { $0.processSettings.geometry.cropRect == .zero })
            sharp.outputSharpening.mode = .none
            sharp.cropMethod = .respect
            sharp.scaleValue = 32
            XCTAssertEqual(pending.last?.exportSettings.outputSharpening.mode, .screen)
            let done = expectation(description: "Both files written")
            done.expectedFulfillmentCount = 2
            for job in pending {
                job.completionBlock = { item in
                    XCTAssertEqual(item.status, .completed, item.errorDescription ?? "")
                    done.fulfill()
                }
            }
            queue.resume()
            wait(for: [done], timeout: 15)
            let rows = try pending.map { try edgeSamples(path: $0.destinationPath, width: width) }
            guard rows.count == 2 else { return XCTFail("Missing output") }
            print("Output edge", width, rows)
            XCTAssertLessThan(rows[1][1], rows[0][1])
            XCTAssertGreaterThan(rows[1][2], rows[0][2])
            XCTAssertEqual(rows[1][0], rows[0][0])
            XCTAssertEqual(rows[1][3], rows[0][3])
            XCTAssertEqual(ExportTranslator().translate(variant: source, recipe: sharp).0.geometry.cropRect, crop)
            sharp.cropMethod = .ignore
        }
        XCTAssertEqual(source.mcVariant?.objectForKey("ZCROP_RECT") as? CGRect, crop)
        XCTAssertEqual(queue.completedJobs.count, 4)
    }

    private func variant(in context: ObjectContext) -> VariantBase {
        let id = UUID().uuidString
        let image = ImageBase(imageUUID: id, path: directory.appendingPathComponent(id + ".png").path, context: context)
        let value = VariantBase(variantUUID: id, image: image, context: context)
        value.mcVariant = MCVariant(dictionary: [:])
        return value
    }

    private func writeEdge(to url: URL) throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 256, height: 128, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in [0, 128] {
            ctx.setFillColor(gray: x == 0 ? 0.4 : 0.6, alpha: 1)
            ctx.fill(CGRect(x: x, y: 0, width: 128, height: 128))
        }
        let file = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
    }

    private func edgeSamples(path: String, width: Int) throws -> [Int] {
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(image.width, width)
        XCTAssertEqual(image.height, width / 2)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: 1, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: -image.height / 2, width: image.width, height: image.height))
        let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        return [4, width / 2 - 1, width / 2, width - 5].map { Int(bytes[$0 * 4]) }
    }
}
