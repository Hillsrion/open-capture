import Foundation

/// The measured Filter cluster (milestone 77): the base class
/// `Filter` (the class struct 0x5fe0b0, the classref slot
/// 0x669fb0) with its ModelKey class methods, plus the
/// FilterKey stand-in the base class talks to.
///
/// The measured remainder of the cluster stays unported with its
/// addresses recorded: `-predicate` (0x7f44c - the NSPredicate
/// operator switch with the nullValue/predicateWithFilterKey:
/// helper sends and the parentFilter AND-composition) is the m78
/// surface alongside the 13+ subclasses (DateFilter 0x7f928 ...
/// ImportDuplicateCheckerFilter 0x833d4) and the
/// `+filterClassForFilterKey:` dispatch chain (0x7e304); the
/// real `FilterKey` (0x849c4) and the `FilterKeys` registry
/// (+_setupKeys 0x8661c) are the m79 surface, as are the
/// `+filterWithModelKey:` creation funnels (0x7e734..0x7e910)
/// that depend on `[FilterKeys defaultKeys]`.

/// Measured FilterKey (the class at 0x849c4, the metaclass
/// +initialize at the same address): the library's filter-key
/// object. The measured ivar layout: _modelKey +0x8 (the
/// storeStrong at 0x84d54), _displayValue +0x10, _datatype
/// +0x18 (the str x22 at 0x84d5c), the operators dictionary
/// +0x20 (the dictionaryWithDictionary: at 0x84d80 - the real
/// initializer stores an NSDictionary, not an array), the
/// numericalID +0x28 and the technical byte +0x30 (the accessor
/// pair 0x86310/0x86318).
public class FilterKey: NSObject {
    /// Measured -modelKey (0x84ea4): the +0x8 store.
    public let modelKey: String

    /// Measured -displayValue (0x84f0c): the +0x10 store, with
    /// the nil fallback answering the model key (the cbz at
    /// 0x84f14). The initializer computes it through
    /// -_displayValueForModelKey: over the db model key.
    public let displayValue: String

    /// Measured -_displayValueForModelKey: (0x85564, the
    /// 0x4FC-byte isEqualToString chain): the twenty-key
    /// localized display table - each db model key answers the
    /// main bundle's localizedStringForKey:value:"":table:nil
    /// over its display key; the isProcessed branch rides the
    /// COLocalization helper (the classref 0x669820, the
    /// forwarder 0x1aa47c) - the port answers the same
    /// main-bundle localization. Every other key falls through
    /// to the MOVariant undoActionNameDict keyed subscript
    /// (the 0x85a34 tail).
    class func displayValue(forModelKey dbModelKey: String) -> String? {
        func localized(_ key: String) -> String {
            Bundle.main.localizedString(forKey: key, value: "", table: nil)
        }
        switch dbModelKey {
        case "isProcessed": return localized("EXPORTED")
        case "isAnnotated": return localized("Annotated")
        case "orientation": return localized("Orientation")
        case "hasCrop": return localized("Cropped")
        case "isModified": return localized("Adjusted")
        case "isMovie": return localized("Video")
        case "isJPEG": return localized("JPEG file")
        case "isPNG": return localized("PNG file")
        case "isTIFF": return localized("TIFF file")
        case "israwfile": return localized("RAW file")
        case "exp_date": return localized("Date")
        case "_date_yearMonth": return localized("Date - Month in Year")
        case "_date_year": return localized("Date - Year")
        case "imagePlace": return localized("Place")
        case "displayName": return localized("Display Name")
        case "width": return localized("Width")
        case "height": return localized("Height")
        case "_textSearch": return localized("Any")
        case "isGeoTagged": return localized("Geotagged")
        case "commentsKeys": return localized("Live Comments")
        default: return MOVariant.undoActionNameDict()[dbModelKey]
        }
    }

    /// Measured -datatype (0x84f24): the +0x18 store; the base
    /// Filter switches on it (the setSerializedCriterion:
    /// bitmask, the defaultFilterOperator 16-preference, the
    /// nullValue table).
    public let datatype: Int

    /// Measured +0x20 (the dictionaryWithDictionary: store at
    /// 0x84d80): the operators NSDictionary mapping each
    /// operator number to its display string. The nil-operators
    /// initializer branch (the cbz at 0x84d70) fills it from
    /// _standardOperatorsForDataType: instead.
    let operatorsByDisplay: [Int: String]

    /// Measured -numericalID (0x84f7c): the +0x28 store seeded
    /// from +_generateUniqueID (0x84cd8) - the global counter
    /// at 0x67edc0 incremented then answered.
    public let numericalID: Int

    /// Measured -technical (0x86310) / -setTechnical:
    /// (0x86318): the +0x30 byte.
    public internal(set) var technical = false

    /// The measured global counter of +_generateUniqueID
    /// (0x84cd8: the load/add/store over the slot 0x67edc0).
    private static var uniqueIDCounter: Int = 0

    /// Measured +_generateUniqueID (0x84cd8): increment then
    /// answer.
    class func generateUniqueID() -> Int {
        FilterKey.uniqueIDCounter += 1
        return FilterKey.uniqueIDCounter
    }

    /// Measured -initWithModelKey:dataType:operators:
    /// (0x84cec): the model key stored at +0x8, the datatype at
    /// +0x18, the numericalID from the counter, the operators
    /// dictionary at +0x20 - the nil argument takes
    /// _standardOperatorsForDataType: instead - and the display
    /// value through the db model key mapping.
    /// The Swift operators argument takes the operator list;
    /// each entry builds the dictionary with the EMPTY display
    /// string - the measured empty-string sentinel that
    /// displayValueForOperator: falls through to the standard
    /// tables on. The dictionary form below carries the real
    /// display strings.
    public init(modelKey: String, datatype: Int, operators: [Int]?) {
        self.modelKey = modelKey
        self.datatype = datatype
        let byDisplay = (operators ?? []).reduce(into: [Int: String]()) { dict, op in
            dict[op] = ""
        }
        self.operatorsByDisplay =
            byDisplay.isEmpty && (operators == nil)
            ? FilterKey.standardOperators(forDatatype: datatype)
            : byDisplay
        self.numericalID = FilterKey.generateUniqueID()
        self.displayValue = FilterKey.displayValue(
            forModelKey: FilterKey.dbModelKeyOverrides[modelKey] ?? modelKey) ?? modelKey
        super.init()
    }

    /// The dictionary form of the measured initializer (the
    /// real +0x20 store): the operator display strings ride
    /// with the registry's key table.
    public init(modelKey: String, datatype: Int, operatorsByDisplay: [Int: String]) {
        self.modelKey = modelKey
        self.datatype = datatype
        self.operatorsByDisplay = operatorsByDisplay
        self.numericalID = FilterKey.generateUniqueID()
        self.displayValue = FilterKey.displayValue(
            forModelKey: FilterKey.dbModelKeyOverrides[modelKey] ?? modelKey) ?? modelKey
        super.init()
    }

    /// Measured +filterKeyWithModelKey:dataType:operators:
    /// (0x84e2c): the alloc/initWithModelKey: funnel.
    public class func filterKey(
        withModelKey modelKey: String, datatype: Int, operators: [Int: String]
    ) -> FilterKey {
        FilterKey(modelKey: modelKey, datatype: datatype, operatorsByDisplay: operators)
    }

    /// Measured -operators (0x84f2c): the +0x20 dictionary's
    /// allKeys - the base Filter's count, containsObject: and
    /// first-object reads ride on the unordered key array.
    public var operators: [Int] {
        Array(operatorsByDisplay.keys)
    }

    /// Measured -dbModelKey (0x84eac): the lazily-built constant
    /// dictionary (the +initialize block 0x849ec storing the
    /// NSConstantDictionary 0x604b60 - two entries) over the
    /// model key fallback.
    public var dbModelKey: String {
        FilterKey.dbModelKeyOverrides[modelKey] ?? modelKey
    }

    /// The measured constant dictionary 0x604b60 (count 2).
    static let dbModelKeyOverrides: [String: String] = [
        "exposurecompensation": "exp_exposurecompensation",
        "flashcompensation": "exp_flashcompensation",
    ]

    /// Measured -isEqual: (0x850f0): the model key string
    /// equality - the datatype and operators do NOT take part.
    override public func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? FilterKey else { return false }
        return modelKey == other.modelKey
    }

    /// Measured -displayValueForOperator: (0x84f84): the +0x20
    /// dictionary's keyed subscript over the wrapped operator;
    /// an EMPTY-STRING answer falls through to the standard
    /// operators for the datatype (0x84fe4), an absent operator
    /// answers nil.
    public func displayValueForOperator(_ filterOperator: Int) -> String? {
        var value = operatorsByDisplay[filterOperator]
        if value == "" {
            value = FilterKey.standardOperators(forDatatype: datatype)[filterOperator]
        }
        return value
    }

    /// Measured -_standardOperatorsForDataType: (0x85a60): the
    /// per-datatype tables built fresh with the main bundle's
    /// localizedStringForKey:value:@"" table:nil over the
    /// measured display keys. Datatype 0 answers the empty
    /// table; the datatypes above 3 share one table.
    class func standardOperators(forDatatype datatype: Int) -> [Int: String] {
        func localized(_ key: String) -> String {
            Bundle.main.localizedString(forKey: key, value: "", table: nil)
        }
        switch datatype {
        case 1:
            return [
                6: localized("contains"),
                8: localized("does not contain"),
                16: localized("equals"),
                17: localized("is not equal to"),
                9: localized("begins with"),
                10: localized("ends with"),
            ]
        case 2:
            return [
                0: localized("equals"),
                1: localized("is not equal to"),
                2: localized("is greater than or equal to"),
                3: localized("is less than or equal to"),
                4: localized("is less than"),
                5: localized("is greater than"),
                12: localized("is true"),
                13: localized("is false"),
            ]
        case 3:
            return [
                0: localized("equals"),
                1: localized("is not equal to"),
            ]
        case 4, 5, 6, 7:
            return [
                0: localized("is on"),
                1: localized("is not on"),
                15: localized("is before"),
                14: localized("is after"),
                6: localized("contains"),
                8: localized("does not contain"),
                16: localized("equals"),
                17: localized("is not equal to"),
            ]
        default:
            return [:]
        }
    }

    /// Measured -filterKeyCompare: (0x8506c): the displayValue
    /// pair's localizedStandardCompare:.
    public func filterKeyCompare(_ other: FilterKey) -> Int {
        displayValue.localizedStandardCompare(other.displayValue).rawValue
    }

    /// Measured -convertValue: (0x85174): the nil and NSNull
    /// arguments answer nil (the cbz at 0x851b4 and the NSNull
    /// compare at 0x851d8); a string argument answers nil when
    /// empty or the "--" marker (the CFString 0x5d4620); then
    /// the datatype-keyed conversion - a string for datatype 4
    /// becomes numberWithBool:boolValue (0x854d8), for datatype
    /// 3 numberWithInteger:integerValue (0x8530c), for the
    /// string datatypes the "%@" format (0x854a0, the CFString
    /// 0x5d5da0); a number for datatype 5 becomes the
    /// dateWithTimeIntervalSince1970: (0x852c8), for datatype 4
    /// the bool number; anything else passes through. The
    /// per-key conversion tail (0x85500+, the special keys like
    /// getty_personality) is UNPORTED.
    public func convertValue(_ value: Any?) -> Any? {
        guard let value = value else { return nil }
        if value is NSNull {
            return nil
        }
        if let string = value as? String {
            if string.isEmpty { return nil }
            if string == "--" { return nil }
            switch datatype {
            case 4:
                return NSNumber(value: (string as NSString).boolValue)
            case 3:
                return NSNumber(value: (string as NSString).integerValue)
            default:
                return String(format: "%@", string)
            }
        }
        if let number = value as? NSNumber {
            switch datatype {
            case 5:
                return Date(timeIntervalSince1970: number.doubleValue)
            case 4:
                return NSNumber(value: number.boolValue)
            default:
                return value
            }
        }
        return value
    }

    /// Measured +serializableKeysForModelKeysDictionary
    /// (0x84a04): the once-static (the sentinel 0x68dc78, the
    /// cache 0x68dc70) - the block 0x84a34 copies the
    /// +initialize global (the constant dictionary 0x604b60,
    /// the two db model key overrides) into a mutable
    /// dictionary, adds the ANNOTATED entry for isAnnotated
    /// (the CFStrings 0x5dc960/0x5dc980) and caches the copy.
    static let serializableKeysDictionary: [String: String] = {
        var dictionary = dbModelKeyOverrides
        dictionary["isAnnotated"] = "ANNOTATED"
        return dictionary
    }()

    /// Measured +serializableKeyForModelKey: (0x84ab0): the
    /// serializable dictionary's mapped name over the model
    /// key fallback, then the reverse lookup - the ImgCore keys
    /// (the MOVariant(Defaults) table) whose model key equals
    /// the mapped name, the FIRST one the answer; an empty
    /// reverse list answers the mapped name itself.
    public class func serializableKey(forModelKey modelKey: String) -> String {
        let mapped = serializableKeysDictionary[modelKey] ?? modelKey
        let reverse = MOVariant.modelKeysForImgCoreKeys()
            .filter { $0.value == mapped }
        return reverse.first?.key ?? mapped
    }

    /// Measured +modelKeyForSerializableKey: (0x84bac): the
    /// ImgCore table's model key for the serializable key, the
    /// legacy table's on a miss, the serializable key itself on
    /// a second miss; then the REVERSE db lookup - the
    /// serializable dictionary's model keys mapping to that
    /// value, the FIRST one the answer; an empty reverse list
    /// answers the value itself.
    public class func modelKey(forSerializableKey serializableKey: String) -> String {
        let imgCore = MOVariant.modelKeysForImgCoreKeys()
        var value = imgCore[serializableKey]
        if value == nil {
            value = MOVariant.modelKeysForLegacyImgCoreKeys()[serializableKey]
        }
        let resolved = value ?? serializableKey
        let reverse = serializableKeysDictionary
            .filter { $0.value == resolved }
        return reverse.first?.key ?? resolved
    }
}


