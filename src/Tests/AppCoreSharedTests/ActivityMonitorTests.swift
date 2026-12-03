import XCTest
@testable import AppCoreShared

/// Pins the measured ActivityMonitor laws: registration goes to the pending
/// list first and is promoted to the visible list after a two second delay,
/// the pump thread drives the owning driver with performIteration passing
/// the activity's CURRENT numProcessed as the iteration index, increments it
/// after each iteration when the activity asks, stops on done/cancel/
/// shutdown, runs the iterationsDoneForActivity: completion hook, cleans the
/// activity up on the main thread and removes the finished thread.
final class ActivityMonitorTests: XCTestCase {
    private var monitor: ActivityMonitor!

    override func setUpWithError() throws {
        monitor = ActivityMonitor()
    }

    // MARK: - Test doubles

    private final class TestDriver: ActivityMonitorDriver {
        var iterations: [Int] = []
        var completed: [Activity] = []
        let lock = NSLock()

        func performIteration(_ iteration: Int, forActivity activity: Activity) {
            lock.lock()
            iterations.append(iteration)
            lock.unlock()
        }

        func iterationsDoneForActivity(_ activity: Activity) {
            lock.lock()
            completed.append(activity)
            lock.unlock()
        }
    }

    private final class TestDelegate: ActivityMonitorDelegate {
        var added: [Activity] = []
        var removed: [Activity] = []
        var refreshed: [Activity] = []
        var threadsFinishedCount = 0
        var onRemoved: (() -> Void)?

        func didAddActivity(_ activity: Activity) { added.append(activity) }
        func didRemoveActivity(_ activity: Activity) {
            removed.append(activity)
            onRemoved?()
        }
        func refreshActivity(_ activity: Activity) { refreshed.append(activity) }
        func threadsDidFinish() { threadsFinishedCount += 1 }
    }

    private func makeActivity(total: Int = 0) -> Activity {
        let activity = Activity(type: Activity.metadataAutoLoadType)
        activity.total = total
        return activity
    }

    /// The original only ever runs the pump on its own thread; a direct call
    /// on the main thread would also downgrade the main thread's priority
    /// (the measured 0.25 thread-priority law) for the rest of the suite.
    private func runPumpOnBackgroundThread(_ activity: Activity) {
        guard let monitor = monitor else { return }
        let done = expectation(description: "pump thread finished")
        DispatchQueue.global().async {
            monitor.activityThread(activity)
            DispatchQueue.main.async { done.fulfill() }
        }
        wait(for: [done], timeout: 10.0)
    }

    // MARK: - Registration (0x9b88c / 0x9c464 / 0x9c2f8)

    func testRegistrationGoesToPendingWithOwnerUserInfoAndDelegate() throws {
        let driver = TestDriver()
        let delegate = TestDelegate()
        monitor.delegate = delegate
        let activity = makeActivity()
        let userInfo = ["info": 1]

        monitor.addActivity(activity, forObject: driver, userInfo: userInfo)
        XCTAssertTrue(monitor.pendingActivities.contains { $0 === activity })
        XCTAssertTrue(monitor.activities.isEmpty)
        XCTAssertTrue(activity.owner === driver)
        XCTAssertEqual(activity.userInfo as? [String: Int], userInfo)
        XCTAssertTrue(activity.delegate === monitor)
        XCTAssertEqual(delegate.added.count, 1)

        // Duplicate registration is ignored (identity check).
        monitor.addActivity(activity, forObject: driver, userInfo: nil)
        XCTAssertEqual(monitor.pendingActivities.count, 1)
        XCTAssertEqual(delegate.added.count, 1)
    }

    func testMakeActivityVisibleMovesPendingToTheEndOfTheVisibleList() {
        let driver = TestDriver()
        let first = makeActivity()
        let second = makeActivity()
        monitor.addActivity(first, forObject: driver)
        monitor.makeActivityVisible(first)
        monitor.addActivity(second, forObject: driver)

        XCTAssertEqual(monitor.pendingActivities.count, 1)
        XCTAssertEqual(monitor.activities.count, 1)
        XCTAssertTrue(monitor.activities.first === first)

        monitor.makeActivityVisible(second)
        XCTAssertTrue(monitor.pendingActivities.isEmpty)
        XCTAssertEqual(monitor.activities.count, 2)
        XCTAssertTrue(monitor.activities[0] === first)
        XCTAssertTrue(monitor.activities[1] === second)
    }

