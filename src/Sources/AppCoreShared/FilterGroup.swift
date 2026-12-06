import Foundation

/// The measured FilterGroup (milestone 87 - the class struct
/// 0x66fc40, super NSObject, instanceSize 24): the container the
/// smart-collection criteria machinery groups filters under one
/// AND/OR operator with. The measured ivar layout: _groupOperator
/// +0x8 (the property Q) and _filters +0x10 (the property
/// NSArray). The complete 26-method surface 0x83a74..0x8473c is
/// measured and ported here.
///
/// The mutation family rebuilds the array through the binary's
/// own NSArray(Additions) helpers - arrayByAddingObject:,
/// arrayByInsertingObject:atIndex: (0x1bb774, whose measured
/// edge APPENDS once the index reaches past the count) and
/// arrayByRemovingObjectAtIndex: (0x1bb8f0, whose measured edge
/// answers the receiver itself) - which the Swift array
/// equivalents render.
///
/// The observation family is the measured KVO relay: the group
/// registers itself for the "active" and "predicate" key paths
/// (the CFStrings 0x5dc880/0x5dc060) of every filter it owns and
/// re-emits its own "predicate" change pair. _setPredicateDirty
/// is PURELY the will/didChangeValueForKey bracket - there is no
/// stored dirty flag anywhere in the class, and -predicate
/// composes fresh on every read.
public final class FilterGroup: NSObject {
    /// Measured _groupOperator (the ivar +0x8, the property Q):
    /// -init (0x83afc) seeds 1. The value joins -predicate with
    /// AND when it is 1, with OR otherwise, and renders "AND"/
    /// "OR"/"Unknown" in the description (1/0/anything else).
    private var _groupOperator: Int = 1

    /// Measured _filters (the ivar +0x10, the property NSArray):
    /// -init (0x83afc) seeds [NSMutableArray array] (the classref
    /// 0x669830); the trivial getter 0x84728 answers the raw
    /// load, and -setFilters: (0x84730) is the raw storeStrong -
    /// no copy and no observation bookkeeping (the mutation
    /// methods own the observation lifecycle).
    public var filters: [Filter] = []

    /// Measured -groupOperator (0x84720): the raw +0x8 load.
    public var groupOperator: Int {
        _groupOperator
    }

    /// Measured observation context (the static slot 0x67EDB8
    /// holding its OWN rebased address - the self-pointing
    /// sentinel): the value both addObserver sends pass and the
    /// observeValueForKeyPath: comparison tests.
    public static let filterObservationContext =
        UnsafeMutableRawPointer(bitPattern: 0x67EDB8)!

    // MARK: - the class funnels (0x83a74..0x83af2)

    /// Measured +filterGroup (0x83a74): the funnel
    /// [self filterGroupWithFilter:nil] - the empty group.
    public static func filterGroup() -> FilterGroup {
        filterGroup(withFilter: nil)
    }

    /// Measured +filterGroupWithFilter: (0x83a84): the funnel
    /// [self filterGroupWithFilter:filter andOperator:1] - the
    /// filter argument carries through (the x2 passthrough).
    public static func filterGroup(
        withFilter filter: Filter?
    ) -> FilterGroup {
        filterGroup(withFilter: filter, andOperator: 1)
    }

    /// Measured +filterGroupWithFilter:andOperator: (0x83a94):
    /// alloc init then the unconditional pair - addFilter: (the
    /// nil guard lives inside it) and setGroupOperator:.
    public static func filterGroup(
        withFilter filter: Filter?, andOperator op: Int
    ) -> FilterGroup {
        let group = FilterGroup()
        group.addFilter(filter)
        group.setGroupOperator(op)
        return group
    }

    /// Measured -init (0x83afc): the [super init] gate, the
    /// operator seed 1 (the store at 0x83b34) and the fresh
    /// [NSMutableArray array] at +0x10 - the property defaults
    /// render both stores.
    public override init() {
        super.init()
    }

    // MARK: - the operator (0x83c58)

