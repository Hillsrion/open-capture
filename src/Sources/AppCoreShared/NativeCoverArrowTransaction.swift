import DataCore
import Foundation
import ImageCore

/// One committed Cover edit with frozen source and application context.
/// Point/type policies belong to native commands, not the legacy circle renderer.
/// Viewer callers flush pending tool adjustments before capture and resolve an
/// explicit ordinal. Source edits use raw pixels, not normalized fractions;
/// see NATIVE_REPAIR_VIEWER_NOTES.md for the verified projection and modes.
public final class NativeCoverArrowTransaction {
    public let source: NativeMaskAsset
    private let variant: VariantBase
    private let layer: LayerBase
    private let selectedLayer: LayerBase?
    private let image: ImageBase?
    private let imagePath: String?
    private let generation: UUID
    private let snapshot: COVariantHistorySnapshot
    private let binding: String?
    private let expectedStack: LayerStackPersistenceExpectation?
    private var finished = false

    public convenience init(variant: VariantBase, layer: LayerBase) throws {
        try self.init(variant: variant, layer: layer, requiresActiveLayer: true)
    }

    private init(variant: VariantBase, layer: LayerBase, requiresActiveLayer: Bool) throws {
        guard !requiresActiveLayer || variant.activeLayer === layer,
              let asset = Self.editableAsset(on: layer, in: variant) else {
            throw Self.failure("The target is not an editable, preserved native Cover layer.")
        }
        try LayerMaskPersistence.validateOwnedAssetBinding(asset, layer: layer, variant: variant)
        if variant.hasLoadedPersistedLayers {
            expectedStack = try DataCoreManager.shared.writer().performTransaction {
                try LayerStackPersistenceExpectation.capture(for: variant)
            }
        } else { expectedStack = nil }
        self.variant = variant; self.layer = layer; source = asset
        selectedLayer = variant.activeLayer
        image = variant.image; imagePath = variant.image?.path
        generation = DataCoreManager.shared.databaseGeneration
        binding = layer.maskUUID
        snapshot = COVariantHistorySnapshot(variant: variant)
    }

    static func supportsClearMask(on layer: LayerBase, in variant: VariantBase) -> Bool {
        guard let cover = editableAsset(on: layer, in: variant)?.coverMetadata else { return false }
        return cover.type != 0 || variant.hasLoadedPersistedLayers
    }

    static func clearMask(on layer: LayerBase, in variant: VariantBase) throws -> Bool {
        // The layer-menu command explicitly targets its row, even when another
        // layer is selected. Do not redirect or mutate selection to force a hit.
        let transaction = try self.init(variant: variant, layer: layer, requiresActiveLayer: false)
        return try transaction.commit(transaction.source.archive.clearingCoverDrawing(for: transaction.source.id),
                                      actionName: "Clear Mask")
    }

    private static func editableAsset(on layer: LayerBase, in variant: VariantBase) -> NativeMaskAsset? {
        // Reconciliation reapplies every binding. An unchanged sibling's
        // maskUUID assignment would still discard its transient mask preview.
        guard variant.isAlive, !variant.isReadOnly, variant.layers.contains(where: { $0 === layer }),
              variant.layers.allSatisfy({ $0.maskPreviewOwner == nil }),
              layer.mask == nil, layer.maskWidth == 0, layer.maskHeight == 0,
              layer.repairArrows.isEmpty, layer.nativeProceduralParameters == nil,
              layer.linearGradient == nil, layer.radialGradient == nil,
              let asset = layer.nativeMaskAsset, let cover = asset.coverMetadata else { return nil }
        let role: LayerBase.LayerType = cover.type == 1 ? .clone : (cover.type == 2 ? .heal : .adjustment)
        return layer.type == role ? asset : nil
    }

    /// Installs raw native Vec metadata, without inventing normalized point
    /// semantics or persisting ephemeral GetInfo IDs. No-op edits allocate no
    /// UUID/file/history item. A successful transaction cannot be reused.
    @discardableResult
    public func replace(with arrows: [NativeCoverArrow], actionName: String = "Edit Repair Arrows") throws -> Bool {
        try commit(source.archive.settingCoverArrows(arrows, for: source.id), actionName: actionName)
    }

