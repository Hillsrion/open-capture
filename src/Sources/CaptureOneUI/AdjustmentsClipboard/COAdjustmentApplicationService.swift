import Foundation
import AppCoreShared

public final class COAdjustmentApplicationService {
    public static let shared = COAdjustmentApplicationService()

    public init() {}

    /// Compatibility entry point for callers that have not yet adopted immutable clipboard payloads.
    public func apply(
        from sourceVariant: VariantBase,
        to targetVariants: [VariantBase],
        state: COToolCheckboxState
    ) {
        apply(
            snapshot: COVariantHistorySnapshot(variant: sourceVariant),
            to: targetVariants,
            state: state
        )
    }

    public func apply(
        snapshot: COVariantHistorySnapshot,
        to targetVariants: [VariantBase],
        state: COToolCheckboxState
    ) {
        let selectedGlobalKeys = selectedKeys(for: state).subtracting(LCCAdjustment.keys)

        for target in targetVariants where !target.isReadOnly {
            var failure: Error?
            COUndoRedoManager.shared.performGrouped(for: target, actionName: "Apply Adjustments") {
                if state.details {
                    do {
                        let lens = snapshot.lensOverride
                        if snapshot.properties["ZLCC_PROFILE_UUID"] != nil || target.mcVariant?.properties["ZLCC_PROFILE_UUID"] != nil {
                            try LCCAdjustment.apply(LCCAdjustment.read(snapshot.properties), to: target, lens: lens)
                        } else if let lens {
                            try LensAdjustment.apply(lens, to: target)
                        }
                    } catch {
                        failure = error
                        return
                    }
                }
                if target.mcVariant == nil {
                    target.mcVariant = MCVariant(dictionary: [:])
                }
                guard let targetModel = target.mcVariant else { return }

                var properties = snapshot.properties
                if state.crop, let sourceSize = snapshot.sourceSizeForNativeCrop,
                   let targetSize = target.image?.size,
                   sourceSize.width > 0, sourceSize.height > 0,
                   targetSize.width > 0, targetSize.height > 0, sourceSize != targetSize {
                    // Raw crop fields are measured in the source grid. Retain
                    // our existing normalized clipboard behavior across sizes.
                    // TODO(original clipboard): verify cross-grid crop scaling
                    // and crop constraints in the original before native writeback.
                    let geometry = VariantCanvasGeometry(properties: properties, rawSize: sourceSize)
                    properties["ZCROP"] = nil
                    properties["ZCROP_RECT"] = geometry.cropRect == .zero ? nil : geometry.cropRect
                    if geometry.nativeOrientation != nil, properties["ZROTATION"] == nil {
                        properties["ZROTATION"] = 0
                    }
                }
                apply(
                    keys: selectedGlobalKeys,
                    source: properties,
                    destination: targetModel
                )

                if state.layers {
                    replaceLayers(on: target, with: snapshot)
                } else if !selectedGlobalKeys.isEmpty,
                          let sourceDefaultLayer = snapshot.modelLayerProperties(at: 0) {
                    if targetModel.layers.isEmpty {
                        targetModel.layers = [MCAdjLayer(dictionary: [:])]
                    }
                    apply(
                        keys: selectedGlobalKeys,
                        source: sourceDefaultLayer,
                        destination: targetModel.layers[0]
                    )
                }

                if state.annotations {
                    target.annotations = snapshot.makeAnnotationsCopy()
                }

                target.isModified = true
                target.objectWillChange.send()
            }

            if let failure {
                NotificationCenter.default.post(name: .COLayerPersistenceDidFail, object: target,
                                                userInfo: ["message": failure.localizedDescription])
                continue
            }
            if state.details {
                NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: target)
            }
            if state.metadata {
                NotificationCenter.default.post(
                    name: .DCVariantIPTCMetadataDidChange,
                    object: target,
                    userInfo: ["uuid": target.variantUUID]
                )
            }
        }
    }

    private func selectedKeys(for state: COToolCheckboxState) -> Set<String> {
        var keys: Set<String> = []
        if state.exposure { keys.formUnion(COAdjustmentClipboardKeys.exposure) }
        if state.color { keys.formUnion(COAdjustmentClipboardKeys.color) }
        if state.details { keys.formUnion(COAdjustmentClipboardKeys.details) }
        if state.crop { keys.formUnion(COAdjustmentClipboardKeys.crop) }
        if state.metadata { keys.formUnion(COAdjustmentClipboardKeys.metadata) }
        return keys
    }

    private func apply(
        keys: Set<String>,
        source: [String: Any],
        destination: MCVariant
    ) {
        for key in keys {
            destination.setObject(source[key], forKey: key)
        }
    }

    private func apply(
        keys: Set<String>,
        source: [String: Any],
        destination: MCAdjLayer
    ) {
        for key in keys {
            destination.setObject(source[key], forKey: key)
        }
    }

    private func replaceLayers(on target: VariantBase, with snapshot: COVariantHistorySnapshot) {
        let sourceRuntimeLayers = snapshot.makeLayerCopies(
            context: target.managedObjectContext,
            regeneratingIdentifiers: true
        )
        let targetBackground = target.layers.first(where: { $0.type == .background })
            ?? LayerBase(
                uuid: UUID().uuidString,
                name: "Background",
                type: .background,
                context: target.managedObjectContext
            )
        let copiedLocalLayers = sourceRuntimeLayers.filter { $0.type != .background }
        target.layers = [targetBackground] + copiedLocalLayers
        target.activeLayerIndex = copiedLocalLayers.isEmpty ? 0 : target.layers.count - 1

        // Capture One clones mask/layer objects; database identities are never shared by targets.
        target.mcVariant?.layers = snapshot.makeModelLayerCopies(regeneratingKeys: true)
    }
}