    /// Measured -setGroupOperator: (0x83c58): a value equal to the
    /// stored operator skips everything; a change stores then
    /// tail-calls _setPredicateDirty (0x83c6c).
    public func setGroupOperator(_ op: Int) {
        if _groupOperator != op {
            _groupOperator = op
            setPredicateDirty()
        }
    }

    // MARK: - the active flag pass (0x83bc0)

    /// Measured -setActiveOnAllFilters: (0x83bc0): the
    /// enumerateObjectsUsingBlock: pass over the +0x10 array (the
    /// block 0x83c14 with the captured flag byte): a filter whose
    /// active already equals the flag is skipped, the rest take
    /// the setActive: send. There is NO predicate relay here -
    /// the pass never touches _setPredicateDirty.
    public func setActiveOnAllFilters(_ flag: Bool) {
        for filter in filters {
            if filter.active != flag {
                filter.active = flag
            }
        }
    }

    // MARK: - hash and equality (0x83c70/0x83cc0)

    /// Measured -hash (0x83c70): [[self filters] hash] with the
    /// groupOperator folded through the 31 multiplier plus the
    /// salt 961 - the sub/add pair ((h - op) + op*32 + 0x3c1)
    /// renders h + op*31 + 961. An NSArray's hash is its count
    /// (the Foundation law), so the filters drive the value.
    override public var hash: Int {
        (filters as NSArray).hash &+ _groupOperator &* 31 &+ 961
    }

