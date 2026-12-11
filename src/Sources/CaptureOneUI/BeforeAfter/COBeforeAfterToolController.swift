import Combine
import Foundation

/// The persistence surface the original configuration reads and writes
/// (`stringForKey:`, `boolForKey:`, `setObject:forKey:`, `setBool:forKey:`).
/// The shared instance is built with the process defaults (Main
/// `+[CompareBeforeAfterConfiguration sharedInstance]`, 0x1011a2d8c).
public protocol BeforeAfterPersistence: AnyObject {
    func string(forKey key: String) -> String?
    func bool(forKey key: String) -> Bool
    func set(_ value: Any?, forKey key: String)
    func set(_ value: Bool, forKey key: String)
}

extension UserDefaults: BeforeAfterPersistence {}

/// Reconstructed controller for the Before/After comparison tool (UI-013).
/// The laws are the original ApplicationBusinessRules
/// `CompareBeforeAfterConfiguration` (0x1d74..0x221c): a persisted enabled
/// flag, a persisted mode, a split position, and the listener keys
/// 1 = enabled, 2 = mode, 3 = split position.
public final class COBeforeAfterToolController: ObservableObject {
    public static let shared = COBeforeAfterToolController(persistence: UserDefaults.standard)

    public static let modePersistenceKey = "BeforeAfterMode"
    public static let enabledPersistenceKey = "BeforeAfterEnabled"

    /// Every enable change and every switch to the split mode starts over
    /// from the middle (`fmov d0, #0.5` at 0x2094 and 0x211c).
    public static let initialSplitPosition = 0.5

    /// The persisted mode names are "Before" and "Split" (`stringForKey:`
    /// 0x1f38, `keyForString:` 0x1f54); the raw values are the keys.
    public enum Mode: Int {
        /// Mode 0: the whole Viewer shows the Before image.
        case fullView = 0
        /// Mode 1: a vertical line at `splitPosition` separates the Before
        /// on the left from the After on the right.
        case splitScreen = 1

        public var persistedValue: String {
            switch self {
            case .fullView: return "Before"
            case .splitScreen: return "Split"
            }
        }

        /// `keyForString:` answers 0 for anything but "Split", including a
        /// store that has no mode yet.
        public init(persistedValue: String?) {
            self = persistedValue == Mode.splitScreen.persistedValue ? .splitScreen : .fullView
        }
    }

    /// `initWithPersistence:supportsModes:` (0x1d80): Split and the middle
    /// position, then the stored mode and flag when a store is supplied.
    /// `init` (0x1d74) passes no store, so a bare configuration keeps Split.
    public init(persistence: BeforeAfterPersistence? = nil, supportsModes: Bool = true) {
        self.persistence = persistence
        self.supportsModes = supportsModes
        let storedMode = persistence.map {
            Self.reduce(Mode(persistedValue: $0.string(forKey: Self.modePersistenceKey)).rawValue, supportsModes: supportsModes)
        } ?? .splitScreen
        let storedEnabled = persistence?.bool(forKey: Self.enabledPersistenceKey) ?? false
        // The initialization only reads the store: the wrappers are seeded
        // directly so the observers below do not run.
        _mode = Published(wrappedValue: storedMode)
        _isEnabled = Published(wrappedValue: storedEnabled)
        appliedMode = storedMode
        appliedEnabled = storedEnabled
    }

    private let persistence: BeforeAfterPersistence?
    /// `modesSupported`: a configuration without the CMFeatureBeforeAfterModes
    /// capability reduces every mode to the full view.
    public let supportsModes: Bool
    private var appliedEnabled = false
    private var appliedMode: Mode = .splitScreen

    @Published public var isEnabled = false {
        didSet {
            // `setEnabled:` returns early when the flag did not change.
            guard isEnabled != appliedEnabled else { return }
            appliedEnabled = isEnabled
            splitPosition = Self.initialSplitPosition
            persist(.enabled)
        }
    }

    @Published public var mode: Mode = .splitScreen {
        didSet {
            defer { isEnabled = true }
            // An unchanged mode only makes sure the tool is on.
            guard mode != appliedMode else { return }
            let requested = mode
            let reduced = Self.reduce(requested.rawValue, supportsModes: supportsModes)
            // Published before the assignment: the observer of the reduced
            // value then sees an applied mode and only enables the tool.
            appliedMode = reduced
            if mode != reduced { mode = reduced }
            if requested == .splitScreen { splitPosition = Self.initialSplitPosition }
            persist(.mode)
        }
    }

    @Published public var splitPosition = COBeforeAfterToolController.initialSplitPosition

    /// The long press on the Viewer that shows the Before while held; it is
    /// not part of the persisted configuration.
    @Published public var isLongPressingBefore: Bool = false

    private enum Property {
        case enabled, mode
    }

    /// `reduceToSupportedMode:` (0x20d8).
    private static func reduce(_ key: Int, supportsModes: Bool) -> Mode {
        supportsModes ? Mode(rawValue: key) ?? .fullView : .fullView
    }

    /// `persist:` (0x1fb0): key 1 stores the flag, key 2 the mode name.
    private func persist(_ property: Property) {
        guard let persistence else { return }
        switch property {
        case .enabled:
            persistence.set(isEnabled, forKey: Self.enabledPersistenceKey)
        case .mode:
            persistence.set(mode.persistedValue, forKey: Self.modePersistenceKey)
        }
    }

    public func toggle() {
        isEnabled.toggle()
    }

    public func setMode(_ mode: Mode) {
        self.mode = mode
    }

    /// The View menu's "Switch Before/After mode" command
    /// (`switchBeforeAfterMode:`): the two modes alternate.
    public func switchMode() {
        setMode(mode == .fullView ? .splitScreen : .fullView)
    }
}
