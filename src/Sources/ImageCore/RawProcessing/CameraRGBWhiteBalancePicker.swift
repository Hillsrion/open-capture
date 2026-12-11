import Foundation

/// The camera-space color prepass and sample geometry of the EOS R picker.
enum CameraRGBWhiteBalancePicker {
    private static let previewScale: Float = 4 / 7
    private static let sampleRadius = 2
    private static let luma = SIMD3<Float>(0.299, 0.587, 0.114)
    private static let guidedLuma = SIMD3<Float>(0.25, 0.5, 0.25)

    static func sample(at point: CGPoint, in preview: NativeAutoSourceSearch.RGB16Plane, iso: Int)
        -> SIMD3<Float>? {
        guard preview.width == 3840, preview.height == 2560, (0...1).contains(point.x),
              (0...1).contains(point.y), let noise = Noise(iso: iso, scale: previewScale) else { return nil }
        let x = Int(Float(point.x) * 6720)
        let y = Int(Float(point.y) * 4480)
        let xSamples = taps(around: x, size: 6720)
        let ySamples = taps(around: y, size: 4480)
        let columns = xSamples.map(\.index)
        let rows = ySamples.map(\.index)
        guard let sourceLeft = columns.min(), let sourceRight = columns.max(),
              let sourceTop = rows.min(), let sourceBottom = rows.max() else { return nil }
        let halo = noise.colorHalo
        let width = sourceRight + 2 - sourceLeft
        let height = sourceBottom + 2 - sourceTop
        let source = readRegion(preview, x: sourceLeft - halo, y: sourceTop - halo,
                                width: width + 2 * halo, height: height + 2 * halo)
        let cleaned = filterColors(source, noise: noise)
        let rgb = sharpenedSample(cleaned, xSamples: xSamples, ySamples: ySamples,
                                  sourceLeft: sourceLeft, sourceTop: sourceTop, rawY: y)
        return gains(from: rgb)
    }

    static func sample(at point: CGPoint, in original: OriginalImageInput, iso: Int) -> SIMD3<Float>? {
        guard (0...1).contains(point.x), (0...1).contains(point.y),
              let noise = Noise(iso: iso, scale: 1) else { return nil }
        let halo = noise.colorHalo
        let radius = sampleRadius + halo + BayerWhiteBalanceDemosaic.halo + BayerGreenBalance.halo
        let left = sensorSampleCenter(point.x, length: 6720) - radius
        let top = sensorSampleCenter(point.y, length: 4480) - radius
        let side = 2 * radius + 1
        guard let raw = original.eosRBayerPatch(left: left, top: top, side: side) else { return nil }
        let blackLevel = Float(raw.blackLevel)
        let balanced = BayerGreenBalance.correct(raw.pixels, side: side, left: left, top: top,
                                                  blackLevel: blackLevel, transition: noise.greenTransition)
        let source = BayerWhiteBalanceDemosaic.makeRGB(balanced, side: side - 2 * BayerGreenBalance.halo,
                                                      left: left + BayerGreenBalance.halo,
                                                      top: top + BayerGreenBalance.halo, blackLevel: blackLevel,
                                                      readOffset: noise.demosaicReadOffset,
                                                      aliasingStrength: iso >= 1000 ? 1 : 0.5)
        let cleaned = filterColors(source, noise: noise)
        let sum = cleaned.rgb.reduce(SIMD3<Float>.zero) { $0 + quantized($1) }
        return gains(from: sum)
    }

    static func eosRGreenTransition(iso: Int) -> Float {
        Noise.greenTransition(iso: iso)
    }

    private static func sensorSampleCenter(_ position: CGFloat, length: Int) -> Int {
        // The native uncached sample extends one photosite past either exact endpoint.
        position == 0 ? -1 : Int(Float(position) * Float(length))
    }

    private static func gains(from rgb: SIMD3<Float>) -> SIMD3<Float>? {
        guard rgb.y > 0 else { return nil }
        let count = Float((2 * sampleRadius + 1) * (2 * sampleRadius + 1))
        return SIMD3(rgb.y / max(rgb.x, count), 1, rgb.y / max(rgb.z, count))
    }

