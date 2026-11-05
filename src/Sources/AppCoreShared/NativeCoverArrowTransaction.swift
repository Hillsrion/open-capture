import DataCore
import Foundation
import ImageCore

/// One committed native-vector edit with frozen source and application context.
/// Point/type policies belong to native commands, not the legacy circle renderer.
/// TODO(original viewer integration): flush pending tool adjustments BEFORE
/// capture, resolve an explicit selected native vector, and verify the viewer
/// projection against IC_Canvas2Raw/Raw2Canvas. Original callers use raw pixels,
/// not normalized fractions; see NATIVE_REPAIR_VIEWER_NOTES.md for hit/mode proof.
public final class NativeCoverArrowTransaction {
    public let source: NativeMaskAsset
    private let variant: VariantBase
    private let layer: LayerBase
    private let image: ImageBase?
    private let imagePath: String?
    private let generation: UUID
    private let snapshot: COVariantHistorySnapshot
    private let binding: String?
    private let expectedStack: LayerStackPersistenceExpectation?
    private var finished = false

    public init(variant: VariantBase, layer: LayerBase) throws {
        guard variant.isAlive, !variant.isReadOnly, variant.activeLayer === layer,
              variant.layers.contains(where: { $0 === layer }), layer.maskPreviewOwner == nil,
              layer.mask == nil, layer.maskWidth == 0, layer.maskHeight == 0, layer.repairArrows.isEmpty,
              layer.nativeProceduralParameters == nil, layer.linearGradient == nil, layer.radialGradient == nil,
              let asset = layer.nativeMaskAsset, let cover = asset.coverMetadata else {
            throw Self.failure("Select a preserved native Cover layer before editing vectors.")
        }
        let role: LayerBase.LayerType = cover.type == 1 ? .clone : (cover.type == 2 ? .heal : .adjustment)
        guard layer.type == role else { throw Self.failure("The runtime layer role does not match native Cover metadata.") }
        try LayerMaskPersistence.validateOwnedAssetBinding(asset, layer: layer, variant: variant)
        if variant.hasLoadedPersistedLayers {
            expectedStack = try DataCoreManager.shared.writer().performTransaction {
                try LayerStackPersistenceExpectation.capture(for: variant)
            }
        } else { expectedStack = nil }
        self.variant = variant; self.layer = layer; source = asset
        image = variant.image; imagePath = variant.image?.path
        generation = DataCoreManager.shared.databaseGeneration
        binding = layer.maskUUID
        snapshot = COVariantHistorySnapshot(variant: variant)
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
        case .placement, .sourcePlacement: name = "Move Repair Arrow"
        }
        return try commit(source.archive.editingCoverArrows(for: source.id, edit), actionName: name)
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
                throw Self.failure("Removing the last type-zero vector needs an attached document.")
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
        guard !finished, variant.isAlive, !variant.isReadOnly, variant.activeLayer === layer,
              variant.layers.contains(where: { $0 === layer }), layer.maskPreviewOwner == nil,
              layer.mask == nil, layer.maskWidth == 0, layer.maskHeight == 0, layer.repairArrows.isEmpty,
              layer.nativeProceduralParameters == nil, layer.linearGradient == nil, layer.radialGradient == nil,
              variant.image === image, variant.image?.path == imagePath,
              DataCoreManager.shared.databaseGeneration == generation,
              layer.maskUUID == binding, layer.nativeMaskAsset == source,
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
