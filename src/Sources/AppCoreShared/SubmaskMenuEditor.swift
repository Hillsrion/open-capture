import DataCore
import Foundation
import ImageCore

/// The Layers tool's "Add Submask" menu, measured end to end from the
/// original binary. Every menu action is a (kind, operation) pair dispatched
/// through createSubmaskWithMaskType:maskOperation: on the primary variant.
public enum SubmaskMenuEditor {

    // MARK: - The menu model (measured)

    /// The menu's submask kinds (the createSubmaskWithMaskType: stubs).
    public enum Kind: Int, CaseIterable {
        case lumaRange = 0
        case subject = 1
        case background = 2
        case people = 3
        case aiSelect = 4
        case radialGradient = 5
        case linearGradient = 6
        case brush = 7
        case magicBrush = 8

        /// The factory's kind switch (Main 0x100227d54): the tool kinds route
        /// to the empty-submask flow with the tool's cursor id.
        public var cursorToolID: CursorToolID? {
            switch self {
            case .aiSelect: return .aiSelect
            case .radialGradient: return .radialGradient
            case .linearGradient: return .linearGradient
            case .brush: return .brush
            case .magicBrush: return .magicBrush
            case .lumaRange, .subject, .background, .people: return nil
            }
        }

        /// The menu item titles, measured from the Main title table
        /// (0x1013bc1d8..0x1013bc798): the bare kind names - SUBMASK_SUBJECT
        /// "Subject", SUBMASK_BACKGROUND "Background", SUBMASK_PEOPLE
        /// "People", CURSOR_TOOLTIP_AI_SELECT_TITLE "AI Select", and the
        /// *_NO_INDEX variants for the drawn/procedural kinds.
        public var menuTitle: String {
            switch self {
            case .lumaRange: return "Luma Range"
            case .subject: return "Subject"
            case .background: return "Background"
            case .people: return "People"
            case .aiSelect: return "AI Select"
            case .radialGradient: return "Radial Gradient"
            case .linearGradient: return "Linear Gradient"
            case .brush: return "Brush"
            case .magicBrush: return "Magic Brush"
            }
        }

        /// The menu's kind order, measured from the xib's validation table
        /// (Main 0x101050928..0x101050c00: the submask<Op><Kind>: selectors
        /// appear per operation group in THIS order).
        public static let menuOrder: [Kind] = [
            .subject, .background, .people, .aiSelect, .brush,
            .magicBrush, .radialGradient, .linearGradient, .lumaRange
        ]
    }

    /// The menu's operations (0 = Intersect, 1 = Add, 2 = Subtract).
    public enum Operation: Int, CaseIterable {
        case intersect = 0
        case add = 1
        case subtract = 2

        /// The menu section titles (COLocalizedStrings SUBMASK_INTERSECT /
        /// SUBMASK_ADD / SUBMASK_SUBTRACT, measured in the Main title table).
        public var menuTitle: String {
            switch self {
            case .intersect: return "Intersect"
            case .add: return "Add"
            case .subtract: return "Subtract"
            }
        }

        /// The measured op-to-mode table at Main 0x101549a6c:
        /// Intersect -> 2, Add -> 0, Subtract -> 5 - verbatim the port's
        /// NativeMaskCompositionParameters.Mode raw values.
        public var compositionMode: NativeMaskCompositionParameters.Mode {
            switch self {
            case .intersect: return .intersect
            case .add: return .add
            case .subtract: return .subtract
            }
        }
    }

    /// The native cursor tool ids the menu's tool kinds carry.
    public enum CursorToolID: Int {
        case brush = 0x1d
        case magicBrush = 0x1e
        case linearGradient = 0x24
        case radialGradient = 0x25
        case aiSelect = 0x30
    }

    // MARK: - The dispatch (measured)

    /// One menu action. The tool kinds create an EMPTY submask for the tool's
    /// cursor; the Luma Range kind belongs to its range dialog
    /// (presentDialogForAddingNewLumaRangeSubmaskFor:, the port's Luma Range
    /// inspector family); the Subject/Background/People kinds start the AI
    /// segmentation job (the measured SegmentationMaskingJobManager flow),
    /// whose delivered mask is authored by createAISubmask below.
    @discardableResult
    public static func createSubmask(kind: Kind, operation: Operation,
                                      in variant: VariantBase) throws -> Bool {
        switch kind {
        case .brush, .magicBrush, .aiSelect, .linearGradient, .radialGradient:
            guard let tool = kind.cursorToolID else {
                throw failure("This submask kind has no cursor tool.")
            }
            return try createEmptySubmaskForCursorTool(tool, operation: operation, in: variant)
        case .lumaRange:
            return try presentLumaRangeDialog(operation: operation, in: variant)
        case .subject, .background, .people:
            return try startAISegmentationJob(kind: kind, operation: operation, in: variant)
        }
    }