    struct Image {
        let width: Int
        let height: Int
        var rgb: [SIMD3<Float>]

        subscript(x: Int, y: Int) -> SIMD3<Float> {
            rgb[y * width + x]
        }

        init(width: Int, height: Int, pixel: (Int, Int) -> SIMD3<Float>) {
            self.width = width
            self.height = height
            var rgb: [SIMD3<Float>] = []
            rgb.reserveCapacity(width * height)
            for y in 0..<height {
                for x in 0..<width { rgb.append(pixel(x, y)) }
            }
            self.rgb = rgb
        }

        func map(_ pixel: (SIMD3<Float>) -> SIMD3<Float>) -> Image {
            Image(width: width, height: height) { x, y in pixel(self[x, y]) }
        }

        func transposed() -> Image {
            Image(width: height, height: width) { x, y in self[y, x] }
        }
    }

    private static func readRegion(_ preview: NativeAutoSourceSearch.RGB16Plane, x: Int, y: Int,
                                   width: Int, height: Int) -> Image {
        func reflected(_ i: Int, limit: Int) -> Int {
            min(abs(i), 2 * (limit - 1) - abs(i))
        }
        return Image(width: width, height: height) { sx, sy in
            let column = reflected(x + sx, limit: preview.width)
            let row = reflected(y + sy, limit: preview.height)
            let index = (row * preview.width + column) * 3
            return SIMD3(Float(preview.data[index]), Float(preview.data[index + 1]), Float(preview.data[index + 2]))
        }
    }

    private struct Fit {
        var source = SIMD3<Float>.one
        var guide = SIMD3<Float>.zero
        var offset = SIMD3<Float>.zero
    }

    private static func filterColors(_ image: Image, noise: Noise) -> Image {
        let guided = noise.guideHalo > 0 ? guideColors(image, noise: noise) : image
        let filtered = noise.highISO?.apply(to: guided) ?? guided
        return reduceColorNoise(filtered, noise: noise)
    }

    private static func guideColors(_ image: Image, noise: Noise) -> Image {
        let radius = noise.fitRadius
        // Brighter captures use green as the guide and retain the original green plane.
        let useGreen = noise.sensorSNR > 30
        let guide = image.rgb.map { useGreen ? $0.y : weighted($0, by: guidedLuma) }
        let fitWidth = image.width - 2 * radius
        let fitHeight = image.height - 2 * radius
        var fits: [Fit] = []
        fits.reserveCapacity(fitWidth * fitHeight)
        for y in radius..<(image.height - radius) {
            for x in radius..<(image.width - radius) {
                fits.append(fit(at: x, y: y, radius: radius, image: image, guide: guide, noise: noise, useGreen: useGreen))
            }
        }
        let smoothing = noise.coefficientRadius
        let halo = radius + smoothing
        let area = Float((2 * smoothing + 1) * (2 * smoothing + 1))
        return Image(width: image.width - 2 * halo, height: image.height - 2 * halo) { x, y in
            var source = SIMD3<Float>.zero
            var weight = SIMD3<Float>.zero
            var offset = SIMD3<Float>.zero
            for row in y...(y + 2 * smoothing) {
                for col in x...(x + 2 * smoothing) {
                    let coefficients = fits[row * fitWidth + col]
                    source += coefficients.source
                    weight += coefficients.guide
                    offset += coefficients.offset
                }
            }
            let original = image[x + halo, y + halo]
            let level = guide[(y + halo) * image.width + x + halo]
            let result = original * (source / area) + level * (weight / area) + offset / area
            return result + (weighted(original, by: guidedLuma) - weighted(result, by: guidedLuma))
        }
    }

