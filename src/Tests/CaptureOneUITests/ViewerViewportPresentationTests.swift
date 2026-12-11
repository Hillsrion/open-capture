import CoreImage
import AppCoreShared
import ImageCore
import ImageIO
import XCTest
@testable import CaptureOneUI

final class ViewerViewportPresentationTests: XCTestCase {
    func testPortraitDetailUsesExifAxesOnlyWhenTheVariantHasNoNativeOrientation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("portrait-\(UUID().uuidString).tiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 400)
        let frame = try XCTUnwrap(CIContext().createCGImage(CIImage(color: .red), from: bounds))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, frame, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let image = ImageBase(imageUUID: UUID().uuidString, path: url.path, context: nil)
        var settings = IC_ProcessSettings()
        for expected in [CGSize(width: 400, height: 600), bounds.size] {
            let size = image.viewerInputSize(using: settings)
            let detail = try XCTUnwrap(RawImageEngine.shared.developViewerDetail(at: url, with: settings, viewport: .zero))
            XCTAssertEqual(size, expected)
            XCTAssertEqual(detail.extent.size, size)
            settings.geometry.nativeCanvasOrientation = .init(rotation: 0, flip: .none)
        }
    }

    func testNativeStepsUseImageMagnificationAndHandleIntermediateSliderValues() {
        XCTAssertEqual(ViewerZoomLevels.levels.count, 36)
        XCTAssertEqual(ViewerZoomLevels.step(from: 0.001, by: -1), 0.001, accuracy: 1e-7)
        XCTAssertEqual(ViewerZoomLevels.step(from: 16, by: 1), 16)
        XCTAssertEqual(ViewerZoomLevels.step(from: 0.25, by: 1), 0.3333, accuracy: 1e-7)
        XCTAssertEqual(ViewerZoomLevels.step(from: 0.499, by: 1), 0.5)
        XCTAssertEqual(ViewerZoomLevels.step(from: 0.499999, by: 1), 0.6667, accuracy: 1e-7)
        XCTAssertEqual(ViewerZoomLevels.step(from: 0.501, by: -1), 0.5)
        XCTAssertEqual(ViewerZoomLevels.step(from: 0.6667, by: 3), 3)
        XCTAssertEqual(ViewerZoomCommand.increase.zoom(current: 1, actual: 4), 4 * 0.3333, accuracy: 1e-6)
        XCTAssertEqual(ViewerZoomCommand.actual.zoom(current: 1, actual: 20), 20)
        XCTAssertEqual(ViewerZoomCommand.fit.zoom(current: 20, actual: 20), 1)
        XCTAssertEqual(ViewerZoomCommand.decrease.zoom(current: 0, actual: 2), 0.6666, accuracy: 1e-6)
    }

    func testWheelAnchorsImagePixelAndPanDoubleClickCentersIt() {
        let size = CGSize(width: 800, height: 600)
        let canvas = CGSize(width: 6400, height: 4800)
        let point = CGPoint(x: 600, y: 180)
        let fit = ViewerViewportPresentation.fit
        let wheel = fit.zoomCenter(at: point, in: size, image: canvas, to: 4, centering: false)
        XCTAssertEqual(wheel.x, 0.6875, accuracy: 1e-6)
        XCTAssertEqual(wheel.y, 0.35, accuracy: 1e-6)
        let pan = fit.zoomCenter(at: point, in: size, image: canvas, to: 4, centering: true)
        XCTAssertEqual(pan.x, 0.75, accuracy: 1e-6)
        XCTAssertEqual(pan.y, 0.3, accuracy: 1e-6)
        let zoomed = ViewerViewportPresentation(zoom: 4, center: wheel)
        XCTAssertEqual(zoomed.zoomCenter(at: point, in: size, image: canvas, to: 1, centering: false), fit.center)
    }

    func testActualPixelsAndPanShareTheDrawableWithoutScalingItsTexture() throws {
        let pixels = CGRect(x: 7, y: 11, width: 32_000, height: 480)
        let drawable = CGSize(width: 1600, height: 1080)
        let source = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: pixels)
        let zoom = try XCTUnwrap(ViewerViewportPresentation.pixelZoom(image: pixels.size, drawable: drawable))
        XCTAssertEqual(zoom, 20)
        let viewport = ViewerViewportPresentation(zoom: zoom, center: CGPoint(x: 0.75, y: 0.51))
        let projected = viewport.image(source, in: drawable)
        XCTAssertEqual(projected.extent.width, 32_000)
        XCTAssertEqual(projected.extent.height, 480)
        XCTAssertEqual(projected.extent.minX, -23_200, accuracy: 0.001)
        XCTAssertEqual(projected.extent.minY, 516, accuracy: 0.001)
        let fit = ViewerViewportPresentation.fit.image(source, in: drawable)
        XCTAssertEqual(fit.extent.width, drawable.width, accuracy: 0.001)
        XCTAssertEqual(fit.extent.midY, drawable.height / 2, accuracy: 0.001)

        let limited = ViewerViewportPresentation(zoom: zoom, center: CGPoint(x: 0.75, y: 0.1), keepsImageVisible: true)
        XCTAssertEqual(limited.image(source, in: drawable).extent.midY, drawable.height / 2)
    }
}