/// Measured Filter (the class struct 0x5fe0b0, superclass
/// NSObject, protocol NSCopying, instanceSize 64): the base
/// class of the library filter cluster. The seven ivars (nm
/// OBJC_IVAR_$_Filter): _filterKey +0x8, _filterOperator +0x10,
/// _criterion +0x18, _hash +0x20 (the cache, -1 = invalid),
/// _displayCriterion +0x28 (the lazy cache), _active +0x30,
/// _parentFilter +0x38.
public class Filter: NSObject, NSCopying {
    /// Measured filterKey (the ivar +0x8, the property filterKey
    /// R): set once by initWithFilterKey:, never nil for a live
    /// filter (the nil-key initializer answers nil).
    public private(set) var filterKey: FilterKey?

    /// Measured filterOperator (the ivar +0x10, the property
    /// TQ): the raw operator number. initWithFilterKey: seeds it
    /// from defaultFilterOperator; setFilterOperator: replaces it
    /// under the "predicate" KVO pair with the hash cache
    /// reset.
    public internal(set) var filterOperator: Int = 0

    /// Measured criterion (the ivar +0x18, the property
    /// criterion): the raw criterion object (a string, a number,
    /// an array...). setCriterion: stores the converted value and
    /// resets both caches.
    public internal(set) var criterion: Any?

    /// Measured _hash (the ivar +0x32... the +0x20 cache): -1
    /// marks the cache invalid; the hash getter stores the
    /// combined value here.
    var hashCache: Int = -1

    /// Measured _displayCriterion (the ivar +0x28): the lazy
    /// displayCriterion cache; setCriterion: and
    /// setSerializedCriterion:'s tail clear it.
    var displayCriterionCache: String?

    /// Measured active (the ivar +0x30, the property TB): starts
    /// NO (initWithFilterKey:'s strb), the trivial accessor pair
    /// 0x7f8ac/0x7f8b4.
    public internal(set) var active = false

    /// Measured parentFilter (the ivar +0x38, the property &
    /// parentFilter): starts nil, the trivial pair 0x7f8cc /
    /// setParentFilter: 0x7f8d4. The hash and isEqual: laws both
    /// fold the parent in.
    public internal(set) var parentFilter: Filter?

    /// Measured -initWithFilterKey: (0x7e988): a NIL key answers
    /// nil (the cbz at 0x7e9b0); the [super init] (selref
    /// 0x65b000+0x490) else nil; then the measured stores - the
    /// key at +0x8, `[self defaultFilterOperator]` at +0x10, the
    /// hash cache -1 at +0x20, the active byte 0 at +0x30 and the
    /// nil parent at +0x38. The initializer is required - the
    /// measured +filterClassForFilterKey: funnel instantiates
    /// whatever subclass the dispatch answers, so every filter
    /// class constructs from a key.
    public required init?(filterKey: FilterKey?) {
        guard let key = filterKey else { return nil }
        self.filterKey = key
        super.init()
        self.filterOperator = defaultFilterOperator()
        self.hashCache = -1
    }

    /// Measured -copyWithZone: (0x7ea5c): a single tail branch to
    /// _objc_retain (the stub 0x43b908, the GOT bind 0x5B64D0) -
    /// the copy IS the receiver (the immutable-copy law).
    public func copy(with zone: NSZone? = nil) -> Any {
        self
    }

    /// Measured -modelKey (0x7ea60): `[[self filterKey] modelKey]`
    /// (the $filterKey send 0x44ab60 then the $modelKey send
    /// 0x4572c0) - nil through a nil key.
    public var modelKey: String? {
        filterKey?.modelKey
    }

    /// Measured -hash (0x7eaa4): the +0x20 cache first - a cache
    /// value other than -1 answers directly. The fresh combine:
    /// start from [[self filterKey] hash], fold the criterion
    /// hash and the parentFilter hash with the 31 multiplier (the
    /// `sub x8`/`add x8` pair renders 31*h + hash), add the raw
    /// filterOperator, then the salt 0xe10781 (`add x8, #0xe1,
    /// lsl #12` + `add x8, #0x781`), store the cache and answer.
    /// The nil-receiver msgSends (a nil criterion or parent)
    /// contribute 0.
    override public var hash: Int {
        if hashCache != -1 {
            return hashCache
        }
        var combined = filterKey?.hash ?? 0
        combined = combined &* 31 &+ ((criterion as? NSObject)?.hash ?? 0)
        combined = combined &* 31 &+ (parentFilter?.hash ?? 0)
        combined = combined &* 31 &+ filterOperator
        combined = combined &+ 0xe10781
        hashCache = combined
        return combined
    }

