import XCTest
@testable import AppCoreShared

/// The measured Filter base class laws (milestone 77:
/// 0x7e2fc..0x7f8e0): the nil-key initializer, the hash combine
/// with its cache, the five-gate isEqual:, the self-copy, the
/// "predicate" KVO pairs of the two setters, the serializer
/// pair, the null-value tables and the creation funnel.
final class FilterTests: XCTestCase {

    private func key(
        _ modelKey: String, datatype: Int = 1, operators: [Int] = [2, 4]
    ) -> FilterKey {
        FilterKey(modelKey: modelKey, datatype: datatype, operators: operators)
    }

    // MARK: - initWithFilterKey: (0x7e988)

    func testNilKeyAnswersNil() {
        XCTAssertNil(Filter(filterKey: nil),
                     "the cbz at 0x7e9b0 answers nil for a nil key")
        XCTAssertNil(Filter.filter(withFilterKey: nil),
                     "the funnel inherits the nil-key law")
    }

    func testTheInitializerStoresTheMeasuredDefaults() {
        let filter = Filter(filterKey: key("basic_rating", datatype: 2, operators: [4]))!
        XCTAssertEqual(filter.modelKey, "basic_rating",
                       "the +0x8 store read back through -modelKey (0x7ea60)")
        XCTAssertEqual(filter.filterOperator, 4,
                       "the +0x10 store from [self defaultFilterOperator]")
        XCTAssertNil(filter.criterion, "the criterion starts untouched")
        XCTAssertFalse(filter.active, "the +0x30 byte starts 0")
        XCTAssertNil(filter.parentFilter, "the +0x38 parent starts nil")
    }

    // MARK: - hash (0x7eaa4)

    func testHashCombinesTheMeasuredLaw() {
        let ratingKey = key("basic_rating", datatype: 2, operators: [4])
        let criterion = NSNumber(value: 3)
        let filter = Filter(filterKey: ratingKey)!
        filter.setCriterion(criterion)

        // The measured combine: the key hash, 31*h + criterion
        // hash, 31*h + parent hash (nil contributes 0), 31*h +
        // the raw operator, then the salt 0xe10781.
        var expected = ratingKey.hash
        expected = expected &* 31 &+ criterion.hash
        expected = expected &* 31 &+ 0
        expected = expected &* 31 &+ 4
        expected = expected &+ 0xe10781
        XCTAssertEqual(filter.hash, expected,
                       "the 31-multiplier combine with the salt 0xe10781")
    }

    func testHashCachesUntilASetterInvalidates() {
        let filter = Filter(filterKey: key("iso", datatype: 2, operators: [4]))!
        filter.setCriterion(NSNumber(value: 100))
        let firstHash = filter.hash

        // The cache answers even when the storage shifts behind
        // the measured setters' backs.
        filter.criterion = NSNumber(value: 999)
        XCTAssertEqual(filter.hash, firstHash,
                       "the +0x20 cache (not -1) answers the repeat read")

        // setCriterion: (0x7f008) resets the cache to -1 - the
        // equal-criterion guard SKIPS (the 999 equals the
        // current 999), a different value recombines.
        filter.setCriterion(NSNumber(value: 999))
        XCTAssertEqual(filter.hash, firstHash,
                       "the equal-criterion guard leaves the cache")
        filter.setCriterion(NSNumber(value: 1000))
        let secondHash = filter.hash
        XCTAssertNotEqual(secondHash, firstHash,
                          "the hash-cache reset recombines")
    }

    // MARK: - isEqual: (0x7eb64)

    /// The real registry shares its key objects (the
    /// [FilterKeys defaultKeys] singletons), and the real
    /// FilterKey carries NO hash override (the NSObject pointer
    /// hash) - the hash pre-check of isEqual: only passes for
    /// the SAME key object. The twins therefore share one key,
    /// as the registry-fed filters do.
    private let twinKey = FilterKey(modelKey: "basic_rating", datatype: 2, operators: [4])

    private func twin() -> Filter {
        let filter = Filter(filterKey: twinKey)!
        filter.setCriterion(NSNumber(value: 3))
        return filter
    }

