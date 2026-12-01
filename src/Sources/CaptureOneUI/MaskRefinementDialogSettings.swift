import CoreGraphics
import Foundation

/// Dialog behavior proven independently of the mask-processing implementation.
struct MaskRefinementDialogSettings {
    // Original loadWindow 0x100f149ec and applyFeather 0x100f15b18.
    static let featherAmountKey = "kPOFeatheringInitialValueKey"
    // Original loadWindow 0x1012d00cc and applyRefine 0x1012d1414; typo is native.
    static let refineAmountKey = "kPORefineingInitialValueKey"
    var defaults: UserDefaults = .standard

    func initialAmount(for mode: MaskRefinementSession.Mode) -> Double {
        // The native NSNumbers at 0x101b0b1f0 (Feather) and 0x101b0b3a0 (Refine)
        // both contain Double 10. loadWindow reads
        // preferences with floatForKey, not an integer or an image-size transform.
        guard let value = defaults.object(forKey: key(for: mode)) as? NSNumber,
              value.doubleValue.isFinite,
              (0...Self.sliderMaximum(for: mode)).contains(value.doubleValue) else { return 10 }
        return Double(value.floatValue)
    }

    func recordApply(amount: Double, mode: MaskRefinementSession.Mode, succeeded: Bool) {
        guard succeeded, amount.isFinite,
              (0...Self.sliderMaximum(for: mode)).contains(amount) else { return }
        // Native applyFeather/applyRefine persist their control's Float value; cancelling,
        // previewing or a failed durable save must not replace the last applied value.
        defaults.set(Float(amount), forKey: key(for: mode))
    }

    private func key(for mode: MaskRefinementSession.Mode) -> String {
        mode == .feather ? Self.featherAmountKey : Self.refineAmountKey
    }

    static func initiallyDisplaysMask(originalMode: Int) -> Bool {
        originalMode == 1 || originalMode == 3
    }

    static func displayedMaskMode(showMask: Bool, originalMode: Int) -> Int {
        // Reconstructed viewer codes: 0=hidden, 1=overlay, 3=grayscale.
        // Turning the checkbox off is a temporary hide, not a restore-to-Always.
        showMask ? (originalMode == 3 ? 3 : 1) : 0
    }

    // MARK: - The nib chrome (LocalAdjustmentRefineDialogController.nib and
    // LocalAdjustmentFeatherDialogController.nib, extracted with ibtool)

    /// The two nibs are clones: a COUIWindow whose content view (the
    /// COUIContentView) is 347x100, titled-only style mask (no close
    /// button), shadowed, not hiding on deactivate, not restorable.
    static let dialogContentSize = CGSize(width: 347, height: 100)

    static func windowTitle(for mode: MaskRefinementSession.Mode) -> String {
        mode == .refine ? "Refine Mask" : "Feather Mask"
    }

    /// The nib slider's localized runtime attribute `title`; identical in
    /// both dialogs despite their differing ranges.
    static let sliderTitle = "Radius"

    /// The nib runtime attributes: minValue 0, maxValue 300 (refine) / 100
    /// (feather), maximumFractionDigits 0 (refine) / 1 (feather).
    static func sliderMaximum(for mode: MaskRefinementSession.Mode) -> Double {
        mode == .refine ? 300 : 100
    }

    static func fractionDigits(for mode: MaskRefinementSession.Mode) -> Int {
        mode == .refine ? 0 : 1
    }

    /// The nib runtime attributes stepSize=1 / shiftStepSize=10 - the
    /// POSliderControl keyboard law.
    static func keyboardIncrement(shiftPressed: Bool) -> Double {
        shiftPressed ? 10 : 1
    }

    /// One keyboard step from `amount`: the nib increment, clamped to the
    /// dialog's range. The control keeps its raw double; only its display is
    /// formatted with `fractionDigits`.
    static func steppedAmount(from amount: Double, forward: Bool, shiftPressed: Bool,
                              mode: MaskRefinementSession.Mode) -> Double {
        guard amount.isFinite else { return amount }
        let step = keyboardIncrement(shiftPressed: shiftPressed) * (forward ? 1 : -1)
        return min(sliderMaximum(for: mode), max(0, amount + step))
    }

    // MARK: - The presenter refusals (Main presentDialog: refine 0x1012d02c0,
    // feather 0x100f14c44 - both fire before any window exists)

    /// The offline-image refusal is REFINE-ONLY: the feather presenter never
    /// checks the image (feathering works on the mask grid alone).
    static func offlineImageRefusalTitle() -> String {
        "The Refine Mask operation cannot be used with offline images."
    }

    static func offlineImageRefusalMessage() -> String {
        "Make sure that the raw image can be accessed by Capture One."
    }

    static func maskAcquisitionAlertTitle(for mode: MaskRefinementSession.Mode) -> String {
        mode == .refine ? "Error attempting to refine mask." : "Error attempting to feather the mask."
    }

    static func maskAcquisitionAlertMessage(for mode: MaskRefinementSession.Mode) -> String {
        mode == .refine
            ? "An error occurred while attempting to acquire the mask for refining."
            : "An error occurred while attempting to acquire the mask for feathering."
    }
}
