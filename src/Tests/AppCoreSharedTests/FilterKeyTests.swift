import XCTest
@testable import AppCoreShared

/// The measured FilterKey laws (milestone 79: the real class at
/// 0x849c4 replaces the stand-in): the initializer's storage
/// (0x84cec), the operators dictionary and its allKeys getter
/// (0x84f2c), the standard-operator tables (0x85a60), the
/// operator display with its empty-string fallback (0x84f84),
/// the model-key equality (0x850f0), the unique-ID counter
/// (0x84cd8), the db model key mapping (0x84eac) and the
/// convertValue: laws (0x85174).
final class FilterKeyTests: XCTestCase {

    // MARK: - the initializer storage (0x84cec)

    func testTheInitializerStoresTheMeasuredArguments() {
        let key = FilterKey(modelKey: "exp_aperture", datatype: 2, operators: [0, 5])
        XCTAssertEqual(key.modelKey, "exp_aperture", "the +0x8 store")
        XCTAssertEqual(key.datatype, 2, "the +0x18 store")
        XCTAssertEqual(Set(key.operators), [0, 5],
                       "the +0x20 dictionary's allKeys (the -operators law 0x84f2c)")
        XCTAssertFalse(key.technical, "the +0x30 byte starts clear")
    }

    func testTheNilOperatorsTakeTheStandardTable() {
        // The cbz at 0x84d70: a nil operators argument fills the
        // dictionary from _standardOperatorsForDataType:.
        let key = FilterKey(modelKey: "x", datatype: 2, operators: nil)
        XCTAssertEqual(
            Set(key.operators), [0, 1, 2, 3, 4, 5, 12, 13],
            "the datatype-2 standard table")
        let emptyListKey = FilterKey(modelKey: "x", datatype: 2, operators: [])
        XCTAssertTrue(emptyListKey.operators.isEmpty,
                      "an explicit empty list stores the empty dictionary")
    }

    // MARK: - the unique-ID counter (0x84cd8)

    func testTheNumericalIDIncrements() {
        let first = FilterKey(modelKey: "a", datatype: 1, operators: nil)
        let second = FilterKey(modelKey: "b", datatype: 1, operators: nil)
        XCTAssertEqual(second.numericalID, first.numericalID + 1,
                       "the global counter at 0x67edc0 increments per key")
        XCTAssertEqual(FilterKey.generateUniqueID(),
                       second.numericalID + 1,
                       "the counter answers one past the last seed")
    }

    // MARK: - the model-key equality (0x850f0)

    func testIsEqualComparesTheModelKeyOnly() {
        let one = FilterKey(modelKey: "iso", datatype: 2, operators: [0])
        let two = FilterKey(modelKey: "iso", datatype: 3, operators: [1])
        XCTAssertTrue(one.isEqual(two),
                      "the datatype and the operators do not take part")
        XCTAssertFalse(
            one.isEqual(FilterKey(modelKey: "exp_aperture", datatype: 2, operators: [0])),
            "a different model key is unequal")
        XCTAssertFalse(one.isEqual(NSObject()))
    }

    // MARK: - the db model key mapping (0x84eac)

    func testTheDbModelKeyOverrides() {
        // The measured constant dictionary 0x604b60: two entries.
        XCTAssertEqual(
            FilterKey(modelKey: "exposurecompensation", datatype: 2, operators: nil)
                .dbModelKey,
            "exp_exposurecompensation")
        XCTAssertEqual(
            FilterKey(modelKey: "flashcompensation", datatype: 2, operators: nil)
                .dbModelKey,
            "exp_flashcompensation")
        XCTAssertEqual(
            FilterKey(modelKey: "iso", datatype: 2, operators: nil).dbModelKey,
            "iso",
            "the model key answers outside the dictionary")
    }

    // MARK: - the display value table (m86: 0x85564)

    func testTheDisplayValueTable() {
        XCTAssertEqual(FilterKey.displayValue(forModelKey: "isProcessed"), "EXPORTED",
                       "the key answers itself when the localization table is absent")
        XCTAssertEqual(FilterKey.displayValue(forModelKey: "isAnnotated"), "Annotated")
        XCTAssertEqual(FilterKey.displayValue(forModelKey: "israwfile"), "RAW file")
        XCTAssertEqual(FilterKey.displayValue(forModelKey: "_textSearch"), "Any")
        XCTAssertEqual(FilterKey.displayValue(forModelKey: "commentsKeys"),
                       "Live Comments")
        XCTAssertNil(FilterKey.displayValue(forModelKey: "some_unknown_key"),
                     "the undoActionNameDict answers nil for unknown keys")
    }

