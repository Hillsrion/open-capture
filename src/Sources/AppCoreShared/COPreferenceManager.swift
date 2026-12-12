import SwiftUI
import Combine
import CoreImage
import ImageCore

/// Application display settings are independent of variant adjustments.
public final class COPreferenceManager: ObservableObject {
    public static let shared = COPreferenceManager()
    private let defaults: UserDefaults
    @Published public var exposureSettings: ExposureSettings {
        didSet { exposureSettings.save(changesFrom: oldValue, to: defaults) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        exposureSettings = ExposureSettings(defaults: defaults)
    }

    public struct ExposureSettings: Equatable {
        public var highlightThreshold: Double = 250
        public var shadowThreshold: Double = 0
        public var highlightColor = Color(.sRGB, red: 1, green: 0, blue: 0)
        public var shadowColor = Color(.sRGB, red: 0, green: 0, blue: 1)
        public var showShadowWarning = false

        public init() {}

        fileprivate init(defaults: UserDefaults) {
            func level(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
                guard let value = defaults.object(forKey: key) as? NSNumber, value.doubleValue.isFinite else { return fallback }
                return min(range.upperBound, max(range.lowerBound, value.doubleValue.rounded()))
            }
            highlightThreshold = level("HighlightWarningLevel", 250, 155...255)
            shadowThreshold = level("ShadowWarningLevel", 0, 0...100)
            showShadowWarning = defaults.bool(forKey: "ShadowWarningEnabled")
            highlightColor = DisplayColor.readColor(defaults.string(forKey: "HighlightWarningColorString")) ?? highlightColor
            shadowColor = DisplayColor.readColor(defaults.string(forKey: "ShadowWarningColorString")) ?? shadowColor
        }

        fileprivate func save(changesFrom old: Self, to defaults: UserDefaults) {
            if highlightThreshold != old.highlightThreshold {
                defaults.set(Int(Self.level(highlightThreshold, fallback: 250)), forKey: "HighlightWarningLevel")
            }
            if shadowThreshold != old.shadowThreshold {
                defaults.set(Int(Self.level(shadowThreshold, fallback: 0)), forKey: "ShadowWarningLevel")
            }
            if showShadowWarning != old.showShadowWarning {
                defaults.set(showShadowWarning, forKey: "ShadowWarningEnabled")
            }
            if highlightColor != old.highlightColor {
                defaults.set(DisplayColor.json(highlightColor), forKey: "HighlightWarningColorString")
            }
            if shadowColor != old.shadowColor {
                defaults.set(DisplayColor.json(shadowColor), forKey: "ShadowWarningColorString")
            }
        }

        private static func level(_ value: Double, fallback: UInt8) -> UInt8 {
            value.isFinite ? UInt8(max(0, min(255, value.rounded()))) : fallback
        }

        public var renderer: COExposureWarningRenderer {
            COExposureWarningRenderer(
                highlightLevel: Self.level(highlightThreshold, fallback: 250),
                shadowLevel: showShadowWarning ? Self.level(shadowThreshold, fallback: 0) : nil,
                highlightColor: DisplayColor.components(highlightColor), shadowColor: DisplayColor.components(shadowColor))
        }
    }
}

package enum DisplayColor {
    // NSColor(CrossPlatformShim) colorWithJSON: and dictionary, 0x145f50 and 0x1460a0.
    package static func readColor(_ string: String?) -> Color? {
        guard let string,
              let fields = try? JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any]
        else { return nil }
        if let name = fields["name"] as? String {
            guard let color = ["red": NSColor.red, "green": .green, "blue": .blue, "yellow": .yellow,
                        "cyan": .cyan, "magenta": .magenta, "black": .black, "white": .white][name]
            else { return nil }
            return Color(nsColor: color)
        }
        guard let r = fields["red"] as? Double, let g = fields["green"] as? Double,
              let b = fields["blue"] as? Double else { return nil }
        return Color(.sRGB, red: r, green: g, blue: b)
    }

    package static func components(_ color: Color) -> CIColor {
        let rgb = NSColor(color).usingColorSpace(.sRGB) ?? .black
        return CIColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
    }

    package static func json(_ color: Color) -> String? {
        let c = components(color)
        let fields: [String: CGFloat] = ["red": c.red, "green": c.green, "blue": c.blue, "alpha": 1]
        return (try? JSONEncoder().encode(fields)).map { String(decoding: $0, as: UTF8.self) }
    }
}
