import CoreGraphics
import XCTest
@testable import ImageCore

final class PortraitRegionsTests: XCTestCase {
    func testCroppedCompanionRoundTripsWithIndependentEyesAndNoMouthFallback() throws {
        let map = try XCTUnwrap(PortraitRegions(x: 1, y: 1, width: 4, height: 2, labels: [1, 2, 3, 0, 4, 5, 6, 7]))
        let copy = try JSONDecoder().decode(PortraitRegions.self, from: JSONEncoder().encode(map))
        XCTAssertEqual(map, copy)
        let decoded = try XCTUnwrap(copy.decoded(for: CGSize(width: 6, height: 3)))
        let face = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertEqual(decoded.frame, CGRect(x: 1, y: 1, width: 4, height: 2))
        XCTAssertNil(decoded.mask(.teeth, face: face))
        XCTAssertNil(copy.decoded(for: CGSize(width: 4, height: 3)))
        XCTAssertNil(copy.decoded(for: CGSize(width: 6, height: 2)))
        XCTAssertNil(copy.decoded(for: CGSize(width: 6, height: 9999)))
        let expected: [(PortraitRegions.Part, [Int])] = [
            (.skin, [0, 2]), (.neck, [1]), (.underEyes, [2]), (.leftIris, [4]), (.rightIris, [5]),
            (.leftSclera, [6]), (.rightSclera, [7]), (.bothIrises, [4, 5]), (.bothSclerae, [6, 7])
        ]
        for (role, pixels) in expected {
            let samples = try XCTUnwrap(decoded.mask(role, face: face)).samples
            XCTAssertEqual(samples.indices.filter { samples[$0] > 0 }, pixels)
        }
    }

    func testSegmentationRejectsTruncationAndInflatedSizes() throws {
        let map = try XCTUnwrap(PortraitRegions(x: 0, y: 0, width: 4, height: 4,
                                               labels: [UInt8](repeating: 4, count: 16)))
        let serialized = try JSONEncoder().encode(map)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: serialized) as? [String: Any])
        for badWidth in [0, -1, 3, 5, Int.max] {
            object["width"] = badWidth
            let bytes = try JSONSerialization.data(withJSONObject: object)
            let invalid = try JSONDecoder().decode(PortraitRegions.self, from: bytes)
            XCTAssertNil(invalid.decoded(for: CGSize(width: 6, height: 6)))
        }
    }

    func testPolarGridWrapsTheAngleAndPreservesTheCenter() {
        let region = PortraitParser.Region(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                                           width: 400, height: 600)
        XCTAssertEqual(region.source(0, 399), SIMD2<Float>(200, 300))
        XCTAssertEqual(region.index(200, 300), 0)
        XCTAssertEqual(region.source(250, 0).y, 300)
        XCTAssertEqual(region.index(200, 400).map { $0 / 513 }, 128)
        XCTAssertEqual(region.index(200, 200).map { $0 / 513 }, 385)
        XCTAssertEqual(region.index(100, 300).map { $0 / 513 }, 256)
    }

    func testMouthColorGateProtectsDarkAreasAndSaturatedLips() {
        XCTAssertEqual(PortraitParser.teethWeight(200, 200, 200), 248)
        XCTAssertEqual(PortraitParser.teethWeight(255, 220, 160), 248)
        XCTAssertEqual(PortraitParser.teethWeight(0, 0, 0), 0)
        XCTAssertEqual(PortraitParser.teethWeight(50, 50, 50), 0)
        XCTAssertEqual(PortraitParser.teethWeight(240, 32, 90), 0)
        XCTAssertEqual(PortraitParser.teethWeight(255, 255, 0), 0)
        XCTAssertGreaterThan(PortraitParser.teethWeight(64, 64, 64), 0)
        XCTAssertLessThan(PortraitParser.teethWeight(64, 64, 64), 248)
    }
}
