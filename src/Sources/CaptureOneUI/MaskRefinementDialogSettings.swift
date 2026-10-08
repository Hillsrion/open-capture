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
        // TODO(original parity): Refine's nib supports 0...300. Until its RGB
        // regression/downsample pipeline replaces the provisional processor, keep
        // the UI's 0...100 subset. Preserve an out-of-subset preference, rather
        // than overwriting it with a clamped approximation on opening the dialog.
        guard let value = defaults.object(forKey: key(for: mode)) as? NSNumber,
              value.doubleValue.isFinite, (0...100).contains(value.doubleValue) else { return 10 }
        return Double(value.floatValue)
    }

    func recordApply(amount: Double, mode: MaskRefinementSession.Mode, succeeded: Bool) {
        guard succeeded, amount.isFinite, (0...100).contains(amount) else { return }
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
}
