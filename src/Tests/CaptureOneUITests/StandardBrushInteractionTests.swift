import XCTest
import AppCoreShared
import DataCore
@testable import CaptureOneUI

@MainActor
final class StandardBrushInteractionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        let controller = AdjustmentToolController.shared
        controller.zoomLevel = 1
        controller.viewportRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        controller.maskVisibilityMode = 0
        var settings = BrushSettings()
        settings.size = 20
        settings.hardness = 100
        settings.opacity = 100
        settings.flow = 100
        BrushSettingsManager.shared.drawBrushSettings = settings
        BrushSettingsManager.shared.eraseBrushSettings = settings
    }

    override func tearDown() {
        let controller = AdjustmentToolController.shared
        controller.zoomLevel = 1
        controller.viewportRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        controller.bind(to: nil)
        super.tearDown()
    }

    func testBrushRejectsLetterboxAndAppliesHardnessFalloffInsideImage() throws {
        let (image, variant, layer) = makeVariant(initialMask: [Float](repeating: 0, count: 41 * 21))
        var settings = BrushSettingsManager.shared.drawBrushSettings
        settings.hardness = 0
        settings.opacity = 50
        BrushSettingsManager.shared.drawBrushSettings = settings
        let brush = COStandardBrushController.shared

        brush.handleMouseDown(
            at: CGPoint(x: 50, y: 10),
            in: image,
            canvasSize: CGSize(width: 100, height: 100),
            mode: .draw
        )
        brush.handleMouseUp(to: variant)
        XCTAssertEqual(layer.mask?.max(), 0)

        brush.handleMouseDown(
            at: CGPoint(x: 50, y: 50),
            in: image,
            canvasSize: CGSize(width: 100, height: 100),
            mode: .draw
        )
        brush.handleMouseUp(to: variant)

        let mask = try XCTUnwrap(layer.mask)
        let center = mask[10 * 41 + 20]
        let softEdge = mask[10 * 41 + 23]
        XCTAssertEqual(center, 0.5, accuracy: 0.02)
        XCTAssertGreaterThan(softEdge, 0)
        XCTAssertLessThan(softEdge, center)
    }

    func testFlowBuildsUpWithoutExceedingStrokeOpacity() throws {
        let (image, variant, layer) = makeVariant(initialMask: [Float](repeating: 0, count: 41 * 21))
        var settings = BrushSettingsManager.shared.drawBrushSettings
        settings.flow = 25
        settings.opacity = 60
        BrushSettingsManager.shared.drawBrushSettings = settings
        let brush = COStandardBrushController.shared
        let center = CGPoint(x: 50, y: 50)

        brush.handleMouseDown(
            at: center,
            in: image,
            canvasSize: CGSize(width: 100, height: 100),
            mode: .draw
        )
        for _ in 0..<24 {
            brush.handleMouseDrag(
                at: center,
                in: image,
                canvasSize: CGSize(width: 100, height: 100),
                mode: .draw
            )
        }
        brush.handleMouseUp(to: variant)

        let value = try XCTUnwrap(layer.mask)[10 * 41 + 20]
        XCTAssertGreaterThan(value, 0.5)
        XCTAssertLessThanOrEqual(value, 0.601)
    }

    func testPressureScalesStrokeAndContinuousDragLeavesNoGaps() throws {
        let (image, variant, layer) = makeVariant(initialMask: [Float](repeating: 0, count: 41 * 21))
        var settings = BrushSettingsManager.shared.drawBrushSettings
        settings.size = 8
        settings.penPressureEnabled = true
        BrushSettingsManager.shared.drawBrushSettings = settings
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let brush = COStandardBrushController.shared

        brush.handleMouseDown(
            at: CGPoint(x: 20, y: 50),
            in: image,
            canvasSize: CGSize(width: 100, height: 100),
            mode: .draw,
            pressure: 0.5
        )
        brush.handleMouseDrag(
            at: CGPoint(x: 80, y: 50),
            in: image,
            canvasSize: CGSize(width: 100, height: 100),
            mode: .draw,
            pressure: 0.5
        )
        brush.handleMouseUp(to: variant)

        let mask = try XCTUnwrap(layer.mask)
        for x in 8...32 {
            XCTAssertGreaterThan(mask[10 * 41 + x], 0, "Gap at x=\(x)")
        }
        XCTAssertLessThanOrEqual(mask[10 * 41 + 20], 0.501)
        XCTAssertTrue(history.canUndo)

        history.undo(for: variant)
        XCTAssertEqual(variant.layers[0].mask?.max(), 0)
    }

    func testEraseUsesFlowAndOpacityAgainstStrokeStartMask() throws {
        let (image, variant, layer) = makeVariant(initialMask: [Float](repeating: 1, count: 41 * 21))
        var settings = BrushSettingsManager.shared.eraseBrushSettings
        settings.flow = 100
        settings.opacity = 40
        BrushSettingsManager.shared.eraseBrushSettings = settings
        let brush = COStandardBrushController.shared

        brush.handleMouseDown(
            at: CGPoint(x: 50, y: 50),
            in: image,
            canvasSize: CGSize(width: 100, height: 100),
            mode: .erase
        )
        brush.handleMouseUp(to: variant)

        XCTAssertEqual(try XCTUnwrap(layer.mask)[10 * 41 + 20], 0.6, accuracy: 0.02)
    }

    func testZoomAndViewportAreInvertedBeforeRasterizing() throws {
        let controller = AdjustmentToolController.shared
        controller.zoomLevel = 2
        controller.viewportRect = CGRect(x: 0, y: 0.25, width: 0.5, height: 0.5)
        let (image, variant, layer) = makeVariant(initialMask: [Float](repeating: 0, count: 41 * 21))
        let brush = COStandardBrushController.shared

        brush.handleMouseDown(
            at: CGPoint(x: 50, y: 50),
            in: image,
            canvasSize: CGSize(width: 100, height: 100),
            mode: .draw
        )
        brush.handleMouseUp(to: variant)

        let mask = try XCTUnwrap(layer.mask)
        XCTAssertGreaterThan(mask[10 * 41 + 10], 0)
        XCTAssertEqual(mask[10 * 41 + 20], 0, accuracy: 0.001)
    }

    func testCropIsInvertedBeforeRasterizingSourceMask() throws {
        let (image, variant, layer) = makeVariant(initialMask: [Float](repeating: 0, count: 41 * 21))
        variant.mcVariant?.setObject(
            CGRect(x: 0.5, y: 0, width: 0.5, height: 1),
            forKey: "ZCROP_RECT"
        )

        COStandardBrushController.shared.handleMouseDown(
            at: CGPoint(x: 50, y: 50),
            in: image,
            canvasSize: CGSize(width: 100, height: 100),
            mode: .draw
        )
        COStandardBrushController.shared.handleMouseUp(to: variant)

        let mask = try XCTUnwrap(layer.mask)
        XCTAssertGreaterThan(mask[10 * 41 + 30], 0)
        XCTAssertEqual(mask[10 * 41 + 20], 0, accuracy: 0.001)
    }

    func testClockwiseRotationIsInvertedBeforeRasterizingSourceMask() throws {
        let (image, variant, layer) = makeVariant(initialMask: [Float](repeating: 0, count: 41 * 21))
        variant.mcVariant?.setObject(90.0, forKey: "ZROTATION_ANGLE")

        COStandardBrushController.shared.handleMouseDown(
            at: CGPoint(x: 62.5, y: 50),
            in: image,
            canvasSize: CGSize(width: 100, height: 100),
            mode: .draw
        )
        COStandardBrushController.shared.handleMouseUp(to: variant)

        let mask = try XCTUnwrap(layer.mask)
        XCTAssertGreaterThan(mask[5 * 41 + 20], 0)
        XCTAssertEqual(mask[10 * 41 + 30], 0, accuracy: 0.001)
    }

    func testAttachedBrushStrokeReopensWithSamePixelsAndUndoRedoPersistsTheGroup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DurableBrush-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let document = root.appendingPathComponent("Session.cosessiondb")
        let original = root.appendingPathComponent("frame.nef")
        try Data([0]).write(to: original)
        try DataCoreManager.shared.createDatabase(at: document, for: 0)
        defer { DataCoreManager.shared.closeDatabase(); try? FileManager.default.removeItem(at: root) }
        let writer = DataCoreManager.shared.writer()
        let id = try writer.registerImportedImage(uuid: "durable-image", path: original.path, fileName: original.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "durable-variant", imagePK: id)
        let image = try XCTUnwrap(try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: document, context: nil).first)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = try XCTUnwrap(image.primaryVariant)
        let layer = LayerBase(uuid: "durable-layer", name: "Drawing", context: nil)
        layer.setMask(Array(repeating: 0, count: 41 * 21), width: 41, height: 21)
        variant.layers.append(layer)
        variant.activeLayerIndex = 1
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        defer { history.clearHistory(for: variant) }
        AdjustmentToolController.shared.bind(to: variant)
        let brush = COStandardBrushController.shared
        brush.handleMouseDown(at: CGPoint(x: 30, y: 50), in: image, canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseDrag(at: CGPoint(x: 70, y: 50), in: image, canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)
        let painted = try XCTUnwrap(layer.mask)
        XCTAssertNotNil(layer.maskUUID)
        XCTAssertTrue(painted.contains { $0 > 0 })
        func reopened() throws -> LayerBase {
            try XCTUnwrap(DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: document, context: nil).first?.primaryVariant?.layers.last)
        }
        XCTAssertEqual(try reopened().mask, painted)
        XCTAssertEqual(try reopened().maskUUID, layer.maskUUID)
        XCTAssertEqual(try reopened().maskSize, CGSize(width: 41, height: 21))
        history.undo(for: variant)
        XCTAssertEqual(try reopened().mask, Array(repeating: 0, count: 41 * 21))
        history.redo(for: variant)
        XCTAssertEqual(try reopened().mask, painted)
        // A failed second gesture must not record a successful stroke in history.
        AppCommandCenter.shared.notice = nil
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER reject_brush_write BEFORE UPDATE OF ZISMODIFIED ON ZVARIANT BEGIN SELECT RAISE(ABORT,'injected brush save failure'); END;")
        brush.handleMouseDown(at: CGPoint(x: 85, y: 50), in: image, canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        // beginGrouping may first synchronize SQL row identities restored by Redo;
        // the FAILED stroke itself must not append a post-operation history item.
        let failureBaseline = history.stack(for: variant).currentItem?.id
        brush.handleMouseUp(to: variant)
        XCTAssertEqual(variant.layers.last?.mask, painted)
        XCTAssertEqual(try reopened().mask, painted)
        XCTAssertEqual(history.stack(for: variant).currentItem?.id, failureBaseline)
        XCTAssertEqual(AppCommandCenter.shared.notice?.title, "Layer Save Error")
        AppCommandCenter.shared.notice = nil
        try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_brush_write;")

        // Reopening even the SAME database invalidates the in-flight edit. A
        // matching UUID is not sufficient evidence that this is the same document run.
        brush.handleMouseDown(at: CGPoint(x: 85, y: 50), in: image, canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        let generationBaseline = history.stack(for: variant).currentItem?.id
        try DataCoreManager.shared.openDatabase(at: document)
        brush.handleMouseUp(to: variant)
        XCTAssertEqual(variant.layers.last?.mask, painted)
        XCTAssertEqual(try reopened().mask, painted)
        XCTAssertEqual(history.stack(for: variant).currentItem?.id, generationBaseline)
        XCTAssertTrue(AppCommandCenter.shared.notice?.message.contains("document changed") == true)
        AppCommandCenter.shared.notice = nil
        XCTAssertEqual(try Data(contentsOf: original), Data([0]))
    }

    private func makeVariant(initialMask: [Float]) -> (ImageBase, VariantBase, LayerBase) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/brush-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: image,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(
            uuid: UUID().uuidString,
            name: "Adjustment",
            type: .adjustment,
            context: variant.managedObjectContext
        )
        layer.setMask(initialMask, width: 41, height: 21)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)
        return (image, variant, layer)
    }
}