    /// The UI delegate seam for the Luma Range kind - the measured
    /// presentDialogForAddingNewLumaRangeSubmaskFor:blendMode:
    /// analyticsReporter: (Main 0x100227e8c, on the menu action's uiDelegate).
    /// The menu action itself only ASKS the delegate to present the range
    /// dialog; the submask is created later by the dialog's Apply
    /// (LumaRangeSession over NativeLumaRangeMask.attaching), so the
    /// analytics tail never runs on this path in the original either.
    public static var lumaRangeDialogPresenter:
        ((VariantBase, NativeMaskCompositionParameters.Mode) -> Void)?

    /// The Luma Range kind's measured dispatch (Main 0x100227d54, kind 0):
    /// a variant without an image TRAPS in the original; while the image's
    /// mask is a drawing mask the action silently does nothing (no dialog,
    /// no submask, no analytics); otherwise the dialog is presented with the
    /// operation's blend mode from the same op-to-mode table as every kind.
    private static func presentLumaRangeDialog(operation: Operation,
                                               in variant: VariantBase) throws -> Bool {
        guard let image = variant.image else {
            throw failure("The Luma Range submask requires the variant's image.")
        }
        guard !image.isDrawingMask else { return false }
        guard let presenter = lumaRangeDialogPresenter else {
            throw failure("The Luma Range submask is created through its range dialog.")
        }
        presenter(variant, operation.compositionMode)
        return true
    }

    /// The AI kinds' measured dispatch (Main 0x100227d54): Subject and
    /// Background run the subject engine (Background is the inverted
    /// subject), People runs the skin engine; the delivered mask is authored
    /// through the same create-and-select flow as the drawn kinds.
    @discardableResult
    private static func startAISegmentationJob(kind: Kind, operation: Operation,
                                               in variant: VariantBase) throws -> Bool {
        guard let layer = variant.activeLayer, layer.type == .adjustment else {
            throw failure("Adding a submask requires an active local adjustment layer.")
        }
        guard let image = variant.image else {
            throw failure("AI segmentation requires the variant's image.")
        }
        let delivered: (ICMaskResult?) -> Void = { mask in
            guard variant.isAlive else { return }
            guard let mask else {
                print("[SubmaskMenuEditor] The \(kind) segmentation produced no mask.")
                return
            }
            do { _ = try createAISubmask(kind: kind, operation: operation,
                                         in: variant, mask: mask) }
            catch { print("[SubmaskMenuEditor] The \(kind) submask failed: \(error)") }
        }
        switch kind {
        case .subject:
            SubjectMaskingEngine.shared.selectSubjectResult(for: image, completion: delivered)
        case .background:
            SubjectMaskingEngine.shared.selectBackgroundResult(for: image, completion: delivered)
        case .people:
            SkinSegmentationEngine.shared.generateSkinMaskResult(for: image, completion: delivered)
        default:
            throw failure("This submask kind is not an AI segmentation kind.")
        }
        return true
    }

    /// The segmentation job's authoring half, measured from the original:
    /// the delivered mask becomes a drawn Gray8 raster on the layer's raw
    /// grid, its type-1 userdata records the AI generator
    /// (AISubject / AIBackground / AISkin), and the submask joins the
    /// compound through createAndSelectSubmaskWithMaskContents: with the
    /// kind's own template - so the promotion naming, selection index and
    /// undo action all follow the shared law.
    @discardableResult
    public static func createAISubmask(kind: Kind, operation: Operation,
                                       in variant: VariantBase, mask: ICMaskResult) throws -> Bool {
        let generator: String, template: String
        switch kind {
        case .subject: generator = "AISubject"; template = SubmaskNaming.aiSubjectSubmaskTemplate
        case .background: generator = "AIBackground"; template = SubmaskNaming.aiBackgroundSubmaskTemplate
        case .people: generator = "AISkin"; template = SubmaskNaming.aiPeopleSubmaskTemplate
        default: throw failure("This submask kind is not an AI segmentation kind.")
        }
        guard let layer = variant.activeLayer, layer.type == .adjustment else {
            throw failure("Adding a submask requires an active local adjustment layer.")
        }
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        let pixels = resampleToGray8(mask, width: size.width, height: size.height)
        let nameData = try NativeMaskMetadata.settingMaskGenerator(generator, in: Data())
        let contents = try NativeMaskArchive.drawingMasks(
            [.init(id: UUID(), raster: .init(width: size.width, height: size.height,
                                             pixels: pixels), nameData: nameData)])
        return try createAndSelectSubmask(with: contents,
                                          newSubmaskName: template,
                                          mode: operation.compositionMode,
                                          selectNewSubmask: true,
                                          layer: layer, variant: variant)
    }