    /// Measured -isEqual: (0x7eb64), the five measured gates in
    /// order: (1) the hash pre-check - [[other hash] must equal
    /// [self hash]]; (2) [[self filterKey] isEqual:[other
    /// filterKey]]; (3) the criteria - when EITHER side is
    /// non-nil, [otherCriterion isEqual:selfCriterion] must hold
    /// (BOTH nil skips the check - the two nil criteria are
    /// equal; a nil receiver answers NO, so one-sided nil is
    /// unequal); (4) the raw operators must match; (5) the
    /// parents - both nil are equal (the `mov w25, #0x1` at
    /// 0x7eda0), otherwise [otherParent isEqual:selfParent]
    /// decides.
    override public func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? Filter else { return false }
        if other.hash != hash {
            return false
        }
        guard let key = filterKey, key.isEqual(other.filterKey) else {
            return false
        }
        let selfCriterion = criterion as? NSObject
        let otherCriterion = other.criterion as? NSObject
        if otherCriterion != nil || selfCriterion != nil {
            guard let otherCriterion = otherCriterion,
                  otherCriterion.isEqual(selfCriterion) else {
                return false
            }
        }
        if other.filterOperator != filterOperator {
            return false
        }
        if other.parentFilter == nil && parentFilter == nil {
            return true
        }
        if let otherParent = other.parentFilter {
            return otherParent.isEqual(parentFilter)
        }
        return false
    }

    /// Measured -description (0x7edb4): the format CFString
    /// 0x5dc040 "<Filter %p %@ %@ '%@'>" with the receiver, the
    /// filter key's model key, the operator display value (the
    /// $displayValueForOperator: send 0x7ee20 - the FilterKey
    /// stand-in answers the raw number until the m79 registry
    /// ports the real table) and the criterion (the nil argument
    /// renders "(null)" as the %@ nil does).
    override public var description: String {
        let operatorDisplay = filterKey?.displayValueForOperator(filterOperator) ?? ""
        let criterionArgument: CVarArg
        if let criterion = criterion as? NSObject {
            criterionArgument = criterion
        } else {
            criterionArgument = "(null)"
        }
        return String(
            format: "<Filter %p %@ %@ '%@'>",
            self,
            modelKey ?? "",
            operatorDisplay,
            criterionArgument)
    }

    /// Measured -setFilterOperator: (0x7eeb0): an operator equal
    /// to the current one returns untouched (the `cmp x8, x2` /
    /// `b.ne` guard); otherwise the willChangeValueForKey:
    /// @"predicate" (the CFString 0x5dc060) pair brackets the
    /// hash-cache reset to -1 and the store, and the
    /// didChangeValueForKey: tail (0x447c60) closes it. The
    /// displayCriterion cache is NOT touched.
    public func setFilterOperator(_ newOperator: Int) {
        if filterOperator == newOperator {
            return
        }
        willChangeValue(forKey: "predicate")
        hashCache = -1
        filterOperator = newOperator
        didChangeValue(forKey: "predicate")
    }

    /// Measured -defaultFilterOperator (0x7ef0c): the filter
    /// key's operators; an empty list answers 0 (the `cbz` at
    /// 0x7ef50); when the key's datatype is 1 and the list
    /// contains 16 (`numberWithUnsignedInteger:16`, the
    /// containsObject: probe 0x4448a0) the answer is 16;
    /// otherwise the first entry's integerValue.
    public func defaultFilterOperator() -> Int {
        let operators = filterKey?.operators ?? []
        if operators.isEmpty {
            return 0
        }
        if filterKey?.datatype == 1 && operators.contains(16) {
            return 16
        }
        return operators.first ?? 0
    }

    /// Measured -setCriterion: (0x7f008): the value converts
    /// through the filter key (`convertValue:` 0x444de0); a
    /// converted NSNull (the classref 0x669b28) swaps in
    /// `[[self class] nullValueForFilterKey:[self filterKey]]`
    /// (the _objc_opt_class receiver 0x43b8c0 - the class-side
    /// dispatch a subclass overrides); a converted value equal to
    /// the current criterion returns untouched ([converted
    /// isEqual:_criterion] - both nil does NOT return: the nil
    /// receiver answers NO and the store proceeds); otherwise
    /// the "predicate" KVO pair brackets the displayCriterion
    /// cache clear, the criterion store and the hash-cache reset
    /// to -1.
    public func setCriterion(_ value: Any?) {
        var converted: Any? = filterKey?.convertValue(value)
        if converted is NSNull {
            converted = type(of: self).nullValueForFilterKey(filterKey)
        }
        if let convertedObject = converted as? NSObject,
           let currentObject = criterion as? NSObject,
           convertedObject.isEqual(currentObject) {
            return
        }
        willChangeValue(forKey: "predicate")
        displayCriterionCache = nil
        criterion = converted
        hashCache = -1
        didChangeValue(forKey: "predicate")
    }

    /// Measured -serializedCriterion (0x7f150): a criterion that
    /// is already an NSString answers as-is; otherwise a
    /// criterion responding to `stringValue` (the selref
    /// 0x6631c8) answers its stringValue, any other object its
    /// description, and a nil criterion answers the empty
    /// CFString 0x5d23a0. The respondsToSelector probe is
    /// rendered as the NSNumber cast - the measurable criteria
    /// are strings and numbers.
    public var serializedCriterion: String {
        if let string = criterion as? String {
            return string
        }
        if let number = criterion as? NSNumber {
            return number.stringValue
        }
        if let object = criterion as? NSObject {
            return object.description
        }
        return ""
    }

    /// Measured -displayCriterion (0x7f22c): the +0x28 cache
    /// answers when already built; otherwise the criterion that
    /// does NOT equal the class null value
    /// (`[[self class] nullValueForFilterKey:]` - the class-side
    /// dispatch again) caches the serializedCriterion, and an
    /// empty result (the null-equal criterion, or a nil
    /// criterion's empty serialization) caches the main bundle's
    /// localizedStringForKey:@"--" (the CFString 0x5d4620)
    /// value:@"" table:nil.
    public var displayCriterion: String {
        if let cached = displayCriterionCache {
            return cached
        }
        let criterionObject = criterion as? NSObject
        let nullValue = type(of: self).nullValueForFilterKey(filterKey) as? NSObject
        if criterionObject?.isEqual(nullValue) != true {
            displayCriterionCache = serializedCriterion
        }
        if let cached = displayCriterionCache, !cached.isEmpty {
            return cached
        }
        let localized = Bundle.main.localizedString(forKey: "--", value: "", table: nil)
        displayCriterionCache = localized
        return localized
    }

    /// Measured -setSerializedCriterion: (0x7f358): the filter
    /// key's datatype drives the store - datatype 0 clears the
    /// criterion (setCriterion:nil); datatypes 1, 5, 6 and 7 (the
    /// bitmask 0xe2) store the string raw; datatypes 2 and 3 (the
    /// bitmask 0xc) store numberWithFloat:floatValue; datatype 4
    /// stores numberWithBool:boolValue; a datatype above 7 drops
    /// the value. A nil filter key answers datatype 0 (the
    /// msgSend-to-nil), so it clears.
    public func setSerializedCriterion(_ serialized: String?) {
        let datatype = filterKey?.datatype ?? 0
        switch datatype {
        case 0:
            setCriterion(nil)
        case 1, 5, 6, 7:
            setCriterion(serialized)
        case 2, 3:
            let floatValue = (serialized as NSString?)?.floatValue ?? 0
            setCriterion(NSNumber(value: floatValue))
        case 4:
            let boolValue = (serialized as? NSString)?.boolValue ?? false
            setCriterion(NSNumber(value: boolValue))
        default:
            break
        }
    }

    /// Measured -compareFilter: (0x7f748): a nil receiver
    /// criterion orders first (-1); a nil argument criterion
    /// orders last (+1); a criterion responding to
    /// localizedStandardCompare: (the selref 0x65cd90) compares
    /// with it, otherwise one responding to compare: (the selref
    /// 0x6586f8), otherwise the answer is 0. The respondsToSelector
    /// probes are rendered as the String/NSNumber casts.
    public func compareFilter(_ other: Filter?) -> Int {
        guard let selfCriterion = criterion as? NSObject else {
            return -1
        }
        guard let otherCriterion = other?.criterion as? NSObject else {
            return 1
        }
        if let selfString = selfCriterion as? String,
           let otherString = otherCriterion as? String {
            return selfString.localizedStandardCompare(otherString).rawValue
        }
        if let selfNumber = selfCriterion as? NSNumber,
           let otherNumber = otherCriterion as? NSNumber {
            return selfNumber.compare(otherNumber).rawValue
        }
        return 0
    }

    /// Measured +[Filter(ModelKey) filterClassModelKey] (0x7e2fc):
    /// `mov x0, #0; ret` - the base class answers a NIL model key
    /// (the object-returning signature @16@0:8); every dispatchable
    /// subclass overrides this with its constant (m78).
    public class func filterClassModelKey() -> String? {
        nil
    }

    /// Measured +[Filter(ModelKey) nullValueForFilterKey:]
    /// (0x7e614): the lazily-built global dictionary (the slot
    /// 0x68dbf0, the block 0x7e6c8 storing the constant
    /// dictionary 0x604b38) maps four model keys to the integer
    /// zero object (the NSConstantIntegerNumber 0x602ea0):
    /// basic_rating (the CFString 0x5d97e0), color_tag_index
    /// (0x5d9800), exp_shutterspeed (0x5dada0) and iso
    /// (0x5dad60). A key outside the dictionary falls to the
    /// datatype jump table 0x5bb538 (datatypes 1..6): the empty
    /// string (0x5d23a0), the integer zero (0x602ea0), INT32_MAX
    /// (0x602eb8 - 2147483647), the kCFBooleanFalse, nil, and the
    /// empty array singleton (__NSArray0__); any other datatype
    /// answers nil.
    public class func nullValueForFilterKey(_ filterKey: FilterKey?) -> Any? {
        if let modelKey = filterKey?.modelKey,
           let override = Filter.nullValueOverrides[modelKey] {
            return override
        }
        switch filterKey?.datatype ?? 0 {
        case 1:
            return ""
        case 2:
            return NSNumber(value: 0)
        case 3:
            return NSNumber(value: 2_147_483_647)
        case 4:
            return NSNumber(value: false)
        case 5:
            return nil
        case 6:
            return [Any]()
        default:
            return nil
        }
    }

    /// The measured constant dictionary 0x604b38 (count 4, the
    /// key array 0x5fffb8, the value array 0x5fffd8): every entry
    /// points at the same integer-zero number object 0x602ea0.
    private static let nullValueOverrides: [String: NSNumber] = [
        "basic_rating": NSNumber(value: 0),
        "color_tag_index": NSNumber(value: 0),
        "exp_shutterspeed": NSNumber(value: 0),
        "iso": NSNumber(value: 0),
    ]

    /// Measured +[Filter(ModelKey) filterClassForFilterKey:]
    /// (0x7e304): the head takes [filterKey modelKey], checks it
    /// isKindOfClass:NSString, then fast-enumerates the measured
    /// 17-class array (the arrayWithObjects:count: at 0x7e44c -
    /// the classref order 0x669f28..0x669fa8: TextSearchFilter,
    /// DisplayNameFilter, PlaceFilter, RatingFilter,
    /// ColorTagFilter, KeywordFilter, ApertureFilter,
    /// ShutterSpeedFilter, FocalLengthFilter, DimensionsFilter,
    /// OrientationFilter, FlashCompensationFilter,
    /// ExposureCompensationFilter, BoolFilter, EnumFilter,
    /// DateFilter, StringListFilter) comparing each class's
    /// filterClassModelKey with isEqualToString: - the first match
    /// answers that class. A non-string model key, or no match,
    /// falls to the datatype switch (0x7e514): datatype 4 answers
    /// BoolFilter, 3 answers EnumFilter, 5 answers DateFilter, 6
    /// answers StringListFilter, and any other datatype answers
    /// the base Filter itself.
    public class func filterClassForFilterKey(_ filterKey: FilterKey?) -> Filter.Type {
        if let modelKey = filterKey?.modelKey {
            for filterClass in Filter.dispatchClasses {
                if modelKey == filterClass.filterClassModelKey() {
                    return filterClass
                }
            }
        }
        switch filterKey?.datatype ?? 0 {
        case 4:
            return BoolFilter.self
        case 3:
            return EnumFilter.self
        case 5:
            return DateFilter.self
        case 6:
            return StringListFilter.self
        default:
            return Filter.self
        }
    }

    /// The measured dispatch array (the arrayWithObjects:count:
    /// send at 0x7e44c with the 17 classrefs in their measured
    /// order).
    private static let dispatchClasses: [Filter.Type] = [
        TextSearchFilter.self,
        DisplayNameFilter.self,
        PlaceFilter.self,
        RatingFilter.self,
        ColorTagFilter.self,
        KeywordFilter.self,
        ApertureFilter.self,
        ShutterSpeedFilter.self,
        FocalLengthFilter.self,
        DimensionsFilter.self,
        OrientationFilter.self,
        FlashCompensationFilter.self,
        ExposureCompensationFilter.self,
        BoolFilter.self,
        EnumFilter.self,
        DateFilter.self,
        StringListFilter.self,
    ]

    /// Measured +filterWithFilterKey: (0x7e6e0):
    /// `[[[self filterClassForFilterKey:key] alloc]
    /// initWithFilterKey:key]` (the $filterClassForFilterKey:
    /// send 0x44aa40, the $initWithFilterKey: send 0x450020) -
    /// the dispatch picks the subclass, the failable initializer
    /// answers nil for a nil key.
    public class func filter(withFilterKey filterKey: FilterKey?) -> Filter? {
        let filterClass = filterClassForFilterKey(filterKey)
        return filterClass.init(filterKey: filterKey)
    }

    /// Measured +filterWithModelKey: (0x7e734): the
    /// `[FilterKeys defaultKeys]` singleton (the send 0x446a20)
    /// answers the key through filterKeyForModelKey: (0x44ab80),
    /// then the receiver's filterWithFilterKey: funnel (the
    /// class-side dispatch - a subclass receiver instantiates
    /// its own class through the dispatch chain).
    public class func filter(withModelKey modelKey: String) -> Filter? {
        let filterKey = FilterKeys.defaultKeys().filterKeyForModelKey(modelKey)
        return Self.filter(withFilterKey: filterKey)
    }

    /// Measured +filterWithModelKey:serializedCriterion:
    /// (0x7e7c8): the funnel, then setSerializedCriterion:
    /// when the filter answers.
    public class func filter(
        withModelKey modelKey: String, serializedCriterion: String?
    ) -> Filter? {
        let filter = Self.filter(withModelKey: modelKey)
        filter?.setSerializedCriterion(serializedCriterion)
        return filter
    }

    /// Measured +filterWithModelKey:criterion: (0x7e830): the
    /// funnel, then setCriterion: when the filter answers.
    public class func filter(withModelKey modelKey: String, criterion: Any?) -> Filter? {
        let filter = Self.filter(withModelKey: modelKey)
        filter?.setCriterion(criterion)
        return filter
    }

    /// Measured +filterWithModelKey:filterOperator:criterion:
    /// (0x7e898): the funnel, then setFilterOperator: and
    /// setCriterion:.
    public class func filter(
        withModelKey modelKey: String, filterOperator: Int, criterion: Any?
    ) -> Filter? {
        let filter = Self.filter(withModelKey: modelKey)
        filter?.setFilterOperator(filterOperator)
        filter?.setCriterion(criterion)
        return filter
    }

    /// Measured +filterWithModelKey:filterOperator:
    /// serializedCriterion: (0x7e910): the funnel, then
    /// setFilterOperator: and setSerializedCriterion:.
    public class func filter(
        withModelKey modelKey: String, filterOperator: Int, serializedCriterion: String?
    ) -> Filter? {
        let filter = Self.filter(withModelKey: modelKey)
        filter?.setFilterOperator(filterOperator)
        filter?.setSerializedCriterion(serializedCriterion)
        return filter
    }

    /// Measured -predicate (0x7f44c): the criterion, the
    /// operator and the class-side null value
    /// (`[[self class] nullValueForFilterKey:]`); the operator
    /// gate - the operators 0, 1, 12, 16 and 17 load the
    /// sensitive flag directly (the `mov w23, #1` at 0x7f524),
    /// everything else answers (op == 13) through the cset at
    /// 0x7f73c - so the flag covers {0, 1, 12, 13, 16, 17}.
    /// The null-value compare (the pointer equality then
    /// isEqual:) picks the branch: a NULL criterion with the
    /// sensitive operators answers nullPredicateForNULLValue:,
    /// the operators 2 and 3 answer the null equality pair,
    /// the rest fall through to the plain builder; a present
    /// criterion with the operators 3 and 4 answers the null
    /// equality pair, everything else the plain builder with
    /// the sensitive flag. The answer AND-composes the
    /// parentFilter's predicate when both answer.
    public var predicate: NSPredicate? {
        let criterion = self.criterion
        let op = filterOperator
        let nullValue = type(of: self).nullValueForFilterKey(filterKey)
        let sensitive = [0, 1, 12, 13, 16, 17].contains(op)
        var isNullCriterion = false
        if let criterionObject = criterion as? NSObject,
           let nullObject = nullValue as? NSObject {
            isNullCriterion = criterionObject.isEqual(nullObject)
        } else {
            isNullCriterion = criterion == nil && nullValue == nil
        }
        var result: NSPredicate?
        if isNullCriterion {
            if sensitive && op != 2 {
                result = NSPredicate.nullPredicate(
                    forNULLValue: nullValue,
                    filterPredicateOperator: op,
                    filterKey: filterKey)
            } else if op == 2 || op == 3 {
                result = NSPredicate.nullEqualityPredicate(
                    forNULLValue: nullValue,
                    filterKey: filterKey,
                    filterPredicateOperator: op,
                    criterion: criterion)
            } else {
                result = NSPredicate.predicate(
                    withFilterKey: filterKey,
                    filterPredicateOperator: op,
                    caseAndDiacriticSensitive: false,
                    criterion: criterion)
            }
        } else {
            if op == 3 || op == 4 {
                result = NSPredicate.nullEqualityPredicate(
                    forNULLValue: nullValue,
                    filterKey: filterKey,
                    filterPredicateOperator: op,
                    criterion: criterion)
            } else {
                result = NSPredicate.predicate(
                    withFilterKey: filterKey,
                    filterPredicateOperator: op,
                    caseAndDiacriticSensitive: sensitive,
                    criterion: criterion)
            }
        }
        if let composedResult = result, let parent = parentFilter {
            if let parentPredicate = parent.predicate {
                result = NSCompoundPredicate(
                    andPredicateWithSubpredicates: [parentPredicate, composedResult])
            }
        }
        return result
    }
}

// MARK: - The measured filter subclasses (m78)

/// Measured TextSearchFilter (the class struct 0x5fe0c0, the
/// classref slot 0x669f28): the search-field filter.
public class TextSearchFilter: Filter {
    /// Measured +[TextSearchFilter filterClassModelKey]
    /// (0x80828): the CFString 0x5dc2a0 "_textSearch".
    public override class func filterClassModelKey() -> String? {
        "_textSearch"
    }

    /// Measured -[TextSearchFilter defaultFilterOperator]
    /// (0x80834): `mov w0, #6` - the search operator 6.
    public override func defaultFilterOperator() -> Int {
        6
    }

    /// Measured +textSearchFilterWithSearchString: (0x8083c):
    /// `[Filter filterWithModelKey:[self filterClassModelKey]
    /// filterOperator:6 criterion:searchString]`.
    public class func textSearchFilter(withSearchString searchString: String) -> Filter? {
        Filter.filter(
            withModelKey: filterClassModelKey() ?? "",
            filterOperator: 6,
            criterion: searchString)
    }

    /// Measured +textSearchFilterWithSerializedSearchString:
    /// (0x808bc): the serializedCriterion funnel variant.
    public class func textSearchFilter(
        withSerializedSearchString serializedSearchString: String
    ) -> Filter? {
        Filter.filter(
            withModelKey: filterClassModelKey() ?? "",
            filterOperator: 6,
            serializedCriterion: serializedSearchString)
    }

    /// Measured -[TextSearchFilter predicate] (0x8093c): the
    /// pure funnel - [NSPredicate
    /// generalTextPredicateWithSearchString:[self criterion]
    /// filterPredicateOperator:[self filterOperator]].
    override public var predicate: NSPredicate? {
        NSPredicate.generalTextPredicate(
            withSearchString: criterion as? String,
            filterPredicateOperator: filterOperator)
    }
}

/// Measured DisplayNameFilter (the class struct 0x5fe0c8, the
/// classref slot 0x669f30).
public class DisplayNameFilter: Filter {
    /// Measured +[DisplayNameFilter filterClassModelKey]
    /// (0x809a8): the CFString 0x5d1f20 "displayName".
    public override class func filterClassModelKey() -> String? {
        "displayName"
    }

    /// Measured -[DisplayNameFilter defaultFilterOperator]
    /// (0x809b4): `mov w0, #6`.
    public override func defaultFilterOperator() -> Int {
        6
    }
    /// Measured -[DisplayNameFilter predicate] (0x809bc): a
    /// non-empty criterion answers the plain key builder with
    /// the sensitive flag OFF; an empty non-nil criterion
    /// answers nil; a nil criterion answers the constant
    /// "displayName == NULL" format (the CFString 0x5dc2c0).
    override public var predicate: NSPredicate? {
        if let string = criterion as? String, !string.isEmpty {
            return NSPredicate.predicate(
                withFilterKey: filterKey,
                filterPredicateOperator: filterOperator,
                caseAndDiacriticSensitive: false,
                criterion: criterion)
        }
        if criterion != nil {
            return nil
        }
        return NSPredicate(format: "displayName == NULL")
    }

}

