import XCTest
import AppCoreShared
import UniformTypeIdentifiers
import DataCore
import ImageCore
@testable import CaptureOneUI

/// The Magic Brush through the controller on a compound: the auto-mask
/// family (BeginPath mode 2) is REFUSED by ImageCore on a compound root -
/// the measured 202 law - so the gesture strokes the SELECTED drawing
/// component through the same component loop as the standard brush
/// (COMPOSITE_NOTES.md "The Magic Brush's compound modes"). The selection
/// becomes the component's coverage: draw replaces it, erase subtracts
/// from it (the flat Magic Brush's established port semantics carried to
/// the component), and the surgical child rewrite re-composes the root.
@MainActor
final class MagicBrushCompoundTests: XCTestCase {
    private let a = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let b = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let c = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    private let d = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
    private let root = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!

    // The compound sits at the luma analysis grid of the edge PNG (200x100,
    // the color edge at x = 120), so the selection commits without resample.
    private let width = 200, height = 100, edgeX = 120
    private var pixelCount: Int { width * height }

    private let first = NativeMaskArchive.Raster(
        width: 200, height: 100,
        pixels: (0..<(200 * 100)).map { UInt8(30 + $0 % 97) })
    private let second = NativeMaskArchive.Raster(
        width: 200, height: 100,
        pixels: Array(repeating: 200, count: 200 * 100))

    override func setUp() {
        super.setUp()
        let controller = AdjustmentToolController.shared
        controller.zoomLevel = 1
        controller.viewportRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        controller.maskVisibilityMode = 0
        // Tolerance 30 -> 0.3 over linearized luma: the white side (1.0) is
        // selected from a white sample, the black side (0.0) is rejected.
        COMagicBrushController.shared.settings.tolerance = 30
        COMagicBrushController.shared.settings.refineEdge = 0
    }

    override func tearDown() {
        COMagicBrushController.shared.settings.tolerance = 20
        COMagicBrushController.shared.settings.refineEdge = 0
        let controller = AdjustmentToolController.shared
        controller.zoomLevel = 1
        controller.viewportRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        controller.bind(to: nil)
        super.tearDown()
    }

