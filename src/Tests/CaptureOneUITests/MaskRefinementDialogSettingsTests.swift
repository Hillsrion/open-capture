import XCTest
@testable import CaptureOneUI

final class MaskRefinementDialogSettingsTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private var settings: MaskRefinementDialogSettings!

    override func setUpWithError() throws {
        suite = "MaskRefinementDialog-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        settings = MaskRefinementDialogSettings(defaults: defaults)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testNativeFeatherDefaultIsTenWithoutWritingPreferencesDuringOpen() {
        XCTAssertEqual(settings.initialAmount(for: .feather), 10)
        XCTAssertNil(defaults.object(forKey: MaskRefinementDialogSettings.featherAmountKey))
        XCTAssertEqual(settings.initialAmount(for: .refine), 10)
        XCTAssertNil(defaults.object(forKey: MaskRefinementDialogSettings.refineAmountKey))
    }

    func testFractionalAppliedAmountIsRememberedAsNativeFloatAndSeparateFromRefine() {
        settings.recordApply(amount: 3.7, mode: .feather, succeeded: true)
        XCTAssertEqual(settings.initialAmount(for: .feather), Double(Float(3.7)))
        settings.recordApply(amount: 60.7, mode: .refine, succeeded: true)
        XCTAssertEqual(settings.initialAmount(for: .feather), Double(Float(3.7)))
        XCTAssertEqual(settings.initialAmount(for: .refine), Double(Float(60.7)))
    }

    func testFailedObsoleteAndInvalidAppliesDoNotReplaceRememberedValue() {
        settings.recordApply(amount: 20, mode: .feather, succeeded: true)
        settings.recordApply(amount: 80, mode: .feather, succeeded: false)
        for amount in [Double.nan, .infinity, -1, 101] {
            settings.recordApply(amount: amount, mode: .feather, succeeded: true)
        }
        XCTAssertEqual(settings.initialAmount(for: .feather), 20)
        settings.recordApply(amount: 0, mode: .feather, succeeded: true)
        XCTAssertEqual(settings.initialAmount(for: .feather), 0)
    }

    func testMalformedStoredValuesUseSafeNativeDefaultWithoutOverwritingThem() {
        for value: Any in ["invalid", Double.nan, Double.infinity, -1, 101] {
            defaults.set(value, forKey: MaskRefinementDialogSettings.featherAmountKey)
            XCTAssertEqual(settings.initialAmount(for: .feather), 10)
            XCTAssertNotNil(defaults.object(forKey: MaskRefinementDialogSettings.featherAmountKey))
        }
    }

    func testRefineFailedAndInvalidAppliesDoNotReplaceRememberedValue() {
        settings.recordApply(amount: 40, mode: .refine, succeeded: true)
        settings.recordApply(amount: 80, mode: .refine, succeeded: false)
        for amount in [Double.nan, .infinity, -1, 301] {
            settings.recordApply(amount: amount, mode: .refine, succeeded: true)
        }
        XCTAssertEqual(settings.initialAmount(for: .refine), 40)
        XCTAssertNil(defaults.object(forKey: MaskRefinementDialogSettings.featherAmountKey))
    }

    func testRefineNativeLargerPreferenceIsRestoredAndAppliedAcrossFullRange() {
        defaults.set(300, forKey: MaskRefinementDialogSettings.refineAmountKey)
        XCTAssertEqual(settings.initialAmount(for: .refine), 300)
        XCTAssertEqual(defaults.double(forKey: MaskRefinementDialogSettings.refineAmountKey), 300)
        settings.recordApply(amount: 137.5, mode: .refine, succeeded: true)
        XCTAssertEqual(settings.initialAmount(for: .refine), 137.5)
        XCTAssertEqual(settings.initialAmount(for: .feather), 10)
    }

    func testDisplayMaskCanHideAlwaysVisibleMaskAndPreservesGrayscaleOnReenable() {
        for original in 0...3 {
            XCTAssertEqual(MaskRefinementDialogSettings.displayedMaskMode(showMask: false, originalMode: original), 0)
            XCTAssertEqual(MaskRefinementDialogSettings.displayedMaskMode(showMask: true, originalMode: original),
                           original == 3 ? 3 : 1)
            XCTAssertEqual(MaskRefinementDialogSettings.initiallyDisplaysMask(originalMode: original),
                           original == 1 || original == 3)
        }
    }

    // MARK: - The nib chrome (LocalAdjustment{Refine,Feather}DialogController.nib)

    func testNibDialogChromeIsSharedByBothDialogs() {
        // Both nibs are clones: a 347x100 COUIWindow, the same slider title,
        // differing only in the window title, range and fraction digits.
        XCTAssertEqual(MaskRefinementDialogSettings.dialogContentSize, CGSize(width: 347, height: 100))
        XCTAssertEqual(MaskRefinementDialogSettings.windowTitle(for: .refine), "Refine Mask")
        XCTAssertEqual(MaskRefinementDialogSettings.windowTitle(for: .feather), "Feather Mask")
        XCTAssertEqual(MaskRefinementDialogSettings.sliderTitle, "Radius")
        XCTAssertEqual(MaskRefinementDialogSettings.fractionDigits(for: .refine), 0)
        XCTAssertEqual(MaskRefinementDialogSettings.fractionDigits(for: .feather), 1)
    }

    func testNibSliderRangeAndKeyboardIncrements() {
        XCTAssertEqual(MaskRefinementDialogSettings.sliderMaximum(for: .refine), 300)
        XCTAssertEqual(MaskRefinementDialogSettings.sliderMaximum(for: .feather), 100)
        // The nib runtime attributes: stepSize=1, shiftStepSize=10.
        XCTAssertEqual(MaskRefinementDialogSettings.keyboardIncrement(shiftPressed: false), 1)
        XCTAssertEqual(MaskRefinementDialogSettings.keyboardIncrement(shiftPressed: true), 10)
    }

    func testKeyboardStepsClampToTheDialogRangeAndKeepRawAmounts() {
        XCTAssertEqual(MaskRefinementDialogSettings.steppedAmount(from: 0, forward: false, shiftPressed: true, mode: .refine), 0)
        XCTAssertEqual(MaskRefinementDialogSettings.steppedAmount(from: 295, forward: true, shiftPressed: true, mode: .refine), 300)
        XCTAssertEqual(MaskRefinementDialogSettings.steppedAmount(from: 10, forward: false, shiftPressed: false, mode: .feather), 9)
        XCTAssertEqual(MaskRefinementDialogSettings.steppedAmount(from: 97, forward: true, shiftPressed: true, mode: .feather), 100)
        // The control keeps its raw double: fractional amounts step by the
        // same increments (only the display is formatted with fractionDigits).
        XCTAssertEqual(MaskRefinementDialogSettings.steppedAmount(from: 10.25, forward: true, shiftPressed: true, mode: .feather), 20.25)
        XCTAssertEqual(MaskRefinementDialogSettings.steppedAmount(from: 0, forward: true, shiftPressed: false, mode: .refine), 1)
    }

    func testPresenterRefusalAlertsMatchTheBinaryStrings() {
        // The offline-image refusal is refine-only (Main presentDialog:
        // 0x1012d02c0 checks the image, 0x100f14c44 does not).
        XCTAssertEqual(MaskRefinementDialogSettings.offlineImageRefusalTitle(),
                       "The Refine Mask operation cannot be used with offline images.")
        XCTAssertEqual(MaskRefinementDialogSettings.offlineImageRefusalMessage(),
                       "Make sure that the raw image can be accessed by Capture One.")
        XCTAssertEqual(MaskRefinementDialogSettings.maskAcquisitionAlertTitle(for: .refine),
                       "Error attempting to refine mask.")
        XCTAssertEqual(MaskRefinementDialogSettings.maskAcquisitionAlertMessage(for: .refine),
                       "An error occurred while attempting to acquire the mask for refining.")
        XCTAssertEqual(MaskRefinementDialogSettings.maskAcquisitionAlertTitle(for: .feather),
                       "Error attempting to feather the mask.")
        XCTAssertEqual(MaskRefinementDialogSettings.maskAcquisitionAlertMessage(for: .feather),
                       "An error occurred while attempting to acquire the mask for feathering.")
    }
}
