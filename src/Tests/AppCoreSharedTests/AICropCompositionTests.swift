import CoreGraphics
import XCTest
@testable import AppCoreShared
import ImageCore

final class AICropCompositionTests: XCTestCase {
    func testFitPreservesReferenceOccupancyAndAspect() {
        let subject = COVisionSubject(rect: CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.3))
        let reference = AICropReference(
            alignmentX: 0.5,
            alignmentY: 0.5,
            subjectSize: CGSize(width: 0.5, height: 0.5),
            sizingMode: 0,
            aspect: 1
        )

        let crop = AICropCompositionProvider.shared.calculateCrop(
            for: subject,
            usingReference: reference,
            margins: AICropMargin(top: 0, bottom: 0, left: 0, right: 0)
        )

        XCTAssertEqual(crop.width, 0.6, accuracy: 0.000_001)
        XCTAssertEqual(crop.height, 0.6, accuracy: 0.000_001)
        XCTAssertEqual(crop.midX, subject.rect.midX, accuracy: 0.000_001)
        XCTAssertEqual(crop.midY, subject.rect.midY, accuracy: 0.000_001)
    }

    func testMarginsAreAppliedOnceAndAspectIsRetained() {
        let subject = COVisionSubject(rect: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2))
        let reference = AICropReference(
            subjectSize: CGSize(width: 1, height: 1),
            sizingMode: 0,
            aspect: 2
        )

        let crop = AICropCompositionProvider.shared.calculateCrop(
            for: subject,
            usingReference: reference,
            margins: AICropMargin(top: 10, bottom: 10, left: 10, right: 10)
        )

        XCTAssertEqual(crop.width, 0.48, accuracy: 0.000_001)
        XCTAssertEqual(crop.height, 0.24, accuracy: 0.000_001)
        XCTAssertEqual(crop.width / crop.height, 2, accuracy: 0.000_001)
    }

    func testCropShiftsInsideImageWithoutChangingAspect() {
        let subject = COVisionSubject(rect: CGRect(x: 0.88, y: 0.8, width: 0.1, height: 0.15))
        let reference = AICropReference(
            alignmentX: 0.5,
            alignmentY: 0.5,
            subjectSize: CGSize(width: 0.25, height: 0.5),
            sizingMode: 0,
            aspect: 1.5
        )

        let crop = AICropCompositionProvider.shared.calculateCrop(
            for: subject,
            usingReference: reference,
            margins: .init(top: 0, bottom: 0, left: 0, right: 0)
        )

        XCTAssertLessThanOrEqual(crop.maxX, 1)
        XCTAssertLessThanOrEqual(crop.maxY, 1)
        XCTAssertGreaterThanOrEqual(crop.minX, 0)
        XCTAssertGreaterThanOrEqual(crop.minY, 0)
        XCTAssertEqual(crop.width / crop.height, 1.5, accuracy: 0.000_001)
    }

    func testFillAndFixedUseDifferentReferenceSizingPolicies() {
        let subject = COVisionSubject(rect: CGRect(x: 0.4, y: 0.45, width: 0.2, height: 0.1))
        let baseReference = AICropReference(
            subjectSize: CGSize(width: 0.5, height: 0.5),
            sizingMode: 1,
            aspect: 1
        )
        let margins = AICropMargin(top: 0, bottom: 0, left: 0, right: 0)

        let fill = AICropCompositionProvider.shared.calculateCrop(
            for: subject,
            usingReference: baseReference,
            margins: margins
        )
        var fixedReference = baseReference
        fixedReference.sizingMode = 2
        let fixed = AICropCompositionProvider.shared.calculateCrop(
            for: subject,
            usingReference: fixedReference,
            margins: margins
        )

        XCTAssertEqual(fill.width, 0.2, accuracy: 0.000_001)
        XCTAssertEqual(fill.height, 0.2, accuracy: 0.000_001)
        XCTAssertEqual(fixed.width, 0.4, accuracy: 0.000_001)
        XCTAssertEqual(fixed.height, 0.4, accuracy: 0.000_001)
    }

    func testInvalidSubjectFallsBackToFullFrame() {
        let subject = COVisionSubject(rect: CGRect(x: 2, y: 2, width: 0.2, height: 0.2))

        let crop = AICropCompositionProvider.shared.calculateCrop(
            for: subject,
            usingReference: AICropReference(),
            margins: .defaultMargins
        )

        XCTAssertEqual(crop, CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