    /// Bilinear resample of the engine's float mask onto the drawn raster's
    /// grid, quantized to Gray8 the way every drawn coverage is stored.
    private static func resampleToGray8(_ mask: ICMaskResult, width: Int, height: Int) -> [UInt8] {
        precondition(width > 0 && height > 0, "the raster grid is positive")
        guard mask.width > 0, mask.height > 0, mask.samples.count == mask.width * mask.height else {
            return Array(repeating: 0, count: width * height)
        }
        if mask.width == width, mask.height == height {
            return mask.samples.map { UInt8(min(255, max(0, $0 * 255)).rounded()) }
        }
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            // Sample at the destination pixel center, mapped back into the
            // source rectangle.
            let sy = (Float(y) + 0.5) * Float(mask.height) / Float(height) - 0.5
            let y0 = min(mask.height - 1, max(0, Int(sy.rounded(.down))))
            let y1 = min(mask.height - 1, y0 + 1)
            let ty = min(1, max(0, sy - Float(y0)))
            for x in 0..<width {
                let sx = (Float(x) + 0.5) * Float(mask.width) / Float(width) - 0.5
                let x0 = min(mask.width - 1, max(0, Int(sx.rounded(.down))))
                let x1 = min(mask.width - 1, x0 + 1)
                let tx = min(1, max(0, sx - Float(x0)))
                let s00 = mask.samples[y0 * mask.width + x0]
                let s10 = mask.samples[y0 * mask.width + x1]
                let s01 = mask.samples[y1 * mask.width + x0]
                let s11 = mask.samples[y1 * mask.width + x1]
                let top = s00 + (s10 - s00) * tx
                let bottom = s01 + (s11 - s01) * tx
                let value = min(1, max(0, top + (bottom - top) * ty))
                pixels[y * width + x] = UInt8((value * 255).rounded())
            }
        }
        return pixels
    }

    /// -[MOVariant createEmptySubmaskForCursorToolWithCursor:blendMode:]
    /// (AppCoreShared 0x39d1c0 -> Swift 0x39d068): an empty drawn mask on the
    /// variant's raw grid (createEmptyMaskOfType:0), named by the tool's
    /// submask TEMPLATE, then the shared create-and-select flow. On success
    /// the original re-arms the same cursor tool through the document's
    /// cursor manager - a UI-side tail this port performs in its toolbar.
    @discardableResult
    public static func createEmptySubmaskForCursorTool(_ tool: CursorToolID,
                                                        operation: Operation,
                                                        in variant: VariantBase) throws -> Bool {
        guard let layer = variant.activeLayer, layer.type == .adjustment else {
            throw failure("Adding a submask requires an active local adjustment layer.")
        }
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        let emptyID = UUID()
        let empty = try NativeMaskArchive.drawingMasks([.init(
            id: emptyID,
            raster: .init(width: size.width, height: size.height,
                          pixels: Array(repeating: 0, count: size.width * size.height)))])
        return try createAndSelectSubmask(with: empty,
                                         newSubmaskName: SubmaskNaming.submaskTemplate(for: tool),
                                         mode: operation.compositionMode,
                                         selectNewSubmask: true,
                                         layer: layer, variant: variant)
    }

    /// -[MOVariant createAndSelectSubmaskWithMaskContents:newSubmaskName:blendMode:
    /// selectNewSubmask:] (Swift body 0x39d204). One undo group, the measured
    /// promotion naming law, the selection index and the raw template as the
    /// undo action; any failure leaves the document untouched - the original
    /// wraps everything in beginTemporalChanges/cancelTemporalChanges.
    @discardableResult
    public static func createAndSelectSubmask(with contents: NativeMaskArchive,
                                              newSubmaskName template: String,
                                              mode: NativeMaskCompositionParameters.Mode,
                                              selectNewSubmask: Bool,
                                              layer: LayerBase, variant: VariantBase,
                                              expectedDatabaseGeneration: UUID? = nil) throws -> Bool {
        let generation = expectedDatabaseGeneration ?? DataCoreManager.shared.databaseGeneration
        let current = try LayerNativeMaskEditor.source(for: layer, in: variant,
                                                       expectedDatabaseGeneration: generation)
        guard let rootID = current.masks.first?.id else {
            throw failure("The layer has no native mask root.")
        }
        guard let incomingID = contents.masks.first?.id else {
            throw failure("The submask contents have no mask root.")
        }
        let before = try current.compositeMask(for: rootID)
        let oldSelection = NativeMaskMetadata.selectedSubmaskIndex(in: try current.nameData(for: rootID))

        // The composition record is (enabled, opacity 1, mode, 0); the import
        // rebinds the incoming root; the graph add is maskByAddingComponent.
        let composition = try NativeMaskCompositionParameters(enabled: true, opacity: 1, mode: mode)
        let primitive = try contents.settingCompositionParameters(composition, for: incomingID)
        let clone = try current.importingMask(from: primitive, id: incomingID)
        guard let importedID = clone.idMap[incomingID] else {
            throw failure("The submask could not be imported into the compound.")
        }
        var result = try clone.archive.editingGraph(for: rootID, .add(sourceID: importedID))
        guard let after = try result.compositeMask(for: rootID) else {
            throw failure("Adding the submask did not produce a compound mask.")
        }

        // submaskCount == 2 identifies the promotion of a flat layer mask.
        var renamedLayerName: String?
        if before == nil, after.components.count == 2 {
            let layerName = layer.name
            if SubmaskNaming.isUserRenamedLayerName(layerName) {
                // uniqueNameForOriginalSubmaskBasedOnMask: names the original
                // submask after its own MASK TYPE, uniquified.
                let originalTemplate = SubmaskNaming.submaskTemplate(for: after.components[0])
                    ?? SubmaskNaming.fallbackSubmaskTemplate
                let originalName = SubmaskNaming.uniqueSubmaskName(originalTemplate, over: after.components)
                result = try result.settingSubmaskName(originalName, at: 0, for: rootID)
            } else {
                // A default-named layer hands its name to the original submask
                // and becomes a fresh, uniquified group layer.
                result = try result.settingSubmaskName(layerName, at: 0, for: rootID)
                renamedLayerName = SubmaskNaming.uniqueLayerName(
                    SubmaskNaming.groupLayerTemplate,
                    over: variant.layers.filter { $0.type == .adjustment }.map { $0.name })
            }
        }

        // The NEW submask is named LAST, uniquified against the current names.
        guard let namedGraph = try result.compositeMask(for: rootID) else {
            throw failure("The compound mask disappeared while naming the submask.")
        }
        let submaskName = SubmaskNaming.uniqueSubmaskName(template, over: namedGraph.components)
        result = try result.settingSubmaskName(submaskName,
                                               at: namedGraph.components.count - 1, for: rootID)

        // The selection: the new submask, or the previously selected one. The
        // graph add cleared the root's selection metadata; write it back.
        let selection = selectNewSubmask ? namedGraph.components.count - 1 : oldSelection
        result = try result.settingNameData(
            try NativeMaskMetadata.settingSelectedSubmaskIndex(selection, in: Data()), for: rootID)

        let asset = try NativeMaskAsset(archive: result, id: rootID)
        // All failures above happened before any state changed. The single
        // history transaction below is the original's temporal-change group;
        // its undo action is the RAW template (commitTemporalChangesWithUndoAction:
        // receives the un-uniquified parameter).
        let previous = COVariantHistorySnapshot(variant: variant)
        var committed = false
        COUndoRedoManager.shared.beginGrouping(for: variant, actionName: template)
        if let renamedLayerName { layer.name = renamedLayerName }
        layer.setNativeMaskAsset(asset)
        variant.isModified = true
        committed = MaskEditPersistence.commit(variant, restoring: previous,
                                               expectedDatabaseGeneration: generation)
        COUndoRedoManager.shared.endGrouping(for: variant)
        if committed {
            layer.objectWillChange.send()
            variant.objectWillChange.send()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        }
        // The original also sets layer.expandSubmasks = YES here (the measured
        // createAndSelectSubmask), so the new submask's row is immediately
        // revealed under the layer.
        layer.expandSubmasks = true
        return committed
    }

    // MARK: - The submask rows (measured)

    /// One Layers-tool submask row. The native model is Capture One's
    /// SubmaskViewModel (Main: initWithLayer:mask:submaskIndex: 0x1000b2404,
    /// the classify pass and the row population 0x1000b12e8).
    public struct SubmaskRowModel: Identifiable, Equatable {
        /// The submask's index in the compound (the native submaskIndex).
        public let index: Int
        /// The component's stable identity.
        public let id: UUID
        /// nameOfSubmaskAtIndex:, with the measured "Submask" fallback
        /// (COLocalizedString SUBMASK_FALLBACK_NAME_NO_INDEX).
        public let name: String
        /// The row's kind (the native submaskType byte re-mapped onto the
        /// menu's Kind enum).
        public let kind: Kind
        /// The combination icon's mode: the first submask (index 0) carries
        /// the native byte 3 that HIDES the combination view; later submasks
        /// show their composition mode (Add 0 / Intersect 2 / Subtract 5).
        public let combination: NativeMaskCompositionParameters.Mode?
    }

    /// The native row classifier (Main 0x1000b2a0c): the submask's maskType
    /// selects 3 -> Linear Gradient, 4 -> Radial Gradient, 0x101 (257) ->
    /// Luma Range; maskType 0 consults the COMaskMetadataKeyGenerator values
    /// AISubject / AIBackground / AISkin, and everything else (no generator,
    /// an unknown generator, or a metadata error) is Brush.
    public static func kind(of component: NativeMaskArchive.CompositeMask.Component) -> Kind {
        if (try? component.archive.lumaRangeParameters(for: component.id)) != nil {
            return .lumaRange
        }
        if let procedural = try? component.archive.proceduralParameters(for: component.id) {
            switch procedural.kind {
            case .linear: return .linearGradient
            case .radial: return .radialGradient
            case .constant: break
            }
        }
        switch NativeMaskMetadata.maskGenerator(in: component.nameData) {
        case "AISubject": return .subject
        case "AIBackground": return .background
        case "AISkin": return .people
        default: return .brush
        }
    }

    /// The layer's submask rows, the outline tree's children of a layer row
    /// (the native getChildWithIndex:ofItem: over the layer's submasks). A
    /// layer with fewer than two components has no compound to disclose.
    public static func submaskRowModels(for layer: LayerBase,
                                        variant: VariantBase) throws -> [SubmaskRowModel] {
        guard let asset = layer.nativeMaskAsset,
              let compound = try asset.archive.compositeMask(for: asset.id),
              compound.components.count > 1 else { return [] }
        return try compound.components.enumerated().map { index, component in
            SubmaskRowModel(
                index: index,
                id: component.id,
                name: NativeMaskMetadata.submaskName(in: component.nameData)
                    ?? SubmaskNaming.fallbackSubmaskName,
                kind: kind(of: component),
                combination: combinationIconMode(of: component, at: index))
        }
    }

    /// The measured operation classifier (Main 0x1000b2cb4): the first
    /// submask, and every composition mode the table maps to byte 3 (erase,
    /// maximum, minimum - anything but Add 0, Intersect 2, Subtract 5),
    /// HIDES the combination view; only those three modes carry an icon.
    public static func combinationIconMode(of component: NativeMaskArchive.CompositeMask.Component,
                                            at index: Int) -> NativeMaskCompositionParameters.Mode? {
        guard index > 0, let mode = component.composition.mode else { return nil }
        switch mode {
        case .add, .intersect, .subtract: return mode
        case .erase, .maximum, .minimum: return nil
        }
    }

    /// The submask rename - the measured controlTextDidEndEditing: commit
    /// (Main 0x1000b247c). The caller hands in the raw edited string; a name
    /// that trims to empty, or equals the component's current name, commits
    /// nothing. Otherwise one "Rename Mask" transaction (RENAME_SUBMASK_
    /// ACTION_NAME) renames the component in place and re-selects the renamed
    /// submask (changeActiveLocalAdjustmentLayer:newActiveSubmaskIndex: with
    /// the model's own index, updateCursor:NO).
    @discardableResult
    public static func renameSubmask(_ rawName: String, at index: Int,
                                    layer: LayerBase, variant: VariantBase,
                                    expectedDatabaseGeneration: UUID? = nil) throws -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        let generation = expectedDatabaseGeneration ?? DataCoreManager.shared.databaseGeneration
        let current = try LayerNativeMaskEditor.source(for: layer, in: variant,
                                                       expectedDatabaseGeneration: generation)
        guard let rootID = current.masks.first?.id else {
            throw failure("The layer has no native mask root.")
        }
        guard let components = try current.compositeMask(for: rootID)?.components,
              index >= 0, index < components.count else {
            throw failure("The submask index is out of range.")
        }
        guard NativeMaskMetadata.submaskName(in: components[index].nameData) != name else {
            return false
        }
        var result = try current.settingSubmaskName(name, at: index, for: rootID)
        // The measured commit re-selects the renamed submask INSIDE the same
        // transaction (changeActiveLocalAdjustmentLayer:newActiveSubmaskIndex:
        // with the model's own index, updateCursor:NO) - so renaming an
        // unselected row also selects it.
        let rootName = try result.nameData(for: rootID)
        let reselected = try NativeMaskMetadata.settingSelectedSubmaskIndex(index, in: rootName)
        if reselected != rootName {
            result = try result.settingNameData(reselected, for: rootID)
        }
        let asset = try NativeMaskAsset(archive: result, id: rootID)
        let previous = COVariantHistorySnapshot(variant: variant)
        var committed = false
        COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Rename Mask")
        layer.setNativeMaskAsset(asset)
        variant.isModified = true
        committed = MaskEditPersistence.commit(variant, restoring: previous,
                                               expectedDatabaseGeneration: generation)
        COUndoRedoManager.shared.endGrouping(for: variant)
        if committed {
            layer.objectWillChange.send()
            variant.objectWillChange.send()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        }
        return committed
    }

    /// Selects a submask in the layer's compound - the Modify button's
    /// measured changeActiveLocalAdjustmentLayer:newActiveSubmaskIndex:
    /// (Main 0x101281e68), which the original issues WITHOUT a temporal-
    /// change group. `nil` is the collapse-of-the-active-layer reset
    /// (newActiveSubmaskIndex: -1).
    @discardableResult
    public static func selectSubmask(at index: Int?,
                                     layer: LayerBase, variant: VariantBase,
                                     expectedDatabaseGeneration: UUID? = nil) throws -> Bool {
        let generation = expectedDatabaseGeneration ?? DataCoreManager.shared.databaseGeneration
        let current = try LayerNativeMaskEditor.source(for: layer, in: variant,
                                                       expectedDatabaseGeneration: generation)
        guard let rootID = current.masks.first?.id else {
            throw failure("The layer has no native mask root.")
        }
        let rootName = try current.nameData(for: rootID)
        let updated = try NativeMaskMetadata.settingSelectedSubmaskIndex(index, in: rootName)
        guard updated != rootName else { return true }
        let result = try current.settingNameData(updated, for: rootID)
        let asset = try NativeMaskAsset(archive: result, id: rootID)
        let previous = COVariantHistorySnapshot(variant: variant)
        layer.setNativeMaskAsset(asset)
        variant.isModified = true
        let committed = MaskEditPersistence.commit(variant, restoring: previous,
                                                  expectedDatabaseGeneration: generation)
        if committed {
            layer.objectWillChange.send()
            variant.objectWillChange.send()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        }
        return committed
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "SubmaskMenuEditor", code: 1, userInfo: [
            NSLocalizedDescriptionKey: message
        ])
    }
}

