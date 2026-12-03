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
        var quitAllowed = true
        var quitAsked: [(document: AnyObject?, force: Bool, ignoreSave: Bool)] = []
        var onThreadsDidFinish: (() -> Void)?
        var onRemoved: (() -> Void)?

        func didAddActivity(_ activity: Activity) { added.append(activity) }
        func didRemoveActivity(_ activity: Activity) {
            removed.append(activity)
            onRemoved?()
        }
        func refreshActivity(_ activity: Activity) { refreshed.append(activity) }
        func threadsDidFinish() {
            threadsFinishedCount += 1
            onThreadsDidFinish?()
        }
        func isOkToQuit(document: AnyObject?, force: Bool, ignoreSave: Bool) -> Bool {
            quitAsked.append((document, force, ignoreSave))
            return quitAllowed
        }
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

    // MARK: - Activity status law (0x9b254 / 0x9b3e0)

    func testStatusTransitionToCancelledNotifiesOwnerThenDelegate() {
        final class CancellationSpy: ActivityCancellationObserver {
            var cancelled: [Activity] = []
            func cancelActivityByUser(_ activity: Activity) { cancelled.append(activity) }
        }
        let activity = makeActivity()
        let ownerSpy = CancellationSpy()
        let delegateSpy = CancellationSpy()
        activity.owner = ownerSpy
        activity.delegate = delegateSpy

        // Same-value writes never notify.
        activity.status = 0
        XCTAssertTrue(ownerSpy.cancelled.isEmpty)
        XCTAssertTrue(delegateSpy.cancelled.isEmpty)

        activity.status = 1
        XCTAssertEqual(ownerSpy.cancelled.count, 1, "the owner is notified")
        XCTAssertEqual(delegateSpy.cancelled.count, 1, "then the delegate")
        XCTAssertTrue(ownerSpy.cancelled.first === activity)
        XCTAssertTrue(delegateSpy.cancelled.first === activity)

        // A repeat cancelled write is ignored.
        activity.status = 1
        XCTAssertEqual(ownerSpy.cancelled.count, 1)
        XCTAssertEqual(delegateSpy.cancelled.count, 1)

        // A non-observer owner is skipped without harm.
        let plain = makeActivity()
        plain.owner = NSObject()
        plain.status = 1
        XCTAssertEqual(plain.status, 1)
    }

    func testCancelReportsToTheListener() {
        final class ListenerSpy: ActivityListener {
            var updated: [Activity] = []
            func didUpdateActivity(_ activity: Activity) { updated.append(activity) }
        }
        let activity = makeActivity()
        let listener = ListenerSpy()
        activity.listener = listener

        activity.cancel()
        XCTAssertEqual(activity.status, 1)
        XCTAssertEqual(listener.updated.count, 1)
        XCTAssertTrue(listener.updated.first === activity)
    }

    // MARK: - Done consult (0x9b424 / 0x656e28)

    func testIsDoneConsultsTheOwnerThenTheDelegate() {
        final class CanStopSpy: ActivityCanStopObserver {
            var allowed = true
            var asked = 0
            func activityCanStop(_ activity: Activity) -> Bool {
                asked += 1
                return allowed
            }
        }
        let activity = makeActivity(total: 5)
        activity.numProcessed = 5
        XCTAssertTrue(activity.isDone, "without observers a finished progress is done")

        let ownerSpy = CanStopSpy()
        activity.owner = ownerSpy
        ownerSpy.allowed = false
        XCTAssertFalse(activity.isDone, "the owner can keep a finished activity alive")
        XCTAssertEqual(ownerSpy.asked, 1)
        ownerSpy.allowed = true
        XCTAssertTrue(activity.isDone)

        let delegateSpy = CanStopSpy()
        activity.delegate = delegateSpy
        ownerSpy.allowed = false
        XCTAssertFalse(activity.isDone, "a responding owner shadows the delegate")
        XCTAssertEqual(delegateSpy.asked, 0)

        let fresh = makeActivity(total: 5)
        fresh.numProcessed = 1
        fresh.owner = ownerSpy
        XCTAssertFalse(fresh.isDone, "remaining items mean not done regardless of the veto")
    }

    // MARK: - Time estimate and tuple accessor (0x9b1d0 / 0x9b0b8)

    func testEstimatedTimeRemainingIsNaNWithoutProgressAndScalesDown() {
        let activity = makeActivity(total: 4)
        // A fixed elapsed base keeps the comparison deterministic: with
        // real-time reads the first elapsed lands within microseconds of
        // the start, and the measured elapsed*(100-p)/p window
        // (elapsed*3 vs elapsed/3) closes under Release scheduler noise.
        activity.startDate = Date(timeIntervalSinceNow: -60)
        XCTAssertTrue(activity.estimatedTimeRemaining.isNaN, "zero percent reports NaN")

        activity.numProcessed = 1
        let quarter = activity.estimatedTimeRemaining
        XCTAssertFalse(quarter.isNaN)
        XCTAssertTrue(quarter > 0, "elapsed * (100 - p) / p with p = 25")

        activity.numProcessed = 3
        let threeQuarters = activity.estimatedTimeRemaining
        XCTAssertTrue(threeQuarters < quarter, "more progress leaves less time")
    }

    func testTotalAndNumProcessedTuple() {
        let activity = makeActivity(total: 7)
        activity.numProcessed = 2
        let tuple = activity.totalAndNumProcessed
        XCTAssertEqual(tuple.total, 7)
        XCTAssertEqual(tuple.numProcessed, 2)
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

    // MARK: - Object registration (0x9c84c / 0x9c934 / 0x9ca44)

    func testRegisterObjectsUnionsPerTypeAndUnregisterRemoves() {
        let first = NSObject()
        let second = NSObject()
        XCTAssertFalse(monitor.object(first, isRegisteredType: 5))
        XCTAssertFalse(monitor.object(first, isRegisteredType: 6))

        monitor.registerObjects([first, second], registrationType: 5)
        XCTAssertTrue(monitor.object(first, isRegisteredType: 5))
        XCTAssertTrue(monitor.object(second, isRegisteredType: 5))
        XCTAssertFalse(monitor.object(first, isRegisteredType: 6), "the type keys the registry")

        let third = NSObject()
        monitor.registerObjects([third], registrationType: 5)
        XCTAssertTrue(monitor.object(first, isRegisteredType: 5), "registration unions")
        XCTAssertTrue(monitor.object(third, isRegisteredType: 5))

        monitor.unregisterObject(second, registrationType: 5)
        XCTAssertFalse(monitor.object(second, isRegisteredType: 5))
        XCTAssertTrue(monitor.object(first, isRegisteredType: 5))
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

    // MARK: - Document termination (0x9c5d4 / 0x9c640)

    func testTerminateActivitiesReturnsFalseOnADelegateVeto() {
        let delegate = TestDelegate()
        monitor.delegate = delegate
        delegate.quitAllowed = false
        let document = NSObject()
        let activity = makeActivity(total: 5)
        activity.document = document
        monitor.addActivity(activity, forObject: TestDriver())

        XCTAssertFalse(
            monitor.terminateActivities(forDocument: document, force: false, ignoreSave: false))
        XCTAssertEqual(delegate.quitAsked.count, 1, "the delegate is asked before anything else")
        XCTAssertEqual(activity.status, 0, "a veto cancels nothing")
        XCTAssertEqual(activity.total, 5)
        XCTAssertFalse(monitor.shuttingDown, "a veto spawns no shutdown thread")
    }

    func testTerminateActivitiesCancelsOnlyTheDocumentsActivities() {
        let delegate = TestDelegate()
        monitor.delegate = delegate
        let finished = expectation(description: "shutdown thread announced the finish")
        delegate.onThreadsDidFinish = { finished.fulfill() }
        let document = NSObject()
        let otherDocument = NSObject()
        let driver = TestDriver()
        let mine = makeActivity(total: 5)
        mine.document = document
        let theirs = makeActivity(total: 5)
        theirs.document = otherDocument
        let stranger = makeActivity(total: 5)
        monitor.addActivity(mine, forObject: driver)
        monitor.addActivity(theirs, forObject: driver)
        monitor.addActivity(stranger, forObject: driver)

        XCTAssertTrue(
            monitor.terminateActivities(forDocument: document, force: false, ignoreSave: true))
        XCTAssertEqual(delegate.quitAsked.count, 1)
        XCTAssertTrue(delegate.quitAsked.first?.document === document)
        XCTAssertEqual(delegate.quitAsked.first?.ignoreSave, true)
        XCTAssertEqual(mine.status, 1, "the document's activity is cancelled")
        XCTAssertEqual(mine.total, 0)
        XCTAssertEqual(theirs.status, 0, "other documents are untouched")
        XCTAssertEqual(stranger.status, 0, "documentless activities are untouched")

        wait(for: [finished], timeout: 10.0)
        XCTAssertTrue(monitor.shuttingDown, "the spawned thread marked the shutdown")
    }

    func testTerminateActivitiesForceStillRefusesType23() {
        let delegate = TestDelegate()
        monitor.delegate = delegate
        let finished = expectation(description: "shutdown threads announced the finish")
        finished.expectedFulfillmentCount = 2
        delegate.onThreadsDidFinish = { finished.fulfill() }
        let document = NSObject()
        let driver = TestDriver()
        let guarded = Activity(type: 23)
        guarded.document = document
        guarded.total = 5
        let normal = makeActivity(total: 5)
        normal.document = document
        monitor.addActivity(guarded, forObject: driver)
        monitor.addActivity(normal, forObject: driver)

        XCTAssertTrue(
            monitor.terminateActivities(forDocument: document, force: true, ignoreSave: false))
        XCTAssertEqual(delegate.quitAsked.first?.force, true)
        XCTAssertEqual(guarded.status, 0, "the forced variant still refuses type 23")
        XCTAssertEqual(guarded.total, 5)
        XCTAssertEqual(normal.status, 1)

        XCTAssertTrue(
            monitor.terminateActivities(forDocument: document, force: false, ignoreSave: false))
        XCTAssertEqual(guarded.status, 1, "the unforced variant cancels type 23 as well")
        XCTAssertEqual(guarded.total, 0)

        wait(for: [finished], timeout: 10.0)
    }

    func testTerminateActivitiesWithoutADelegateStillCancels() {
        let document = NSObject()
        let activity = makeActivity(total: 5)
        activity.document = document
        monitor.addActivity(activity, forObject: TestDriver())

        XCTAssertTrue(
            monitor.terminateActivities(forDocument: document, force: false, ignoreSave: false))
        XCTAssertEqual(activity.status, 1)
        XCTAssertEqual(activity.total, 0)

        // The spawned shutdown thread runs asynchronously.
        let deadline = Date().addingTimeInterval(5)
        while !monitor.shuttingDown && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertTrue(monitor.shuttingDown)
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
