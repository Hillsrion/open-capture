import Darwin

/// Gain analysis for one type-2 arrow. Input is packed RGB16 from the
/// high-resolution cover pass, not the developed image or its linear blend
/// buffer. Callers supply the original zone weights on the same RAW grid.
enum NativeHealGainAnalysis {
    typealias Pixels = (Int, Int) -> SIMD3<UInt16>

    struct Bounds {
        let x: Int, y: Int, width: Int, height: Int
    }

    private struct Node {
        let gain: SIMD3<Float>
        let confidence: Float
    }

    private static let spacing = 32
    static let fitWindowSide = 2 * spacing
    private static let minimumConfidence: Float = 0.01

    static func build(rgb16: [UInt16], rgbRowStride: Int, drawing: NativeMaskArchive.Raster,
                      zone: NativeMaskArchive.Raster, bounds: Bounds,
                      source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point) -> NativeHealGainGrid? {
        guard zone.width == drawing.width, zone.height == drawing.height,
              zone.pixels.count == drawing.pixels.count,
              let pixel = packedRGB16(rgb16, stride: rgbRowStride, width: drawing.width, height: drawing.height)
        else { return nil }
        return build(pixel: pixel, drawing: drawing, bounds: bounds,
                     source: source, destination: destination, zoneWeight: { x, y in zone.pixels[y * zone.width + x] })
    }

    static func build(rgb16: [UInt16], rgbRowStride: Int, drawing: NativeMaskArchive.Raster,
                      zone: NativeRepairSimpleZone, bounds: Bounds,
                      source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point) -> NativeHealGainGrid? {
        guard let pixel = packedRGB16(rgb16, stride: rgbRowStride, width: drawing.width, height: drawing.height)
        else { return nil }
        return build(pixel: pixel, drawing: drawing, zone: zone, bounds: bounds, source: source, destination: destination)
    }

    static func build(pixel: @escaping Pixels, drawing: NativeMaskArchive.Raster,
                      zone: NativeRepairSimpleZone, bounds: Bounds,
                      source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point) -> NativeHealGainGrid? {
        guard zone.width == drawing.width, zone.height == drawing.height else { return nil }
        return build(pixel: pixel, drawing: drawing, bounds: bounds,
                     source: source, destination: destination, zoneWeight: zone.analysisWeight)
    }

    private static func packedRGB16(_ rgb16: [UInt16], stride: Int, width: Int, height: Int) -> Pixels? {
        let (elements, overflow) = stride.multipliedReportingOverflow(by: height)
        guard (1...Int(Int32.max) / 2).contains(width), height > 0, stride >= 3 * width,
              !overflow, elements == rgb16.count else { return nil }
        return { x, y in
            let i = y * stride + x * 3
            return .init(rgb16[i], rgb16[i + 1], rgb16[i + 2])
        }
    }

    static func build(pixel: @escaping Pixels, drawing: NativeMaskArchive.Raster, bounds: Bounds,
                      source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point,
                      zoneWeight: (Int, Int) -> UInt8) -> NativeHealGainGrid? {
        build(drawing: drawing, bounds: bounds, source: source, destination: destination,
              zoneWeight: zoneWeight, pixelsForWindow: { _ in pixel })
    }

