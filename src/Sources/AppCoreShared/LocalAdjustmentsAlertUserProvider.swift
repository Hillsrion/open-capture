import Foundation

/// The measured rasterize-alert verdict (AppCoreShared.AlertResult,
/// `initWithProceed:alertDisplayed:`): the proceed answer plus whether an
/// alert was displayed at all - a provider may decide silently (a remembered
/// choice) and still return its verdict.
public struct LocalAdjustmentsAlertResult: Equatable {
    public let proceed: Bool
    public let alertDisplayed: Bool

    public init(proceed: Bool, alertDisplayed: Bool) {
        self.proceed = proceed
        self.alertDisplayed = alertDisplayed
    }
}

/// The UI seam for the measured parametric rasterize-alert flow
/// (MOVariant(LocalAdjustmentsLayer)
/// `addMask:toLayer:erase:alertUserProvider:`, AppCoreShared
/// 0x1cbc14..0x1cbc78): a deposit whose target mask is parametric asks
/// the provider first (`runRasterizeMaskAlert` on the
/// LocalAdjustmentsAlertUserProviderProtocol) and, on proceed, rasterizes
/// the target (`maskByRasterizingMask:`) before the deposit continues.
/// A nil provider rasterizes silently (the measured `cbz x21` branch
/// jumps straight to the rasterize).
public enum LocalAdjustmentsAlertUserProvider {
    /// The measured warning key (AppCoreShared
    /// `_WarnWhenRasterizingParametricMaskUserDefaultsKey`, the CFString
    /// "WarnWhenRasterizingParametricMask"): the alert shows only while the
    /// key is on - the alert's own suppression button, or the Warnings
    /// preferences pane's "Warn when rasterizing a parametric mask"
    /// checkbox (bound to values.WarnWhenRasterizingParametricMask), turns
    /// it off.
    public static let warnWhenRasterizingParametricMaskUserDefaultsKey =
        "WarnWhenRasterizingParametricMask"

    /// The measured factory registration (AppCoreShared
    /// `-[NSUserDefaults(Warnings) registerWarningsUserDefaults]` 0x49e78,
    /// registering `warningsUserDefaultsDictionary` 0x49bc8:
    /// dictionaryWithObjects:forKeys:count: 31, every value kCFBooleanTrue,
    /// this key at dictionary index 27) - the warning is ON out of the box.
    public static func registerFactoryDefaults(on defaults: UserDefaults = .standard) {
        defaults.register(defaults: [warnWhenRasterizingParametricMaskUserDefaultsKey: true])
    }

    /// The production surface shows the rasterize alert modally; tests
    /// inject a stub and reset it (the port's established seam pattern).
    public static var rasterizeAlertRunner: (() -> LocalAdjustmentsAlertResult)?

    /// The provider entry: nil runs the measured silent-proceed branch.
    public static func runRasterizeMaskAlert() -> LocalAdjustmentsAlertResult {
        rasterizeAlertRunner?() ?? LocalAdjustmentsAlertResult(proceed: true, alertDisplayed: false)
    }
}