/// MOVariant's measured naming surface (the COLocalization call sites pass
/// the literal argument "{i}", so every default layer and submask name is a
/// TEMPLATE; the uniquifier resolves the marker). English templates from the
/// original's en.lproj COLocalizedStrings table.
public enum SubmaskNaming {
    /// The literal marker every default template carries.
    public static let indexMarker = "{i}"

    // The submask templates (defaultSubmaskNameForCursor:, 0x1b68a0).
    public static let brushSubmaskTemplate = "Brush {i}"
    public static let magicBrushSubmaskTemplate = "Magic Brush {i}"
    public static let linearGradientSubmaskTemplate = "Linear Gradient {i}"
    public static let radialGradientSubmaskTemplate = "Radial Gradient {i}"
    public static let aiSelectSubmaskTemplate = "AI Select {i}"
    public static let lumaSubmaskTemplate = "Luma Range {i}"
    public static let fallbackSubmaskTemplate = "Submask {i}"
    /// The unnamed-submask fallback (COLocalizedString
    /// SUBMASK_FALLBACK_NAME_NO_INDEX): a bare "Submask", no index marker.
    public static let fallbackSubmaskName = "Submask"
    /// defaultSubmaskNameForSubmask:'s AI generator map (0x1b6968): the
    /// segmentation submasks carry their own templates, never Brush's.
    public static let aiSubjectSubmaskTemplate = "Subject Mask {i}"
    public static let aiBackgroundSubmaskTemplate = "Background Mask {i}"
    public static let aiPeopleSubmaskTemplate = "People Mask {i}"
    /// defaultGroupName -> GROUP_MASK_LAYER_NAME.
    public static let groupLayerTemplate = "Mask {i}"

