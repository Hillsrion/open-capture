import XCTest
@testable import ImageCore

final class NativeMaskRefineCoefficientsTests: XCTestCase {
    private typealias Kernel = NativeMaskRefineCoefficients
    private typealias Moments = Kernel.Moments
    private typealias Coefficients = Kernel.Coefficients

    private var correlated: Moments {
        // Independent x,y,z in {-1,1}: R=8+x, G=16+x+y, B=32+x+y+z,
        // P=100+2*x-3*y+4*z. All three RGB cross-covariances are nonzero.
        Moments(
            meanRed: 8, meanGreen: 16, meanBlue: 32, meanMask: 100,
            meanRedRed: 65, meanGreenGreen: 258, meanBlueBlue: 1027,
            meanRedGreen: 129, meanRedBlue: 257, meanGreenBlue: 514,
            meanRedMask: 802, meanGreenMask: 1599, meanBlueMask: 3203
        )
    }

    private var diagonal: Moments {
        Moments(
            meanRed: 0, meanGreen: 0, meanBlue: 0, meanMask: 128,
            meanRedRed: 4096, meanGreenGreen: 8192, meanBlueBlue: 16384,
            meanRedGreen: 0, meanRedBlue: 0, meanGreenBlue: 0,
            meanRedMask: 512, meanGreenMask: -1024, meanBlueMask: 2048
        )
    }

    private var momentFields: [WritableKeyPath<Moments, Float>] {
        [
            \Moments.meanRed, \Moments.meanGreen, \Moments.meanBlue, \Moments.meanMask,
            \Moments.meanRedRed, \Moments.meanGreenGreen, \Moments.meanBlueBlue,
            \Moments.meanRedGreen, \Moments.meanRedBlue, \Moments.meanGreenBlue,
            \Moments.meanRedMask, \Moments.meanGreenMask, \Moments.meanBlueMask
        ]
    }

    func testDefaultParametersAreExactAndMatchExplicitCall() throws {
        XCTAssertEqual(Kernel.defaultEpsilon, 32 * 32)
        XCTAssertEqual(Kernel.defaultDelta.bitPattern, 0x39800000)
        XCTAssertEqual(try Kernel.fit(correlated), try Kernel.fit(correlated, epsilon: 1024, delta: 1 / 4096))
    }

    func testConstantMomentsYieldConstantMask() throws {
        let moments = Moments(
            meanRed: 64, meanGreen: 128, meanBlue: 256, meanMask: 129,
            meanRedRed: 4096, meanGreenGreen: 16384, meanBlueBlue: 65536,
            meanRedGreen: 8192, meanRedBlue: 16384, meanGreenBlue: 32768,
            meanRedMask: 8256, meanGreenMask: 16512, meanBlueMask: 33024
        )
        let fitted = try Kernel.fit(moments)
        XCTAssertEqual(fitted, Coefficients(red: 0, green: 0, blue: 0, intercept: 129))
        XCTAssertEqual(try Kernel.reconstruct(fitted, red: 65432, green: 7, blue: 8192), 129)
        XCTAssertEqual(moments.meanMask, 129)
    }

    func testAllRGBCorrelationsRecoverAnalyticFit() throws {
        let fitted = try Kernel.fit(correlated, epsilon: 0, delta: 0)
        XCTAssertEqual(fitted, Coefficients(red: 5, green: -7, blue: 4, intercept: 44))
        for x: Float in [-1, 1] {
            for y: Float in [-1, 1] {
                for z: Float in [-1, 1] {
                    let value = try Kernel.reconstruct(fitted, red: 8 + x, green: 16 + x + y, blue: 32 + x + y + z)
                    XCTAssertEqual(value, UInt8(100 + 2 * x - 3 * y + 4 * z))
                }
            }
        }
    }

    func testNativeFiveSampleGoldenBits() throws {
        // Supplied by the parent's native coefficients oracle; bytes LE:
        // 9a77e83e 5f00473f 8c6c103f ca58a9c3. No framework executed here.
        let moments = Moments(
            meanRed: 140, meanGreen: 206, meanBlue: 374, meanMask: 96,
            meanRedRed: 30280, meanGreenGreen: 58540, meanBlueBlue: 186620,
            meanRedGreen: 37040, meanRedBlue: 35500, meanGreenBlue: 51440,
            meanRedMask: 15620, meanGreenMask: 22380, meanBlueMask: 35320
        )
        let fitted = try Kernel.fit(moments)
        XCTAssertEqual(fitted.red.bitPattern, 0x3ee8779a)
        XCTAssertEqual(fitted.green.bitPattern, 0x3f47005f)
        XCTAssertEqual(fitted.blue.bitPattern, 0x3f106c8c)
        XCTAssertEqual(fitted.intercept.bitPattern, 0xc3a958ca)
    }

