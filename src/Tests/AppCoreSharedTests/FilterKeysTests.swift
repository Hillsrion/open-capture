import XCTest
@testable import AppCoreShared

/// The measured FilterKeys registry laws (milestone 80): the
/// singleton (0x8635c), the _setupKeys table (0x8661c - 89
/// entries), the datatype routing of _addKey:forGroups:
/// (0x88300 - the mask 0x7b indexed by datatype MINUS ONE, so
/// the datatypes 1, 2, 4, 5, 6 and 7 route), the group
/// dictionaries, the sorted accessors riding filterKeyCompare,
/// the expression store, the model-key and db-model-key
/// lookups, the +filterWithModelKey: funnels (0x7e734..0x7e910),
/// the creation helpers and the KeywordFilter parent-chain
/// (0x814dc).
final class FilterKeysTests: XCTestCase {

    // MARK: - the singleton (0x8635c)

    func testTheSingletonIsOneInstance() {
        XCTAssertTrue(
            FilterKeys.defaultKeys() === FilterKeys.defaultKeys(),
            "the +0x68dc80 global slot - two sends answer the same object")
    }

    // MARK: - the _setupKeys table (0x8661c)

    func testTheTableCarriesThe89MeasuredEntries() {
        XCTAssertEqual(
            FilterKeys.defaultKeys().allKeys.count, 89,
            "the measured _setupKeys table - 89 keys appended")
    }

    func testAllKeysIsSortedByFilterKeyCompare() {
        let keys = FilterKeys.defaultKeys().allKeys
        for pair in zip(keys, keys.dropFirst()) {
            let ordering = pair.0.displayValue
                .localizedStandardCompare(pair.1.displayValue)
            XCTAssertTrue(
                ordering == .orderedAscending || ordering == .orderedSame,
                "the sortedArrayUsingSelector:filterKeyCompare: law")
        }
    }

    func testTheStoredKeysAnswerThroughTheModelKeyDictionary() {
        let registry = FilterKeys.defaultKeys()
        let rating = registry.filterKeyForModelKey("basic_rating")
        XCTAssertEqual(rating?.datatype, 2, "the measured basic_rating entry")
        XCTAssertTrue(
            registry.allKeys.contains { $0 === rating },
            "filterKeyForModelKey answers the STORED key (the +0x58 dictionary)")
        XCTAssertNil(
            registry.filterKeyForModelKey("no_such_key"),
            "an unregistered model key answers nil")
    }

    // MARK: - the custom operator tables (the _setupKeys constants)

    func testColorTagIndexCarriesTheCustomOperators() {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey("color_tag_index")!
        XCTAssertEqual(key.datatype, 2, "the measured entry")
        XCTAssertEqual(Set(key.operators), [0, 1], "the two-entry table")
        XCTAssertEqual(key.displayValueForOperator(0), "is")
        XCTAssertEqual(key.displayValueForOperator(1), "is not")
    }

    func testContentKeywordsCarriesTheCustomOperators() {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey("content_keywords")!
        XCTAssertEqual(key.datatype, 7, "the measured entry")
        XCTAssertEqual(Set(key.operators), [0, 1, 6, 8])
        XCTAssertEqual(key.displayValueForOperator(0), "equals")
        XCTAssertEqual(key.displayValueForOperator(1), "is not equal to")
        XCTAssertEqual(key.displayValueForOperator(6), "contains")
        XCTAssertEqual(key.displayValueForOperator(8), "does not contain")
    }

    func testShutterSpeedCarriesTheCustomOperators() {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey("exp_shutterspeed")!
        XCTAssertEqual(Set(key.operators), [0, 2, 3, 4, 5])
        XCTAssertEqual(key.displayValueForOperator(0), "is")
        XCTAssertEqual(key.displayValueForOperator(4), "is faster than")
        XCTAssertEqual(key.displayValueForOperator(3), "is faster than or equal to")
        XCTAssertEqual(key.displayValueForOperator(5), "is slower than")
        XCTAssertEqual(key.displayValueForOperator(2), "is slower than or equal to")
    }

