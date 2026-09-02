import CoreGraphics
import XCTest
@testable import ImageCore

final class RetouchAutoSourceTests: XCTestCase {
    func testPatchDistancePrefersMatchingPixelTexture() {
        let width = 30
        let height = 12
        var rgba = solidRGBA(width: width, height: height, value: 80)
        fill(&rgba, width: width, rect: CGRect(x: 20, y: 0, width: 10, height: 12), value: 220)

        let matching = RetouchEngine.patchDistance(
            rgba: rgba,
            width: width,
            targetX: 8,
            targetY: 6,
            candidateX: 14,
            candidateY: 6,
            radius: 2
        )
        let different = RetouchEngine.patchDistance(
            rgba: rgba,
            width: width,
            targetX: 8,
            targetY: 6,
            candidateX: 23,
            candidateY: 6,
            radius: 2
        )

        XCTAssertLessThan(matching, 0.001)
        XCTAssertGreaterThan(different, 0.5)
    }

    func testAutoSourceStaysOnSimilarSideOfColorBoundary() throws {
        let width = 80
        let height = 40
        var rgba = solidRGBA(width: width, height: height, value: 70)
        fill(&rgba, width: width, rect: CGRect(x: 40, y: 0, width: 40, height: 40), value: 220)
        let target = CGPoint(x: 0.45, y: 0.5)
        rgba[(20 * width + 36) * 4] = 0
        rgba[(20 * width + 36) * 4 + 1] = 0
        rgba[(20 * width + 36) * 4 + 2] = 0

        let source = try XCTUnwrap(RetouchEngine.bestSourcePoint(
            target: target,
            rgba: rgba,
            width: width,
            height: height
        ))

        XCTAssertLessThan(source.x, 0.5)
        XCTAssertGreaterThan(hypot(source.x - target.x, source.y - target.y), 0.04)
    }

    func testAutoSourceRejectsUnsafeEdgeTarget() {
        XCTAssertNil(RetouchEngine.bestSourcePoint(
            target: CGPoint(x: 0, y: 0),
            rgba: solidRGBA(width: 20, height: 20, value: 100),
            width: 20,
            height: 20
        ))
    }

    private func solidRGBA(width: Int, height: Int, value: UInt8) -> [UInt8] {
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for index in 0..<(width * height) {
            result[index * 4] = value
            result[index * 4 + 1] = value
            result[index * 4 + 2] = value
        }
        return result
    }

    private func fill(
        _ rgba: inout [UInt8],
        width: Int,
        rect: CGRect,
        value: UInt8
    ) {
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                let index = (y * width + x) * 4
                rgba[index] = value
                rgba[index + 1] = value
                rgba[index + 2] = value
            }
        }
    }
}
