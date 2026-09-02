import CoreImage
import Combine
import Foundation

@MainActor
public final class COFocusMaskSettings: ObservableObject {
    public static let shared = COFocusMaskSettings()

    @Published public var threshold: Double {
        didSet { defaults.set(threshold, forKey: Keys.threshold) }
    }
    @Published public var opacity: Double {
        didSet { defaults.set(opacity, forKey: Keys.opacity) }
    }
    @Published public var colorIndex: Int {
        didSet { defaults.set(colorIndex, forKey: Keys.colorIndex) }
    }

    public var color: CIColor {
        switch colorIndex {
        case 1: return CIColor(red: 1, green: 0.12, blue: 0.08)
        case 2: return CIColor(red: 0.08, green: 0.45, blue: 1)
        default: return CIColor(red: 0.12, green: 1, blue: 0.2)
        }
    }

    private let defaults: UserDefaults

    private enum Keys {
        static let threshold = "COFocusMaskThreshold"
        static let opacity = "COFocusMaskOpacity"
        static let colorIndex = "COFocusMaskColorIndex"
    }

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        threshold = defaults.object(forKey: Keys.threshold) == nil
            ? 35
            : defaults.double(forKey: Keys.threshold)
        opacity = defaults.object(forKey: Keys.opacity) == nil
            ? 50
            : defaults.double(forKey: Keys.opacity)
        colorIndex = defaults.object(forKey: Keys.colorIndex) == nil
            ? 0
            : defaults.integer(forKey: Keys.colorIndex)
    }
}
