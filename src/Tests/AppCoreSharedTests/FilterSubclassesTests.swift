import XCTest
@testable import AppCoreShared

/// The measured filter subclass surface (milestone 78): the
/// dispatch chain +[Filter(ModelKey) filterClassForFilterKey:]
/// (0x7e304), the 15 filterClassModelKey constants, the four
/// defaultFilterOperator overrides and the RatingFilter star
/// display law (0x81064).
final class FilterSubclassesTests: XCTestCase {

    private func key(_ modelKey: String, datatype: Int = 1) -> FilterKey {
        FilterKey(modelKey: modelKey, datatype: datatype, operators: [2, 4])
    }

    // MARK: - the dispatch (0x7e304)

    func testTheDispatchRoutesTheFifteenModelKeys() {
        // The measured classref order 0x669f28..0x669fa8: each
        // key routes to its class through the
        // isEqualToString: loop.
        let routes: [(String, Filter.Type)] = [
            ("_textSearch", TextSearchFilter.self),
            ("displayName", DisplayNameFilter.self),
            ("imagePlace", PlaceFilter.self),
            ("basic_rating", RatingFilter.self),
            ("color_tag_index", ColorTagFilter.self),
            ("content_keywords", KeywordFilter.self),
            ("exp_aperture", ApertureFilter.self),
            ("exp_shutterspeed", ShutterSpeedFilter.self),
            ("exp_focallength", FocalLengthFilter.self),
            ("exp_dimensions", DimensionsFilter.self),
            ("orientation", OrientationFilter.self),
            ("flashcompensation", FlashCompensationFilter.self),
            ("exposurecompensation", ExposureCompensationFilter.self),
            ("exp_date", DateFilter.self),
        ]
        for (modelKey, expectedClass) in routes {
            let routed = Filter.filterClassForFilterKey(key(modelKey))
            XCTAssertEqual(ObjectIdentifier(routed),
                           ObjectIdentifier(expectedClass),
                           "the model key \(modelKey) routes to \(expectedClass)")
        }

        // ImportDuplicateCheckerFilter carries the constant
        // "importDuplicateCheckState" but is NOT in the measured
        // dispatch array (the 17 classrefs 0x669f28..0x669fa8
        // skip it) - its key never matches the loop and falls to
        // the datatype switch; the import machinery creates it
        // directly.
        XCTAssertEqual(
            ObjectIdentifier(Filter.filterClassForFilterKey(
                key("importDuplicateCheckState", datatype: 1))),
            ObjectIdentifier(Filter.self),
            "the import-duplicate key falls through the loop to the datatype switch")
    }

    func testTheFunnelInstantiatesTheRoutedSubclass() {
        // +filterWithFilterKey: (0x7e6e0) runs the dispatch then
        // the alloc/initWithFilterKey: - the rating key produces
        // a RatingFilter with the default operator seeded.
        let rating = Filter.filter(withFilterKey: key("basic_rating", datatype: 2))
        XCTAssertTrue(rating is RatingFilter)
        XCTAssertEqual(rating?.modelKey, "basic_rating")

        let search = Filter.filter(
            withFilterKey: FilterKey(modelKey: "_textSearch", datatype: 1, operators: [6]))
        XCTAssertTrue(search is TextSearchFilter)
        XCTAssertEqual(search?.filterOperator, 6,
                       "the TextSearchFilter defaultFilterOperator override 0x80834")
    }

    func testTheDatatypeFallbacksAnswerTheMeasuredClasses() {
        // The datatype switch at 0x7e514: 4 -> BoolFilter,
        // 3 -> EnumFilter, 5 -> DateFilter, 6 -> StringListFilter,
        // anything else -> the base Filter.
        XCTAssertEqual(
            ObjectIdentifier(Filter.filterClassForFilterKey(key("unknown", datatype: 4))),
            ObjectIdentifier(BoolFilter.self))
        XCTAssertEqual(
            ObjectIdentifier(Filter.filterClassForFilterKey(key("unknown", datatype: 3))),
            ObjectIdentifier(EnumFilter.self))
        XCTAssertEqual(
            ObjectIdentifier(Filter.filterClassForFilterKey(key("unknown", datatype: 5))),
            ObjectIdentifier(DateFilter.self))
        XCTAssertEqual(
            ObjectIdentifier(Filter.filterClassForFilterKey(key("unknown", datatype: 6))),
            ObjectIdentifier(StringListFilter.self))
        XCTAssertEqual(
            ObjectIdentifier(Filter.filterClassForFilterKey(key("unknown", datatype: 2))),
            ObjectIdentifier(Filter.self))
        XCTAssertEqual(
            ObjectIdentifier(Filter.filterClassForFilterKey(key("unknown", datatype: 0))),
            ObjectIdentifier(Filter.self))
    }

