import Foundation

/// Reconstructed root class for managed objects in AppCoreShared.
/// Provides integration with ObjectContext and KVO-based change tracking.
public class BaseObject: NSObject, ObservableObject {
    
    public var managedObjectContext: ObjectContext?
    
    public init(managedObjectContext context: ObjectContext?) {
        self.managedObjectContext = context
        super.init()
    }
    
    // MARK: - Change Tracking
    
    public override func willChangeValue(forKey key: String) {
        super.willChangeValue(forKey: key)
    }
    
    public override func didChangeValue(forKey key: String) {
        super.didChangeValue(forKey: key)
        // Notify context of modification
        managedObjectContext?.addToModified(self)
    }
    
    public func notifyChange() {
        self.didChangeValue(forKey: "isModified")
    }

    // MARK: - Measured state flags (BaseObject checkStates:/addStates:/removeStates:)

    /// The original BaseObject keeps a state-flag word consulted through
    /// checkStates:/addStates:/removeStates:; the transient bit is 0x40.
    public internal(set) var stateFlags: UInt = 0

    /// Measured checkStates: (0x43b100-family): all mask bits must be set.
    public func checkStates(_ mask: UInt) -> Bool {
        stateFlags & mask == mask
    }

    public func addStates(_ mask: UInt) {
        stateFlags |= mask
    }

    public func removeStates(_ mask: UInt) {
        stateFlags &= ~mask
    }

    /// Measured BaseObject isTransient (0x246c0): the 0x40 state bit.
    public var isTransient: Bool {
        checkStates(0x40)
    }

    /// Measured BaseObject makePersistable (0x246c8): a transient object
    /// clears the 0x40 bit and registers itself with its context's
    /// inserted set; an already-persistable object is left untouched.
    public func makePersistable() {
        if checkStates(0x40) {
            removeStates(0x40)
            managedObjectContext?.addToInserted(self)
        }
    }

    // MARK: - Measured alive law (BaseObject isAlive 0x24728)

    /// The owning document. The original resolves it through the managed
    /// object context ([self document]); the port keeps a direct
    /// reference the owning catalog/session assigns at creation - the
    /// same substitution the folder-hierarchy family documents for its
    /// context fetches.
    public var owningDocument: AnyObject?

    /// The owning document's closed state. The original asks its document
    /// through documentWasClosed; the port keeps the flag directly.
    public var owningDocumentWasClosed = false

    /// The deleted state ([self isDeleted] in the original; the port
    /// keeps a plain flag - the managed-object deletion machinery is not
    /// part of this surface).
    public var isDeleted = false

    /// Measured BaseObject isAlive (0x24728): NO when deleted, NO
    /// without an owning document, NO once the owning document was
    /// closed - otherwise YES. The Swift name avoids the VariantBase
    /// isAlive surface (MOVariant isAlive 0x183c88) ported earlier;
    /// the measured selector is the comment's law.
    public func objectIsAlive() -> Bool {
        if isDeleted { return false }
        if owningDocument == nil { return false }
        return !owningDocumentWasClosed
    }
}
