import Foundation
import ImageIO

/// The camera-RGB white balance estimator in IC::AutoAdjustments (V2012).
/// Uses the camera-RGB proxy pyramid when available. Sensor data supplies the
/// analysis image for newly imported RAWs and EIPs.
package enum AutomaticRAWWhiteBalance {
    package static func gains(in url: URL, rawSize: CGSize, proxyURL: URL? = nil) -> String? {
        guard let version = RawImageEngine.SourceVersion(at: url) else {
            guard url.pathExtension.lowercased() == "cr3", let proxyURL,
                  let result = offlineGains(in: proxyURL, rawSize: rawSize),
                  RawImageEngine.SourceVersion(at: url) == nil else { return nil }
            return result
        }
        guard let width = Int32(exactly: rawSize.width), let height = Int32(exactly: rawSize.height),
              width > 0, height > 0,
              let input = try? OriginalImageInput(at: url), input.extensionHint.lowercased() == "cr3",
              let profile = NativeWhiteBalanceProfile.forOriginal(input),
              let presets = try? input.canonWhiteBalancePresets(),
              presets.map(\.mode) == CameraWhiteBalancePreset.Mode.allCases else { return nil }
        let proxyWidth: Int32 = 960
        let heightAtScale = (Double(height) * Double(proxyWidth) / Double(width)).rounded()
        guard heightAtScale >= 30, heightAtScale <= 2048,
              let proxyHeight = Int32(exactly: heightAtScale) else { return nil }
        let cached = proxyURL.flatMap {
            CaptureOneProxy.readForAutomaticWhiteBalance(at: $0, minimumDate: version.modified,
                                                         rawWidth: Int(width), rawHeight: Int(height))
        }
        guard let rgb = cached?.data ??
            input.sensorProxy(width: width, height: height, proxyWidth: proxyWidth, proxyHeight: proxyHeight)
        else { return nil }
        let properties = input.imageSource().flatMap {
            CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any]
        } ?? [:]
        let exposure = RawImageRep.ExposureMetadata(imageProperties: properties)
        let exposureIndex: Double
        if let iso = exposure.iso, let aperture = exposure.aperture, let seconds = exposure.shutterSpeed {
            exposureIndex = aperture * aperture / (seconds * Double(iso))
        } else {
            exposureIndex = 0
        }
        let proxy = Proxy(width: cached?.width ?? Int(proxyWidth), height: cached?.height ?? Int(proxyHeight), values: rgb)
        guard let result = estimate(proxy: proxy, profile: profile, presets: presets, exposureIndex: exposureIndex),
              RawImageEngine.SourceVersion(at: url) == version else { return nil }
        return profile.gains(for: result)
    }

    private static func offlineGains(in url: URL, rawSize: CGSize) -> String? {
        guard let version = RawImageEngine.SourceVersion(at: url),
              let metadata = CaptureOneProxyMetadata.read(at: url), rawSize == .zero || rawSize == metadata.rawSize,
              metadata.whiteBalance.presets.map(\.mode) == CameraWhiteBalancePreset.Mode.allCases,
              let raster = CaptureOneProxy.readForAutomaticWhiteBalance(at: url, minimumDate: version.modified,
                  rawWidth: Int(metadata.rawSize.width), rawHeight: Int(metadata.rawSize.height)) else { return nil }
        let proxy = Proxy(width: raster.width, height: raster.height, values: raster.data)
        let camera = metadata.whiteBalance
        guard let result = estimate(proxy: proxy, profile: camera.profile, presets: camera.presets,
                                    exposureIndex: metadata.exposureIndex),
              RawImageEngine.SourceVersion(at: url) == version else { return nil }
        return camera.profile.gains(for: result)
    }

    struct Proxy {
        let width: Int
        let height: Int
        let values: [UInt16]

        func pixel(x: Int, y: Int) -> SIMD3<Double> {
            let index = (y * width + x) * 3
            return SIMD3(Double(values[index]), Double(values[index + 1]), Double(values[index + 2]))
        }

        // The native box filter discards the remainder in each RGB16 pass.
        func boxBlur() -> Proxy {
            let outputWidth = width - 4
            let outputHeight = height - 4
            var output = [UInt16](repeating: 0, count: outputWidth * outputHeight * 3)
            for y in 0..<outputHeight {
                for x in 0..<outputWidth {
                    var sum = SIMD3<Int32>.zero
                    for row in y..<(y + 5) {
                        for column in x..<(x + 5) {
                            let index = (row * width + column) * 3
                            sum &+= SIMD3(Int32(values[index]), Int32(values[index + 1]), Int32(values[index + 2]))
                        }
                    }
                    let index = (y * outputWidth + x) * 3
                    output[index] = UInt16(sum.x / 25)
                    output[index + 1] = UInt16(sum.y / 25)
                    output[index + 2] = UInt16(sum.z / 25)
                }
            }
            return Proxy(width: outputWidth, height: outputHeight, values: output)
        }
    }

    private struct Tile {
        let gains: SIMD3<Double>
        let weight: Double
        let blueCoverage: Double
        let greenCoverage: Double
    }

    private struct Limits {
        var minimumKelvin: Float = 2000
        var maximumKelvin: Float = 9000
        var minimumTint: Float = -10
        var maximumTint: Float = 10
    }

    static func estimate(proxy: Proxy, profile: NativeWhiteBalanceProfile, presets: [CameraWhiteBalancePreset],
                         exposureIndex: Double) -> KelvinTint? {
        guard proxy.width >= 30, proxy.height >= 30,
              proxy.values.count == proxy.width * proxy.height * 3,
              !presets.isEmpty else { return nil }
        let referenceModes: Set<CameraWhiteBalancePreset.Mode> = [.daylight, .cloudy, .flash]
        let referencePresets = presets.filter { referenceModes.contains($0.mode) }
        guard referencePresets.count == referenceModes.count else { return nil }
        let reference = referencePresets.reduce(SIMD3<Double>.zero) { $0 + $1.sensorGains } / Double(referencePresets.count)
        var limits = Limits()
        for preset in presets {
            guard let white = profile.kelvinTint(from: preset.sensorGains) else { continue }
            limits.minimumKelvin = min(limits.minimumKelvin, white.kelvin)
            limits.maximumKelvin = max(limits.maximumKelvin, white.kelvin)
            limits.minimumTint = min(limits.minimumTint, white.tint)
            limits.maximumTint = max(limits.maximumTint, white.tint)
        }

        let smoothed = proxy.boxBlur().boxBlur()
        let width = smoothed.width - 2
        let height = smoothed.height - 2
        let tileWidth = width / 10
        let tileHeight = height / 10
        var gainSum = SIMD3<Double>.zero
        var confidence = 0.0
        var blueCoverage = 0.0
        var greenCoverage = 0.0
        for row in 0..<(height / tileHeight) {
            for column in 0..<(width / tileWidth) {
                guard let tile = estimateTile(smoothed, x: (1 + column * tileWidth)..<(1 + (column + 1) * tileWidth),
                                              y: (1 + row * tileHeight)..<(1 + (row + 1) * tileHeight),
                                              reference: reference, profile: profile, limits: limits) else { continue }
                gainSum += tile.gains * tile.weight
                confidence += tile.weight
                blueCoverage += tile.blueCoverage
                greenCoverage += tile.greenCoverage
            }
        }
        guard confidence > 0, let mean = profile.kelvinTint(from: gainSum / confidence) else { return nil }
        let meanGains = gainSum / confidence
        let coverageThreshold = Double(width * height) / 8
        let prior = nearestPreset(presets, to: meanGains, exposureIndex: exposureIndex, threshold: coverageThreshold,
                                  blueCoverage: blueCoverage, greenCoverage: greenCoverage)
        let limitedTint = min(limits.maximumTint, max(limits.minimumTint, mean.tint))
        guard let measured = profile.sensorGains(for: KelvinTint(kelvin: mean.kelvin, tint: limitedTint)) else { return nil }
        let blend = min(0.9, max(0.15, confidence / 50))
        guard let mixed = profile.kelvinTint(from: measured * blend + prior * (1 - blend)) else { return nil }
        let tint = mixed.tint < 0 ? mixed.tint * 0.5 :
            (mixed.tint > limits.maximumTint * 0.5 ? (mixed.tint + limits.maximumTint) * 0.5 : mixed.tint)
        return KelvinTint(kelvin: mixed.kelvin + 100, tint: tint)
    }

    private static func nearestPreset(_ presets: [CameraWhiteBalancePreset], to mean: SIMD3<Double>,
                                      exposureIndex: Double, threshold: Double, blueCoverage: Double,
                                      greenCoverage: Double) -> SIMD3<Double> {
        let daylightModes: Set<CameraWhiteBalancePreset.Mode> = [.daylight, .shade, .cloudy, .flash]
        let blueModes: Set<CameraWhiteBalancePreset.Mode> = [.daylight, .shade]
        let greenModes: Set<CameraWhiteBalancePreset.Mode> = [.daylight, .shade, .cloudy]
        var best = presets[0].sensorGains
        var bestDistance = Double.infinity
        for preset in presets {
            var weight = preset.mode == .auto ? 4.0 : 1.0
            if exposureIndex > 10, daylightModes.contains(preset.mode) { weight *= 10 / exposureIndex }
            if exposureIndex > 10, blueCoverage > threshold, blueModes.contains(preset.mode) {
                weight *= max(0.25, threshold / blueCoverage)
            }
            if greenCoverage > threshold, greenModes.contains(preset.mode) {
                weight *= max(0.25, threshold / greenCoverage)
            }
            let red = log2(mean.x / preset.sensorGains.x)
            let blue = log2(mean.z / preset.sensorGains.z)
            let distance = weight * (red * red + blue * blue)
            if distance < bestDistance {
                bestDistance = distance
                best = preset.sensorGains
            }
        }
        return best
    }

    private static func estimateTile(_ proxy: Proxy, x: Range<Int>, y: Range<Int>, reference: SIMD3<Double>,
                                     profile: NativeWhiteBalanceProfile, limits: Limits) -> Tile? {
        var edgeEnergy = SIMD3<Double>.zero
        var blueCount = 0.0
        var greenCount = 0.0
        var textureWeight = 0.0
        for row in y {
            for column in x {
                let raw = proxy.pixel(x: column, y: row)
                let balanced = raw * reference
                if raw.z > 4096, balanced.z > 1.2 * balanced.y, balanced.y > balanced.x { blueCount += 1 }
                if raw.y > 1024 {
                    if balanced.y > 1.1 * balanced.z, balanced.y > balanced.x { greenCount += 0.5 }
                    if balanced.y > 1.21 * balanced.z, balanced.y > 1.1 * balanced.x { greenCount += 1 }
                }
                guard raw.max() < 32768 else { continue }
                let horizontal = proxy.pixel(x: column + 1, y: row) - raw
                let vertical = proxy.pixel(x: column, y: row + 1) - raw
                let sameDirection = horizontal * vertical
                guard sameDirection.min() > 0, horizontal.x * horizontal.y > 0,
                      horizontal.y * horizontal.z > 0 else { continue }

                let energy = (horizontal * horizontal + vertical * vertical) / (65535.0 * 65535.0)
                let corrected = energy * reference * reference
                let agreement = (corrected.y + min(corrected.x, corrected.z)) /
                    (corrected.y + max(corrected.x, corrected.z) + 10 / 65535.0)
                let squared = energy * energy
                edgeEnergy += squared * squared * agreement
                let neutral = balanced.min() / (balanced.max() + 100)
                textureWeight += neutral * neutral
            }
        }
        let area = Double(x.count * y.count)
        guard edgeEnergy.min() > 0, textureWeight > 0 else { return nil }
        let rawGains = SIMD3(pow(edgeEnergy.y / edgeEnergy.x, 0.125), 1, pow(edgeEnergy.y / edgeEnergy.z, 0.125))
        guard let white = profile.kelvinTint(from: rawGains) else { return nil }
        var kelvin = white.kelvin
        var tint = white.tint
        var weight = sqrt(textureWeight / Double((x.count - 1) * (y.count - 1)))
        if kelvin > limits.maximumKelvin { kelvin = limits.maximumKelvin * 1.1; weight *= 0.1 }
        if kelvin < limits.minimumKelvin { kelvin = limits.minimumKelvin * 0.9; weight *= 0.1 }
        if tint > limits.maximumTint { tint = limits.maximumTint; weight *= 0.1 }
        if tint < limits.minimumTint { tint = limits.minimumTint; weight *= 0.1 }
        guard let gains = profile.sensorGains(for: KelvinTint(kelvin: kelvin, tint: tint)) else { return nil }
        return Tile(gains: gains, weight: weight, blueCoverage: 2 * blueCount * blueCount / area,
                    greenCoverage: 2 * greenCount * greenCount / area)
    }
}