/// Measured PlaceFilter (the class struct 0x5fe0d0, the
/// classref slot 0x669f38): the image-place hierarchy filter -
/// the criterion is the "|"-separated place path.
public class PlaceFilter: Filter {
    /// Measured +[PlaceFilter filterClassModelKey] (0x80ac8):
    /// the CFString 0x5dc2e0 "imagePlace".
    public override class func filterClassModelKey() -> String? {
        "imagePlace"
    }

    /// Measured -[PlaceFilter defaultFilterOperator] (0x80b98):
    /// `mov w0, #0x10` - operator 16.
    public override func defaultFilterOperator() -> Int {
        16
    }

    /// Measured +placeFilterWithPlaceString: (0x80ad4): `[Filter
    /// filterWithModelKey:[self filterClassModelKey]
    /// criterion:placeString]` (the no-operator funnel).
    public class func placeFilter(withPlaceString placeString: String) -> Filter? {
        Filter.filter(withModelKey: filterClassModelKey() ?? "", criterion: placeString)
    }

    /// Measured +_placeKeys (0x80b50): the once-static (the
    /// token 0x68dc48) holding the NSConstantArray 0x601cb8 -
    /// the four place component keys.
    private static let placeKeys: [String] = [
        "image_country", "image_state", "image_city", "image_location",
    ]

    /// Measured +_placeKeys (0x80b50).
    public class func placeKeysList() -> [String] {
        placeKeys
    }

    /// Measured -[PlaceFilter setCriterion:] (0x80ba0): the hash
    /// reset, the [NSNull null] singleton compare turning the
    /// criterion into @"", the isEqualToString: skip, then the
    /// "parentFilter" KVO pair bracketing the "|" split, the
    /// trim of the components down to the _placeKeys count
    /// (the criterion re-joined when the tail drops), the
    /// parent build ([PlaceFilter placeFilterWithPlaceString:]
    /// over the parent path - also built when the criterion has
    /// the leading "|" so the parent carries the empty string),
    /// the parent store at +0x38, the displayCriterion cache
    /// CLEAR, and the "predicate" KVO pair bracketing the base
    /// criterion store at +0x18 (the direct setProperty - NO
    /// super setCriterion: call, unlike the DateFilter).
    override public func setCriterion(_ value: Any?) {
        hashCache = -1
        var newCriterion: Any? = value
        if let criterion = value, criterion is NSNull {
            newCriterion = ""
        }
        if let current = criterion as? String,
           let newString = newCriterion as? String,
           current == newString {
            return
        }
        willChangeValue(forKey: "parentFilter")
        let components = (newCriterion as? String ?? "")
            .components(separatedBy: "|")
        var trimmed = components
        if PlaceFilter.placeKeys.count < components.count {
            trimmed = Array(components.prefix(PlaceFilter.placeKeys.count))
            newCriterion = trimmed.joined(separator: "|")
        }
        let parentComponents = trimmed.dropLast()
        let parentPath = parentComponents.joined(separator: "|")
        let parent: Filter?
        if !parentPath.isEmpty || (newCriterion as? String)?.hasPrefix("|") == true {
            parent = PlaceFilter.placeFilter(withPlaceString: parentPath)
        } else {
            parent = nil
        }
        parentFilter = parent
        displayCriterionCache = nil
        didChangeValue(forKey: "parentFilter")
        willChangeValue(forKey: "predicate")
        criterion = newCriterion
        didChangeValue(forKey: "predicate")
    }

    /// Measured -[PlaceFilter displayCriterion] (0x80eb0): the
    /// +0x28 cache; otherwise the "|" split's last component
    /// cached when non-empty; the empty leaf answers the level
    /// name - the jump table 0x5bb580 by (the component count
    /// minus one): 1 -> "(No Country)" (0x5dc380), 2 -> "(No
    /// State)" (0x5dc360), 3 -> "(No City)" (0x5dc340), 4 ->
    /// "(No Location)" (0x5dc320), localized through the main
    /// bundle over the empty value, the "(--)" fallback
    /// (0x5dc3a0) above the count 4 - each answer cached at
    /// +0x28.
    override public var displayCriterion: String {
        if let cached = displayCriterionCache {
            return cached
        }
        let components = (criterion as? String ?? "").components(separatedBy: "|")
        let leaf = components.last ?? ""
        if !leaf.isEmpty {
            displayCriterionCache = leaf
            return leaf
        }
        let answer: String
        switch components.count - 1 {
        case 1:
            answer = Bundle.main.localizedString(
                forKey: "(No Country)", value: "", table: nil)
        case 2:
            answer = Bundle.main.localizedString(
                forKey: "(No State)", value: "", table: nil)
        case 3:
            answer = Bundle.main.localizedString(
                forKey: "(No City)", value: "", table: nil)
        case 4:
            answer = Bundle.main.localizedString(
                forKey: "(No Location)", value: "", table: nil)
        default:
            answer = "(--)"
        }
        displayCriterionCache = answer
        return answer
    }
    /// Measured -[PlaceFilter predicate] (0x80e08): a nil or
    /// empty criterion answers the constant empty-place format
    /// (the CFString 0x5dc300) - "(imagePlace == NULL) OR
    /// (imagePlace.@count == 0) OR (imagePlace CONTAINS
    /// '|||')"; anything else funnels through the model-key
    /// builder over "imagePlace", the datatype 6 and the
    /// sensitive flag ON.
    override public var predicate: NSPredicate? {
        if let string = criterion as? String, !string.isEmpty {
            return NSPredicate.predicate(
                withModelKey: "imagePlace",
                dataType: 6,
                filterPredicateOperator: filterOperator,
                caseAndDiacriticSensitive: true,
                criterion: criterion)
        }
        return NSPredicate(
            format: "(imagePlace == NULL) OR (imagePlace.@count == 0) OR (imagePlace CONTAINS '|||')")
    }

}

/// Measured RatingFilter (the class struct 0x5fe0d8, the
/// classref slot 0x669f40): the star-rating filter.
public class RatingFilter: Filter {
    /// Measured +[RatingFilter filterClassModelKey] (0x80fc8):
    /// the CFString 0x5d97e0 "basic_rating".
    public override class func filterClassModelKey() -> String? {
        "basic_rating"
    }

    /// Measured +ratingFilterWithRating:operator: (0x80fd4):
    /// `[Filter filterWithModelKey:[self filterClassModelKey]
    /// filterOperator:op criterion:[NSNumber
    /// numberWithUnsignedInteger:rating]]`.
    public class func ratingFilter(withRating rating: Int, operator filterOperator: Int) -> Filter? {
        Filter.filter(
            withModelKey: filterClassModelKey() ?? "",
            filterOperator: filterOperator,
            criterion: NSNumber(value: rating))
    }

    ///
    /// Measured -[RatingFilter displayCriterion] (0x81064): the
    /// cache gate, then the rating switch over [criterion
    /// integerValue] - the star glyphs (the CFStrings
    /// 0x5dc440/0x5dc420/0x5dc400/0x5dc3e0/0x5dc3c0 for ratings
    /// 1..5, the two-byte glyph pair "\u{05}&" repeating), and
    /// the out-of-range ratings (0 or above 5) display the
    /// localized "None" (the CFString 0x5d8b40, value @"",
    /// table nil).
    override public var displayCriterion: String {
        if let cached = displayCriterionCache {
            return cached
        }
        let rating = (criterion as? NSNumber)?.intValue ?? 0
        let stars: String
        switch rating {
        case 1:
            stars = "\u{05}"
        case 2:
            stars = "\u{05}&"
        case 3:
            stars = "\u{05}&\u{05}"
        case 4:
            stars = "\u{05}&\u{05}&"
        case 5:
            stars = "\u{05}&\u{05}&\u{05}"
        default:
            stars = Bundle.main.localizedString(forKey: "None", value: "", table: nil)
        }
        displayCriterionCache = stars
        return stars
    }
}

/// Measured ColorTagFilter (the class struct 0x5fe0e0, the
/// classref slot 0x669f48).
public class ColorTagFilter: Filter {
    /// Measured +[ColorTagFilter filterClassModelKey] (0x8118c):
    /// the CFString 0x5d9800 "color_tag_index".
    public override class func filterClassModelKey() -> String? {
        "color_tag_index"
    }

    /// Measured +colorTagFilterWithTag:operator: (0x81198): the
    /// same funnel law as the rating filter with the tag number.
    public class func colorTagFilter(withTag tag: Int, operator filterOperator: Int) -> Filter? {
        Filter.filter(
            withModelKey: filterClassModelKey() ?? "",
            filterOperator: filterOperator,
            criterion: NSNumber(value: tag))
    }

    /// Measured -[ColorTagFilter displayCriterion] (0x81228): the
    /// +0x28 cache first (the cbnz at 0x81240); otherwise the
    /// shared provider's nameForColorTagId: over [[self criterion]
    /// integerValue] (the classref 0x669fd8 + the $shared send),
    /// a non-EMPTY answer caching itself and the empty one (a nil
    /// provider included) caching the main bundle's
    /// localizedStringForKey:@"None" (the CFString 0x5d8b40)
    /// value:@"" (0x5d23a0) table:nil.
    override public var displayCriterion: String {
        if let cached = displayCriterionCache {
            return cached
        }
        let tagId: Int
        if let number = criterion as? NSNumber {
            tagId = number.intValue
        } else if let string = criterion as? NSString {
            tagId = string.integerValue
        } else {
            tagId = 0
        }
        let name = ColorTaggingProvider.shared()?
            .name(forColorTagId: tagId) ?? ""
        let answer: String
        if !name.isEmpty {
            answer = name
        } else {
            answer = Bundle.main.localizedString(
                forKey: "None", value: "", table: nil)
        }
        displayCriterionCache = answer
        return answer
    }
}

/// Measured KeywordFilter (the class struct 0x5fe0e8, the
/// classref slot 0x669f50): the criterion is the "|"-separated
/// keyword full name.
public class KeywordFilter: Filter {
    /// Measured +[KeywordFilter filterClassModelKey] (0x81328):
    /// the CFString 0x5d9820 "content_keywords".
    public override class func filterClassModelKey() -> String? {
        "content_keywords"
    }

    /// Measured -[KeywordFilter defaultFilterOperator] (0x813b0):
    /// `mov x0, #0` - operator 0.
    public override func defaultFilterOperator() -> Int {
        0
    }

    /// Measured +keywordFilterWithKeywordFullName: (0x81334):
    /// `[Filter filterWithModelKey:[self filterClassModelKey]
    /// criterion:fullName]` (the no-operator funnel).
    public class func keywordFilter(withKeywordFullName fullName: String) -> Filter? {
        Filter.filter(withModelKey: filterClassModelKey() ?? "", criterion: fullName)
    }

    /// Measured -[KeywordFilter setCriterion:] (0x814dc): the
    /// parent-chain law - the hash reset FIRST, the nil/NSNull
    /// criterion becoming @"", the equal-skip on
    /// isEqualToString:, then the "parentFilter" KVO pair (the
    /// CFString 0x5dc180) bracketing the "|" split (the
    /// separator slot 0x5bcc70 -> the CFString 0x5d8b00), the
    /// leaf (lastObject) cached as the display criterion, the
    /// parent path (the components minus the last, joined by
    /// "|") recursively creating the parent through
    /// keywordFilterWithKeywordFullName: when non-empty, the
    /// parent stored at +0x38, and the "predicate" KVO pair
    /// bracketing the criterion store.
    override public func setCriterion(_ value: Any?) {
        hashCache = -1
        let newCriterion: Any?
        if value == nil || value is NSNull {
            newCriterion = ""
        } else {
            newCriterion = value
        }
        if let current = criterion as? String,
           let newString = newCriterion as? String,
           current == newString {
            return
        }
        willChangeValue(forKey: "parentFilter")
        let components = (newCriterion as? String ?? "").components(separatedBy: "|")
        let leaf = components.last ?? ""
        let parentComponents = components.dropLast()
        let parentPath = parentComponents.joined(separator: "|")
        let parent: Filter? = parentPath.isEmpty
            ? nil
            : KeywordFilter.keywordFilter(withKeywordFullName: parentPath)
        parentFilter = parent
        displayCriterionCache = leaf
        didChangeValue(forKey: "parentFilter")
        willChangeValue(forKey: "predicate")
        criterion = newCriterion
        didChangeValue(forKey: "predicate")
    }
    /// Measured -[KeywordFilter predicate] (0x813b8): a
    /// non-empty criterion funnels through the model-key
    /// builder over the class model key, the datatype 6 and
    /// the sensitive flag ON; the empty criterion picks the
    /// operator switch - the operators 0, 6 and 16 answer the
    /// constant empty-keywords format (the CFString 0x5dc460),
    /// the operators 1 and 17 the "(content_keywords.@count >
    /// 0)" format (0x5dc480), everything else the YES value
    /// predicate.
    override public var predicate: NSPredicate? {
        if let string = criterion as? String, !string.isEmpty {
            return NSPredicate.predicate(
                withModelKey: KeywordFilter.filterClassModelKey() ?? "",
                dataType: 6,
                filterPredicateOperator: filterOperator,
                caseAndDiacriticSensitive: true,
                criterion: criterion)
        }
        switch filterOperator {
        case 0, 6, 16:
            return NSPredicate(
                format: "(content_keywords == NULL) OR (content_keywords.@count == 0) OR (content_keywords.@count == 1 AND content_keywords CONTAINS '')")
        case 1, 17:
            return NSPredicate(format: "(content_keywords.@count > 0)")
        default:
            return NSPredicate(value: true)
        }
    }

}

