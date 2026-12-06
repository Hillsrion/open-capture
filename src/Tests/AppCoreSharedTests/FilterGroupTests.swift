import XCTest
@testable import AppCoreShared

/// The measured FilterGroup laws (milestone 87 - the whole
/// 26-method surface 0x83a74..0x8473c): the class funnels, the
/// operator seed, the hash salt formula, the lockstep equality,
/// the mutation family with its append edges and identity
/// lookups, the AND/OR predicate composition over the ACTIVE
/// filters and the KVO relay family.
final class FilterGroupTests: XCTestCase {

    /// A text filter answers a non-nil predicate for a non-empty
    /// search string and nil for an empty one (the m85
    /// generalTextPredicate law), which is what the composition
    /// tests need.
    private func makeFilter(_ search: String) -> Filter {
        TextSearchFilter.textSearchFilter(withSearchString: search)!
    }

    /// The KVO probe counting the "predicate" change pairs the
    /// group re-emits (_setPredicateDirty 0x846ec is purely the
    /// will/didChangeValueForKey bracket). The returned closure
    /// removes the observation; every test defers it BEFORE the
    /// group leaves scope (an observer outliving its object is
    /// the Foundation over-release crash).
    private final class PredicateNotificationCounter: NSObject {
        var notifications = 0

        override func observeValue(
            forKeyPath keyPath: String?, of object: Any?,
            change: [NSKeyValueChangeKey: Any]?,
            context: UnsafeMutableRawPointer?
        ) {
            notifications += 1
        }
    }

    private func registerCounter(
        _ counter: PredicateNotificationCounter, on group: FilterGroup
    ) -> () -> Void {
        group.addObserver(
            counter, forKeyPath: "predicate", options: [], context: nil)
        return {
            group.removeObserver(
                counter, forKeyPath: "predicate", context: nil)
        }
    }

    // MARK: - init and the class funnels (0x83a74..0x83afc)

    func testInitSeedsTheOperatorAndTheEmptyArray() {
        let group = FilterGroup()
        // -init (0x83afc): the operator seed 1 and the fresh
        // mutable array.
        XCTAssertEqual(group.groupOperator, 1)
        XCTAssertTrue(group.filters.isEmpty)
        XCTAssertNil(group.predicate)
        XCTAssertTrue(group.activeFilters.isEmpty)
    }

    func testTheClassFunnels() {
        // +filterGroup (0x83a74): the nil-filter funnel.
        let empty = FilterGroup.filterGroup()
        XCTAssertEqual(empty.groupOperator, 1)
        XCTAssertTrue(empty.filters.isEmpty)

        let filter = makeFilter("bob")
        // +filterGroupWithFilter: (0x83a84): the filter carries
        // through, the operator stays the seed 1.
        let single = FilterGroup.filterGroup(withFilter: filter)
        XCTAssertEqual(single.filters.count, 1)
        XCTAssertTrue(single.filters[0] === filter)
        XCTAssertEqual(single.groupOperator, 1)

        // +filterGroupWithFilter:andOperator: (0x83a94): the
        // unconditional addFilter: then setGroupOperator: pair.
        let joined = FilterGroup.filterGroup(
            withFilter: filter, andOperator: 0)
        XCTAssertEqual(joined.groupOperator, 0)
        XCTAssertEqual(joined.filters.count, 1)

        let nilFilter = FilterGroup.filterGroup(
            withFilter: nil, andOperator: 2)
        XCTAssertTrue(nilFilter.filters.isEmpty)
        XCTAssertEqual(nilFilter.groupOperator, 2)
    }

    // MARK: - hash (0x83c70)

    func testTheHashFormula() {
        // -hash (0x83c70): [[self filters] hash] + op*31 + 961 -
        // an NSArray's hash is its count, so the count drives it.
        let empty = FilterGroup()
        XCTAssertEqual(
            empty.hash, (empty.filters as NSArray).hash &+ 1 &* 31 &+ 961)
        XCTAssertEqual(empty.hash, 992)

        let single = FilterGroup.filterGroup(withFilter: makeFilter("bob"))
        XCTAssertEqual(single.hash, 1 &+ 31 &+ 961)

        let pair = FilterGroup()
        pair.addFilter(makeFilter("bob"))
        pair.addFilter(makeFilter("alice"))
        XCTAssertEqual(pair.hash, 2 &+ 31 &+ 961)

        pair.setGroupOperator(0)
        XCTAssertEqual(pair.hash, 2 &+ 0 &+ 961)

        pair.setGroupOperator(2)
        XCTAssertEqual(pair.hash, 2 &+ 2 &* 31 &+ 961)
    }

