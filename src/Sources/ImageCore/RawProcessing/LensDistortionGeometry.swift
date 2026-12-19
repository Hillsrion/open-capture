import CoreGraphics
import Foundation

/// Calibrations observed on EOS R, keyed by LensIdGuid. A different revision
/// is a different calibration. The radius and the radial offset are in µm.
public enum LensDistortionProfile: String, CaseIterable, Sendable {
    case rf35Macro = "BE7023AA-FAF2-42E6-BE3A-42555B444893"
    case rf85Macro = "7F4045A7-AD67-4886-B8DF-2E0E2520ED50"

    public var revision: String {
        switch self {
        case .rf35Macro: return "AAD28E61-B6B0-423B-96D3-8D927CB838F4"
        case .rf85Macro: return "040C7DFD-8E4B-4310-B338-342569BB7F63"
        }
    }

    public var name: String {
        switch self {
        case .rf35Macro: return "Canon RF 35mm F1.8 MACRO"
        case .rf85Macro: return "Canon RF 85mm F2 Macro IS STM"
        }
    }

    package var nodes: [(Float, Float)] {
        switch self {
        case .rf35Macro:
            return [(0, 0), (8191, -36.3), (14130, -163.3), (22157, -512.5)]
        case .rf85Macro:
            return [(0, 0), (10181.84, 63.7), (17547.42, 290.32), (20255.36, 408.23), (22963.29, 508.75)]
        }
    }
}

/// The spline maps a corrected radius to the radius on the original sensor.
/// Both directions operate on pixel centers measured from the optical center.
struct LensDistortionGeometry: Equatable {
    struct Segment: Equatable {
        let start, value, slope, quadratic, cubic: Double

        func evaluate(_ radius: Double) -> Double {
            let t = radius - start
            return value + t * (slope + t * (quadratic + t * cubic))
        }

        func derivative(_ radius: Double) -> Double {
            let t = radius - start
            return slope + t * (2 * quadratic + t * 3 * cubic)
        }
    }

    let segments: [Segment]
    let sourceSize: CGSize
    let canvasSize: CGSize
    let clippedSize: CGSize
    let resetSize: CGSize
    let unit: Double

    init?(profile: LensDistortionProfile?, amount: Float, sourceSize: CGSize) {
        guard let profile, amount.isFinite, (1...100).contains(amount),
              sourceSize.width.isFinite, sourceSize.height.isFinite,
              sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        // SetGeometricAberration 0x159c414...0x159c5ac scales in Float32
        // before widening. Smaller proxies represent the same sensor area.
        let pitch: Float = 5.36
        let inversePitch: Float = 1 / sqrt((pitch * pitch + pitch * pitch) * 0.5)
        let fraction: Float = amount * 0.01
        let unit = hypot(Double(sourceSize.width), Double(sourceSize.height)) / hypot(6720.0, 4480.0)
        let samples = profile.nodes.map { radius, delta in
            (Double(radius * inversePitch) * unit, Double((radius + fraction * delta) * inversePitch) * unit)
        }
        let segments = Self.interpolate(samples)
        let halfWidth = sourceSize.width / 2, halfHeight = sourceSize.height / 2
        let corner = Self.inverseScale(hypot(halfWidth, halfHeight), segments, unit)
        let horizontal = Self.inverseScale(halfWidth, segments, unit)
        let vertical = Self.inverseScale(halfHeight, segments, unit)
        // The extremum of each measured lens is at a corner or an axis.
        self.canvasSize = CGSize(width: sourceSize.width * max(corner, horizontal),
                                 height: sourceSize.height * max(corner, vertical))
        // Mode 2 uses the inscribed rectangle at the sensor axes.
        self.clippedSize = CGSize(width: sourceSize.width * min(corner, horizontal),
                                  height: sourceSize.height * min(corner, vertical))
        let scale = min(1, corner)
        self.resetSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        self.sourceSize = sourceSize
        self.segments = segments
        self.unit = unit
    }

    func sourcePoint(_ corrected: CGPoint) -> CGPoint {
        let x = corrected.x - canvasSize.width / 2, y = corrected.y - canvasSize.height / 2
        let radius = hypot(x, y)
        let scale = radius <= unit ? 1 : segment(at: radius).evaluate(radius) / radius
        return CGPoint(x: x * scale + sourceSize.width / 2, y: y * scale + sourceSize.height / 2)
    }

