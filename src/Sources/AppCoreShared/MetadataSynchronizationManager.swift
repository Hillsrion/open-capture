import AppKit
import Foundation

/// The image-side contract the metadata synchronization manager drives. The
/// original calls these through performSelectorOnMainThread (selectors
/// measured at 0x660ae8 setImageMetadataWithDictionary:,
/// 0x655468 conflictCheckWithVariantsDictionary: and
/// 0x660ae0 setImageMetadataFromSyncWithDictionary:); loadMetadataInfo and
/// setMetadataAutoloadPending are direct calls. The payload is an
/// NSMutableDictionary because the reload conflict check reports its
/// decisions back through the same dictionary.
public protocol MetadataSynchronizationImage: AnyObject {
    var path: String? { get }
    var isOffline: Bool { get }
    var syncDocument: AnyObject? { get }
    func loadMetadataInfo() -> Any?
    func setMetadataAutoloadPending(_ pending: Bool)
    func setImageMetadataWithDictionary(_ dictionary: NSMutableDictionary)
    func conflictCheckWithVariantsDictionary(_ dictionary: NSMutableDictionary)
    func setImageMetadataFromSyncWithDictionary(_ dictionary: NSMutableDictionary)
}

/// The variant-side contract: the manager reads the owning image, aliveness
/// and the per-variant condition lock (syncMetadataLock) used to handshake
/// with the main-thread file sync (measured 0x1a25b4/0x1a1d0c).
public protocol MetadataSynchronizationVariant: AnyObject {
    var image: (any MetadataSynchronizationImage)? { get }
    var isAlive: Bool { get }
    var syncMetadataLock: NSConditionLock { get }
    var syncDocument: AnyObject? { get }
}

/// The original AppCoreShared singleton that pumps metadata between sidecar
/// files and the document in cooperative iterations (a driver loop calls
/// performIteration:forActivity: until done, then iterationsDoneForActivity:
/// as the completion hook). Every law below is measured from the original
/// binary: the dispatch order (SyncToFile, then AutoLoad, then Reload,
/// assertion "Unknown/unexpected activity class : %@" otherwise, lines
/// 352/364), the ignore window (ivar +0x8), the owned autoload and
/// sync-to-file activities (+0x10/+0x18) and the enabled checks reading the
/// "MetadataSyncing" tri-state default (category getters 0x1aa930/0x1aa954).
public final class MetadataSynchronizationManager {
    public static let shared = MetadataSynchronizationManager()
    init() {}

    // MARK: - Ignore window (measured 0x1a2a88/0x1a2a90/0x1a2ac0/0x1a2ac8)

    public private(set) var autoSyncForVariantsIgnored = false

    public func ignoreAutoSyncForVariants() {
        autoSyncForVariantsIgnored = true
    }

    public func acknowledgeAutoSyncForVariants() {
        autoSyncForVariantsIgnored = false
    }

    // MARK: - Owned activities (ivars +0x10 and +0x18)

    public private(set) var metadataAutoLoadActivity: MetadataAutoLoadActivity?
    public private(set) var metadataSyncToFileActivity: MetadataSyncToFileActivity?

    // MARK: - Enabled checks (0x1a07e4 / 0x1a0838)

    /// The original consults the NSUserDefaults(Image) category getter
    /// (0x1aa930: integerForKey:"MetadataSyncing" > 0) and returns false
    /// while the ignore window is open.
    public var autoloadEnabled: Bool {
        !autoSyncForVariantsIgnored
            && UserDefaults.standard.integer(forKey: XMPManager.metadataSyncingDefaultsKey) > 0
    }

    /// The category getter at 0x1aa954: the same integer must be > 1.
    public var autosyncEnabled: Bool {
        !autoSyncForVariantsIgnored
            && UserDefaults.standard.integer(forKey: XMPManager.metadataSyncingDefaultsKey) > 1
    }

    // MARK: - Environment seams (measured [current] consults, class 0x669000+0xb60)