    func testAllActivitiesListsPendingBeforeVisible() {
        let driver = TestDriver()
        let pending = makeActivity()
        let visible = makeActivity()
        monitor.addActivity(pending, forObject: driver)
        monitor.addActivity(visible, forObject: driver)
        monitor.makeActivityVisible(visible)

        XCTAssertTrue(monitor.allActivities.first === pending)
        XCTAssertTrue(monitor.allActivities.last === visible)
    }

    // MARK: - Start guards (0x9c0ec)

    func testStartThreadedActivityRefusesUnguardedStates() {
        let driver = TestDriver()
        let running = makeActivity()
        running.isRunning = true
        monitor.addActivity(running, forObject: driver)
        monitor.startThreadedActivity(running)
        XCTAssertTrue(running.isRunning, "an already running activity is left alone")

        monitor.shuttingDown = true
        let shutting = makeActivity()
        monitor.addActivity(shutting, forObject: driver)
        monitor.startThreadedActivity(shutting)
        XCTAssertFalse(shutting.isRunning)
        monitor.shuttingDown = false

        let unregistered = makeActivity()
        monitor.startThreadedActivity(unregistered)
        XCTAssertFalse(unregistered.isRunning)

        let nonDriver = NSObject()
        let ownerless = makeActivity()
        monitor.addActivity(ownerless, forObject: nonDriver)
        monitor.startThreadedActivity(ownerless)
        XCTAssertFalse(ownerless.isRunning)
    }

    // MARK: - The pump loop (0x9be8c)

    func testPumpDrivesTheDriverWithNumProcessedAsTheIterationIndex() throws {
        let driver = TestDriver()
        let delegate = TestDelegate()
        monitor.delegate = delegate
        let activity = makeActivity(total: 3)
        activity.incrementNumProcessedAfterIteration = true
        monitor.addActivity(activity, forObject: driver)

        runPumpOnBackgroundThread(activity)

        XCTAssertEqual(driver.iterations, [0, 1, 2],
                       "the iteration index is the activity's current numProcessed")
        XCTAssertEqual(activity.numProcessed, 3)
        XCTAssertEqual(driver.completed.count, 1, "the completion hook runs")
        XCTAssertTrue(driver.completed.first === activity)
        XCTAssertFalse(monitor.allActivities.contains { $0 === activity },
                       "the cleanup removed the activity")
        XCTAssertEqual(delegate.removed.count, 1)
    }

    func testPumpStopsWhenTheIncrementFlagIsOffAndTheActivityCancels() {
        // Without the increment the iteration index never advances; the loop
        // only ends through the measured status break.
        final class CancellingDriver: ActivityMonitorDriver {
            var iterations: [Int] = []
            func performIteration(_ iteration: Int, forActivity activity: Activity) {
                iterations.append(iteration)
                if iterations.count >= 2 { activity.status = 1 }
            }
            func iterationsDoneForActivity(_ activity: Activity) {}
        }
        let activity = makeActivity(total: 2)
        activity.incrementNumProcessedAfterIteration = false
        let driver = CancellingDriver()
        monitor.addActivity(activity, forObject: driver)

        runPumpOnBackgroundThread(activity)

        XCTAssertEqual(driver.iterations, [0, 0], "no increment keeps the index fixed")
        XCTAssertEqual(activity.numProcessed, 0)
        XCTAssertEqual(activity.status, 1)
    }

    func testPumpSkipsTheLoopEntirelyWhileShuttingDown() {
        let driver = TestDriver()
        let activity = makeActivity(total: 3)
        monitor.addActivity(activity, forObject: driver)
        monitor.shuttingDown = true

        runPumpOnBackgroundThread(activity)

        XCTAssertTrue(driver.iterations.isEmpty)
        XCTAssertTrue(driver.completed.isEmpty, "the completion hook is skipped on shutdown")
    }

