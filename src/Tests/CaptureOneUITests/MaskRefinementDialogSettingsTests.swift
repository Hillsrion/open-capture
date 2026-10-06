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
    }

    func testFractionalAppliedAmountIsRememberedAsNativeFloatAndSeparateFromRefine() {
        settings.recordApply(amount: 3.7, mode: .feather, succeeded: true)
        XCTAssertEqual(settings.initialAmount(for: .feather), Double(Float(3.7)))
        settings.recordApply(amount: 60, mode: .refine, succeeded: true)
        XCTAssertEqual(settings.initialAmount(for: .feather), Double(Float(3.7)))
        XCTAssertEqual(settings.initialAmount(for: .refine), 0)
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

    func testDisplayMaskCanHideAlwaysVisibleMaskAndPreservesGrayscaleOnReenable() {
        for original in 0...3 {
            XCTAssertEqual(MaskRefinementDialogSettings.displayedMaskMode(showMask: false, originalMode: original), 0)
            XCTAssertEqual(MaskRefinementDialogSettings.displayedMaskMode(showMask: true, originalMode: original),
                           original == 3 ? 3 : 1)
            XCTAssertEqual(MaskRefinementDialogSettings.initiallyDisplaysMask(originalMode: original),
                           original == 1 || original == 3)
        }
    }
}