/// Measured BoolFilter (the class struct 0x5fe0f0, the
/// classref slot 0x669f90 - the datatype-4 fallback of the
/// dispatch): the boolean filter.
public class BoolFilter: Filter {
    /// Measured -[BoolFilter setFilterOperator:] (0x81728): the
    /// displayCriterion cache clear and the hash reset (the
    /// stp at 0x81744 stores -1 at +0x20 and nil at +0x28),
    /// then the CLAMP - the ccmp/cset pair answers 12 for the
    /// operators 12 and 0 and 13 for anything else; an
    /// unchanged operator returns, otherwise the store at
    /// +0x10 rides setCriterion: with [NSNumber numberWithInt:
    /// (op == 12 || op == 0)] - the operator and the criterion
    /// cross-toggle through the Bool setCriterion: law below.
    override public func setFilterOperator(_ value: Int) {
        hashCache = -1
        displayCriterionCache = nil
        let clamped = (value == 12 || value == 0) ? 12 : 13
        if clamped == filterOperator {
            return
        }
        filterOperator = clamped
        setCriterion(NSNumber(value: (value == 12 || value == 0) ? 1 : 0))
    }

    /// Measured -[BoolFilter setCriterion:] (0x817b0): the hash
    /// reset and the cache clear, the boolValue probe (the
    /// respondsToSelector: send at 0x43b8e4 over the selref
    /// 0x657b88 - a nil criterion or a non-responding object
    /// answers NO), the [NSNumber numberWithBool:] wrap, the
    /// isEqual: skip against the current criterion, then the
    /// DIRECT operator store (value ? 12 : 13 - no recursion
    /// through setFilterOperator:) and the SUPER
    /// setCriterion: with the bool number (the msgSendSuper
    /// over the Filter superref).
    override public func setCriterion(_ value: Any?) {
        hashCache = -1
        displayCriterionCache = nil
        var bool = false
        if let object = value as AnyObject?,
           object.responds(to: Selector("boolValue")) {
            bool = object.boolValue ?? false
        }
        let number = NSNumber(value: bool)
        if let numberObject = number as? NSObject,
           let current = criterion as? NSObject,
           numberObject.isEqual(current) {
            return
        }
        filterOperator = bool ? 12 : 13
        super.setCriterion(number)
    }

    /// Measured -[BoolFilter displayCriterion] (0x818b8): the
    /// +0x28 cache; otherwise the localized "YES" (the key
    /// 0x5dc4e0) when the criterion responds to boolValue and
    /// answers non-zero, the localized "NO" (the key 0x5dc4c0)
    /// otherwise - each answer cached at +0x28.
    override public var displayCriterion: String {
        if let cached = displayCriterionCache {
            return cached
        }
        var bool = false
        if let object = criterion as AnyObject?,
           object.responds(to: Selector("boolValue")) {
            bool = object.boolValue ?? false
        }
        let key = bool ? "YES" : "NO"
        let answer = Bundle.main.localizedString(forKey: key, value: "", table: nil)
        displayCriterionCache = answer
        return answer
    }
}

/// Measured FloatFilter (the class struct 0x5fe120, the
/// superclass of the five EXIF float filters - NOT in the
/// dispatch array; the abstract float base).
public class FloatFilter: Filter {
    /// Measured -[FloatFilter hash] (0x819a0): the +0x20 cache
    /// gate, then the *31 mix over the filter key's hash, the
    /// DISPLAY criterion's hash and the parent filter's hash,
    /// plus the operator and the measured salt 0xe10781 - the
    /// hash rides the DISPLAY string, so the epsilon-close
    /// values hash together.
    override public var hash: Int {
        if hashCache != -1 {
            return hashCache
        }
        var value = (filterKey as NSObject?)?.hash ?? 0
        value = displayCriterion.hash &+ value &* 31
        let parentHash = (parentFilter as? NSObject)?.hash ?? 0
        value = parentHash &+ value &* 31
        value = filterOperator &+ value &* 31
        value &+= 0xe10781
        hashCache = value
        return value
    }

    /// Measured -[FloatFilter isEqual:] (0x81a60): the hash
    /// gate first, then the filter key equality, the operator
    /// equality, the DISPLAY criterion equality (the
    /// epsilon-insensitive compare - the raw criterion never
    /// takes part), and the parent equality (both nil answer
    /// YES, one nil answers NO).
    override public func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? FloatFilter else {
            return super.isEqual(object)
        }
        if hash != other.hash {
            return false
        }
        guard let key = filterKey, other.filterKey != nil,
              key.isEqual(other.filterKey) else { return false }
        if filterOperator != other.filterOperator {
            return false
        }
        if displayCriterion != other.displayCriterion {
            return false
        }
        let parent = parentFilter
        let otherParent = other.parentFilter
        if parent == nil && otherParent == nil {
            return true
        }
        if parent == nil || otherParent == nil {
            return false
        }
        return parent!.isEqual(otherParent)
    }

    /// Measured -[FloatFilter _epsilonForValue:] (0x81c28):
    /// the constant double 0.05 at 0x4a2e98 - the display
    /// rounding step.
    func epsilonForValue(_ value: Double) -> Double {
        0.05
    }

    /// Measured -[FloatFilter predicate] (0x81c34): the
    /// criterion's doubleValue; a ZERO value answers the null
    /// predicate over the constant integer zero object
    /// (0x602ea0) - the value's own operator rides
    /// nullPredicateForNULLValue:filterKey:. A non-zero value
    /// widens by the epsilon: the operators 3 and 5 build the
    /// plain predicate over the UPPER bound (the value plus
    /// the epsilon), the operators 2 and 4 over the LOWER
    /// bound (the value minus the epsilon); every other
    /// operator builds the PAIR - the lower predicate over the
    /// operator 4 and the upper over the 5 for the operator 1,
    /// the lower over the 2 and the upper over the 3 for the
    /// rest - OR-composed for the operator 1 and AND-composed
    /// otherwise (the initWithType: csel at 0x81f50).
    override public var predicate: NSPredicate? {
        let value = (criterion as? NSNumber)?.doubleValue ?? 0
        if value == 0 {
            return NSPredicate.nullPredicate(
                forNULLValue: NSNumber(value: 0),
                filterPredicateOperator: filterOperator,
                filterKey: filterKey)
        }
        let epsilon = epsilonForValue(value)
        let upper = value + epsilon
        switch filterOperator {
        case 3, 5:
            return NSPredicate.predicate(
                withFilterKey: filterKey,
                filterPredicateOperator: filterOperator,
                caseAndDiacriticSensitive: false,
                criterion: NSNumber(value: upper))
        case 2, 4:
            return NSPredicate.predicate(
                withFilterKey: filterKey,
                filterPredicateOperator: filterOperator,
                caseAndDiacriticSensitive: false,
                criterion: NSNumber(value: value - epsilon))
        default:
            let lowerOperator = filterOperator == 1 ? 4 : 2
            let upperOperator = filterOperator == 1 ? 5 : 3
            guard let lowerPredicate = NSPredicate.predicate(
                withFilterKey: filterKey,
                filterPredicateOperator: lowerOperator,
                caseAndDiacriticSensitive: false,
                criterion: NSNumber(value: value - epsilon)),
                let upperPredicate = NSPredicate.predicate(
                    withFilterKey: filterKey,
                    filterPredicateOperator: upperOperator,
                    caseAndDiacriticSensitive: false,
                    criterion: NSNumber(value: upper))
            else { return nil }
            let type: NSCompoundPredicate.LogicalType = filterOperator == 1 ? .or : .and
            return NSCompoundPredicate(
                type: type, subpredicates: [lowerPredicate, upperPredicate])
        }
    }
}

/// Measured EnumFilter (the class struct 0x5fe128, the
/// classref slot 0x669f98 - the datatype-3 fallback of the
/// dispatch): the abstract enum base.
public class EnumFilter: Filter {
    /// Measured -[EnumFilter displayCriterion] (0x828c8) -
    /// UNPORTED (m80).
}

/// Measured ApertureFilter (the class struct 0x5fe100): the
/// FloatFilter subclass for the aperture value.
public class ApertureFilter: FloatFilter {
    /// Measured +[ApertureFilter filterClassModelKey]
    /// (0x81fa8): the CFString 0x5dac00 "exp_aperture".
    public override class func filterClassModelKey() -> String? {
        "exp_aperture"
    }

    /// Measured -[ApertureFilter displayCriterion] (0x81fb4) -
    /// UNPORTED (m80).
}

/// Measured ShutterSpeedFilter (the class struct 0x5fe108): the
/// FloatFilter subclass for the shutter speed.
public class ShutterSpeedFilter: FloatFilter {
    /// Measured +[ShutterSpeedFilter filterClassModelKey]
    /// (0x82030): the CFString 0x5dada0 "exp_shutterspeed"
    /// (also one of the four nullValue override keys).
    public override class func filterClassModelKey() -> String? {
        "exp_shutterspeed"
    }

    /// Measured -[ShutterSpeedFilter displayCriterion]
    /// (0x8203c) - UNPORTED (m80).
}

/// Measured FocalLengthFilter (the class struct 0x5fe110): the
/// FloatFilter subclass for the focal length.
public class FocalLengthFilter: FloatFilter {
    /// Measured +[FocalLengthFilter filterClassModelKey]
    /// (0x8258c): the CFString 0x5dad20 "exp_focallength".
    public override class func filterClassModelKey() -> String? {
        "exp_focallength"
    }

    /// Measured -[FocalLengthFilter displayCriterion]
    /// (0x82598) - UNPORTED (m80).
}

/// Measured ExposureCompensationFilter (the class struct
/// 0x5fe118): the FloatFilter subclass for the exposure
/// compensation.
public class ExposureCompensationFilter: FloatFilter {
    /// Measured +[ExposureCompensationFilter
    /// filterClassModelKey] (0x826a0): the CFString 0x5dc500
    /// "exposurecompensation".
    public override class func filterClassModelKey() -> String? {
        "exposurecompensation"
    }

    /// Measured -[ExposureCompensationFilter displayCriterion]
    /// (0x826ac) - UNPORTED (m80).
}

/// Measured FlashCompensationFilter (the class struct
/// 0x5fe120, the classref slot 0x669f80): the FloatFilter
/// subclass for the flash compensation.
public class FlashCompensationFilter: FloatFilter {
    /// Measured +[FlashCompensationFilter filterClassModelKey]
    /// (0x827b4): the CFString 0x5dc520 "flashcompensation".
    public override class func filterClassModelKey() -> String? {
        "flashcompensation"
    }

    /// Measured -[FlashCompensationFilter displayCriterion]
    /// (0x827c0) - UNPORTED (m80).
}

/// Measured OrientationFilter (the class struct 0x5fe130): the
/// EnumFilter subclass for the image orientation.
public class OrientationFilter: EnumFilter {
    /// Measured +[OrientationFilter filterClassModelKey]
    /// (0x82d1c): the CFString 0x5d9ca0 "orientation".
    public override class func filterClassModelKey() -> String? {
        "orientation"
    }

    /// Measured -[OrientationFilter setCriterion:] (0x82d28),
    /// -[OrientationFilter compareFilter:] (0x82e3c),
    /// -[OrientationFilter orientation] (0x82f04) and
    /// -[OrientationFilter setOrientation:] (0x82f14) -
    /// UNPORTED (m80).
}

/// Measured DimensionsFilter (the class struct 0x5fe138): the
/// image-dimension filter.
public class DimensionsFilter: Filter {
    /// Measured +[DimensionsFilter filterClassModelKey]
    /// (0x82f24): the CFString 0x5dc540 "exp_dimensions".
    public override class func filterClassModelKey() -> String? {
        "exp_dimensions"
    }

    /// Measured -[DimensionsFilter setCriterion:] (0x82f30),
    /// -[DimensionsFilter compareFilter:] (0x8305c) and
    /// -[DimensionsFilter area] (0x83124) - UNPORTED (m80).
}

/// Measured DateFilter (the class struct 0x5fe0b8, the
/// classref slot 0x669fa0 - also the datatype-5 fallback of the
/// dispatch): the date filter with its formatter machinery.
// MARK: - DateFilter (m81, the measured 0x7f928..0x80814)

/// Measured +[NSObject(Additions) cast:] (0x177528): the
/// kindOf probe - `retain(argument)`, `[value
/// isKindOfClass:self]`, the value answered when it matches
/// and nil otherwise. The DateFilter setCriterion: rides
/// `[NSDate cast:]` to accept or reject the converted value.
extension NSObject {
    public static func cast(_ value: Any?) -> Self? {
        value as? Self
    }
}

public class DateFilter: Filter {
    /// Measured +[DateFilter filterClassModelKey] (0x7f928):
    /// the CFString 0x5da860 "exp_date".
    public override class func filterClassModelKey() -> String? {
        "exp_date"
    }

    /// The measured once-statics: +dateFilterModelKeys
    /// (0x7f934, the token 0x68dc08 holding the NSConstantArray
    /// 0x601ca0), +dateFormatterForDateFilterType: (0x7fa14, the
    /// array 0x68dc10 - three GMT formatters with the parse
    /// formats "yyyy", "yyyy-MM" and "yyyy-MM-dd"),
    /// +displayDateFormatterForDateFilterType: (0x7fc90, the
    /// array 0x68dc30 - "yyyy", "MMMM" and "EEEE dd") and
    /// +calendar (0x7fbe8, the Gregorian calendar with the GMT
    /// zone).
    private static let modelKeys: [String] = [
        "exp_date", "_date_yearMonth", "_date_year",
    ]
    private static let gmtTimeZone = TimeZone(abbreviation: "GMT")!

    private static let dateFormatters: [DateFormatter] = {
        ["yyyy", "yyyy-MM", "yyyy-MM-dd"].map { format in
            let formatter = DateFormatter()
            formatter.timeZone = gmtTimeZone
            formatter.dateFormat = format
            return formatter
        }
    }()