    func testApertureCarriesTheCustomOperators() {
        let key = FilterKeys.defaultKeys().filterKeyForModelKey("exp_aperture")!
        XCTAssertEqual(Set(key.operators), [0, 2, 3, 4, 5])
        XCTAssertEqual(key.displayValueForOperator(0), "is")
        XCTAssertEqual(key.displayValueForOperator(4), "is wider than")
        XCTAssertEqual(key.displayValueForOperator(3), "is wider than or equal to")
        XCTAssertEqual(key.displayValueForOperator(5), "is narrower than")
        XCTAssertEqual(key.displayValueForOperator(2), "is narrower than or equal to")
    }

    func testTheStandardTableKeysCarryTheDatatypeTable() {
        // The nil-operator entries answer the standard table for
        // their datatype: iso (dt2) carries the numerical set.
        let iso = FilterKeys.defaultKeys().filterKeyForModelKey("iso")!
        XCTAssertEqual(iso.datatype, 2)
        XCTAssertEqual(Set(iso.operators), [0, 1, 2, 3, 4, 5, 12, 13])
    }

    // MARK: - the group dictionaries (+0x10 / +0x18)

    func testTheSearchCriteriaGroupCarriesTheMeasuredMembers() {
        let registry = FilterKeys.defaultKeys()
        XCTAssertTrue(
            (registry.modelKeysInGroup("kFilterKeysGroup_SearchCriteria") ?? []).contains("_textSearch"),
            "the _textSearch entry registers under the search criteria group")
        let keys = registry.keysInGroup("kFilterKeysGroup_SearchCriteria")
        XCTAssertEqual(
            Set(keys?.map(\.modelKey) ?? []),
            Set(registry.modelKeysInGroup("kFilterKeysGroup_SearchCriteria") ?? []),
            "the +0x10 and +0x18 dictionaries agree")
        XCTAssertNil(
            registry.modelKeysInGroup("no_such_group"),
            "an unregistered group answers nothing")
    }

    // MARK: - the datatype routing (0x88300, indexed by datatype - 1)

    func testTheTypedArraysCarryTheRoutedDatatypes() {
        let registry = FilterKeys.defaultKeys()
        XCTAssertEqual(registry.stringKeys.count, 47, "the datatype 1 keys")
        XCTAssertEqual(registry.numericalKeys.count, 15, "the datatype 2 keys")
        XCTAssertEqual(registry.booleanKeys.count, 9, "the datatype 4 keys")
        XCTAssertEqual(registry.dateKeys.count, 4, "the datatype 5 keys")
        XCTAssertEqual(registry.listKeys.count, 4, "the datatype 6 keys")
        XCTAssertEqual(registry.hierarchyKeys.count, 2, "the datatype 7 keys")
    }

    func testTheRoutingFollowsTheJumpTable() {
        let registry = FilterKeys.defaultKeys()
        // dt1 -> stringKeys, dt2 -> numericalKeys, dt4 ->
        // booleanKeys, dt5 -> dateKeys, dt6 -> listKeys, dt7 ->
        // hierarchyKeys.
        XCTAssertTrue(registry.stringKeys.contains { $0.modelKey == "_textSearch" })
        XCTAssertTrue(registry.numericalKeys.contains { $0.modelKey == "basic_rating" })
        XCTAssertTrue(registry.booleanKeys.contains { $0.modelKey == "isTrashed" })
        XCTAssertTrue(registry.dateKeys.contains { $0.modelKey == "exp_date" })
        XCTAssertTrue(registry.listKeys.contains { $0.modelKey == "getty_personality" })
        XCTAssertTrue(registry.hierarchyKeys.contains { $0.modelKey == "imagePlace" })
        // The datatype 3 keys do NOT route (the mask 0x7b's bit
        // for the index 2 is clear).
        let enumKeys = registry.allKeys.filter { $0.datatype == 3 }
        XCTAssertFalse(enumKeys.isEmpty, "the table carries the enum keys")
        for key in enumKeys {
            let routed = registry.stringKeys.contains { $0 === key }
                || registry.numericalKeys.contains { $0 === key }
                || registry.booleanKeys.contains { $0 === key }
                || registry.dateKeys.contains { $0 === key }
                || registry.listKeys.contains { $0 === key }
                || registry.hierarchyKeys.contains { $0 === key }
            XCTAssertFalse(
                routed, "the \(key.modelKey) enum key stays unrouted")
        }
    }

