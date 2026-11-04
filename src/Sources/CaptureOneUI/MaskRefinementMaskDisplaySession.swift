import Foundation
import DataCore

/// Temporary dialog visibility, separate from mask samples and durable edits.
final class MaskRefinementMaskDisplaySession {
    private final class WeakOwner {
        weak var value: MaskRefinementMaskDisplaySession?
        init(_ value: MaskRefinementMaskDisplaySession) { self.value = value }
    }
    private static var owners: [ObjectIdentifier: WeakOwner] = [:]
    static func hasActiveOwner(for controller: AdjustmentToolController) -> Bool {
        guard let owner = owners[ObjectIdentifier(controller)]?.value else { return false }
        return !owner.isFinished && owner.ownsDocument(controller)
    }
    private weak var controller: AdjustmentToolController?
    let originalMode: Int
    private let originalOverlay: Bool
    private let variantIdentity: ObjectIdentifier?
    private let databaseGeneration: UUID
    private var displayedMode: Int?
    private var displayedOverlay: Bool?
    private var isFinished = false
    var hasOwnership: Bool {
        guard !isFinished, let controller else { return false }
        return Self.owners[ObjectIdentifier(controller)]?.value === self
    }

    init(controller: AdjustmentToolController) {
        precondition(Thread.isMainThread)
        self.controller = controller
        originalMode = controller.maskVisibilityMode
        originalOverlay = controller.showMaskOverlay
        variantIdentity = controller.currentVariant.map { ObjectIdentifier($0) }
        databaseGeneration = DataCoreManager.shared.databaseGeneration
        let key = ObjectIdentifier(controller)
        if let owner = Self.owners[key]?.value, !owner.isFinished, owner.ownsDocument(controller) { return }
        Self.owners[key] = WeakOwner(self)
    }

    func update(showMask: Bool) {
        precondition(Thread.isMainThread)
        guard hasOwnership, let controller, ownsDocument(controller) else { return }
        controller.setTransientMaskDisplay(mode: MaskRefinementDialogSettings.displayedMaskMode(
            showMask: showMask, originalMode: originalMode))
        displayedMode = controller.maskVisibilityMode
        displayedOverlay = controller.showMaskOverlay
    }

    func restore() {
        precondition(Thread.isMainThread)
        guard !isFinished else { return }
        let owned = hasOwnership
        isFinished = true
        guard let controller, owned else { return }
        Self.owners.removeValue(forKey: ObjectIdentifier(controller))
        guard ownsDocument(controller), let displayedMode, let displayedOverlay,
              controller.maskVisibilityMode == displayedMode,
              controller.showMaskOverlay == displayedOverlay else { return }
        // OnlyWhenBrushing does not assign showMaskOverlay in the controller's
        // mode setter. Restore actual state too, unless a distinct edit supersedes it.
        controller.setTransientMaskDisplay(mode: originalMode, overlay: originalOverlay)
    }

    private func ownsDocument(_ controller: AdjustmentToolController) -> Bool {
        variantIdentity == controller.currentVariant.map { ObjectIdentifier($0) }
            && databaseGeneration == DataCoreManager.shared.databaseGeneration
    }
}
