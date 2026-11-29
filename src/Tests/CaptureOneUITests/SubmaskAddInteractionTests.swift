import XCTest
import AppCoreShared
import DataCore
import ImageCore

/// The "Add Submask" family (the original's submaskAddLinearGradient: /
/// submaskSubtractLinearGradient: / submaskIntersectLinearGradient: menu
/// selectors): a new gradient primitive becomes a component of the layer's
/// compound. The frozen components stay byte-identical and the layer's
/// display cache recomposes through the measured blend law.
@MainActor
final class SubmaskAddInteractionTests: XCTestCase {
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

    private func makeCompoundVariant() throws -> (VariantBase, LayerBase, NativeMaskAsset) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/submask-add-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Compound", type: .adjustment,
                              context: variant.managedObjectContext)
        let input = try NativeMaskArchive.drawingMasks([
            .init(id: a, raster: first), .init(id: b, raster: second)
        ])
        let archive = try input.composingMask(root, components: [
            .init(sourceID: a, id: c),
            .init(sourceID: b, id: d, composition: .init(opacity: 0.5, mode: .add))
        ])
        let asset = try NativeMaskAsset(archive: archive, id: root)
        layer.setNativeMaskAsset(asset)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        return (variant, layer, asset)
    }

    /// The compound's composed coverage after appending one component.
    private func composedCoverage(appending raster: NativeMaskArchive.Raster,
                                  mode: NativeMaskCompositionParameters.Mode) throws -> [UInt8] {
        let base = try NativeMaskCompositionParameters.blending(second.pixels, over: first.pixels, mode: .add)
        return try NativeMaskCompositionParameters.blending(raster.pixels, over: base, mode: mode)
    }

    func testAddLinearSubmaskAppendsAComponentAndRecomposes() throws {
        let (variant, layer, before) = try makeCompoundVariant()
        let gradient = LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5))

        XCTAssertTrue(try GradientMaskEditor.applyLinearSubmask(gradient, mode: .add, to: variant))

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(after.data, before.data)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components.count, 3)
        let added = try XCTUnwrap(graph.components.last)
        XCTAssertEqual(added.composition.enabled, true)
        XCTAssertEqual(added.composition.opacity, 1)
        XCTAssertEqual(added.composition.mode, .add)
        // The previous components stay byte-identical.
        XCTAssertEqual(try graph.components[0].archive.raster(for: c), first)
        XCTAssertEqual(try graph.components[1].archive.raster(for: d), second)
        // The new component is the native encoding of the same gradient.
        let size = GradientMaskGeometry.Dimensions(width: 41, height: 21)
        let parameters = try GradientMaskGeometry.parameters(linear: gradient, dimensions: size)
        let expectedRaster = try parameters.raster(width: 41, height: 21)
        XCTAssertEqual(try added.archive.raster(for: added.id), expectedRaster)
        // UI start is 100%, end is 0%: a horizontal ramp across the row.
        let row = 10 * 41
        XCTAssertGreaterThan(expectedRaster.pixels[row + 4], 200)
        XCTAssertLessThan(expectedRaster.pixels[row + 37], 50)
        // The layer's display cache recomposes through the blend law.
        let expected = try composedCoverage(appending: expectedRaster, mode: .add)
        XCTAssertEqual(after.raster.pixels, expected)
        XCTAssertEqual(layer.mask, expected.map { Float($0) / 255 })
        XCTAssertEqual(layer.maskWidth, 41)
        XCTAssertEqual(layer.maskHeight, 21)
        XCTAssertEqual(layer.nativeProceduralParameters, nil)
    }

    func testSubtractSubmaskCarriesItsModeIntoTheComposition() throws {
        let (variant, layer, _) = try makeCompoundVariant()
        let gradient = LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5))

        XCTAssertTrue(try GradientMaskEditor.applyLinearSubmask(gradient, mode: .subtract, to: variant))

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: root))
        let added = try XCTUnwrap(graph.components.last)
        XCTAssertEqual(added.composition.mode, .subtract)
        XCTAssertEqual(graph.components.count, 3)
        let size = GradientMaskGeometry.Dimensions(width: 41, height: 21)
        let parameters = try GradientMaskGeometry.parameters(linear: gradient, dimensions: size)
        let expectedRaster = try parameters.raster(width: 41, height: 21)
        let expected = try composedCoverage(appending: expectedRaster, mode: .subtract)
        XCTAssertEqual(after.raster.pixels, expected)
        XCTAssertEqual(layer.mask, expected.map { Float($0) / 255 })
    }

    func testAddRadialSubmaskAppendsAProceduralComponent() throws {
        let (variant, layer, _) = try makeCompoundVariant()
        let gradient = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                                          radius: CGSize(width: 0.6, height: 0.6),
                                          rotation: 0, feather: 0.2)

        XCTAssertTrue(try GradientMaskEditor.applyRadialSubmask(gradient, mode: .intersect, to: variant))

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components.count, 3)
        let added = try XCTUnwrap(graph.components.last)
        XCTAssertEqual(added.composition.mode, .intersect)
        XCTAssertEqual(try added.archive.proceduralParameters(for: added.id)?.kind, .radial)
        let size = GradientMaskGeometry.Dimensions(width: 41, height: 21)
        let parameters = try GradientMaskGeometry.parameters(radial: gradient, dimensions: size)
        let expectedRaster = try parameters.raster(width: 41, height: 21)
        XCTAssertEqual(try added.archive.raster(for: added.id), expectedRaster)
        // Radial coverage is bright at the center and dim at the corner.
        XCTAssertGreaterThan(expectedRaster.pixels[10 * 41 + 20], 200)
        XCTAssertLessThan(expectedRaster.pixels[20], 50)
        let expected = try composedCoverage(appending: expectedRaster, mode: .intersect)
        XCTAssertEqual(after.raster.pixels, expected)
    }

    func testSubmaskRefusesNonCompoundLayersAndUnsupportedModes() throws {
        // A legacy flat layer has no native asset to compose into.
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/submask-add-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let flatVariant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        flatVariant.mcVariant = MCVariant(dictionary: [:])
        let flatLayer = LayerBase(uuid: UUID().uuidString, name: "Flat", type: .adjustment,
                                  context: flatVariant.managedObjectContext)
        flatLayer.setMask((0..<(41 * 21)).map { _ in Float(0) }, width: 41, height: 21)
        flatVariant.layers = [flatLayer]
        flatVariant.activeLayerIndex = 0
        let gradient = LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5))
        XCTAssertThrowsError(try GradientMaskEditor.applyLinearSubmask(gradient, mode: .add, to: flatVariant))

        // A native non-compound asset (a cached Luma range, the Luma dialog's
        // product) has no graph to extend.
        let lumaVariant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        lumaVariant.mcVariant = MCVariant(dictionary: [:])
        let lumaLayer = LayerBase(uuid: UUID().uuidString, name: "Luma", type: .adjustment,
                                  context: lumaVariant.managedObjectContext)
        let lumaRaster = NativeMaskArchive.Raster(width: 41, height: 21,
                                                  pixels: Array(repeating: 128, count: 41 * 21))
        let lumaParameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        let lumaArchive = try NativeMaskArchive.cachedLumaMasks([
            .init(id: root, raster: lumaRaster, parameters: lumaParameters)
        ])
        lumaLayer.setNativeMaskAsset(try NativeMaskAsset(archive: lumaArchive, id: root))
        lumaVariant.layers = [lumaLayer]
        lumaVariant.activeLayerIndex = 0
        let lumaBefore = lumaLayer.nativeMaskAsset?.data
        XCTAssertThrowsError(try GradientMaskEditor.applyLinearSubmask(gradient, mode: .add, to: lumaVariant))
        XCTAssertEqual(lumaLayer.nativeMaskAsset?.data, lumaBefore)

        // The native family surfaces Add, Subtract and Intersect only.
        let (variant, layer, before) = try makeCompoundVariant()
        for mode: NativeMaskCompositionParameters.Mode in [.erase, .maximum, .minimum] {
            XCTAssertThrowsError(try GradientMaskEditor.applyLinearSubmask(gradient, mode: mode, to: variant))
        }
        XCTAssertEqual(layer.nativeMaskAsset?.data, before.data)
        XCTAssertEqual(layer.nativeMaskAsset?.id, before.id)
    }

    func testAddSubmaskPersistsUndoRedoAndReopensThroughTheDocument() throws {
        let sessionRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("SubmaskAdd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: true)
        let document = sessionRoot.appendingPathComponent("Session.cosessiondb")
        let original = sessionRoot.appendingPathComponent("frame.nef")
        try Data([0]).write(to: original)
        try DataCoreManager.shared.createDatabase(at: document, for: 0)
        defer { DataCoreManager.shared.closeDatabase(); try? FileManager.default.removeItem(at: sessionRoot) }
        let writer = DataCoreManager.shared.writer()
        let id = try writer.registerImportedImage(uuid: "submask-image", path: original.path,
                                                  fileName: original.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "submask-variant", imagePK: id)
        let image = try XCTUnwrap(try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: document, context: nil).first)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = try XCTUnwrap(image.primaryVariant)
        let layer = LayerBase(uuid: "submask-layer", name: "Compound", context: nil)
        let input = try NativeMaskArchive.drawingMasks([
            .init(id: a, raster: first), .init(id: b, raster: second)
        ])
        let archive = try input.composingMask(root, components: [
            .init(sourceID: a, id: c), .init(sourceID: b, id: d)
        ])
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: archive, id: root))
        variant.layers.append(layer)
        variant.activeLayerIndex = 1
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
        let gradient = LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5))

        XCTAssertTrue(try GradientMaskEditor.applyLinearSubmask(gradient, mode: .add, to: variant))

        let persistedAfter = try storedAsset()
        XCTAssertNotEqual(persistedAfter.data, persistedBefore.data)
        // Every publication of a native compound stores a fresh asset UUID
        // (the storage's identity law); compare the stored graph instead.
        let graph = try XCTUnwrap(persistedAfter.archive.compositeMask(for: persistedAfter.id))
        XCTAssertEqual(graph.components.count, 3)
        // Storage rebinds every component UUID (the identity law), so the
        // frozen components are identified by position and coverage.
        XCTAssertEqual(try graph.components[0].archive.raster(for: graph.components[0].id), first)
        XCTAssertEqual(try graph.components[1].archive.raster(for: graph.components[1].id), second)
        let added = try XCTUnwrap(graph.components.last)
        XCTAssertEqual(added.composition.mode, .add)
        let size = GradientMaskGeometry.Dimensions(width: 41, height: 21)
        let expectedRaster = try GradientMaskGeometry.parameters(
            linear: gradient, dimensions: size).raster(width: 41, height: 21)
        XCTAssertEqual(try added.archive.raster(for: added.id), expectedRaster)
        // The stored layer's display cache is the recomposed coverage.
        let expected = try composedCoverage(appending: expectedRaster, mode: .add)
        XCTAssertEqual(try reopened().mask, expected.map { Float($0) / 255 })
        XCTAssertEqual(try reopened().maskUUID, persistedAfter.id.uuidString)

        history.undo(for: variant)
        XCTAssertEqual(try storedAsset(), persistedBefore)
        XCTAssertEqual(try reopened().mask, persistedBefore.raster.pixels.map { Float($0) / 255 })
        history.redo(for: variant)
        XCTAssertEqual(try storedAsset(), persistedAfter)
        XCTAssertEqual(try reopened().mask, expected.map { Float($0) / 255 })
        XCTAssertEqual(try Data(contentsOf: original), Data([0]))
    }
}
