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

/// The FilterKey stand-in the base Filter class sends to.
///
/// The real `FilterKey` (the class at 0x849c4, the ivar type
/// T@"FilterKey") carries modelKey, datatype and operators (the
/// measured real initializer -initWithModelKey:dataType:operators:
/// at 0x84cec) and answers the sends the base class makes:
/// modelKey (0x4572c0 selref), datatype (0x446240 selref),
/// operators (0x459020 selref), convertValue: (0x444de0 selref)
/// and displayValueForOperator: (0x448460 selref - the
/// description call site 0x7ee20). The real implementations are
/// unported (m79); this stand-in keeps the three stored
/// properties the measured real initializer names, and flattens
/// the two unmeasured sends: `convertValue(_:)` answers its
/// value unchanged and `displayValueForOperator(_:)` answers the
/// raw operator number (the real operator display table rides
/// with the m79 registry).
public final class FilterKey: NSObject {
    /// The model key (the real -modelKey 0x84ea4 reads the
    /// stored model key).
    public let modelKey: String

    /// The datatype (the real -initWithModelKey:dataType:operators:
    /// 0x84cec stores it; the base class switches on it - the
    /// setSerializedCriterion: bitmask 0xe2/0xc, the
    /// defaultFilterOperator 16-preference, the nullValue table).
    public let datatype: Int

    /// The operators (the real initializer's third stored
    /// argument; the base class reads first/containsObject: 16).
    public let operators: [Int]

    /// Measured stand-in for the real
    /// -initWithModelKey:dataType:operators: (0x84cec): the three
    /// stored arguments.
    public init(modelKey: String, datatype: Int, operators: [Int]) {
        self.modelKey = modelKey
        self.datatype = datatype
        self.operators = operators
        super.init()
    }

    /// Unported stand-in for the real -hash (the FilterKey class
    /// 0x849c4 is unmeasured): the model key's hash.
    override public var hash: Int {
        modelKey.hashValue
    }

    /// Unported stand-in for the real -isEqual: (unmeasured): the
    /// three stored properties compare.
    override public func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? FilterKey else { return false }
        return modelKey == other.modelKey
            && datatype == other.datatype
            && operators == other.operators
    }

    /// Unported stand-in for the real -convertValue: (the send
    /// site 0x7f040 in setCriterion:): the value passes through
    /// unchanged.
    public func convertValue(_ value: Any?) -> Any? {
        value
    }

    /// Unported stand-in for the real -displayValueForOperator:
    /// (the send site 0x7ee20 in description): the raw operator
    /// number as its display string.
    public func displayValueForOperator(_ filterOperator: Int) -> String {
        String(filterOperator)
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
    private var hashCache: Int = -1

    /// Measured _displayCriterion (the ivar +0x28): the lazy
    /// displayCriterion cache; setCriterion: and
    /// setSerializedCriterion:'s tail clear it.
    private var displayCriterionCache: String?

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
    /// `mov x0, #0; ret` - the base class answers the model key
    /// constant 0. The subclasses override this with their own
    /// constants (the m78 dispatch).
    public class func filterClassModelKey() -> Int {
        0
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
    /// (0x7e304): the head takes [filterKey modelKey], checks
    /// it isKindOfClass:NSString, then walks the ~13-class
    /// dispatch chain mapping model keys to the subclasses
    /// (DateFilter 0x7f928 ... ImportDuplicateCheckerFilter
    /// 0x833d4). The chain is unported (m78); the base answers
    /// the receiving class so the funnel below instantiates it.
    public class func filterClassForFilterKey(_ filterKey: FilterKey?) -> Filter.Type {
        self
    }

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

    /// Measured -predicate (0x7f44c, the readonly NSPredicate
    /// property): UNPORTED - the m78 surface. The measured shape:
    /// the class null value, the filterOperator switch (the
    /// operators 0, 1, 16, 3, 4, 13 measured in the dispatch),
    /// the helper sends $nullPredicateForNULLValue:
    /// filterPredicateOperator:filterKey: (0x458520),
    /// $predicateWithFilterKey:filterPredicateOperator:
    /// caseAndDiacriticSensitive:criterion: (0x45aee0) and
    /// $nullEqualityPredicateForNULLValue:filterKey:
    /// filterPredicateOperator:criterion: (0x458500), and the
    /// parentFilter AND-composition
    /// ($andPredicateWithSubpredicates: 0x43fa40).
}