    func testDefaultFloatOperationGraphBits() throws {
        // Analytic Float32 graph fixture, not an additional native oracle golden.
        let fitted = try Kernel.fit(correlated)
        XCTAssertEqual(fitted.red.bitPattern, 0x3aff7f99)
        XCTAssertEqual(fitted.green.bitPattern, 0xba80bcdf)
        XCTAssertEqual(fitted.blue.bitPattern, 0x3b3f64b4)
        XCTAssertEqual(fitted.intercept.bitPattern, 0x42c7d037)
    }

    func testDeltaScalesDiagonalMoments() throws {
        let fitted = try Kernel.fit(diagonal, epsilon: 0, delta: 1)
        XCTAssertEqual(fitted, Coefficients(red: 0.0625, green: -0.0625, blue: 0.0625, intercept: 128))
        let unscaled = try Kernel.fit(diagonal, epsilon: 0, delta: 0)
        XCTAssertEqual(unscaled, Coefficients(red: 0.125, green: -0.125, blue: 0.125, intercept: 128))
    }

    func testDeltaDoesNotScaleCrossMoments() throws {
        // Zero means: delta=1 transforms [[1,1,1],[1,2,2],[1,2,3]]
        // into [[2,1,1],[1,4,2],[1,2,6]], not twice the whole matrix.
        var moments = correlated
        moments.meanRed = 0
        moments.meanGreen = 0
        moments.meanBlue = 0
        moments.meanMask = 0
        moments.meanRedRed = 1
        moments.meanGreenGreen = 2
        moments.meanBlueBlue = 3
        moments.meanRedGreen = 1
        moments.meanRedBlue = 1
        moments.meanGreenBlue = 2
        moments.meanRedMask = 2
        moments.meanGreenMask = -1
        moments.meanBlueMask = 3
        let fitted = try Kernel.fit(moments, epsilon: 0, delta: 1)
        XCTAssertEqual(fitted.red, Float(38) / 34, accuracy: 0.0000002)
        XCTAssertEqual(fitted.green, Float(-28) / 34, accuracy: 0.0000002)
        XCTAssertEqual(fitted.blue, Float(20) / 34, accuracy: 0.0000002)
        XCTAssertEqual(fitted.intercept, 0)
    }

    func testEpsilonIsAlreadySquaredAndIndependentlyConfigurable() throws {
        var moments = diagonal
        moments.meanRedRed = 4
        moments.meanGreenGreen = 4
        moments.meanBlueBlue = 4
        moments.meanRedMask = 8
        moments.meanGreenMask = -8
        moments.meanBlueMask = 16
        let fitted = try Kernel.fit(moments, epsilon: 4, delta: 0)
        XCTAssertEqual(fitted, Coefficients(red: 1, green: -1, blue: 2, intercept: 128))
        let scaled = try Kernel.fit(moments, epsilon: 4, delta: 1)
        XCTAssertEqual(scaled.red, Float(8) / 12, accuracy: 0.0000001)
        XCTAssertEqual(scaled.blue, Float(16) / 12, accuracy: 0.0000002)
    }

    func testSmallFiniteDeterminantIsNotClamped() throws {
        var moments = diagonal
        moments.meanRedRed = 1e-10
        moments.meanGreenGreen = 1
        moments.meanBlueBlue = 1
        moments.meanRedMask = 1
        moments.meanGreenMask = 0
        moments.meanBlueMask = 0
        let fitted = try Kernel.fit(moments, epsilon: 0, delta: 0)
        XCTAssertEqual(fitted.red, 1 / moments.meanRedRed)
        XCTAssertEqual(fitted.green, 0)
        XCTAssertEqual(fitted.blue, 0)
    }

    func testNegativeDeterminantIsNotClamped() throws {
        var moments = diagonal
        moments.meanRedRed = -1
        moments.meanGreenGreen = 1
        moments.meanBlueBlue = 1
        moments.meanRedMask = 1
        moments.meanGreenMask = 0
        moments.meanBlueMask = 0
        XCTAssertEqual(try Kernel.fit(moments, epsilon: 0, delta: 0),
                       Coefficients(red: -1, green: 0, blue: 0, intercept: 128))
    }

    func testSingularFitRejectsNonfiniteResultWithoutDeterminantClamp() {
        var moments = diagonal
        moments.meanRedRed = 0
        assertFailure(.nonFiniteResult) { _ = try Kernel.fit(moments, epsilon: 0, delta: 0) }
    }

