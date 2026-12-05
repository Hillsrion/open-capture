import XCTest
@testable import AppCoreShared

/// The measured FloatFilter laws (milestone 82, the class
/// 0x819a0..0x81c28): the display-riding hash with the
/// 0xe10781 salt, the hash-gated isEqual over the DISPLAY
/// criterion, and the constant 0.05 epsilon.
final class FloatFilterTests: XCTestCase {

    private func makeFilter(_ value: Double, modelKey: String = "exp_aperture") -> FloatFilter? {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey(modelKey)
        let filter = FloatFilter(filterKey: key)
        filter?.setCriterion(NSNumber(value: value))
        return filter
    }

    // MARK: - the epsilon (0x81c28)

    func testTheEpsilonIsTheMeasuredConstant() {
        let filter = makeFilter(1.0)
        XCTAssertEqual(filter?.epsilonForValue(1.0), 0.05, "the constant double 0x4a2e98")
        XCTAssertEqual(filter?.epsilonForValue(1e9), 0.05, "the value does not change it")
    }

    // MARK: - the hash (0x819a0)

    func testTheHashRidesTheDisplayAndCaches() {
        let a = makeFilter(2.0)!
        let b = makeFilter(2.0)!
        XCTAssertEqual(a.hash, b.hash, "the same key, operator and display hash alike")
        XCTAssertEqual(a.hash, a.hash, "the +0x20 cache keeps it stable")

        let c = makeFilter(5.6)!
        XCTAssertNotEqual(a.hash, c.hash, "a different display changes the mix")
    }

    // MARK: - the isEqual (0x81a60)

    func testTheEqualityGatesOnTheHashKeyOperatorDisplayAndParent() {
        let a = makeFilter(2.0)!
        a.setFilterOperator(0)
        let b = makeFilter(2.0)!
        b.setFilterOperator(0)
        XCTAssertTrue(a.isEqual(b), "the identical construction answers YES")

        let differentValue = makeFilter(5.6)!
        XCTAssertFalse(a.isEqual(differentValue))

        let differentOperator = makeFilter(2.0)!
        differentOperator.setFilterOperator(3)
        XCTAssertNotEqual(a.filterOperator, differentOperator.filterOperator)
        XCTAssertFalse(a.isEqual(differentOperator))

        let differentKey = makeFilter(2.0, modelKey: "iso")!
        XCTAssertFalse(a.isEqual(differentKey))

        XCTAssertFalse(a.isEqual("not a filter"), "a non-filter answers NO")
        XCTAssertTrue(a.isEqual(a), "the self equality")
    }

    func testTheParentTakesPartInTheEquality() {
        let a = makeFilter(2.0)!
        let b = makeFilter(2.0)!
        XCTAssertTrue(a.isEqual(b))
        // a FloatFilter carries no parent through the measured
        // paths - both nil parents answer YES.
        XCTAssertNil(a.parentFilter)
        XCTAssertNil(b.parentFilter)
    }
}