    @discardableResult
    public func apply(_ edit: NativeCoverArrowEdit) throws -> Bool {
        let name: String
        switch edit {
        case .delete: name = "Delete Repair Arrow"
        case .clear: name = "Clear Repair Arrows"
        // Standalone metadata operation; a brush uses commitStroke instead.
        case .insert: name = "Add Repair Arrow"
        case .placement, .sourcePlacement, .destinationPlacement: name = "Move Repair Arrow"
        }
        return try apply(edit, actionName: name)
    }

    func apply(_ edit: NativeCoverArrowEdit, actionName: String) throws -> Bool {
        try commit(source.archive.editingCoverArrows(for: source.id, edit), actionName: actionName)
    }

    /// Publishes the final drawing and appended arrow together, or neither.
    @discardableResult
    package func commitStroke(coverage: NativeMaskArchive.Raster, rawType: UInt32,
                              sourcePoint: NativeCoverArrow.Point,
                              destinationPoint: NativeCoverArrow.Point) throws -> Bool {
        try validateContext()
        let result = try source.archive.addingCoveredStroke(for: source.id, raster: coverage,
            rawType: rawType, source: sourcePoint, destination: destinationPoint)
        return try commit(result, actionName: "Add Repair Stroke")
    }

    /// Commits a mode-102 or mode-103 path against the frozen native grid.
    @discardableResult
    package func commitStroke(samples: [NativeCoverBrushStroke.Sample], seed: UInt32, rawType: UInt32,
                              rate: Int32 = 0, sourcePoint: NativeCoverArrow.Point,
                              destinationPoint: NativeCoverArrow.Point) throws -> Bool {
        try validateContext()
        if let cover = source.coverMetadata, cover.type == rawType, cover.supportsExplicitRepairStroke {
            let painted = try source.archive.paintingExplicitRepairStroke(for: source.id, samples: samples,
                seed: seed, edit: .append(source: sourcePoint, destination: destinationPoint), rate: rate)
            return try commit(painted, actionName: "Add Repair Stroke")
        }
        // The mixed-Vec probe (mixed-vec-dng) DECODED this fallback as
        // the native's own behavior: the original accepts the
        // weighted stroke against a mixed cover but paints ONLY the
        // coverage - no zone rewrite (the fit regenerates the zone
        // map separately, and the mixed save stays asymmetric until
        // then). The raw-only path is the correct mixed semantics,
        // not a placeholder.
        let coverage = try NativeCoverBrushStroke.applying(samples, to: source.raster, seed: seed, rate: rate)
        return try commitStroke(coverage: coverage, rawType: rawType, sourcePoint: sourcePoint,
                                destinationPoint: destinationPoint)
    }

    /// Commits a mode-101 resolution: the deferred stroke's coverage plus
    /// the auto-resolved Vec (options 0x08) as one value. The app's EndPath
    /// resolves the analysis synchronously (NATIVE_HEAL_AUTO_SOURCE_NOTES),
    /// so the stroke and its resolved arrow publish as one history item.
    /// Mode 101 is the Heal default; a Clone cover keeps the explicit path.
    @discardableResult
    package func commitAutoStroke(samples: [NativeCoverBrushStroke.Sample], seed: UInt32, rate: Int32 = 0,
                                  sourcePoint: NativeCoverArrow.Point,
                                  destinationPoint: NativeCoverArrow.Point) throws -> Bool {
        try validateContext()
        guard source.coverMetadata?.supportsExplicitRepairStroke == true,
              source.coverMetadata?.type == 2 else {
            throw Self.failure("An automatic repair stroke needs a Heal cover.")
        }
        let painted = try source.archive.paintingExplicitRepairStroke(for: source.id, samples: samples,
            seed: seed, edit: .autoAppend(source: sourcePoint, destination: destinationPoint), rate: rate)
        return try commit(painted, actionName: "Add Repair Stroke")
    }