    func testIsEqualWalksTheFiveGates() {
        let one = twin()
        let two = twin()
        XCTAssertTrue(one.isEqual(two), "the five gates hold for twins")

        // Gate (2): a different filter key fails.
        let otherKey = Filter(filterKey: key("iso", datatype: 2, operators: [4]))!
        otherKey.setCriterion(NSNumber(value: 3))
        XCTAssertFalse(one.isEqual(otherKey),
                       "the filterKey gate rejects a different key")

        // Gate (3): a different criterion fails; the both-nil
        // criteria skip the check and stay equal.
        let differentCriterion = twin()
        differentCriterion.setCriterion(NSNumber(value: 4))
        XCTAssertFalse(one.isEqual(differentCriterion),
                       "the criterion gate rejects a different criterion")
        XCTAssertTrue(
            Filter(filterKey: one.filterKey)!.isEqual(Filter(filterKey: one.filterKey)!),
            "a nil-versus-nil criterion pair is equal (the skipped check)")

        // One-sided nil criterion: the nil receiver's isEqual:
        // answers NO.
        let nilCriterion = twin()
        nilCriterion.setCriterion(nil)
        XCTAssertFalse(one.isEqual(nilCriterion),
                       "a nil criterion against a non-nil one is unequal")

        // Gate (4): the raw operator compare.
        let differentOperator = twin()
        differentOperator.setFilterOperator(8)
        XCTAssertFalse(one.isEqual(differentOperator),
                       "the operator gate rejects a different operator")

        // Gate (5): the parent compare - both nil stay equal, a
        // one-sided parent fails, a shared parent passes.
        let withParent = twin()
        withParent.parentFilter = twin()
        XCTAssertFalse(one.isEqual(withParent),
                       "a one-sided parent fails the parent gate")
        let parentA = twin()
        parentA.parentFilter = withParent
        let parentB = twin()
        parentB.parentFilter = withParent
        XCTAssertTrue(parentA.isEqual(parentB),
                      "the shared parent passes the parent gate")
    }

    func testIsEqualPreChecksTheHash() {
        let one = twin()
        let two = twin()
        XCTAssertEqual(one.hash, two.hash)
        XCTAssertTrue(one.isEqual(two))
        // A hash mismatch short-circuits the rest of the gates -
        // the criterion gate below would also fail, so drive the
        // pre-check with a filter whose key differs (a different
        // key hash).
        let foreign = Filter(filterKey: key("iso", datatype: 2, operators: [4]))!
        foreign.setCriterion(NSNumber(value: 3))
        XCTAssertFalse(foreign.isEqual(one),
                       "the hash pre-check rejects the foreign key")
    }

    // MARK: - copyWithZone: (0x7ea5c)

    func testCopyAnswersTheReceiver() {
        let filter = twin()
        let theCopy = filter.copy() as? Filter
        XCTAssertTrue(theCopy === filter,
                     "the single tail branch to _objc_retain answers self")
    }

    // MARK: - the "predicate" KVO pairs

    func testTheSettersBracketWithThePredicateKVOKey() {
        final class RecordingFilter: Filter {
            var predicateEvents: [String] = []
            override func willChangeValue(forKey key: String) {
                predicateEvents.append("will:" + key)
                super.willChangeValue(forKey: key)
            }
            override func didChangeValue(forKey key: String) {
                predicateEvents.append("did:" + key)
                super.didChangeValue(forKey: key)
            }
        }

        // setFilterOperator: (0x7eeb0) - the equal-operator guard
        // returns before the pair.
        let operatorFilter =
            RecordingFilter(filterKey: key("iso", datatype: 2, operators: [4]))!
        XCTAssertEqual(operatorFilter.filterOperator, 4)
        operatorFilter.setFilterOperator(4)
        XCTAssertTrue(operatorFilter.predicateEvents.isEmpty,
                      "the equal-operator guard skips the KVO pair")
        operatorFilter.setFilterOperator(8)
        XCTAssertEqual(operatorFilter.predicateEvents,
                       ["will:predicate", "did:predicate"],
                       "the pair brackets the store and the hash reset")

        // setCriterion: (0x7f008) - the equal-criterion guard
        // returns before the pair; the NSNull swap runs inside it.
        let criterionFilter =
            RecordingFilter(filterKey: key("basic_rating", datatype: 2, operators: [4]))!
        criterionFilter.predicateEvents.removeAll()
        criterionFilter.setCriterion(NSNumber(value: 5))
        XCTAssertEqual(criterionFilter.predicateEvents,
                       ["will:predicate", "did:predicate"])
        criterionFilter.predicateEvents.removeAll()
        criterionFilter.setCriterion(NSNumber(value: 5))
        XCTAssertTrue(criterionFilter.predicateEvents.isEmpty,
                      "the equal-criterion guard skips the KVO pair")
        criterionFilter.predicateEvents.removeAll()
        criterionFilter.setCriterion(NSNull())
        XCTAssertEqual(criterionFilter.predicateEvents,
                       ["will:predicate", "did:predicate"],
                       "the NSNull argument runs the pair")
        XCTAssertNil(criterionFilter.criterion,
                     "the real convertValue: maps NSNull to nil (0x851d8) before the swap branch")
    }

