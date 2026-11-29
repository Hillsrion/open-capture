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
    }

    /// The menu's operations (0 = Intersect, 1 = Add, 2 = Subtract).
    public enum Operation: Int, CaseIterable {
        case intersect = 0
        case add = 1
        case subtract = 2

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
    /// inspector family) and the Subject/Background/People kinds to the AI
    /// segmentation job manager - both stay outside this editor until their
    /// UI arcs are ported.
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
            throw failure("The Luma Range submask is created through its range dialog.")
        case .subject, .background, .people:
            throw failure("AI segmentation submasks are not available.")
        }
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
        // The original also sets layer.expandSubmasks = YES here; the port's
        // layer model has no Layers-tool disclosure state yet.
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
        case "AISubject": return "Subject Mask {i}"
        case "AIBackground": return "Background Mask {i}"
        case "AISkin": return "People Mask {i}"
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