    // The layer templates (defaultLayerNameForCursorTool:, 0x1b6778).
    public static let brushLayerTemplate = "Brush Mask {i}"
    public static let magicBrushLayerTemplate = "Magic Brush Mask {i}"
    public static let linearGradientLayerTemplate = "Linear Gradient Mask {i}"
    public static let radialGradientLayerTemplate = "Radial Gradient Mask {i}"
    public static let aiMaskLayerTemplate = "AI Mask {i}"

    /// defaultSubmaskNameForCursor: (0x1b68a0): 0x1d Brush, 0x1e Magic Brush,
    /// 0x24 Linear Gradient, 0x25 Radial Gradient, 0x30 AI Select; anything
    /// else falls back to the generic Submask template.
    public static func submaskTemplate(for tool: SubmaskMenuEditor.CursorToolID) -> String {
        switch tool {
        case .brush: return brushSubmaskTemplate
        case .magicBrush: return magicBrushSubmaskTemplate
        case .linearGradient: return linearGradientSubmaskTemplate
        case .radialGradient: return radialGradientSubmaskTemplate
        case .aiSelect: return aiSelectSubmaskTemplate
        }
    }

    /// defaultSubmaskNameForSubmask: (0x1b6968) - the original submask's
    /// template on promotion, chosen by the submask's MASK TYPE: 257 (Luma)
    /// -> Luma Range, the linear (3) / radial (4) procedural kinds -> their
    /// gradient templates, a drawn mask with an AI generator -> Subject,
    /// Background or People, and every other drawn mask -> Brush. Types with
    /// no mapping return nil (the caller falls back to the generic template).
    public static func submaskTemplate(for component: NativeMaskArchive.CompositeMask.Component) -> String? {
        if (try? component.archive.lumaRangeParameters(for: component.id)) != nil {
            return lumaSubmaskTemplate
        }
        if let procedural = try? component.archive.proceduralParameters(for: component.id) {
            switch procedural.kind {
            case .linear: return linearGradientSubmaskTemplate
            case .radial: return radialGradientSubmaskTemplate
            case .constant: return nil
            }
        }
        switch NativeMaskMetadata.maskGenerator(in: component.nameData) {
        case "AISubject": return aiSubjectSubmaskTemplate
        case "AIBackground": return aiBackgroundSubmaskTemplate
        case "AISkin": return aiPeopleSubmaskTemplate
        default: return brushSubmaskTemplate
        }
    }