    // MARK: - defaultFilterOperator (0x7ef0c)

    func testDefaultFilterOperator() {
        // An empty operator list answers 0 (the cbz at 0x7ef50).
        XCTAssertEqual(
            Filter(filterKey: key("x", datatype: 2, operators: []))!.filterOperator,
            0)

        // A single entry answers itself (the allKeys array of
        // the real -operators 0x84f2c is unordered, so only the
        // singleton case pins the first entry).
        XCTAssertEqual(
            Filter(filterKey: key("x", datatype: 2, operators: [7]))!.filterOperator,
            7)

        // Datatype 1 prefers 16 when the list contains it.
        XCTAssertEqual(
            Filter(filterKey: key("x", datatype: 1, operators: [4, 16]))!.filterOperator,
            16)
        let twoOpDefault =
            Filter(filterKey: key("x", datatype: 2, operators: [4, 16]))!.filterOperator
        XCTAssertTrue([4, 16].contains(twoOpDefault),
                      "outside datatype 1 the default rides the unordered allKeys")
        XCTAssertEqual(
            Filter(filterKey: key("x", datatype: 1, operators: [4]))!.filterOperator,
            4,
            "datatype 1 without a 16 falls to the first entry")
    }

    // MARK: - setCriterion: (0x7f008)

    func testSetCriterionRunsTheMeasuredConvertValue() {
        // The real convertValue: (0x85174) maps nil, NSNull, the
        // empty string and the "--" marker to nil - the NSNull
        // swap branch of setCriterion: stays unreachable
        // through the real key.
        let rating = Filter(filterKey: key("basic_rating", datatype: 2, operators: [4]))!
        rating.setCriterion(NSNull())
        XCTAssertNil(rating.criterion)
        rating.setCriterion("--")
        XCTAssertNil(rating.criterion, "the -- display marker converts to nil")
        rating.setCriterion("")
        XCTAssertNil(rating.criterion, "the empty string converts to nil")

        // The swap branch itself fires only when a filter key's
        // convertValue answers NSNull - a test key stands in for
        // the unported per-key conversion tail.
        final class NSNullConvertingKey: FilterKey {
            override func convertValue(_ value: Any?) -> Any? {
                NSNull()
            }
        }
        let swapping = Filter(
            filterKey: NSNullConvertingKey(
                modelKey: "basic_rating", datatype: 2, operators: nil))!
        swapping.setCriterion("anything")
        XCTAssertEqual((swapping.criterion as? NSNumber)?.int32Value, 0,
                       "the class null value for basic_rating is the integer zero")

        // A plain value passes through the datatype-2 branch.
        rating.setCriterion(NSNumber(value: 2))
        XCTAssertEqual((rating.criterion as? NSNumber)?.int32Value, 2)
    }

    // MARK: - serializedCriterion (0x7f150)

    func testSerializedCriterion() {
        let filter = Filter(filterKey: key("x", datatype: 1, operators: [2]))!

        // A nil criterion answers the empty CFString 0x5d23a0.
        XCTAssertEqual(filter.serializedCriterion, "")

        // A string criterion answers itself.
        filter.setCriterion("hello")
        XCTAssertEqual(filter.serializedCriterion, "hello")

        // A number criterion answers its stringValue.
        filter.setCriterion(NSNumber(value: 2.5))
        XCTAssertEqual(filter.serializedCriterion, "2.5")

        // Any other object answers its description.
        filter.setCriterion([1, 2])
        XCTAssertEqual(filter.serializedCriterion, "(\n    1,\n    2\n)")
    }

