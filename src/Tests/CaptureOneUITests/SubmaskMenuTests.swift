import XCTest
import AppCoreShared
import DataCore
import ImageCore

/// The "Add Submask" menu's tool-kind flow, measured from the original:
/// createSubmaskWithMaskType:maskOperation: dispatches Brush / Magic Brush /
/// gradient / AI Select kinds onto
/// createEmptySubmaskForCursorToolWithCursor:blendMode:, whose
/// createAndSelectSubmaskWithMaskContents: body owns the promotion naming
/// law, the selection index and the raw-template undo action. The naming-law
/// cases mirror the live probe against the original's MOVariant class.
@MainActor
final class SubmaskMenuTests: XCTestCase {
    private let rootA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let rootB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let compA = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    private let compB = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!

    private let drawn = NativeMaskArchive.Raster(
        width: 41, height: 21,
        pixels: (0..<(41 * 21)).map { UInt8(30 + $0 % 97) })

    /// A fresh unbound adjustment layer: the port's flat layer-mask state
    /// (source(for:) synthesizes the empty drawn pack on the raw grid).
    private func makeEmptyVariant(layerName: String) throws -> (VariantBase, LayerBase) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/submask-menu-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: layerName, type: .adjustment,
                              context: variant.managedObjectContext)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        return (variant, layer)
    }

    /// An existing two-component compound on a user-renamed layer.
    private func makeCompoundVariant() throws -> (VariantBase, LayerBase) {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        let input = try NativeMaskArchive.drawingMasks([.init(id: rootA, raster: drawn)])
        let archive = try input.composingMask(rootB, components: [.init(sourceID: rootA, id: compA)])
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: archive, id: rootB))
        return (variant, layer)
    }

    private func submaskNames(_ graph: NativeMaskArchive.CompositeMask) -> [String?] {
        graph.components.map { NativeMaskMetadata.submaskName(in: $0.nameData) }
    }

    private var emptyPixels: [UInt8] { Array(repeating: UInt8(0), count: 200 * 100) }

    // MARK: - The naming law (live-probed against MOVariant)

    func testUniqueNameWithTemplateFollowsTheScannerLaw() {
        // max + 1, never the count; a bare name without an index never matches.
        XCTAssertEqual(SubmaskNaming.uniqueNameWithTemplate("Brush {i}", over: []), "Brush 1")
        XCTAssertEqual(SubmaskNaming.uniqueNameWithTemplate("Brush {i}", over: ["Brush 1"]), "Brush 2")
        XCTAssertEqual(SubmaskNaming.uniqueNameWithTemplate("Brush {i}", over: ["Brush 1", "Brush 2"]), "Brush 3")
        XCTAssertEqual(SubmaskNaming.uniqueNameWithTemplate("Brush {i}", over: ["Brush"]), "Brush 1")
        XCTAssertEqual(SubmaskNaming.uniqueNameWithTemplate("Brush {i}", over: ["Brush 10", "Brush 2"]), "Brush 11")
        // A name without the marker is returned verbatim.
        XCTAssertEqual(SubmaskNaming.uniqueNameWithTemplate("Brush", over: ["Brush 1"]), "Brush")
    }

    func testUniqueNameAppendsTheMarkerWhenMissing() {
        XCTAssertEqual(SubmaskNaming.uniqueName("Brush", over: []), "Brush 1")
        XCTAssertEqual(SubmaskNaming.uniqueName("Brush", over: ["Brush 1"]), "Brush 2")
        XCTAssertEqual(SubmaskNaming.uniqueName("Brush", over: ["Brush"]), "Brush 1")
        XCTAssertEqual(SubmaskNaming.uniqueName("My Photo", over: []), "My Photo 1")
        XCTAssertEqual(SubmaskNaming.uniqueName("Brush {i}", over: ["Brush"]), "Brush 1")
    }

    func testUserRenamedLayerDetection() {
        // Default stems (with any index suffix) are not user renames; the
        // group template is NOT part of the default set, so "Mask" counts
        // as renamed - both measured against the original.
        XCTAssertFalse(SubmaskNaming.isUserRenamedLayerName("Brush Mask 1"))
        XCTAssertFalse(SubmaskNaming.isUserRenamedLayerName("Brush Mask"))
        XCTAssertFalse(SubmaskNaming.isUserRenamedLayerName("Magic Brush Mask 2"))
        XCTAssertFalse(SubmaskNaming.isUserRenamedLayerName("Submask 1"))
        XCTAssertFalse(SubmaskNaming.isUserRenamedLayerName("Luma Range 2"))
        XCTAssertTrue(SubmaskNaming.isUserRenamedLayerName("Mask"))
        XCTAssertTrue(SubmaskNaming.isUserRenamedLayerName("Mask 3"))
        XCTAssertTrue(SubmaskNaming.isUserRenamedLayerName("My Holiday"))
    }

    func testCursorToolTemplates() {
        XCTAssertEqual(SubmaskNaming.submaskTemplate(for: .brush), "Brush {i}")
        XCTAssertEqual(SubmaskNaming.submaskTemplate(for: .magicBrush), "Magic Brush {i}")
        XCTAssertEqual(SubmaskNaming.submaskTemplate(for: .linearGradient), "Linear Gradient {i}")
        XCTAssertEqual(SubmaskNaming.submaskTemplate(for: .radialGradient), "Radial Gradient {i}")
        XCTAssertEqual(SubmaskNaming.submaskTemplate(for: .aiSelect), "AI Select {i}")
        XCTAssertEqual(SubmaskNaming.layerTemplate(for: .brush), "Brush Mask {i}")
        XCTAssertEqual(SubmaskNaming.layerTemplate(for: .magicBrush), "Magic Brush Mask {i}")
        XCTAssertEqual(SubmaskNaming.groupLayerTemplate, "Mask {i}")
    }

    // MARK: - The empty-submask flow

    func testBrushSubmaskOnDefaultNamedLayerPromotesAndRenames() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "Brush Mask 1")

        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .brush, operation: .add, in: variant))

        // The unbound empty mask became a compound with the new empty submask.
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(try asset.archive.compositeMask(for: asset.id))
        XCTAssertEqual(graph.components.count, 2)
        // The original submask carries the default-named layer's name; the
        // layer itself became a fresh group layer.
        XCTAssertEqual(submaskNames(graph), ["Brush Mask 1", "Brush 1"])
        XCTAssertEqual(layer.name, "Mask 1")
        // The selection moved to the NEW submask.
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 1)
        // The new component carries the measured record and the empty raster.
        let added = try XCTUnwrap(graph.components.last)
        XCTAssertEqual(added.composition.enabled, true)
        XCTAssertEqual(added.composition.opacity, 1)
        XCTAssertEqual(added.composition.mode, .add)
        XCTAssertEqual(try added.archive.raster(for: added.id).pixels, emptyPixels)
        // Two empty components compose to the empty grid.
        XCTAssertEqual(asset.raster.pixels, emptyPixels)
        XCTAssertEqual(layer.maskWidth, 200)
        XCTAssertEqual(layer.maskHeight, 100)
        XCTAssertTrue(variant.isModified)
    }

    func testMagicBrushSubmaskOnUserRenamedLayerNamesOriginalByType() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")

        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .magicBrush, operation: .intersect, in: variant))

        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(try asset.archive.compositeMask(for: asset.id))
        XCTAssertEqual(graph.components.count, 2)
        // The user-renamed layer keeps its name; the original submask is named
        // after its own TYPE (a drawn mask without an AI generator -> Brush),
        // uniquified before the new submask's name.
        XCTAssertEqual(layer.name, "My Holiday")
        XCTAssertEqual(submaskNames(graph), ["Brush 1", "Magic Brush 1"])
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 1)
        XCTAssertEqual(graph.components[1].composition.mode, .intersect)
    }

    func testRadialGradientSubmaskAppendsToExistingCompound() throws {
        let (variant, layer) = try makeCompoundVariant()
        let compoundRoot = try XCTUnwrap(layer.nativeMaskAsset).id

        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .radialGradient, operation: .subtract, in: variant))

        // The compound already existed: no promotion renaming, just the append.
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(try asset.archive.compositeMask(for: compoundRoot))
        XCTAssertEqual(graph.components.count, 2)
        XCTAssertEqual(layer.name, "My Holiday")
        XCTAssertEqual(submaskNames(graph)[1], "Radial Gradient 1")
        XCTAssertEqual(graph.components[1].composition.mode, .subtract)
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 1)
        // The frozen component keeps its raster and gains no name.
        XCTAssertEqual(try graph.components[0].archive.raster(for: compA), drawn)
        XCTAssertNil(submaskNames(graph)[0])
    }

    func testSecondSubmaskOnACompoundNumbersAfterTheFirst() throws {
        let (variant, layer) = try makeCompoundVariant()
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .brush, operation: .add, in: variant))
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .brush, operation: .add, in: variant))

        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let graph = try XCTUnwrap(try asset.archive.compositeMask(for: asset.id))
        XCTAssertEqual(graph.components.count, 3)
        XCTAssertEqual(submaskNames(graph), [nil, "Brush 1", "Brush 2"])
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 2)
    }

    /// The Luma Range kind's measured dispatch (Main 0x100227d54, kind 0):
    /// the factory asks the UI delegate to present the range dialog with the
    /// operation's blend mode - the submask itself is created by the dialog's
    /// Apply, so no analytics runs on this path and the editor returns true
    /// for the presentation, not for a committed submask.
    func testLumaKindPresentsTheRangeDialogThroughTheDelegate() throws {
        let (variant, _) = try makeEmptyVariant(layerName: "My Holiday")
        var received: (VariantBase, NativeMaskCompositionParameters.Mode)?
        SubmaskMenuEditor.lumaRangeDialogPresenter = { maskVariant, mode in
            received = (maskVariant, mode)
        }
        defer { SubmaskMenuEditor.lumaRangeDialogPresenter = nil }
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .lumaRange, operation: .add, in: variant))
        XCTAssertEqual(received?.1, .add)
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .lumaRange, operation: .intersect, in: variant))
        XCTAssertEqual(received?.1, .intersect)
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .lumaRange, operation: .subtract, in: variant))
        XCTAssertEqual(received?.1, .subtract)
        XCTAssertTrue(received?.0 === variant)
    }

    /// The measured guard (Main 0x100227e38..0x100227e58): while the image's
    /// mask is a drawing mask the menu action silently does nothing.
    func testLumaKindSilentlyDoesNothingWhileTheImageMaskIsADrawingMask() throws {
        let (variant, _) = try makeEmptyVariant(layerName: "My Holiday")
        variant.image?.isDrawingMask = true
        var presented = false
        SubmaskMenuEditor.lumaRangeDialogPresenter = { _, _ in presented = true }
        defer { SubmaskMenuEditor.lumaRangeDialogPresenter = nil }
        XCTAssertFalse(try SubmaskMenuEditor.createSubmask(kind: .lumaRange, operation: .add, in: variant))
        XCTAssertFalse(presented)
    }

    /// A variant without an image TRAPS in the original (brk #1); the port
    /// reports the failure. Without a delegate the port cannot present the
    /// dialog at all.
    func testLumaKindRequiresAnImageAndADelegate() throws {
        let (variant, _) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertThrowsError(try SubmaskMenuEditor.createSubmask(kind: .lumaRange, operation: .add, in: variant))
        let imageless = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
        imageless.mcVariant = MCVariant(dictionary: [:])
        SubmaskMenuEditor.lumaRangeDialogPresenter = { _, _ in }
        defer { SubmaskMenuEditor.lumaRangeDialogPresenter = nil }
        XCTAssertThrowsError(try SubmaskMenuEditor.createSubmask(kind: .lumaRange, operation: .add, in: imageless))
    }

    // MARK: - The menu surface (measured from the xib's validation table + the title table)

    /// The menu's kind order, measured from the xib's validation table (Main
    /// 0x101050928..0x101050c00: the submask<Op><Kind>: selectors appear per
    /// operation group in this order) - the same order inside every
    /// operation section.
    func testTheMenuKindOrderMatchesTheXibValidationTable() {
        XCTAssertEqual(SubmaskMenuEditor.Kind.menuOrder, [
            .subject, .background, .people, .aiSelect, .brush,
            .magicBrush, .radialGradient, .linearGradient, .lumaRange
        ])
        XCTAssertEqual(Set(SubmaskMenuEditor.Kind.menuOrder), Set(SubmaskMenuEditor.Kind.allCases))
    }

    /// The item titles are the BARE kind names (Main title table
    /// 0x1013bc1d8..0x1013bc798: SUBMASK_SUBJECT/BACKGROUND/PEOPLE, the
    /// CURSOR_TOOLTIP_AI_SELECT_TITLE for AI Select, and the *_NO_INDEX
    /// variants for the drawn/procedural kinds) - never the "{i}" templates.
    func testTheMenuItemTitlesAreTheBareKindNames() {
        XCTAssertEqual(SubmaskMenuEditor.Kind.subject.menuTitle, "Subject")
        XCTAssertEqual(SubmaskMenuEditor.Kind.background.menuTitle, "Background")
        XCTAssertEqual(SubmaskMenuEditor.Kind.people.menuTitle, "People")
        XCTAssertEqual(SubmaskMenuEditor.Kind.aiSelect.menuTitle, "AI Select")
        XCTAssertEqual(SubmaskMenuEditor.Kind.brush.menuTitle, "Brush")
        XCTAssertEqual(SubmaskMenuEditor.Kind.magicBrush.menuTitle, "Magic Brush")
        XCTAssertEqual(SubmaskMenuEditor.Kind.radialGradient.menuTitle, "Radial Gradient")
        XCTAssertEqual(SubmaskMenuEditor.Kind.linearGradient.menuTitle, "Linear Gradient")
        XCTAssertEqual(SubmaskMenuEditor.Kind.lumaRange.menuTitle, "Luma Range")
        for kind in SubmaskMenuEditor.Kind.menuOrder {
            XCTAssertFalse(kind.menuTitle.contains(SubmaskNaming.indexMarker))
        }
    }

    /// The section titles (COLocalizedStrings SUBMASK_ADD/SUBTRACT/
    /// INTERSECT): Add, Subtract, Intersect - the xib's operation group
    /// order, NOT the raw enum order (Intersect is raw 0).
    func testTheMenuSectionTitles() {
        XCTAssertEqual(SubmaskMenuEditor.Operation.add.menuTitle, "Add")
        XCTAssertEqual(SubmaskMenuEditor.Operation.subtract.menuTitle, "Subtract")
        XCTAssertEqual(SubmaskMenuEditor.Operation.intersect.menuTitle, "Intersect")
    }

    // MARK: - The AI segmentation kinds (measured from the SegmentationMaskingJobManager flow)

    /// A 4x2 mask whose rows are fully separated: row 0 empty, row 1 full.
    private var aiMask: ICMaskResult {
        ICMaskResult(samples: [0, 0, 0, 0, 1, 1, 1, 1], width: 4, height: 2)
    }

    private func aiGraph(_ layer: LayerBase) throws -> NativeMaskArchive.CompositeMask {
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        return try XCTUnwrap(try asset.archive.compositeMask(for: asset.id))
    }

    func testSubjectSubmaskRecordsTheGeneratorAndItsOwnTemplate() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createAISubmask(kind: .subject, operation: .add,
                                                            in: variant, mask: aiMask))
        let graph = try aiGraph(layer)
        XCTAssertEqual(graph.components.count, 2)
        // The user-renamed layer keeps its name; the original submask is named
        // by its own mask type (a plain drawn mask -> Brush 1), the promotion law.
        XCTAssertEqual(submaskNames(graph), ["Brush 1", "Subject Mask 1"])
        XCTAssertEqual(layer.name, "My Holiday")
        XCTAssertEqual(NativeMaskMetadata.maskGenerator(in: graph.components[1].nameData), "AISubject")
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 1)
        XCTAssertEqual(graph.components[1].composition.mode, .add)
    }

    func testBackgroundSubmaskRecordsTheBackgroundGenerator() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createAISubmask(kind: .background, operation: .subtract,
                                                            in: variant, mask: aiMask))
        let graph = try aiGraph(layer)
        XCTAssertEqual(submaskNames(graph), ["Brush 1", "Background Mask 1"])
        XCTAssertEqual(NativeMaskMetadata.maskGenerator(in: graph.components[1].nameData), "AIBackground")
        XCTAssertEqual(graph.components[1].composition.mode, .subtract)
    }

    func testPeopleSubmaskRecordsTheSkinGenerator() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createAISubmask(kind: .people, operation: .intersect,
                                                            in: variant, mask: aiMask))
        let graph = try aiGraph(layer)
        XCTAssertEqual(submaskNames(graph), ["Brush 1", "People Mask 1"])
        XCTAssertEqual(NativeMaskMetadata.maskGenerator(in: graph.components[1].nameData), "AISkin")
        XCTAssertEqual(graph.components[1].composition.mode, .intersect)
    }

    func testAISubmaskUniquifiesLikeEverySubmask() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createAISubmask(kind: .subject, operation: .add,
                                                            in: variant, mask: aiMask))
        XCTAssertTrue(try SubmaskMenuEditor.createAISubmask(kind: .subject, operation: .add,
                                                            in: variant, mask: aiMask))
        let graph = try aiGraph(layer)
        XCTAssertEqual(submaskNames(graph), ["Brush 1", "Subject Mask 1", "Subject Mask 2"])
    }

    /// The engine's mask lands as a drawn Gray8 raster on the layer's raw
    /// grid (200x100 for the fixture): the 4x2 source's row split falls at
    /// the resample's y=74/75 boundary (0.99 -> 252, 1.0 -> 255), and a
    /// same-size mask quantizes byte-for-byte.
    func testAISubmaskResamplesTheEngineMaskOntoTheRawGrid() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createAISubmask(kind: .subject, operation: .add,
                                                            in: variant, mask: aiMask))
        let graph = try aiGraph(layer)
        let raster = try XCTUnwrap(
            try graph.components[1].archive.raster(for: graph.components[1].id))
        XCTAssertEqual(raster.width, 200)
        XCTAssertEqual(raster.height, 100)
        XCTAssertEqual(raster.pixels[74 * 200 + 10], 252)
        XCTAssertEqual(raster.pixels[75 * 200 + 10], 255)

        // A same-size mask quantizes directly: 0.5 -> 128 on every pixel.
        let uniform = ICMaskResult(samples: Array(repeating: 0.5, count: 200 * 100),
                                   width: 200, height: 100)
        let (otherVariant, otherLayer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createAISubmask(kind: .people, operation: .add,
                                                            in: otherVariant, mask: uniform))
        let otherGraph = try aiGraph(otherLayer)
        let otherRaster = try XCTUnwrap(
            try otherGraph.components[1].archive.raster(for: otherGraph.components[1].id))
        XCTAssertEqual(otherRaster.pixels, Array(repeating: UInt8(128), count: 200 * 100))
    }

    func testAISubmaskRejectsTheNonAIKindsAndLayerlessVariants() throws {
        let (variant, _) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertThrowsError(try SubmaskMenuEditor.createAISubmask(kind: .brush, operation: .add,
                                                                   in: variant, mask: aiMask))
        let imageless = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
        imageless.mcVariant = MCVariant(dictionary: [:])
        XCTAssertThrowsError(try SubmaskMenuEditor.createSubmask(kind: .subject, operation: .add,
                                                                  in: imageless))
    }

    /// The AI kinds' job dispatch: without a real engine image the delivered
    /// mask is nil and nothing is authored, but the job STARTS (the measured
    /// manager returns immediately; the submask appears on completion).
    func testAIKindStartsWithoutAnImageFileAndAuthorsNothing() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .subject, operation: .add, in: variant))
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .background, operation: .add, in: variant))
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .people, operation: .add, in: variant))
        XCTAssertNil(layer.nativeMaskAsset)
    }

    func testRequiresAnActiveAdjustmentLayer() throws {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/submask-menu-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        variant.layers = [LayerBase(uuid: UUID().uuidString, name: "Background", type: .background,
                                    context: variant.managedObjectContext)]
        variant.activeLayerIndex = 0
        XCTAssertThrowsError(try SubmaskMenuEditor.createSubmask(kind: .brush, operation: .add, in: variant))
    }

    func testUndoRevertsTheSubmaskAndTheLayerRename() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "Brush Mask 1")
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .brush, operation: .add, in: variant))
        XCTAssertEqual(layer.name, "Mask 1")
        XCTAssertNotNil(layer.nativeMaskAsset)

        COUndoRedoManager.shared.undo(for: variant)

        // One history transaction: the undo restores the unbound empty mask
        // and the layer's original name. The snapshot application rebuilds the
        // layer objects, so the restored state is read back from the variant.
        let restored = try XCTUnwrap(variant.activeLayer)
        XCTAssertEqual(restored.name, "Brush Mask 1")
        XCTAssertNil(restored.nativeMaskAsset)
        XCTAssertTrue(restored.hasUnboundEmptyMask)
    }

    func testSettingSubmaskNameKeepsOtherMetadataAndBoundsChecks() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .brush, operation: .add, in: variant))
        let asset = try XCTUnwrap(layer.nativeMaskAsset)
        let archive = asset.archive
        let root = asset.id
        let graph = try XCTUnwrap(try archive.compositeMask(for: root))

        // Out-of-bounds indices refuse.
        XCTAssertThrowsError(try archive.settingSubmaskName("X", at: -1, for: root))
        XCTAssertThrowsError(try archive.settingSubmaskName("X", at: 2, for: root))

        // Renaming one component leaves the other names and the coverage
        // untouched; the name round-trips through the type-1 JSON.
        let renamed = try archive.settingSubmaskName("Renamed", at: 1, for: root)
        let renamedGraph = try XCTUnwrap(try renamed.compositeMask(for: root))
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: renamedGraph.components[1].nameData), "Renamed")
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: renamedGraph.components[0].nameData), "Brush 1")
        XCTAssertEqual(try renamedGraph.rawRaster().pixels, asset.raster.pixels)
        XCTAssertEqual(try renamedGraph.components[0].archive.raster(for: renamedGraph.components[0].id).pixels,
                       emptyPixels)
    }

    // MARK: - The submask rows (the Layers-tool outline, measured)

    /// The all-kinds compound: one component per measured row kind (the
    /// SubmaskViewModel classify pass), each with the composition mode the
    /// combination-icon law maps. The grid matches the drawn fixture (41x21).
    private func makeAllKindsLayer() throws -> (VariantBase, LayerBase) {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        let size = GradientMaskGeometry.Dimensions(width: 41, height: 21)
        let linear = try GradientMaskGeometry.parameters(
            linear: LinearGradientMask(start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.9, y: 0.5)),
            dimensions: size)
        let radial = try GradientMaskGeometry.parameters(
            radial: RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                                       radius: CGSize(width: 0.6, height: 0.6), rotation: 0, feather: 0.2),
            dimensions: size)
        let luma = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        let generatorData: (String, String) throws -> Data = { generator, name in
            try NativeMaskMetadata.settingMaskGenerator(generator,
                in: try NativeMaskMetadata.settingSubmaskName(name, in: Data()))
        }
        let brushSource = UUID(), subjectSource = UUID(), backgroundSource = UUID()
        let skinSource = UUID(), junkSource = UUID(), linearSource = UUID(), radialSource = UUID(), lumaSource = UUID()
        var archive = try NativeMaskArchive.drawingMasks([
            .init(id: brushSource, raster: drawn), .init(id: subjectSource, raster: drawn),
            .init(id: backgroundSource, raster: drawn), .init(id: skinSource, raster: drawn),
            .init(id: junkSource, raster: drawn)
        ])
        archive = try archive.settingProceduralMask(.init(id: linearSource, width: 41, height: 21,
                                                          parameters: linear))
        archive = try archive.settingProceduralMask(.init(id: radialSource, width: 41, height: 21,
                                                          parameters: radial))
        archive = try archive.addingCachedLumaMask(.init(id: lumaSource, raster: drawn, parameters: luma))
        let root = UUID()
        let compound = try archive.composingMask(root, components: [
            .init(sourceID: brushSource, id: UUID()),
            .init(sourceID: linearSource, id: UUID(), composition: .init(mode: .add)),
            .init(sourceID: radialSource, id: UUID(), composition: .init(mode: .intersect)),
            .init(sourceID: lumaSource, id: UUID(), composition: .init(mode: .subtract)),
            .init(sourceID: subjectSource, id: UUID(), composition: .init(mode: .erase),
                  nameData: try generatorData("AISubject", "Subject Mask 1")),
            .init(sourceID: backgroundSource, id: UUID(), composition: .init(mode: .maximum),
                  nameData: try generatorData("AIBackground", "Background Mask 1")),
            .init(sourceID: skinSource, id: UUID(), composition: .init(mode: .minimum),
                  nameData: try generatorData("AISkin", "People Mask 1")),
            .init(sourceID: junkSource, id: UUID(), composition: .init(mode: .add),
                  nameData: try generatorData("FutureAI", "Mystery"))
        ])
        layer.setNativeMaskAsset(try NativeMaskAsset(archive: compound, id: root))
        return (variant, layer)
    }

    /// The measured classify pass (Main 0x1000b2a0c): the Luma parameters
    /// select the Luma kind first, the procedural kind (3=linear, 4=radial)
    /// second, the generator metadata (AISubject/AIBackground/AISkin) third,
    /// and everything else - including an unknown generator - is Brush.
    func testKindClassifierMapsEveryMeasuredRowKind() throws {
        let (variant, layer) = try makeAllKindsLayer()
        let rows = try SubmaskMenuEditor.submaskRowModels(for: layer, variant: variant)
        XCTAssertEqual(rows.map(\.kind), [
            .brush, .linearGradient, .radialGradient, .lumaRange,
            .subject, .background, .people, .brush
        ])
    }

    /// The measured row law: index order, the "Submask" fallback name
    /// (SUBMASK_FALLBACK_NAME_NO_INDEX), the named components passing
    /// through, and the combination icons - index 0 hides the view, only
    /// Add/Intersect/Subtract carry an icon, and Erase/Maximum/Minimum hide
    /// it exactly like the native's byte-3 table {0,1,3,4,>5 -> hidden}.
    func testRowModelsFollowTheMeasuredRowLaw() throws {
        let (variant, layer) = try makeAllKindsLayer()
        let rows = try SubmaskMenuEditor.submaskRowModels(for: layer, variant: variant)

        XCTAssertEqual(rows.count, 8)
        XCTAssertEqual(rows.map(\.index), Array(0..<8))
        XCTAssertEqual(rows.map(\.name), [
            "Submask", "Submask", "Submask", "Submask",
            "Subject Mask 1", "Background Mask 1", "People Mask 1", "Mystery"
        ])
        XCTAssertEqual(rows.map(\.combination), [
            nil, .add, .intersect, .subtract, nil, nil, nil, .add
        ])
        // The row identity is the component's stable id.
        let graph = try XCTUnwrap(try layer.nativeMaskAsset?.archive
            .compositeMask(for: layer.nativeMaskAsset!.id))
        XCTAssertEqual(rows.map(\.id), graph.components.map(\.id))
    }

    /// The outline discloses rows only for compounds: a flat layer and a
    /// single-component compound have no children (isItemExpandable is false
    /// unless the submasks array is non-empty, and a one-component compound
    /// shows no submask rows).
    func testSubmaskRowsRequireACompound() throws {
        let (emptyVariant, emptyLayer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertEqual(try SubmaskMenuEditor.submaskRowModels(for: emptyLayer, variant: emptyVariant), [])
        let (variant, layer) = try makeCompoundVariant()
        XCTAssertEqual(try SubmaskMenuEditor.submaskRowModels(for: layer, variant: variant), [])
    }

    /// The measured rename commit (controlTextDidEndEditing:, Main
    /// 0x1000b247c): an empty or unchanged edit commits nothing, a real edit
    /// lands as ONE "Rename Mask" transaction, and the bounds refuse.
    func testRenameSubmaskCommitLaw() throws {
        let (variant, layer) = try makeCompoundVariant()
        let root = try XCTUnwrap(layer.nativeMaskAsset).id

        // Nothing is committed for an empty name.
        XCTAssertFalse(try SubmaskMenuEditor.renameSubmask("   ", at: 0, layer: layer, variant: variant))

        // A real edit lands under one named transaction.
        XCTAssertTrue(try SubmaskMenuEditor.renameSubmask("Alpha", at: 0, layer: layer, variant: variant))
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: try XCTUnwrap(
            try layer.nativeMaskAsset?.archive.compositeMask(for: root)).components[0].nameData), "Alpha")
        XCTAssertEqual(COUndoRedoManager.shared.stack(for: variant).currentItem?.name, "Rename Mask")

        // Nothing is committed for an unchanged or trimmed-unchanged name.
        XCTAssertFalse(try SubmaskMenuEditor.renameSubmask("Alpha", at: 0, layer: layer, variant: variant))
        XCTAssertFalse(try SubmaskMenuEditor.renameSubmask(" Alpha ", at: 0, layer: layer, variant: variant))

        // The bounds refuse.
        XCTAssertThrowsError(try SubmaskMenuEditor.renameSubmask("X", at: -1, layer: layer, variant: variant))
        XCTAssertThrowsError(try SubmaskMenuEditor.renameSubmask("X", at: 1, layer: layer, variant: variant))

        // One undo reverts the rename.
        COUndoRedoManager.shared.undo(for: variant)
        let restored = try XCTUnwrap(try variant.activeLayer?.nativeMaskAsset?
            .archive.compositeMask(for: root))
        XCTAssertNil(NativeMaskMetadata.submaskName(in: restored.components[0].nameData))
    }

    /// The rename re-selects the renamed submask - the measured
    /// changeActiveLocalAdjustmentLayer:newActiveSubmaskIndex: with the
    /// model's own index, INSIDE the rename transaction: renaming an
    /// unselected row also selects it.
    func testRenameSelectsTheRenamedSubmask() throws {
        // A one-component compound with nothing selected.
        let (variant, layer) = try makeCompoundVariant()
        let root = try XCTUnwrap(layer.nativeMaskAsset).id
        var graph = try XCTUnwrap(try layer.nativeMaskAsset?.archive.compositeMask(for: root))
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), -1)
        XCTAssertTrue(try SubmaskMenuEditor.renameSubmask("Alpha", at: 0, layer: layer, variant: variant))
        graph = try XCTUnwrap(try layer.nativeMaskAsset?.archive.compositeMask(for: root))
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 0)

        // A two-component compound whose selection sits on the new submask:
        // renaming the FIRST row moves the selection to it.
        let (other, otherLayer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .brush, operation: .add, in: other))
        let otherRoot = try XCTUnwrap(otherLayer.nativeMaskAsset).id
        var otherGraph = try XCTUnwrap(try otherLayer.nativeMaskAsset?.archive
            .compositeMask(for: otherRoot))
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: otherGraph.nameData), 1)
        XCTAssertTrue(try SubmaskMenuEditor.renameSubmask("Renamed", at: 0,
                                                          layer: otherLayer, variant: other))
        otherGraph = try XCTUnwrap(try otherLayer.nativeMaskAsset?.archive
            .compositeMask(for: otherRoot))
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: otherGraph.nameData), 0)
    }

    /// The Modify button's measured changeActiveLocalAdjustmentLayer:
    /// newActiveSubmaskIndex: - issued WITHOUT a temporal-change group, so a
    /// selection never enters the undo history. `nil` is the collapse reset
    /// (newActiveSubmaskIndex: -1).
    func testSelectSubmaskSetsAndClearsTheSelectionWithoutHistory() throws {
        let (variant, layer) = try makeCompoundVariant()
        let root = try XCTUnwrap(layer.nativeMaskAsset).id
        let stack = COUndoRedoManager.shared.stack(for: variant)

        XCTAssertTrue(try SubmaskMenuEditor.selectSubmask(at: 0, layer: layer, variant: variant))
        var graph = try XCTUnwrap(try layer.nativeMaskAsset?.archive.compositeMask(for: root))
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 0)
        XCTAssertTrue(stack.isEmpty)

        // Re-selecting the same submask stays a no-op success.
        XCTAssertTrue(try SubmaskMenuEditor.selectSubmask(at: 0, layer: layer, variant: variant))
        XCTAssertTrue(stack.isEmpty)

        // The collapse reset clears it (index -1).
        XCTAssertTrue(try SubmaskMenuEditor.selectSubmask(at: nil, layer: layer, variant: variant))
        graph = try XCTUnwrap(try layer.nativeMaskAsset?.archive.compositeMask(for: root))
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), -1)
        XCTAssertTrue(stack.isEmpty)
    }

    /// The measured createAndSelectSubmaskWithMaskContents: expands the
    /// layer's submask rows, so a freshly created submask is immediately
    /// revealed under its layer.
    func testCreateSubmaskExpandsTheRows() throws {
        let (variant, layer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertFalse(layer.expandSubmasks)
        XCTAssertTrue(try SubmaskMenuEditor.createSubmask(kind: .brush, operation: .add, in: variant))
        XCTAssertTrue(layer.expandSubmasks)
        XCTAssertEqual(try SubmaskMenuEditor.submaskRowModels(for: layer, variant: variant).count, 2)

        // The AI path routes through the same commit.
        let (other, otherLayer) = try makeEmptyVariant(layerName: "My Holiday")
        XCTAssertTrue(try SubmaskMenuEditor.createAISubmask(kind: .subject, operation: .add,
                                                             in: other, mask: aiMask))
        XCTAssertTrue(otherLayer.expandSubmasks)
    }
}