    /// defaultLayerNameForCursorTool: (0x1b6778): 0x1d Brush Mask, 0x1e Magic
    /// Brush Mask, 0x24 Linear Gradient Mask, 0x25 Radial Gradient Mask,
    /// 0x30 AI Mask. The create leg (createAndAddNewLocalAdjustmentLayerOfType:)
    /// ALWAYS uniquifies this template over the existing adjustment layers,
    /// so the first Magic Brush layer is "Magic Brush Mask 1".
    public static func layerTemplate(for tool: SubmaskMenuEditor.CursorToolID) -> String {
        switch tool {
        case .brush: return brushLayerTemplate
        case .magicBrush: return magicBrushLayerTemplate
        case .linearGradient: return linearGradientLayerTemplate
        case .radialGradient: return radialGradientLayerTemplate
        case .aiSelect: return aiMaskLayerTemplate
        }
    }

    /// userRenamedLayer: (0x1b6fe8): a layer counts as user-renamed unless its
    /// name has one of the default templates' stems as a prefix. The group
    /// template is NOT part of the default set (measured: "Mask" renames).
    public static let allDefaultLayerTemplates: [String] = [
        "Adjustment Layer {i}", "Filled Layer {i}", "Clone Layer {i}", "Heal Layer {i}",
        "Brush Mask {i}", "Magic Brush Mask {i}", "Linear Gradient Mask {i}",
        "Radial Gradient Mask {i}", "AI Mask {i}", "Subject Mask {i}", "Background Mask {i}",
        "People Mask {i}", "Lips Mask {i}", "Pupil and Iris Mask {i}", "Sclera Mask {i}",
        "Eyes Mask {i}", "Eyebrows Mask {i}", "Hair Mask {i}", "Body Skin Mask {i}",
        "Face Skin Mask {i}", "Skin Mask {i}", "Clothes Mask {i}", "Submask {i}",
        "Luma Range {i}", "Moved from Image Layer {i}", "Color Range Mask {i}",
    ]

