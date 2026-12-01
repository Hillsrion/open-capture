import AppKit
import AppCoreShared
import SwiftUI

/// The measured modal presentation (Main presentDialog - refine 0x1012d02c0,
/// feather 0x100f14c44): both dialogs refuse BEFORE any window exists, then
/// run as a modal 347x100 COUIWindow (makeKeyAndOrderFront +
/// runModalForWindow:). The refusals are NSAlerts; the offline-image refusal
/// is refine-only (the feather presenter never checks the image).
@MainActor
enum MaskRefinementDialogPresenter {

    static func presentModal(variant: VariantBase, layer: LayerBase,
                             mode: MaskRefinementSession.Mode,
                             toolController: AdjustmentToolController,
                             onDismiss: @escaping () -> Void) {
        // The measured offline-image refusal: refine only.
        if mode == .refine, variant.image?.isOffline == true {
            presentRefusalAlert(title: MaskRefinementDialogSettings.offlineImageRefusalTitle(),
                                message: MaskRefinementDialogSettings.offlineImageRefusalMessage())
            onDismiss()
            return
        }
        // The measured acquisition refusal (selectedMaskForOperationClass:
        // failing, logged as 'Failed to get mask for refining/feathering'):
        // an alert, no window. A nil session is the port's equivalent - it
        // also covers the rasterizing leg, whose distinct 'Error rasterizing
        // mask.' alert the port cannot distinguish from acquisition here.
        guard let session = MaskRefinementSession(variant: variant, layer: layer) else {
            presentRefusalAlert(title: MaskRefinementDialogSettings.maskAcquisitionAlertTitle(for: mode),
                                message: MaskRefinementDialogSettings.maskAcquisitionAlertMessage(for: mode))
            onDismiss()
            return
        }
        let dialog = MaskRefinementDialogWindowController(
            variant: variant, layer: layer, mode: mode, session: session,
            toolController: toolController, onDismiss: onDismiss)
        dialog.runModal()
    }

    /// The measured refusal alerts: setMessageText/setInformativeText plus
    /// the localized OK button, run modally.
    private static func presentRefusalAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// Owns the dialog window through its modal session; the presenter builds it
/// only after the mask acquisition succeeded.
@MainActor
final class MaskRefinementDialogWindowController {
    private let window: MaskRefinementDialogWindow
    private let onDismiss: () -> Void
    private var dismissed = false

    init(variant: VariantBase, layer: LayerBase, mode: MaskRefinementSession.Mode,
         session: MaskRefinementSession, toolController: AdjustmentToolController,
         onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        // The nib chrome: a titled-only 347x100 window (no close button),
        // titled 'Refine Mask'/'Feather Mask', shadowed, not restorable and
        // not hiding on deactivate.
        window = MaskRefinementDialogWindow(
            contentRect: NSRect(origin: .zero, size: MaskRefinementDialogSettings.dialogContentSize),
            styleMask: .titled, backing: .buffered, defer: true)
        window.title = MaskRefinementDialogSettings.windowTitle(for: mode)
        window.isRestorable = false
        window.hidesOnDeactivate = false
        // A port choice: the original relies on the nib's centered
        // auto-position; centering over the active screen matches it.
        window.center()
        window.contentViewController = NSHostingController(
            rootView: MaskRefinementDialog(variant: variant, layer: layer, mode: mode,
                                           session: session, controller: toolController,
                                           dialogWindow: window,
                                           onDismiss: { [weak self] in self?.dismiss() }))
    }

    /// The measured modal law: makeKeyAndOrderFront, then runModalForWindow.
    func runModal() {
        window.makeKeyAndOrderFront(nil)
        NSApp.runModal(for: window)
    }

    private func dismiss() {
        guard !dismissed else { return }
        dismissed = true
        NSApp.stopModal()
        window.orderOut(nil)
        onDismiss()
    }
}

/// The dialog window: arrow keys step the amount by the nib's stepSize
/// (Shift: shiftStepSize) - the measured POSliderControl keyboard law,
/// restored at the window level. The nib gives the control focus ring type
/// 1 while the buttons take none; while the value field is editing, its
/// field editor keeps its own arrow handling.
final class MaskRefinementDialogWindow: NSWindow {
    var keyboardStep: ((_ forward: Bool, _ shiftPressed: Bool) -> Void)?

    override func keyDown(with event: NSEvent) {
        if firstResponder is NSTextView {
            super.keyDown(with: event)
            return
        }
        let characters = event.charactersIgnoringModifiers ?? ""
        let forward: Bool
        switch characters {
        case String(NSRightArrowFunctionKey), String(NSUpArrowFunctionKey):
            forward = true
        case String(NSLeftArrowFunctionKey), String(NSDownArrowFunctionKey):
            forward = false
        default:
            super.keyDown(with: event)
            return
        }
        keyboardStep?(forward, event.modifierFlags.contains(.shift))
    }
}