    private static let displayDateFormatters: [DateFormatter] = {
        ["yyyy", "MMMM", "EEEE dd"].map { format in
            let formatter = DateFormatter()
            formatter.timeZone = gmtTimeZone
            formatter.dateFormat = format
            return formatter
        }
    }()

    private static let filterCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = gmtTimeZone
        return calendar
    }()

    /// Measured +dateFilterModelKeys (0x7f934).
    public class func dateFilterModelKeys() -> [String] {
        modelKeys
    }

    /// Measured +dateFormatterForDateFilterType: (0x7fa14):
    /// the formatters array's indexed subscript.
    public class func dateFormatterForDateFilterType(_ dateType: Int) -> DateFormatter {
        dateFormatters[dateType]
    }

    /// Measured +displayDateFormatterForDateFilterType:
    /// (0x7fc90).
    public class func displayDateFormatterForDateFilterType(_ dateType: Int) -> DateFormatter {
        displayDateFormatters[dateType]
    }

    /// Measured +calendar (0x7fbe8): the Gregorian GMT
    /// calendar.
    public class func calendar() -> Calendar {
        filterCalendar
    }

    /// Measured +dateFilterWithDate:dateType: (0x7f97c): the
    /// jump table 0x5bb568 maps the type onto the model key -
    /// 0 -> "_date_year", 1 -> "_date_yearMonth", 2 ->
    /// "exp_date"; anything above 2 answers nil (the nil model
    /// key falls through the funnel to a nil filter). The
    /// dispatch then runs setDateType:, setFilterOperator:0
    /// and setCriterion: on the answered filter.
    public class func dateFilter(withDate date: Date?, dateType: Int) -> DateFilter? {
        let modelKey: String? = dateType <= 2
            ? ["_date_year", "_date_yearMonth", "exp_date"][dateType]
            : nil
        let filter = Self.filter(withModelKey: modelKey ?? "") as? DateFilter
        filter?.setDateType(dateType)
        filter?.setFilterOperator(0)
        filter?.setCriterion(date)
        return filter
    }

    /// The measured own ivars: _dateType +0x40 and _endDate
    /// +0x48 (the exclusive period end - the predicate's range
    /// upper bound).
    var dateType: Int = 0
    var endDate: Date?

    /// Measured -[DateFilter initWithFilterKey:] (0x7febc): the
    /// filter key's model key picks the date type - the
    /// isEqualToString: probes against "_date_yearMonth"
    /// (0x5dc080 -> 1) and "_date_year" (0x5dc0a0 -> 0, the
    /// csel at 0x7ff1c), anything else -> 2; then the
    /// initWithFilterKey:dateType: funnel.
    public required init?(filterKey: FilterKey?) {
        let type: Int
        switch filterKey?.modelKey {
        case "_date_yearMonth": type = 1
        case "_date_year": type = 0
        default: type = 2
        }
        self.dateType = type
        super.init(filterKey: filterKey)
    }

    /// Measured -[DateFilter initWithFilterKey:dateType:]
    /// (0x7fe64): the super initWithFilterKey: then
    /// setDateType: when the super answered.
    public convenience init?(filterKey: FilterKey?, dateType: Int) {
        self.init(filterKey: filterKey)
        self.setDateType(dateType)
    }

    /// Measured -[DateFilter setDateType:] (0x7ff54): the hash
    /// reset FIRST, then the store at +0x40 - no KVO pair.
    public func setDateType(_ value: Int) {
        hashCache = -1
        dateType = value
    }

    /// Measured -[DateFilter setCriterion:] (0x7ff6c): the hash
    /// reset, the date conversion (an NSString through the
    /// type's parse formatter, an NSNumber through
    /// dateWithTimeIntervalSince1970:, anything else through
    /// [NSDate cast:]; nil, the empty string and the constant
    /// number 0 stay untouched), the period normalization on
    /// the Gregorian GMT calendar (the template +1 unit and
    /// the flags by dateType: 0 - year, 1 - year|month, 2 -
    /// year|month|day; the components zeroed at hour, minute
    /// and second, the day one-ized unless the type is 2, the
    /// month one-ized when the type is 0), the skip when the
    /// stored criterion POINTER-equals the normalized date,
    /// the parentFilter KVO pair (only for the types above 0 -
    /// the child rides dateFilterWithDate:dateType: with the
    /// type 1 for the type 2 and 0 for the type 1), the
    /// _endDate store, the super setCriterion: with the
    /// NORMALIZED date, and the displayCriterion cache set
    /// from the display formatter.
    override public func setCriterion(_ value: Any?) {
        hashCache = -1
        let formatter = DateFilter.dateFormatterForDateFilterType(dateType)
        var probe: Any? = value
        let emptyMarker = (value as? String)?.isEmpty == true
        let zeroMarker = (value as? NSNumber)?.compare(0) == .orderedSame
        if value != nil && !emptyMarker && !zeroMarker {
            if let string = value as? String {
                probe = formatter.date(from: string)
            } else if let number = value as? NSNumber {
                probe = Date(timeIntervalSince1970: number.doubleValue)
            }
        }
        let theDate = NSDate.cast(probe) as Date?

        var normalized: Date?
        var shifted: Date?
        if let theDate = theDate {
            var template = DateComponents()
            var flags: Set<Calendar.Component> = []
            switch dateType {
            case 0:
                template.year = 1
                flags = [.year]
            case 1:
                template.month = 1
                flags = [.year, .month]
            case 2:
                template.day = 1
                flags = [.year, .month, .day]
            default:
                flags = [.year]
            }
            var components = DateFilter.filterCalendar.dateComponents(flags, from: theDate)
            components.hour = 0
            components.minute = 0
            components.second = 0
            if dateType != 2 {
                components.day = 1
            }
            if dateType == 0 {
                components.month = 1
            }
            normalized = DateFilter.filterCalendar.date(from: components)
            if let normalized = normalized {
                shifted = DateFilter.filterCalendar.date(
                    byAdding: template, to: normalized)
            }
        }

        if (criterion as? NSObject) === (normalized as NSDate?) {
            return
        }
        if dateType != 0 {
            willChangeValue(forKey: "parentFilter")
            let parent: Filter? = normalized != nil
                ? DateFilter.dateFilter(
                    withDate: normalized, dateType: dateType == 2 ? 1 : 0)
                : nil
            parentFilter = parent
            didChangeValue(forKey: "parentFilter")
        }
        endDate = shifted
        super.setCriterion(normalized)
        let displayFormatter = DateFilter.displayDateFormatterForDateFilterType(dateType)
        if let normalized = normalized {
            displayCriterionCache = displayFormatter.string(from: normalized)
        } else {
            displayCriterionCache = nil
        }
    }

    /// Measured -[DateFilter serializedCriterion] (0x80334):
    /// the type's parse formatter over the stored criterion,
    /// the nil answer becoming the empty string.
    override public var serializedCriterion: String {
        let formatter = DateFilter.dateFormatterForDateFilterType(dateType)
        if let date = criterion as? Date {
            return formatter.string(from: date)
        }
        return ""
    }

    /// Measured -[DateFilter predicate] (0x803e0): the base
    /// criterion (the normalized period START) and _endDate
    /// (the exclusive END) feed the operator switch. A nil
    /// criterion answers the null predicates for the operators
    /// 0 and 1, nil for the rest. A present criterion: 0 -
    /// "(exp_date >= %@) AND (exp_date < %@)", 1 - "(exp_date
    /// < %@) OR (exp_date >= %@)", 2 - "exp_date >= %@" with
    /// the start, 5 and 14 - "exp_date > %@" with the end, 4
    /// and 15 - "exp_date < %@" with the start, 3 -
    /// "exp_date < %@" with the end; the operators 6..12, 16,
    /// 17 and 99 raise the measured handler failure (the
    /// NSExceptionHandler currentHandler send, line 685/648 -
    /// "DateFilter should not be working with this filter
    /// operator : %@"); anything else answers nil.
    override public var predicate: NSPredicate? {
        let start = criterion as? Date
        let end = endDate
        let filterOperator = self.filterOperator
        guard let start = start, let end = end else {
            switch filterOperator {
            case 0:
                return NSPredicate(format: "(exp_date == (null))")
            case 1:
                return NSPredicate(format: "(exp_date != (null))")
            case 6...12, 16, 17, 99:
                fatalError(
                    "DateFilter should not be working with this filter operator : \(filterOperator)")
            default:
                return nil
            }
        }
        switch filterOperator {
        case 0:
            return NSPredicate(
                format: "(exp_date >= %@) AND (exp_date < %@)",
                start as NSDate, end as NSDate)
        case 1:
            return NSPredicate(
                format: "(exp_date < %@) OR (exp_date >= %@)",
                start as NSDate, end as NSDate)
        case 2:
            return NSPredicate(format: "exp_date >= %@", start as NSDate)
        case 6...12, 16, 17, 99:
            fatalError(
                "DateFilter should not be working with this filter operator : \(filterOperator)")
        case 5, 14:
            return NSPredicate(format: "exp_date > %@", end as NSDate)
        case 4, 15:
            return NSPredicate(format: "exp_date < %@", start as NSDate)
        case 3:
            return NSPredicate(format: "exp_date < %@", end as NSDate)
        default:
            return nil
        }
    }

    /// Measured -[DateFilter displayCriterion] (0x80784): the
    /// +0x28 cache when its length is above zero, otherwise
    /// the localized "--" (the key 0x5d4620 over the empty
    /// value).
    override public var displayCriterion: String {
        if let cached = displayCriterionCache, !cached.isEmpty {
            return cached
        }
        return Bundle.main.localizedString(forKey: "--", value: "", table: nil)
    }
}

/// Measured StringListFilter (the class struct 0x5fe140, the
/// classref slot 0x669fa8 - the datatype-6 fallback of the
/// dispatch): the list-valued filter.
public class StringListFilter: Filter {
    /// StringListFilter carries NO filterClassModelKey override
    /// (the metaclass method list is empty - the dispatch loop's
    /// isEqualToString: against the base's nil key never
    /// matches); the class routes only through the dispatch's
    /// datatype-6 fallback.
    ///
    /// Measured -[StringListFilter predicate] (0x83134): the
    /// criterion's LAST object drives the model-key builder at
    /// the datatype 6 with the sensitive flag ON and the
    /// filter's own operator; an empty or missing last object
    /// answers the constant format 0x5dc580 - "(%@ == NULL) OR
    /// (%@ == '')" - over the key's model key twice.
    /// -displayCriterion (0x83250) and -serializedCriterion
    /// (0x83344) - UNPORTED (m80/m82).
    override public var predicate: NSPredicate? {
        let lastObject = (criterion as? NSArray)?.lastObject
        let modelKey = filterKey?.modelKey ?? ""
        if let last = lastObject as? String, !last.isEmpty {
            return NSPredicate.predicate(
                withModelKey: modelKey,
                dataType: 6,
                filterPredicateOperator: filterOperator,
                caseAndDiacriticSensitive: true,
                criterion: last)
        }
        let format = String(format: "(%@ == NULL) OR (%@ == '')", modelKey, modelKey)
        return NSPredicate(format: format)
    }
}

/// Measured ImportDuplicateCheckerFilter (the class struct
/// 0x5fe140 range tail): NOT routed through the dispatch array
/// (its model key never matches the loop - the import
/// machinery creates it directly).
public class ImportDuplicateCheckerFilter: Filter {
    /// Measured +[ImportDuplicateCheckerFilter
    /// filterClassModelKey] (0x833d4): the CFString 0x5dc5c0
    /// "importDuplicateCheckState".
    public override class func filterClassModelKey() -> String? {
        "importDuplicateCheckState"
    }

    /// Measured -[ImportDuplicateCheckerFilter predicate]
    /// (0x833e0 with its block 0x83444): the BLOCK predicate -
    /// the evaluated object casts to NSDictionary (the
    /// classref 0x6697a8), the class model key's value through
    /// objectForKeyedSubscript:, a nil value answers NO, and
    /// the answer is the unsigned range test
    /// (integerValue - 1) < 2 - the states 1 and 2.
    /// -setActive: (0x834f0) and -isEqual: (0x83524) - UNPORTED (m80/m82).
    override public var predicate: NSPredicate? {
        let modelKey = type(of: self).filterClassModelKey()
        return NSPredicate { (evaluatedObject, _) in
            guard let dictionary = NSDictionary.cast(evaluatedObject) else {
                return false
            }
            guard let value = dictionary[modelKey ?? ""] else {
                return false
            }
            let integerValue: Int
            if let number = value as? NSNumber {
                integerValue = number.intValue
            } else if let string = value as? NSString {
                integerValue = string.integerValue
            } else {
                integerValue = 0
            }
            return integerValue >= 1 && integerValue <= 2
        }
    }
}

// MARK: - The measured FilterKeys registry (m80)

/// Measured FilterKeys (the class struct 0x66fd30, the classref
/// slot 0x669fb8): the shared filter-key registry. The measured
/// ivar layout: the all-keys array +0x8, the group dictionary
/// +0x10 (group name -> the key array), the model-key group
/// dictionary +0x18 (group name -> the model-key array), the
/// typed arrays +0x20 (stringKeys, the datatype-0 route),
/// +0x28 (numericalKeys, the datatype-1 route), +0x30
/// (booleanKeys, the datatype-3 route), +0x38 (dateKeys, the
/// datatype-4 route), +0x40 (hierarchyKeys, the datatype-6
/// route), +0x48 (listKeys, the datatype-5 route), the
/// expressions dictionary +0x50, the model-key dictionary +0x58
/// (filterKeyForModelKey:'s one-line subscript) and the
/// setup-done byte +0x60.
public final class FilterKeys: NSObject {
    /// Measured +defaultKeys (0x8635c): the singleton in the
    /// global slot 0x68dc80 - a non-nil slot answers, otherwise
    /// the new instance stores into it.
    private static let sharedInstance = FilterKeys()

