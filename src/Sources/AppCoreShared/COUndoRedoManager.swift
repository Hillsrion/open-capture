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
            let history = stack(for: variant)
            let item = try history.step(direction) { item in
                // The action belongs to the later of the two states.
                let action = direction == .undo ? history.currentItem : item
                if let field = action?.metadataField {
                    let value = item.properties[field.rawValue] as? Int ?? 0
                    try applyMetadata(field, value: value, to: variant)
                } else {
                    try applyState(item, to: variant)
                }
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
        // A pixel edit must not roll back later XMP or rating changes.
        for key in ["ZRATING", "ZCOLOR_TAG"] {
            variant.mcVariant?.properties[key] = properties?[key]
        }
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

extension COUndoRedoManager {
    enum MetadataField: String {
        case rating = "ZRATING"
        case colorTag = "ZCOLOR_TAG"
    }

    package enum MetadataEdit {
        case rating(Int)
        case colorTag(VariantBase.ColorTag)
    }

    /// The browser, keyboard and filter drop targets share one per-variant edit.
    /// No layer or rendering state needs to be written for a metadata-only step.
    package func editMetadata(_ edit: MetadataEdit, on variant: VariantBase) throws {
        let field: MetadataField
        let value: Int
        let name: String
        switch edit {
        case .rating(let rating):
            field = .rating
            value = min(5, max(0, rating))
            name = "Rating"
            guard variant.rating != value else { return }
        case .colorTag(let tag):
            field = .colorTag
            value = tag.rawValue
            name = "Color Tag"
            guard variant.colorTag != tag else { return }
        }
        let before = COHistoryItem(name: "Before " + name, variant: variant)
        try applyMetadata(field, value: value, to: variant)
        let history = stack(for: variant)
        history.push(item: before)
        var after = COHistoryItem(name: name, variant: variant)
        after.metadataField = field
        history.push(item: after)
        updateState(for: variant)
    }

    private func applyMetadata(_ field: MetadataField, value: Int, to variant: VariantBase) throws {
        guard variant.isAlive, !variant.isReadOnly, let model = variant.mcVariant else {
            throw NSError(domain: "COUndoRedoManager", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "This variant cannot be edited."
            ])
        }
        let db = DataCoreManager.shared
        let rating = field == .rating ? value : variant.rating
        let tag = field == .colorTag ? value : variant.colorTag.rawValue
        let persisted = try db.db != nil && db.reader().containsVariant(uuid: variant.variantUUID)
        if persisted {
            try db.writer().requireIndependentTransaction()
            try db.writer().updateVariantMetadata(uuid: variant.variantUUID, rating: rating, colorTag: tag)
        } else if variant.hasLoadedPersistedLayers {
            throw NSError(domain: "COUndoRedoManager", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "The variant no longer belongs to the open document."
            ])
        }
        variant.objectWillChange.send()
        model.setObject(value, forKey: field.rawValue)
        variant.isModified = true
        let info: [String: Any] = [
            "uuid": variant.variantUUID, "rating": rating, "colorTag": tag, "persisted": persisted,
            "changedColumns": field == .rating ? ["ZBASIC_RATING"] : ["ZBASIC_LABEL", "ZCOLOR_TAG_INDEX"]
        ]
        if persisted {
            NotificationCenter.default.post(name: .DCVariantMetadataDidPersist, object: nil, userInfo: info)
        }
        NotificationCenter.default.post(name: .DCVariantMetadataDidChange, object: nil, userInfo: info)
    }
}