    // MARK: - isEqual (0x83cc0)

    func testIsEqualGates() {
        let group = FilterGroup()

        // (1) the class gate.
        XCTAssertFalse(group.isEqual(NSObject()))
        XCTAssertFalse(group.isEqual(nil))
        // (2) the identity gate.
        XCTAssertTrue(group.isEqual(group))

        // (3) the operator gate: two empty groups differ through
        // the operator alone.
        let otherEmpty = FilterGroup()
        XCTAssertTrue(group.isEqual(otherEmpty))
        otherEmpty.setGroupOperator(0)
        XCTAssertFalse(group.isEqual(otherEmpty))
        otherEmpty.setGroupOperator(1)

        // (4) the count gate.
        let bob = makeFilter("bob")
        let withBob = FilterGroup.filterGroup(withFilter: bob)
        XCTAssertFalse(group.isEqual(withBob))

        // (5) the zero-filter answer.
        XCTAssertTrue(group.isEqual(otherEmpty))

        // (6) the per-index lockstep: equal elements at the same
        // indices (two independently-built equal filters - the
        // shared registry key makes the filters isEqual).
        let lockstep = FilterGroup.filterGroup(withFilter: makeFilter("bob"))
        XCTAssertTrue(withBob.isEqual(lockstep))

        let withAlice = FilterGroup.filterGroup(
            withFilter: makeFilter("alice"))
        XCTAssertFalse(withBob.isEqual(withAlice))

        // The lockstep is index-by-index, not a set comparison.
        let ordered = FilterGroup()
        ordered.addFilter(makeFilter("bob"))
        ordered.addFilter(makeFilter("alice"))
        let swapped = FilterGroup()
        swapped.addFilter(makeFilter("alice"))
        swapped.addFilter(makeFilter("bob"))
        XCTAssertFalse(ordered.isEqual(swapped))

        // The twin answers YES and hashes equal.
        let twin = FilterGroup()
        twin.addFilter(makeFilter("bob"))
        twin.addFilter(makeFilter("alice"))
        XCTAssertTrue(ordered.isEqual(twin))
        XCTAssertEqual(ordered.hash, twin.hash)
    }

    // MARK: - setGroupOperator (0x83c58)

    func testSetGroupOperatorRelaysOnlyOnChange() {
        let group = FilterGroup()
        let counter = PredicateNotificationCounter()
        let remove = registerCounter(counter, on: group)
        defer { remove() }

        // An equal value skips everything.
        group.setGroupOperator(1)
        XCTAssertEqual(group.groupOperator, 1)
        XCTAssertEqual(counter.notifications, 0)

        // A change stores then relays the predicate pair.
        group.setGroupOperator(0)
        XCTAssertEqual(group.groupOperator, 0)
        XCTAssertEqual(
            counter.notifications, 1,
            "the change tail-calls _setPredicateDirty (0x83c6c)")
    }

    // MARK: - addFilter (0x83e6c)

    func testAddFilterAppendsRelaysAndObserves() {
        let group = FilterGroup()
        let counter = PredicateNotificationCounter()
        let remove = registerCounter(counter, on: group)
        defer { remove() }

        // A nil filter is the silent no-op.
        group.addFilter(nil)
        XCTAssertTrue(group.filters.isEmpty)
        XCTAssertEqual(counter.notifications, 0)

        // An INACTIVE filter appends without the relay.
        let inactive = makeFilter("bob")
        group.addFilter(inactive)
        XCTAssertEqual(group.filters.count, 1)
        XCTAssertTrue(group.filters[0] === inactive)
        XCTAssertEqual(counter.notifications, 0)

        // An ACTIVE filter appends AND relays the predicate pair.
        let active = makeFilter("alice")
        active.active = true
        group.addFilter(active)
        XCTAssertEqual(group.filters.count, 2)
        XCTAssertTrue(group.filters[1] === active)
        XCTAssertEqual(
            counter.notifications, 1,
            "[filter active] drives the _setPredicateDirty relay")
    }

