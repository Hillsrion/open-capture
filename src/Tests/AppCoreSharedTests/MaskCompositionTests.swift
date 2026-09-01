import XCTest
@testable import AppCoreShared

final class MaskCompositionTests: XCTestCase {
    func testResamplePreservesRectangularShapeAndSoftEdges() throws {
        let source: [Float] = [
            1, 0,
            1, 0
        ]

        let result = try XCTUnwrap(COMaskCompositionEngine.resample(
            mask: source,
            from: CGSize(width: 2, height: 2),
            to: CGSize(width: 4, height: 2)
        ))

        XCTAssertEqual(result.count, 8)
        XCTAssertEqual(result[0], 1, accuracy: 0.001)
        XCTAssertGreaterThan(result[1], result[2])
        XCTAssertEqual(result[3], 0, accuracy: 0.001)
        XCTAssertEqual(Array(result[0..<4]), Array(result[4..<8]))
    }

    func testResampleRejectsUnknownIncompatibleDimensions() {
        XCTAssertNil(COMaskCompositionEngine.resample(
            mask: [0, 1, 0],
            from: nil,
            to: CGSize(width: 2, height: 2)
        ))
    }
}