    public static func isUserRenamedLayerName(_ name: String) -> Bool {
        for template in allDefaultLayerTemplates {
            let stem = template.replacingOccurrences(of: " " + indexMarker, with: "")
            if name.hasPrefix(stem) { return false }
        }
        return true
    }

    /// uniqueNameWithTemplate:existingNames: (0x1b6b30): split the template
    /// at the marker, scan each existing name for prefix + integer + suffix
    /// (NSScanner semantics: an empty prefix or suffix matches anything, the
    /// whole name must be consumed) and take the MAXIMUM index. The result
    /// carries max + 1, starting at 1 when nothing matches. A template
    /// without the marker is returned verbatim.
    public static func uniqueNameWithTemplate(_ template: String, over existing: [String]) -> String {
        guard let markerRange = template.range(of: indexMarker) else { return template }
        let prefix = String(template[template.startIndex..<markerRange.lowerBound])
        let suffix = String(template[markerRange.upperBound...])
        var maximum = 0
        for name in existing {
            guard let index = scannedIndex(name, prefix: prefix, suffix: suffix) else { continue }
            maximum = max(maximum, index)
        }
        return prefix + String(maximum + 1) + suffix
    }

    /// uniqueName:existingNames: (0x1b6dc4): a name without the marker is
    /// extended with " {i}" before uniquifying.
    public static func uniqueName(_ name: String, over existing: [String]) -> String {
        let template = name.contains(indexMarker) ? name : name + " " + indexMarker
        return uniqueNameWithTemplate(template, over: existing)
    }

