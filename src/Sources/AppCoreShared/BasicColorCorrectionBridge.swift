import Foundation
import ImageCore

/// Translates the Basic Color Editor's eight swatches into renderable color wedges.
public enum BasicColorCorrectionBridge {
    public static let swatchCount = 8

    public static func corrections(
        hue: [Double],
        saturation: [Double],
        lightness: [Double]
    ) -> [IC_ColorCorrection] {
        (0..<swatchCount).compactMap { index in
            let hueShift = value(hue, at: index)
            let saturationShift = value(saturation, at: index)
            let lightnessShift = value(lightness, at: index)
            guard hueShift != 0 || saturationShift != 0 || lightnessShift != 0 else { return nil }

            let center = Double(index) / Double(swatchCount)
            let halfWidth = 0.5 / Double(swatchCount)
            var correction = IC_ColorCorrection()
            correction.hueRotation = Float(hueShift)
            correction.saturationChange = Float(saturationShift)
            correction.lightnessChange = Float(lightnessShift)
            correction.lowHue = Float(wrapped(center - halfWidth))
            correction.highHue = Float(wrapped(center + halfWidth))
            correction.lowSaturation = 0
            correction.highSaturation = 1
            correction.smoothness = 0.2
            return correction
        }
    }

    public static func values(_ object: Any?, count: Int = swatchCount) -> [Double] {
        let values: [Double]
        if let object = object as? [Double] {
            values = object
        } else if let object = object as? [Float] {
            values = object.map(Double.init)
        } else if let object = object as? [NSNumber] {
            values = object.map(\.doubleValue)
        } else if let data = object as? Data,
                  let decoded = try? JSONDecoder().decode([Double].self, from: data) {
            values = decoded
        } else {
            values = []
        }
        return Array((values + Array(repeating: 0, count: count)).prefix(count))
    }

    private static func value(_ values: [Double], at index: Int) -> Double {
        values.indices.contains(index) ? values[index] : 0
    }

    private static func wrapped(_ value: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: 1)
        return remainder < 0 ? remainder + 1 : remainder
    }
}