    /// A hard color edge PNG at the component grid: x < edgeX is white
    /// (linear luma 1.0), the rest black (0.0).
    private func writeLumaEdgePNG(at url: URL) throws {
        let pixels = UnsafeMutableRawPointer.allocate(byteCount: width * height * 4, alignment: 1)
        defer { pixels.deallocate() }
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let value = UInt8(x < edgeX ? 255 : 0)
                pixels.storeBytes(of: value, toByteOffset: offset, as: UInt8.self)
                pixels.storeBytes(of: value, toByteOffset: offset + 1, as: UInt8.self)
                pixels.storeBytes(of: value, toByteOffset: offset + 2, as: UInt8.self)
                pixels.storeBytes(of: 255, toByteOffset: offset + 3, as: UInt8.self)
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

    private func makeCompoundVariant(imageURL: URL, selection: Int? = nil)
    throws -> (ImageBase, VariantBase, LayerBase, NativeMaskAsset) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: imageURL.path, context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": width, "ZHEIGHT": height])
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

    /// The selection preview lands on the main queue (the controller's async
    /// publish); the main run loop must spin before the mouse-up or the
    /// commit correctly treats the gesture as previewless and no-ops.
    private func landSelectionPreview() {
        let deadline = Date().addingTimeInterval(2)
        while COMagicBrushController.shared.currentSelectionPreview == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        XCTAssertNotNil(COMagicBrushController.shared.currentSelectionPreview,
                        "the magic brush selection preview never landed on the main queue")
    }

    /// The expected selection coverage: the white side of the color edge.
    private var edgeSelectionPixels: [UInt8] {
        (0..<pixelCount).map { ($0 % width) < edgeX ? 255 : 0 }
    }

    private func componentRaster(_ layer: LayerBase, index: Int, id: UUID) throws -> NativeMaskArchive.Raster {
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(asset.archive.compositeMask(for: asset.id))
        let component = try XCTUnwrap(graph.components[index])
        return try component.archive.raster(for: id)
    }

    func testCompoundMagicBrushDrawReplacesTheSelectedComponentCoverage() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-compound-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer, before) = try makeCompoundVariant(imageURL: imageURL)
        XCTAssertEqual(Int(image.lumaBufferSize.width), width)
        XCTAssertEqual(Int(image.lumaBufferSize.height), height)
        XCTAssertEqual(image.lumaBufferSize, layer.maskSize ?? .zero)

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(after.data, before.data)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components.map(\.id), [c, d])
        XCTAssertEqual(graph.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(graph.components.map(\.composition.mode), [.add, .add])
        // Draw UNIONS the selection onto the selected component's coverage
        // (the measured mode 3, maximum): the white side of the color edge
        // saturates, the untouched side keeps the pre-stroke pattern.
        let edited = try componentRaster(layer, index: 0, id: c)
        XCTAssertEqual(edited.width, width)
        XCTAssertEqual(edited.height, height)
        XCTAssertEqual(edited.pixels, (0..<pixelCount).map {
            ($0 % width) < edgeX ? UInt8(255) : first.pixels[$0]
        })
        // The other component's frozen copy is byte-identical.
        XCTAssertEqual(try componentRaster(layer, index: 1, id: d).pixels, second.pixels)
        // The layer's display cache is the recomposed coverage over the
        // edited child (the measured blend law; opacity never multiplies).
        let expected = try NativeMaskCompositionParameters.blending(
            second.pixels, over: edited.pixels, mode: .add)
        XCTAssertEqual(after.raster.pixels, expected)
        XCTAssertEqual(layer.mask, expected.map { Float($0) / 255 })
        // The gesture never created a Magic Brush layer or moved the selection.
        XCTAssertEqual(variant.layers.count, 1)
        XCTAssertTrue(variant.activeLayer === layer)
        XCTAssertFalse(COMagicBrushController.shared.isInteracting)
        XCTAssertNil(COMagicBrushController.shared.currentSelectionPreview)
        XCTAssertTrue(variant.isModified)
    }

    func testCompoundMagicBrushEraseSubtractsTheSelectionFromTheSelectedComponent() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-compound-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer, before) = try makeCompoundVariant(imageURL: imageURL)

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: true)

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(after.data, before.data)
        // Erase SUBTRACTS the selection from the component's coverage: the
        // white side goes to zero, the untouched side keeps the pre-stroke
        // pattern exactly.
        let edited = try componentRaster(layer, index: 0, id: c)
        let expected = (0..<pixelCount).map { ($0 % width) < edgeX ? UInt8(0) : first.pixels[$0] }
        XCTAssertEqual(edited.pixels, expected)
        XCTAssertEqual(try componentRaster(layer, index: 1, id: d).pixels, second.pixels)
        let composed = try NativeMaskCompositionParameters.blending(
            second.pixels, over: edited.pixels, mode: .add)
        XCTAssertEqual(after.raster.pixels, composed)
        XCTAssertEqual(layer.mask, composed.map { Float($0) / 255 })
        XCTAssertEqual(variant.layers.count, 1)
        XCTAssertTrue(variant.activeLayer === layer)
    }

    func testCompoundMagicBrushFollowsTheSelectedSubmaskIndex() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-compound-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer, _) = try makeCompoundVariant(imageURL: imageURL, selection: 1)

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        // The SELECTED (second) component takes the selection; the first
        // stays frozen.
        XCTAssertEqual(try componentRaster(layer, index: 0, id: c).pixels, first.pixels)
        let edited = try componentRaster(layer, index: 1, id: d)
        XCTAssertEqual(edited.pixels, (0..<pixelCount).map {
            ($0 % width) < edgeX ? UInt8(255) : second.pixels[$0]
        })
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let expected = try NativeMaskCompositionParameters.blending(
            edited.pixels, over: first.pixels, mode: .add)
        XCTAssertEqual(asset.raster.pixels, expected)
        XCTAssertEqual(layer.mask, expected.map { Float($0) / 255 })
    }

    // MARK: - The measured selected-Luma child (the 257 accepts in a compound)

    /// The compound fixture whose FIRST (selected) child is a cached-Luma copy
    /// and whose second child is a drawing: the measured resolution accepts
    /// the selected 257 child by its INDEX (selectedMaskForOperationClass's
    /// selection test block, ImageProcessing 0x5b9c - `index ==
    /// selectedSubmaskIndex`, not a type test), the compile takes the 257
    /// operand directly (the luma-deposit golden) and the deposit's flatten
    /// REPLACES the child with a drawing at the commit.
    private let lumaChildRaster = NativeMaskArchive.Raster(
        width: 200, height: 100,
        pixels: (0..<(200 * 100)).map { ($0 % 200) < 120 ? 128 : 64 })

    private func makeLumaCompoundVariant(imageURL: URL)
    throws -> (ImageBase, VariantBase, LayerBase, NativeMaskAsset) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: imageURL.path, context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": width, "ZHEIGHT": height])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Luma Compound", type: .adjustment,
                              context: variant.managedObjectContext)
        let lumaParameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        var base = try NativeMaskArchive.cachedLumaMasks([
            .init(id: a, raster: lumaChildRaster, parameters: lumaParameters)
        ])
        let drawing = try NativeMaskArchive.drawingMasks([.init(id: b, raster: second)])
        let imported = try base.importingMask(from: drawing, id: b)
        let drawingID = try XCTUnwrap(imported.idMap[b])
        let nameData = try NativeMaskMetadata.settingSelectedSubmaskIndex(0, in: Data())
        let archive = try imported.archive.composingMask(root, components: [
            .init(sourceID: a, id: c),
            .init(sourceID: drawingID, id: d, composition: .init(opacity: 0.5, mode: .add))
        ], nameData: nameData)
        let asset = try NativeMaskAsset(archive: archive, id: root)
        layer.setNativeMaskAsset(asset)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)
        return (image, variant, layer, asset)
    }

    /// The selected child's own luma cache, through the component's isolated
    /// archive (the plain raster(for:) refuses the 257 shape by design).
    private func componentLumaCache(_ layer: LayerBase, index: Int, id: UUID) throws -> NativeMaskArchive.CachedLumaMask? {
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(asset.archive.compositeMask(for: asset.id))
        let component = try XCTUnwrap(graph.components[index])
        return try component.archive.cachedLumaMask(for: id)
    }

    func testCompoundMagicBrushDrawReplacesTheSelectedLumaComponentWithADrawing() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-luma-compound-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer, before) = try makeLumaCompoundVariant(imageURL: imageURL)

        // The pre-stroke child IS the cached luma (a 257 with its parameters).
        XCTAssertEqual(try componentLumaCache(layer, index: 0, id: c)?.raster.pixels, lumaChildRaster.pixels)

        // The measured no-alert law: a 257 child is NOT parametric
        // (isParametric = maskType in {3, 4}), so the deposit must never ask
        // the rasterize provider.
        var alertCalls = 0
        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = {
            alertCalls += 1
            return LocalAdjustmentsAlertResult(proceed: true, alertDisplayed: true)
        }
        defer { LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil }

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)
        XCTAssertEqual(alertCalls, 0, "the cached-Luma child must not fire the rasterize alert")

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(after.data, before.data)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: after.id))
        let child = try XCTUnwrap(graph.components[0])
        // The flatten law: the child is now a DRAWING - the 257 record and its
        // LumaRange parameters are destroyed, the identity stays.
        XCTAssertEqual(child.maskType, 0)
        XCTAssertNil(try componentLumaCache(layer, index: 0, id: c))
        XCTAssertEqual(child.id, c)
        // The coverage: the selection unions onto the cached raster (mode 3,
        // maximum) - the white side saturates from 128, the off-band keeps 64.
        let edited = try componentRaster(layer, index: 0, id: c)
        XCTAssertEqual(edited.pixels, (0..<pixelCount).map {
            ($0 % width) < edgeX ? UInt8(255) : lumaChildRaster.pixels[$0]
        })
        // The sibling drawing child is untouched.
        XCTAssertEqual(try componentRaster(layer, index: 1, id: d).pixels, second.pixels)
        XCTAssertEqual(graph.components[1].maskType, 0)
        // The recomposed root and the layer follow the composed law.
        let composed = try NativeMaskCompositionParameters.blending(
            second.pixels, over: edited.pixels, mode: .add)
        XCTAssertEqual(after.raster.pixels, composed)
        XCTAssertEqual(layer.mask, composed.map { Float($0) / 255 })
        XCTAssertTrue(variant.isModified)

        // Undo reverts the replacement together with the stroke: the 257
        // child and its cached raster come back.
        COUndoRedoManager.shared.undo(for: variant)
        let restoredLayer = try XCTUnwrap(variant.layers.first)
        let restoredAsset = try XCTUnwrap(restoredLayer.nativeMaskAsset)
        let restoredGraph = try XCTUnwrap(restoredAsset.archive.compositeMask(for: restoredAsset.id))
        XCTAssertEqual(restoredGraph.components[0].maskType, 257)
        XCTAssertEqual(try componentLumaCache(restoredLayer, index: 0, id: c)?.raster.pixels,
                       lumaChildRaster.pixels)
    }

    func testCompoundMagicBrushEraseSubtractsFromTheSelectedLumaComponent() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-luma-compound-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer, _) = try makeLumaCompoundVariant(imageURL: imageURL)

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: true)

        // Erase SUBTRACTS from the cached coverage and the replace is the
        // same conversion: the white side goes to zero, the off-band keeps
        // 64, the child becomes a drawing.
        let after = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: after.id))
        XCTAssertEqual(graph.components[0].maskType, 0)
        let edited = try componentRaster(layer, index: 0, id: c)
        XCTAssertEqual(edited.pixels, (0..<pixelCount).map {
            ($0 % width) < edgeX ? UInt8(0) : lumaChildRaster.pixels[$0]
        })
        XCTAssertEqual(try componentRaster(layer, index: 1, id: d).pixels, second.pixels)
        let composed = try NativeMaskCompositionParameters.blending(
            second.pixels, over: edited.pixels, mode: .add)
        XCTAssertEqual(after.raster.pixels, composed)

        COUndoRedoManager.shared.undo(for: variant)
        let restoredLayer = try XCTUnwrap(variant.layers.first)
        XCTAssertEqual(try componentLumaCache(restoredLayer, index: 0, id: c)?.raster.pixels,
                       lumaChildRaster.pixels)
    }

    // MARK: - The measured compound parametric gate (the rasterized child)

    /// A compound whose FIRST (default-selected) component is a procedural
    /// linear gradient child copy - the measured parametric deposit target:
    /// the resolution accepts it (the no-op rewrite probe passes), and the
    /// deposit asks the rasterize alert before stroking it.
    private func makeProceduralCompoundVariant(imageURL: URL) throws
    -> (ImageBase, VariantBase, LayerBase, NativeMaskAsset, NativeMaskArchive.Raster) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: imageURL.path, context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": width, "ZHEIGHT": height])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Compound", type: .adjustment,
                               context: variant.managedObjectContext)
        let words: [Float] = [2, 3, 14, 9, 0.5]
        let procedural = NativeMaskArchive.ProceduralParameters(
            kind: .linear, data: Data(words.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) } }))
        var archive = try NativeMaskArchive.drawingMasks([.init(id: a, raster: first)])
        archive = try archive.settingProceduralMask(.init(id: b, width: width, height: height,
                                                          parameters: procedural))
        archive = try archive.composingMask(root, components: [
            .init(sourceID: b, id: d), .init(sourceID: a, id: c)
        ])
        let asset = try NativeMaskAsset(archive: archive, id: root)
        layer.setNativeMaskAsset(asset)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)
        // The procedural child's evaluated coverage (the pre-conversion raster).
        let composite = try XCTUnwrap(try archive.compositeMask(for: root))
        XCTAssertEqual(composite.components[0].maskType, 3)
        let evaluated = try composite.components[0].archive.raster(for: d)
        return (image, variant, layer, asset, evaluated)
    }

    func testRasterizingComponentConvertsTheProceduralChildIntoADrawing() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-rasterize-child-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (_, _, _, asset, evaluated) = try makeProceduralCompoundVariant(imageURL: imageURL)
        let composedBefore = try XCTUnwrap(try asset.archive.compositeMask(for: root)).rawRaster()

        let converted = try asset.archive.rasterizingComponent(d, in: root)

        let graph = try XCTUnwrap(try converted.compositeMask(for: root))
        XCTAssertEqual(graph.components[0].maskType, 0, "the procedural child becomes a drawing")
        XCTAssertEqual(try graph.components[0].archive.raster(for: d).pixels, evaluated.pixels,
                       "the drawing child carries the evaluated coverage")
        XCTAssertEqual(try graph.components[1].archive.raster(for: c).pixels, first.pixels,
                       "the other component stays byte-identical")
        XCTAssertEqual(graph.components.map(\.id), [d, c])
        XCTAssertEqual(try graph.rawRaster().pixels, composedBefore.pixels,
                       "the recomposed root's coverage is unchanged")
        // A drawing child is already raster: converting again is a no-op
        // (the same archive bytes as the first conversion).
        let once = try NativeMaskAsset(archive: converted, id: root)
        XCTAssertEqual(try NativeMaskAsset(archive: converted.rasterizingComponent(d, in: root),
                                           id: root).data, once.data)
    }

    func testCompoundParametricSelectionDepositsThroughTheRasterizeAlertOnProceed() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-compound-proceed-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer, asset, evaluated) = try makeProceduralCompoundVariant(imageURL: imageURL)
        let coverageBefore = layer.mask
        var consulted = false
        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = {
            consulted = true
            return LocalAdjustmentsAlertResult(proceed: true, alertDisplayed: true)
        }
        defer { LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil }

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        XCTAssertTrue(consulted, "the rasterize alert gates the compound deposit")
        XCTAssertTrue(COMagicBrushController.shared.isInteracting)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(after.data, asset.data)
        let graph = try XCTUnwrap(try after.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components[0].maskType, 0,
                       "the rasterized child took the stroke")
        // Mode 3 (maximum): the selection unions onto the CONVERTED child -
        // the white side saturates, the far side keeps the evaluated coverage.
        let edited = try graph.components[0].archive.raster(for: d)
        XCTAssertEqual(edited.pixels, (0..<pixelCount).map {
            ($0 % width) < edgeX ? UInt8(255) : evaluated.pixels[$0]
        })
        XCTAssertEqual(try graph.components[1].archive.raster(for: c).pixels, first.pixels)
        XCTAssertTrue(variant.isModified)
        XCTAssertFalse(COMagicBrushController.shared.isInteracting)
        XCTAssertNil(COMagicBrushController.shared.currentSelectionPreview)
        // The undo snapshot predates the conversion, so undo reverts the
        // conversion together with the stroke: the selected child is the
        // original procedural gradient again, with its evaluated coverage.
        // (The restore re-encodes the archive, so compare the graph, not
        // the bytes.)
        COUndoRedoManager.shared.undo(for: variant)
        // The undo rebuilds the variant's layers; read the restored one.
        let restoredLayer = try XCTUnwrap(variant.activeLayer)
        let restored = try XCTUnwrap(restoredLayer.nativeMaskAsset)
        let restoredGraph = try XCTUnwrap(try restored.archive.compositeMask(for: root))
        XCTAssertEqual(restoredGraph.components[0].maskType, 3,
                      "undo restores the procedural child")
        XCTAssertEqual(try restoredGraph.components[0].archive.raster(for: d).pixels,
                       evaluated.pixels)
        XCTAssertEqual(restoredLayer.mask, coverageBefore)
    }

    func testCompoundParametricSelectionCancelAbortsBeforeAnyChange() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-compound-cancel-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer, asset, _) = try makeProceduralCompoundVariant(imageURL: imageURL)
        let coverage = layer.mask
        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = {
            LocalAdjustmentsAlertResult(proceed: false, alertDisplayed: true)
        }
        defer { LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil }

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        XCTAssertFalse(COMagicBrushController.shared.isInteracting,
                      "a cancelled rasterize alert aborts the compound deposit")
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        XCTAssertEqual(layer.nativeMaskAsset?.data, asset.data)
        XCTAssertEqual(layer.mask, coverage)
        XCTAssertEqual(variant.layers.count, 1)
        XCTAssertTrue(variant.activeLayer === layer)
        XCTAssertFalse(variant.isModified)
        XCTAssertNil(COMagicBrushController.shared.currentSelectionPreview)
    }

    func testCompoundParametricSelectionSilentlyRasterizesWithoutAProvider() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-compound-silent-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer, _, evaluated) = try makeProceduralCompoundVariant(imageURL: imageURL)
        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil
        defer { LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil }

        // The measured nil-provider branch: no alert, straight to the
        // rasterize - the deposit proceeds on the converted child.
        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        XCTAssertTrue(COMagicBrushController.shared.isInteracting)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(try after.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components[0].maskType, 0)
        let edited = try graph.components[0].archive.raster(for: d)
        XCTAssertEqual(edited.pixels, (0..<pixelCount).map {
            ($0 % width) < edgeX ? UInt8(255) : evaluated.pixels[$0]
        })
        XCTAssertTrue(variant.isModified)
        XCTAssertFalse(COMagicBrushController.shared.isInteracting)
    }

    func testCompoundMagicBrushPersistsUndoRedoAndReopensThroughTheDocument() throws {
        let sessionRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MagicBrushCompound-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: true)
        let document = sessionRoot.appendingPathComponent("Session.cosessiondb")
        // The document's registered image IS the luma edge file: the magic
        // brush's selection analysis reads the developed source from the
        // image file, so the registered frame must decode.
        let original = sessionRoot.appendingPathComponent("frame.png")
        try writeLumaEdgePNG(at: original)
        try DataCoreManager.shared.createDatabase(at: document, for: 0)
        defer { DataCoreManager.shared.closeDatabase(); try? FileManager.default.removeItem(at: sessionRoot) }
        let writer = DataCoreManager.shared.writer()
        let id = try writer.registerImportedImage(uuid: "magic-brush-image", path: original.path,
                                                  fileName: original.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "magic-brush-variant", imagePK: id)
        let image = try XCTUnwrap(try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: document, context: nil).first)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": width, "ZHEIGHT": height])
        let variant = try XCTUnwrap(image.primaryVariant)
        let layer = LayerBase(uuid: "magic-brush-layer", name: "Compound", context: nil)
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

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        let persistedAfter = try storedAsset()
        XCTAssertNotEqual(persistedAfter.data, persistedBefore.data)
        // Every publication of a native compound stores a fresh asset UUID
        // (the storage's identity law); the layer row tracks the current one.
        let graph = try XCTUnwrap(persistedAfter.archive.compositeMask(for: persistedAfter.id))
        XCTAssertEqual(graph.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(graph.components.map(\.composition.mode), [.add, .add])
        let editedComponent = try XCTUnwrap(graph.components.first)
        XCTAssertNotEqual(try editedComponent.archive.raster(for: editedComponent.id).pixels, first.pixels)
        XCTAssertEqual(try editedComponent.archive.raster(for: editedComponent.id).pixels,
                       (0..<pixelCount).map { ($0 % width) < edgeX ? UInt8(255) : first.pixels[$0] })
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
    }

    // The measured FLAT AI Select commit (the AppCoreShared dump,
    // addMask:toLayer:erase:): a flat layer's coverage becomes
    // blend(selection, over: existing, mode) - mode 3 (maximum) for draw,
    // mode 5 (subtract) for erase - through the same rasterized
    // mini-compound. These are the port's first flat Magic Brush
    // interaction pins.
    private func makeFlatVariant(imageURL: URL, coverage: [Float])
    throws -> (ImageBase, VariantBase, VariantMagicBrushLayer) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: imageURL.path, context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": width, "ZHEIGHT": height])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = VariantMagicBrushLayer(uuid: UUID().uuidString, name: "Magic Brush",
                                           type: .adjustment, context: variant.managedObjectContext)
        layer.setMask(coverage, width: width, height: height)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)
        return (image, variant, layer)
    }

    func testFlatDrawUnionsTheSelectionOntoTheExistingMask() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-flat-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        // A half-covered baseline: the untouched side must survive the draw.
        let baseline = (0..<pixelCount).map { Float(($0 % width) < edgeX ? 0 : 0.25) }
        let (image, variant, layer) = try makeFlatVariant(imageURL: imageURL, coverage: baseline)

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        // Mode 3 (maximum): the white side saturates, the black side keeps
        // the pre-stroke coverage exactly.
        XCTAssertEqual(layer.mask?.count, pixelCount)
        XCTAssertEqual(layer.maskWidth, width)
        XCTAssertEqual(layer.maskHeight, height)
        for (index, value) in (layer.mask ?? []).enumerated() {
            let expected: Float = (index % width) < edgeX ? 1.0 : 0.25
            XCTAssertEqual(value, expected, accuracy: Float(0.001), "pixel \(index)")
        }
        XCTAssertTrue(variant.isModified)
        XCTAssertFalse(COMagicBrushController.shared.isInteracting)
    }

    func testFlatResolutionRedirectsToTheFirstAdjustmentLayer() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-resolve-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let image = ImageBase(imageUUID: UUID().uuidString, path: imageURL.path, context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": width, "ZHEIGHT": height])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let background = LayerBase(uuid: UUID().uuidString, name: "Background", type: .background, context: nil)
        let drawing = LayerBase(uuid: UUID().uuidString, name: "Drawing", type: .adjustment, context: nil)
        let baseline = (0..<pixelCount).map { Float(($0 % width) < edgeX ? 0 : 0.25) }
        drawing.setMask(baseline, width: width, height: height)
        variant.layers = [background, drawing]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        // The measured find chain: the background is not appropriate, so
        // the resolution REDIRECTS to the first adjustment-type layer - a
        // plain drawing layer, not a Magic Brush-typed one - and the
        // selection unions onto ITS existing coverage.
        XCTAssertEqual(variant.activeLayerIndex, 1)
        XCTAssertEqual(variant.layers.count, 2)
        for (index, value) in (drawing.mask ?? []).enumerated() {
            let expected: Float = (index % width) < edgeX ? 1.0 : 0.25
            XCTAssertEqual(value, expected, accuracy: Float(0.001), "pixel \(index)")
        }
        XCTAssertTrue(variant.isModified)
    }

    func testFlatResolutionCreatesTheNamedMagicBrushMaskLayer() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-resolve-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let image = ImageBase(imageUUID: UUID().uuidString, path: imageURL.path, context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": width, "ZHEIGHT": height])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let background = LayerBase(uuid: UUID().uuidString, name: "Background", type: .background, context: nil)
        variant.layers = [background]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        // The measured create leg: no appropriate layer exists, so the
        // gesture creates one named with the uniquified
        // defaultLayerNameForCursorTool(0x1e) template
        // (createAndAddNewLocalAdjustmentLayerOfType: always uniquifies)
        // and deposits onto it.
        XCTAssertEqual(variant.layers.count, 2)
        XCTAssertEqual(variant.activeLayerIndex, 1)
        let created = variant.layers[1]
        XCTAssertEqual(created.name, "Magic Brush Mask 1")
        XCTAssertTrue(created is VariantMagicBrushLayer)
        XCTAssertEqual(created.mask?.count, pixelCount)
        for (index, value) in (created.mask ?? []).enumerated() {
            let expected: Float = (index % width) < edgeX ? 1.0 : 0.0
            XCTAssertEqual(value, expected, accuracy: Float(0.001), "pixel \(index)")
        }
        XCTAssertTrue(variant.isModified)
    }

    // MARK: - The measured parametric rasterize-alert flow

    /// The port's maskByRasterizingMask: (ImageProcessing 0x4960): the
    /// procedural primitive is replaced by its evaluated raster and the
    /// parametric editing state cleared.
    private func makeParametricLayer(_ layer: LayerBase) throws {
        let size = GradientMaskGeometry.Dimensions(width: width, height: height)
        let gradient = LinearGradientMask(start: CGPoint(x: 1.0, y: 0.5), end: CGPoint(x: 0.0, y: 0.5))
        let parameters = try GradientMaskGeometry.parameters(linear: gradient, dimensions: size)
        let raster = try parameters.raster(width: width, height: height)
        layer.setMask(raster.pixels.map { Float($0) / 255 }, width: width, height: height)
        try GradientMaskGeometry.hydrate(layer, parameters: parameters)
        XCTAssertNotNil(layer.nativeProceduralParameters)
        XCTAssertNotNil(layer.linearGradient)
    }

    func testRasterizeProceduralMaskReplacesTheParametricStateWithTheEvaluatedRaster() throws {
        let layer = LayerBase(uuid: UUID().uuidString, name: "Gradient", type: .adjustment, context: nil)
        try makeParametricLayer(layer)
        let evaluated = try layer.nativeProceduralParameters?.raster(width: width, height: height)

        XCTAssertTrue(try LayerNativeMaskEditor.rasterizeProceduralMask(of: layer))

        XCTAssertNil(layer.nativeProceduralParameters, "the parametric state is cleared")
        XCTAssertNil(layer.linearGradient)
        XCTAssertNil(layer.radialGradient)
        XCTAssertEqual(layer.maskWidth, width)
        XCTAssertEqual(layer.maskHeight, height)
        XCTAssertEqual(layer.mask, evaluated?.pixels.map { Float($0) / 255 })
    }

    func testParametricDepositRunsTheRasterizeAlertFlowOnProceed() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-parametric-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer) = try makeFlatVariant(
            imageURL: imageURL, coverage: [Float](repeating: 0, count: pixelCount))
        try makeParametricLayer(layer)
        // A parametric deposit target consults the provider first; on
        // proceed the target is rasterized and the deposit continues on
        // the rasterized mask (measured addMask:toLayer:erase:
        // alertUserProvider:, AppCoreShared 0x1cbc14).
        var consulted = false
        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = {
            consulted = true
            return LocalAdjustmentsAlertResult(proceed: true, alertDisplayed: true)
        }
        defer { LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil }

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        XCTAssertTrue(consulted, "the rasterize alert gates the parametric deposit")
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        XCTAssertNil(layer.nativeProceduralParameters,
                    "the rasterized target no longer carries the parametric state")
        XCTAssertNil(layer.linearGradient)
        // Mode 3 (maximum): the selection unions onto the EVALUATED
        // gradient raster - the white side saturates, the far side keeps
        // the gradient's own coverage.
        XCTAssertEqual(layer.mask?.count, pixelCount)
        for (index, value) in (layer.mask ?? []).enumerated() {
            if (index % width) < edgeX {
                XCTAssertEqual(value, 1.0, accuracy: Float(0.001), "pixel \(index)")
            }
        }
        XCTAssertTrue(variant.isModified)
        XCTAssertFalse(COMagicBrushController.shared.isInteracting)
    }

    func testParametricDepositSilentlyRasterizesWithoutAProvider() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-parametric-silent-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer) = try makeFlatVariant(
            imageURL: imageURL, coverage: [Float](repeating: 0, count: pixelCount))
        try makeParametricLayer(layer)
        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil
        defer { LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil }

        // The measured nil-provider branch (cbz x21): no alert, straight
        // to the rasterize - the deposit proceeds.
        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        XCTAssertNil(layer.nativeProceduralParameters)
        XCTAssertNil(layer.linearGradient)
        XCTAssertTrue(variant.isModified)
        XCTAssertFalse(COMagicBrushController.shared.isInteracting)
    }

    // MARK: - The measured cached-luma flat deposit (the oracle's luma-deposit golden)

    /// The loaded cached-Luma layer fixture (a type-257 root): the asset
    /// kind .luma with its samples bound from the cached raster and its
    /// UUID the archive root's - the loader's binding for a 257 mask.
    private func makeLumaVariant(imageURL: URL) throws -> (ImageBase, VariantBase, LayerBase) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: imageURL.path, context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": width, "ZHEIGHT": height])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Luma", type: .adjustment,
                               context: variant.managedObjectContext)
        let raster = NativeMaskArchive.Raster(width: width, height: height,
                                               pixels: (0..<pixelCount).map { ($0 % width) < edgeX ? 128 : 64 })
        let archive = try NativeMaskArchive.cachedLumaMasks([
            .init(id: root, raster: raster,
                  parameters: try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255))
        ])
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: archive, id: root))
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)
        return (image, variant, layer)
    }

    /// The measured luma-deposit law (the oracle's luma-deposit golden):
    /// the engine's IC_MaskCompositeBuild ACCEPTS the type-257 operand in
    /// both orders and the IC_MaskRasterize flatten REPLACES the 257 with
    /// a type-0 drawing - the deposit converts the cached luma into a
    /// plain drawing carrying the union (mode 3, maximum) of the cached
    /// raster and the selection, with NO rasterize alert (the measured
    /// isParametric is maskType in {3, 4} - the gradient types only).
    func testLumaDepositDrawUnionsTheSelectionAndDestroysTheLumaAsset() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-luma-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer) = try makeLumaVariant(imageURL: imageURL)
        let bindingUUID = layer.maskUUID

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        // The flatten outcome: the 257 asset is destroyed, the ZMASKUUID
        // binding keeps the root's identity, and the samples carry the
        // union - the white side saturates from the cached 128/255 to
        // 1.0, the off-band keeps the cached 64/255 exactly.
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertEqual(layer.maskUUID, bindingUUID)
        XCTAssertEqual(layer.mask?.count, pixelCount)
        for (index, value) in (layer.mask ?? []).enumerated() {
            let expected: Float = (index % width) < edgeX ? 1.0 : Float(64) / 255
            XCTAssertEqual(value, expected, accuracy: Float(0.001), "pixel \(index)")
        }
        XCTAssertTrue(variant.isModified)
        XCTAssertFalse(COMagicBrushController.shared.isInteracting)

        // Undo reverts the conversion together with the stroke (the
        // snapshot application rebuilds the layer, so the assertions go
        // through the variant's restored layer): the luma asset comes
        // back and the cached raster is restored (the white side back to
        // 128/255).
        COUndoRedoManager.shared.undo(for: variant)
        let restoredLayer = try XCTUnwrap(variant.layers.first)
        let restored = try XCTUnwrap(restoredLayer.nativeMaskAsset)
        XCTAssertEqual(restored.kind, .luma)
        XCTAssertEqual(restored.id, root)
        XCTAssertEqual(restoredLayer.maskUUID, bindingUUID)
        for (index, value) in (restoredLayer.mask ?? []).enumerated() {
            let expected: Float = (index % width) < edgeX ? Float(128) / 255 : Float(64) / 255
            XCTAssertEqual(value, expected, accuracy: Float(0.001), "restored pixel \(index)")
        }
    }

    /// The erase leg of the same measured flatten: the selection SUBTRACTS
    /// from the cached raster (the flat erase law), the 257 is still
    /// destroyed, and undo still restores the luma.
    func testLumaDepositEraseSubtractsAndDestroysTheLumaAsset() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-luma-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer) = try makeLumaVariant(imageURL: imageURL)

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: true)

        XCTAssertNil(layer.nativeMaskAsset)
        for (index, value) in (layer.mask ?? []).enumerated() {
            // The white side is erased to zero, the off-band keeps 64/255.
            let expected: Float = (index % width) < edgeX ? 0 : Float(64) / 255
            XCTAssertEqual(value, expected, accuracy: Float(0.001), "pixel \(index)")
        }

        COUndoRedoManager.shared.undo(for: variant)
        let restoredLayer = try XCTUnwrap(variant.layers.first)
        XCTAssertEqual(try XCTUnwrap(restoredLayer.nativeMaskAsset).kind, .luma)
        for (index, value) in (restoredLayer.mask ?? []).enumerated() {
            let expected: Float = (index % width) < edgeX ? Float(128) / 255 : Float(64) / 255
            XCTAssertEqual(value, expected, accuracy: Float(0.001), "restored pixel \(index)")
        }
    }

    // MARK: - The measured production runner (Main's provider law)

    func testProductionRasterizeRunnerSilentlyProceedsWhenTheWarningIsDisabled() throws {
        // The measured silent branch (Main 0x100246a5c, the tbz on
        // boolForKey:WarnWhenRasterizingParametricMask): a disabled warning
        // proceeds with NO alert at all.
        let defaults = UserDefaults.standard
        let key = LocalAdjustmentsAlertUserProvider.warnWhenRasterizingParametricMaskUserDefaultsKey
        let prior = defaults.object(forKey: key)
        defaults.set(false, forKey: key)
        defer {
            if let prior {
                defaults.set(prior, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
            LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil
        }
        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = COViewerView.makeRasterizeAlertRunner()

        let verdict = LocalAdjustmentsAlertUserProvider.runRasterizeMaskAlert()

        XCTAssertEqual(verdict, LocalAdjustmentsAlertResult(proceed: true, alertDisplayed: false))
    }

    func testRasterizeWarningFactoryDefaultIsRegisteredOn() throws {
        // The measured factory registration (AppCoreShared
        // -[NSUserDefaults(Warnings) registerWarningsUserDefaults] 0x49e78:
        // the 31-entry dictionary with kCFBooleanTrue, this key at index
        // 27) - the warning is ON out of the box.
        let suiteName = "magic-brush-rasterize-factory-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let key = LocalAdjustmentsAlertUserProvider.warnWhenRasterizingParametricMaskUserDefaultsKey

        XCTAssertFalse(defaults.bool(forKey: key), "a fresh suite has no registration yet")
        LocalAdjustmentsAlertUserProvider.registerFactoryDefaults(on: defaults)
        XCTAssertTrue(defaults.bool(forKey: key), "the factory default registers the warning ON")
    }

    func testParametricDepositCancelAbortsBeforeAnyChange() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-parametric-cancel-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let (image, variant, layer) = try makeFlatVariant(
            imageURL: imageURL, coverage: [Float](repeating: 0, count: pixelCount))
        try makeParametricLayer(layer)
        let rasterBefore = layer.mask
        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = {
            LocalAdjustmentsAlertResult(proceed: false, alertDisplayed: true)
        }
        defer { LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = nil }

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        XCTAssertFalse(COMagicBrushController.shared.isInteracting,
                      "a cancelled rasterize alert aborts the deposit")
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)

        // Nothing changed: the parametric state and the raster survive.
        XCTAssertNotNil(layer.nativeProceduralParameters)
        XCTAssertNotNil(layer.linearGradient)
        XCTAssertEqual(layer.mask, rasterBefore)
        XCTAssertFalse(variant.isModified)
    }

    func testFlatEraseSubtractsTheSelectionFromTheExistingMask() throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-brush-flat-\(UUID().uuidString).png")
        try writeLumaEdgePNG(at: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let baseline = (0..<pixelCount).map { Float(($0 % width) < edgeX ? 0.75 : 0.25) }
        let (image, variant, layer) = try makeFlatVariant(imageURL: imageURL, coverage: baseline)

        COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image)
        landSelectionPreview()
        COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: true)

        // Mode 5 (subtract): the white side goes to zero, the black side
        // keeps the pre-stroke coverage.
        XCTAssertEqual(layer.mask?.count, pixelCount)
        for (index, value) in (layer.mask ?? []).enumerated() {
            let expected: Float = (index % width) < edgeX ? 0.0 : 0.25
            XCTAssertEqual(value, expected, accuracy: Float(0.001), "pixel \(index)")
        }
        XCTAssertFalse(COMagicBrushController.shared.isInteracting)
    }
}
