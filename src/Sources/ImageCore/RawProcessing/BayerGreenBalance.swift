import Foundation

/// Balances the two green phases of an RGGB mosaic before demosaicing.
enum BayerGreenBalance {
    static let halo = 8

    private struct Fit {
        var numerator = SIMD3<Float>.zero
        var denominator = SIMD3<Float>.zero

        static func + (left: Fit, right: Fit) -> Fit {
            Fit(numerator: left.numerator + right.numerator, denominator: left.denominator + right.denominator)
        }
    }

    private struct Neighborhood {
        let green: Float
        let red: SIMD2<Float>
        let blue: SIMD2<Float>
        let diagonals: SIMD4<Float>
        let redRow: Bool

        init(_ source: [Float], stride: Int, center: Int, redRow: Bool) {
            green = source[center]
            let horizontal = SIMD2(source[center - 1], source[center + 1])
            let vertical = SIMD2(source[center - stride], source[center + stride])
            red = redRow ? horizontal : vertical
            blue = redRow ? vertical : horizontal
            diagonals = SIMD4(source[center - stride - 1], source[center - stride + 1],
                              source[center + stride - 1], source[center + stride + 1])
            self.redRow = redRow
        }
    }

    /// The halo keeps the green fit continuous across both tile seams and sensor edges.
    static func correctFrame(_ mosaic: [UInt16], width: Int, height: Int, blackLevel: Float,
                             transition: Float) -> [UInt16] {
        precondition(width >= 2 && height >= 2 && mosaic.count == width * height)
        let tileSize = 128
        let side = tileSize + 2 * halo
        var tile = [UInt16](repeating: 0, count: side * side)
        var output = [UInt16](repeating: 0, count: mosaic.count)
        for top in stride(from: 0, to: height, by: tileSize) {
            let rows = (0..<side).map { reflect(top - halo + $0, in: height) * width }
            for left in stride(from: 0, to: width, by: tileSize) {
                let columns = (0..<side).map { reflect(left - halo + $0, in: width) }
                for y in 0..<side {
                    for x in 0..<side {
                        tile[y * side + x] = mosaic[rows[y] + columns[x]]
                    }
                }
                let corrected = correct(tile, side: side, left: left - halo, top: top - halo,
                                        blackLevel: blackLevel, transition: transition)
                let rowWidth = min(tileSize, width - left)
                for y in 0..<min(tileSize, height - top) {
                    let start = (top + y) * width + left
                    let source = y * tileSize
                    output.replaceSubrange(start..<(start + rowWidth), with: corrected[source..<(source + rowWidth)])
                }
            }
        }
        return output
    }

    private static func reflect(_ coordinate: Int, in length: Int) -> Int {
        let period = 2 * (length - 1)
        let position = abs(coordinate) % period
        return min(position, period - position)
    }

    static func correct(_ mosaic: [UInt16], side: Int, left: Int, top: Int, blackLevel: Float,
                        transition: Float) -> [UInt16] {
        let signal = mosaic.map { Float($0) - blackLevel }
        let floor = 0.1 * transition
        // The fit is accumulated on the 2 × 2 CFA grid, aligned to the sensor.
        let firstColumn = 2 + (left & 1)
        let firstRow = 2 + (top & 1)
        let columns = (side - 2 - firstColumn) / 2
        let rows = (side - 2 - firstRow) / 2
        var fits: [Fit] = []
        fits.reserveCapacity(columns * rows)
        for y in 0..<rows {
            for x in 0..<columns {
                let center = (firstRow + 2 * y) * side + firstColumn + 2 * x
                let redRow = regress(signal, at: center + 1, stride: side, redRow: true, floor: floor)
                let blueRow = regress(signal, at: center + side, stride: side, redRow: false, floor: floor)
                fits.append(redRow + blueRow)
            }
        }

        let outputSide = side - 2 * halo
        var output = [UInt16]()
        output.reserveCapacity(outputSide * outputSide)
        for y in halo..<(side - halo) {
            let redRow = (top + y) & 1 == 0
            for x in halo..<(side - halo) {
                let index = y * side + x
                if redRow == ((left + x) & 1 == 0) {
                    output.append(mosaic[index])
                } else {
                    let cell = smooth(fits, columns: columns, x: (x - firstColumn) / 2, y: (y - firstRow) / 2)
                    let pixels = Neighborhood(signal, stride: side, center: index, redRow: redRow)
                    let corrected = apply(cell, to: pixels, floor: floor, transition: transition)
                    output.append(UInt16(min(65_535, max(0, corrected + blackLevel)).rounded(.toNearestOrEven)))
                }
            }
        }
        return output
    }

