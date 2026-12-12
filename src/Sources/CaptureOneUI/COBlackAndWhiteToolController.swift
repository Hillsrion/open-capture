import Combine
import ImageCore

/// The wheels edit the same four scalars used for variant history and rendering.
/// Keep the values in one place. A Published sink fires before the property
/// changes, so publishing back from a second copy can reenter the setter.
public final class COBlackAndWhiteToolController: ObservableObject {
    public static let shared = COBlackAndWhiteToolController()

    let adjustmentController: AdjustmentToolController

    public init(adjustmentController: AdjustmentToolController = .shared) {
        self.adjustmentController = adjustmentController
    }

    public var objectWillChange: ObservableObjectPublisher {
        adjustmentController.objectWillChange
    }

    public var highlightValue: ColorBalanceValue {
        get {
            ColorBalanceValue(hue: adjustmentController.bwSplitToneHighlightHue,
                              saturation: adjustmentController.bwSplitToneHighlightSaturation)
        }
        set {
            if adjustmentController.bwSplitToneHighlightHue != newValue.hue {
                adjustmentController.bwSplitToneHighlightHue = newValue.hue
            }
            if adjustmentController.bwSplitToneHighlightSaturation != newValue.saturation {
                adjustmentController.bwSplitToneHighlightSaturation = newValue.saturation
            }
        }
    }

    public var shadowValue: ColorBalanceValue {
        get {
            ColorBalanceValue(hue: adjustmentController.bwSplitToneShadowHue,
                              saturation: adjustmentController.bwSplitToneShadowSaturation)
        }
        set {
            if adjustmentController.bwSplitToneShadowHue != newValue.hue {
                adjustmentController.bwSplitToneShadowHue = newValue.hue
            }
            if adjustmentController.bwSplitToneShadowSaturation != newValue.saturation {
                adjustmentController.bwSplitToneShadowSaturation = newValue.saturation
            }
        }
    }

    public func resetToDefaults() {
        let model = adjustmentController
        if model.bwRed != 0 { model.bwRed = 0 }
        if model.bwYellow != 0 { model.bwYellow = 0 }
        if model.bwGreen != 0 { model.bwGreen = 0 }
        if model.bwCyan != 0 { model.bwCyan = 0 }
        if model.bwBlue != 0 { model.bwBlue = 0 }
        if model.bwMagenta != 0 { model.bwMagenta = 0 }
        highlightValue = .neutral
        shadowValue = .neutral
    }
}
