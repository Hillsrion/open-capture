import XCTest
@testable import ImageCore

final class VisionObjectTrackerTests: XCTestCase {
    func testPrimarySubjectUsesLargestConnectedMaskRegion() throws {
        let result = ICMaskResult(
            samples: [
                0.9, 0.0, 0.0, 0.0, 0.0,
                0.0, 0.0, 0.8, 0.7, 0.0,
                0.0, 0.0, 0.9, 0.8, 0.0,
                0.0, 0.0, 0.0, 0.0, 0.0
            ],
            width: 5,
            height: 4
        )

        let subject = try XCTUnwrap(COVisionObjectTracker.primarySubject(from: result))

        XCTAssertEqual(subject.rect.origin.x, 0.4, accuracy: 0.000_001)
        XCTAssertEqual(subject.rect.origin.y, 0.25, accuracy: 0.000_001)
        XCTAssertEqual(subject.rect.width, 0.4, accuracy: 0.000_001)
        XCTAssertEqual(subject.rect.height, 0.5, accuracy: 0.000_001)
        XCTAssertEqual(subject.confidence, 0.8, accuracy: 0.000_001)
        XCTAssertEqual(subject.label, "foreground")
    }

    func testPrimarySubjectRejectsEmptyMask() {
        let result = ICMaskResult(samples: [Float](repeating: 0.2, count: 12), width: 4, height: 3)

        XCTAssertNil(COVisionObjectTracker.primarySubject(from: result))
    }

    func testMissingImageDoesNotProduceSyntheticSubject() {
        let expectation = expectation(description: "missing image")

        COVisionObjectTracker.shared.detectSubject(in: "/missing/subject.raw") { subject in
            XCTAssertNil(subject)
            XCTAssertTrue(Thread.isMainThread)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1)
    }
}
