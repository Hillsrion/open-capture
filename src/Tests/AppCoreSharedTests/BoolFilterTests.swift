import XCTest
@testable import AppCoreShared

/// The measured BoolFilter laws (milestone 81, the class
/// 0x81728..0x819a0): the operator clamp of
/// setFilterOperator:, the boolValue probe and the
/// operator/criterion cross-toggle of setCriterion:, and the
/// localized YES/NO displayCriterion.
final class BoolFilterTests: XCTestCase {

    private func makeFilter(_ modelKey: String = "isTrashed") -> BoolFilter? {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey(modelKey)
        return BoolFilter(filterKey: key)
    }

    // MARK: - the operator clamp (0x81728)

    func testTheOperatorClampsToTheBoolPair() {
        let filter = makeFilter()!
        filter.setFilterOperator(12)
        XCTAssertEqual(filter.filterOperator, 12, "the operator 12 stays")
        XCTAssertEqual((filter.criterion as? NSNumber)?.boolValue, true)

        filter.setFilterOperator(0)
        XCTAssertEqual(filter.filterOperator, 12, "the operator 0 clamps to 12")
        filter.setFilterOperator(13)
        XCTAssertEqual(filter.filterOperator, 13)
        XCTAssertEqual((filter.criterion as? NSNumber)?.boolValue, false)
        filter.setFilterOperator(7)
        XCTAssertEqual(filter.filterOperator, 13, "anything else clamps to 13")
    }

    // MARK: - the cross-toggle (0x817b0)

    func testTheCriterionTogglesTheOperator() {
        let filter = makeFilter()!
        filter.setCriterion(NSNumber(value: true))
        XCTAssertEqual((filter.criterion as? NSNumber)?.boolValue, true)
        XCTAssertEqual(filter.filterOperator, 12, "a true criterion sets the operator 12")

        filter.setCriterion(NSNumber(value: false))
        XCTAssertEqual((filter.criterion as? NSNumber)?.boolValue, false)
        XCTAssertEqual(filter.filterOperator, 13, "a false criterion sets the operator 13")

        filter.setCriterion("1")
        XCTAssertEqual(
            (filter.criterion as? NSNumber)?.boolValue, true,
            "a boolValue-responding string converts")
        XCTAssertEqual(filter.filterOperator, 12)

        filter.setCriterion(nil)
        XCTAssertEqual((filter.criterion as? NSNumber)?.boolValue, false,
                       "a nil criterion answers NO")
        XCTAssertEqual(filter.filterOperator, 13)

        // the operator and the criterion cross-toggle: setting
        // the operator re-sets the criterion to match.
        filter.setFilterOperator(12)
        XCTAssertEqual((filter.criterion as? NSNumber)?.boolValue, true)
    }

    // MARK: - the display (0x818b8)

    func testTheDisplayAnswersTheLocalizedYesNo() {
        let filter = makeFilter()!
        filter.setCriterion(NSNumber(value: true))
        XCTAssertEqual(filter.displayCriterion, "YES")
        filter.setCriterion(NSNumber(value: false))
        XCTAssertEqual(filter.displayCriterion, "NO")
        filter.setCriterion(nil)
        XCTAssertEqual(filter.displayCriterion, "NO", "the nil criterion displays NO")
    }
}