    private static func regress(_ source: [Float], at index: Int, stride: Int, redRow: Bool, floor: Float) -> Fit {
        let sample = Neighborhood(source, stride: stride, center: index, redRow: redRow)
        let redMaximum = max(sample.red.x, sample.red.y)
        let blueMaximum = max(sample.blue.x, sample.blue.y)
        let margin = floor + max(0, 0.1 * sample.green + 0.25 * (redMaximum + blueMaximum))
        let estimate = diagonalEstimate(sample, source: source, at: index, stride: stride, floor: floor, margin: margin)
        guard estimate.weight >= 0.001 else { return Fit() }

        let green = max(0, sample.green)
        let red = SIMD2(max(0, min(sample.red.x, sample.red.y)), max(0, redMaximum))
        let blue = SIMD2(max(0, min(sample.blue.x, sample.blue.y)), max(0, blueMaximum))
        let redMean = (red.x + red.y) * 0.5
        let blueMean = (blue.x + blue.y) * 0.5
        let weight = estimate.weight / (floor + max(green, max(red.y, blue.y)))
        let weights = SIMD3(
            weight * (floor + red.x) * max(0, redMean - green) / ((floor + red.y) * (floor + redMean)),
            weight * (floor + green) / (floor + green + redMean + blueMean),
            weight * (floor + blue.x) * max(0, blueMean - green) / ((floor + blue.y) * (floor + blueMean))
        )
        let signal = SIMD3(redMean, green, blueMean)
        let weighted = signal * weights
        let difference = (green - max(0, estimate.mean)) * (redRow ? 1 : -1)
        return Fit(numerator: difference * weighted, denominator: signal * weighted)
    }

    private static func diagonalEstimate(_ pixels: Neighborhood, source: [Float], at index: Int,
                                         stride: Int, floor: Float, margin: Float) -> (mean: Float, weight: Float) {
        let green = pixels.green
        let noise = max(floor, floor + green)
        func estimate(_ first: Float, _ last: Float, step: Int) -> (mean: Float, weight: Float) {
            let mean = (first + last) * 0.5
            guard abs(mean - green) <= margin else { return (mean, 0) }
            let gradient = first - last
            let before = source[index - 2 * step] - green
            let after = green - source[index + 2 * step]
            let error = abs(before - gradient) + abs(after - gradient)
            return (mean, noise / (abs(gradient) + noise + 10 * error))
        }
        let first = estimate(pixels.diagonals.x, pixels.diagonals.w, step: stride + 1)
        let second = estimate(pixels.diagonals.y, pixels.diagonals.z, step: stride - 1)
        if first.weight > 2 * second.weight + 0.1 { return first }
        if second.weight > 2 * first.weight + 0.1 { return second }
        let firstWeight = first.weight + 0.1
        let secondWeight = second.weight + 0.1
        let total = firstWeight + secondWeight
        return ((first.mean * firstWeight + second.mean * secondWeight) / total,
                (first.weight * firstWeight + second.weight * secondWeight) / total)
    }

    private static func smooth(_ fits: [Fit], columns: Int, x: Int, y: Int) -> Fit {
        var result = Fit()
        var coefficient = 0
        for row in (y - 2)...(y + 2) {
            for column in (x - 2)...(x + 2) {
                let fit = fits[row * columns + column]
                let weight = smoothingKernel[coefficient]
                result.numerator += fit.numerator * weight
                result.denominator += fit.denominator * weight
                coefficient += 1
            }
        }
        return result
    }

    private static func apply(_ fit: Fit, to pixels: Neighborhood, floor: Float, transition: Float) -> Float {
        let green = pixels.green
        let red = (pixels.red.x + pixels.red.y) * 0.5
        let blue = (pixels.blue.x + pixels.blue.y) * 0.5
        let weights = SIMD3(max(0, (red - green) / max(floor, floor + red)),
                            green / max(floor, floor + green + red + blue),
                            max(0, (blue - green) / max(floor, floor + blue)))
        let signal = SIMD3(red, green, blue)
        let numerator = signal * (fit.numerator * weights)
        let denominator = fit.denominator * weights
        let slope = ((numerator.y + numerator.x) + numerator.z) /
            max(0.1, ((0.01 + denominator.y) + denominator.x) + denominator.z)
        let corrected = green + (pixels.redRow ? -0.5 : 0.5) * slope
        guard green < 4 * transition else { return corrected }

        let diagonalFloor = floor + 0.25 * max(0, green)
        let neighbors = pixels.diagonals
        let weight = SIMD4<Float>.one / SIMD4(diagonalFloor + abs(neighbors.x - green),
                                              diagonalFloor + abs(neighbors.y - green),
                                              diagonalFloor + abs(neighbors.z - green),
                                              diagonalFloor + abs(neighbors.w - green))
        let values = neighbors * weight
        let estimate = ((values.z + values.w) + (values.x + values.y)) /
            ((weight.z + weight.w) + (weight.x + weight.y))
        let blend = min(1, max(0, (green - transition) / (3 * transition)))
        return ((green + estimate) * 0.5) * (1 - blend) + corrected * blend
    }

    private static let smoothingKernel: [Float] = [
        0.003502625, 0.012259196, 0.021015765, 0.012259196, 0.003502625,
        0.012259196, 0.054290716, 0.09106830, 0.054290716, 0.012259196,
        0.021015765, 0.09106830, 0.22241682, 0.09106830, 0.021015765,
        0.012259196, 0.054290716, 0.09106830, 0.054290716, 0.012259196,
        0.003502625, 0.012259196, 0.021015765, 0.012259196, 0.003502625
    ]
}