    func testGray8NearestEvenTiesAndNeighbors() throws {
        let cases: [(Float, UInt8)] = [
            (-0.5, 0), (0.5, 0), (1.5, 2), (2.5, 2),
            (127.5, 128), (128.5, 128), (254.5, 254), (255.5, 255)
        ]
        for (value, expected) in cases {
            XCTAssertEqual(try Kernel.gray8(value), expected)
            let constant = Coefficients(red: 0, green: 0, blue: 0, intercept: value)
            XCTAssertEqual(try Kernel.reconstruct(constant, red: 0, green: 0, blue: 0), expected)
        }
        XCTAssertEqual(try Kernel.gray8(Float(2.5).nextDown), 2)
        XCTAssertEqual(try Kernel.gray8(Float(2.5).nextUp), 3)
    }

    func testGray8ClampsFiniteExtremes() throws {
        for value: Float in [-Float.greatestFiniteMagnitude, -256, -1, 0] {
            XCTAssertEqual(try Kernel.gray8(value), 0)
        }
        for value: Float in [255, 256, Float.greatestFiniteMagnitude] {
            XCTAssertEqual(try Kernel.gray8(value), 255)
        }
    }

    func testReconstructionPreservesRGBAdditionOrder() throws {
        let coefficients = Coefficients(red: 16777216, green: 1, blue: -16777216, intercept: 0)
        XCTAssertEqual(try Kernel.reconstruct(coefficients, red: 1, green: 1, blue: 1), 0)
    }

    func testReconstructionAddsInterceptAfterRGBSum() throws {
        let coefficients = Coefficients(red: 16777216, green: -16777216, blue: 0, intercept: 1)
        XCTAssertEqual(try Kernel.reconstruct(coefficients, red: 1, green: 1, blue: 0), 1)
    }

    func testReconstructionDoesNotFuseMultiplyAdd() throws {
        // Float(4097)*4097 rounds 16785409 to 16785408 before subtraction.
        // A fused product/add would leave 1, changing nearest-even 100 to 102.
        let coefficients = Coefficients(red: 4097, green: -16785408, blue: 0, intercept: 100.5)
        XCTAssertEqual(try Kernel.reconstruct(coefficients, red: 4097, green: 1, blue: 0), 100)
    }

    func testFitRejectsEveryNonfiniteInputAndParameter() {
        for value: Float in [.nan, .infinity, -.infinity] {
            for field in momentFields {
                var moments = correlated
                moments[keyPath: field] = value
                assertFailure(.nonFiniteInput) { _ = try Kernel.fit(moments) }
            }
            assertFailure(.nonFiniteInput) { _ = try Kernel.fit(correlated, epsilon: value) }
            assertFailure(.nonFiniteInput) { _ = try Kernel.fit(correlated, delta: value) }
        }
    }

    func testReconstructionRejectsEveryNonfiniteInput() {
        let fields: [WritableKeyPath<Coefficients, Float>] = [
            \Coefficients.red, \Coefficients.green, \Coefficients.blue, \Coefficients.intercept
        ]
        let finite = Coefficients(red: 0, green: 0, blue: 0, intercept: 0)
        for value: Float in [.nan, .infinity, -.infinity] {
            for field in fields {
                var coefficients = finite
                coefficients[keyPath: field] = value
                assertFailure(.nonFiniteInput) {
                    _ = try Kernel.reconstruct(coefficients, red: 1, green: 1, blue: 1)
                }
            }
            assertFailure(.nonFiniteInput) { _ = try Kernel.reconstruct(finite, red: value, green: 1, blue: 1) }
            assertFailure(.nonFiniteInput) { _ = try Kernel.reconstruct(finite, red: 1, green: value, blue: 1) }
            assertFailure(.nonFiniteInput) { _ = try Kernel.reconstruct(finite, red: 1, green: 1, blue: value) }
            assertFailure(.nonFiniteInput) { _ = try Kernel.gray8(value) }
        }
    }

    func testFiniteArithmeticOverflowIsRejectedNotSaturated() {
        var moments = diagonal
        moments.meanRedRed = .greatestFiniteMagnitude
        assertFailure(.nonFiniteResult) { _ = try Kernel.fit(moments) }
        assertFailure(.nonFiniteResult) { _ = try Kernel.fit(diagonal, epsilon: .greatestFiniteMagnitude) }
        let coefficients = Coefficients(red: .greatestFiniteMagnitude, green: 0, blue: 0, intercept: 0)
        assertFailure(.nonFiniteResult) { _ = try Kernel.reconstruct(coefficients, red: 2, green: 0, blue: 0) }
    }

    private func assertFailure(
        _ expected: Kernel.Failure, file: StaticString = #filePath, line: UInt = #line,
        _ action: () throws -> Void
    ) {
        XCTAssertThrowsError(try action(), file: file, line: line) { error in
            XCTAssertEqual(error as? Kernel.Failure, expected, file: file, line: line)
        }
    }
}