    // MARK: - insertFilter (0x83f08)

    func testInsertFilterLawAndTheAppendEdge() {
        let group = FilterGroup()
        let first = makeFilter("bob")
        group.addFilter(first)
        let second = makeFilter("alice")
        group.addFilter(second)
        XCTAssertEqual(group.filters.count, 2)

        // The head insert.
        let head = makeFilter("carol")
        group.insertFilter(head, atIndex: 0)
        XCTAssertEqual(group.filters.count, 3)
        XCTAssertTrue(group.filters[0] === head)
        XCTAssertTrue(group.filters[1] === first)

        // The middle insert.
        let middle = makeFilter("dave")
        group.insertFilter(middle, atIndex: 2)
        XCTAssertEqual(group.filters.count, 4)
        XCTAssertTrue(group.filters[2] === middle)

        // The measured append edge: the binary's
        // arrayByInsertingObject:atIndex: (the NSArray(Additions)
        // category 0x1bb774) APPENDS once the index reaches past
        // the count.
        let tail = makeFilter("erin")
        group.insertFilter(tail, atIndex: 99)
        XCTAssertEqual(group.filters.count, 5)
        XCTAssertTrue(group.filters[4] === tail)

        // A nil insert is the no-op.
        group.insertFilter(nil, atIndex: 0)
        XCTAssertEqual(group.filters.count, 5)
    }

    func testInsertFilterRelaysForActiveFilters() {
        let group = FilterGroup()
        let counter = PredicateNotificationCounter()
        let remove = registerCounter(counter, on: group)
        defer { remove() }

        let inactive = makeFilter("bob")
        group.insertFilter(inactive, atIndex: 0)
        XCTAssertEqual(counter.notifications, 0)

        let active = makeFilter("alice")
        active.active = true
        group.insertFilter(active, atIndex: 0)
        XCTAssertEqual(counter.notifications, 1)
    }

    // MARK: - removeFilter (0x83fac)

    func testRemoveFilterRemovesRelaysAndStopsObserving() {
        let group = FilterGroup()
        let active = makeFilter("bob")
        active.active = true
        group.addFilter(active)
        let inactive = makeFilter("alice")
        group.addFilter(inactive)
        XCTAssertEqual(group.filters.count, 2)

        let counter = PredicateNotificationCounter()
        let remove = registerCounter(counter, on: group)
        defer { remove() }

        // An inactive removal changes nothing observable.
        group.removeFilter(inactive)
        XCTAssertEqual(group.filters.count, 1)
        XCTAssertTrue(group.filters[0] === active)
        XCTAssertEqual(counter.notifications, 0)

        // An active removal relays the predicate pair.
        group.removeFilter(active)
        XCTAssertTrue(group.filters.isEmpty)
        XCTAssertEqual(
            counter.notifications, 1,
            "the cached active flag drives the tail relay")

        // A nil removal is the no-op.
        group.removeFilter(nil)
        XCTAssertTrue(group.filters.isEmpty)
    }

    // MARK: - replaceFilter (0x8407c)

    func testReplaceFilterLaw() {
        // A nil NEW filter is the silent no-op - even with an old
        // filter in place.
        let group = FilterGroup()
        let bob = makeFilter("bob")
        group.addFilter(bob)
        group.replaceFilter(bob, withFilter: nil)
        XCTAssertEqual(group.filters.count, 1)
        XCTAssertTrue(group.filters[0] === bob)

        // A nil OLD filter takes the append path.
        let alice = makeFilter("alice")
        group.replaceFilter(nil, withFilter: alice)
        XCTAssertEqual(group.filters.count, 2)
        XCTAssertTrue(group.filters[1] === alice)

        // A match replaces IN PLACE - the new filter lands at the
        // old index.
        let carol = makeFilter("carol")
        group.replaceFilter(bob, withFilter: carol)
        XCTAssertEqual(group.filters.count, 2)
        XCTAssertTrue(group.filters[0] === carol)
        XCTAssertTrue(group.filters[1] === alice)

        // An UNMATCHED old filter takes the append path too (the
        // identity walk finds nothing - and never stops an
        // observation that was never registered).
        let dave = makeFilter("dave")
        group.replaceFilter(makeFilter("unrelated"), withFilter: dave)
        XCTAssertEqual(group.filters.count, 3)
        XCTAssertTrue(group.filters[2] === dave)
    }

