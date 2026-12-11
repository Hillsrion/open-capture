import Combine
import DataCore
import Foundation

/// Per-variant transactional history matching Capture One's snapshot-based undo model.
public final class COUndoRedoManager: ObservableObject {
    public static let shared = COUndoRedoManager()

    @Published public private(set) var canUndo = false
    @Published public private(set) var canRedo = false

    private var historyStacks: [String: COHistoryStack] = [:]
    private struct GroupingContext {
        var depth: Int
        var actionName: String
    }
    private var groupingContexts: [String: GroupingContext] = [:]

    private init() {}

    public func stack(for variant: VariantBase) -> COHistoryStack {
        if let stack = historyStacks[variant.variantUUID] { return stack }
        let stack = COHistoryStack()
        historyStacks[variant.variantUUID] = stack
        return stack
    }

    /// Seeds the untouched state when a variant becomes active, making its first edit undoable.
    public func prepareHistory(for variant: VariantBase) {
        let stack = stack(for: variant)
        if stack.isEmpty {
            stack.push(item: COHistoryItem(name: "Initial State", variant: variant))
        }
        updateState(for: variant)
    }

    /// Records the current post-operation state. Continuous controls call this after debouncing.
    public func pushState(for variant: VariantBase, actionName: String) {
        if let grouping = groupingContexts[variant.variantUUID], grouping.depth > 0 { return }
        let stack = stack(for: variant)
        if stack.isEmpty {
            // Atomic callers should use `performGrouped`, which captures both sides even when
            // this variant has never been selected in the UI.
            stack.push(item: COHistoryItem(name: "Initial State", variant: variant))
        } else {
            stack.push(item: COHistoryItem(name: actionName, variant: variant))
        }
        updateState(for: variant)
    }

    public func beginGrouping(for variant: VariantBase, actionName: String) {
        var grouping = groupingContexts[variant.variantUUID]
            ?? GroupingContext(depth: 0, actionName: actionName)
        if grouping.depth == 0 {
            grouping.actionName = actionName
            synchronizeCurrentState(for: variant, actionName: "Before \(actionName)")
        }
        grouping.depth += 1
        groupingContexts[variant.variantUUID] = grouping
    }

    public func endGrouping(for variant: VariantBase) {
        guard var grouping = groupingContexts[variant.variantUUID] else { return }
        grouping.depth = max(0, grouping.depth - 1)
        if grouping.depth == 0 {
            stack(for: variant).push(item: COHistoryItem(name: grouping.actionName, variant: variant))
            groupingContexts.removeValue(forKey: variant.variantUUID)
            updateState(for: variant)
        } else {
            groupingContexts[variant.variantUUID] = grouping
        }
    }

    public func performGrouped(for variant: VariantBase, actionName: String, _ actions: () -> Void) {
        beginGrouping(for: variant, actionName: actionName)
        defer { endGrouping(for: variant) }
        actions()
    }

    public func undo(for variant: VariantBase) {
        performHistoryStep(.undo, for: variant)
    }

    public func redo(for variant: VariantBase) {
        performHistoryStep(.redo, for: variant)
    }

    public func clearHistory(for variant: VariantBase) {
        stack(for: variant).clear()
        groupingContexts.removeValue(forKey: variant.variantUUID)
        prepareHistory(for: variant)
    }

    private func synchronizeCurrentState(for variant: VariantBase, actionName: String) {
        let stack = stack(for: variant)
        stack.push(item: COHistoryItem(name: stack.isEmpty ? "Initial State" : actionName, variant: variant))
    }

    private func performHistoryStep(_ direction: COHistoryStack.Direction, for variant: VariantBase) {
        // An open group owns the current edits until its outermost endGrouping.
        guard groupingContexts[variant.variantUUID] == nil else { return }
        do {
            let item = try stack(for: variant).step(direction) { item in
                try applyState(item, to: variant)
            }
            updateState(for: variant)
            if item != nil {
                NotificationCenter.default.post(name: .COUndoRedoDidUpdate, object: variant)
            }
        } catch {
            updateState(for: variant)
            NotificationCenter.default.post(
                name: .COLayerPersistenceDidFail,
                object: variant,
                userInfo: ["message": error.localizedDescription]
            )
        }
    }

    private func applyState(_ item: COHistoryItem, to variant: VariantBase) throws {
        if variant.hasLoadedPersistedLayers,
           DataCoreManager.shared.db != nil,
           try DataCoreManager.shared.reader().containsVariant(uuid: variant.variantUUID) {
            // A joined transaction could roll back after the model and cursor commit.
            do {
                try DataCoreManager.shared.writer().requireIndependentTransaction()
            } catch {
                throw NSError(domain: "COUndoRedoManager", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Undo/Redo requires an independent database transaction.",
                    NSUnderlyingErrorKey: error
                ])
            }
        }
        // Snapshot application builds detached layers. Retain the original graph so
        // rollback preserves object identity, model links, and live row-ID mappings.
        let model = variant.mcVariant
        let properties = model?.properties
        let modelLayers = model?.layers
        let layers = variant.layers
        let activeLayerIndex = variant.activeLayerIndex
        let isModified = variant.isModified
        let nativeScalarAdjustments = variant.nativeScalarAdjustments
        let annotations = variant.annotations
        item.snapshot.apply(to: variant)
        do {
            _ = try LayerStackPersistence.synchronize(variant)
        } catch {
            variant.mcVariant = model
            model?.properties = properties ?? [:]
            model?.layers = modelLayers ?? []
            variant.layers = layers
            variant.activeLayerIndex = activeLayerIndex
            variant.isModified = isModified
            variant.nativeScalarAdjustments = nativeScalarAdjustments
            variant.annotations = annotations
            variant.objectWillChange.send()
            throw error
        }
    }

    private func updateState(for variant: VariantBase) {
        let stack = stack(for: variant)
        canUndo = stack.canUndo
        canRedo = stack.canRedo
    }
}

extension Notification.Name {
    public static let COUndoRedoDidUpdate = Notification.Name("COUndoRedoDidUpdate")
    public static let COLayerPersistenceDidFail = Notification.Name("COLayerPersistenceDidFail")
}