    // MARK: - the expression store (+0x50)

    func testTheExpressionStoreAnswersTheKeyPath() {
        let registry = FilterKeys.defaultKeys()
        let expression = registry.expressionForKey("basic_rating")
        XCTAssertEqual(
            expression?.keyPath, "basic_rating",
            "the NSExpression expressionForKeyPath: store")
        XCTAssertEqual(expression?.keyPath, "basic_rating")
        XCTAssertNil(registry.expressionForKey("no_such_key"))
    }

    // MARK: - the db model key mapping (0x886a0)

    func testTheDBModelKeyLookupMapsTheOverrides() {
        let registry = FilterKeys.defaultKeys()
        XCTAssertEqual(
            registry.filterKeyForDBModelKey("exp_exposurecompensation")?.modelKey,
            "exposurecompensation",
            "the reverse of the 0x604b60 constant dictionary")
        XCTAssertEqual(
            registry.filterKeyForDBModelKey("exp_flashcompensation")?.modelKey,
            "flashcompensation")
        XCTAssertEqual(
            registry.filterKeyForDBModelKey("basic_rating")?.modelKey,
            "basic_rating",
            "an unmapped db key falls to the model key funnel")
    }

    // MARK: - the +filterWithModelKey: funnels (0x7e734..0x7e910)

    func testTheModelKeyFunnelDispatchesTheRegistryKey() {
        let filter = Filter.filter(withModelKey: "basic_rating")
        XCTAssertTrue(filter is RatingFilter, "the dispatch loop's model-key match")
        XCTAssertEqual(filter?.filterKey?.modelKey, "basic_rating")
        // The base defaultFilterOperator law (0x7ef0c): the
        // FIRST entry of the key's operators - the unordered
        // dictionary keys, so the value is any one of the set.
        XCTAssertNotNil(filter?.filterKey)
        if let operators = filter?.filterKey?.operators {
            XCTAssertTrue(operators.contains(filter!.filterOperator))
        }
    }

    func testTheModelKeyFunnelTakesTheClassDefaultOperator() {
        let filter = Filter.filter(withModelKey: "_textSearch")
        XCTAssertTrue(filter is TextSearchFilter)
        XCTAssertEqual(
            filter?.filterOperator, 6, "the TextSearchFilter defaultFilterOperator override")
    }

    func testTheModelKeyFunnelAnswersNilForUnknownKeys() {
        XCTAssertNil(Filter.filter(withModelKey: "no_such_key"))
    }

    func testTheCriterionFunnelsStoreAfterTheDispatch() {
        let filter = Filter.filter(withModelKey: "basic_rating", criterion: 3)
        XCTAssertEqual((filter?.criterion as? NSNumber)?.intValue, 3)
        let withOperator = Filter.filter(
            withModelKey: "basic_rating", filterOperator: 2, criterion: 3)
        XCTAssertEqual(withOperator?.filterOperator, 2)
        XCTAssertEqual((withOperator?.criterion as? NSNumber)?.intValue, 3)
        let serialized = Filter.filter(
            withModelKey: "basic_rating", filterOperator: 1, serializedCriterion: "3")
        XCTAssertEqual(serialized?.serializedCriterion, "3")
        XCTAssertEqual(serialized?.filterOperator, 1)
    }

    // MARK: - the creation helpers