    /// syncVariantMetadata: returns immediately under Quick Look (0x1a1fd0).
    public var quickLookModeEnabled: () -> Bool = { false }
    /// The offline-images alert is only presented from the Mac UI (0x1a1320).
    public var macUIEnabled: () -> Bool = { true }
    /// The measured offline alert: warning style, "Offline images will be
    /// skipped" / "Unable to load metadata from offline images. They will be
    /// skipped.", buttons "OK" and "Cancel" (0x1a133c..0x1a14c4); the reload
    /// is abandoned when the answer is Cancel (runModal 1001).
    public var offlineImagesAlert: (_ message: String, _ informative: String,
                                    _ okTitle: String, _ cancelTitle: String) -> Bool =
        { message, informative, okTitle, cancelTitle in
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = informative
        alert.addButton(withTitle: okTitle)
        alert.addButton(withTitle: cancelTitle)
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Queueing (0x1a088c / 0x1a1168 / 0x1a1f78 / 0x1a1de4)

    /// The original hands every fresh activity to
    /// [ActivityMonitor sharedInstance] (addActivity:forObject:userInfo:
    /// then startThreadedActivity:). The seam allows tests to isolate the
    /// manager from the shared singleton.
    public var activityMonitor: ActivityMonitor = .shared

    /// Measured 0x1a088c: enqueues images for the autoload activity, reusing
    /// the owned activity while one is open. A fresh activity receives the
    /// document of any queued image, incrementNumProcessedAfterIteration and
    /// is registered with the pump.
    public func addImagesForAutoload(_ images: [any MetadataSynchronizationImage]) {
        guard autoloadEnabled, let first = images.first else { return }
        let existed = metadataAutoLoadActivity != nil
        if metadataAutoLoadActivity == nil {
            metadataAutoLoadActivity = MetadataAutoLoadActivity()
        }
        let activity = metadataAutoLoadActivity!
        if !existed {
            activity.document = first.syncDocument
        }
        let added = activity.addImages(images.map { $0 as AnyObject })
        activity.total += added
        if !existed {
            activity.incrementNumProcessedAfterIteration = true
            activityMonitor.addActivity(activity, forObject: self, userInfo: nil)
            activityMonitor.startThreadedActivity(activity)
        }
    }

    /// Measured 0x1a1168: marks every variant's image as having a pending
    /// autoload, collects the images, presents the offline alert when any
    /// image is offline (only from the Mac UI) and abandons the reload on
    /// Cancel, then creates a FRESH reload activity per call with the image
    /// and variant lists and starts it.
    public func addVariantsForReload(_ variants: [any MetadataSynchronizationVariant]) {
        var images: [any MetadataSynchronizationImage] = []
        var anyOffline = false
        for variant in variants {
            guard let image = variant.image else { continue }
            image.setMetadataAutoloadPending(true)
            if !images.contains(where: { $0 === image }) { images.append(image) }
            anyOffline = anyOffline || image.isOffline
        }
        if macUIEnabled() && anyOffline {
            let ok = offlineImagesAlert(
                NSLocalizedString("Offline images will be skipped", comment: ""),
                NSLocalizedString(
                    "Unable to load metadata from offline images. They will be skipped.", comment: ""),
                NSLocalizedString("OK", comment: ""),
                NSLocalizedString("Cancel", comment: "")
            )
            if !ok { return }
        }
        let activity = MetadataReloadActivity()
        activity.images = images.map { $0 as AnyObject }
        activity.variants = variants.map { $0 as AnyObject }
        activity.total = images.count
        activity.document = variants.first?.syncDocument
        activityMonitor.addActivity(activity, forObject: self, userInfo: nil)
        activityMonitor.startThreadedActivity(activity)
    }

    /// Measured 0x1a1f78: queues variants for the file sync, reusing the
    /// owned sync-to-file activity while one is open, and recounts the total
    /// from the queue.
    public func syncVariantMetadata(_ variants: [any MetadataSynchronizationVariant]) {
        guard !quickLookModeEnabled(), let first = variants.first else { return }
        let existed = metadataSyncToFileActivity != nil
        if metadataSyncToFileActivity == nil {
            metadataSyncToFileActivity = MetadataSyncToFileActivity()
        }
        let activity = metadataSyncToFileActivity!
        if !existed {
            activity.document = first.syncDocument
        }
        for variant in variants {
            if !activity.variantAlreadyQueuedForProcessing(variant) {
                activity.addVariant(variant)
            }
        }
        activity.total = activity.variantsToSynchronize.count
        if !existed {
            activityMonitor.addActivity(activity, forObject: self, userInfo: nil)
            activityMonitor.startThreadedActivity(activity)
        }
    }

    /// Measured 0x1a1de4: despite the name this is a query - YES when any of
    /// the image's variants is already queued in the sync-to-file activity.
    public func syncPendingForImage(_ image: any MetadataSynchronizationImage) -> Bool {
        guard let activity = metadataSyncToFileActivity else { return false }
        for object in activity.variantsToSynchronize {
            guard let variant = object as? any MetadataSynchronizationVariant else { continue }
            if variant.image === image { return true }
        }
        return false
    }

    // MARK: - Iteration dispatch (0x1a27e4 / 0x1a2948)

    /// Measured 0x1a27e4: dispatches by activity class, checking
    /// MetadataSyncToFileActivity FIRST, then AutoLoad, then Reload; any
    /// other class trips the assertion "Unknown/unexpected activity class : %@"
    /// (line 352).
    public func performIteration(_ iteration: Int, forActivity activity: Activity) {
        if let syncActivity = activity as? MetadataSyncToFileActivity {
            performIteration(iteration, forMetadataSyncToFileActivity: syncActivity)
        } else if let autoLoadActivity = activity as? MetadataAutoLoadActivity {
            performIteration(iteration, forMetadataAutoLoadActivity: autoLoadActivity)
        } else if let reloadActivity = activity as? MetadataReloadActivity {
            performIteration(iteration, forMetadataReloadActivity: reloadActivity)
        } else {
            assertionFailure(
                "Unknown/unexpected activity class : \(type(of: activity))")
        }
    }

    /// Measured 0x1a2948: the completion hook the driver calls when the
    /// iterations for an activity are finished. AutoLoad releases the owned
    /// autoload activity (0x1a0ed0), Reload has nothing to clean up
    /// (0x1a1bb4 is a bare return) and SyncToFile clears the activity's
    /// queue and releases it from the main thread (0x1a26f8).
    public func iterationsDoneForActivity(_ activity: Activity) {
        if let syncActivity = activity as? MetadataSyncToFileActivity {
            iterationsDoneForMetadataSyncToFileActivity(syncActivity)
        } else if let autoLoadActivity = activity as? MetadataAutoLoadActivity {
            iterationsDoneForMetadataAutoLoadActivity(autoLoadActivity)
        } else if activity is MetadataReloadActivity {
            return
        } else {
            assertionFailure(
                "Unknown/unexpected activity class : \(type(of: activity))")
        }
    }

    // MARK: - Autoload iteration (0x1a0ae0)

    /// Measured 0x1a0ae0: one image per iteration is taken from the MANAGER'S
    /// OWN autoload queue (not the passed activity, which only receives the
    /// progress message). The first image's sidecar is loaded when the file
    /// exists, applied on the main thread with reloadingMetadata = true, the
    /// message reports numProcessed + 1 of total, and the image is popped
    /// from the queue on the main thread - missing files still consume the
    /// item.
    public func performIteration(_ iteration: Int, forMetadataAutoLoadActivity activity: MetadataAutoLoadActivity) {
        guard let queueActivity = metadataAutoLoadActivity else { return }
        guard let first = queueActivity.itemsToAutoload.first else { return }
        let image = first as? any MetadataSynchronizationImage
        if let path = image?.path {
            if FileManager.default.fileExists(atPath: path) {
                if let info = image?.loadMetadataInfo() {
                    let payload = NSMutableDictionary()
                    payload[MetadataSyncPayloadKey.metadata] = info
                    payload[MetadataSyncPayloadKey.reloadingMetadata] = true
                    onMainThreadSync {
                        image?.setImageMetadataWithDictionary(payload)
                    }
                }
            }
        }
        activity.message = String(
            format: NSLocalizedString("Autoloaded %d out of %d sets of metadata", comment: ""),
            activity.numProcessed + 1, activity.total)
        onMainThreadSync { [weak self] in
            _ = self?.metadataAutoLoadActivity?.popImage()
        }
    }

    /// Measured 0x1a0ed0: the completion hook releases the owned autoload
    /// activity.
    public func iterationsDoneForMetadataAutoLoadActivity(_ activity: MetadataAutoLoadActivity) {
        metadataAutoLoadActivity = nil
    }

    // MARK: - Reload iteration (0x1a1700)

    /// Measured 0x1a1700: the iteration index selects the image from the
    /// PASSED activity. Offline images and failed loads skip the load. A
    /// successful load runs the main-thread conflict check with the variant
    /// set and reads the decisions the check reports back through the
    /// payload dictionary (dontShowConflictAlert always; replaceCaptureOneData
    /// only when the alert was allowed, absent payload value meaning false;
    /// cancelRemainingReloads always, absent meaning false). Unless the
    /// remaining reloads were cancelled, the final metadata apply then runs
    /// on the main thread. A cancelled activity stores status 1.
    public func performIteration(_ iteration: Int, forMetadataReloadActivity activity: MetadataReloadActivity) {
        guard iteration >= 0, iteration < activity.images.count else { return }
        let image = activity.images[iteration] as? any MetadataSynchronizationImage
        if let image, !image.isOffline {
            if let info = image.loadMetadataInfo() {
                let originalDontShowConflictAlert = activity.dontShowConflictAlert
                let payload = NSMutableDictionary()
                payload[MetadataSyncPayloadKey.metadata] = info
                payload[MetadataSyncPayloadKey.variants] = NSSet(array: activity.variants)
                payload[MetadataSyncPayloadKey.showConflictAlert] =
                    NSNumber(value: !originalDontShowConflictAlert)
                onMainThreadSync {
                    image.conflictCheckWithVariantsDictionary(payload)
                }
                let showAlert = (payload[MetadataSyncPayloadKey.showConflictAlert] as? NSNumber)?.boolValue ?? false
                activity.dontShowConflictAlert = !showAlert
                if !originalDontShowConflictAlert {
                    let keep = payload[MetadataSyncPayloadKey.keepCaptureOneValue] as? NSNumber
                    activity.replaceCaptureOneData = keep == nil ? false : !keep!.boolValue
                }
                let cancelReload = (payload[MetadataSyncPayloadKey.cancelReload] as? NSNumber)?.boolValue ?? false
                activity.cancelRemainingReloads = cancelReload
                if !activity.cancelRemainingReloads {
                    payload[MetadataSyncPayloadKey.keepCaptureOneValue] =
                        NSNumber(value: !activity.replaceCaptureOneData)
                    payload[MetadataSyncPayloadKey.reloadingMetadata] = true
                    onMainThreadSync {
                        image.setImageMetadataWithDictionary(payload)
                    }
                }
            }
        }
        if activity.cancelRemainingReloads {
            activity.status = 1
            return
        }
        activity.message = String(
            format: NSLocalizedString("Reloaded %d out of %d sets of metadata", comment: ""),
            activity.numProcessed + 1, activity.total)
    }

    // MARK: - Sync-to-file iteration (0x1a230c)

    /// Measured 0x1a230c: the iteration index selects the variant from the
    /// PASSED activity. The message is reported with numProcessed AS-IS
    /// (before the pump's increment). Dead variants, offline images and
    /// failed loads end the iteration. The metadata is applied on the main
    /// thread through setImageMetadataFromSyncWithDictionary: with
    /// mergeAdjustments = true, and the worker waits on the variant's
    /// condition lock (condition 1, 20 second budget) until the main thread
    /// signals, then resets the condition to 0.
    public func performIteration(_ iteration: Int, forMetadataSyncToFileActivity activity: MetadataSyncToFileActivity) {
        guard iteration >= 0, iteration < activity.variantsToSynchronize.count else { return }
        guard let variant = activity.variantsToSynchronize[iteration]
            as? any MetadataSynchronizationVariant else { return }
        activity.message = String(
            format: NSLocalizedString("Synchronized %d out of %d sets of metadata", comment: ""),
            activity.numProcessed, activity.total)
        guard let image = variant.image, variant.isAlive, !image.isOffline else { return }
        guard let info = image.loadMetadataInfo() else { return }
        let payload = NSMutableDictionary()
        payload[MetadataSyncPayloadKey.metadata] = info
        payload[MetadataSyncPayloadKey.variants] = NSSet(object: variant as AnyObject)
        payload[MetadataSyncPayloadKey.mergeAdjustments] = true
        onMainThreadSync {
            image.setImageMetadataFromSyncWithDictionary(payload)
        }
        waitForSyncMetadataLock(variant, budget: 20.0)
    }

    /// Measured 0x1a26f8: the completion hook clears the activity's queue and
    /// releases the owned sync-to-file activity, both on the main thread.
    public func iterationsDoneForMetadataSyncToFileActivity(_ activity: MetadataSyncToFileActivity) {
        onMainThreadSync { [weak self] in
            activity.removeAllVariants()
            self?.metadataSyncToFileActivity = nil
        }
    }

    // MARK: - Synchronous paths (0x1a0f3c / 0x1a1bb8)

    /// Measured 0x1a0f3c: reloads one variant's metadata immediately. The
    /// image is marked as having a pending autoload, the metadata is loaded,
    /// the conflict check runs without the alert and without keeping the
    /// Capture One value, and the metadata is applied on the main thread.
    public func synchronousReloadVariant(_ variant: any MetadataSynchronizationVariant) {
        guard let image = variant.image, !image.isOffline else { return }
        image.setMetadataAutoloadPending(true)
        guard let info = image.loadMetadataInfo() else { return }
        let payload = NSMutableDictionary()
        payload[MetadataSyncPayloadKey.metadata] = info
        payload[MetadataSyncPayloadKey.variants] = NSSet(object: variant as AnyObject)
        payload[MetadataSyncPayloadKey.showConflictAlert] = false
        payload[MetadataSyncPayloadKey.keepCaptureOneValue] = false
        payload[MetadataSyncPayloadKey.reloadingMetadata] = true
        onMainThreadSync {
            image.conflictCheckWithVariantsDictionary(payload)
            image.setImageMetadataWithDictionary(payload)
        }
    }

    /// Measured 0x1a1bb8: syncs one variant's metadata to its sidecar
    /// immediately, waiting on the variant's condition lock with a 10 second
    /// budget (the iteration path uses 20).
    public func synchronousSyncVariant(_ variant: any MetadataSynchronizationVariant) {
        guard let image = variant.image, !image.isOffline else { return }
        guard let info = image.loadMetadataInfo() else { return }
        let payload = NSMutableDictionary()
        payload[MetadataSyncPayloadKey.metadata] = info
        payload[MetadataSyncPayloadKey.variants] = NSSet(object: variant as AnyObject)
        payload[MetadataSyncPayloadKey.mergeAdjustments] = true
        onMainThreadSync {
            image.setImageMetadataFromSyncWithDictionary(payload)
        }
        waitForSyncMetadataLock(variant, budget: 10.0)
    }

    // MARK: - Helpers

    private func waitForSyncMetadataLock(_ variant: any MetadataSynchronizationVariant, budget: TimeInterval) {
        let lock = variant.syncMetadataLock
        let deadline = Date().addingTimeInterval(budget)
        let acquired = lock.lock(whenCondition: 1, before: deadline)
        if acquired {
            lock.unlock(withCondition: 0)
        } else {
            // Measured static string 0x5f06c0.
            NSLog("The sync metadata lock timed out. This may end up in a deadlock on the main thread!!")
        }
    }

    /// The original's performSelectorOnMainThread:waitUntilDone:YES and
    /// performBlockOnMainThread:waitUntilDone:YES run inline on the main
    /// thread and dispatch synchronously otherwise.
    private func onMainThreadSync(_ body: () -> Void) {
        if Thread.isMainThread {
            body()
        } else {
            DispatchQueue.main.sync { body() }
        }
    }
}

/// The pump contract the original checks before starting a thread
/// (respondsToSelector: performIteration:forActivity: 0x65e020) and calls at
/// completion (iterationsDoneForActivity: 0x65c508); the manager's methods
/// already match it.
extension MetadataSynchronizationManager: ActivityMonitorDriver {}
