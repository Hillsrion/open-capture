import XCTest
@testable import AppCoreShared

/// Pins the measured MetadataSynchronizationManager laws: the ignore window
/// and tri-state enabled checks, the queueing paths (autoload reuse + dedup,
/// fresh reload activities with the offline alert, sync-to-file reuse + dedup
/// + recount), the three iteration bodies (queue ownership, message formats,
/// payload keys and conflict read-backs, the condition-lock handshake) and
/// the completion hooks.
final class MetadataSynchronizationManagerTests: XCTestCase {
    private let defaultsKey = XMPManager.metadataSyncingDefaultsKey
    private var previousDefault: Any?
    private var manager: MetadataSynchronizationManager!
    private var monitor: ActivityMonitor!

    override func setUpWithError() throws {
        previousDefault = UserDefaults.standard.object(forKey: defaultsKey)
        UserDefaults.standard.set(2, forKey: defaultsKey)
        manager = MetadataSynchronizationManager()
        // A fresh monitor with the measured shutting-down guard held closed:
        // enqueueing registers the activity without spawning the pump thread,
        // so the tests drive the iterations directly like the pump would.
        monitor = ActivityMonitor()
        monitor.shuttingDown = true
        manager.activityMonitor = monitor
    }

    override func tearDownWithError() throws {
        if let previousDefault {
            UserDefaults.standard.set(previousDefault, forKey: defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }

    // MARK: - Test doubles

    private final class TestSyncImage: MetadataSynchronizationImage {
        var path: String?
        var isOffline = false
        var syncDocument: AnyObject?
        var loadedInfo: Any? = ["image": "info"]
        var autoloadPending: [Bool] = []
        var applied: [NSMutableDictionary] = []
        var conflictChecked: [NSMutableDictionary] = []
        var synced: [NSMutableDictionary] = []
        var conflictBehavior: ((NSMutableDictionary) -> Void)?
        var syncBehavior: (() -> Void)?

        func loadMetadataInfo() -> Any? { loadedInfo }
        func setMetadataAutoloadPending(_ pending: Bool) { autoloadPending.append(pending) }
        func setImageMetadataWithDictionary(_ dictionary: NSMutableDictionary) {
            applied.append(dictionary)
        }
        func conflictCheckWithVariantsDictionary(_ dictionary: NSMutableDictionary) {
            conflictChecked.append(dictionary)
            conflictBehavior?(dictionary)
        }
        func setImageMetadataFromSyncWithDictionary(_ dictionary: NSMutableDictionary) {
            synced.append(dictionary)
            syncBehavior?()
        }
    }

    private final class TestSyncVariant: MetadataSynchronizationVariant {
        let owner: TestSyncImage
        var alive = true
        let conditionLock = NSConditionLock(condition: 0)
        var syncDocument: AnyObject?
        var syncMetadataLock: NSConditionLock { conditionLock }

        init(owner: TestSyncImage) { self.owner = owner }
        var image: (any MetadataSynchronizationImage)? { owner }
        var isAlive: Bool { alive }
    }

    private func makeImage(path: String? = nil) -> TestSyncImage {
        let image = TestSyncImage()
        image.path = path
        return image
    }

    // MARK: - Enabled checks and the ignore window

    func testTriStateGatesEnabledChecks() {
        UserDefaults.standard.set(0, forKey: defaultsKey)
        XCTAssertFalse(manager.autoloadEnabled)
        XCTAssertFalse(manager.autosyncEnabled)

        UserDefaults.standard.set(1, forKey: defaultsKey)
        XCTAssertTrue(manager.autoloadEnabled)
        XCTAssertFalse(manager.autosyncEnabled)

        UserDefaults.standard.set(2, forKey: defaultsKey)
        XCTAssertTrue(manager.autoloadEnabled)
        XCTAssertTrue(manager.autosyncEnabled)
    }

    func testIgnoreWindowForcesBothChecksOffAndAcknowledgeRestores() {
        manager.ignoreAutoSyncForVariants()
        XCTAssertTrue(manager.autoSyncForVariantsIgnored)
        XCTAssertFalse(manager.autoloadEnabled)
        XCTAssertFalse(manager.autosyncEnabled)

        manager.acknowledgeAutoSyncForVariants()
        XCTAssertFalse(manager.autoSyncForVariantsIgnored)
        XCTAssertTrue(manager.autoloadEnabled)
        XCTAssertTrue(manager.autosyncEnabled)
    }

    // MARK: - Autoload queueing (0x1a088c)

    func testAddImagesForAutoloadCreatesOwnedActivityOnceAndCountsNewImages() {
        let document = NSObject()
        let first = makeImage()
        first.syncDocument = document
        let second = makeImage()

        manager.addImagesForAutoload([first, second])
        let activity = try! XCTUnwrap(manager.metadataAutoLoadActivity)
        XCTAssertEqual(activity.type, Activity.metadataAutoLoadType)
        XCTAssertEqual(activity.total, 2)
        XCTAssertEqual(activity.itemsToAutoload.count, 2)
        XCTAssertTrue(activity.incrementNumProcessedAfterIteration)
        XCTAssertNotNil(activity.document)
        XCTAssertTrue(activity.owner === manager, "the monitor registers the manager as the driving owner")
        XCTAssertEqual(monitor.allActivities.count, 1)

        manager.addImagesForAutoload([second, makeImage()])
        XCTAssertEqual(manager.metadataAutoLoadActivity, activity)
        XCTAssertEqual(activity.total, 3)
        XCTAssertEqual(activity.itemsToAutoload.count, 3)
        XCTAssertEqual(monitor.allActivities.count, 1, "the reused activity is not re-registered")
    }

    func testAddImagesForAutoloadDisabledRespectsPolicyAndIgnoreWindow() {
        UserDefaults.standard.set(0, forKey: defaultsKey)
        manager.addImagesForAutoload([makeImage()])
        XCTAssertNil(manager.metadataAutoLoadActivity)

        UserDefaults.standard.set(2, forKey: defaultsKey)
        manager.ignoreAutoSyncForVariants()
        manager.addImagesForAutoload([makeImage()])
        XCTAssertNil(manager.metadataAutoLoadActivity)
    }

    // MARK: - Autoload iteration (0x1a0ae0)

    func testAutoloadIterationLoadsExistingSidecarAndPopsTheQueue() throws {
        let image = makeImage(path: "/etc/hosts")
        let appliedImage = makeImage(path: "/nonexistent-2ff1/sidecar.xmp")
        manager.addImagesForAutoload([image, appliedImage])
        let activity = try! XCTUnwrap(manager.metadataAutoLoadActivity)

        manager.performIteration(0, forActivity: activity)
        XCTAssertEqual(image.applied.count, 1)
        let payload = try! XCTUnwrap(image.applied.first)
        XCTAssertEqual(payload[MetadataSyncPayloadKey.metadata] as? [String: String], ["image": "info"])
        XCTAssertEqual((payload[MetadataSyncPayloadKey.reloadingMetadata] as? NSNumber)?.boolValue, true)
        XCTAssertTrue(activity.itemsToAutoload.first === appliedImage)

        manager.performIteration(0, forActivity: activity)
        // The missing sidecar is still consumed: message updated and popped.
        XCTAssertEqual(appliedImage.applied.count, 0)
        XCTAssertTrue(activity.itemsToAutoload.isEmpty)
    }

    func testAutoloadIterationReportsNumProcessedPlusOneOfTotal() throws {
        manager.addImagesForAutoload([makeImage(path: "/etc/hosts")])
        let activity = try! XCTUnwrap(manager.metadataAutoLoadActivity)
        activity.total = 5
        activity.numProcessed = 2

        manager.performIteration(0, forActivity: activity)
        XCTAssertEqual(activity.message, "Autoloaded 3 out of 5 sets of metadata")
    }

    func testAutoloadIterationDoesNothingWhenQueueIsEmpty() throws {
        manager.addImagesForAutoload([makeImage(path: "/etc/hosts")])
        let activity = try! XCTUnwrap(manager.metadataAutoLoadActivity)
        manager.performIteration(0, forActivity: activity)
        activity.message = nil

        manager.performIteration(1, forActivity: activity)
        XCTAssertNil(activity.message, "an empty queue leaves the message untouched")
    }

    func testAutoloadCompletionHookReleasesTheOwnedActivity() throws {
        manager.addImagesForAutoload([makeImage()])
        let activity = try! XCTUnwrap(manager.metadataAutoLoadActivity)

        manager.iterationsDoneForActivity(activity)
        XCTAssertNil(manager.metadataAutoLoadActivity)
    }

    // MARK: - Reload queueing (0x1a1168)

    func testAddVariantsForReloadCreatesAFreshActivityPerCall() {
        let imageA = makeImage()
        let imageB = makeImage()
        let variantA = TestSyncVariant(owner: imageA)
        let variantA2 = TestSyncVariant(owner: imageA)
        let variantB = TestSyncVariant(owner: imageB)
        manager.macUIEnabled = { false }

        manager.addVariantsForReload([variantA, variantA2, variantB])
        XCTAssertEqual(monitor.allActivities.count, 1)
        let activity = try! XCTUnwrap(monitor.allActivities.first as? MetadataReloadActivity)
        XCTAssertEqual(activity.type, Activity.metadataReloadType)
        XCTAssertTrue(activity.isCancellable)
        XCTAssertEqual(activity.images.count, 2, "both variants share image A")
        XCTAssertEqual(activity.variants.count, 3)
        XCTAssertEqual(activity.total, 2)
        XCTAssertEqual(imageA.autoloadPending, [true, true])
        XCTAssertEqual(imageB.autoloadPending, [true])

        manager.addVariantsForReload([variantB])
        XCTAssertEqual(monitor.allActivities.count, 2, "each call registers a fresh activity")
        XCTAssertNotEqual(monitor.allActivities[0], monitor.allActivities[1])
    }

    func testAddVariantsForReloadPresentsTheOfflineAlertOnlyFromTheMacUI() {
        let offline = makeImage()
        offline.isOffline = true
        let variant = TestSyncVariant(owner: offline)
        var alertShown = 0
        manager.offlineImagesAlert = { _, _, _, _ in
            alertShown += 1
            return true
        }

        manager.macUIEnabled = { false }
        manager.addVariantsForReload([variant])
        XCTAssertEqual(alertShown, 0)
        XCTAssertEqual(monitor.allActivities.count, 1)

        manager.macUIEnabled = { true }
        manager.addVariantsForReload([variant])
        XCTAssertEqual(alertShown, 1)
        XCTAssertEqual(monitor.allActivities.count, 2)
    }

    func testAddVariantsForReloadCancelAbandonsTheReload() {
        let offline = makeImage()
        offline.isOffline = true
        let variant = TestSyncVariant(owner: offline)
        manager.offlineImagesAlert = { _, _, _, _ in false }

        manager.addVariantsForReload([variant])
        XCTAssertEqual(monitor.allActivities.count, 0)
    }

    // MARK: - Reload iteration (0x1a1700)

    private func makeReloadActivity(images: [TestSyncImage]) -> MetadataReloadActivity {
        let activity = MetadataReloadActivity()
        activity.images = images
        activity.total = images.count
        return activity
    }

    func testReloadIterationRunsTheConflictCheckAndAppliesTheReadBackDecisions() throws {
        let image = makeImage()
        let activity = makeReloadActivity(images: [image])
        activity.variants = [TestSyncVariant(owner: image)]
        var initialShowAlert: Bool?
        image.conflictBehavior = { payload in
            initialShowAlert = (payload[MetadataSyncPayloadKey.showConflictAlert] as? NSNumber)?.boolValue
            // The user answers: never show again, do not keep the C1 value,
            // cancel the remaining reloads.
            payload[MetadataSyncPayloadKey.showConflictAlert] = false
            payload[MetadataSyncPayloadKey.keepCaptureOneValue] = false
            payload[MetadataSyncPayloadKey.cancelReload] = true
        }

        manager.performIteration(0, forActivity: activity)
        let checked = try! XCTUnwrap(image.conflictChecked.first)
        XCTAssertEqual((checked[MetadataSyncPayloadKey.metadata] as? [String: String]), ["image": "info"])
        XCTAssertEqual((checked[MetadataSyncPayloadKey.variants] as? NSSet)?.count, 1)
        XCTAssertEqual(initialShowAlert, true, "the check starts with showConflictAlert = !dontShow")
        XCTAssertTrue(activity.dontShowConflictAlert)
        XCTAssertTrue(activity.replaceCaptureOneData)
        XCTAssertTrue(activity.cancelRemainingReloads)
        XCTAssertEqual(activity.status, 1)
        XCTAssertEqual(activity.message, nil, "a cancelled reload stores status 1 without a message")
    }

    func testReloadIterationAppliesMetadataWhenNotCancelled() throws {
        let image = makeImage()
        let activity = makeReloadActivity(images: [image])
        activity.replaceCaptureOneData = true
        image.conflictBehavior = { payload in
            payload[MetadataSyncPayloadKey.showConflictAlert] = true
            payload[MetadataSyncPayloadKey.keepCaptureOneValue] = true
        }

        manager.performIteration(0, forActivity: activity)
        XCTAssertFalse(activity.dontShowConflictAlert)
        XCTAssertFalse(activity.replaceCaptureOneData)
        let applied = try! XCTUnwrap(image.applied.first)
        XCTAssertEqual((applied[MetadataSyncPayloadKey.keepCaptureOneValue] as? NSNumber)?.boolValue, true)
        XCTAssertEqual((applied[MetadataSyncPayloadKey.reloadingMetadata] as? NSNumber)?.boolValue, true)
        XCTAssertEqual(activity.message, "Reloaded 1 out of 1 sets of metadata")
    }

    func testReloadIterationSkipsOfflineImagesButStillReportsTheMessage() {
        let offline = makeImage()
        offline.isOffline = true
        let activity = makeReloadActivity(images: [offline])

        manager.performIteration(0, forActivity: activity)
        XCTAssertEqual(offline.conflictChecked.count, 0)
        XCTAssertEqual(activity.message, "Reloaded 1 out of 1 sets of metadata")
    }

    func testReloadIterationReadsBackTheReplaceDecisionOnlyWhenAlertWasAllowed() throws {
        let image = makeImage()
        let activity = makeReloadActivity(images: [image])
        activity.dontShowConflictAlert = true
        XCTAssertEqual((activity.variants as NSArray).count, 0)

        manager.performIteration(0, forActivity: activity)
        XCTAssertFalse(activity.replaceCaptureOneData,
                       "the replace decision is not read back after dont-show was set")
    }

    // MARK: - Sync-to-file queueing (0x1a1f78)

    func testSyncVariantMetadataReusesTheOwnedActivityAndDeduplicates() {
        let image = makeImage()
        let variant = TestSyncVariant(owner: image)

        manager.syncVariantMetadata([variant])
        let activity = try! XCTUnwrap(manager.metadataSyncToFileActivity)
        XCTAssertEqual(activity.type, Activity.metadataSyncToFileType)
        XCTAssertTrue(activity.isCancellable)
        XCTAssertEqual(activity.total, 1)

        manager.syncVariantMetadata([variant])
        XCTAssertEqual(activity.variantsToSynchronize.count, 1, "the same variant is not queued twice")
        XCTAssertEqual(activity.total, 1)
        XCTAssertEqual(monitor.allActivities.count, 1)
    }

    func testSyncVariantMetadataReturnsUnderQuickLook() {
        manager.quickLookModeEnabled = { true }
        manager.syncVariantMetadata([TestSyncVariant(owner: makeImage())])
        XCTAssertNil(manager.metadataSyncToFileActivity)
    }

    func testSyncPendingForImageIsAQueueMembershipQuery() {
        let imageA = makeImage()
        let imageB = makeImage()
        let variant = TestSyncVariant(owner: imageA)
        manager.syncVariantMetadata([variant])

        XCTAssertTrue(manager.syncPendingForImage(imageA))
        XCTAssertFalse(manager.syncPendingForImage(imageB))
    }

    // MARK: - Sync-to-file iteration (0x1a230c)

    func testSyncToFileIterationAppliesMergedAdjustmentsAndWaitsForTheLock() throws {
        let image = makeImage()
        let variant = TestSyncVariant(owner: image)
        image.syncBehavior = { [lock = variant.conditionLock] in
            lock.lock()
            lock.unlock(withCondition: 1)
        }
        manager.syncVariantMetadata([variant])
        let activity = try! XCTUnwrap(manager.metadataSyncToFileActivity)

        manager.performIteration(0, forActivity: activity)
        let payload = try! XCTUnwrap(image.synced.first)
        XCTAssertEqual(payload[MetadataSyncPayloadKey.metadata] as? [String: String], ["image": "info"])
        XCTAssertEqual((payload[MetadataSyncPayloadKey.variants] as? NSSet)?.count, 1)
        XCTAssertEqual((payload[MetadataSyncPayloadKey.mergeAdjustments] as? NSNumber)?.boolValue, true)
        XCTAssertEqual(variant.conditionLock.condition, 0, "the worker resets the lock to idle")
        XCTAssertEqual(activity.message, "Synchronized 0 out of 1 sets of metadata",
                       "the sync message reports numProcessed as-is")
    }

    func testSyncToFileIterationSkipsDeadVariantsAndOfflineImages() {
        let dead = makeImage()
        let deadVariant = TestSyncVariant(owner: dead)
        deadVariant.alive = false
        let offline = makeImage()
        offline.isOffline = true
        let missing = makeImage()
        missing.loadedInfo = nil

        let activity = MetadataSyncToFileActivity()
        activity.addVariant(deadVariant)
        activity.addVariant(TestSyncVariant(owner: offline))
        activity.addVariant(TestSyncVariant(owner: missing))
        activity.total = 3

        manager.performIteration(0, forActivity: activity)
        manager.performIteration(1, forActivity: activity)
        manager.performIteration(2, forActivity: activity)
        XCTAssertEqual(dead.synced.count, 0)
        XCTAssertEqual(offline.synced.count, 0)
        XCTAssertEqual(missing.synced.count, 0)
        XCTAssertEqual(activity.message, "Synchronized 0 out of 3 sets of metadata")
    }

    func testSyncToFileCompletionHookClearsTheQueueAndReleasesTheOwnedActivity() throws {
        manager.syncVariantMetadata([TestSyncVariant(owner: makeImage())])
        let activity = try! XCTUnwrap(manager.metadataSyncToFileActivity)

        manager.iterationsDoneForActivity(activity)
        XCTAssertTrue(activity.variantsToSynchronize.isEmpty)
        XCTAssertNil(manager.metadataSyncToFileActivity)
    }

    // MARK: - Dispatch (0x1a27e4 / 0x1a2948)

    func testPerformIterationDispatchesByActivityClass() throws {
        let syncImage = makeImage()
        let syncVariant = TestSyncVariant(owner: syncImage)
        syncImage.syncBehavior = { [lock = syncVariant.conditionLock] in
            lock.unlock(withCondition: 1)
        }
        manager.syncVariantMetadata([syncVariant])
        let syncActivity = try! XCTUnwrap(manager.metadataSyncToFileActivity)

        manager.performIteration(0, forActivity: syncActivity)
        XCTAssertEqual(syncImage.synced.count, 1)

        let autoImage = makeImage(path: "/etc/hosts")
        manager.addImagesForAutoload([autoImage])
        let autoActivity = try! XCTUnwrap(manager.metadataAutoLoadActivity)
        manager.performIteration(0, forActivity: autoActivity)
        XCTAssertEqual(autoImage.applied.count, 1)
    }

    func testIterationsDoneForReloadIsANoOp() {
        let activity = MetadataReloadActivity()
        activity.cancelRemainingReloads = true
        manager.iterationsDoneForActivity(activity)
        XCTAssertTrue(activity.cancelRemainingReloads)
    }

    // MARK: - Synchronous paths (0x1a0f3c / 0x1a1bb8)

    func testSynchronousReloadVariantAppliesWithoutTheConflictAlert() throws {
        let image = makeImage()
        let variant = TestSyncVariant(owner: image)

        manager.synchronousReloadVariant(variant)
        XCTAssertEqual(image.autoloadPending, [true])
        let checked = try! XCTUnwrap(image.conflictChecked.first)
        XCTAssertEqual((checked[MetadataSyncPayloadKey.showConflictAlert] as? NSNumber)?.boolValue, false)
        XCTAssertEqual((checked[MetadataSyncPayloadKey.keepCaptureOneValue] as? NSNumber)?.boolValue, false)
        XCTAssertEqual((checked[MetadataSyncPayloadKey.reloadingMetadata] as? NSNumber)?.boolValue, true)
        XCTAssertEqual(image.applied.count, 1)
    }

    func testSynchronousPathsSkipOfflineVariants() {
        let offline = makeImage()
        offline.isOffline = true
        let variant = TestSyncVariant(owner: offline)

        manager.synchronousReloadVariant(variant)
        manager.synchronousSyncVariant(variant)
        XCTAssertEqual(offline.conflictChecked.count, 0)
        XCTAssertEqual(offline.synced.count, 0)
        XCTAssertEqual(offline.autoloadPending, [], "the offline path sets no pending flag")
    }

    func testSynchronousSyncVariantAppliesAndResetsTheLock() throws {
        let image = makeImage()
        let variant = TestSyncVariant(owner: image)
        image.syncBehavior = { [lock = variant.conditionLock] in
            lock.unlock(withCondition: 1)
        }

        manager.synchronousSyncVariant(variant)
        let payload = try! XCTUnwrap(image.synced.first)
        XCTAssertEqual((payload[MetadataSyncPayloadKey.mergeAdjustments] as? NSNumber)?.boolValue, true)
        XCTAssertEqual(variant.conditionLock.condition, 0)
    }
}