    public class func defaultKeys() -> FilterKeys {
        FilterKeys.sharedInstance
    }

    /// Measured +defaultKeysContainsPropertyKey:inGroup:
    /// (0x863a0): the modelKeysInGroup: membership probe.
    public class func defaultKeysContainsPropertyKey(
        _ propertyKey: String, inGroup group: String
    ) -> Bool {
        FilterKeys.defaultKeys().modelKeysInGroup(group)?.contains(propertyKey) ?? false
    }

    /// The measured storage (the init build at 0x8643c..0x865e8:
    /// the fresh dictionaries and mutable arrays per slot).
    var allKeysStorage: [FilterKey] = []
    var groupsStorage: [String: [FilterKey]] = [:]
    var modelKeyGroupsStorage: [String: [String]] = [:]
    var stringKeysStorage: [FilterKey] = []
    var numericalKeysStorage: [FilterKey] = []
    var booleanKeysStorage: [FilterKey] = []
    var dateKeysStorage: [FilterKey] = []
    var hierarchyKeysStorage: [FilterKey] = []
    var listKeysStorage: [FilterKey] = []
    var expressionsStorage: [String: NSExpression] = [:]
    var keysByModelKey: [String: FilterKey] = [:]
    /// The measured setup-done byte (+0x60): _setupKeys guards
    /// on it (the ldrb/tbnz at 0x8664c) - a second run returns.
    var setupDone = false

    /// Measured -init (0x8643c): the fresh storage, then
    /// _setupKeys.
    public override init() {
        super.init()
        _setupKeys()
    }

    /// Measured -_addKey: (0x882f8): the nil-groups forward.
    func addKey(_ key: FilterKey) {
        addKey(key, forGroups: nil)
    }

    /// Measured -_addKey:forGroups: (0x88300): the datatype
    /// routing - the `sub x8, x0, #0x1` at 0x8836c indexes the
    /// mask and the jump table by DATATYPE MINUS ONE: the mask
    /// 0x7b at 0x88378 passes the datatypes 1, 2, 4, 5, 6 and 7
    /// (and the `cmp x8, #0x6 / b.hi` caps the index at 6, so
    /// anything above 7 falls out), the jump table 0x4a2ea0
    /// maps them to the typed ivars - dt1 -> +0x20 stringKeys,
    /// dt2 -> +0x28 numericalKeys, dt4 -> +0x30 booleanKeys,
    /// dt5 -> +0x38 dateKeys, dt6 -> +0x48 listKeys and dt7 ->
    /// +0x40 hierarchyKeys; the datatypes 3 (the enum keys) and
    /// anything above 7 do NOT route. Then the group
    /// registration (the two dictionaries - the group gains the
    /// key and the model key), the all-keys append, the
    /// NSExpression expressionForKeyPath: store and the
    /// model-key dictionary store.
    func addKey(_ key: FilterKey, forGroups groups: [String]?) {
        let datatype = key.datatype
        let index = datatype - 1
        if index >= 0 && index <= 6 && (0x7b >> index) & 1 == 1 {
            switch index {
            case 0: stringKeysStorage.append(key)
            case 1: numericalKeysStorage.append(key)
            case 3: booleanKeysStorage.append(key)
            case 4: dateKeysStorage.append(key)
            case 5: listKeysStorage.append(key)
            case 6: hierarchyKeysStorage.append(key)
            default: break
            }
        }
        if let groups = groups {
            for group in groups {
                if groupsStorage[group] == nil { groupsStorage[group] = [] }
                groupsStorage[group]?.append(key)
                if modelKeyGroupsStorage[group] == nil { modelKeyGroupsStorage[group] = [] }
                modelKeyGroupsStorage[group]?.append(key.modelKey)
            }
        }
        allKeysStorage.append(key)
        expressionsStorage[key.modelKey] = NSExpression(forKeyPath: key.modelKey)
        keysByModelKey[key.modelKey] = key
    }

    /// Measured -_setupKeys (0x8661c): the setup-done guard,
    /// then the measured 89-key table - each entry the
    /// filterKeyWithModelKey: funnel over the model key, the
    /// datatype and the operators dictionary (the four custom
    /// dictionaries measured: color_tag_index, content_keywords,
    /// exp_shutterspeed, exp_aperture; every other key takes the
    /// standard tables), then the _addKey:forGroups: with the
    /// group constants. The shared group arrays the binary
    /// builds at the head (0x86658..0x86730) flatten into the
    /// per-entry group lists.
    func _setupKeys() {
        guard !setupDone else { return }
        setupDone = true
        var key: FilterKey
        key = FilterKey(modelKey: "rowid", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "imagePlace", datatype: 7, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_dimensions", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "orientation", datatype: 3, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "_textSearch", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria"])
        key = FilterKey(modelKey: "displayName", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "imageFileName", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "relativePath", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCacheExtra"])
        key = FilterKey(modelKey: "macRoot", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCacheExtra"])
        key = FilterKey(modelKey: "folderPath", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "isInsideCatalog", datatype: 4, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "isTrashed", datatype: 4, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "isCloud", datatype: 4, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "isCloudOnly", datatype: 4, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "isTransient", datatype: 4, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "isGeoTagged", datatype: 4, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "gpsLatitude", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCacheExtra"])
        key = FilterKey(modelKey: "gpsLongitude", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCacheExtra"])
        key = FilterKey(modelKey: "rawFileQuickHash", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "rawFileFullHash", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "rawMetadataModificationDate", datatype: 5, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_date", datatype: 5, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "_date_yearMonth", datatype: 5, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria"])
        key = FilterKey(modelKey: "_date_year", datatype: 5, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria"])
        key = FilterKey(modelKey: "basic_rating", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "color_tag_index", datatype: 2, operatorsByDisplay: [0: "is", 1: "is not"])
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "content_keywords", datatype: 7, operatorsByDisplay: [0: "equals", 1: "is not equal to", 6: "contains", 8: "does not contain"])
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_format", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_shutterspeed", datatype: 2, operatorsByDisplay: [0: "is", 4: "is faster than", 3: "is faster than or equal to", 5: "is slower than", 2: "is slower than or equal to"])
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_aperture", datatype: 2, operatorsByDisplay: [0: "is", 4: "is wider than", 3: "is wider than or equal to", 5: "is narrower than", 2: "is narrower than or equal to"])
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "iso", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_focallength", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_whitebalance", datatype: 3, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_flashmode", datatype: 3, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "flashcompensation", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_drivemode", datatype: 3, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_exposureprog", datatype: 3, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_exposuremode", datatype: 3, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exposurecompensation", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "exp_meteringmode", datatype: 3, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "isProcessed", datatype: 4, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "isModified", datatype: 4, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "camera_make", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "camera_model", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "camera_serial", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "camera_owner", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "camera_lens", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_creator", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_creatorstitle", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_address", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_city", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_state_province", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_postalcode", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_country", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_phones", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_emails", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "contact_websites", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "content_headline", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "content_description", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "content_category", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "content_supplementalcategories", datatype: 6, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "content_subjectcode", datatype: 6, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "content_descriptionwriter", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "image_intellectualgenre", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "image_scene", datatype: 6, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "image_location", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "image_city", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "image_state", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "image_country", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "image_isocountrycode", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "status_title", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "status_jobidentifier", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "status_instructions", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "status_provider", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "status_source", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "status_copyrightnotice", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "status_usageterms", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "getty_personality", datatype: 6, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "getty_originalfilename", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "getty_parentmeid", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "multishot_sequenceid", datatype: 1, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "multishot_type", datatype: 3, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "multishot_count", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "multishot_total", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "width", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "height", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "file_size", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "importDuplicateCheckState", datatype: 2, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_VariantMetadataCache"])
        key = FilterKey(modelKey: "isAnnotated", datatype: 4, operators: nil)
        addKey(key, forGroups: ["kFilterKeysGroup_SearchCriteria", "kFilterKeysGroup_MetadataStatistics", "kFilterKeysGroup_VariantMetadataCache"])
    }

    /// Measured -allKeys (0x885c8): the +0x8 array sorted with
    /// filterKeyCompare:.
    public var allKeys: [FilterKey] {
        allKeysStorage.sorted { $0.filterKeyCompare($1) < 0 }
    }

    /// Measured -keysInGroup: (0x885d8): the +0x10 dictionary's
    /// valueForKey: over the group, sorted with
    /// filterKeyCompare: - an unregistered group answers NIL
    /// (the sortedArrayUsingSelector: send on the nil
    /// valueForKey: result).
    public func keysInGroup(_ group: String) -> [FilterKey]? {
        groupsStorage[group]?.sorted { $0.filterKeyCompare($1) < 0 }
    }

    /// Measured -modelKeysInGroup: (0x88628): the +0x18
    /// dictionary's valueForKey: TAIL - the RAW registration
    /// order array, no sort; an unregistered group answers nil.
    public func modelKeysInGroup(_ group: String) -> [String]? {
        modelKeyGroupsStorage[group]
    }

    /// Measured -stringKeys (0x88630): the +0x20 array sorted.
    public var stringKeys: [FilterKey] {
        stringKeysStorage.sorted { $0.filterKeyCompare($1) < 0 }
    }

    /// Measured -numericalKeys (0x88640): the +0x28 array
    /// sorted.
    public var numericalKeys: [FilterKey] {
        numericalKeysStorage.sorted { $0.filterKeyCompare($1) < 0 }
    }

    /// Measured -booleanKeys (0x88650): the +0x30 array sorted.
    public var booleanKeys: [FilterKey] {
        booleanKeysStorage.sorted { $0.filterKeyCompare($1) < 0 }
    }

    /// Measured -dateKeys (0x88660): the +0x38 array sorted.
    public var dateKeys: [FilterKey] {
        dateKeysStorage.sorted { $0.filterKeyCompare($1) < 0 }
    }

    /// Measured -hierarchyKeys (0x88670): the +0x40 array
    /// sorted.
    public var hierarchyKeys: [FilterKey] {
        hierarchyKeysStorage.sorted { $0.filterKeyCompare($1) < 0 }
    }

    /// Measured -listKeys (0x88680): the +0x48 array sorted.
    public var listKeys: [FilterKey] {
        listKeysStorage.sorted { $0.filterKeyCompare($1) < 0 }
    }

    /// Measured -expressionForKey: (0x88690): the +0x50
    /// dictionary's keyed subscript.
    public func expressionForKey(_ modelKey: String) -> NSExpression? {
        expressionsStorage[modelKey]
    }

    /// Measured -filterKeyForModelKey: (0x88698): the +0x58
    /// dictionary's keyed subscript - the one-line law.
    public func filterKeyForModelKey(_ modelKey: String) -> FilterKey? {
        keysByModelKey[modelKey]
    }

    /// Measured -filterKeyForDBModelKey: (0x886a0): the db model
    /// key dictionary's allKeysForObject: reverse lookup (the
    /// first answer wins, the db key itself the fallback), then
    /// filterKeyForModelKey:.
    public func filterKeyForDBModelKey(_ dbModelKey: String) -> FilterKey? {
        let modelKey = FilterKey.dbModelKeyOverrides
            .first { $0.value == dbModelKey }?.key ?? dbModelKey
        return filterKeyForModelKey(modelKey)
    }
}

// MARK: - NSPredicate(Filter) - the measured category (m83, 0x1f4c3c..0x1f5f98)

extension NSPredicate {
    /// The vararg nil rendering: Foundation parses a nil %@
    /// argument as the nil constant - the textual "nil"
    /// substitution answers the same parse (the Swift argument
    /// array cannot carry a nil through the CVarArg bridge).
    private static func filterPredicate(
        withFormat format: String, _ arguments: [Any?]
    ) -> NSPredicate? {
        var resolved = format
        var values: [Any] = []
        for argument in arguments {
            if let argument = argument {
                values.append(argument)
            } else if let range = resolved.range(of: "%@") {
                resolved.replaceSubrange(range, with: "nil")
            }
        }
        return NSPredicate(format: resolved, argumentArray: values)
    }

    /// Measured +predicateWithFilterKey:filterPredicateOperator:
    /// caseAndDiacriticSensitive:criterion: (0x1f4c3c): the
    /// funnel through the key's model key and datatype.
    public static func predicate(
        withFilterKey filterKey: FilterKey?,
        filterPredicateOperator: Int,
        caseAndDiacriticSensitive: Bool,
        criterion: Any?
    ) -> NSPredicate? {
        guard let filterKey = filterKey else { return nil }
        return predicate(
            withModelKey: filterKey.modelKey,
            dataType: filterKey.datatype,
            filterPredicateOperator: filterPredicateOperator,
            caseAndDiacriticSensitive: caseAndDiacriticSensitive,
            criterion: criterion)
    }

