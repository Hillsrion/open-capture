import Foundation

/// Dialog behavior proven independently of the mask-processing implementation.
struct MaskRefinementDialogSettings {
    // Original loadWindow 0x100f149ec and applyFeather 0x100f15b18.
    static let featherAmountKey = "kPOFeatheringInitialValueKey"
    var defaults: UserDefaults = .standard

    func initialAmount(for mode: MaskRefinementSession.Mode) -> Double {
        guard mode == .feather else {
            // TODO(original parity): Refine's nib uses 0...300 and its loadWindow
            // reads kPORefineingInitialValueKey (spelling intentional). Reconstruct
            // its RAW-guided amount mapping before expanding the provisional engine.
            return 0
        }
        // The native NSNumber at 0x101b0b1f0 contains Double 10. loadWindow reads
        // preferences with floatForKey, not an integer or an image-size transform.
        guard let value = defaults.object(forKey: Self.featherAmountKey) as? NSNumber,
              value.doubleValue.isFinite, (0...100).contains(value.doubleValue) else { return 10 }
        return Double(value.floatValue)
    }

    func recordApply(amount: Double, mode: MaskRefinementSession.Mode, succeeded: Bool) {
        guard succeeded, mode == .feather, amount.isFinite, (0...100).contains(amount) else { return }
        // Native applyFeather persists the control's Float value; cancelling,
        // previewing or a failed durable save must not replace the last applied value.
        defaults.set(Float(amount), forKey: Self.featherAmountKey)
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
