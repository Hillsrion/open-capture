import XCTest
@testable import AppCoreShared

/// The measured MetadataStatistics lifecycle (milestone 76:
/// 0x19970c..0x199cfc): the init storage build, the observer
/// registration pair under the lock, clearStatistics and the
/// invalidate/reload flag law.
final class MetadataStatisticsTests: XCTestCase {

    func testTheInitBuildsTheMeasuredStorage() {
        let stats = MetadataStatistics(searchManager: nil)
        XCTAssertNil(stats.searchManager,
                     "the port's unported search manager carries nil")
        XCTAssertEqual(stats.serializedStatistics, "",
                       "the serialized statistics start as [[NSString alloc] init] - the empty string (0x1997c8)")
        XCTAssertEqual(stats.metadataQueue.label,
                       "com.captureone.MetadataStatisticsQueue",
                       "the dispatch_queue_create label (0x4d4000+0xa3)")
        XCTAssertTrue(stats.realityCountsForFilters.isEmpty,
                      "the fresh reality counts dictionary (0x199768)")
        XCTAssertTrue(stats.cachedCountsForFilters.isEmpty,
                      "the fresh cached counts dictionary")
        XCTAssertTrue(stats.existingFiltersForModelKeys.isEmpty,
                      "the fresh existing filters dictionary (0x1997ac)")
        XCTAssertFalse(stats.statisticsNeedRecalculation,
                       "the recalculation flag starts clear")
    }

    func testTheObserverRegistrationRunsUnderTheLock() {
        let stats = MetadataStatistics(searchManager: nil)
        let observer = NSObject()
        XCTAssertFalse(stats.changeObservers.contains(observer))
        // registerAsObserver: (0x1998f4): the lock, the addObject,
        // the unlock.
        stats.registerAsObserver(observer)
        XCTAssertTrue(stats.changeObservers.contains(observer),
                      "the observer joins the weak hash table")
        // unregisterAsObserver: (0x19998c): the remove pair.
        stats.unregisterAsObserver(observer)
        XCTAssertFalse(stats.changeObservers.contains(observer))
        // The table is WEAK: a released observer drops out on
        // enumeration.
        var released: NSObject? = NSObject()
        stats.registerAsObserver(released!)
        released = nil
        XCTAssertTrue(stats.changeObservers.allObjects.isEmpty,
                      "the weak table holds no strong reference")
    }

    func testClearStatisticsEmptiesTheThreeDictionaries() {
        let stats = MetadataStatistics(searchManager: nil)
        stats.realityCountsForFilters = ["seeded": 1]
        stats.cachedCountsForFilters = ["seeded": 2]
        stats.existingFiltersForModelKeys = ["seeded": 3]
        stats.clearStatistics()
        XCTAssertEqual(stats.clearCalls, 1)
        XCTAssertTrue(stats.realityCountsForFilters.isEmpty,
                      "clearStatistics runs the three removeAllObjects (0x199c04)")
        XCTAssertTrue(stats.cachedCountsForFilters.isEmpty)
        XCTAssertTrue(stats.existingFiltersForModelKeys.isEmpty)
    }

    func testInvalidateSetsTheFlagAndReloadClearsIt() {
        let stats = MetadataStatistics(searchManager: nil)
        // invalidateStatistics (0x199c88): the metadataQueue block is
        // ONLY setStatisticsNeedRecalculation:YES (the synchronous
        // flattening).
        stats.invalidateStatistics()
        XCTAssertEqual(stats.invalidateCalls, 1)
        XCTAssertTrue(stats.statisticsNeedRecalculation,
                       "the invalidate block sets the flag YES (0x199cfc)")
        // The reload block (0x199ad0) ends
        // setStatisticsNeedRecalculation:NO (0x199bd4).
        stats.reloadCountsFromPropertyCountsDictionary([:])
        XCTAssertEqual(stats.reloadCalls, 1)
        XCTAssertFalse(stats.statisticsNeedRecalculation,
                       "the reload block clears the flag")
    }
}
