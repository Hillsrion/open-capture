/// Suppresses chroma noise using local variance in camera RGB.
struct HighISOColorNoiseFilter {
    let radius: Int
    let readVariance: Float
    let shotNoise: Float

    var halo: Int { 2 * radius }

    func apply(to image: CameraRGBWhiteBalancePicker.Image) -> CameraRGBWhiteBalancePicker.Image {
        let fitWidth = image.width - halo
        let fitHeight = image.height - halo
        let area = Double((2 * radius + 1) * (2 * radius + 1))
        var coefficients: [SIMD4<Float>] = []
        coefficients.reserveCapacity(fitWidth * fitHeight)
        for y in 0..<fitHeight {
            for x in 0..<fitWidth {
                var totals = SIMD3<Double>.zero
                var squares = SIMD3<Double>.zero
                for row in y...(y + halo) {
                    for column in x...(x + halo) {
                        let value = image[column, row]
                        totals += SIMD3<Double>(value)
                        squares += SIMD3<Double>(value * value)
                    }
                }
                let mean = SIMD3<Float>(totals / area)
                let variance = SIMD3<Float>(squares / area) - mean * mean
                let regularization = SIMD3(max(0, mean.x), max(0, mean.y), max(0, mean.z)) * shotNoise + readVariance
                let relative = variance / regularization
                let strongest = max(1, max(relative.x, max(relative.y, relative.z)))
                let weight = 1 / (strongest * strongest)
                let chroma = (mean - 0.5 * luma(mean)) * weight
                coefficients.append(SIMD4(chroma.x, chroma.y, chroma.z, weight))
            }
        }

        return CameraRGBWhiteBalancePicker.Image(width: fitWidth - halo, height: fitHeight - halo) { x, y in
            var totals = SIMD4<Double>.zero
            for row in y...(y + halo) {
                for column in x...(x + halo) {
                    totals += SIMD4<Double>(coefficients[row * fitWidth + column])
                }
            }
            let mean = SIMD4<Float>(totals / area)
            let signal = image[x + halo, y + halo]
            let level = luma(signal)
            let floor: Float = 1 / 2048
            let filtered = (SIMD3(mean.x, mean.y, mean.z) + 0.5 * level * mean.w + floor * signal) /
                (mean.w + floor)
            let filteredLevel = luma(filtered)
            let scale = min(4, max(1, level) / max(1, filteredLevel))
            return filtered * scale + max(0, level - filteredLevel * scale)
        }
    }

    private func luma(_ rgb: SIMD3<Float>) -> Float {
        (0.299 * rgb.x + 0.587 * rgb.y) + 0.114 * rgb.z
    }
}
