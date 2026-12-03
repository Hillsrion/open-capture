import Foundation

/// Payload dictionary keys of the metadata synchronization manager, measured
/// from the original AppCoreShared constants (chained-fixup CFStrings):
/// "metadata" 0x5e8dc0, "variants" 0x5e0420, "reloadingMetadata" 0x5e8e80,
/// "showConflictAlert" 0x5e8e60, "keepCaptureOneValue" 0x5e8ec0,
/// "mergeAdjustments" 0x5e8ea0, "cancelReload" 0x5f0660.
public enum MetadataSyncPayloadKey {
    public static let metadata = "metadata"
    public static let variants = "variants"
    public static let reloadingMetadata = "reloadingMetadata"
    public static let showConflictAlert = "showConflictAlert"
    public static let keepCaptureOneValue = "keepCaptureOneValue"
    public static let mergeAdjustments = "mergeAdjustments"
    public static let cancelReload = "cancelReload"
}

/// The cancel notification target measured at 0x658030: an activity whose
/// status becomes cancelled reports itself through cancelActivityByUser: to
/// its owner and its delegate, whichever responds.
public protocol ActivityCancellationObserver: AnyObject {
    func cancelActivityByUser(_ activity: Activity)
}

/// The done-consult measured at 0x656e28: when an activity's status or
/// progress says it could be finished, isDone asks the owner (or the
/// delegate) whether it may actually stop.
public protocol ActivityCanStopObserver: AnyObject {
    func activityCanStop(_ activity: Activity) -> Bool
}

/// The activity's listener surface (cancel 0x9b3e0 calls didUpdateActivity:).
public protocol ActivityListener: AnyObject {
    func didUpdateActivity(_ activity: Activity)
}

/// The original's generic progress object (AppCoreShared `Activity`).
/// Measured surface: init sets type, a fresh UUID, startDate = now,
/// isRunning = false and incrementNumProcessedAfterIteration = true
/// (initWithType:cancellable:indeterminate: 0x9ab64; the single-argument
/// variants 0x9ab44/0x9ab50/0x9ab58 default the missing flags to false);
/// cancel sets status = 1 and notifies the listener (0x9b3e0).
public class Activity: NSObject {
    /// Activity types measured on the metadata subclasses: the sync-to-file
    /// activity is 13, autoload is 14, reload is 15.
    public static let metadataSyncToFileType = 13
    public static let metadataAutoLoadType = 14
    public static let metadataReloadType = 15

    /// Status 0 is active; cancel stores 1 (measured, 0x9b3e0/0x1a1a54).
    public let type: Int
    public let uuid: UUID
    private var _status = 0
    public internal(set) var status: Int {
        get { _status }
        set {
            // Measured setStatus: 0x9b254: an unchanged status is ignored and
            // a transition to cancelled reports the activity through
            // cancelActivityByUser: to its owner and delegate.
            guard newValue != _status else { return }
            _status = newValue
            if newValue == 1 {
                if let owner = owner as? ActivityCancellationObserver {
                    owner.cancelActivityByUser(self)
                }
                if let delegate = delegate as? ActivityCancellationObserver {
                    delegate.cancelActivityByUser(self)
                }
            }
        }
    }
    public internal(set) var total: Int = 0
    public internal(set) var numProcessed: Int = 0
    public internal(set) var numProcessedUnsuccessfully: Int = 0
    public var incrementNumProcessedAfterIteration: Bool
    public var isCancellable: Bool
    public var isIndeterminate: Bool
    public var isRunning: Bool = false
    public var startDate: Date
    public var message: String?
    public var secondaryMessage: String?
    public var document: AnyObject?
    public var owner: AnyObject?
    public var delegate: AnyObject?
    public var listener: AnyObject?
    public var userInfo: Any?
    public var progress: Float = 0
    public var progressOverrideValue: Float = 0
    public var isProgressComputationOverridden: Bool = false
    public var isAutoInterruptable: Bool = false

    public init(type: Int, cancellable: Bool = false, indeterminate: Bool = false) {
        self.type = type
        self.uuid = UUID()
        self.isCancellable = cancellable
        self.isIndeterminate = indeterminate
        self.incrementNumProcessedAfterIteration = true
        self.startDate = Date()
        super.init()
    }

