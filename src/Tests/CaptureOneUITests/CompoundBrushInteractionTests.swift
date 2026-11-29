import XCTest
import AppCoreShared
import UniformTypeIdentifiers
import DataCore
import ImageCore
@testable import CaptureOneUI

/// The compound brush through the controller: the measured native loop
/// (COMPOSITE_NOTES.md "Component editing") strokes the SELECTED component
/// and re-composes - the frozen component copies inside the root are the
/// render's input, so the commit rewrites the child raster through
/// settingComponentRaster and the layer's display cache becomes the
/// recomposed coverage.
@MainActor
final class CompoundBrushInteractionTests: XCTestCase {
    private let a = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let b = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let c = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    private let d = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
    private let root = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!

    private let first = NativeMaskArchive.Raster(
        width: 41, height: 21,
        pixels: (0..<(41 * 21)).map { UInt8(30 + $0 % 97) })
    private let second = NativeMaskArchive.Raster(
        width: 41, height: 21,
        pixels: (0..<(41 * 21)).map { UInt8(100 + $0 % 97) })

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

    private func makeCompoundVariant(selection: Int? = nil)
    throws -> (ImageBase, VariantBase, LayerBase, NativeMaskAsset) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/compound-brush-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Compound", type: .adjustment,
                               context: variant.managedObjectContext)
        let archive = try makeCompoundArchive(selection: selection)
        let asset = try NativeMaskAsset(archive: archive, id: root)
        layer.setNativeMaskAsset(asset)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)
        return (image, variant, layer, asset)
    }

    private func makeCompoundArchive(selection: Int?) throws -> NativeMaskArchive {
        let input = try NativeMaskArchive.drawingMasks([
            .init(id: a, raster: first), .init(id: b, raster: second)
        ])
        let nameData = try NativeMaskMetadata.settingSelectedSubmaskIndex(selection, in: Data())
        return try input.composingMask(root, components: [
            .init(sourceID: a, id: c),
            .init(sourceID: b, id: d, composition: .init(opacity: 0.5, mode: .add))
        ], nameData: selection == nil ? nil : nameData)
    }

    func testCompoundDrawStrokeEditsTheSelectedComponentAndRecomposes() throws {
        let (image, variant, layer, before) = try makeCompoundVariant()
        let brush = COStandardBrushController.shared

        brush.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                              canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(after.data, before.data)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components.map(\.id), [c, d])
        XCTAssertEqual(graph.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(graph.components.map(\.composition.mode), [.add, .add])
        let edited = try graph.components[0].archive.raster(for: c)
        XCTAssertNotEqual(edited.pixels, first.pixels)
        let center = 10 * 41 + 20
        XCTAssertGreaterThan(edited.pixels[center], first.pixels[center])
        // The other component's frozen copy is untouched.
        XCTAssertEqual(try graph.components[1].archive.raster(for: d), second)
        // The layer's display cache is the recomposed coverage.
        XCTAssertEqual(layer.mask, after.raster.pixels.map { Float($0) / 255 })
        XCTAssertEqual(layer.maskWidth, 41)
        XCTAssertEqual(layer.maskHeight, 21)
        // The coverage follows the measured blend law over the edited child.
        let expected = try NativeMaskCompositionParameters.blending(second.pixels, over: edited.pixels, mode: .add)
        XCTAssertEqual(after.raster.pixels, expected)
    }

    func testCompoundEraseStrokeMovesTheSelectedComponentTowardZero() throws {
        let (image, variant, layer, before) = try makeCompoundVariant()
        let brush = COStandardBrushController.shared

        brush.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                              canvasSize: CGSize(width: 100, height: 100), mode: .erase)
        brush.handleMouseUp(to: variant)

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(after.data, before.data)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: root))
        let edited = try graph.components[0].archive.raster(for: c)
        XCTAssertNotEqual(edited.pixels, first.pixels)
        let center = 10 * 41 + 20
        XCTAssertLessThan(edited.pixels[center], first.pixels[center])
        XCTAssertEqual(try graph.components[1].archive.raster(for: d), second)
        XCTAssertEqual(layer.mask, after.raster.pixels.map { Float($0) / 255 })
    }

    func testCompoundStrokeFollowsTheSelectedSubmaskIndex() throws {
        let (image, variant, layer, _) = try makeCompoundVariant(selection: 1)
        let brush = COStandardBrushController.shared

        brush.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                              canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)

        let graph = try XCTUnwrap(layer.nativeMaskAsset?.archive.compositeMask(for: root))
        // The SELECTED (second) component takes the stroke; the first stays frozen.
        XCTAssertEqual(try graph.components[0].archive.raster(for: c), first)
        let edited = try graph.components[1].archive.raster(for: d)
        XCTAssertNotEqual(edited.pixels, second.pixels)
        let expected = try NativeMaskCompositionParameters.blending(edited.pixels, over: first.pixels, mode: .add)
        XCTAssertEqual(layer.nativeMaskAsset?.raster.pixels, expected)
    }

    func testCompoundStrokeRefusesAProceduralSelectionWithoutRedirect() throws {
        // A procedural component cannot take the brush (the surgical rewrite
        // accepts only drawing children); the gesture no-ops without
        // redirecting to another layer and without touching the display cache.
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/compound-brush-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Compound", type: .adjustment,
                               context: variant.managedObjectContext)
        // A procedural top-level source composed as the FIRST component: the
        // default selection points at it, and the surgical rewrite refuses a
        // non-drawing child - the gesture must no-op without redirect.
        let words: [Float] = [2, 3, 14, 9, 0.5]
        let procedural = NativeMaskArchive.ProceduralParameters(
            kind: .linear, data: Data(words.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) } }))
        var archive = try NativeMaskArchive.drawingMasks([.init(id: a, raster: first)])
        archive = try archive.settingProceduralMask(.init(id: b, width: 41, height: 21,
                                                          parameters: procedural))
        archive = try archive.composingMask(root, components: [
            .init(sourceID: b, id: d), .init(sourceID: a, id: c)
        ])
        let asset = try NativeMaskAsset(archive: archive, id: root)
        layer.setNativeMaskAsset(asset)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)
        let coverage = layer.mask

        let brush = COStandardBrushController.shared
        brush.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                              canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)

        XCTAssertEqual(layer.nativeMaskAsset?.data, asset.data)
        XCTAssertEqual(layer.mask, coverage)
    }

    func testCompoundStrokeRefusesACachedLumaSelectionWithoutRedirect() throws {
        // The measured brush-path law (the oracle's compound-brush-luma
        // golden): a mode-0 BeginPath is REFUSED with status 202 on a flat
        // cached-Luma root AND on a compound containing a 257 child in
        // EITHER position - the engine's drawing mutation refuses the 257
        // (unlike the Magic Brush's deposit chain, where the compile ACCEPTS
        // the 257 and the flatten converts it). The app-level loop strokes
        // the SELECTED component's source handle, so a selected luma child
        // no-ops without redirect and without touching the display cache.
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/compound-brush-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Compound", type: .adjustment,
                              context: variant.managedObjectContext)
        let parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        let lumaRaster = NativeMaskArchive.Raster(width: 41, height: 21,
                                                  pixels: Array(repeating: 128, count: 41 * 21))
        var archive = try NativeMaskArchive.cachedLumaMasks([
            .init(id: b, raster: lumaRaster, parameters: parameters)
        ])
        let drawing = try NativeMaskArchive.drawingMasks([.init(id: a, raster: first)])
        let imported = try archive.importingMask(from: drawing, id: a)
        archive = try imported.archive.composingMask(root, components: [
            .init(sourceID: b, id: d), .init(sourceID: imported.idMap[a]!, id: c)
        ])
        let asset = try NativeMaskAsset(archive: archive, id: root)
        layer.setNativeMaskAsset(asset)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)
        let coverage = layer.mask

        let brush = COStandardBrushController.shared
        brush.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                              canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)

        XCTAssertEqual(layer.nativeMaskAsset?.data, asset.data)
        XCTAssertEqual(layer.mask, coverage)
        // The measured contrast: the Magic Brush's deposit chain ACCEPTS the
        // same selected luma child (the compile + the flatten replace it
        // with a drawing) - one deposit path, two chains, two laws.
        XCTAssertTrue(try XCTUnwrap(LayerNativeMaskEditor.editableDrawingComponent(
            for: layer, in: variant)).componentIsCachedLuma)
    }

    func testAutoMaskGateSuppressesTheFarColorOnTheCompoundComponent() throws {
        let edgeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("compound-automask-edge-\(UUID().uuidString).png")
        try writeColorEdgePNG(at: edgeURL, width: 200, height: 100, edgeX: 120)
        defer { try? FileManager.default.removeItem(at: edgeURL) }
        var settings = BrushSettings()
        settings.size = 40
        settings.hardness = 100
        settings.opacity = 100
        settings.flow = 100

        // The selected component starts at a visible nonzero level so the
        // gate's fallback (the pre-stroke value) is distinguishable from an
        // undeposited pixel.
        let baseline = NativeMaskArchive.Raster(width: 41, height: 21,
                                                pixels: Array(repeating: 60, count: 41 * 21))
        func makeEdgeCompound() throws -> (ImageBase, VariantBase, LayerBase) {
            let image = ImageBase(imageUUID: UUID().uuidString, path: edgeURL.path, context: nil)
            image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
            let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
            variant.mcVariant = MCVariant(dictionary: [:])
            let layer = LayerBase(uuid: UUID().uuidString, name: "Compound", type: .adjustment,
                                   context: variant.managedObjectContext)
            let input = try NativeMaskArchive.drawingMasks([.init(id: a, raster: baseline)])
            let archive = try input.composingMask(root, components: [.init(sourceID: a, id: c)])
            layer.setNativeMaskAsset(try NativeMaskAsset(archive: archive, id: root))
            variant.layers = [layer]
            variant.activeLayerIndex = 0
            AdjustmentToolController.shared.bind(to: variant)
            return (image, variant, layer)
        }
        func componentPixels(_ layer: LayerBase) throws -> [UInt8] {
            let asset = try XCTUnwrap(layer.nativeMaskAsset)
            let graph = try XCTUnwrap(asset.archive.compositeMask(for: asset.id))
            return try XCTUnwrap(graph.components.first).archive
                .raster(for: graph.components[0].id).pixels
        }

        // Plain control: auto-mask off, both colors receive the deposit.
        settings.autoMaskEnabled = false
        BrushSettingsManager.shared.drawBrushSettings = settings
        let plain = try makeEdgeCompound()
        COStandardBrushController.shared.handleMouseDown(
            at: CGPoint(x: 50, y: 50), in: plain.0, canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        COStandardBrushController.shared.handleMouseUp(to: plain.1)
        let plainPixels = try componentPixels(plain.2)
        XCTAssertGreaterThan(plainPixels[10 * 41 + 21], 200, "the plain stamp covers the reference side")
        XCTAssertGreaterThan(plainPixels[10 * 41 + 25], 200, "the plain stamp covers the far side")

        // Gated: the far color's pixels fall back to the pre-stroke component
        // value; the reference color keeps the deposit.
        settings.autoMaskEnabled = true
        BrushSettingsManager.shared.drawBrushSettings = settings
        let gated = try makeEdgeCompound()
        COStandardBrushController.shared.handleMouseDown(
            at: CGPoint(x: 50, y: 50), in: gated.0, canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        COStandardBrushController.shared.handleMouseUp(to: gated.1)
        let gatedPixels = try componentPixels(gated.2)
        XCTAssertEqual(gatedPixels[10 * 41 + 21], plainPixels[10 * 41 + 21],
                       "the reference color keeps the deposit")
        XCTAssertEqual(gatedPixels[10 * 41 + 25], 60,
                       "the far color falls back to the pre-stroke component value")
        XCTAssertEqual(gatedPixels[10 * 41 + 33], 60)
        XCTAssertEqual(plainPixels[10 * 41 + 33], 60)
    }

    private func writeColorEdgePNG(at url: URL, width: Int, height: Int, edgeX: Int) throws {
        let pixels = UnsafeMutableRawPointer.allocate(byteCount: width * height * 4, alignment: 1)
        defer { pixels.deallocate() }
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                pixels.storeBytes(of: UInt8(x < edgeX ? 255 : 0), toByteOffset: offset, as: UInt8.self)
                pixels.storeBytes(of: UInt8(0), toByteOffset: offset + 1, as: UInt8.self)
                pixels.storeBytes(of: UInt8(x < edgeX ? 0 : 255), toByteOffset: offset + 2, as: UInt8.self)
                pixels.storeBytes(of: UInt8(255), toByteOffset: offset + 3, as: UInt8.self)
            }
        }
        let context = try XCTUnwrap(CGContext(data: pixels, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    func testCompoundStrokePersistsUndoRedoAndReopensThroughTheDocument() throws {
        let sessionRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CompoundBrush-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: true)
        let document = sessionRoot.appendingPathComponent("Session.cosessiondb")
        let original = sessionRoot.appendingPathComponent("frame.nef")
        try Data([0]).write(to: original)
        try DataCoreManager.shared.createDatabase(at: document, for: 0)
        defer { DataCoreManager.shared.closeDatabase(); try? FileManager.default.removeItem(at: sessionRoot) }
        let writer = DataCoreManager.shared.writer()
        let id = try writer.registerImportedImage(uuid: "compound-image", path: original.path,
                                                  fileName: original.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "compound-variant", imagePK: id)
        let image = try XCTUnwrap(try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: document, context: nil).first)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = try XCTUnwrap(image.primaryVariant)
        let layer = LayerBase(uuid: "compound-layer", name: "Compound", context: nil)
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: makeCompoundArchive(selection: nil), id: root))
        variant.layers.append(layer)
        variant.activeLayerIndex = 1
        AdjustmentToolController.shared.bind(to: variant)
        // The compound exists in the document before the stroke, exactly like
        // an existing compound the user brushes. Every publication re-UUIDs
        // the stored asset, so the assertions compare DB forms only.
        XCTAssertTrue(MaskEditPersistence.commit(variant, restoring: COVariantHistorySnapshot(variant: variant),
                                                 expectedDatabaseGeneration: DataCoreManager.shared.databaseGeneration))
        func reopened() throws -> LayerBase {
            try XCTUnwrap(DatabaseImageLoader.loadImages(
                reader: DataCoreManager.shared.reader(), databaseURL: document, context: nil)
                .first?.primaryVariant?.layers.last)
        }
        func storedAsset() throws -> NativeMaskAsset {
            try XCTUnwrap(try reopened().nativeMaskAsset)
        }
        let persistedBefore = try storedAsset()
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        defer { history.clearHistory(for: variant) }
        let brush = COStandardBrushController.shared

        brush.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                              canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)

        let persistedAfter = try storedAsset()
        XCTAssertNotEqual(persistedAfter.data, persistedBefore.data)
        // Every publication of a native compound stores a fresh asset UUID
        // (the storage's identity law); the layer row tracks the current one.
        let graph = try XCTUnwrap(persistedAfter.archive.compositeMask(for: persistedAfter.id))
        XCTAssertEqual(graph.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(graph.components.map(\.composition.mode), [.add, .add])
        let editedComponent = try XCTUnwrap(graph.components.first)
        XCTAssertNotEqual(try editedComponent.archive.raster(for: editedComponent.id).pixels, first.pixels)
        XCTAssertEqual(try graph.components.last?.archive.raster(for: graph.components.last!.id), second)
        // The stored layer's display cache is the recomposed coverage.
        XCTAssertEqual(try reopened().mask, persistedAfter.raster.pixels.map { Float($0) / 255 })
        XCTAssertEqual(try reopened().maskUUID, persistedAfter.id.uuidString)

        history.undo(for: variant)
        XCTAssertEqual(try storedAsset(), persistedBefore)
        XCTAssertEqual(try reopened().mask, persistedBefore.raster.pixels.map { Float($0) / 255 })
        history.redo(for: variant)
        XCTAssertEqual(try storedAsset(), persistedAfter)
        XCTAssertEqual(try reopened().mask, persistedAfter.raster.pixels.map { Float($0) / 255 })
        XCTAssertEqual(try Data(contentsOf: original), Data([0]))
    }
}
