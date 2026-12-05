import XCTest
@testable import AppCoreShared

/// The measured DateFilter laws (milestone 81, the class
/// 0x7f928..0x80814): the class-side once-statics (the parse
/// and display formatters, the Gregorian GMT calendar, the
/// model keys), the initializers' date-type mapping, the
/// period normalization of setCriterion:, the serialized and
/// display criteria, and the predicate's operator switch with
/// the measured NSPredicate formats.
final class DateFilterTests: XCTestCase {

    /// The GMT reference instants used across the tests.
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(abbreviation: "GMT")!
        return c
    }

    private func gmtDate(_ year: Int, _ month: Int, _ day: Int,
                         _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(
                year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func makeFilter(_ modelKey: String) -> DateFilter? {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey(modelKey)
        return DateFilter(filterKey: key)
    }

    // MARK: - the class-side statics

    func testTheParseFormattersCarryTheMeasuredFormats() {
        XCTAssertEqual(DateFilter.dateFormatterForDateFilterType(0).dateFormat, "yyyy")
        XCTAssertEqual(DateFilter.dateFormatterForDateFilterType(1).dateFormat, "yyyy-MM")
        XCTAssertEqual(DateFilter.dateFormatterForDateFilterType(2).dateFormat, "yyyy-MM-dd")
        for type in 0...2 {
            XCTAssertEqual(
                DateFilter.dateFormatterForDateFilterType(type).timeZone.identifier,
                "GMT", "the measured GMT zone")
        }
    }

    func testTheDisplayFormattersCarryTheMeasuredFormats() {
        XCTAssertEqual(DateFilter.displayDateFormatterForDateFilterType(0).dateFormat, "yyyy")
        XCTAssertEqual(DateFilter.displayDateFormatterForDateFilterType(1).dateFormat, "MMMM")
        XCTAssertEqual(DateFilter.displayDateFormatterForDateFilterType(2).dateFormat, "EEEE dd")
        for type in 0...2 {
            XCTAssertEqual(
                DateFilter.displayDateFormatterForDateFilterType(type).timeZone.identifier,
                "GMT")
        }
    }

    func testTheModelKeysAndCalendar() {
        XCTAssertEqual(
            DateFilter.dateFilterModelKeys(), ["exp_date", "_date_yearMonth", "_date_year"],
            "the NSConstantArray 0x601ca0")
        XCTAssertEqual(DateFilter.calendar().identifier, .gregorian)
        XCTAssertEqual(DateFilter.calendar().timeZone.identifier, "GMT")
        XCTAssertEqual(DateFilter.filterClassModelKey(), "exp_date")
    }

    // MARK: - the initializers (0x7febc / 0x7fe64)

    func testTheModelKeyPicksTheDateType() {
        XCTAssertEqual(makeFilter("exp_date")?.dateType, 2, "the default type")
        XCTAssertEqual(makeFilter("_date_yearMonth")?.dateType, 1)
        XCTAssertEqual(makeFilter("_date_year")?.dateType, 0)
        XCTAssertEqual(
            makeFilter("rawMetadataModificationDate")?.dateType, 2,
            "the unlisted date key falls to the default type")
    }

    func testTheDateTypeSetterResetsTheHash() {
        let filter = makeFilter("exp_date")!
        filter.setCriterion("2024-03-15")
        filter.setDateType(1)
        XCTAssertEqual(filter.dateType, 1)
    }

    // MARK: - +dateFilterWithDate:dateType: (0x7f97c)

    func testTheDateFilterCreatorMapsTheJumpTable() {
        let date = gmtDate(2024, 3, 15)
        let yearFilter = DateFilter.dateFilter(withDate: date, dateType: 0)
        XCTAssertEqual(yearFilter?.filterKey?.modelKey, "_date_year")
        XCTAssertEqual(yearFilter?.filterOperator, 0, "the measured operator 0 store")
        XCTAssertNotNil(yearFilter?.criterion)

        let monthFilter = DateFilter.dateFilter(withDate: date, dateType: 1)
        XCTAssertEqual(monthFilter?.filterKey?.modelKey, "_date_yearMonth")

        let dayFilter = DateFilter.dateFilter(withDate: date, dateType: 2)
        XCTAssertEqual(dayFilter?.filterKey?.modelKey, "exp_date")

        XCTAssertNil(
            DateFilter.dateFilter(withDate: date, dateType: 3),
            "the type above 2 answers the nil model key -> the nil funnel")
    }

    // MARK: - the period normalization (0x7ff6c)

    func testTheDayTypeNormalizesToTheDayStart() {
        let filter = makeFilter("exp_date")!
        filter.setCriterion("2024-03-15")
        XCTAssertEqual(
            filter.criterion as? Date, gmtDate(2024, 3, 15),
            "the criterion stores the NORMALIZED period start")
        XCTAssertEqual(
            filter.endDate, gmtDate(2024, 3, 16),
            "the _endDate ivar stores the exclusive next-day bound")
        XCTAssertEqual(filter.serializedCriterion, "2024-03-15")
        XCTAssertEqual(
            filter.displayCriterion,
            DateFilter.displayDateFormatterForDateFilterType(2)
                .string(from: gmtDate(2024, 3, 15)),
            "the EEEE dd display format over the normalized start")
    }

    func testTheMonthTypeNormalizesToTheMonthStart() {
        let filter = makeFilter("_date_yearMonth")!
        filter.setCriterion("2024-03")
        XCTAssertEqual(filter.criterion as? Date, gmtDate(2024, 3, 1))
        XCTAssertEqual(filter.endDate, gmtDate(2024, 4, 1))
        XCTAssertEqual(filter.serializedCriterion, "2024-03")
        XCTAssertEqual(
            filter.displayCriterion,
            DateFilter.displayDateFormatterForDateFilterType(1)
                .string(from: gmtDate(2024, 3, 1)),
            "the MMMM display format")
    }

    func testTheYearTypeNormalizesToTheYearStart() {
        let filter = makeFilter("_date_year")!
        filter.setCriterion("2024")
        XCTAssertEqual(filter.criterion as? Date, gmtDate(2024, 1, 1))
        XCTAssertEqual(filter.endDate, gmtDate(2025, 1, 1))
        XCTAssertEqual(filter.serializedCriterion, "2024")
        XCTAssertEqual(filter.displayCriterion, "2024")
    }

    func testTheDateCriterionPassesThroughUntouched() {
        let filter = makeFilter("exp_date")!
        let date = gmtDate(2024, 3, 15, 14, 30)
        filter.setCriterion(date)
        XCTAssertEqual(
            filter.criterion as? Date, gmtDate(2024, 3, 15),
            "an NSDate criterion normalizes like a string")
    }

    func testTheNumberCriterionRidesTheEpochConversion() {
        let filter = makeFilter("exp_date")!
        filter.setCriterion(NSNumber(value: 1_710_460_800)) // 2024-03-15 00:00 GMT
        XCTAssertEqual(filter.criterion as? Date, gmtDate(2024, 3, 15))
        XCTAssertEqual(filter.endDate, gmtDate(2024, 3, 16))
    }

    func testTheNilAndMarkerCriteriaClearTheFilter() {
        let filter = makeFilter("exp_date")!
        filter.setCriterion("2024-03-15")
        filter.setCriterion(nil)
        XCTAssertNil(filter.criterion)
        XCTAssertNil(filter.endDate)
        XCTAssertEqual(
            filter.displayCriterion, "--", "the localized empty marker")
        XCTAssertEqual(filter.serializedCriterion, "")

        filter.setCriterion("2024-03-15")
        filter.setCriterion("")
        XCTAssertNil(filter.criterion, "the empty-string marker clears")
        filter.setCriterion("2024-03-15")
        filter.setCriterion(NSNumber(value: 0))
        XCTAssertNil(filter.criterion, "the constant zero marker clears")
    }

    // MARK: - the parent chain (the +0x38 slot)

    func testTheDayFilterBuildsTheMonthParent() {
        let filter = makeFilter("exp_date")!
        filter.setCriterion("2024-03-15")
        let parent = filter.parentFilter as? DateFilter
        XCTAssertEqual(parent?.filterKey?.modelKey, "_date_yearMonth")
        XCTAssertEqual(parent?.dateType, 1, "the type 2 parent rides the type 1")
        XCTAssertEqual(parent?.criterion as? Date, gmtDate(2024, 3, 1))
        let grandParent = parent?.parentFilter as? DateFilter
        XCTAssertEqual(grandParent?.filterKey?.modelKey, "_date_year")
        XCTAssertEqual(grandParent?.criterion as? Date, gmtDate(2024, 1, 1))
        XCTAssertNil(grandParent?.parentFilter, "the year filter has no parent")
    }

    func testTheMonthFilterBuildsTheYearParent() {
        let filter = makeFilter("_date_yearMonth")!
        filter.setCriterion("2024-03")
        let parent = filter.parentFilter as? DateFilter
        XCTAssertEqual(parent?.filterKey?.modelKey, "_date_year")
        XCTAssertEqual(parent?.criterion as? Date, gmtDate(2024, 1, 1))
    }

    func testTheYearFilterHasNoParent() {
        let filter = makeFilter("_date_year")!
        filter.setCriterion("2024")
        XCTAssertNil(filter.parentFilter, "the type 0 skips the parent build")
    }

    // MARK: - the predicate (0x803e0)

    func testTheIsOperatorBuildsTheRangePredicate() {
        let filter = makeFilter("exp_date")!
        filter.setCriterion("2024-03-15")
        filter.setFilterOperator(0)
        let predicate = filter.predicate
        XCTAssertNotNil(predicate)
        let inside = ["exp_date": gmtDate(2024, 3, 15, 12)]
        let after = ["exp_date": gmtDate(2024, 3, 16)]
        let before = ["exp_date": gmtDate(2024, 3, 14)]
        XCTAssertTrue(predicate!.evaluate(with: inside))
        XCTAssertFalse(predicate!.evaluate(with: after), "the end is exclusive")
        XCTAssertFalse(predicate!.evaluate(with: before))
    }

    func testTheIsNotOperatorBuildsTheComplement() {
        let filter = makeFilter("exp_date")!
        filter.setCriterion("2024-03-15")
        filter.setFilterOperator(1)
        let predicate = filter.predicate
        XCTAssertFalse(predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 15, 12)]))
        XCTAssertTrue(predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 16)]))
        XCTAssertTrue(predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 14)]))
    }

    func testTheBoundOperatorsPickTheMeasuredBounds() {
        let filter = makeFilter("exp_date")!
        filter.setCriterion("2024-03-15")

        filter.setFilterOperator(2)
        XCTAssertTrue(filter.predicate!.evaluate(with: ["exp_date": gmtDate(2024, 5, 1)]))
        XCTAssertFalse(filter.predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 14)]))

        filter.setFilterOperator(3)
        XCTAssertTrue(filter.predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 15, 23)]))
        XCTAssertFalse(filter.predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 16)]))

        filter.setFilterOperator(4)
        XCTAssertTrue(filter.predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 14)]))
        XCTAssertFalse(filter.predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 15)]))

        filter.setFilterOperator(5)
        XCTAssertTrue(filter.predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 17)]))
        XCTAssertFalse(
            filter.predicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 16)]),
            "the end bound itself is not strictly after")
    }

    func testTheNilCriterionBuildsTheNullPredicates() {
        let filter = makeFilter("exp_date")!
        filter.setCriterion(nil)
        filter.setFilterOperator(0)
        let nullPredicate = filter.predicate
        XCTAssertNotNil(nullPredicate)
        XCTAssertFalse(
            nullPredicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 15)]),
            "a present date fails the == null predicate")
        XCTAssertTrue(
            nullPredicate!.evaluate(with: [String: Any]()),
            "an absent exp_date satisfies the == null predicate")

        filter.setFilterOperator(1)
        let notNullPredicate = filter.predicate
        XCTAssertNotNil(notNullPredicate, "the != null variant")
        XCTAssertTrue(notNullPredicate!.evaluate(with: ["exp_date": gmtDate(2024, 3, 15)]))

        filter.setFilterOperator(2)
        XCTAssertNil(filter.predicate, "the other operators answer nil with no criterion")
    }

    // MARK: - +[NSObject(Additions) cast:] (0x177528)

    func testTheCastHelperAnswersTheKindMatch() {
        let date = NSDate()
        XCTAssertTrue(NSDate.cast(date) === date, "an NSDate passes [NSDate cast:]")
        XCTAssertNil(NSDate.cast("a string" as NSString), "a non-date answers nil")
        XCTAssertNil(NSDate.cast(nil))
        let string = NSString(string: "x")
        XCTAssertTrue(NSString.cast(string) === string)
    }
}
