import Foundation
import XCTest
@testable import ImageCore

final class NativeHealGainDiffusionTests: XCTestCase {
    private struct Fixture: Decodable {
        let width: Int
        let height: Int
        let observations: [UInt32]
        let confidence: [UInt32]
        let solution: [UInt32]
    }

    func testMatchesOriginalBitsForFlatRecursiveAndStripGrids() throws {
        let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tools/NativeMaskReference/heal-solve-golden.ndjson")
        let rows = try String(contentsOf: golden, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(rows.count, 3)
        for line in rows {
            let f = try JSONDecoder().decode(Fixture.self, from: Data(line.utf8))
            let values = try XCTUnwrap(NativeHealGainDiffusion.solve(observations: f.observations.map(Float.init(bitPattern:)),
                confidence: f.confidence.map(Float.init(bitPattern:)), width: f.width, height: f.height))
            XCTAssertEqual(values.map(\.bitPattern), f.solution, "original solve \(f.width)x\(f.height)")
        }
    }

    func testRejectsNonfiniteAndInconsistentInputs() {
        XCTAssertNil(NativeHealGainDiffusion.solve(observations: [0, 1], confidence: [0], width: 2, height: 1))
        XCTAssertNil(NativeHealGainDiffusion.solve(observations: [0, .nan], confidence: [0, 1], width: 2, height: 1))
        XCTAssertNil(NativeHealGainDiffusion.solve(observations: [0, 1], confidence: [0, 1.1], width: 2, height: 1))
        XCTAssertNil(NativeHealGainDiffusion.solve(observations: [], confidence: [], width: Int.max, height: 2))
    }
}
