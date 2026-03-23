import Foundation
import Combine

/// Manager for Global and Local Adjustment History (UI-013).
/// TODO: Match Capture One undo parity:
/// - Named transactions per tool (e.g. "Exposure", "Heal Stroke") and grouped layer/mask edits.
/// - Cross-variant batch grouping for multi-image edits and clipboard apply.
public class COUndoRedoManager: ObservableObject {
    public static let shared = COUndoRedoManager()
    
    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false
    
    // Per-variant history stacks
    private var historyStacks: [String: COHistoryStack] = [:]
    private struct GroupingContext {
        var depth: Int
        var actionName: String
        var pendingPush: Bool
    }
    private var groupingContexts: [String: GroupingContext] = [:]
    
    private init() {}
    
    public func stack(for variant: VariantBase) -> COHistoryStack {
        if let stack = historyStacks[variant.variantUUID] {
            return stack
        }
        let stack = COHistoryStack()
        historyStacks[variant.variantUUID] = stack
        return stack
    }
    
    public func pushState(for variant: VariantBase, actionName: String) {
        pushState(for: variant, actionName: actionName, bypassGrouping: false)
    }
    
    private func pushState(for variant: VariantBase, actionName: String, bypassGrouping: Bool) {
        if !bypassGrouping, var grouping = groupingContexts[variant.variantUUID], grouping.depth > 0 {
            grouping.pendingPush = true
            groupingContexts[variant.variantUUID] = grouping
            return
        }
        guard let mc = variant.mcVariant else { return }
        
        let item = COHistoryItem(name: actionName, properties: mc.properties)
        let stack = self.stack(for: variant)
        stack.push(item: item)
        
        updateState(for: variant)
    }
    
    public func beginGrouping(for variant: VariantBase, actionName: String) {
        var grouping = groupingContexts[variant.variantUUID] ?? GroupingContext(depth: 0, actionName: actionName, pendingPush: false)
        if grouping.depth == 0 {
            grouping.actionName = actionName
            grouping.pendingPush = false
        }
        grouping.depth += 1
        groupingContexts[variant.variantUUID] = grouping
    }
    
    public func endGrouping(for variant: VariantBase) {
        guard var grouping = groupingContexts[variant.variantUUID] else { return }
        grouping.depth = max(0, grouping.depth - 1)
        if grouping.depth == 0 {
            if grouping.pendingPush {
                pushState(for: variant, actionName: grouping.actionName, bypassGrouping: true)
            }
            groupingContexts.removeValue(forKey: variant.variantUUID)
        } else {
            groupingContexts[variant.variantUUID] = grouping
        }
    }
    
    public func performGrouped(for variant: VariantBase, actionName: String, _ actions: () -> Void) {
        beginGrouping(for: variant, actionName: actionName)
        actions()
        endGrouping(for: variant)
    }
    
    public func undo(for variant: VariantBase) {
        let stack = self.stack(for: variant)
        if let item = stack.undo() {
            applyState(item, to: variant)
        }
        updateState(for: variant)
    }
    
    public func redo(for variant: VariantBase) {
        let stack = self.stack(for: variant)
        if let item = stack.redo() {
            applyState(item, to: variant)
        }
        updateState(for: variant)
    }
    
    private func applyState(_ item: COHistoryItem, to variant: VariantBase) {
        guard let mc = variant.mcVariant else { return }
        
        mc.properties = item.properties
        variant.isModified = true
        
        // Post notification for UI refresh
        NotificationCenter.default.post(name: .COUndoRedoDidUpdate, object: variant)
    }
    
    private func updateState(for variant: VariantBase?) {
        // Global state based on whatever is active, or we could just use observers.
        // For simplicity, we trigger the Published properties change.
        if let variant = variant {
            let stack = self.stack(for: variant)
            canUndo = stack.canUndo
            canRedo = stack.canRedo
        }
        objectWillChange.send()
    }
}

extension Notification.Name {
    public static let COUndoRedoDidUpdate = Notification.Name("COUndoRedoDidUpdate")
}
