import Foundation
import ImageIO

package struct KelvinTint: Hashable {
    package let kelvin: Float
    package let tint: Float

    package init(kelvin: Float, tint: Float) {
        self.kelvin = kelvin
        self.tint = tint
    }
}

package struct RAWWhiteBalance: Hashable {
    let target: KelvinTint
    let asShot: KelvinTint?

    package init(target: KelvinTint, asShot: KelvinTint?) {
        self.target = target
        self.asShot = asShot
    }

    static func target(from settings: IC_ProcessSettings) -> KelvinTint {
        settings.rawWhiteBalance?.target ?? KelvinTint(kelvin: settings.kelvin, tint: settings.tint)
    }
}

package struct OriginalWhiteBalance {
    package let profile: NativeWhiteBalanceProfile
    package let presets: [CameraWhiteBalancePreset]
    package let cachedGeometry: (size: CGSize, orientation: NativeRawCanvasGeometry.Orientation)?

    package init?(at url: URL) {
        guard let input = try? OriginalImageInput(at: url) else { return nil }
        self.init(original: input)
    }

    init?(original input: OriginalImageInput) {
        guard let profile = NativeWhiteBalanceProfile.forOriginal(input) else { return nil }
        self.init(profile: profile, presets: (try? input.canonWhiteBalancePresets()) ?? [])
    }

    package init?(cachedProxy: URL) {
        guard let metadata = CaptureOneProxyMetadata.read(at: cachedProxy) else { return nil }
        self.init(profile: metadata.whiteBalance.profile, presets: metadata.whiteBalance.presets,
                  cachedGeometry: (metadata.rawSize, .init(exif: metadata.orientation)))
    }

    init(profile: NativeWhiteBalanceProfile, presets: [CameraWhiteBalancePreset],
         cachedGeometry: (size: CGSize, orientation: NativeRawCanvasGeometry.Orientation)? = nil) {
        self.profile = profile
        self.presets = presets
        self.cachedGeometry = cachedGeometry
    }

    func sensorGains(for settings: IC_ProcessSettings) -> SIMD3<Double>? {
        let isAsShot = settings.rawWhiteBalance.map { $0.target == $0.asShot }
            ?? (settings.kelvin == 5000 && settings.tint == 0)
        if isAsShot, let shot = presets.first(where: { $0.mode == .shot }) {
            return shot.sensorGains
        }
        return profile.sensorGains(for: RAWWhiteBalance.target(from: settings))
    }
}

package enum RawWhiteBalancePicker {
    /// Samples before the development chain, in the unrotated source's
    /// top-left normalized coordinates.
    package static func gains(at point: CGPoint, in url: URL, rawSize: CGSize, proxyURL: URL? = nil) -> String? {
        guard let version = RawImageEngine.SourceVersion(at: url) else {
            guard url.pathExtension.lowercased() == "cr3", let proxyURL,
                  let result = offlineGains(at: point, proxyURL: proxyURL, rawSize: rawSize),
                  RawImageEngine.SourceVersion(at: url) == nil else { return nil }
            return result
        }
        guard let width = Int32(exactly: rawSize.width), let height = Int32(exactly: rawSize.height),
              let input = try? OriginalImageInput(at: url), input.extensionHint.lowercased() == "cr3",
              let profile = NativeWhiteBalanceProfile.forOriginal(input) else { return nil }
        let calibrated: SIMD3<Float>? = {
            guard width == 6720, height == 4480, let source = input.imageSource(),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                  let iso = RawImageRep.ExposureMetadata(imageProperties: properties).iso else { return nil }
            // The native picker samples the sensor while the original is online.
            if let gains = CameraRGBWhiteBalancePicker.sample(at: point, in: input, iso: iso) {
                return gains
            }
            if let proxyURL, let preview = CaptureOneProxy.readFull(at: proxyURL, minimumDate: version.modified,
                                                                  width: 3840, height: 2560) {
                return CameraRGBWhiteBalancePicker.sample(at: point, in: preview, iso: iso)
            }
            return nil
        }()
        let gains = calibrated ?? input.sampleWhiteBalance(at: point, width: width, height: height)
            .map { SIMD3($0.red, 1, $0.blue) }
        guard let gains,
              RawImageEngine.SourceVersion(at: url) == version else { return nil }
        return serialized(gains, profile: profile)
    }

    private static func offlineGains(at point: CGPoint, proxyURL: URL, rawSize: CGSize) -> String? {
        guard let version = RawImageEngine.SourceVersion(at: proxyURL),
              let metadata = CaptureOneProxyMetadata.read(at: proxyURL),
              metadata.rawSize == CGSize(width: 6720, height: 4480), rawSize == .zero || rawSize == metadata.rawSize,
              let iso = metadata.iso,
              let preview = CaptureOneProxy.readFull(at: proxyURL, minimumDate: version.modified, width: 3840, height: 2560),
              let gains = CameraRGBWhiteBalancePicker.sample(at: point, in: preview, iso: iso),
              RawImageEngine.SourceVersion(at: proxyURL) == version else { return nil }
        return serialized(gains, profile: metadata.whiteBalance.profile)
    }

    private static func serialized(_ gains: SIMD3<Float>, profile: NativeWhiteBalanceProfile) -> String? {
        let serialized = "\(Double(gains.x));1;\(Double(gains.z))"
        return profile.kelvinTint(from: serialized) == nil ? nil : serialized
    }
}

