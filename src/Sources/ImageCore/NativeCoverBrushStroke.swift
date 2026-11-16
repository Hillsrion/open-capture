/// A committed mode-102 paint path with parameter word 0 (no airbrush clock).
/// Raw coordinates and timestamps are the signed integers passed by Viewer.
/// TODO: Bind the verified raw Viewer gesture, resolve its arrow and capture
/// the drawing revision at BeginPath. Preview has its own bounds and scale.
package enum NativeCoverBrushStroke {
    package struct Sample: Sendable {
        let dab: NativeCoverBrushDab
        let timestamp: Float

        package init(x: Int32, y: Int32, time: Int32, size: Float, hardness: Float,
                     opacity: Float, flow: Float) {
            dab = .init(x: Float(x), y: Float(y), size: size.isFinite ? max(1, size) : size, hardness: hardness,
                        opacity: opacity, flow: flow)
            timestamp = Float(time)
        }
    }

    /// Concatenate the new and continued batches in input order. A resumed
    /// batch does not restart the spacing band or the final tile dither.
    package static func applying(
        _ samples: [Sample], to raster: NativeMaskArchive.Raster, seed: UInt32,
        maximumPixels: Int = 64 * 1024 * 1024, maximumDeposits: Int = 65_536
    ) throws -> NativeMaskArchive.Raster {
        let dabs = try deposits(for: samples, maximumDeposits: maximumDeposits)
        return try NativeCoverBrushDab.applying(dabs, to: raster, seed: seed, maximumPixels: maximumPixels)
    }

    static func deposits(for samples: [Sample], maximumDeposits: Int) throws -> [NativeCoverBrushDab] {
        typealias Failure = NativeMaskArchive.RasterError
        guard maximumDeposits > 0, samples.count <= 65_536 else { throw Failure.pixelLimitExceeded }
        guard let first = samples.first else { return [] }
        guard first.dab.isValid else { throw Failure.malformedRaster }
        var dabs = [first.dab]
        var previous = first.dab
        var timestamp = first.timestamp
        var band = Spacing(size: previous.size, hardness: previous.hardness)
        var carried: Float = 0
        for sample in samples.dropFirst() {
            // CDrawBuf::DrawPath 0x1252270..2294 discards stale samples before
            // updating position, tip or spacing; equal timestamps are allowed.
            guard sample.timestamp >= timestamp else { continue }
            let end = sample.dab
            guard end.isValid else { throw Failure.malformedRaster }
            var distance = distanceBetween(previous, end)
            while carried + distance >= band.lower {
                guard dabs.count < maximumDeposits else { throw Failure.pixelLimitExceeded }
                let t = band.fraction(distance: distance, carried: carried)
                let dab = NativeCoverBrushDab(
                    x: interpolate(previous.x, end.x, t),
                    y: interpolate(previous.y, end.y, t),
                    size: interpolate(previous.size, end.size, t),
                    hardness: interpolate(previous.hardness, end.hardness, t),
                    opacity: interpolate(previous.opacity, end.opacity, t),
                    flow: interpolate(previous.flow, end.flow, t)
                )
                guard dab.isValid else { throw Failure.malformedRaster }
                // On extreme grids Float32 can collapse a positive step. Fail
                // instead of painting thousands of coincident samples there.
                guard carried != 0 || dab.x != previous.x || dab.y != previous.y else {
                    throw Failure.pixelLimitExceeded
                }
                dabs.append(dab)
                band = Spacing(size: dab.size, hardness: dab.hardness)
                previous = dab
                carried = 0
                distance = distanceBetween(previous, end)
            }
            // The previous angle breaks here, but the remaining travel does not.
            carried += distance
            previous = end
            timestamp = sample.timestamp
        }
        return dabs
    }

    private static func distanceBetween(_ a: NativeCoverBrushDab, _ b: NativeCoverBrushDab) -> Float {
        let dx = b.x - a.x, dy = b.y - a.y
        return ((dx * dx) + (dy * dy)).squareRoot()
    }

    private static func interpolate(_ a: Float, _ b: Float, _ fraction: Float) -> Float {
        a + (b - a) * fraction
    }

    private struct Spacing {
        let nominal: Float
        let lower: Float
        let upper: Float

        init(size: Float, hardness: Float) {
            // 0x1252598..2680. Keep Float32 arithmetic and operation order.
            var ratio = hardness * Float(bitPattern: 0xbb23d70a) + 0.5
            if hardness > 80 {
                let difference = hardness - 80
                ratio += (difference * difference) * Float(bitPattern: 0xb9c49ba6)
            }
            let gap = max(0.75, size * ratio)
            nominal = gap
            lower = min(gap, gap * Float(bitPattern: 0x3f7ae148))
            upper = max(gap, min(gap * Float(bitPattern: 0x3f851eb8), size * 0.5))
        }

        // 0x1252518..255c and 0x1252794..2824. Fit the segment into the
        // tolerated band while favoring a subdivision that reaches the end.
        func fraction(distance: Float, carried: Float) -> Float {
            let minimum = lower - carried
            guard distance > 0, minimum < distance else { return 1 }
            let ideal = (nominal - carried) / distance
            guard ideal > 0 else { return 0 }
            guard (Float(bitPattern: 0x38d1b717)...1).contains(ideal) else { return ideal }
            let lo = max(0, minimum / distance), hi = (upper - carried) / distance
            let n = (1 / ideal).rounded(.toNearestOrAwayFromZero)
            let evenlySpaced = 1 / n
            if evenlySpaced < lo {
                let nextLarger = n > 1 ? 1 / (n - 1) : evenlySpaced
                return min(max(lo, nextLarger), hi)
            }
            if evenlySpaced <= hi { return evenlySpaced }
            let candidate = max(lo, min(1 / (n + 1), hi))
            let total = (n + 1) * candidate
            return total > n * hi && total <= 1 ? candidate : hi
        }
    }
}
