/// Scalar Float32 sub-kernel of CRefineMask's coefficient fit (0x128e27c).
/// Moments are already filtered, in the caller's RGB/mask units. This API does
/// not normalize RGB, form moments, select a radius, or perform spatial filtering.
public enum NativeMaskRefineCoefficients {
    public static let defaultEpsilon: Float = 1024
    public static let defaultDelta: Float = 1 / 4096

    public enum Failure: Error, Equatable {
        case nonFiniteInput
        case nonFiniteResult
    }

    /// Planar oracle order: R, G, B, P, RR, GG, BB, RG, RB, GB, RP, GP, BP.
    public struct Moments: Equatable {
        public var meanRed: Float
        public var meanGreen: Float
        public var meanBlue: Float
        public var meanMask: Float
        public var meanRedRed: Float
        public var meanGreenGreen: Float
        public var meanBlueBlue: Float
        public var meanRedGreen: Float
        public var meanRedBlue: Float
        public var meanGreenBlue: Float
        public var meanRedMask: Float
        public var meanGreenMask: Float
        public var meanBlueMask: Float

        public init(
            meanRed: Float, meanGreen: Float, meanBlue: Float, meanMask: Float,
            meanRedRed: Float, meanGreenGreen: Float, meanBlueBlue: Float,
            meanRedGreen: Float, meanRedBlue: Float, meanGreenBlue: Float,
            meanRedMask: Float, meanGreenMask: Float, meanBlueMask: Float
        ) {
            self.meanRed = meanRed
            self.meanGreen = meanGreen
            self.meanBlue = meanBlue
            self.meanMask = meanMask
            self.meanRedRed = meanRedRed
            self.meanGreenGreen = meanGreenGreen
            self.meanBlueBlue = meanBlueBlue
            self.meanRedGreen = meanRedGreen
            self.meanRedBlue = meanRedBlue
            self.meanGreenBlue = meanGreenBlue
            self.meanRedMask = meanRedMask
            self.meanGreenMask = meanGreenMask
            self.meanBlueMask = meanBlueMask
        }
    }

    /// Output oracle order: aR, aG, aB, b. Slopes are not clamped.
    public struct Coefficients: Equatable {
        public var red: Float
        public var green: Float
        public var blue: Float
        public var intercept: Float

        public init(red: Float, green: Float, blue: Float, intercept: Float) {
            self.red = red
            self.green = green
            self.blue = blue
            self.intercept = intercept
        }
    }