    func testPumpAnnouncesTheStartNotification() {
        let driver = TestDriver()
        let activity = makeActivity(total: 1)
        monitor.addActivity(activity, forObject: driver)
        var observed: Activity?
        let observer = NotificationCenter.default.addObserver(
            forName: ActivityMonitor.activityStartedNotification, object: nil, queue: nil
        ) { note in
            observed = note.object as? Activity
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        runPumpOnBackgroundThread(activity)
        XCTAssertTrue(observed === activity)
    }

    // MARK: - Threaded end to end

    func testStartThreadedActivityRunsThePumpOnItsOwnThread() throws {
        let driver = TestDriver()
        let delegate = TestDelegate()
        monitor.delegate = delegate
        let activity = makeActivity(total: 3)
        monitor.addActivity(activity, forObject: driver)

        let finished = expectation(description: "activity removed on the main thread")
        delegate.onRemoved = { finished.fulfill() }

        monitor.startThreadedActivity(activity)
        XCTAssertTrue(activity.isRunning)

        wait(for: [finished], timeout: 10.0)

        XCTAssertEqual(driver.iterations, [0, 1, 2])
        XCTAssertEqual(activity.numProcessed, 3)
        XCTAssertEqual(driver.completed.count, 1)
        XCTAssertEqual(delegate.removed.count, 1)
        XCTAssertFalse(monitor.allActivities.contains { $0 === activity })
    }

    // MARK: - Cancellation and shutdown (0x9c590 / 0x9bd28 / 0x9bcc4)

    func testCancelActivityByUserEmptiesTheTotalAndCancels() {
        let activity = makeActivity(total: 5)
        activity.numProcessed = 2
        XCTAssertFalse(activity.isDone)

        monitor.cancelActivityByUser(activity)
        XCTAssertEqual(activity.total, 0)
        XCTAssertEqual(activity.status, 1)
        XCTAssertTrue(activity.isDone)
    }

    func testShutdownThreadSetsTheFlagAndAnnouncesTheFinish() {
        let delegate = TestDelegate()
        monitor.delegate = delegate
        XCTAssertFalse(monitor.shuttingDown)

        monitor.shutdownThread()

        XCTAssertTrue(monitor.shuttingDown)
        XCTAssertEqual(delegate.threadsFinishedCount, 1)
    }

    // MARK: - Cleanup (0x9b9ec / 0x9bac4)

    func testCleanupRemovesFromVisibleOrPendingAndAnnounces() {
        let driver = TestDriver()
        let delegate = TestDelegate()
        monitor.delegate = delegate
        let visible = makeActivity()
        let pending = makeActivity()
        monitor.addActivity(visible, forObject: driver)
        monitor.makeActivityVisible(visible)
        monitor.addActivity(pending, forObject: driver)
        visible.isRunning = true

        var ended: Activity?
        let observer = NotificationCenter.default.addObserver(
            forName: ActivityMonitor.activityEndedNotification, object: nil, queue: nil
        ) { note in
            ended = note.object as? Activity
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        monitor.cleanupForMainThread(visible)
        XCTAssertTrue(monitor.activities.isEmpty)
        XCTAssertEqual(delegate.removed.count, 1)
        XCTAssertEqual(delegate.refreshed.count, 1)
        XCTAssertTrue(delegate.refreshed.first === visible)
        XCTAssertTrue(ended === visible, "the ended notification carries the activity")
        XCTAssertFalse(visible.isRunning, "the cleanup stops the running flag")
        XCTAssertNil(visible.owner, "the cleanup clears the owner")

        monitor.cleanupForMainThread(pending)
        XCTAssertTrue(monitor.pendingActivities.isEmpty)
        XCTAssertEqual(delegate.removed.count, 2)

        // Cleaning an unknown activity does nothing.
        monitor.cleanupForMainThread(makeActivity())
        XCTAssertEqual(delegate.removed.count, 2)
    }

    func testAppNapHoldEndsWhenTheLastActivityIsGone() {
        let driver = TestDriver()
        let activity = makeActivity()
        monitor.addActivity(activity, forObject: driver)

        monitor.beginAppNapActivity()
        // The hold is kept while any activity remains.
        monitor.endAppNapActivity()

        monitor.cleanupForMainThread(activity)
        monitor.endAppNapActivity()
    }

    func testGetTotalSumsOverVisibleActivitiesOfTheType() {
        let driver = TestDriver()
        let matching = makeActivity()
        matching.total = 5
        matching.numProcessed = 2
        let other = Activity(type: Activity.metadataReloadType)
        other.total = 7
        monitor.addActivity(matching, forObject: driver)
        monitor.makeActivityVisible(matching)
        monitor.addActivity(other, forObject: driver)
        monitor.makeActivityVisible(other)
        let pendingMatching = makeActivity(total: 3)
        monitor.addActivity(pendingMatching, forObject: driver)

        let result = monitor.getTotalAndNumProcessed(
            forActivityType: Activity.metadataAutoLoadType)
        XCTAssertEqual(result.total, 5, "pending activities are not counted")
        XCTAssertEqual(result.numProcessed, 2)

        let none = monitor.getTotalAndNumProcessed(forActivityType: 99)
        XCTAssertEqual(none.total, 0)
        XCTAssertEqual(none.numProcessed, 0)
    }
}
