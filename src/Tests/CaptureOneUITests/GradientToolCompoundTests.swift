import XCTest
import AppCoreShared
import DataCore
import ImageCore

/// The gradient TOOL on a native compound - the measured
/// LocalAdjustmentMask maskByUpdatingOrAddingComponent:type:error: dispatch
/// (ImageProcessing disassembly 0x65b8): the SELECTED component is replaced
/// by the incoming gradient (any type, keeping its composition record and
/// position), or with no selection the topmost component of the matching
/// procedural kind, or with no match at all the gradient is added with the
/// default composition (enabled, opacity 1, add). The selection index
/// carries to the published result.
@MainActor
final class GradientToolCompoundTests: XCTestCase {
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

    private let size = GradientMaskGeometry.Dimensions(width: 41, height: 21)

    private func gradientParameters(start x: Double) throws -> NativeMaskArchive.ProceduralParameters {
        try GradientMaskGeometry.parameters(
            linear: LinearGradientMask(start: CGPoint(x: x, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)),
            dimensions: size)
    }

    private func radialParameters(feather: Double) throws -> NativeMaskArchive.ProceduralParameters {
        try GradientMaskGeometry.parameters(
            radial: RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                                       radius: CGSize(width: 0.6, height: 0.6),
                                       rotation: 0, feather: feather),
            dimensions: size)
    }

    private func makeVariant(_ archive: NativeMaskArchive) throws -> (VariantBase, LayerBase) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/gradient-tool-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Compound", type: .adjustment,
                              context: variant.managedObjectContext)
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: archive, id: root))
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        return (variant, layer)
    }

    private func drawingCompound(selection: Int? = nil,
                                 composition: NativeMaskCompositionParameters? = nil) throws -> NativeMaskArchive {
        let input = try NativeMaskArchive.drawingMasks([
            .init(id: a, raster: first), .init(id: b, raster: second)
        ])
        var nameData: Data?
        if let selection { nameData = try NativeMaskMetadata.settingSelectedSubmaskIndex(selection, in: Data()) }
        return try input.composingMask(root, components: [
            .init(sourceID: a, id: c, composition: composition),
            .init(sourceID: b, id: d)
        ], nameData: nameData)
    }

    @discardableResult
    private func mixedCompound(linear: NativeMaskArchive.ProceduralParameters,
                               radial: NativeMaskArchive.ProceduralParameters) throws -> NativeMaskArchive {
        let radialSource = UUID()
        var archive = try NativeMaskArchive.drawingMasks([.init(id: a, raster: first)])
        archive = try archive.settingProceduralMask(.init(id: b, width: 41, height: 21, parameters: linear))
        archive = try archive.settingProceduralMask(.init(id: radialSource, width: 41, height: 21,
                                                          parameters: radial))
        let radialComponent = UUID()
        return try archive.composingMask(root, components: [
            .init(sourceID: a, id: c),
            .init(sourceID: b, id: d),
            .init(sourceID: radialSource, id: radialComponent)
        ])
    }

    func testToolDragReplacesTheSelectedComponentWithItsCompositionPreserved() throws {
        let composition = try NativeMaskCompositionParameters(opacity: 0.5, mode: .subtract)
        let archive = try drawingCompound(selection: 0, composition: composition)
        let (variant, layer) = try makeVariant(archive)

        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)), to: variant))

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components.count, 2, "the selected component is replaced, not added")
        let replaced = graph.components[0]
        let parameters = try gradientParameters(start: 0.1)
        XCTAssertEqual(try replaced.archive.proceduralParameters(for: replaced.id)?.kind, .linear)
        XCTAssertEqual(try replaced.archive.raster(for: replaced.id),
                       try parameters.raster(width: 41, height: 21))
        // The measured replace law: the incoming inherits the target's
        // 16-byte composition record.
        XCTAssertEqual(replaced.composition.opacity, 0.5)
        XCTAssertEqual(replaced.composition.mode, .subtract)
        XCTAssertEqual(try graph.components[1].archive.raster(for: d), second)
        // The selection index carries to the published result.
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 0)
        let expected = try NativeMaskCompositionParameters.blending(
            second.pixels, over: try parameters.raster(width: 41, height: 21).pixels, mode: .add)
        XCTAssertEqual(after.raster.pixels, expected)
        XCTAssertEqual(layer.mask, expected.map { Float($0) / 255 })
    }

    func testToolDragWithoutSelectionReplacesTheMatchingKind() throws {
        let oldGradient = try gradientParameters(start: 0.1)
        let oldRadial = try radialParameters(feather: 0.2)
        let archive = try mixedCompound(linear: oldGradient, radial: oldRadial)
        let (variant, layer) = try makeVariant(archive)

        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.3, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)), to: variant))

        let graph = try XCTUnwrap(layer.nativeMaskAsset?.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components.count, 3, "the matching linear component is replaced, not added")
        // The replaced child carries the incoming's UUID: address it by position.
        let replaced = graph.components[1]
        let newParameters = try gradientParameters(start: 0.3)
        XCTAssertEqual(try replaced.archive.proceduralParameters(for: replaced.id)?.kind, .linear)
        XCTAssertEqual(try replaced.archive.raster(for: replaced.id),
                       try newParameters.raster(width: 41, height: 21))
        XCTAssertEqual(try graph.components[0].archive.raster(for: c), first, "the drawing stays untouched")
        XCTAssertEqual(try graph.components[2].archive.raster(for: graph.components[2].id),
                       try oldRadial.raster(width: 41, height: 21), "the radial stays untouched")
    }

    func testToolDragAddsWhenNothingMatches() throws {
        let archive = try drawingCompound(selection: nil)
        let (variant, layer) = try makeVariant(archive)
        let before = try XCTUnwrap(layer.nativeMaskAsset)

        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)), to: variant))

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(after.data, before.data)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components.count, 3)
        let added = try XCTUnwrap(graph.components.last)
        XCTAssertEqual(added.composition.opacity, 1)
        XCTAssertEqual(added.composition.mode, .add)
        let parameters = try gradientParameters(start: 0.1)
        XCTAssertEqual(try added.archive.raster(for: added.id),
                       try parameters.raster(width: 41, height: 21))
        XCTAssertEqual(try graph.components[0].archive.raster(for: c), first)
        XCTAssertEqual(try graph.components[1].archive.raster(for: d), second)
    }

    func testToolDragRadialMatchesOnlyRadialComponents() throws {
        let linear = try gradientParameters(start: 0.1)
        let radial = try radialParameters(feather: 0.2)
        let archive = try mixedCompound(linear: linear, radial: radial)
        let (variant, layer) = try makeVariant(archive)

        XCTAssertTrue(try GradientMaskEditor.applyRadial(
            RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.6, height: 0.6),
                               rotation: 0, feather: 0.8), to: variant))

        let graph = try XCTUnwrap(layer.nativeMaskAsset?.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components.count, 3)
        // The radial match is the THIRD component; the linear and the
        // drawing keep their authored rasters.
        let replaced = graph.components[2]
        XCTAssertEqual(try replaced.archive.proceduralParameters(for: replaced.id)?.kind, .radial)
        let newRadial = try radialParameters(feather: 0.8)
        XCTAssertEqual(try replaced.archive.raster(for: replaced.id),
                       try newRadial.raster(width: 41, height: 21))
        XCTAssertEqual(try graph.components[1].archive.raster(for: d),
                       try linear.raster(width: 41, height: 21), "the linear component stays untouched")
        XCTAssertEqual(try graph.components[0].archive.raster(for: c), first)
    }

    func testToolDragComposesAFlatLumaLayerIntoACompound() throws {
        // The measured flat dispatch: a cached-Luma root (type 257 >= 255)
        // takes the ADD leg, composing the flat root into a compound under
        // the old UUID - the proven root/first-child alias - with the
        // incoming gradient carrying the default composition.
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/gradient-tool-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Luma", type: .adjustment,
                              context: variant.managedObjectContext)
        let lumaParameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        let lumaRaster = NativeMaskArchive.Raster(width: 41, height: 21,
                                                  pixels: Array(repeating: 128, count: 41 * 21))
        let lumaArchive = try NativeMaskArchive.cachedLumaMasks([
            .init(id: root, raster: lumaRaster, parameters: lumaParameters)
        ])
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: lumaArchive, id: root))
        variant.layers = [layer]
        variant.activeLayerIndex = 0

        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)), to: variant))

        let after = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(after.archive.compositeMask(for: root))
        XCTAssertEqual(graph.components.count, 2)
        // The flat-add alias: the compound root and its first primitive
        // child share the old root's UUID.
        XCTAssertEqual(graph.components[0].id, root)
        XCTAssertEqual(graph.components[0].composition.opacity, 1)
        XCTAssertEqual(graph.components[0].composition.mode, .add)
        let composedLuma = try XCTUnwrap(graph.components[0].archive.cachedLumaMask(for: root))
        XCTAssertEqual(composedLuma.parameters, lumaParameters)
        XCTAssertEqual(composedLuma.raster.pixels, lumaRaster.pixels)
        XCTAssertNotEqual(graph.components[1].id, root)
        XCTAssertEqual(graph.components[1].composition.opacity, 1)
        XCTAssertEqual(graph.components[1].composition.mode, .add)
        let parameters = try gradientParameters(start: 0.1)
        XCTAssertEqual(try graph.components[1].archive.raster(for: graph.components[1].id),
                       try parameters.raster(width: 41, height: 21))
        let expected = try NativeMaskCompositionParameters.blending(
            try parameters.raster(width: 41, height: 21).pixels, over: lumaRaster.pixels, mode: .add)
        XCTAssertEqual(after.raster.pixels, expected)
        XCTAssertEqual(layer.mask, expected.map { Float($0) / 255 })
    }

    // MARK: - The drag preview (the same dispatch in memory)

    /// The preview's coverage is exactly the coverage the commit will
    /// publish: the selected-component replace leg, in memory.
    func testPreviewRasterMatchesTheSelectedReplaceCommit() throws {
        let composition = try NativeMaskCompositionParameters(opacity: 0.5, mode: .subtract)
        let archive = try drawingCompound(selection: 0, composition: composition)
        let (variant, layer) = try makeVariant(archive)
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let parameters = try gradientParameters(start: 0.1)

        let preview = try GradientMaskEditor.toolPreviewRaster(parameters, of: asset, size: size)
        // The committed asset is untouched: the preview only reads it.
        XCTAssertEqual(layer.nativeMaskAsset?.data, asset.data)

        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)), to: variant))
        XCTAssertEqual(preview.pixels, try XCTUnwrap(layer.nativeMaskAsset).raster.pixels)
    }

    /// The matching-kind replace and the no-match add legs, previewed exactly
    /// as committed.
    func testPreviewRasterMatchesTheMatchingKindAndAddCommits() throws {
        let oldGradient = try gradientParameters(start: 0.1)
        let oldRadial = try radialParameters(feather: 0.2)
        let archive = try mixedCompound(linear: oldGradient, radial: oldRadial)
        let (variant, layer) = try makeVariant(archive)
        let parameters = try gradientParameters(start: 0.3)
        let preview = try GradientMaskEditor.toolPreviewRaster(
            parameters, of: try XCTUnwrap(layer.nativeMaskAsset), size: size)
        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.3, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)), to: variant))
        XCTAssertEqual(preview.pixels, try XCTUnwrap(layer.nativeMaskAsset).raster.pixels)

        let drawArchive = try drawingCompound(selection: nil)
        let (other, otherLayer) = try makeVariant(drawArchive)
        let addParameters = try gradientParameters(start: 0.1)
        let addPreview = try GradientMaskEditor.toolPreviewRaster(
            addParameters, of: try XCTUnwrap(otherLayer.nativeMaskAsset), size: size)
        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)), to: other))
        XCTAssertEqual(addPreview.pixels, try XCTUnwrap(otherLayer.nativeMaskAsset).raster.pixels)
    }

    /// The flat cached-Luma root: the preview composes the same compound the
    /// commit's ADD leg produces, under the old UUID.
    func testPreviewRasterComposesAFlatLumaRootLikeTheCommit() throws {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/gradient-tool-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Luma", type: .adjustment,
                              context: variant.managedObjectContext)
        let lumaParameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        let lumaRaster = NativeMaskArchive.Raster(width: 41, height: 21,
                                                  pixels: Array(repeating: 128, count: 41 * 21))
        let lumaArchive = try NativeMaskArchive.cachedLumaMasks([
            .init(id: root, raster: lumaRaster, parameters: lumaParameters)
        ])
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: lumaArchive, id: root))
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        let parameters = try gradientParameters(start: 0.1)

        let preview = try GradientMaskEditor.toolPreviewRaster(
            parameters, of: try XCTUnwrap(layer.nativeMaskAsset), size: size)

        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)), to: variant))
        XCTAssertEqual(preview.pixels, try XCTUnwrap(layer.nativeMaskAsset).raster.pixels)
        XCTAssertEqual(preview.width, 41)
        XCTAssertEqual(preview.height, 21)
    }

    func testToolDragPersistsUndoRedoAndReopensThroughTheDocument() throws {
        let sessionRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("GradientTool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: true)
        let document = sessionRoot.appendingPathComponent("Session.cosessiondb")
        let original = sessionRoot.appendingPathComponent("frame.nef")
        try Data([0]).write(to: original)
        try DataCoreManager.shared.createDatabase(at: document, for: 0)
        defer { DataCoreManager.shared.closeDatabase(); try? FileManager.default.removeItem(at: sessionRoot) }
        let writer = DataCoreManager.shared.writer()
        let id = try writer.registerImportedImage(uuid: "gradient-tool-image", path: original.path,
                                                  fileName: original.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "gradient-tool-variant", imagePK: id)
        let image = try XCTUnwrap(try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: document, context: nil).first)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = try XCTUnwrap(image.primaryVariant)
        let layer = LayerBase(uuid: "gradient-tool-layer", name: "Compound", context: nil)
        layer.setNativeMaskAsset(try NativeMaskAsset(
            archive: try drawingCompound(selection: 0,
                                         composition: .init(opacity: 0.5, mode: .subtract)), id: root))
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

        XCTAssertTrue(try GradientMaskEditor.applyLinear(
            LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)), to: variant))

        let persistedAfter = try storedAsset()
        XCTAssertNotEqual(persistedAfter.data, persistedBefore.data)
        let graph = try XCTUnwrap(persistedAfter.archive.compositeMask(for: persistedAfter.id))
        XCTAssertEqual(graph.components.count, 2)
        let replaced = graph.components[0]
        XCTAssertEqual(replaced.composition.opacity, 0.5)
        XCTAssertEqual(replaced.composition.mode, .subtract)
        XCTAssertEqual(try replaced.archive.proceduralParameters(for: replaced.id)?.kind, .linear)
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 0)
        let parameters = try gradientParameters(start: 0.1)
        let expected = try NativeMaskCompositionParameters.blending(
            second.pixels, over: try parameters.raster(width: 41, height: 21).pixels, mode: .add)
        XCTAssertEqual(try reopened().mask, expected.map { Float($0) / 255 })
        XCTAssertEqual(try reopened().maskUUID, persistedAfter.id.uuidString)

        history.undo(for: variant)
        XCTAssertEqual(try storedAsset(), persistedBefore)
        history.redo(for: variant)
        XCTAssertEqual(try storedAsset(), persistedAfter)
        XCTAssertEqual(try reopened().mask, expected.map { Float($0) / 255 })
        XCTAssertEqual(try Data(contentsOf: original), Data([0]))
    }
}
