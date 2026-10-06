import Foundation
import DataCore

/// Temporary dialog visibility, separate from mask samples and durable edits.
final class MaskRefinementMaskDisplaySession {
    private weak var controller: AdjustmentToolController?
    let originalMode: Int
    private let originalOverlay: Bool
    private let variantIdentity: ObjectIdentifier?
    private let databaseGeneration: UUID
    private var displayedMode: Int?
    private var displayedOverlay: Bool?
    private var isFinished = false

    init(controller: AdjustmentToolController) {
        precondition(Thread.isMainThread)
        self.controller = controller
        originalMode = controller.maskVisibilityMode
        originalOverlay = controller.showMaskOverlay
        variantIdentity = controller.currentVariant.map { ObjectIdentifier($0) }
        databaseGeneration = DataCoreManager.shared.databaseGeneration
    }

    func update(showMask: Bool) {
        precondition(Thread.isMainThread)
        guard !isFinished, let controller, ownsDocument(controller) else { return }
        controller.maskVisibilityMode = MaskRefinementDialogSettings.displayedMaskMode(
            showMask: showMask, originalMode: originalMode)
        displayedMode = controller.maskVisibilityMode
        displayedOverlay = controller.showMaskOverlay
    }

    func restore() {
        precondition(Thread.isMainThread)
        guard !isFinished else { return }
        isFinished = true
        guard let controller, ownsDocument(controller), let displayedMode, let displayedOverlay,
              controller.maskVisibilityMode == displayedMode,
              controller.showMaskOverlay == displayedOverlay else { return }
        // OnlyWhenBrushing does not assign showMaskOverlay in the controller's
        // mode setter. Restore actual state too, unless a distinct edit supersedes it.
        // TODO(original modal parity): nonmodal windows with identical display
        // values need a shared ownership token; the native modal excludes that race.
        controller.maskVisibilityMode = originalMode
        controller.showMaskOverlay = originalOverlay
    }

    private func ownsDocument(_ controller: AdjustmentToolController) -> Bool {
        variantIdentity == controller.currentVariant.map { ObjectIdentifier($0) }
            && databaseGeneration == DataCoreManager.shared.databaseGeneration
    }
}
