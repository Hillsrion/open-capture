import XCTest
@testable import AppCoreShared

/// The measured predicate laws (milestone 83): the base
/// -[Filter predicate] (0x7f44c), the NSPredicate(Filter)
/// category (0x1f4c3c..0x1f5f98) and the Place, DisplayName and
/// Keyword subclass predicates.
final class FilterPredicateTests: XCTestCase {

    private func makeFilter(
        _ modelKey: String, _ filterOperator: Int, _ criterion: Any?
    ) -> Filter? {
        Filter.filter(
            withModelKey: modelKey, filterOperator: filterOperator, criterion: criterion)
    }

    private func ratingKey() -> FilterKey? {
        FilterKeys.defaultKeys().filterKeyForModelKey("basic_rating")
    }

    // MARK: - the operator strings (0x1f5600, the jump table 0x4a32b8)

    func testTheOperatorStrings() {
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 0, caseAndDiacriticSensitive: false), "==")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 1, caseAndDiacriticSensitive: true), "==")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 12, caseAndDiacriticSensitive: true), "==")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 13, caseAndDiacriticSensitive: true), "==")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 2, caseAndDiacriticSensitive: true), ">=")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 3, caseAndDiacriticSensitive: true), "<=")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 4, caseAndDiacriticSensitive: false), "<")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 15, caseAndDiacriticSensitive: true), "<")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 5, caseAndDiacriticSensitive: true), ">")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 14, caseAndDiacriticSensitive: true), ">")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 6, caseAndDiacriticSensitive: false), "CONTAINS[cd]")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 6, caseAndDiacriticSensitive: true), "CONTAINS")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 8, caseAndDiacriticSensitive: false), "CONTAINS[cd]")
        XCTAssertNil(NSPredicate.predicateOperator(
            fromFilterOperator: 7, caseAndDiacriticSensitive: false))
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 9, caseAndDiacriticSensitive: false), "BEGINSWITH[cd]")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 10, caseAndDiacriticSensitive: true), "ENDSWITH")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 11, caseAndDiacriticSensitive: false), "BETWEEN")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 16, caseAndDiacriticSensitive: false), "LIKE[cd]")
        XCTAssertEqual(NSPredicate.predicateOperator(
            fromFilterOperator: 17, caseAndDiacriticSensitive: true), "LIKE")
        XCTAssertNil(NSPredicate.predicateOperator(
            fromFilterOperator: 18, caseAndDiacriticSensitive: false),
            "an operator outside the table answers nil")
    }

    // MARK: - the numerical builder (0x1f4cf4, the datatypes 2 and 3)

    func testTheNumericalBuilderUsesTheDoubleFormat() {
        let predicate = NSPredicate.predicate(
            withModelKey: "basic_rating", dataType: 2,
            filterPredicateOperator: 0, caseAndDiacriticSensitive: true,
            criterion: NSNumber(value: 3))
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 3]))
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 4]))
    }

    func testTheNegatedMaskPicksTheNotPrefixedFormat() {
        let negated = NSPredicate.predicate(
            withModelKey: "basic_rating", dataType: 2,
            filterPredicateOperator: 1, caseAndDiacriticSensitive: true,
            criterion: NSNumber(value: 3))
        XCTAssertTrue(negated!.evaluate(with: ["basic_rating": 4]),
                      "the operator 1 rides the NOT-prefixed mask 0x22102")
        XCTAssertFalse(negated!.evaluate(with: ["basic_rating": 3]))

        let plain = NSPredicate.predicate(
            withModelKey: "basic_rating", dataType: 2,
            filterPredicateOperator: 0, caseAndDiacriticSensitive: true,
            criterion: NSNumber(value: 3))
        XCTAssertTrue(plain!.evaluate(with: ["basic_rating": 3]),
                     "the operator 0 stays outside the negated mask")
    }

    func testTheNumericalFallbackForANonRespondingCriterion() {
        let date = Date(timeIntervalSince1970: 100)
        let predicate = NSPredicate.predicate(
            withModelKey: "basic_rating", dataType: 2,
            filterPredicateOperator: 0, caseAndDiacriticSensitive: true,
            criterion: date)
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": date]),
                      "a criterion without doubleValue rides the %@ fallback")
        XCTAssertFalse(predicate!.evaluate(
            with: ["basic_rating": Date(timeIntervalSince1970: 50)]))
    }

    // MARK: - the string and date builder (the datatypes 1 and 5)

    func testTheStringBuilderEscapesTheLikeWildcards() {
        let predicate = NSPredicate.predicate(
            withModelKey: "displayName", dataType: 1,
            filterPredicateOperator: 16, caseAndDiacriticSensitive: false,
            criterion: "a*b")
        XCTAssertTrue(predicate!.evaluate(with: ["displayName": "a*b"]),
                      "the escaped asterisk matches the literal asterisk")
        XCTAssertFalse(predicate!.evaluate(with: ["displayName": "aXb"]),
                       "the escaped asterisk no longer acts as the LIKE wildcard")
    }

    func testTheContainsSensitivityFollowsTheFlag() {
        let insensitive = NSPredicate.predicate(
            withModelKey: "displayName", dataType: 1,
            filterPredicateOperator: 6, caseAndDiacriticSensitive: false,
            criterion: "BOB")
        XCTAssertTrue(insensitive!.evaluate(with: ["displayName": "bobby"]),
                      "the insensitive flag rides the [cd] suffix")

        let sensitive = NSPredicate.predicate(
            withModelKey: "displayName", dataType: 1,
            filterPredicateOperator: 6, caseAndDiacriticSensitive: true,
            criterion: "BOB")
        XCTAssertFalse(sensitive!.evaluate(with: ["displayName": "bobby"]),
                       "the sensitive flag drops the suffix")

        let doesNotContain = NSPredicate.predicate(
            withModelKey: "displayName", dataType: 1,
            filterPredicateOperator: 8, caseAndDiacriticSensitive: false,
            criterion: "BOB")
        XCTAssertFalse(doesNotContain!.evaluate(with: ["displayName": "bobby"]),
                      "the operator 8 rides the mask 0x22102")
        XCTAssertTrue(doesNotContain!.evaluate(with: ["displayName": "robert"]))
    }

    func testTheDateDatatypeSharesTheStringPath() {
        let predicate = NSPredicate.predicate(
            withModelKey: "exp_date", dataType: 5,
            filterPredicateOperator: 9, caseAndDiacriticSensitive: false,
            criterion: "2024")
        XCTAssertTrue(predicate!.evaluate(with: ["exp_date": "2024-01-01"]))
        XCTAssertFalse(predicate!.evaluate(with: ["exp_date": "1999-01-01"]))
    }

    // MARK: - the boolean builder (the datatype 4)

    func testTheBooleanBuilderFlipsByBoolValue() {
        let yes = NSPredicate.predicate(
            withModelKey: "isGeoTagged", dataType: 4,
            filterPredicateOperator: 0, caseAndDiacriticSensitive: true,
            criterion: NSNumber(value: true))
        XCTAssertTrue(yes!.evaluate(with: ["isGeoTagged": 1]))
        XCTAssertFalse(yes!.evaluate(with: ["isGeoTagged": 0]))

        let no = NSPredicate.predicate(
            withModelKey: "isGeoTagged", dataType: 4,
            filterPredicateOperator: 0, caseAndDiacriticSensitive: true,
            criterion: NSNumber(value: false))
        XCTAssertTrue(no!.evaluate(with: ["isGeoTagged": 0]),
                      "the false criterion flips the operator to 13")
        XCTAssertFalse(no!.evaluate(with: ["isGeoTagged": 1]))
    }

    func testTheBooleanBuilderNonRespondingCriterionBecomesTheOperatorNumber() {
        let predicate = NSPredicate.predicate(
            withModelKey: "isGeoTagged", dataType: 4,
            filterPredicateOperator: 5, caseAndDiacriticSensitive: true,
            criterion: NSObject())
        XCTAssertTrue(predicate!.evaluate(with: ["isGeoTagged": 1]),
                      "the operator 5 does not equal 12, so the number is 0")
        XCTAssertFalse(predicate!.evaluate(with: ["isGeoTagged": 0]))
    }

    func testTheBooleanBuilderNilCriterionUsesTheHardcodedOperator12() {
        let predicate = NSPredicate.predicate(
            withModelKey: "isGeoTagged", dataType: 4,
            filterPredicateOperator: 5, caseAndDiacriticSensitive: true,
            criterion: nil)
        XCTAssertTrue(predicate!.evaluate(with: [:]),
                      "the nil criterion builds the == nil equality")
        XCTAssertFalse(predicate!.evaluate(with: ["isGeoTagged": 1]))
    }

    // MARK: - the list builder (the datatypes 6 and 7)

    func testTheSubqueryBuilderCountsTheMatches() {
        let predicate = NSPredicate.predicate(
            withModelKey: "content_keywords", dataType: 6,
            filterPredicateOperator: 0, caseAndDiacriticSensitive: true,
            criterion: "cat")
        XCTAssertTrue(predicate!.evaluate(with: ["content_keywords": ["dog", "cat"]]))
        XCTAssertFalse(predicate!.evaluate(with: ["content_keywords": ["dog"]]))
    }

    func testTheNegatedSubqueryOrComposesTheNullFallback() {
        let predicate = NSPredicate.predicate(
            withModelKey: "content_keywords", dataType: 6,
            filterPredicateOperator: 8, caseAndDiacriticSensitive: true,
            criterion: "cat")
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .or,
            "the negated set OR-composes the %K == NULL fallback")
        XCTAssertTrue(predicate!.evaluate(with: ["content_keywords": ["dog"]]),
                      "the count-equals-zero side matches")
        XCTAssertTrue(predicate!.evaluate(with: [:]),
                      "the NULL fallback side matches")
        XCTAssertFalse(predicate!.evaluate(with: ["content_keywords": ["cat"]]))
    }

    func testTheSubqueryLikeEscapesTheWildcards() {
        let predicate = NSPredicate.predicate(
            withModelKey: "content_keywords", dataType: 6,
            filterPredicateOperator: 16, caseAndDiacriticSensitive: true,
            criterion: "a*b")
        XCTAssertTrue(predicate!.evaluate(with: ["content_keywords": ["a*b"]]),
                      "the operator 16 escapes the asterisk before the LIKE")
        XCTAssertFalse(predicate!.evaluate(with: ["content_keywords": ["aXb"]]))
    }

    func testUnknownDatatypesAnswerNil() {
        XCTAssertNil(NSPredicate.predicate(
            withModelKey: "x", dataType: 0,
            filterPredicateOperator: 0, caseAndDiacriticSensitive: true,
            criterion: "y"))
        XCTAssertNil(NSPredicate.predicate(
            withModelKey: "x", dataType: 8,
            filterPredicateOperator: 0, caseAndDiacriticSensitive: true,
            criterion: "y"))
    }

    // MARK: - the null predicates (0x1f5424 / 0x1f52e8)

    func testTheNullPredicateOrComposition() {
        let predicate = NSPredicate.nullPredicate(
            forNULLValue: NSNumber(value: 0), filterPredicateOperator: 0,
            filterKey: ratingKey())
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .or,
            "the operator 0 sits outside the AND mask 0x20032")
        XCTAssertTrue(predicate!.evaluate(with: [:]))
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 0]))
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 3]))
    }

    func testTheNullPredicateAndComposition() {
        let predicate = NSPredicate.nullPredicate(
            forNULLValue: NSNumber(value: 0), filterPredicateOperator: 1,
            filterKey: ratingKey())
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .and,
            "the operator 1 sits inside the AND mask 0x20032")
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 3]))
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 0]))
        XCTAssertFalse(predicate!.evaluate(with: [:]))
    }

    func testTheNullPredicateOperatorAdjustment() {
        let sixteen = NSPredicate.nullPredicate(
            forNULLValue: NSNumber(value: 0), filterPredicateOperator: 16,
            filterKey: ratingKey())
        XCTAssertEqual(
            (sixteen as? NSCompoundPredicate)?.compoundPredicateType, .or,
            "the operator 16 adjusts to the operator 0, outside the mask")
        XCTAssertTrue(sixteen!.evaluate(with: [:]))
        XCTAssertFalse(sixteen!.evaluate(with: ["basic_rating": 3]))

        let seventeen = NSPredicate.nullPredicate(
            forNULLValue: NSNumber(value: 0), filterPredicateOperator: 17,
            filterKey: ratingKey())
        XCTAssertEqual(
            (seventeen as? NSCompoundPredicate)?.compoundPredicateType, .and,
            "the operator 17 adjusts to the operator 1, inside the mask")
        XCTAssertTrue(seventeen!.evaluate(with: ["basic_rating": 3]))
        XCTAssertFalse(seventeen!.evaluate(with: ["basic_rating": 0]))
    }

    func testTheNullEqualityPredicate() {
        let predicate = NSPredicate.nullEqualityPredicate(
            forNULLValue: NSNumber(value: 0), filterKey: ratingKey(),
            filterPredicateOperator: 3, criterion: NSNumber(value: 5))
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .or)
        XCTAssertTrue(predicate!.evaluate(with: [:]),
                      "the operator-0 nil side matches the missing key")
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 4]),
                      "the criterion side carries the <= operator")
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 6]))
    }

    // MARK: - the base predicate (0x7f44c)

    func testTheBasePredicatePlainBuilder() {
        let predicate = makeFilter("basic_rating", 0, 3)?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 3]))
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 4]))
    }

    func testTheBasePredicateNullCriterionGoesTheNullPredicate() {
        let predicate = makeFilter("basic_rating", 0, 0)?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .or,
            "the criterion equal to the null value with a sensitive operator"
                + " answers nullPredicateForNULLValue:")
        XCTAssertTrue(predicate!.evaluate(with: [:]))
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 0]))
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 3]))
    }

    func testTheBasePredicateOperator3NullCriterionGoesTheNullEquality() {
        let predicate = makeFilter("basic_rating", 3, 0)?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: [:]))
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 0]))
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": -1]))
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 6]))
    }

    func testTheBasePredicateOperator4WithCriterionGoesTheNullEquality() {
        let predicate = makeFilter("basic_rating", 4, 2)?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: [:]))
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 1]))
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 3]))
    }

    func testTheBasePredicateComposesTheParent() {
        let parent = makeFilter("basic_rating", 0, 3)
        let child = makeFilter("basic_rating", 2, 3)
        child?.parentFilter = parent
        let predicate = child?.predicate
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .and,
            "a non-nil parent predicate AND-composes")
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 3]))
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 2]),
                       "the parent equality fails")
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 4]),
                       "the child >= fails")
    }

    // MARK: - the Place predicate (0x80e08)

    func testThePlacePredicateEmptyCriterion() {
        let filter = PlaceFilter(filterKey: FilterKeys.defaultKeys()
            .filterKeyForModelKey("imagePlace"))
        filter?.setCriterion("")
        let predicate = filter?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: [:]))
        XCTAssertTrue(predicate!.evaluate(with: ["imagePlace": [] as [String]]))
        XCTAssertTrue(predicate!.evaluate(with: ["imagePlace": ["|||"]]),
                      "an element equal to the bare pipe triple rides the CONTAINS arm")
        XCTAssertFalse(predicate!.evaluate(with: ["imagePlace": ["US"]]))
    }

    func testThePlacePredicateNonEmptyCriterion() {
        let filter = PlaceFilter(filterKey: FilterKeys.defaultKeys()
            .filterKeyForModelKey("imagePlace"))
        filter?.setCriterion("US|CA")
        filter?.setFilterOperator(16)
        let predicate = filter?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: ["imagePlace": ["US|CA"]]))
        XCTAssertFalse(predicate!.evaluate(with: ["imagePlace": ["US"]]))
    }

    // MARK: - the DisplayName predicate (0x809bc)

    func testTheDisplayNamePredicate() {
        let filter = DisplayNameFilter(filterKey: FilterKeys.defaultKeys()
            .filterKeyForModelKey("displayName"))
        filter?.setCriterion("Bob")
        filter?.setFilterOperator(6)
        let predicate = filter?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: ["displayName": "bobby"]),
                      "the builder rides the insensitive flag")
        XCTAssertFalse(predicate!.evaluate(with: ["displayName": "robert"]))

        filter?.criterion = ""
        XCTAssertNil(filter?.predicate,
                     "an empty non-nil criterion answers nil")

        filter?.criterion = nil
        let nullPredicate = filter?.predicate
        XCTAssertNotNil(nullPredicate)
        XCTAssertTrue(nullPredicate!.evaluate(with: [:]),
                      "the nil criterion answers the constant NULL format")
        XCTAssertFalse(nullPredicate!.evaluate(with: ["displayName": "x"]))
    }

    // MARK: - the Keyword predicate (0x813b8)

    func testTheKeywordPredicateNonEmptyCriterion() {
        let filter = KeywordFilter(filterKey: FilterKeys.defaultKeys()
            .filterKeyForModelKey("content_keywords"))
        filter?.setCriterion("Nature|Landscape")
        filter?.setFilterOperator(0)
        let predicate = filter?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(
            with: ["content_keywords": ["Nature|Landscape"]]))
        XCTAssertFalse(predicate!.evaluate(with: ["content_keywords": ["Nature"]]))
    }

    func testTheKeywordPredicateEmptyCriterionOperatorSwitch() {
        let filter = KeywordFilter(filterKey: FilterKeys.defaultKeys()
            .filterKeyForModelKey("content_keywords"))
        filter?.setCriterion(nil)

        filter?.setFilterOperator(0)
        let empty = filter?.predicate
        XCTAssertNotNil(empty)
        XCTAssertTrue(empty!.evaluate(with: [:]))
        XCTAssertTrue(empty!.evaluate(with: ["content_keywords": [] as [String]]))
        XCTAssertTrue(empty!.evaluate(with: ["content_keywords": [""]]),
                      "the single empty-string element rides the CONTAINS '' arm")
        XCTAssertFalse(empty!.evaluate(with: ["content_keywords": ["x"]]))

        filter?.setFilterOperator(1)
        let any = filter?.predicate
        XCTAssertTrue(any!.evaluate(with: ["content_keywords": ["x"]]),
                      "the operator 1 answers the count > 0 format")
        XCTAssertFalse(any!.evaluate(with: [:]))

        filter?.setFilterOperator(3)
        let yes = filter?.predicate
        XCTAssertTrue(yes!.evaluate(with: [:]),
                      "every other operator answers the YES value predicate")
    }

    // MARK: - the Float predicate (0x81c34, the epsilon bounds)

    private func makeFloatFilter(
        _ value: Double, _ filterOperator: Int
    ) -> FloatFilter? {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey("exp_aperture")
        let filter = FloatFilter(filterKey: key)
        filter?.setFilterOperator(filterOperator)
        filter?.setCriterion(NSNumber(value: value))
        return filter
    }

    func testTheFloatPredicateZeroValueRidesTheNullPredicate() {
        let predicate = makeFloatFilter(0, 0)?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .or)
        XCTAssertTrue(predicate!.evaluate(with: [:]))
        XCTAssertTrue(predicate!.evaluate(with: ["exp_aperture": 0]))
        XCTAssertFalse(predicate!.evaluate(with: ["exp_aperture": 3]))
    }

    func testTheFloatPredicateEqualityAndsTheEpsilonRange() {
        let predicate = makeFloatFilter(5.0, 0)?.predicate
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .and,
            "the equality composes the widened pair with AND")
        XCTAssertTrue(predicate!.evaluate(with: ["exp_aperture": 5.0]))
        XCTAssertTrue(predicate!.evaluate(with: ["exp_aperture": 5.04]))
        XCTAssertTrue(predicate!.evaluate(with: ["exp_aperture": 4.96]))
        XCTAssertFalse(predicate!.evaluate(with: ["exp_aperture": 5.06]))
        XCTAssertFalse(predicate!.evaluate(with: ["exp_aperture": 4.94]))
    }

    func testTheFloatPredicateNotEqualOrsTheOuterRange() {
        let predicate = makeFloatFilter(5.0, 1)?.predicate
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .or,
            "the operator 1 composes the widened pair with OR")
        XCTAssertTrue(predicate!.evaluate(with: ["exp_aperture": 4.9]))
        XCTAssertTrue(predicate!.evaluate(with: ["exp_aperture": 5.1]))
        XCTAssertFalse(predicate!.evaluate(with: ["exp_aperture": 5.0]))
    }

    func testTheFloatPredicateUpperBoundOperators() {
        let atMost = makeFloatFilter(5.0, 3)?.predicate
        XCTAssertTrue(atMost!.evaluate(with: ["exp_aperture": 5.04]),
                      "the operator 3 rides the upper bound 5.05")
        XCTAssertFalse(atMost!.evaluate(with: ["exp_aperture": 5.06]))

        let above = makeFloatFilter(5.0, 5)?.predicate
        XCTAssertTrue(above!.evaluate(with: ["exp_aperture": 5.06]),
                     "the operator 5 rides the upper bound 5.05")
        XCTAssertFalse(above!.evaluate(with: ["exp_aperture": 5.0]))
    }

    func testTheFloatPredicateLowerBoundOperators() {
        let atLeast = makeFloatFilter(5.0, 2)?.predicate
        XCTAssertTrue(atLeast!.evaluate(with: ["exp_aperture": 4.96]),
                      "the operator 2 rides the lower bound 4.95")
        XCTAssertFalse(atLeast!.evaluate(with: ["exp_aperture": 4.94]))

        let below = makeFloatFilter(5.0, 4)?.predicate
        XCTAssertTrue(below!.evaluate(with: ["exp_aperture": 4.9]),
                      "the operator 4 rides the lower bound 4.95")
        XCTAssertFalse(below!.evaluate(with: ["exp_aperture": 5.0]))
    }

    // MARK: - the integer probe (0x1f5f98)

    func testTheStringCanBeInterpretedAsInteger() {
        XCTAssertTrue(NSPredicate.stringCanBeInterpretedAsInteger("123"))
        XCTAssertTrue(NSPredicate.stringCanBeInterpretedAsInteger("0"))
        XCTAssertFalse(NSPredicate.stringCanBeInterpretedAsInteger(""),
                       "the empty string holds no character")
        XCTAssertFalse(NSPredicate.stringCanBeInterpretedAsInteger("12a"),
                       "a non-digit character answers NO")
        XCTAssertFalse(NSPredicate.stringCanBeInterpretedAsInteger(" 1"),
                       "the space is a non-digit character")
        XCTAssertFalse(NSPredicate.stringCanBeInterpretedAsInteger("-1"),
                       "the minus sign is a non-digit character")
        XCTAssertFalse(NSPredicate.stringCanBeInterpretedAsInteger(nil))
    }

    // MARK: - the general text search (0x1f5730)

    func testTheGeneralTextPredicateNilAndEmptyAnswerNil() {
        XCTAssertNil(NSPredicate.generalTextPredicate(
            withSearchString: nil, filterPredicateOperator: 6))
        XCTAssertNil(NSPredicate.generalTextPredicate(
            withSearchString: "", filterPredicateOperator: 6))
        XCTAssertNil(NSPredicate.generalTextPredicate(
            withSearchString: "  ", filterPredicateOperator: 6),
            "a string of delimiters yields no words")
    }

    func testTheGeneralTextPredicateOrsEveryStringKey() {
        let predicate = NSPredicate.generalTextPredicate(
            withSearchString: "bob", filterPredicateOperator: 6)
        XCTAssertNotNil(predicate)
        XCTAssertEqual(
            (predicate as? NSCompoundPredicate)?.compoundPredicateType, .or,
            "one flat OR over every per-word predicate")
        XCTAssertTrue(predicate!.evaluate(with: ["displayName": "bobby"]))
        XCTAssertFalse(predicate!.evaluate(with: ["displayName": "robert"]))
    }

    func testTheGeneralTextPredicateRidesTheIntegerArms() {
        let predicate = NSPredicate.generalTextPredicate(
            withSearchString: "3", filterPredicateOperator: 6)
        XCTAssertTrue(predicate!.evaluate(with: ["basic_rating": 3]),
                      "the integer word builds the keyExpression == value arms")
        XCTAssertFalse(predicate!.evaluate(with: ["basic_rating": 4]))
    }

    func testTheGeneralTextPredicateSkipsTheZeroInteger() {
        let predicate = NSPredicate.generalTextPredicate(
            withSearchString: "0", filterPredicateOperator: 6)
        XCTAssertNotNil(predicate,
                        "the string-key arms keep the predicate alive")
        XCTAssertFalse(predicate!.evaluate(with: ["displayName": "x"]),
                       "the integerValue 0 skips the numerical arms")
    }

    func testTheGeneralTextPredicateMatchesTheHierarchyKeys() {
        let predicate = NSPredicate.generalTextPredicate(
            withSearchString: "us", filterPredicateOperator: 6)
        XCTAssertTrue(predicate!.evaluate(with: ["content_keywords": ["us"]]))
    }

    func testTheGeneralTextPredicateQuoteLaw() {
        let predicate = NSPredicate.generalTextPredicate(
            withSearchString: "a\"b c\"", filterPredicateOperator: 6)
        XCTAssertFalse(predicate!.evaluate(with: ["displayName": "a"]),
                       "the token touching the opening quote is discarded")
        XCTAssertTrue(predicate!.evaluate(with: ["displayName": "b c"]),
                      "the quoted phrase stays one word")
    }

    func testTheTextSearchPredicateIsTheFunnel() {
        let filter = TextSearchFilter.textSearchFilter(withSearchString: "bob")
        let predicate = filter?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: ["displayName": "bobby"]))
        XCTAssertFalse(predicate!.evaluate(with: ["displayName": "robert"]))
    }

    // MARK: - the StringList predicate (0x83134)

    func testTheStringListPredicateRidesTheLastObject() {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey("image_scene")
        let filter = StringListFilter(filterKey: key)
        filter?.setFilterOperator(6)
        filter?.setCriterion(["dog", "cat"] as NSArray)
        let predicate = filter?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: ["image_scene": ["cat"]]),
                      "the LAST object drives the SUBQUERY")
        XCTAssertFalse(predicate!.evaluate(with: ["image_scene": ["dog"]]),
                       "the earlier objects do not match")
    }

    func testTheStringListPredicateEmptyLastAnswersTheConstantFormat() {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey("image_scene")
        let filter = StringListFilter(filterKey: key)
        filter?.setCriterion([] as [String])
        let predicate = filter?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: [:]),
                      "the NULL arm matches the missing key")
        XCTAssertTrue(predicate!.evaluate(with: ["image_scene": ""]),
                      "the empty-string arm matches")
        XCTAssertFalse(predicate!.evaluate(with: ["image_scene": "x"]))
    }

    // MARK: - the ImportDuplicate predicate (0x833e0, the block)

    func testTheImportDuplicatePredicateBlockRange() {
        let filter = ImportDuplicateCheckerFilter(filterKey: FilterKeys.defaultKeys()
            .filterKeyForModelKey("importDuplicateCheckState"))
        let predicate = filter?.predicate
        XCTAssertNotNil(predicate)
        XCTAssertTrue(predicate!.evaluate(with: ["importDuplicateCheckState": 1]),
                     "the state 1 sits inside the unsigned range")
        XCTAssertTrue(predicate!.evaluate(with: ["importDuplicateCheckState": 2]),
                     "the state 2 sits inside the unsigned range")
        XCTAssertFalse(predicate!.evaluate(with: ["importDuplicateCheckState": 0]))
        XCTAssertFalse(predicate!.evaluate(with: ["importDuplicateCheckState": 3]))
        XCTAssertFalse(predicate!.evaluate(with: [:]),
                      "a nil value answers NO")
        XCTAssertFalse(predicate!.evaluate(with: "a plain string"),
                       "the non-dictionary object answers NO")
    }
}