    func testReplaceFilterRelaysForActiveNewFilters() {
        let group = FilterGroup()
        let counter = PredicateNotificationCounter()
        let remove = registerCounter(counter, on: group)
        defer { remove() }

        let bob = makeFilter("bob")
        group.addFilter(bob)

        // An inactive new filter does not relay.
        let inactiveNew = makeFilter("alice")
        group.replaceFilter(bob, withFilter: inactiveNew)
        XCTAssertEqual(counter.notifications, 0)

        // An active new filter relays the pair.
        let activeNew = makeFilter("carol")
        activeNew.active = true
        group.replaceFilter(inactiveNew, withFilter: activeNew)
        XCTAssertEqual(counter.notifications, 1)
    }

    // MARK: - activeFilters (0x841bc)

    func testActiveFiltersAnswersTheFlaggedOnes() {
        let group = FilterGroup()
        let bob = makeFilter("bob")
        let alice = makeFilter("alice")
        alice.active = true
        let carol = makeFilter("carol")
        let dave = makeFilter("dave")
        dave.active = true
        group.addFilter(bob)
        group.addFilter(alice)
        group.addFilter(carol)
        group.addFilter(dave)

        let active = group.activeFilters
        XCTAssertEqual(active.count, 2)
        XCTAssertTrue(active[0] === alice)
        XCTAssertTrue(active[1] === dave)
    }

    // MARK: - existingFilterSimilarTo (0x842ec)

    func testExistingFilterSimilarAnswersTheStoredElement() {
        let group = FilterGroup()
        let bob = makeFilter("bob")
        group.addFilter(bob)

        // A nil probe answers nil.
        XCTAssertNil(group.existingFilterSimilar(to: nil))

        // An equal probe answers the STORED element, not the
        // probe (indexOfObject: is the isEqual walk, the answer
        // is the array's own object).
        let probe = makeFilter("bob")
        let found = group.existingFilterSimilar(to: probe)
        XCTAssertTrue(found === bob)

        // An unequal probe answers nil (NSNotFound).
        XCTAssertNil(group.existingFilterSimilar(to: makeFilter("alice")))
    }

    // MARK: - containsFilter (0x8435c)

    func testContainsFilterIsTheIsEqualWalk() {
        let group = FilterGroup()
        let bob = makeFilter("bob")
        group.addFilter(bob)

        // Nil answers NO.
        XCTAssertFalse(group.containsFilter(nil))
        // The stored member.
        XCTAssertTrue(group.containsFilter(bob))
        // An equal-but-distinct probe matches through isEqual:.
        XCTAssertTrue(group.containsFilter(makeFilter("bob")))
        // An unequal probe does not.
        XCTAssertFalse(group.containsFilter(makeFilter("alice")))
    }

    // MARK: - predicate (0x84370)

    func testPredicateCompositionAndTheOperatorSwitch() {
        // An empty group answers nil.
        XCTAssertNil(FilterGroup().predicate)

        // Inactive filters contribute nothing.
        let inactive = FilterGroup.filterGroup(withFilter: makeFilter("bob"))
        XCTAssertNil(inactive.predicate)

        // One active filter answers the single-element AND
        // compound, and the compound EVALUATES.
        let single = FilterGroup()
        let bob = makeFilter("bob")
        bob.active = true
        single.addFilter(bob)
        let singlePredicate = single.predicate
        XCTAssertNotNil(singlePredicate)
        XCTAssertTrue(
            singlePredicate!.evaluate(with: ["displayName": "bobby"]))

        // Two active filters compose IN ORDER under the operator:
        // the AND join needs both words, the OR join one.
        let composed = FilterGroup()
        let first = makeFilter("bob")
        first.active = true
        let second = makeFilter("alice")
        second.active = true
        composed.addFilter(first)
        composed.addFilter(second)

        let andPredicate = composed.predicate as? NSCompoundPredicate
        XCTAssertNotNil(andPredicate)
        XCTAssertEqual(andPredicate!.compoundPredicateType, .and)
        XCTAssertEqual(andPredicate!.subpredicates.count, 2)
        XCTAssertFalse(andPredicate!.evaluate(with: ["displayName": "bobby"]))
        XCTAssertTrue(
            andPredicate!.evaluate(with: ["displayName": "bobby alice"]))

        // The operator switch: anything but 1 joins with OR (the
        // cinc at 0x844b0).
        composed.setGroupOperator(0)
        let orPredicate = composed.predicate as? NSCompoundPredicate
        XCTAssertEqual(orPredicate!.compoundPredicateType, .or)
        XCTAssertTrue(orPredicate!.evaluate(with: ["displayName": "bobby"]))
        XCTAssertTrue(orPredicate!.evaluate(with: ["displayName": "alice"]))
    }

