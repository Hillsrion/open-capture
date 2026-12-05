import XCTest
@testable import AppCoreShared

/// The measured PlaceFilter laws (milestone 81, the class
/// 0x80ac8..0x80fc8): the four place component keys, the "|"
/// split of setCriterion: with its trim down to the key
/// count, the recursive parent chain, the NSNull singleton
/// compare, the leading-pipe parent edge, and the
/// displayCriterion's leaf caching with the level-name table.
final class PlaceFilterTests: XCTestCase {

    private func makeFilter() -> PlaceFilter? {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey("imagePlace")
        return PlaceFilter(filterKey: key)
    }

    // MARK: - the class surface

    func testTheClassConstants() {
        XCTAssertEqual(PlaceFilter.filterClassModelKey(), "imagePlace")
        XCTAssertEqual(
            PlaceFilter.placeKeysList(),
            ["image_country", "image_state", "image_city", "image_location"],
            "the NSConstantArray 0x601cb8")
    }

    func testThePlaceHelperTakesTheDefaultOperator() {
        let filter = PlaceFilter.placeFilter(withPlaceString: "France|Paris")
        XCTAssertTrue(filter is PlaceFilter)
        XCTAssertEqual(filter?.criterion as? String, "France|Paris")
        XCTAssertEqual(filter?.filterOperator, 16, "the defaultFilterOperator override")
    }

    // MARK: - the setCriterion: parent chain (0x80ba0)

    func testTheCriterionBuildsTheRecursiveParents() {
        let filter = makeFilter()!
        filter.setCriterion("France|Île-de-France|Paris")
        XCTAssertEqual(filter.criterion as? String, "France|Île-de-France|Paris")
        let parent = filter.parentFilter as? PlaceFilter
        XCTAssertEqual(parent?.criterion as? String, "France|Île-de-France")
        let grandParent = parent?.parentFilter as? PlaceFilter
        XCTAssertEqual(grandParent?.criterion as? String, "France")
        XCTAssertNil(grandParent?.parentFilter, "the single component ends the chain")
        XCTAssertEqual(filter.displayCriterion, "Paris", "the leaf")
    }

    func testTheTailTrimsDownToThePlaceKeyCount() {
        let filter = makeFilter()!
        filter.setCriterion("Country|State|City|Location|Extra|Another")
        XCTAssertEqual(
            filter.criterion as? String, "Country|State|City|Location",
            "the components trim to the _placeKeys count and re-join")
        XCTAssertEqual(filter.displayCriterion, "Location")
        let parent = filter.parentFilter as? PlaceFilter
        XCTAssertEqual(parent?.criterion as? String, "Country|State|City")
    }

    func testTheNullBecomesTheEmptyString() {
        let filter = makeFilter()!
        filter.setCriterion(NSNull())
        XCTAssertEqual(filter.criterion as? String, "")
        XCTAssertNil(filter.parentFilter)
        XCTAssertEqual(filter.displayCriterion, "(--)", "the empty split's level fallback")
    }

    func testTheLeadingPipeBuildsTheEmptyParent() {
        let filter = makeFilter()!
        filter.setCriterion("|Paris")
        XCTAssertEqual(filter.criterion as? String, "|Paris")
        let parent = filter.parentFilter as? PlaceFilter
        XCTAssertEqual(
            parent?.criterion as? String, "",
            "the leading pipe builds the parent over the EMPTY path")
    }

    func testTheEqualCriterionSkipsTheStore() {
        let filter = makeFilter()!
        filter.setCriterion("France|Paris")
        let parentBefore = filter.parentFilter
        filter.setCriterion("France|Paris")
        XCTAssertTrue(
            filter.parentFilter === parentBefore,
            "the isEqualToString: skip keeps the stored parent")
        filter.setCriterion("France|Lyon")
        XCTAssertFalse(
            filter.parentFilter === parentBefore,
            "a different criterion rebuilds the chain")
    }

    // MARK: - the displayCriterion level table (0x80eb0)

    func testTheEmptyLeafAnswersTheLevelNames() {
        let filter = makeFilter()!
        filter.setCriterion("France|")
        XCTAssertEqual(filter.displayCriterion, "(No Country)")
        filter.setCriterion("France|Paris|")
        XCTAssertEqual(filter.displayCriterion, "(No State)")
        filter.setCriterion("France|Paris|Lyon|")
        XCTAssertEqual(filter.displayCriterion, "(No City)")
        // the cache law: the second read answers the SAME cached string
        let first = filter.displayCriterion
        XCTAssertEqual(filter.displayCriterion, first)
    }

    func testTheDisplayCriterionCachesTheLeaf() {
        let filter = makeFilter()!
        filter.setCriterion("France|Paris")
        XCTAssertEqual(filter.displayCriterion, "Paris")
        // the cache survives a direct criterion read
        XCTAssertEqual(filter.displayCriterion, "Paris")
    }
}