    /// Paints into the selected arrow, publishing one history item even when
    /// only ownership (not Gray8 coverage) changes. A mixed cover keeps the
    /// raw path - the probe-decoded native semantics (no zone rewrite at
    /// stroke time).
    @discardableResult
    package func extendStroke(samples: [NativeCoverBrushStroke.Sample], seed: UInt32, rate: Int32 = 0,
                              index: Int) throws -> Bool {
        try validateContext()
        guard source.coverMetadata?.arrows.indices.contains(index) == true else {
            throw Self.failure("The selected repair arrow does not exist.")
        }
        if source.coverMetadata?.supportsExplicitRepairStroke == true {
            let painted = try source.archive.paintingExplicitRepairStroke(for: source.id, samples: samples,
                seed: seed, edit: .extend(index: index), rate: rate)
            return try commit(painted, actionName: "Extend Repair Stroke")
        }
        let coverage = try NativeCoverBrushStroke.applying(samples, to: source.raster, seed: seed, rate: rate)
        let result = try source.archive.extendingCoveredStroke(for: source.id, raster: coverage, index: index)
        return try commit(result, actionName: "Extend Repair Stroke")
    }

    /// Erases through the odd brush modes (1, 3, 5, 7). The measured erase
    /// subtracts from the Gray8 drawing and invalidates the fitted gains,
    /// leaving Vecs and the ownership map untouched - including when the
    /// stroke covers no drawing at all.
    @discardableResult
    package func eraseStroke(samples: [NativeCoverBrushStroke.Sample], seed: UInt32, rate: Int32 = 0) throws -> Bool {
        try validateContext()
        guard source.coverMetadata?.supportsExplicitRepairStroke == true else {
            throw Self.failure("Erasing needs a repair layer cover.")
        }
        let erased = try source.archive.erasingExplicitRepairStroke(for: source.id, samples: samples,
                                                                     seed: seed, rate: rate)
        return try commit(erased, actionName: "Erase Repair Stroke")
    }

    private func commit(_ result: NativeMaskArchive, actionName: String) throws -> Bool {
        try validate()
        if result.serialized() == source.data { finished = true; return true }
        let cover = try result.coverMetadata(for: source.id)
        let asset: NativeMaskAsset?
        let raster: NativeMaskArchive.Raster?
        if cover != nil {
            asset = try NativeMaskAsset(archive: result, id: source.id); raster = nil
        } else {
            // TODO(original detached primitive history): preserve raw primitive
            // Name/CompParam/storage in memory before permitting this collapse
            // without a document. Attached history retains the exact saved root.
            guard variant.hasLoadedPersistedLayers else {
                throw Self.failure("Converting a type-zero Cover to a drawing needs an attached document.")
            }
            asset = nil; raster = try result.raster(for: source.id)
        }
        try validate()
        var committed = false
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: actionName) {
            if let asset {
                layer.setNativeMaskAsset(asset, bindingIdentity: binding != nil)
            } else if let raster {
                layer.setMask(raster.pixels.map { Float($0) / 255 }, width: raster.width, height: raster.height)
                layer.type = .adjustment
            }
            variant.isModified = true
            committed = MaskEditPersistence.commit(variant, restoring: snapshot, expectedDatabaseGeneration: generation,
                nativePrimitiveReplacements: asset == nil ? [layer.id: result] : [:], expectedStack: expectedStack)
        }
        finished = true
        if committed {
            layer.objectWillChange.send(); variant.objectWillChange.send()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        }
        return committed
    }

    /// In-memory context check for transient source-handle previews. Publication
    /// still performs the full SQL/file checks in validate(), not just this gate.
    func validateContext() throws {
        guard !finished, variant.activeLayer === selectedLayer,
              Self.editableAsset(on: layer, in: variant) == source,
              variant.image === image, variant.image?.path == imagePath,
              DataCoreManager.shared.databaseGeneration == generation,
              layer.maskUUID == binding,
              snapshot.isEquivalent(to: COVariantHistorySnapshot(variant: variant)) else {
            throw Self.failure("The native repair source or editing context changed.")
        }
    }

    private func validate() throws {
        try validateContext()
        try LayerMaskPersistence.validateOwnedAssetBinding(source, layer: layer, variant: variant)
        try expectedStack?.validateSQL(reader: DataCoreManager.shared.reader())
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeCoverArrowTransaction", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