    private static func fit(at x: Int, y: Int, radius: Int, image: Image, guide: [Float], noise: Noise,
                            useGreen: Bool) -> Fit {
        var mean = SIMD3<Double>.zero
        var second = SIMD3<Double>.zero
        var cross = SIMD3<Double>.zero
        var guideMean = 0.0
        var guideSecond = 0.0
        for row in (y - radius)...(y + radius) {
            for column in (x - radius)...(x + radius) {
                let i = row * image.width + column
                let value = SIMD3<Double>(image.rgb[i])
                let luma = Double(guide[i])
                mean += value
                second += value * value
                cross += value * luma
                guideMean += luma
                guideSecond += luma * luma
            }
        }
        let size = Double((2 * radius + 1) * (2 * radius + 1))
        let average = SIMD3<Float>(mean / size)
        let luma = Float(guideMean / size)
        let noiseFloor = noise.guideRead * noise.guideRead
        let minimumVariance = noiseFloor * 0.125
        let guideVariance = max(minimumVariance, Float(guideSecond / size) - luma * luma)
        var result = Fit()
        for channel in 0..<3 where !useGreen || channel != 1 {
            let variance = max(minimumVariance, Float(second[channel] / size) - average[channel] * average[channel])
            let covariance = Float(cross[channel] / size) - average[channel] * luma
            let regularization = noiseFloor + max(0, average[channel]) * noise.guideShot
            let guideRegularization = 0.01 * regularization
            let inverse = 1 / (guideVariance + guideRegularization)
            let remainder = max(0, variance - covariance * covariance * inverse)
            let source = remainder / (remainder + regularization)
            let complementary = 1 - source
            let slope = max(0, covariance / (guideVariance + 1))
            let weight = (guideRegularization * slope + covariance * complementary) * inverse
            if abs(weight) <= 8 {
                result.source[channel] = source
                result.guide[channel] = weight
                result.offset[channel] = average[channel] * complementary - luma * weight
            }
        }
        return result
    }

    private static func reduceColorNoise(_ image: Image, noise: Noise) -> Image {
        let normalizedChroma = image.map { value in
            let y = max(0, weighted(value, by: luma)) + noise.lumaOffset
            let inverse = 1 / y
            return SIMD3(y, (value.x - value.y) * inverse, (value.z - value.y) * inverse)
        }
        let vertical = bilateral(normalizedChroma, noise: noise)
        let bothAxes = bilateral(vertical.transposed(), noise: noise).transposed()
        return bothAxes.map { value in
            let red = value.x * value.y
            let blue = value.x * value.z
            let green = ((value.x - red * luma.x) - blue * luma.z) - noise.lumaOffset
            let rgb = SIMD3(max(1, red + green), max(1, green), max(1, blue + green))
            let normalization = min(1.5, (value.x - (noise.lumaOffset - 1)) / (weighted(rgb, by: luma) + 1))
            return rgb * normalization
        }
    }

    private static func bilateral(_ image: Image, noise: Noise) -> Image {
        let radius = noise.bilateralRadius
        return Image(width: image.width, height: image.height - 2 * radius) { x, y in
            let centerY = y + radius
            let center = image[x, centerY]
            let intercept = noise.bilateralReadSquared - noise.bilateralShot * noise.lumaOffset
            let sigma = noise.bilateralShot * center.x + intercept
            let variance = sigma * sigma
            let inverseVariance = 1 / variance
            var total = 0.99 * inverseVariance
            var red = center.y * total
            var blue = center.z * total
            for distance in stride(from: noise.bilateralStep, through: radius, by: noise.bilateralStep) {
                for row in [centerY - distance, centerY + distance] {
                    let neighbor = image[x, row]
                    let lumaDifference = neighbor.x - center.x
                    let redDifference = (neighbor.x * neighbor.y - center.x * center.y) * noise.chromaThreshold
                    let blueDifference = (neighbor.x * neighbor.z - center.x * center.z) * noise.chromaThreshold
                    let maximum = max(lumaDifference * lumaDifference,
                                      max(redDifference * redDifference, blueDifference * blueDifference))
                    let weight = max(0, 1 / (variance + maximum * maximum) - 0.01 * inverseVariance)
                    red += weight * neighbor.y
                    blue += weight * neighbor.z
                    total += weight
                }
            }
            let inverse = 1 / total
            return SIMD3(center.x, red * inverse, blue * inverse)
        }
    }

    private struct Tap {
        let index: Int
        let fraction: Float

        var sharpness: Float {
            let offset = 2 * fraction - 1
            return (1 - offset * offset) * 0.25403210520744324
        }
    }

