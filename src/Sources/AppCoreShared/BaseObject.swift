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
}