    func correctedPoint(_ source: CGPoint) -> CGPoint {
        let x = source.x - sourceSize.width / 2, y = source.y - sourceSize.height / 2
        let scale = Self.inverseScale(hypot(x, y), segments, unit)
        return CGPoint(x: x * scale + canvasSize.width / 2, y: y * scale + canvasSize.height / 2)
    }

    func rotatedBounds(cosine: Double, sine: Double, hideDistortedAreas: Bool) -> CGSize {
        let w = sourceSize.width / 2, h = sourceSize.height / 2
        let c = abs(cosine), s = abs(sine)
        if hideDistortedAreas {
            return CGSize(width: clippedSize.width * c + clippedSize.height * s,
                          height: clippedSize.height * c + clippedSize.width * s)
        }
        // The profiles are radially symmetric. Only the first quadrant
        // is needed to find both half-extents after rotation.
        func extent(_ a: Double, _ b: Double) -> Double {
            func projection(_ x: Double, _ y: Double) -> Double {
                (a * x + b * y) * Self.inverseScale(hypot(x, y), segments, unit)
            }
            let corner = projection(w, h)
            if min(a, b) < 1e-7 || canvasSize.width >= sourceSize.width {
                return max(corner, projection(w, 0), projection(0, h))
            }
            func peak(_ value: (Double) -> Double) -> Double {
                var low = 0.0, high = 1.0
                for _ in 0..<32 {
                    let step = (high - low) / 3
                    if value(low + step) < value(high - step) { low += step }
                    else { high -= step }
                }
                return value((low + high) / 2)
            }
            return max(corner, peak { projection(w, h * $0) }, peak { projection(w * $0, h) })
        }
        return CGSize(width: 2 * extent(c, s), height: 2 * extent(s, c))
    }

    private func segment(at radius: Double) -> Segment {
        segments.last { $0.start <= radius } ?? segments[0]
    }

    private static func inverseScale(_ radius: Double, _ segments: [Segment], _ unit: Double) -> Double {
        guard radius > unit else { return 1 }
        let segment = segments.last { $0.value <= radius } ?? segments[0]
        var x = radius
        // Both calibrations are strictly increasing across the sensor. Newton
        // converges in a few steps even on the last interval at full dose.
        for _ in 0..<6 {
            let correction = (segment.evaluate(x) - radius) / segment.derivative(x)
            x -= correction
            if abs(correction) < 1e-10 { break }
        }
        return x / radius
    }

    /// The measured CSpline mode 0x151 has unit slope at the origin and
    /// continuous third derivative across the last interior knot.
    private static func interpolate(_ samples: [(Double, Double)]) -> [Segment] {
        let n = samples.count
        let h = (1..<n).map { samples[$0].0 - samples[$0 - 1].0 }
        let slopes = (1..<n).map { (samples[$0].1 - samples[$0 - 1].1) / h[$0 - 1] }
        var rows = Array(repeating: Array(repeating: 0.0, count: n + 1), count: n)
        rows[0][0] = 2 * h[0]
        rows[0][1] = h[0]
        rows[0][n] = 6 * (slopes[0] - 1)
        for i in 1..<(n - 1) {
            rows[i][i - 1] = h[i - 1]
            rows[i][i] = 2 * (h[i - 1] + h[i])
            rows[i][i + 1] = h[i]
            rows[i][n] = 6 * (slopes[i] - slopes[i - 1])
        }
        rows[n - 1][n - 3] = h[n - 2]
        rows[n - 1][n - 2] = -(h[n - 3] + h[n - 2])
        rows[n - 1][n - 1] = h[n - 3]
        // Four or five known, distinct radii. Solve for the second derivatives.
        for i in 0..<n {
            let pivot = rows[i][i]
            for k in i...n { rows[i][k] /= pivot }
            for j in 0..<n where i != j {
                let factor = rows[j][i]
                for k in i...n { rows[j][k] -= factor * rows[i][k] }
            }
        }
        var segments = (0..<(n - 1)).map { i in
            let a = rows[i][n], b = rows[i + 1][n]
            return Segment(start: samples[i].0, value: samples[i].1,
                           slope: slopes[i] - h[i] * (2 * a + b) / 6,
                           quadratic: a / 2, cubic: (b - a) / (6 * h[i]))
        }
        // The 35 mm corner lands just beyond the final knot at 100%.
        // GetX and GetY extend the endpoint tangent outside the measured range.
        let end = samples[n - 1]
        let slope = segments[n - 2].derivative(end.0)
        segments.append(Segment(start: end.0, value: end.1, slope: slope, quadratic: 0, cubic: 0))
        return segments
    }
}
