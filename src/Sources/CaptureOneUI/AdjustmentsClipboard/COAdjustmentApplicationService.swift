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
        let selectedGlobalKeys = selectedKeys(for: state)

        for target in targetVariants {
            COUndoRedoManager.shared.performGrouped(for: target, actionName: "Apply Adjustments") {
                if target.mcVariant == nil {
                    target.mcVariant = MCVariant(dictionary: [:])
                }
                guard let targetModel = target.mcVariant else { return }

                apply(
                    keys: selectedGlobalKeys,
                    source: snapshot.properties,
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
