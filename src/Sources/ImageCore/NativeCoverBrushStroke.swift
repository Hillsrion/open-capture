/// A committed mode-102 or mode-103 paint path with parameter word 0 (no
/// airbrush clock) or a nonzero airbrush rate (the low BeginPath parameter
/// word, the dab period in the timestamps' unit). Raw coordinates and
/// timestamps are the signed integers passed by Viewer.
package enum NativeCoverBrushStroke {
    package struct Sample: Sendable {
        package let dab: NativeCoverBrushDab
        package let timestamp: Float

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
        rate: Int32 = 0,
        maximumPixels: Int = 64 * 1024 * 1024, maximumDeposits: Int = 65_536
    ) throws -> NativeMaskArchive.Raster {
        let dabs = try deposits(for: samples, rate: rate, maximumDeposits: maximumDeposits)
        return try NativeCoverBrushDab.applying(dabs, to: raster, seed: seed, maximumPixels: maximumPixels)
    }

    static func deposits(for samples: [Sample], rate: Int32 = 0, maximumDeposits: Int) throws -> [NativeCoverBrushDab] {
        typealias Failure = NativeMaskArchive.RasterError
        guard maximumDeposits > 0, samples.count <= 65_536 else { throw Failure.pixelLimitExceeded }
        guard let first = samples.first else { return [] }
        guard first.dab.isValid else { throw Failure.malformedRaster }
        // 0x1252138..40: the period is the Float32 widening of the rate
        // clamped at zero; a nonzero period arms the airbrush clock.
        let period = Float(max(rate, 0))
        var dabs = [first.dab]
        var previous = first.dab
        var timestamp = first.timestamp
        // The first sample always dabs (the carried segment and the spacing
        // both start at zero), and its dab is due one period later
        // (0x12521b0, 0x1252688).
        var nextDue = first.timestamp + period
        var band = Spacing(size: previous.size, hardness: previous.hardness)
        var carried: Float = 0
        for sample in samples.dropFirst() {
            // CDrawBuf::DrawPath 0x1252270..2294 discards stale samples before
            // updating position, tip or spacing; equal timestamps are allowed.
            guard sample.timestamp >= timestamp else { continue }
            let end = sample.dab
            guard end.isValid else { throw Failure.malformedRaster }
            var distance = distanceBetween(previous, end)
            // 0x12524e8..250c: a dab fires when the movement spacing is
            // satisfied or the airbrush schedule's next dab is due within
            // the sample's timestamp. The sample still ends (0x125223c)
            // with the carried segment advanced when no dab fires.
            var clock = timestamp
            while carried + distance >= band.lower || (period > 0 && nextDue <= sample.timestamp) {
                guard dabs.count < maximumDeposits else { throw Failure.pixelLimitExceeded }
                var t = band.fraction(distance: distance, carried: carried)
                if period > 0 && nextDue <= sample.timestamp {
                    // 0x1252560..257c: when the clock's dab is due inside
                    // this sample, merge the due-time fraction of the
                    // segment with the fitted subdivision - the smaller one
                    // wins (the probes pin all three regimes: a tiny due
                    // fraction spaces the dabs by the clock, a movement
                    // fit smaller than the due fraction keeps the spacing
                    // band, and a short segment's fit of 1 defers to the
                    // clock entirely).
                    let dueFraction = (nextDue - clock) / (sample.timestamp - clock)
                    t = min(t, dueFraction)
                }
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
                // The airbrush's time-scheduled dabs are legitimately
                // coincident: a stationary hold keeps stamping in place.
                guard carried != 0 || period > 0 || dab.x != previous.x || dab.y != previous.y else {
                    throw Failure.pixelLimitExceeded
                }
                dabs.append(dab)
                band = Spacing(size: dab.size, hardness: dab.hardness)
                previous = dab
                carried = 0
                distance = distanceBetween(previous, end)
                // 0x1252560..2688: the clock advances to the dab's time and
                // the next dab is due one period later.
                clock = interpolate(clock, sample.timestamp, t)
                nextDue = clock + period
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