    func testTheDisplayValueRidesTheTableThroughTheInitializer() {
        XCTAssertEqual(
            FilterKey(modelKey: "isAnnotated", datatype: 4, operators: nil).displayValue,
            "Annotated")
        XCTAssertEqual(
            FilterKey(modelKey: "_textSearch", datatype: 1, operators: nil).displayValue,
            "Any")
        XCTAssertEqual(
            FilterKey(modelKey: "iso", datatype: 2, operators: nil).displayValue,
            "ISO", "the undoActionNameDict fallback answers the m89 real table (entry 139)")
        XCTAssertEqual(
            FilterKey(modelKey: "exposurecompensation", datatype: 2, operators: nil)
                .displayValue,
            "Exposure Compensation",
            "the db override key exp_exposurecompensation rides the m89 real undoActionNameDict")
    }

    // MARK: - the standard-operator tables (0x85a60)

    func testTheStandardOperatorTables() {
        func table(_ datatype: Int) -> [Int: String] {
            var result: [Int: String] = [:]
            for op in FilterKey.standardOperators(forDatatype: datatype).keys {
                result[op] = FilterKey.standardOperators(forDatatype: datatype)[op]
            }
            return result
        }
        // The display strings come back through the main bundle
        // with value "" - the keys answer themselves when the
        // table is absent.
        XCTAssertEqual(
            Set(table(1).keys), [6, 8, 16, 17, 9, 10],
            "the datatype-1 string operators")
        XCTAssertEqual(table(1)[6], "contains")
        XCTAssertEqual(table(1)[9], "begins with")
        XCTAssertEqual(table(1)[10], "ends with")
        XCTAssertEqual(
            Set(table(2).keys), [0, 1, 2, 3, 4, 5, 12, 13],
            "the datatype-2 numeric operators")
        XCTAssertEqual(table(2)[2], "is greater than or equal to")
        XCTAssertEqual(table(2)[3], "is less than or equal to")
        XCTAssertEqual(table(2)[12], "is true")
        XCTAssertEqual(table(2)[13], "is false")
        XCTAssertEqual(
            Set(table(3).keys), [0, 1],
            "the datatype-3 enum operators")
        XCTAssertEqual(table(3)[0], "equals")
        XCTAssertEqual(table(3)[1], "is not equal to")
        XCTAssertEqual(
            Set(table(4).keys), [0, 1, 15, 14, 6, 8, 16, 17],
            "the datatypes above 3 share one table")
        XCTAssertEqual(table(4)[0], "is on")
        XCTAssertEqual(table(4)[15], "is before")
        XCTAssertEqual(table(4)[14], "is after")
        XCTAssertEqual(table(6)[6], "contains")
        XCTAssertTrue(table(0).isEmpty,
                      "datatype 0 answers the empty table (the 0x862d0 branch)")
    }

    // MARK: - the operator display (0x84f84)

    func testDisplayValueForOperator() {
        // The list-built keys carry the EMPTY display string -
        // the measured sentinel that falls through to the
        // standard table.
        let numericKey = FilterKey(modelKey: "iso", datatype: 2, operators: [0, 5])
        XCTAssertEqual(numericKey.displayValueForOperator(0), "equals")
        XCTAssertEqual(numericKey.displayValueForOperator(5), "is greater than")
        XCTAssertNil(numericKey.displayValueForOperator(4),
                     "an operator outside the dictionary answers nil without the fallback")

        // The dictionary form carries real display strings.
        let customKey = FilterKey(
            modelKey: "exp_aperture", datatype: 2,
            operatorsByDisplay: [4: "my display"])
        XCTAssertEqual(customKey.displayValueForOperator(4), "my display")
        XCTAssertNil(customKey.displayValueForOperator(5),
                     "the fallback only holds for the empty-string sentinel")
    }

    // MARK: - the key compare (0x8506c)

    func testFilterKeyCompareComparesTheDisplayValues() {
        let a = FilterKey(modelKey: "aaa", datatype: 1, operators: nil)
        let b = FilterKey(modelKey: "zzz", datatype: 1, operators: nil)
        XCTAssertLessThan(a.filterKeyCompare(b), 0)
        XCTAssertGreaterThan(b.filterKeyCompare(a), 0)
        XCTAssertEqual(a.filterKeyCompare(a), 0)
    }

    // MARK: - the funnel (0x84e2c)

    func testTheFilterKeyFunnel() {
        let key = FilterKey.filterKey(
            withModelKey: "iso", datatype: 2, operators: [0: "equals"])
        XCTAssertEqual(key.modelKey, "iso")
        XCTAssertEqual(key.datatype, 2)
        XCTAssertEqual(key.operators, [0])
    }

    // MARK: - convertValue: (0x85174)

    func testConvertValueMapsTheNilFamily() {
        let key = FilterKey(modelKey: "x", datatype: 1, operators: nil)
        XCTAssertNil(key.convertValue(nil))
        XCTAssertNil(key.convertValue(NSNull()))
        XCTAssertNil(key.convertValue(""))
        XCTAssertNil(key.convertValue("--"))
    }