    /// Measured -isEqual: (0x83cc0), the gates in order:
    /// (1) [other isKindOfClass:[self class]] (the optimized
    /// objc_opt_class/objc_opt_isKindOfClass pair, the GOT binds
    /// 0x5B64A0/0x5B64A8); (2) other == self answers YES; (3)
    /// the operators must match; (4) the filter COUNTS must match
    /// (the [self filters]/[other filters] count pair); (5) zero
    /// filters answers YES; (6) the per-index lockstep - every
    /// index asks [self filters][i] isEqual: [other filters][i]
    /// (the [FilterGroup cast:other] and both filters sends
    /// repeat per iteration - measured).
    override public func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? FilterGroup else { return false }
        if other === self {
            return true
        }
        if _groupOperator != other._groupOperator {
            return false
        }
        let myFilters = filters
        let otherFilters = other.filters
        if myFilters.count != otherFilters.count {
            return false
        }
        if myFilters.isEmpty {
            return true
        }
        for i in 0..<myFilters.count {
            if !myFilters[i].isEqual(otherFilters[i]) {
                return false
            }
        }
        return true
    }

    // MARK: - the mutation family (0x83e6c..0x841b8)

    /// Measured -addFilter: (0x83e6c): a nil filter is the silent
    /// no-op; a non-nil filter takes setFilters:[[self filters]
    /// arrayByAddingObject:filter], the _setPredicateDirty relay
    /// when [filter active], then the _startObservingFilter:
    /// registration - in that order (the dirty check precedes the
    /// observation).
    public func addFilter(_ filter: Filter?) {
        guard let filter = filter else { return }
        filters = filters + [filter]
        if filter.active {
            setPredicateDirty()
        }
        startObservingFilter(filter)
    }

    /// Measured -insertFilter:atIndex: (0x83f08): the addFilter
    /// shape with [[self filters] arrayByInsertingObject:filter
    /// atIndex:index] in place - the binary's NSArray(Additions)
    /// helper (0x1bb774) whose measured edge APPENDS once the
    /// index reaches past the count (a negative Swift index
    /// renders the same unsigned wraparound append).
    public func insertFilter(_ filter: Filter?, atIndex index: Int) {
        guard let filter = filter else { return }
        if index < 0 || index >= filters.count {
            filters = filters + [filter]
        } else {
            var rebuilt = filters
            rebuilt.insert(filter, at: index)
            filters = rebuilt
        }
        if filter.active {
            setPredicateDirty()
        }
        startObservingFilter(filter)
    }

    /// Measured -removeFilter: (0x83fac): a nil filter is the
    /// silent no-op. The removal caches [filter active], stops the
    /// observation, locates the filter by IDENTITY
    /// (indexOfObjectIdenticalTo:), stores the array minus the
    /// slot through the category's arrayByRemovingObjectAtIndex:
    /// (0x1bb8f0), then relays the dirty flag when the filter was
    /// active. An UNMATCHED active filter still runs the whole
    /// tail - the NSNotFound index renders the array back
    /// unchanged through the category's out-of-bounds law, the
    /// dirty relay included (an unobserved probe raises inside
    /// _stopObservingFilter: first - crash-by-design, untested).
    public func removeFilter(_ filter: Filter?) {
        guard let filter = filter else { return }
        let wasActive = filter.active
        stopObservingFilter(filter)
        if let index = filters.firstIndex(where: { $0 === filter }) {
            filters.remove(at: index)
        }
        if wasActive {
            setPredicateDirty()
        }
    }

    /// Measured -replaceFilter:withFilter: (0x8407c): a nil NEW
    /// filter is the silent no-op. A nil OLD filter - or an old
    /// filter the array does not contain BY IDENTITY - takes the
    /// append path (setFilters:[[self filters]
    /// arrayByAddingObject:newFilter]). A match stops the old
    /// filter's observation, removes the slot and inserts the new
    /// filter at the SAME index (the arrayByRemovingObjectAtIndex:
    /// / arrayByInsertingObject:atIndex: pair over the old index),
    /// then the shared tail for both paths: the _setPredicateDirty
    /// relay when [newFilter active] and the
    /// _startObservingFilter: registration.
    public func replaceFilter(
        _ oldFilter: Filter?, withFilter newFilter: Filter?
    ) {
        guard let newFilter = newFilter else { return }
        if let oldFilter = oldFilter,
           let index = filters.firstIndex(where: { $0 === oldFilter }) {
            stopObservingFilter(oldFilter)
            var rebuilt = filters
            rebuilt.remove(at: index)
            rebuilt.insert(newFilter, at: index)
            filters = rebuilt
        } else {
            filters = filters + [newFilter]
        }
        if newFilter.active {
            setPredicateDirty()
        }
        startObservingFilter(newFilter)
    }

    // MARK: - the queries (0x841bc..0x8436c)

    /// Measured -activeFilters (0x841bc): the fresh
    /// [NSMutableArray arrayWithCapacity:[_filters count]] filled
    /// with the filters whose active flag is on - the fast
    /// enumeration walks the +0x10 ivar and sends [filter active]
    /// per element.
    public var activeFilters: [Filter] {
        filters.filter { $0.active }
    }

    /// Measured -existingFilterSimilarTo: (0x842ec): a nil filter
    /// answers nil; the index comes from indexOfObject: (the
    /// isEqual: walk - the first EQUAL element, not the identical
    /// one) and the answer is the STORED element at that index.
    /// NSNotFound answers nil.
    public func existingFilterSimilar(to filter: Any?) -> Filter? {
        guard let filter = filter else { return nil }
        return filters.first { $0.isEqual(filter) }
    }

    /// Measured -containsFilter: (0x8435c): nil answers NO;
    /// otherwise the raw [_filters containsObject:] - the
    /// isEqual: walk over the +0x10 ivar.
    public func containsFilter(_ filter: Any?) -> Bool {
        guard let filter = filter else { return false }
        return filters.contains { $0.isEqual(filter) }
    }

    // MARK: - the composition (0x84370)

    /// Measured -predicate (0x84370): the fresh
    /// [NSMutableArray arrayWithCapacity:[_filters count]] walk
    /// over the +0x10 ivar - every ACTIVE filter contributes its
    /// [filter predicate] when non-nil. An empty result answers
    /// nil; otherwise the single NSCompoundPredicate
    /// initWithType:subpredicates: (the classref 0x669fc0) - the
    /// type is 1 (And) when the group operator is 1, 2 (Or)
    /// otherwise (the cinc at 0x844b0). There is no cached
    /// composition: the walk runs on every read, and
    /// _setPredicateDirty only re-emits the KVO pair.
    public var predicate: NSPredicate? {
        var subpredicates: [NSPredicate] = []
        for filter in filters {
            if filter.active {
                if let filterPredicate = filter.predicate {
                    subpredicates.append(filterPredicate)
                }
            }
        }
        if subpredicates.isEmpty {
            return nil
        }
        return NSCompoundPredicate(
            type: _groupOperator == 1 ? .and : .or,
            subpredicates: subpredicates)
    }

    // MARK: - description (0x8450c)

    /// Measured -description (0x8450c): the format
    /// "<FilterGroup (%@): %@>" (the CFString 0x5dc860) over the
    /// operator name - "OR" for 0, "AND" for 1, "Unknown" for
    /// anything else (the CFStrings 0x5dc820/0x5dc800/0x5dc840) -
    /// and the filters array (both ivars load together, the ldp
    /// pair at 0x8452c).
    override public var description: String {
        let operatorName: String
        switch _groupOperator {
        case 0: operatorName = "OR"
        case 1: operatorName = "AND"
        default: operatorName = "Unknown"
        }
        return String(
            format: "<FilterGroup (%@): %@>", operatorName,
            filters as NSArray)
    }

    // MARK: - the KVO relay (0x84568..0x8471c)

    /// Measured -_startObservingFilter: (0x84568): the two
    /// addObserver:forKeyPath:options:context: sends on the filter
    /// - "active" (the CFString 0x5dc880) then "predicate" (the
    /// CFString 0x5dc060), both with the static context sentinel
    /// and no options. A nil filter renders as the msgSend-to-nil
    /// no-op.
    func startObservingFilter(_ filter: Filter?) {
        guard let filter = filter else { return }
        filter.addObserver(
            self, forKeyPath: "active", options: [],
            context: Self.filterObservationContext)
        filter.addObserver(
            self, forKeyPath: "predicate", options: [],
            context: Self.filterObservationContext)
    }

    /// Measured -_stopObservingFilter: (0x845d8): the two
    /// removeObserver:forKeyPath:context: sends matching the
    /// registration pair.
    func stopObservingFilter(_ filter: Filter?) {
        guard let filter = filter else { return }
        filter.removeObserver(
            self, forKeyPath: "active",
            context: Self.filterObservationContext)
        filter.removeObserver(
            self, forKeyPath: "predicate",
            context: Self.filterObservationContext)
    }

    /// Measured -_stopObservingAllFilters (0x84640): the
    /// enumerateObjectsUsingBlock: pass over the +0x10 ivar whose
    /// global block (0x84698) sends _stopObservingFilter: per
    /// element.
    func stopObservingAllFilters() {
        for filter in filters {
            stopObservingFilter(filter)
        }
    }

    /// Measured -observeValueForKeyPath:ofObject:change:context:
    /// (0x846a4): the context sentinel takes the _setPredicateDirty
    /// tail-call; every other context takes the plain super send
    /// (the objc_msgSendSuper over the NSObject classref
    /// 0x66a000+0xd08).
    override public func observeValue(
        forKeyPath keyPath: String?, of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        if context == Self.filterObservationContext {
            setPredicateDirty()
        } else {
            super.observeValue(
                forKeyPath: keyPath, of: object, change: change,
                context: context)
        }
    }

    /// Measured -_setPredicateDirty (0x846ec): purely the
    /// willChangeValueForKey:/didChangeValueForKey: bracket over
    /// "predicate" (the CFString 0x5dc060) - the name IS the
    /// notification, there is no stored flag.
    func setPredicateDirty() {
        willChangeValue(forKey: "predicate")
        didChangeValue(forKey: "predicate")
    }

    /// Measured -dealloc (0x83b68): the
    /// cancelPreviousPerformRequestsWithTarget: pass (the NSObject
    /// classref 0x669998) then _stopObservingAllFilters, then the
    /// super dealloc - the ARC deinit renders the sequence and the
    /// compiler owns the super call.
    deinit {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        stopObservingAllFilters()
    }
}
