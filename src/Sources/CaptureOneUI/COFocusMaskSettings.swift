import CoreImage
import Combine
import Foundation
import SwiftUI
import AppCoreShared

@MainActor
public final class COFocusMaskSettings: ObservableObject {
    public static let shared = COFocusMaskSettings()

    @Published public var threshold: Double {
        didSet { defaults.set(threshold, forKey: Keys.threshold) }
    }
    @Published public var opacity: Double {
        didSet { defaults.set(opacity / 100, forKey: Keys.opacity) }
    }
    @Published public var tint: Color {
        didSet { defaults.set(DisplayColor.json(tint), forKey: Keys.color) }
    }

    public var color: CIColor { DisplayColor.components(tint) }

    private static let palette = [
        Color(.sRGB, red: 0, green: 1, blue: 0),
        Color(.sRGB, red: 1, green: 0.12, blue: 0.08),
        Color(.sRGB, red: 0.08, green: 0.45, blue: 1)
    ]

    // Keep the original three programmatic presets available.
    public var colorIndex: Int {
        get { Self.palette.firstIndex(of: tint) ?? -1 }
        set { if Self.palette.indices.contains(newValue) { tint = Self.palette[newValue] } }
    }

    public func reset() {
        threshold = 250
        opacity = 40
        tint = Self.palette[0]
    }

    private let defaults: UserDefaults

    private enum Keys {
        static let threshold = "FocusMaskThreshold"
        static let opacity = "FocusMaskOpacity"
        static let color = "FocusMaskColorString"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Previous OpenC1 builds used a 1...95 edge threshold and percent opacity.
        let legacy = (defaults.object(forKey: "COFocusMaskThreshold") as? NSNumber)?.doubleValue
        let migrated: Double = legacy.map { value in
            (200.0 + (value - 1.0) * (300.0 / 94.0)).rounded()
        } ?? 250.0
        let restored = (defaults.object(forKey: Keys.threshold) as? NSNumber)?.doubleValue ?? migrated
        threshold = restored.isFinite ? min(500, max(200, restored)) : 250
        let percent = (defaults.object(forKey: Keys.opacity) as? NSNumber).map { $0.doubleValue * 100 }
            ?? (defaults.object(forKey: "COFocusMaskOpacity") as? NSNumber)?.doubleValue ?? 40
        opacity = percent.isFinite ? min(100, max(0, percent)) : 40
        let index = defaults.integer(forKey: "COFocusMaskColorIndex")
        tint = DisplayColor.readColor(defaults.string(forKey: Keys.color))
            ?? Self.palette[Self.palette.indices.contains(index) ? index : 0]
    }
}
