import AppCoreShared
import ImageCore
import SwiftUI
import XCTest
@testable import CaptureOneUI

final class ViewerFocusMaskTests: XCTestCase {
    @MainActor
    func testDefaultsMigrationAndPersistentNativeUnits() {
        let suite = UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let untouched = COFocusMaskSettings(defaults: store)
        XCTAssertEqual(untouched.threshold, 250)
        XCTAssertEqual(untouched.opacity, 40)
        XCTAssertEqual(untouched.color.green, 1)
        store.set(95, forKey: "COFocusMaskThreshold")
        store.set(73, forKey: "COFocusMaskOpacity")
        let upgraded = COFocusMaskSettings(defaults: store)
        XCTAssertEqual(upgraded.threshold, 500)
        XCTAssertEqual(upgraded.opacity, 73)
        upgraded.threshold = 210
        upgraded.opacity = 65
        upgraded.colorIndex = 2
        XCTAssertEqual(store.double(forKey: "FocusMaskOpacity"), 0.65)
        let reopened = COFocusMaskSettings(defaults: store)
        XCTAssertEqual(reopened.threshold, 210)
        XCTAssertEqual(reopened.opacity, 65)
        XCTAssertEqual(reopened.color.blue, 1)
    }

    func testFocusMaskTracksZoomAndYieldsToExposureOnBothSides() {
        let size = CGSize(width: 8, height: 8)
        let rect = CGRect(x: 0, y: 0, width: 16, height: 8)
        let left = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
            .composited(over: CIImage(color: .clear).cropped(to: rect))
        let black = CIImage(color: .black).cropped(to: rect)
        let white = CIImage(color: .white).cropped(to: rect)
        let mask = COClippingOverlayManager.Focus(signal: left, threshold: 250, opacity: 1, color: .green)
        let overlays = COClippingOverlayManager(exposure: COExposureWarningRenderer(), focus: mask)
        let pose = ViewerViewportPresentation(zoom: 2, center: CGPoint(x: 0.25, y: 0.5), overlays: overlays)
        let split = pose.comparisonFrame(before: white, after: black, split: 0.5, in: size)
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CIContext(options: [.workingColorSpace: rgb])
        func sample(_ image: CIImage, _ x: Int) -> [UInt8] {
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: 4, width: 1, height: 1),
                           format: .RGBA8, colorSpace: rgb)
            return pixel
        }
        XCTAssertEqual(sample(split, 1), [255, 0, 0, 255])
        XCTAssertEqual(sample(split, 6), [0, 255, 0, 255])
        let pan = ViewerViewportPresentation(zoom: 2, center: CGPoint(x: 0.75, y: 0.5), overlays: overlays)
        XCTAssertEqual(sample(pan.frame(black, in: size), 1), [0, 0, 0, 255])
        XCTAssertEqual(sample(black, 6), [0, 0, 0, 255])
    }

    @MainActor
    func testChangingImageInvalidatesPendingRequest() async throws {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/example.CR3", context: ObjectContext())
        let old = try XCTUnwrap(RawFocusRequest(image))
        image.path = "/tmp/replacement.jpg"
        XCTAssertNotEqual(old, RawFocusRequest(image))
        let signal = await old.load(image)
        XCTAssertNil(signal)
    }
}