    static func build(drawing: NativeMaskArchive.Raster, bounds: Bounds,
                      source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point,
                      zoneWeight: (Int, Int) -> UInt8,
                      pixelsForWindow: (Bounds) throws -> Pixels) rethrows -> NativeHealGainGrid? {
        // bounds is the intersection of the drawing's tile bounds, this
        // arrow's zone box, and the image. The box filter sees unpainted
        // pixels inside this region before Gray8 weights are applied.
        let width = drawing.width, height = drawing.height
        guard (1...Int(Int32.max) / 2).contains(width), (1...Int(Int32.max) / 2).contains(height),
              drawing.pixels.count == width * height,
              bounds.x >= 0, bounds.y >= 0, bounds.x < width, bounds.y < height,
              bounds.width > 0, bounds.height > 0,
              bounds.width <= width - bounds.x, bounds.height <= height - bounds.y,
              let dx = offset(source.x, destination.x), let dy = offset(source.y, destination.y)
        else { return nil }
        let cols = (bounds.width + spacing - 1) / spacing + 1
        let rows = (bounds.height + spacing - 1) / spacing + 1
        guard cols * rows <= Int(Int32.max) / 1000 else { return nil }
        let right = bounds.x + bounds.width, bottom = bounds.y + bounds.height

        func weightedMask(_ x: Int, _ y: Int) -> Int {
            guard x >= 0, y >= 0, x < width, y < height else { return 0 }
            let i = y * width + x
            return (257 * Int(drawing.pixels[i]) * Int(zoneWeight(x, y)) + 0x8080) >> 16
        }

        var confidence: [Float] = []
        var observation = [[Float]](repeating: [], count: 3)
        var totalConfidence: Float = 0
        for row in 0..<rows {
            for col in 0..<cols {
                let x = bounds.x + col * spacing, y = bounds.y + row * spacing
                let left = max(bounds.x, x - spacing), top = max(bounds.y, y - spacing)
                let w = min(right, x + spacing) - left, h = min(bottom, y + spacing) - top
                let window = Bounds(x: left, y: top, width: w, height: h)
                // A zero Gray8 window has no fit weight. Its neutral grid
                // node still participates in the same full-box diffusion.
                let hasDrawing = (top..<(top + h)).contains { y in
                    let start = y * width + left
                    return drawing.pixels[start..<(start + w)].contains { $0 != 0 }
                }
                let node: Node
                if hasDrawing {
                    let pixel = try pixelsForWindow(window)
                    func sample(_ x: Int, _ y: Int) -> SIMD3<Float> {
                        let rgb = pixel(x, y)
                        return .init(Float(rgb.x), Float(rgb.y), Float(rgb.z))
                    }
                    node = fit(nodeX: x, nodeY: y, window: window, destination: sample,
                        source: { x, y in
                            sample(NativeSimpleClone.reflected(Int32(x) &+ dx, limit: width - 1),
                                   NativeSimpleClone.reflected(Int32(y) &+ dy, limit: height - 1))
                        }, rawMask: { drawing.pixels[$1 * width + $0] }, weightedMask: weightedMask)
                } else {
                    node = Node(gain: .init(repeating: 1), confidence: 0)
                }
                confidence.append(node.confidence)
                totalConfidence += node.confidence
                for channel in 0..<3 { observation[channel].append(logf(node.gain[channel])) }
            }
        }
        guard totalConfidence >= minimumConfidence else { return nil }
        let solved = observation.compactMap {
            NativeHealGainDiffusion.solve(observations: $0, confidence: confidence, width: cols, height: rows)
        }
        guard solved.count == 3 else { return nil }
        let gains: [SIMD3<Float>] = confidence.indices.map {
            .init(expf(solved[0][$0]), expf(solved[1][$0]), expf(solved[2][$0]))
        }
        return NativeHealGainGrid(origin: .init(Int32(bounds.x), Int32(bounds.y)),
                                  step: .init(repeating: Int32(spacing)),
                                  size: .init(Int32(cols), Int32(rows)), gains: gains)
    }

    static func offset(_ source: Float, _ destination: Float) -> Int32? {
        // 0x127c710: add a half to the source BEFORE subtracting and
        // truncating. Negative shifts need not match the blend's rounding.
        Int32(exactly: ((source + 0.5) - destination).rounded(.towardZero))
    }

