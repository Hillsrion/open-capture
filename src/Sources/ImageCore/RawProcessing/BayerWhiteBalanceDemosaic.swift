import Foundation

/// Reconstructs camera RGB from the original EOS R exposure for the uncached picker.
enum BayerWhiteBalanceDemosaic {
    private static let directionHalo = 4
    private static let interpolationHalo = directionHalo + 1
    private static let medianRadius = 2
    static var halo: Int { interpolationHalo + medianRadius }

    static func makeRGB(_ mosaic: [UInt16], side: Int, left: Int, top: Int,
                        blackLevel: Float, readOffset: Int, aliasingStrength: Float)
        -> CameraRGBWhiteBalancePicker.Image {
        let guide = linearGuide(mosaic, side: side, readOffset: readOffset)
        let directions = directionalChanges(guide, side: side, readOffset: readOffset)
        let rgbSide = side - 2 * interpolationHalo
        let rgb = CameraRGBWhiteBalancePicker.Image(width: rgbSide, height: rgbSide) { column, row in
            let x = column + interpolationHalo
            let y = row + interpolationHalo
            let center = y * side + x
            let raw = Float(mosaic[center])
            let level = Float(guide[center])
            let horizontal = Float(average(Int(mosaic[center - 1]), Int(mosaic[center + 1])))
            let vertical = Float(average(Int(mosaic[center - side]), Int(mosaic[center + side])))
            let horizontalGuide = Float(average(guide[center - 1], guide[center + 1]))
            let verticalGuide = Float(average(guide[center - side], guide[center + side]))
            let redRow = (y + top) & 1 == 0
            let redColumn = (x + left) & 1 == 0
            let value: SIMD3<Float>
            if redRow == redColumn {
                let topLeft = center - side - 1, topRight = center - side + 1
                let bottomLeft = center + side - 1, bottomRight = center + side + 1
                let signal = average(Int(mosaic[topLeft]), Int(mosaic[bottomLeft])) +
                    average(Int(mosaic[topRight]), Int(mosaic[bottomRight]))
                let reference = average(guide[topLeft], guide[bottomLeft]) +
                    average(guide[topRight], guide[bottomRight])
                let opposite = Float(signal) * (level / Float(reference))
                // In the native paired-row loop, blue sites use the strengths one column to the left.
                let changes = directions[redRow ? center : center - 1]
                let referenceGreen = horizontalGuide * changes.y + verticalGuide * changes.x
                let green = (horizontal * changes.y + vertical * changes.x) * (level / referenceGreen)
                value = redRow ? SIMD3(raw, green, opposite) : SIMD3(opposite, green, raw)
            } else {
                let across = horizontal * (level / horizontalGuide)
                let down = vertical * (level / verticalGuide)
                value = redRow ? SIMD3(across, raw, down) : SIMD3(down, raw, across)
            }
            return SIMD3(sensorCode(value.x), sensorCode(value.y), sensorCode(value.z)) - blackLevel
        }
        return suppressColorAliasing(rgb, strength: aliasingStrength)
    }

    private static func sensorCode(_ value: Float) -> Float {
        min(65_535, max(0, value)).rounded(.toNearestOrEven)
    }

    private static func average(_ left: Int, _ right: Int) -> Int {
        (left + right + 1) >> 1
    }

    private static func linearGuide(_ mosaic: [UInt16], side: Int, readOffset: Int) -> [Int] {
        let logged = mosaic.map { fixedLog2(average(Int($0), 2 * readOffset)) }
        var horizontal = [Int](repeating: 0, count: mosaic.count)
        for y in 0..<side {
            for x in 1..<(side - 1) {
                let i = y * side + x
                horizontal[i] = (logged[i - 1] + 2 * logged[i] + logged[i + 1] + 2) >> 2
            }
        }
        var guide = [Int](repeating: 1, count: mosaic.count)
        for y in 1..<(side - 1) {
            for x in 1..<(side - 1) {
                let i = y * side + x
                let level = (horizontal[i - side] + 2 * horizontal[i] + horizontal[i + side] + 2) >> 2
                guide[i] = fixedExp2(level)
            }
        }
        return guide
    }

    // The polynomials operate on 16-bit fractional mantissas and a 12-bit logarithm fraction.
    private static func fixedLog2(_ level: Int) -> Int {
        let exponent = Int.bitWidth - 1 - level.leadingZeroBitCount
        let fraction = (level << (16 - exponent)) - 65_536
        let square = (fraction * fraction) >> 16
        let cube = (fraction * square) >> 16
        let polynomial = ((fraction * 0xb605) >> 16) - ((square * 0x4a5d) >> 16) + ((cube * 0x1458) >> 16)
        return (exponent << 12) + (polynomial >> 3)
    }

    private static func fixedExp2(_ level: Int) -> Int {
        let power = 1 << (level >> 12)
        let fraction = (level & 4095) << 4
        let square = (fraction * fraction) >> 16
        let cube = (fraction * square) >> 16
        let polynomial = ((fraction * 0xb227) >> 16) + ((square * 0x3995) >> 16) + ((cube * 0x1441) >> 16)
        return power + ((power * polynomial) >> 16)
    }

    private static func directionalChanges(_ guide: [Int], side: Int, readOffset: Int) -> [SIMD2<Float>] {
        var differences = [SIMD2<Float>](repeating: .zero, count: guide.count)
        for y in 2..<(side - 2) {
            for x in 2..<(side - 2) {
                let i = y * side + x
                let horizontal = abs(average(guide[i - 1], guide[i + 1]) - guide[i]) + readOffset
                let vertical = abs(average(guide[i - side], guide[i + side]) - guide[i]) + readOffset
                differences[i] = SIMD2(Float(horizontal), Float(vertical))
            }
        }
        var directions = differences
        for y in directionHalo..<(side - directionHalo) {
            for x in directionHalo..<(side - directionHalo) {
                var sum = SIMD2<Float>.zero
                for row in (y - 2)...(y + 2) {
                    for column in (x - 2)...(x + 2) { sum += differences[row * side + column] }
                }
                let means = sum / 25
                let average = SIMD2(means.x.rounded(.down), means.y.rounded(.down))
                directions[y * side + x] = average * average * average
            }
        }
        return directions
    }

    private static func suppressColorAliasing(_ image: CameraRGBWhiteBalancePicker.Image, strength: Float)
        -> CameraRGBWhiteBalancePicker.Image {
        let chroma = image.rgb.map { SIMD2($0.x - $0.y, $0.z - $0.y) }
        let radius = medianRadius
        var red = [Float](repeating: 0, count: 25)
        var blue = red
        return CameraRGBWhiteBalancePicker.Image(width: image.width - 2 * radius,
                                                 height: image.height - 2 * radius) { x, y in
            var i = 0
            for row in y...(y + 2 * radius) {
                for column in x...(x + 2 * radius) {
                    let difference = chroma[row * image.width + column]
                    red[i] = difference.x
                    blue[i] = difference.y
                    i += 1
                }
            }
            red.sort()
            blue.sort()
            let color = image[x + radius, y + radius]
            return SIMD3(blend(color.x, green: color.y, median: red[red.count / 2], strength: strength),
                         color.y,
                         blend(color.z, green: color.y, median: blue[blue.count / 2], strength: strength))
        }
    }

    private static func blend(_ channel: Float, green: Float, median: Float, strength: Float) -> Float {
        let relative = median * (0.2236068 / max(green + 1, 1))
        let falloff = max(0, 1 - relative * relative)
        let weight = strength * (falloff * falloff)
        return channel * (1 - weight) + (green + median) * weight
    }
}