    private static func taps(around center: Int, size: Int) -> [Tap] {
        let radius = sampleRadius + 1
        return ((center - radius)...(center + radius)).map { coordinate in
            // Reflect in the RAW grid before mapping into the preview grid.
            let absolute = abs(Float(coordinate) + 0.5)
            let reflected = absolute < Float(size) ? absolute : 2 * Float(size - 1) - absolute
            let position = reflected * previewScale - 0.5
            let index = Int(position.rounded(.down))
            return Tap(index: index, fraction: position - Float(index))
        }
    }

    private static func sharpenedSample(_ image: Image, xSamples: [Tap], ySamples: [Tap],
                                        sourceLeft: Int, sourceTop: Int, rawY: Int) -> SIMD3<Float> {
        let sampled = Image(width: xSamples.count, height: ySamples.count) { x, y in
            let column = xSamples[x].index - sourceLeft
            let row = ySamples[y].index - sourceTop
            let fx = xSamples[x].fraction
            let fy = ySamples[y].fraction
            let top = image[column, row] * ((1 - fy) * (1 - fx)) + image[column + 1, row] * ((1 - fy) * fx)
            let bottom = image[column, row + 1] * (fy * (1 - fx)) + image[column + 1, row + 1] * (fy * fx)
            return top + bottom
        }
        let horizontal = Image(width: sampled.width - 2, height: sampled.height) { x, y in
            sharpen(sampled[x, y], sampled[x + 1, y], sampled[x + 2, y], strength: xSamples[x + 1].sharpness)
        }
        var sum = SIMD3<Float>.zero
        for row in 0..<(sampled.height - 2) {
            // In the native four-row loop, its fourth output uses the third
            // row's coefficient. The source rows themselves advance normally.
            let y = rawY - sampleRadius + row
            let coefficient = y & 3 == 3 ? row : row + 1
            for column in 0..<horizontal.width {
                let rgb = sharpen(horizontal[column, row], horizontal[column, row + 1], horizontal[column, row + 2],
                                  strength: ySamples[coefficient].sharpness)
                sum += quantized(rgb)
            }
        }
        return sum
    }

    private static func quantized(_ rgb: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(min(65_535, max(0, rgb.x)).rounded(.towardZero),
              min(65_535, max(0, rgb.y)).rounded(.towardZero),
              min(65_535, max(0, rgb.z)).rounded(.towardZero))
    }

    private static func sharpen(_ before: SIMD3<Float>, _ center: SIMD3<Float>,
                                _ after: SIMD3<Float>, strength: Float) -> SIMD3<Float> {
        center * (1 + 2 * strength) - (before + after) * strength
    }

    private static func weighted(_ value: SIMD3<Float>, by weights: SIMD3<Float>) -> Float {
        let products = value * weights
        return (products.x + products.y) + products.z
    }

    private struct Noise {
        let sensorSNR: Float
        let greenTransition: Float
        let demosaicReadOffset: Int
        let guideRead: Float
        let guideShot: Float
        let fitRadius: Int
        let coefficientRadius: Int
        let bilateralShot: Float
        let bilateralReadSquared: Float
        let lumaOffset: Float
        let chromaThreshold: Float
        let bilateralRadius: Int
        let bilateralStep: Int
        let highISO: HighISOColorNoiseFilter?

        var guideHalo: Int { sensorSNR <= 35 ? fitRadius + coefficientRadius : 0 }
        var colorHalo: Int { guideHalo + (highISO?.halo ?? 0) + bilateralRadius }