    // MARK: - displayCriterion (0x7f22c)

    func testDisplayCriterion() {
        let filter = Filter(filterKey: key("basic_rating", datatype: 2, operators: [4]))!

        // A criterion equal to the class null value takes the
        // "--" localization path (the mainBundle send with the
        // CFString 0x5d4620, value @"", table nil).
        filter.setCriterion(NSNumber(value: 0))
        let expectedNull = Bundle.main.localizedString(forKey: "--", value: "", table: nil)
        XCTAssertEqual(filter.displayCriterion, expectedNull,
                       "the null criterion displays the localized --")

        // A non-null criterion caches the serialized criterion.
        filter.setCriterion(NSNumber(value: 3))
        XCTAssertEqual(filter.displayCriterion, "3")

        // The cache answers the repeat read even after the
        // storage shifts behind the setters' backs.
        filter.criterion = NSNumber(value: 4)
        XCTAssertEqual(filter.displayCriterion, "3",
                       "the +0x28 cache answers the repeat read")

        // setCriterion: clears the display cache - a DIFFERENT
        // value must flow through (the equal-criterion guard
        // would skip and leave the stale cache).
        filter.setCriterion(NSNumber(value: 5))
        XCTAssertEqual(filter.displayCriterion, "5")
    }

    // MARK: - setSerializedCriterion: (0x7f358)

    func testSetSerializedCriterionFollowsTheDatatypeBitmask() {
        // Datatype 0 clears the criterion.
        let clearing = Filter(filterKey: key("x", datatype: 0, operators: [4]))!
        clearing.setSerializedCriterion("5")
        XCTAssertNil(clearing.criterion)

        // Datatypes 1, 5, 6, 7 (the bitmask 0xe2) store raw.
        for datatype in [1, 5, 6, 7] {
            let raw = Filter(filterKey: key("x", datatype: datatype, operators: [4]))!
            raw.setSerializedCriterion("raw value")
            XCTAssertEqual(raw.criterion as? String, "raw value")
        }

        // Datatypes 2, 3 (the bitmask 0xc) store the float.
        for datatype in [2, 3] {
            let floating = Filter(filterKey: key("x", datatype: datatype, operators: [4]))!
            floating.setSerializedCriterion("2.5")
            XCTAssertEqual((floating.criterion as? NSNumber)?.floatValue, 2.5)
        }

        // Datatype 4 stores the bool.
        let boolean = Filter(filterKey: key("x", datatype: 4, operators: [4]))!
        boolean.setSerializedCriterion("1")
        XCTAssertEqual((boolean.criterion as? NSNumber)?.boolValue, true)
        boolean.setSerializedCriterion("0")
        XCTAssertEqual((boolean.criterion as? NSNumber)?.boolValue, false)

        // A datatype above 7 drops the value.
        let dropping = Filter(filterKey: key("x", datatype: 9, operators: [4]))!
        dropping.setSerializedCriterion("ignored")
        XCTAssertNil(dropping.criterion)
    }

    // MARK: - +nullValueForFilterKey: (0x7e614)

