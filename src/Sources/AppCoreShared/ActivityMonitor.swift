import Foundation

/// The driver contract the pump requires. The original checks that the
/// activity's owner responds to performIteration:forActivity: before
/// starting a thread (selector measured at 0x65e020) and calls
/// iterationsDoneForActivity: on completion (0x65c508).
public protocol ActivityMonitorDriver: AnyObject {
    func performIteration(_ iteration: Int, forActivity activity: Activity)
    func iterationsDoneForActivity(_ activity: Activity)
}

/// The monitor's delegate surface measured at 0x9b990 (didAddActivity:),
/// 0x9bb9c (didRemoveActivity:) and 0x9bd14 (threadsDidFinish).
public protocol ActivityMonitorDelegate: AnyObject {
    func didAddActivity(_ activity: Activity)
    func didRemoveActivity(_ activity: Activity)
    func refreshActivity(_ activity: Activity)
    func threadsDidFinish()
    /// The measured veto (0x9c640): document termination asks the delegate
    /// before cancelling anything. The document is passed as-is, nil included.
    func isOkToQuit(document: AnyObject?, force: Bool, ignoreSave: Bool) -> Bool
}

/// The original AppCoreShared ActivityMonitor: the singleton that registers
/// activities (pending first, promoted to visible after a two second delay),
/// spawns one pump thread per activity and drives the owning object's
/// performIteration:forActivity: loop until the activity is done. All laws
/// below are measured from the original binary; the addresses are noted per
/// method. The per-document termination, the object registration family,
/// the per-type progress aggregation and endAppNapActivity
/// (terminateActivitiesForDocument:force:ignoreSave: 0x9c5d4,
/// object:isRegisteredType: 0x9c84c, registerObjects:registrationType:
/// 0x9c934, unregisterObject:registrationType: 0x9ca44,
/// getTotal:numProcessed:forActivityType: 0x9cb10, endAppNapActivity
/// 0x9cde4) are not yet reconstructed.
public final class ActivityMonitor {
    public static let shared = ActivityMonitor()
    init() {}

    /// Posted with the activity as the object when a pump thread starts
    /// (name measured at 0x5de460).
    public static let activityStartedNotification =
        Notification.Name("ActivityStartedNotificationName")

    /// Posted with the activity as the object when its cleanup runs
    /// (name measured at 0x5de400).
    public static let activityEndedNotification =
        Notification.Name("ActivityEndedNotificationName")

    public private(set) var activities: [Activity] = []
    public private(set) var pendingActivities: [Activity] = []
    public var shuttingDown = false
    public var delegate: ActivityMonitorDelegate?

    private var runningThreads: [Thread] = []
    private let threadsLock = NSLock()
    private var appNapActivity: NSObject?

    /// Measured 0x9c84c: a dictionary keyed by registration type, each value
    /// the identity-ordered set of the registered objects (the original keeps
    /// NSMutableSets; identity is the membership rule).
    private var registeredObjects: [Int: [AnyObject]] = [:]

    // MARK: - Registration (0x9b88c / 0x9c464)

    /// Measured 0x9b88c: registers the activity with its owning driver.
    /// Duplicate registrations (identity) are ignored; a fresh activity gets
    /// its owner, userInfo and the monitor as its delegate, is queued as
    /// PENDING and is announced to the monitor's delegate.
    public func addActivity(_ activity: Activity, forObject driver: AnyObject,
                            userInfo: Any? = nil) {
        if activities.contains(where: { $0 === activity }) { return }
        if pendingActivities.contains(where: { $0 === activity }) { return }
        activity.owner = driver
        activity.userInfo = userInfo
        activity.delegate = self
        addActivity(activity)
        delegate?.didAddActivity(activity)
    }

    /// Measured 0x9c464: the activity is added to the PENDING list and its
    /// promotion to the visible list is scheduled on the main thread.
    public func addActivity(_ activity: Activity) {
        pendingActivities.append(activity)
        DispatchQueue.main.async { [weak self] in
            self?.makeActivityVisibleMainThread(activity)
        }
    }