    private static func fit(nodeX: Int, nodeY: Int, window: Bounds,
                            destination: (Int, Int) -> SIMD3<Float>, source: (Int, Int) -> SIMD3<Float>,
                            rawMask: (Int, Int) -> UInt8,
                            weightedMask: (Int, Int) -> Int) -> Node {
        let side = 9, radius = side / 2
        let width = window.width, height = window.height
        let paddedWidth = width + 2 * radius
        let diff: [SIMD4<Float>] = (window.y..<(window.y + height)).flatMap { y in
            (window.x..<(window.x + width)).map { x in
                let d = source(x, y) - destination(x, y)
                return .init(d.x, d.y, d.z, (d.x * d.x + d.y * d.y) + d.z * d.z)
            }
        }
        // The box receives the active node ROI, not the full reflected
        // allocation. The scalar kernel at 0x64b620 repeats the ROI border
        // and uses rolling sums: add entering, normalize, remove departing.
        var vertical = [SIMD4<Float>](repeating: .zero, count: paddedWidth)
        let columns = (0..<paddedWidth).map { min(max($0 - radius, 0), width - 1) }
        for y in -radius..<radius {
            let begin = min(max(0, y), height - 1) * width
            for i in columns.indices { vertical[i] += diff[begin + columns[i]] }
        }
        var denominator = SIMD3<Double>.zero, numerator = SIMD3<Double>.zero
        var sumWeight: Double = 0
        for row in 0..<height {
            let enter = min(row + radius, height - 1) * width
            let depart = max(row - radius, 0) * width
            for i in columns.indices { vertical[i] += diff[enter + columns[i]] }
            var horizontal = SIMD4<Float>.zero
            for i in 0..<(side - 1) { horizontal += vertical[i] }
            let y = window.y + row
            for col in 0..<width {
                horizontal += vertical[col + side - 1]
                let box = horizontal * SIMD4(repeating: 1 / 81)
                horizontal -= vertical[col]
                let x = window.x + col
                let center = weightedMask(x, y)
                let left = weightedMask(x - 1, y), right = weightedMask(x + 1, y)
                let up = weightedMask(x, y - 1), down = weightedMask(x, y + 1)
                let edge = max(0, min(center, 245 - center),
                               4 * (max(center, left, right, up, down) - min(center, left, right, up, down)) - 4)
                let spatial = (spacing - abs(x - nodeX)) * (spacing - abs(y - nodeY))
                guard spatial > 0, edge > 0 else { continue }
                let raw = Float(rawMask(x, y)) * Float(bitPattern: 0x3b808081)
                let penalty = (raw - 0.9) * Float(bitPattern: 0xc11ffffe) + 1
                var weight = Float(spatial * edge) * Float(bitPattern: 0x33a47b86) * min(max(penalty, 0.01), 1)

                let variance = ((box.w - box.x * box.x) - box.y * box.y) - box.z * box.z
                let d = destination(x, y), s = source(x, y)
                let signal = ((d.x * d.x + d.y * d.y) + d.z * d.z) + 1
                let a = signal * signal, b = variance * 1000
                let delta = s - d
                let r = SIMD3(delta.x / max(1, min(d.x, s.x)),
                              delta.y / max(1, min(d.y, s.y)),
                              delta.z / max(1, min(d.z, s.z)))
                let squareSum = (r.x * r.x + r.y * r.y) + r.z * r.z
                let sum = (r.x + r.y) + r.z
                let chroma = 6.6666665 * squareSum - 2.2222223 * (sum * sum)
                weight *= 1 / (1 + chroma * chroma)
                weight *= a / (a + b * b)

                let w = SIMD3<Float>(repeating: weight)
                let n = (s * d) * w, q = (s * s) * w
                numerator += SIMD3(Double(n.x), Double(n.y), Double(n.z))
                denominator += SIMD3(Double(q.x), Double(q.y), Double(q.z))
                sumWeight += Double(weight)
            }
            for i in columns.indices { vertical[i] -= diff[depart + columns[i]] }
        }
        let prior = Double(Float(max(0, Double(minimumConfidence) - sumWeight)))
        var gain = SIMD3<Float>(repeating: 1)
        for channel in 0..<3 {
            let q = denominator[channel] + prior
            if q > 0 { gain[channel] = min(16, max(1 / 16, Float((numerator[channel] + prior) / q))) }
        }
        return Node(gain: gain, confidence: Float(min(sumWeight, 1)))
    }
}