    func testPredicateSkipsInactiveAndNilPredicates() {
        // An ACTIVE filter whose own predicate is nil (the empty
        // text search - the m85 empty-word law) contributes
        // nothing.
        let emptySearch = Filter.filter(
            withModelKey: "_textSearch", filterOperator: 6, criterion: "")
        XCTAssertNotNil(emptySearch)
        XCTAssertNil(emptySearch!.predicate)
        emptySearch!.active = true

        let group = FilterGroup()
        group.addFilter(emptySearch)
        XCTAssertNil(
            group.predicate,
            "a nil subpredicate never joins the compound array")

        // Mixed content: the nil predicate drops out, the real
        // one stays - the compound holds exactly one.
        let bob = makeFilter("bob")
        bob.active = true
        group.addFilter(bob)
        let compound = group.predicate as? NSCompoundPredicate
        XCTAssertNotNil(compound)
        XCTAssertEqual(compound!.subpredicates.count, 1)

        // An inactive filter with a real predicate stays out.
        let alice = makeFilter("alice")
        group.addFilter(alice)
        let stillOne = group.predicate as? NSCompoundPredicate
        XCTAssertEqual(stillOne!.subpredicates.count, 1)
    }

    // MARK: - description (0x8450c)

    func testDescriptionNamesTheOperator() {
        // The format "<FilterGroup (%@): %@>" over the operator
        // names AND/OR/Unknown (0x5dc800/0x5dc820/0x5dc840).
        let and = FilterGroup()
        XCTAssertTrue(and.description.hasPrefix("<FilterGroup (AND): ("))

        let or = FilterGroup()
        or.setGroupOperator(0)
        XCTAssertTrue(or.description.hasPrefix("<FilterGroup (OR): ("))

        let unknown = FilterGroup()
        unknown.setGroupOperator(2)
        XCTAssertTrue(
            unknown.description.hasPrefix("<FilterGroup (Unknown): ("))
    }

    // MARK: - setActiveOnAllFilters (0x83bc0)

    func testSetActiveOnAllFiltersSkipsMatchingAndNeverRelays() {
        let group = FilterGroup()
        let bob = makeFilter("bob")
        let alice = makeFilter("alice")
        alice.active = true
        group.addFilter(bob)
        group.addFilter(alice)

        let counter = PredicateNotificationCounter()
        let remove = registerCounter(counter, on: group)
        defer { remove() }

        // The pass flips every mismatched flag.
        group.setActiveOnAllFilters(true)
        XCTAssertTrue(bob.active)
        XCTAssertTrue(alice.active)

        group.setActiveOnAllFilters(false)
        XCTAssertFalse(bob.active)
        XCTAssertFalse(alice.active)

        // There is NO predicate relay in the pass - the measured
        // method never touches _setPredicateDirty.
        XCTAssertEqual(
            counter.notifications, 0,
            "setActiveOnAllFilters: is relay-free by design")
    }

    // MARK: - the KVO relay (0x84568..0x846ec)

    func testTheObservationContextRelay() {
        let group = FilterGroup()
        let counter = PredicateNotificationCounter()
        let remove = registerCounter(counter, on: group)
        defer { remove() }

        let filter = makeFilter("bob")
        group.addFilter(filter)

        // The measured context takes the _setPredicateDirty
        // tail-call (0x846e8) - the direct-call convention pins
        // the relay law without waiting on the filter-side
        // swizzle.
        group.observeValue(
            forKeyPath: "active", of: filter, change: nil,
            context: FilterGroup.filterObservationContext)
        XCTAssertEqual(counter.notifications, 1)

        // The key path plays no role - the context alone decides.
        group.observeValue(
            forKeyPath: "predicate", of: filter, change: nil,
            context: FilterGroup.filterObservationContext)
        XCTAssertEqual(counter.notifications, 2)
    }
}
