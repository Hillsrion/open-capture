import AppCoreShared
import ImageCore
import SwiftUI
import XCTest
@testable import CaptureOneUI

final class ViewerExposureWarningTests: XCTestCase {
    private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private let size = CGSize(width: 8, height: 8)

    private func sample(_ image: CIImage, x: Int, y: Int) -> [UInt8] {
        let context = CIContext(options: [.workingColorSpace: rgb])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: rgb)
        return pixel
    }

    func testSplitWarnsOnEachDevelopedSideWithoutTouchingLetterbox() {
        let rect = CGRect(x: 10, y: 20, width: 8, height: 4)
        let before = CIImage(color: .black).cropped(to: rect)
        let after = CIImage(color: .green).cropped(to: rect)
        let masks = COClippingOverlayManager(exposure: COExposureWarningRenderer(shadowLevel: 40))
        let pose = ViewerViewportPresentation(zoom: 1, center: CGPoint(x: 0.5, y: 0.5), overlays: masks)
        let split = pose.comparisonFrame(before: before, after: after, split: 0.25, in: size)
        XCTAssertEqual(sample(split, x: 1, y: 4), [0, 0, 255, 255])
        XCTAssertEqual(sample(split, x: 2, y: 4), [255, 0, 0, 255])
        let plain = ViewerViewportPresentation.fit.frame(after, in: size)
        XCTAssertEqual(sample(split, x: 1, y: 0), sample(plain, x: 1, y: 0))
        XCTAssertEqual(sample(split, x: 6, y: 7), sample(plain, x: 6, y: 7))
        XCTAssertEqual(sample(after, x: 12, y: 21), [0, 255, 0, 255])
    }

    func testPanAndZoomMoveWarningsWithImageAndPreserveSourceIdentity() {
        let bounds = CGRect(x: 0, y: 0, width: 16, height: 8)
        let source = CIImage(color: .green).cropped(to: CGRect(x: 8, y: 0, width: 8, height: 8))
            .composited(over: CIImage(color: .black).cropped(to: bounds))
        let masks = COClippingOverlayManager(exposure: COExposureWarningRenderer())
        XCTAssertTrue(masks.graph(source, fallback: nil) === source)
        let left = ViewerViewportPresentation(zoom: 2, center: CGPoint(x: 0.25, y: 0.5), overlays: masks)
        let right = ViewerViewportPresentation(zoom: 2, center: CGPoint(x: 0.75, y: 0.5), overlays: masks)
        XCTAssertEqual(sample(left.frame(source, in: size), x: 4, y: 4), [0, 0, 0, 255])
        XCTAssertEqual(sample(right.frame(source, in: size), x: 4, y: 4), [255, 0, 0, 255])
    }

    func testWarningsOverrideFocusTintButUseUntintedSourceForThresholds() {
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        let bright = CIImage(color: .white).cropped(to: bounds)
        let black = CIImage(color: .black).cropped(to: bounds)
        let warning = COExposureWarningRenderer()
        XCTAssertEqual(sample(warning.applying(to: bright, background: black), x: 0, y: 0), [255, 0, 0, 255])
        XCTAssertEqual(sample(warning.applying(to: black, background: bright), x: 0, y: 0), [255, 255, 255, 255])
    }

    @MainActor
    func testToolbarToggleLeavesPhotoHistoryAndPNGExportUntouched() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.png")
        let bounds = CGRect(x: 0, y: 0, width: 96, height: 64)
        let pixels = CIImage(color: .green).cropped(to: CGRect(x: 0, y: 0, width: 48, height: 64))
            .composited(over: CIImage(color: .black).cropped(to: bounds))
        let renderer = CIContext()
        try renderer.writePNGRepresentation(of: pixels, to: source, format: .RGBA8, colorSpace: rgb)
        let context = ObjectContext()
        let image = ImageBase(imageUUID: UUID().uuidString, path: source.path, context: context)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: context)
        variant.mcVariant = MCVariant(dictionary: ["ZEXPOSURE": 0.5])
        image.variants = [variant]
        let controls = AdjustmentToolController()
        controls.currentVariant = variant
        let queue = BatchQueue()
        func export(_ name: String) throws -> [UInt8] {
            let recipe = OutputRecipe(name: name, recipe: MCRecipe(dictionary: [:]), context: context)
            recipe.format = .png
            recipe.fileNameTokens = name
            recipe.scaleType = .fixed
            let finished = expectation(description: name)
            let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: directory) { _ in
                finished.fulfill()
            }
            wait(for: [finished], timeout: 10)
            XCTAssertEqual(job.status, .completed)
            let result = try XCTUnwrap(CIImage(contentsOf: URL(fileURLWithPath: job.destinationPath)))
            XCTAssertEqual(result.extent, bounds)
            var bytes = [UInt8](repeating: 0, count: 96 * 64 * 4)
            renderer.render(result, toBitmap: &bytes, rowBytes: 96 * 4, bounds: bounds,
                            format: .RGBA8, colorSpace: rgb)
            return bytes
        }
        let commands = AppCommandCenter.shared
        let saved = commands.showExposureWarning
        let stored = UserDefaults.standard.object(forKey: "ExposureWarningsEnabled")
        defer {
            commands.showExposureWarning = saved
            UserDefaults.standard.set(stored, forKey: "ExposureWarningsEnabled")
        }
        commands.showExposureWarning = false
        let before = try export("plain")
        commands.handleToolbarAction("ExposureWarning")
        XCTAssertTrue(commands.showExposureWarning)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "ExposureWarningsEnabled"))
        let after = try export("warnings")
        XCTAssertTrue(before == after)
        XCTAssertNotEqual(before[1], before[4 * 80 + 1])
        controls.flushPendingAdjustments()
        XCTAssertFalse(variant.isModified)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
        XCTAssertEqual(variant.mcVariant?.properties.keys.sorted(), ["ZEXPOSURE"])
    }

    @MainActor
    func testPreferencesRestoreNativeKeysAndColorsAndHandleMalformedValues() throws {
        let suite = "OpenC1.Exposure.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = COPreferenceManager(defaults: defaults)
        XCTAssertEqual(preferences.exposureSettings.highlightThreshold, 250)
        XCTAssertEqual(preferences.exposureSettings.shadowThreshold, 0)
        XCTAssertFalse(preferences.exposureSettings.showShadowWarning)
        preferences.exposureSettings.highlightThreshold = 232
        preferences.exposureSettings.shadowThreshold = 17
        preferences.exposureSettings.showShadowWarning = true
        preferences.exposureSettings.highlightColor = Color(.sRGB, red: 0, green: 1, blue: 1)
        defaults.set(#"{"name":"green"}"#, forKey: "ShadowWarningColorString")
        let restored = COPreferenceManager(defaults: defaults).exposureSettings
        XCTAssertEqual(defaults.integer(forKey: "HighlightWarningLevel"), 232)
        XCTAssertEqual(restored.highlightThreshold, 232)
        XCTAssertEqual(restored.shadowThreshold, 17)
        XCTAssertTrue(restored.showShadowWarning)
        let rect = CGRect(x: 0, y: 0, width: 2, height: 2)
        let highlight = restored.renderer.applying(to: CIImage(color: .white).cropped(to: rect))
        let shadow = restored.renderer.applying(to: CIImage(color: .black).cropped(to: rect))
        XCTAssertEqual(sample(highlight, x: 0, y: 0), [0, 255, 255, 255])
        XCTAssertEqual(sample(shadow, x: 0, y: 0), [0, 255, 0, 255])
        defaults.set("bad", forKey: "HighlightWarningColorString")
        defaults.set(-100, forKey: "ShadowWarningLevel")
        let fallback = COPreferenceManager(defaults: defaults).exposureSettings
        XCTAssertEqual(fallback.shadowThreshold, 0)
        let red = fallback.renderer.applying(to: CIImage(color: .white).cropped(to: rect))
        XCTAssertEqual(sample(red, x: 0, y: 0), [255, 0, 0, 255])
    }
}