    func testTheTextSearchHelpers() {
        let filter = TextSearchFilter.textSearchFilter(withSearchString: "dog")
        XCTAssertEqual(filter?.filterOperator, 6, "the measured funnel operator")
        XCTAssertEqual(filter?.criterion as? String, "dog")
        let serialized = TextSearchFilter.textSearchFilter(
            withSerializedSearchString: "dog")
        XCTAssertEqual(serialized?.filterOperator, 6)
        XCTAssertEqual(serialized?.serializedCriterion, "dog")
    }

    func testTheRatingAndColorTagHelpers() {
        let rating = RatingFilter.ratingFilter(withRating: 3, operator: 0)
        XCTAssertEqual((rating?.criterion as? NSNumber)?.intValue, 3)
        XCTAssertEqual(rating?.filterOperator, 0)
        XCTAssertTrue(rating is RatingFilter)
        let tag = ColorTagFilter.colorTagFilter(withTag: 5, operator: 1)
        XCTAssertEqual((tag?.criterion as? NSNumber)?.intValue, 5)
        XCTAssertEqual(tag?.filterOperator, 1)
    }

    func testThePlaceHelperTakesTheDefaultOperator() {
        let place = PlaceFilter.placeFilter(withPlaceString: "Paris")
        XCTAssertEqual(place?.criterion as? String, "Paris")
        XCTAssertEqual(place?.filterOperator, 16, "the Place defaultFilterOperator override")
    }

    // MARK: - the KeywordFilter parent-chain (0x814dc)

    func testTheKeywordChainBuildsTheRecursiveParents() {
        let keyword = KeywordFilter.keywordFilter(withKeywordFullName: "A|B|Leaf")
        XCTAssertEqual(keyword?.criterion as? String, "A|B|Leaf")
        XCTAssertEqual(keyword?.displayCriterion, "Leaf", "the last component")
        let parent = keyword?.parentFilter as? KeywordFilter
        XCTAssertEqual(parent?.criterion as? String, "A|B")
        XCTAssertEqual(parent?.displayCriterion, "B")
        let grandParent = parent?.parentFilter as? KeywordFilter
        XCTAssertEqual(grandParent?.criterion as? String, "A")
        XCTAssertNil(grandParent?.parentFilter, "the single-component chain ends")
    }

    func testTheKeywordChainWithoutParents() {
        let keyword = KeywordFilter.keywordFilter(withKeywordFullName: "Leaf")
        XCTAssertNil(keyword?.parentFilter)
        XCTAssertEqual(keyword?.displayCriterion, "Leaf")
    }

    func testTheKeywordCriterionNilAndNullBecomeTheEmptyString() {
        let keyword = KeywordFilter.keywordFilter(withKeywordFullName: "A|Leaf")
        keyword?.setCriterion(nil)
        XCTAssertEqual(keyword?.criterion as? String, "")
        XCTAssertNil(keyword?.parentFilter, "the empty chain has no parent")
        XCTAssertEqual(keyword?.displayCriterion, "")
        keyword?.setCriterion(NSNull())
        XCTAssertEqual(keyword?.criterion as? String, "")
    }

    func testTheKeywordCriterionEqualSkipKeepsTheParents() {
        let keyword = KeywordFilter.keywordFilter(withKeywordFullName: "A|B|Leaf")
        let parentBefore = keyword?.parentFilter
        keyword?.setCriterion("A|B|Leaf")
        XCTAssertTrue(
            keyword?.parentFilter === parentBefore,
            "the isEqualToString: skip keeps the stored parent")
        keyword?.setCriterion("X|Y")
        XCTAssertFalse(
            keyword?.parentFilter === parentBefore,
            "a different criterion rebuilds the chain")
        XCTAssertEqual(keyword?.criterion as? String, "X|Y")
        XCTAssertEqual(keyword?.displayCriterion, "Y")
        XCTAssertEqual((keyword?.parentFilter?.criterion as? String), "X")
    }
}