    /// Measured +predicateOperatorFromFilterOperator:
    /// caseAndDiacriticSensitive: (0x1f5600): the jump table
    /// 0x4a32b8 (the byte offsets scaled by 4) over the
    /// operator strings - the operators 0, 1, 12 and 13 answer
    /// "==", 2 ">=", 3 "<=", 4 and 15 "<", 5 and 14 ">", 6 and
    /// 8 "CONTAINS" with the [cd] suffix unless the sensitive
    /// flag is set, 7 answers nil, 9 "BEGINSWITH", 10
    /// "ENDSWITH", 11 "BETWEEN", 16 and 17 "LIKE" with the same
    /// suffix law.
    public static func predicateOperator(
        fromFilterOperator filterOperator: Int,
        caseAndDiacriticSensitive: Bool
    ) -> String? {
        let suffix = caseAndDiacriticSensitive ? "" : "[cd]"
        switch filterOperator {
        case 0, 1, 12, 13: return "=="
        case 2: return ">="
        case 3: return "<="
        case 4, 15: return "<"
        case 5, 14: return ">"
        case 6, 8: return "CONTAINS" + suffix
        case 7: return nil
        case 9: return "BEGINSWITH" + suffix
        case 10: return "ENDSWITH" + suffix
        case 11: return "BETWEEN"
        case 16, 17: return "LIKE" + suffix
        default: return nil
        }
    }

    /// Measured +predicateWithModelKey:dataType:
    /// filterPredicateOperator:caseAndDiacriticSensitive:
    /// criterion: (0x1f4cf4): the datatype-keyed builder. The
    /// negated set - the mask 0x22102 over the operators
    /// {1, 8, 13, 17} (the bits 2^17 + 2^13 + 2^8 + 2^1) -
    /// picks the NOT-prefixed format. The
    /// datatypes 2 and 3 (numerical and enum): a criterion
    /// responding to doubleValue builds "%K <op> %f" with the
    /// double value, anything else the %@ fallback; the
    /// datatypes 1 and 5 (string and date): the criterion
    /// wrapped %@ then the backslash and asterisk escapes,
    /// "%K <op> %@" - a nil criterion falls through with the
    /// nil argument; the datatype 4 (boolean): the nil
    /// criterion builds "%K == %@" over the hardcoded operator
    /// 12, a non-responding criterion becomes the number
    /// (op == 12 ? 1 : 0), a responding one flips the operator
    /// to 12 or 13 by its boolValue, both "%K <op> %d"; the
    /// datatypes 6 and 7 (string list and hierarchy): the
    /// SUBQUERY format over the count, the LIKE operator (16)
    /// escaping a string criterion's backslashes and
    /// asterisks first, the negated set OR-composing the
    /// "%K == NULL" fallback; the datatype 0 and anything
    /// above 7 answer nil.
    public static func predicate(
        withModelKey modelKey: String,
        dataType: Int,
        filterPredicateOperator: Int,
        caseAndDiacriticSensitive: Bool,
        criterion: Any?
    ) -> NSPredicate? {
        let op = filterPredicateOperator
        let negated = op < 18 && [1, 8, 13, 17].contains(op)
        switch dataType {
        case 2, 3:
            if let object = criterion as? NSObject,
               object.responds(to: Selector(("doubleValue"))) {
                let doubleValue: Double
                if let number = object as? NSNumber {
                    doubleValue = number.doubleValue
                } else if let string = object as? NSString {
                    doubleValue = string.doubleValue
                } else {
                    doubleValue = 0
                }
                let operatorString = predicateOperator(
                    fromFilterOperator: op,
                    caseAndDiacriticSensitive: caseAndDiacriticSensitive)
                let format = String(
                    format: negated ? "NOT %%K %@ %%f" : "%%K %@ %%f",
                    operatorString ?? "(null)")
                return filterPredicate(
                    withFormat: format, [modelKey, doubleValue])
            }
            let fallbackOperator = predicateOperator(
                fromFilterOperator: op,
                caseAndDiacriticSensitive: caseAndDiacriticSensitive)
            let fallbackFormat = String(
                format: negated ? "NOT %%K %@ %%@" : "%%K %@ %%@",
                fallbackOperator ?? "(null)")
            return filterPredicate(withFormat: fallbackFormat, [modelKey, criterion])
        case 1, 5:
            var escaped: String?
            if let criterion = criterion {
                escaped = String(describing: criterion)
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "*", with: "\\*")
            }
            let operatorString = predicateOperator(
                fromFilterOperator: op,
                caseAndDiacriticSensitive: caseAndDiacriticSensitive)
            let format = String(
                format: negated ? "NOT %%K %@ %%@" : "%%K %@ %%@",
                operatorString ?? "(null)")
            return filterPredicate(withFormat: format, [modelKey, escaped])
        case 4:
            guard let object = criterion as? NSObject else {
                let operatorString = predicateOperator(
                    fromFilterOperator: 12,
                    caseAndDiacriticSensitive: caseAndDiacriticSensitive)
                let format = String(format: "%%K %@ %%@", operatorString ?? "(null)")
                return filterPredicate(withFormat: format, [modelKey, nil])
            }
            var effectiveOperator = op
            var boolArgument = op == 12 ? 1 : 0
            if object.responds(to: Selector(("boolValue"))) {
                let boolValue: Bool
                if let number = object as? NSNumber {
                    boolValue = number.boolValue
                } else if let string = object as? NSString {
                    boolValue = string.boolValue
                } else {
                    boolValue = false
                }
                effectiveOperator = boolValue ? 12 : 13
                boolArgument = boolValue ? 1 : 0
            }
            let operatorString = predicateOperator(
                fromFilterOperator: effectiveOperator,
                caseAndDiacriticSensitive: caseAndDiacriticSensitive)
            let format = String(format: "%%K %@ %%d", operatorString ?? "(null)")
            return filterPredicate(withFormat: format, [modelKey, boolArgument])
        case 6, 7:
            let operatorString = predicateOperator(
                fromFilterOperator: op,
                caseAndDiacriticSensitive: caseAndDiacriticSensitive)
            let format = String(
                format: negated
                    ? "SUBQUERY(%%K, $x, $x %@ %%@).@count == 0"
                    : "SUBQUERY(%%K, $x, $x %@ %%@).@count > 0",
                operatorString ?? "(null)")
            var listCriterion: Any? = criterion
            if op == 16, let string = criterion as? String {
                listCriterion = string
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "*", with: "\\*")
            }
            let subqueryPredicate = filterPredicate(
                withFormat: format, [modelKey, listCriterion])
            if negated, let subquery = subqueryPredicate {
                let nullPredicate = filterPredicate(
                    withFormat: "%K == NULL", [modelKey])
                if let nullPredicate = nullPredicate {
                    return NSCompoundPredicate(
                        orPredicateWithSubpredicates: [subquery, nullPredicate])
                }
            }
            return subqueryPredicate
        default:
            return nil
        }
    }

    /// Measured +nullPredicateForNULLValue:
    /// filterPredicateOperator:filterKey: (0x1f5424): the
    /// nil-side predicate over the operator (the AND mask
    /// 0x20032 - the operators 1, 4, 5 and 17 answer 1,
    /// everything else 0) and the value-side predicate over
    /// the adjusted operator (16 becomes 0, 17 becomes 1),
    /// AND-composed for the mask operators and OR-composed
    /// otherwise.
    public static func nullPredicate(
        forNULLValue value: Any?,
        filterPredicateOperator: Int,
        filterKey: FilterKey?
    ) -> NSPredicate? {
        let op = filterPredicateOperator
        let andComposition = op <= 17 && [1, 4, 5, 17].contains(op)
        let nilOperator = andComposition ? 1 : 0
        let valueOperator = op == 16 ? 0 : (op == 17 ? 1 : op)
        guard let nilSide = predicate(
            withFilterKey: filterKey,
            filterPredicateOperator: nilOperator,
            caseAndDiacriticSensitive: false,
            criterion: nil),
            let valueSide = predicate(
                withFilterKey: filterKey,
                filterPredicateOperator: valueOperator,
                caseAndDiacriticSensitive: false,
                criterion: value)
        else { return nil }
        if andComposition {
            return NSCompoundPredicate(
                andPredicateWithSubpredicates: [nilSide, valueSide])
        }
        return NSCompoundPredicate(
            orPredicateWithSubpredicates: [nilSide, valueSide])
    }

    /// Measured +nullEqualityPredicateForNULLValue:filterKey:
    /// filterPredicateOperator:criterion: (0x1f52e8): the
    /// operator-0 nil-side predicate OR-composed with the
    /// operator's own criterion predicate.
    public static func nullEqualityPredicate(
        forNULLValue value: Any?,
        filterKey: FilterKey?,
        filterPredicateOperator: Int,
        criterion: Any?
    ) -> NSPredicate? {
        guard let nilSide = predicate(
            withFilterKey: filterKey,
            filterPredicateOperator: 0,
            caseAndDiacriticSensitive: false,
            criterion: nil),
            let valueSide = predicate(
                withFilterKey: filterKey,
                filterPredicateOperator: filterPredicateOperator,
                caseAndDiacriticSensitive: false,
                criterion: criterion)
        else { return nil }
        return NSCompoundPredicate(
            orPredicateWithSubpredicates: [nilSide, valueSide])
    }

    /// Measured +stringCanBeInterpretedAsInteger: (0x1f5f98):
    /// the inverted decimal digit character set (the
    /// decimalDigitCharacterSet at 0x4465c0); a first
    /// non-digit character (the rangeOfCharacterFromSet:
    /// 0x45c4c0 against NSNotFound) answers NO, an all-digit
    /// string answers whether it holds at least one character.
    public static func stringCanBeInterpretedAsInteger(_ string: String?) -> Bool {
        guard let string = string else { return false }
        if string.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) != nil {
            return false
        }
        return !string.isEmpty
    }

    /// Measured +generalTextPredicateWithSearchString:
    /// filterPredicateOperator: (0x1f5730): the search engine.
    /// A nil or empty search string answers nil. The NSScanner
    /// walk (0x1f5da0..0x1f5eb0) splits the string on the
    /// character set of the quote and the space (the CFString
    /// 0x5f5880) with the quote pairing - the character 0x22
    /// toggles the mode, an OPENING quote DISCARDS the token
    /// scanned before it, a CLOSING quote keeps the quoted
    /// phrase as one word (the scanString: 0x45ffa0), a space
    /// token skips one delimiter character ahead; the words
    /// accumulate in order. The composition (0x1f57e8..):
    /// EVERY word builds its predicates over the string keys
    /// MINUS the _textSearch key (the removeObject: 0x45dd80)
    /// at the datatype 1, over the hierarchy keys at the
    /// datatype 7 - both with the PASSED operator and the
    /// insensitive flag - and, when the word parses as an
    /// integer with a NON-ZERO integerValue, the
    /// NSComparisonPredicate keyExpression == integerValue
    /// pairs (the type 4, the direct modifier) over the
    /// numerical keys through the registry's
    /// expressionForKey:. EVERY predicate lands in ONE flat
    /// array OR-composed (the orPredicateWithSubpredicates:
    /// 0x459080); an empty array answers nil.
    public static func generalTextPredicate(
        withSearchString searchString: String?,
        filterPredicateOperator: Int
    ) -> NSPredicate? {
        guard let searchString = searchString, !searchString.isEmpty else {
            return nil
        }
        let delimiters: Set<Character> = ["\"", " "]
        var words: [String] = []
        var location = searchString.startIndex
        var inQuote = false
        while location < searchString.endIndex {
            let token: String
            let stop: String.Index
            if inQuote {
                if let found = searchString[location...].firstIndex(of: "\"") {
                    stop = found
                } else {
                    stop = searchString.endIndex
                }
            } else {
                if let found = searchString[location...].firstIndex(where: {
                    delimiters.contains($0)
                }) {
                    stop = found
                } else {
                    stop = searchString.endIndex
                }
            }
            token = String(searchString[location..<stop])
            location = stop
            if location < searchString.endIndex, searchString[location] == "\"",
               let quoteEnd = searchString.index(location, offsetBy: 1, limitedBy: searchString.endIndex) {
                inQuote.toggle()
                location = quoteEnd
                if !inQuote, !token.isEmpty {
                    words.append(token)
                }
            } else {
                if !token.isEmpty {
                    words.append(token)
                }
                if location < searchString.endIndex,
                   let next = searchString.index(location, offsetBy: 1, limitedBy: searchString.endIndex) {
                    location = next
                }
            }
        }
        let registry = FilterKeys.defaultKeys()
        var stringKeys = registry.stringKeys
        if let textSearchKey = registry.filterKeyForModelKey("_textSearch") {
            stringKeys.removeAll { $0 == textSearchKey }
        }
        var predicates: [NSPredicate] = []
        for word in words {
            for key in stringKeys {
                if let predicate = predicate(
                    withModelKey: key.modelKey,
                    dataType: 1,
                    filterPredicateOperator: filterPredicateOperator,
                    caseAndDiacriticSensitive: false,
                    criterion: word) {
                    predicates.append(predicate)
                }
            }
            for key in registry.hierarchyKeys {
                if let predicate = predicate(
                    withModelKey: key.modelKey,
                    dataType: 7,
                    filterPredicateOperator: filterPredicateOperator,
                    caseAndDiacriticSensitive: false,
                    criterion: word) {
                    predicates.append(predicate)
                }
            }
            if stringCanBeInterpretedAsInteger(word) {
                let integerValue = (word as NSString).integerValue
                if integerValue != 0 {
                    for key in registry.numericalKeys {
                        if let keyExpression = registry.expressionForKey(key.modelKey) {
                            predicates.append(NSComparisonPredicate(
                                leftExpression: keyExpression,
                                rightExpression: NSExpression(
                                    forConstantValue: NSNumber(value: integerValue)),
                                modifier: .direct,
                                type: .equalTo,
                                options: []))
                        }
                    }
                }
            }
        }
        guard !predicates.isEmpty else { return nil }
        return NSCompoundPredicate(orPredicateWithSubpredicates: predicates)
    }
}