        init?(iso: Int, scale: Float) {
            guard let calibration = Self.calibration.first(where: { $0.iso == iso }) else { return nil }
            let rawRead = calibration.read * Float(iso)
            let rawShot = calibration.shot * Float(iso)
            demosaicReadOffset = max(1, Int(rawRead) / 2)
            greenTransition = Self.greenTransition(read: rawRead, shot: rawShot)
            let referenceLevel: Float = 11_796.30078125
            let snr = 10 * log10((referenceLevel * referenceLevel) / (rawRead * rawRead + rawShot * referenceLevel))
            sensorSNR = snr
            if snr < 25 {
                let strength = exp2(Float(-5.5))
                let read = rawRead * strength
                highISO = HighISOColorNoiseFilter(radius: Int(4 * scale), readVariance: read * read,
                                                   shotNoise: rawShot * (strength * strength))
            } else {
                highISO = nil
            }
            let color: Float = highISO == nil ? 10 : 0
            let guideScale = exp2(3 * (color / 50 - 1))
            guideRead = rawRead * guideScale
            guideShot = rawShot * (guideScale * guideScale)
            let windows: [(limit: Float, size: Float)] = [
                (8, 20), (10, 18), (12, 16), (16, 14), (20, 12), (32, 10), (38, 8)
            ]
            let diameter = Int((windows.first { snr < $0.limit }?.size ?? 6) * scale)
            coefficientRadius = diameter / 2
            fitRadius = diameter - coefficientRadius

            let maxLevel: Float = 65_535
            let maxSNR = maxLevel / sqrt(rawShot * maxLevel + rawRead * rawRead)
            let strength = color - (maxSNR < 10 ? 70 : 50)
            let read = rawRead * exp2(0.04 * strength)
            let shot = rawShot * exp2(0.08 * strength)
            lumaOffset = read + read
            bilateralShot = shot / 3
            let readScaled = read * 0.5773502588272095
            bilateralReadSquared = readScaled * readScaled
            let filteredSNR = 10 * log10((referenceLevel * referenceLevel) / (read * read + shot * referenceLevel))
            chromaThreshold = 1 / min(3, max(1, exp2((filteredSNR - 25) * 0.2)))
            let samplingLevel = maxLevel * (Float(0.18) / 1.5)
            let samplingSNR = 10 * log10((samplingLevel * samplingLevel) /
                                         (rawRead * samplingLevel + rawShot * rawShot))
            let influence = (samplingSNR - 8) / 30
            let baseRadius = min(20, max(8, 20 - 12 * influence))
            let radius = min(20, max(1, Int((baseRadius * scale).rounded(.up))))
            bilateralRadius = min(40, (2 * radius + 3) & ~3)
            bilateralStep = radius >= 6 ? 4 : 2
        }

        static func greenTransition(iso: Int) -> Float {
            let speed = Double(iso > 0 ? iso : 100)
            let values = calibration.min { abs(Double($0.iso) - speed) < abs(Double($1.iso) - speed) }!
            return greenTransition(read: values.read * Float(values.iso), shot: values.shot * Float(values.iso))
        }

        private static func greenTransition(read: Float, shot: Float) -> Float {
            let snrSquared: Float = 400
            return min(65_535, 0.5 * snrSquared *
                       (shot + sqrt(shot * shot + 4 * read * read / snrSquared)))
        }

        // Calibration of the Canon EOS R sensor's read and shot noise by ISO.
        private static let calibration: [(iso: Int, read: Float, shot: Float)] = [
            (50, 0.1486679, 0.0253749), (100, 0.0902466, 0.0128003), (125, 0.0889218, 0.0123901),
            (160, 0.051389, 0.0104121), (200, 0.0500631, 0.0101652), (250, 0.0478842, 0.0099213),
            (320, 0.0322292, 0.0094462), (400, 0.0327997, 0.0093093), (500, 0.0334792, 0.0092121),
            (640, 0.0248488, 0.008886), (800, 0.0250936, 0.008853), (1000, 0.0253618, 0.0087832),
            (1250, 0.020543, 0.0088434), (1600, 0.0204046, 0.0086147), (2000, 0.0206377, 0.0085236),
            (2500, 0.0180155, 0.0085473), (3200, 0.0176181, 0.0082729), (4000, 0.0178395, 0.0081362),
            (5000, 0.0155023, 0.0079862), (6400, 0.0151774, 0.0076286), (8000, 0.0153552, 0.0075317),
            (10000, 0.0155215, 0.0074132), (12800, 0.0152955, 0.0070283), (16000, 0.0154063, 0.0068638),
            (20000, 0.0153488, 0.0064598), (25600, 0.0150663, 0.005906), (32000, 0.0153525, 0.0054093),
            (40000, 0.0152685, 0.0048415), (51200, 0.0147219, 0.0043946), (102400, 0.0113696, 0.0040886)
        ]
    }
}
