import Foundation

/// Document-level undo stack reconstructed from the measured NSUndoManager surface.
///
/// Capture One's document owns an NSUndoManager, and the deletion controllers use exactly
/// this surface (measured on POCatalogImageDeletionController 0x1d08c8 and
/// POSessionImageDeletionController 0x22fabc / 0x230c84):
/// `registerUndoWithTarget:handler:` records the inverse closure, the missing-image
/// cleanup runs inside `disableUndoRegistration`/`enableUndoRegistration` windows,
/// `setActionName:` is applied only while `isUndoRegistrationEnabled` and `canUndo`
/// both hold, and the swap handler itself re-registers during playback so the inverse
/// lands on the opposing stack (`isUndoing`/`isRedoing`).
///
/// The headless port has no run loop to close run-loop undo groups, so one registration
/// outside playback opens and closes its own group. During undo or redo, the closures
/// invoked by playback accumulate into the single opposing group, which is how the
/// original's swap handler (moveSourcePaths:toDestinationPaths: with the arrays
/// exchanged) builds the redo entry.
public final class CODocumentUndoManager {
    private struct Entry {
        let handler: () throws -> Void
    }

    private struct Group {
        var actionName: String?
        var entries: [Entry] = []
    }

    private var undoGroups: [Group] = []
    private var redoGroups: [Group] = []
    private var registrationDepth = 0
    private var runningGroup: Group?
    private(set) public var isUndoing = false
    private(set) public var isRedoing = false

    public init() {}

    public var canUndo: Bool { !undoGroups.isEmpty }
    public var canRedo: Bool { !redoGroups.isEmpty }
    public var isUndoRegistrationEnabled: Bool { registrationDepth == 0 }

    /// The name of the group the undo menu would surface, matching how
    /// NSUndoManager's action name attaches to the recorded group.
    public var actionNameOfTopUndoGroup: String? { undoGroups.last?.actionName }

    /// Records an inverse closure. While registration is disabled the call is a no-op
    /// (NSUndoManager drops registrations between disable/enableUndoRegistration).
    /// During playback the closure is recorded onto the opposing stack instead.
    public func registerUndo<T: AnyObject>(withTarget target: T, handler: @escaping (T) throws -> Void) {
        guard isUndoRegistrationEnabled else { return }
        let entry = Entry { try handler(target) }
        if isUndoing || isRedoing {
            runningGroup?.entries.append(entry)
        } else {
            var group = Group(actionName: nil)
            group.entries.append(entry)
            undoGroups.append(group)
            redoGroups.removeAll()
        }
    }

    /// Names the group currently being recorded. Outside playback this is the most
    /// recent undo group; during playback it is the opposing group being built.
    /// With no recorded group the call is a no-op, mirroring the measured gate.
    public func setActionName(_ name: String) {
        if isUndoing || isRedoing {
            runningGroup?.actionName = name
        } else if !undoGroups.isEmpty {
            undoGroups[undoGroups.count - 1].actionName = name
        }
    }

    /// Nestable, as the original's registration windows around the
    /// missing-image collection cleanup are.
    public func disableUndoRegistration() {
        registrationDepth += 1
    }

    public func enableUndoRegistration() {
        registrationDepth = max(0, registrationDepth - 1)
    }

    /// Runs the newest undo group. Entries run in reverse registration order, the
    /// way NSUndoManager pops a group's operations; closures registered by playback
    /// form the redo group. A throwing entry stops the rest of the group and posts
    /// the persistence-failure notification with the message, as there is no
    /// atomic rollback across closures.
    public func undo() {
        guard !isUndoing, !isRedoing, !undoGroups.isEmpty else { return }
        let group = undoGroups.removeLast()
        run(group: group, undoing: true)
    }

    public func redo() {
        guard !isUndoing, !isRedoing, !redoGroups.isEmpty else { return }
        let group = redoGroups.removeLast()
        run(group: group, undoing: false)
    }

    public func clear() {
        undoGroups.removeAll()
        redoGroups.removeAll()
        runningGroup = nil
        registrationDepth = 0
    }

    /// Runs a popped group. The closures re-enter registerUndo during playback; no
    /// property access may span those calls (a held inout of the stacks is what
    /// Swift's exclusivity checking would trip over), so playback only touches
    /// `runningGroup`, and the finished group is appended once playback is over.
    private func run(group: Group, undoing: Bool) {
        if undoing { isUndoing = true } else { isRedoing = true }
        runningGroup = Group(actionName: group.actionName)
        var failure: (String, String)?
        for entry in group.entries.reversed() {
            do {
                try entry.handler()
            } catch {
                failure = ("Undo" + (undoing ? "" : " Redo"), error.localizedDescription)
                break
            }
        }
        // The opposing group keeps the original action name (it was seeded from it):
        // NSUndoManager's redo entry inherits the name unless the caller renames it.
        let built = runningGroup
        runningGroup = nil
        if undoing { isUndoing = false } else { isRedoing = false }
        if let built, !built.entries.isEmpty {
            if undoing { redoGroups.append(built) } else { undoGroups.append(built) }
        }
        if let (operation, message) = failure {
            NotificationCenter.default.post(
                name: .COLayerPersistenceDidFail,
                object: self,
                userInfo: ["message": "\(operation) failed: \(message)"]
            )
        }
    }
}