    /// Epsilon is already squared; delta contributes only to diagonal moments.
    /// Finite parameters/moments need not describe a positive definite matrix.
    /// Negative and small finite determinants are used unchanged; singular or
    /// overflowing arithmetic throws instead of introducing native-absent clamps.
    public static func fit(
        _ moments: Moments,
        epsilon: Float = defaultEpsilon,
        delta: Float = defaultDelta
    ) throws -> Coefficients {
        let m = moments
        guard [
            m.meanRed, m.meanGreen, m.meanBlue, m.meanMask,
            m.meanRedRed, m.meanGreenGreen, m.meanBlueBlue,
            m.meanRedGreen, m.meanRedBlue, m.meanGreenBlue,
            m.meanRedMask, m.meanGreenMask, m.meanBlueMask, epsilon, delta
        ].allSatisfy({ $0.isFinite }) else { throw Failure.nonFiniteInput }

        // Preserve the native multiply/subtract/add graph, with Float intermediates
        // and no addingProduct/FMA or algebraic matrix-solver substitution.
        let k: Float = 1 + delta
        let d0 = ((k * m.meanRedRed) - (m.meanRed * m.meanRed)) + epsilon
        let d1 = ((k * m.meanGreenGreen) - (m.meanGreen * m.meanGreen)) + epsilon
        let d2 = ((k * m.meanBlueBlue) - (m.meanBlue * m.meanBlue)) + epsilon
        let u = m.meanRedGreen - (m.meanRed * m.meanGreen)
        let v = m.meanRedBlue - (m.meanRed * m.meanBlue)
        let w = m.meanGreenBlue - (m.meanGreen * m.meanBlue)
        let c0 = m.meanRedMask - (m.meanRed * m.meanMask)
        let c1 = m.meanGreenMask - (m.meanGreen * m.meanMask)
        let c2 = m.meanBlueMask - (m.meanBlue * m.meanMask)

        let k00 = (d1 * d2) - (w * w)
        let t01 = (u * d2) - (v * w)
        let k02 = (u * w) - (d1 * v)
        let determinant = (v * k02) + ((d0 * k00) - (u * t01))
        let inverseDeterminant: Float = 1 / determinant

        let k11 = (d0 * d2) - (v * v)
        let k22 = (d0 * d1) - (u * u)
        let k01 = (v * w) - (u * d2)
        let k12 = (u * v) - (d0 * w)
        guard [
            k, d0, d1, d2, u, v, w, c0, c1, c2,
            k00, t01, k02, determinant, inverseDeterminant, k11, k22, k01, k12
        ].allSatisfy({ $0.isFinite }) else { throw Failure.nonFiniteResult }

        let red = (((c0 * k00) + (c1 * k01)) + (k02 * c2)) * inverseDeterminant
        let green = (((c0 * k01) + (k11 * c1)) + (k12 * c2)) * inverseDeterminant
        let blue = (((c0 * k02) + (c1 * k12)) + (k22 * c2)) * inverseDeterminant
        // TODO(debugREF): a distinct REF variant caps slopes from above before b
        // when DEBUG_TEST5 (0x20caf60) > Float(bits: 0x38d1b717), with cap
        // DEBUG_TEST5 * Float(bits: 0x3b800000). No lower cap; not the SIMD4 path.
        // This pure variant intentionally represents the disabled-debug branch.
        let intercept = ((m.meanMask - (m.meanRed * red)) - (m.meanGreen * green)) - (m.meanBlue * blue)
        guard [red, green, blue, intercept].allSatisfy({ $0.isFinite }) else {
            throw Failure.nonFiniteResult
        }
        return Coefficients(red: red, green: green, blue: blue, intercept: intercept)
    }

    /// Accepts already-smoothed coefficients, if smoothing is required by caller.
    public static func reconstruct(
        _ coefficients: Coefficients, red: Float, green: Float, blue: Float
    ) throws -> UInt8 {
        let a = coefficients
        guard [a.red, a.green, a.blue, a.intercept, red, green, blue]
            .allSatisfy({ $0.isFinite }) else { throw Failure.nonFiniteInput }
        let redProduct = a.red * red
        let greenProduct = a.green * green
        let blueProduct = a.blue * blue
        let redGreen = redProduct + greenProduct
        let rgb = redGreen + blueProduct
        let value = a.intercept + rgb
        guard value.isFinite else { throw Failure.nonFiniteResult }
        return try gray8(value)
    }

    /// Rounds first, then saturates; never converts an out-of-range Float to UInt8.
    public static func gray8(_ value: Float) throws -> UInt8 {
        guard value.isFinite else { throw Failure.nonFiniteInput }
        let rounded = value.rounded(.toNearestOrEven)
        return UInt8(min(max(rounded, 0), 255))
    }

    // TODO(SIMD): add independent vector acceleration while retaining the verified
    // coefficient bits (native scalar/vector lanes and tails are covered by the
    // oracle tests). The original f32x8 symbol alone proves no computing kernel.
    // TODO(FPCR): scalar native FRINTX follows FPCR, SIMD4 FCVTNS is nearest-even.
    // This API fixes nearest-even conversion; arithmetic assumes ordinary Swift
    // FP state, with no FPCR mutation or emulation of non-default modes/flushes.
    // TODO(nonfinite): native NaN/Inf propagation and integer-conversion results
    // are not reproduced. This finite-only API explicitly rejects bad inputs and
    // nonfinite arithmetic (including zero determinant), not determinant values.
}