    /// Measured 0x9c450: the promotion runs after a two second delay so
    /// short activities never flash progress UI.
    public func makeActivityVisibleMainThread(_ activity: Activity) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.makeActivityVisible(activity)
        }
    }

    /// Measured 0x9c2f8: moves the activity from pending to the END of the
    /// visible activities list.
    public func makeActivityVisible(_ activity: Activity) {
        guard pendingActivities.contains(where: { $0 === activity }) else { return }
        pendingActivities.removeAll { $0 === activity }
        activities.append(activity)
    }

    /// Measured 0x9c4d4: pending activities first, then the visible ones.
    public var allActivities: [Activity] {
        pendingActivities + activities
    }

    // MARK: - Threaded start (0x9c0ec)

    /// Measured 0x9c0ec: refuses an already running activity, refuses while
    /// shutting down, requires registration and a driving owner; then the
    /// activity's status is reset, app nap is held, a low-priority pump
    /// thread named "ActivityType: <type>" is started and recorded.
    public func startThreadedActivity(_ activity: Activity) {
        startThreadedActivity(activity, stackSize: .max)
    }

    public func startThreadedActivity(_ activity: Activity, stackSize: Int) {
        if activity.isRunning { return }
        if shuttingDown { return }
        let registered = activities.contains { $0 === activity }
            || pendingActivities.contains { $0 === activity }
        guard registered else { return }
        guard activity.owner is ActivityMonitorDriver else { return }
        activity.status = 0
        beginAppNapActivity()
        activity.isRunning = true
        let thread = Thread { [weak self] in
            self?.activityThread(activity)
        }
        if stackSize != Int.max && thread.stackSize < stackSize {
            thread.stackSize = stackSize
        }
        thread.name = String(format: "ActivityType: %lu", activity.type)
        threadsLock.lock()
        runningThreads.append(thread)
        threadsLock.unlock()
        thread.start()
    }

    // MARK: - The pump loop (0x9be8c)

    /// Measured 0x9be8c: the pump thread runs at priority 0.25, announces
    /// the activity, then loops [driver performIteration:numProcessed
    /// forActivity:activity] - the iteration index IS the activity's current
    /// numProcessed - bumping numProcessed after each iteration when the
    /// activity asks for it, until the activity is done, cancelled or the
    /// monitor is shutting down. The completion hook runs on the driver,
    /// the activity is cleaned up on the main thread and the thread is
    /// removed from the running set.
    public func activityThread(_ activity: Activity) {
        if !shuttingDown {
            Thread.current.threadPriority = 0.25
            NotificationCenter.default.post(
                name: Self.activityStartedNotification, object: activity)
            while true {
                if activity.isDone { break }
                if activity.status != 0 { break }
                if shuttingDown { break }
                guard let driver = activity.owner as? ActivityMonitorDriver else { break }
                driver.performIteration(activity.numProcessed, forActivity: activity)
                if activity.incrementNumProcessedAfterIteration {
                    activity.numProcessed += 1
                }
                if activity.isDone { break }
            }
            if let driver = activity.owner as? ActivityMonitorDriver {
                driver.iterationsDoneForActivity(activity)
            }
            DispatchQueue.main.async { [weak self] in
                self?.cleanupForActivity(activity)
            }
        }
        threadsLock.lock()
        runningThreads.removeAll { $0 === Thread.current }
        threadsLock.unlock()
        onMainThreadSync {
            self.cleanupForMainThread(activity)
        }
    }

    // MARK: - Cleanup (0x9b9ec / 0x9bac4)

    /// Measured 0x9b9ec: main thread only; forwards to the shared cleanup.
    public func cleanupForActivity(_ activity: Activity) {
        assert(Thread.isMainThread,
               "-[ActivityMonitor cleanupForActivity:] must run on the main thread")
        cleanupForMainThread(activity)
    }

    /// Measured 0x9bac4: removes the activity from the visible list (or the
    /// pending list), announces the removal, ends the app nap hold, stops
    /// the running flag, posts the ended notification, refreshes through
    /// the delegate and clears the activity's owner.
    public func cleanupForMainThread(_ activity: Activity) {
        if let index = activities.firstIndex(where: { $0 === activity }) {
            activities.remove(at: index)
        } else if pendingActivities.contains(where: { $0 === activity }) {
            pendingActivities.removeAll { $0 === activity }
        } else {
            return
        }
        delegate?.didRemoveActivity(activity)
        endAppNapActivity()
        activity.isRunning = false
        NotificationCenter.default.post(
            name: Self.activityEndedNotification, object: activity)
        delegate?.refreshActivity(activity)
        activity.owner = nil
    }

    // MARK: - User cancellation and shutdown (0x9c590 / 0x9bd28 / 0x9bcc4)

    /// Measured 0x9c590: a user cancel empties the total (which makes the
    /// activity done) and stores the cancelled status.
    public func cancelActivityByUser(_ activity: Activity) {
        activity.total = 0
        activity.status = 1
    }

    /// Measured 0x9bcc4: announced through the delegate when the shutdown
    /// drained every pump thread.
    public func threadsFinished() {
        delegate?.threadsDidFinish()
    }

    /// Measured 0x9bd28: marks the monitor shutting down, waits for the
    /// running pump threads (polling at 0.01 second intervals), then
    /// announces the finish on the main thread.
    public func shutdownThread() {
        shuttingDown = true
        while true {
            threadsLock.lock()
            let count = runningThreads.count
            threadsLock.unlock()
            if count == 0 { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        onMainThreadSync {
            self.threadsFinished()
        }
    }

    // MARK: - Registration (0x9c84c / 0x9c934 / 0x9ca44)

    /// Measured 0x9c84c: membership lookup per registration type.
    public func object(_ object: AnyObject, isRegisteredType type: Int) -> Bool {
        registeredObjects[type]?.contains { $0 === object } ?? false
    }

    /// Measured 0x9c934: union into the type's set, creating it on demand.
    public func registerObjects(_ objects: [AnyObject], registrationType type: Int) {
        var set = registeredObjects[type] ?? []
        for object in objects where !set.contains(where: { $0 === object }) {
            set.append(object)
        }
        registeredObjects[type] = set
    }

    /// Measured 0x9ca44: removes the object from the type's set.
    public func unregisterObject(_ object: AnyObject, registrationType type: Int) {
        registeredObjects[type]?.removeAll { $0 === object }
    }

    // MARK: - Document termination (0x9c5d4)

    /// Measured 0x9c5d4: asks the delegate first (returning false on a
    /// veto), then cancels every activity of the document - the forced
    /// variant still refuses to cancel activities of type 23 - and finally
    /// drains the pump threads on a detached shutdown thread. Returns
    /// whether the termination proceeded.
    @discardableResult
    public func terminateActivities(
        forDocument document: AnyObject?, force: Bool, ignoreSave: Bool
    ) -> Bool {
        if let delegate {
            if !delegate.isOkToQuit(document: document, force: force, ignoreSave: ignoreSave) {
                return false
            }
        }
        let candidates: [Activity]
        if let document {
            candidates = allActivities.filter { activity in
                guard activity.document === document else { return false }
                if force && activity.type == 23 { return false }
                return true
            }
        } else {
            candidates = allActivities
        }
        for activity in candidates {
            cancelActivityByUser(activity)
        }
        let thread = Thread { [weak self] in
            self?.shutdownThread()
        }
        thread.start()
        return true
    }

    // MARK: - App nap (0x9ccac)

    /// Measured 0x9ccac: holds a process activity while pump threads run.
    public func beginAppNapActivity() {
        guard appNapActivity == nil else { return }
        appNapActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "ActivityMonitor background activity") as? NSObject
    }

    /// Measured 0x9cde4: releases the held process activity once no activity
    /// remains in either list.
    public func endAppNapActivity() {
        guard appNapActivity != nil, allActivities.isEmpty else { return }
        if let token = appNapActivity {
            ProcessInfo.processInfo.endActivity(token)
        }
        appNapActivity = nil
    }

    /// Measured 0x9cb10: zeroes both out-parameters then sums total and
    /// numProcessed over the visible activities of the given type.
    public func getTotalAndNumProcessed(
        forActivityType type: Int
    ) -> (total: Int, numProcessed: Int) {
        var total = 0
        var numProcessed = 0
        for activity in activities where activity.type == type {
            total += activity.total
            numProcessed += activity.numProcessed
        }
        return (total, numProcessed)
    }

    // MARK: - Helpers

    /// The original's performSelectorOnMainThread:waitUntilDone:YES runs
    /// inline on the main thread and dispatches synchronously otherwise.
    private func onMainThreadSync(_ body: () -> Void) {
        if Thread.isMainThread {
            body()
        } else {
            DispatchQueue.main.sync { body() }
        }
    }
}

/// Activities report their cancellation to the monitor through the measured
/// cancelActivityByUser: selector (0x658030); the monitor IS their delegate.
extension ActivityMonitor: ActivityCancellationObserver {}