/// Converts Capture One's camera-space gain triplet using measured neutral
/// gains. The interpolation uses inverse square root Kelvin and the red share
/// of the red-plus-blue gains. Tint scales both gains relative to green.
package struct NativeWhiteBalanceProfile {
    private struct Sample {
        let inverseRootKelvin: Double
        let redShare: Double
        let sum: Double
        var increasingTemperature: Double { -inverseRootKelvin }
    }

    package let cameraModel: String
    private let samples: [Sample]

    package static func forOriginal(at url: URL) -> Self? {
        (try? OriginalImageInput(at: url)).flatMap(forOriginal)
    }

    static func forOriginal(_ input: OriginalImageInput) -> Self? {
        guard let source = input.imageSource(),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              FullResolutionImageSource.isRAW(typeIdentifier: CGImageSourceGetType(source) as String?,
                                              properties: properties),
              let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
              tiff[kCGImagePropertyTIFFMake] as? String == "Canon",
              tiff[kCGImagePropertyTIFFModel] as? String == "Canon EOS R" else { return nil }
        return canonEOSR
    }

    package static let canonEOSR: Self? = {
        guard let url = Bundle.module.url(forResource: "Canon EOS R White Balance", withExtension: "csv",
                                          subdirectory: "Resources"),
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let samples = contents.split(whereSeparator: \.isNewline).dropFirst().compactMap { row -> Sample? in
            let values = row.split(separator: ",").compactMap { Double($0) }
            guard values.count == 3, values.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
            return Sample(inverseRootKelvin: 1 / sqrt(values[0]), redShare: values[1] / (values[1] + values[2]),
                          sum: values[1] + values[2])
        }
        guard samples.count >= 2,
              zip(samples, samples.dropFirst()).allSatisfy({
                  $0.inverseRootKelvin > $1.inverseRootKelvin && $0.redShare < $1.redShare
              }) else { return nil }
        return Self(cameraModel: "Canon EOS R", samples: samples)
    }()

    package func kelvinTint(from gains: String) -> KelvinTint? {
        let parts = gains.split(separator: ";", omittingEmptySubsequences: false)
        let values = parts.compactMap { Double($0) }
        guard parts.count == 3, values.count == 3 else { return nil }
        return kelvinTint(from: SIMD3(values[0], values[1], values[2]))
    }

    func kelvinTint(from gains: SIMD3<Double>) -> KelvinTint? {
        guard gains.x.isFinite, gains.y.isFinite, gains.z.isFinite,
              gains.x > 0, gains.y > 0, gains.z > 0 else { return nil }
        let sum = gains.x + gains.z
        let redShare = gains.x / sum
        guard sum.isFinite else { return nil }
        let sample = interpolate(at: redShare, by: \.redShare)
        let kelvin = Float(1 / (sample.inverseRootKelvin * sample.inverseRootKelvin))
        let tint = Float(100 * (sum / gains.y / sample.sum - 1))
        guard tint.isFinite else { return nil }
        return KelvinTint(kelvin: kelvin, tint: tint)
    }

    package func gains(for value: KelvinTint) -> String? {
        guard let gains = sensorGains(for: value) else { return nil }
        return "\(Double(Float(gains.x)));1;\(Double(Float(gains.z)))"
    }

    func sensorGains(for value: KelvinTint) -> SIMD3<Double>? {
        guard value.kelvin.isFinite, value.kelvin > 0, value.tint.isFinite else { return nil }
        let sample = interpolate(at: -1 / sqrt(Double(value.kelvin)), by: \.increasingTemperature)
        // The native converter caps the multiplier to 0.001...1.999.
        let sum = sample.sum * min(1.999, max(0.001, 1 + Double(value.tint) / 100))
        return SIMD3(sample.redShare * sum, 1, (1 - sample.redShare) * sum)
    }

    private func interpolate(at position: Double, by keyPath: KeyPath<Sample, Double>) -> Sample {
        func coordinate(_ sample: Sample) -> Double {
            sample[keyPath: keyPath]
        }
        var lower = 0
        var upper = samples.count - 1
        let position = min(coordinate(samples[upper]), max(coordinate(samples[lower]), position))
        while upper - lower > 1 {
            let middle = (upper + lower) / 2
            if coordinate(samples[middle]) <= position { lower = middle } else { upper = middle }
        }
        let first = samples[lower], last = samples[upper]
        let progress = (position - coordinate(first)) / (coordinate(last) - coordinate(first))
        return Sample(inverseRootKelvin: first.inverseRootKelvin + progress * (last.inverseRootKelvin - first.inverseRootKelvin),
                      redShare: first.redShare + progress * (last.redShare - first.redShare),
                      sum: first.sum + progress * (last.sum - first.sum))
    }
}