    func testNullValueForFilterKey() {
        // The four dictionary keys (0x604b38) answer the integer
        // zero object (0x602ea0).
        for modelKey in ["basic_rating", "color_tag_index", "exp_shutterspeed", "iso"] {
            let value = Filter.nullValueForFilterKey(
                FilterKey(modelKey: modelKey, datatype: 2, operators: [4]))
            XCTAssertEqual((value as? NSNumber)?.int32Value, 0,
                           "the \(modelKey) override")
        }

        // The datatype jump table 0x5bb538.
        XCTAssertEqual(
            Filter.nullValueForFilterKey(FilterKey(modelKey: "x", datatype: 1, operators: []))
                as? String, "",
            "datatype 1 answers the empty string 0x5d23a0")
        XCTAssertEqual(
            (Filter.nullValueForFilterKey(FilterKey(modelKey: "x", datatype: 2, operators: []))
                as? NSNumber)?.int32Value, 0,
            "datatype 2 answers the integer zero 0x602ea0")
        XCTAssertEqual(
            (Filter.nullValueForFilterKey(FilterKey(modelKey: "x", datatype: 3, operators: []))
                as? NSNumber)?.int32Value, 2_147_483_647,
            "datatype 3 answers INT32_MAX (0x602eb8)")
        XCTAssertEqual(
            (Filter.nullValueForFilterKey(FilterKey(modelKey: "x", datatype: 4, operators: []))
                as? NSNumber)?.boolValue, false,
            "datatype 4 answers the kCFBooleanFalse")
        XCTAssertNil(
            Filter.nullValueForFilterKey(FilterKey(modelKey: "x", datatype: 5, operators: [])),
            "datatype 5 answers nil")
        XCTAssertEqual(
            (Filter.nullValueForFilterKey(FilterKey(modelKey: "x", datatype: 6, operators: []))
                as? [Any])?.count, 0,
            "datatype 6 answers the empty array singleton")
        XCTAssertNil(
            Filter.nullValueForFilterKey(FilterKey(modelKey: "x", datatype: 0, operators: [])),
            "an out-of-table datatype answers nil")
        XCTAssertNil(Filter.nullValueForFilterKey(nil),
                     "a nil key answers nil through the msgSend-to-nil")
    }

    // MARK: - compareFilter: (0x7f748)

    func testCompareFilter() {
        let one = Filter(filterKey: key("x", datatype: 2, operators: [4]))!
        let two = Filter(filterKey: key("x", datatype: 2, operators: [4]))!

        // A nil receiver criterion orders first.
        XCTAssertEqual(one.compareFilter(two), -1)

        // A nil argument criterion orders last.
        one.setCriterion(NSNumber(value: 3))
        XCTAssertEqual(one.compareFilter(two), 1)

        // The localizedStandardCompare path for strings.
        one.setCriterion("b")
        two.setCriterion("a")
        XCTAssertEqual(one.compareFilter(two), 1)
        XCTAssertEqual(two.compareFilter(one), -1)
        two.setCriterion("b")
        XCTAssertEqual(one.compareFilter(two), 0)

        // The compare path for numbers.
        one.setCriterion(NSNumber(value: 5))
        two.setCriterion(NSNumber(value: 9))
        XCTAssertEqual(one.compareFilter(two), -1)
        XCTAssertEqual(two.compareFilter(one), 1)
    }

    // MARK: - the funnel (0x7e6e0)

    func testFilterWithFilterKeyFunnel() {
        let filterKey = key("iso", datatype: 2, operators: [4])
        let filter = Filter.filter(withFilterKey: filterKey)
        XCTAssertEqual(filter?.modelKey, "iso")
        XCTAssertEqual(filter?.filterOperator, 4,
                       "the funnel's alloc/initWithFilterKey: runs the measured initializer")
        XCTAssertNil(Filter.filter(withFilterKey: nil))
    }

    // MARK: - description (0x7edb4)

    func testDescriptionCarriesTheMeasuredFormat() {
        let filter = Filter(filterKey: key("iso", datatype: 2, operators: [4]))!
        filter.setCriterion(NSNumber(value: 2))
        let text = filter.description
        XCTAssertTrue(text.hasPrefix("<Filter 0x"),
                      "the %p receiver head of the format 0x5dc040")
        XCTAssertTrue(text.contains("iso"),
                      "the %@ model key argument")
        XCTAssertTrue(
            text.contains(
                Bundle.main.localizedString(
                    forKey: "is less than", value: "", table: nil)),
            "the %@ operator display through the real standard table (dt2 op 4)")
        XCTAssertTrue(text.contains("'2'>"),
                      "the '%@' quoted criterion argument")
    }

    // MARK: - the ModelKey class surface

    func testFilterClassModelKeyAnswersNil() {
        XCTAssertNil(Filter.filterClassModelKey(),
                     "the mov x0, #0 at 0x7e2fc answers a nil model key")
    }

    func testFilterClassForFilterKeyFallsToTheDatatypeSwitch() {
        // "iso" matches no subclass model key; the datatype
        // switch answers the base for a non-3/4/5/6 datatype.
        XCTAssertEqual(
            ObjectIdentifier(Filter.filterClassForFilterKey(key("iso"))),
            ObjectIdentifier(Filter.self))
    }
}