    /// Measured 0x9b3e0: cancel stores status 1 and reports to the listener.
    public func cancel() {
        status = 1
        if let listener = listener as? ActivityListener {
            listener.didUpdateActivity(self)
        }
    }

    /// Measured 0x9b424: an activity with status != 0 or
    /// total <= numProcessed consults its owner (or delegate) through
    /// activityCanStop: (0x656e28); neither responding means done, and an
    /// active activity with remaining items is not done.
    public var isDone: Bool {
        if status == 0 && total > numProcessed { return false }
        if let owner = owner as? ActivityCanStopObserver {
            return owner.activityCanStop(self)
        }
        if let delegate = delegate as? ActivityCanStopObserver {
            return delegate.activityCanStop(self)
        }
        return true
    }

    /// Measured 0x9aed8: the override value when computation is overridden,
    /// otherwise numProcessed / total * 100.
    public var percentComplete: Float {
        if isProgressComputationOverridden { return progressOverrideValue }
        guard total > 0 else { return 0 }
        return Float(numProcessed) / Float(total) * 100
    }

    /// Measured 0x9b1d0: NaN before any progress, otherwise the elapsed time
    /// scaled by the remaining fraction, elapsed * (100 - p) / p.
    public var estimatedTimeRemaining: Double {
        let percent = Double(percentComplete)
        guard percent != 0 else { return .nan }
        let elapsed = -startDate.timeIntervalSinceNow
        return elapsed * (100 - percent) / percent
    }

    /// Measured 0x9b0b8 (getTotal:numProcessed:): both counters at once.
    public var totalAndNumProcessed: (total: Int, numProcessed: Int) {
        (total, numProcessed)
    }
}

/// Measured 0x193e20: init goes through initWithType:14 (not cancellable) and
/// seeds an empty ordered autoload queue.
public final class MetadataAutoLoadActivity: Activity {
    public private(set) var itemsToAutoload: [AnyObject] = []

    public init() {
        super.init(type: Activity.metadataAutoLoadType)
    }

    /// Measured 0x193e90: only images not already queued are appended; the
    /// return value is the number of NEWLY added images (set arithmetic on
    /// the original's mutable array via NSSet difference).
    @discardableResult
    public func addImages(_ images: [AnyObject]) -> Int {
        let existing = Set(itemsToAutoload.map(ObjectIdentifier.init))
        var added = 0
        for image in images where !existing.contains(ObjectIdentifier(image)) {
            itemsToAutoload.append(image)
            added += 1
        }
        return added
    }

    /// Measured 0x193f74: nil when empty, otherwise the first image is
    /// returned and removed (firstObject + removeObjectAtIndex:0).
    public func popImage() -> AnyObject? {
        guard !itemsToAutoload.isEmpty else { return nil }
        return itemsToAutoload.removeFirst()
    }
}

/// Measured 0x199588: init goes through initWithType:15 cancellable:true and
/// holds the reload state properties.
public final class MetadataReloadActivity: Activity {
    public var images: [AnyObject] = []
    public var variants: [AnyObject] = []
    public var replaceCaptureOneData: Bool = false
    public var dontShowConflictAlert: Bool = false
    public var cancelRemainingReloads: Bool = false

    public init() {
        super.init(type: Activity.metadataReloadType, cancellable: true)
    }
}

/// Measured 0x19f8fc: init goes through initWithType:13 cancellable:true; the
/// queue is an immutable array that addVariant: copies (arrayByAddingObject:,
/// 0x19f970) and removeAllVariants resets (0x19f9e8). The membership check is
/// an identity lookup (indexOfObject:inRange:, 0x19fa24).
public final class MetadataSyncToFileActivity: Activity {
    public private(set) var variantsToSynchronize: [AnyObject] = []

    public init() {
        super.init(type: Activity.metadataSyncToFileType, cancellable: true)
    }

    public func addVariant(_ variant: AnyObject) {
        variantsToSynchronize.append(variant)
    }

    public func removeAllVariants() {
        variantsToSynchronize.removeAll()
    }

    public func variantAlreadyQueuedForProcessing(_ variant: AnyObject) -> Bool {
        variantsToSynchronize.contains { $0 === variant }
    }
}