    /// uniqueSubmaskName:targetMask: (0x1b6f00): the target mask's non-nil
    /// submask names are the collision domain.
    public static func uniqueSubmaskName(_ name: String,
                                         over components: [NativeMaskArchive.CompositeMask.Component]) -> String {
        uniqueName(name, over: components.compactMap { NativeMaskMetadata.submaskName(in: $0.nameData) })
    }

    /// uniqueLayerName:existingLayers: (0x1b6e80): the existing layers' names
    /// are the collision domain (key value coding "name" in the original).
    public static func uniqueLayerName(_ name: String, over existingLayerNames: [String]) -> String {
        uniqueName(name, over: existingLayerNames)
    }

    /// The NSScanner law (charactersToBeSkipped = whitespace): every scan
    /// first skips whitespace, scanString advances only on a full match, an
    /// empty prefix or suffix skips its scan, and isAtEnd requires the name
    /// to be fully consumed. scanLongLong accepts an optional sign.
    private static func scannedIndex(_ name: String, prefix: String, suffix: String) -> Int? {
        var remainder = Substring(name)
        func skipWhitespace() {
            remainder = remainder.drop(while: { $0 == " " || $0 == "\t" || $0 == "\n" })
        }
        if !prefix.isEmpty {
            skipWhitespace()
            guard remainder.hasPrefix(prefix) else { return nil }
            remainder = remainder.dropFirst(prefix.count)
        }
        skipWhitespace()
        var digits = ""
        if let first = remainder.first, first == "-" || first == "+" {
            digits.append(first)
            remainder = remainder.dropFirst()
        }
        while let first = remainder.first, first.isNumber {
            digits.append(first)
            remainder = remainder.dropFirst()
        }
        guard let index = Int(digits) else { return nil }
        if !suffix.isEmpty {
            skipWhitespace()
            guard remainder.hasPrefix(suffix) else { return nil }
            remainder = remainder.dropFirst(suffix.count)
        }
        return remainder.isEmpty ? index : nil
    }
}