    func testTheModelKeyConstants() {
        // The 15 measured CFString constants.
        XCTAssertEqual(TextSearchFilter.filterClassModelKey(), "_textSearch")
        XCTAssertEqual(DisplayNameFilter.filterClassModelKey(), "displayName")
        XCTAssertEqual(PlaceFilter.filterClassModelKey(), "imagePlace")
        XCTAssertEqual(RatingFilter.filterClassModelKey(), "basic_rating")
        XCTAssertEqual(ColorTagFilter.filterClassModelKey(), "color_tag_index")
        XCTAssertEqual(KeywordFilter.filterClassModelKey(), "content_keywords")
        XCTAssertEqual(ApertureFilter.filterClassModelKey(), "exp_aperture")
        XCTAssertEqual(ShutterSpeedFilter.filterClassModelKey(), "exp_shutterspeed")
        XCTAssertEqual(FocalLengthFilter.filterClassModelKey(), "exp_focallength")
        XCTAssertEqual(ExposureCompensationFilter.filterClassModelKey(),
                       "exposurecompensation")
        XCTAssertEqual(FlashCompensationFilter.filterClassModelKey(),
                       "flashcompensation")
        XCTAssertEqual(OrientationFilter.filterClassModelKey(), "orientation")
        XCTAssertEqual(DimensionsFilter.filterClassModelKey(), "exp_dimensions")
        XCTAssertEqual(DateFilter.filterClassModelKey(), "exp_date")
        XCTAssertEqual(ImportDuplicateCheckerFilter.filterClassModelKey(),
                       "importDuplicateCheckState")
        // The abstract bases answer nil.
        XCTAssertNil(BoolFilter.filterClassModelKey())
        XCTAssertNil(FloatFilter.filterClassModelKey())
        XCTAssertNil(EnumFilter.filterClassModelKey())
        XCTAssertNil(StringListFilter.filterClassModelKey())
    }

    // MARK: - the defaultFilterOperator overrides

    func testTheDefaultFilterOperatorOverrides() {
        func defaultOperator(_ cls: Filter.Type, datatype: Int = 1) -> Int {
            (cls as Filter.Type).init(
                filterKey: FilterKey(modelKey: "x", datatype: datatype, operators: []))!
                .defaultFilterOperator()
        }
        XCTAssertEqual(defaultOperator(TextSearchFilter.self), 6,
                       "the mov w0, #6 at 0x80834")
        XCTAssertEqual(defaultOperator(DisplayNameFilter.self), 6,
                       "the mov w0, #6 at 0x809b4")
        XCTAssertEqual(defaultOperator(KeywordFilter.self), 0,
                       "the mov x0, #0 at 0x813b0")
        XCTAssertEqual(defaultOperator(PlaceFilter.self), 16,
                       "the mov w0, #0x10 at 0x80b98")
    }

    // MARK: - the RatingFilter star display (0x81064)

    func testTheRatingDisplayCriterionAnswersTheStarGlyphs() {
        func ratingDisplay(_ rating: Int) -> String {
            let filter = RatingFilter(
                filterKey: FilterKey(modelKey: "basic_rating", datatype: 2, operators: [4]))!
            filter.setCriterion(NSNumber(value: rating))
            return filter.displayCriterion
        }
        // The measured CFStrings 0x5dc440..0x5dc3c0: the glyph
        // pair "\u{05}&" repeating per star.
        XCTAssertEqual(ratingDisplay(1), "\u{05}")
        XCTAssertEqual(ratingDisplay(2), "\u{05}&")
        XCTAssertEqual(ratingDisplay(3), "\u{05}&\u{05}")
        XCTAssertEqual(ratingDisplay(4), "\u{05}&\u{05}&")
        XCTAssertEqual(ratingDisplay(5), "\u{05}&\u{05}&\u{05}")
        // The out-of-range ratings display the localized "None"
        // (the CFString 0x5d8b40).
        let none = Bundle.main.localizedString(forKey: "None", value: "", table: nil)
        XCTAssertEqual(ratingDisplay(0), none)
        XCTAssertEqual(ratingDisplay(6), none)
        // The nil criterion answers integerValue 0 - the same
        // "None" path.
        let nilCriterion = RatingFilter(
            filterKey: FilterKey(modelKey: "basic_rating", datatype: 2, operators: [4]))!
        XCTAssertEqual(nilCriterion.displayCriterion, none)

        // The star string caches (the +0x28 gate).
        let cached = RatingFilter(
            filterKey: FilterKey(modelKey: "basic_rating", datatype: 2, operators: [4]))!
        cached.setCriterion(NSNumber(value: 3))
        XCTAssertEqual(cached.displayCriterion, "\u{05}&\u{05}")
        cached.setCriterion(NSNumber(value: 3))  // the equal guard keeps the cache
        XCTAssertEqual(cached.displayCriterion, "\u{05}&\u{05}")
        // setCriterion: with a DIFFERENT value clears it (the
        // base law).
        cached.setCriterion(NSNumber(value: 5))
        XCTAssertEqual(cached.displayCriterion, "\u{05}&\u{05}&\u{05}")
    }
}