    func testConvertValueRunsTheDatatypeConversions() {
        // Datatype 4: the strings and numbers become bools.
        let boolKey = FilterKey(modelKey: "x", datatype: 4, operators: nil)
        XCTAssertEqual((boolKey.convertValue("1") as? NSNumber)?.boolValue, true)
        XCTAssertEqual((boolKey.convertValue("0") as? NSNumber)?.boolValue, false)
        XCTAssertEqual((boolKey.convertValue(NSNumber(value: 0)) as? NSNumber)?.boolValue,
                       false)

        // Datatype 3: the strings become integer numbers.
        let enumKey = FilterKey(modelKey: "x", datatype: 3, operators: nil)
        XCTAssertEqual((enumKey.convertValue("7") as? NSNumber)?.int32Value, 7)

        // Datatype 1: the strings ride the "%@" format.
        let stringKey = FilterKey(modelKey: "x", datatype: 1, operators: nil)
        XCTAssertEqual(stringKey.convertValue("hello") as? String, "hello")

        // Datatype 5: the numbers become epoch dates.
        let dateKey = FilterKey(modelKey: "x", datatype: 5, operators: nil)
        let date = dateKey.convertValue(NSNumber(value: 1000)) as? Date
        XCTAssertEqual(date?.timeIntervalSince1970, 1000)

        // The untouched pairs pass through.
        let numericKey = FilterKey(modelKey: "x", datatype: 2, operators: nil)
        let number = NSNumber(value: 2.5)
        XCTAssertTrue(
            (numericKey.convertValue(number) as? NSNumber) === number,
            "the datatype-2 number passes the default branch through")
        let array = [1, 2] as NSArray
        XCTAssertTrue(
            (numericKey.convertValue(array) as? NSArray) === array,
            "an unknown value type passes through")
    }

    // MARK: - the serializable key mapping (m86: 0x84a04 / 0x84ab0 / 0x84bac)

    func testTheSerializableKeysDictionary() {
        XCTAssertEqual(FilterKey.serializableKeysDictionary.count, 3,
                       "the two db overrides plus the ANNOTATED entry")
        XCTAssertEqual(FilterKey.serializableKeysDictionary["exposurecompensation"],
                       "exp_exposurecompensation")
        XCTAssertEqual(FilterKey.serializableKeysDictionary["flashcompensation"],
                       "exp_flashcompensation")
        XCTAssertEqual(FilterKey.serializableKeysDictionary["isAnnotated"],
                       "ANNOTATED", "the block's setObject: 0x5dc960/0x5dc980")
    }

    func testTheSerializableKeyForModelKey() {
        XCTAssertEqual(FilterKey.serializableKey(forModelKey: "iso"),
                       "IB_I_ISO", "the reverse lookup over the ImgCore table")
        XCTAssertEqual(FilterKey.serializableKey(forModelKey: "exposurecompensation"),
                       "IB_S_EXP_EXPOSURECOMPENSATION",
                       "the db override maps first, then the reverse lookup")
        XCTAssertEqual(FilterKey.serializableKey(forModelKey: "isAnnotated"),
                       "ANNOTATED", "an unmapped name answers the dictionary's value")
        XCTAssertEqual(FilterKey.serializableKey(forModelKey: "unknown_key"),
                       "unknown_key", "an unknown model key answers itself")
    }

    func testTheModelKeyForSerializableKey() {
        XCTAssertEqual(FilterKey.modelKey(forSerializableKey: "IB_I_ISO"),
                       "iso", "the ImgCore table's direct value")
        XCTAssertEqual(FilterKey.modelKey(forSerializableKey: "IB_S_EXP_EXPOSURECOMPENSATION"),
                       "exposurecompensation",
                       "the reverse db lookup recovers the model key")
        XCTAssertEqual(FilterKey.modelKey(forSerializableKey: "IB_S_BASIC_FILENAME"),
                       "basic_filename", "the legacy table serves the miss")
        XCTAssertEqual(FilterKey.modelKey(forSerializableKey: "ANNOTATED"),
                       "isAnnotated", "the round trip over the dictionary")
        XCTAssertEqual(FilterKey.modelKey(forSerializableKey: "unknown"),
                       "unknown", "an unknown serializable key answers itself")
    }

    func testTheImgCoreTables() {
        XCTAssertEqual(MOVariant.modelKeysForImgCoreKeys().count, 77,
                       "the measured constant dictionary 0x604b88")
        XCTAssertEqual(MOVariant.modelKeysForImgCoreKeys()["IB_S_BASIC_URGENCY"],
                       "color_tag_index")
        XCTAssertEqual(MOVariant.modelKeysForImgCoreKeys()["exp_aperture"],
                       "IB_S_BASIC_CAPTION",
                       "the tail's measured inversion")
        XCTAssertEqual(MOVariant.modelKeysForLegacyImgCoreKeys().count, 14,
                        "the measured constant dictionary 0x604bb0")
        XCTAssertEqual(MOVariant.modelKeysForLegacyImgCoreKeys()["content_description"],
                       "total", "the legacy tail's measured inversion")
    }
}
