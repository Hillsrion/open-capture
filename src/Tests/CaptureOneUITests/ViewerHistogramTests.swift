import AppCoreShared
import Combine
import CoreImage
import ImageCore
import SwiftUI
import XCTest
@testable import CaptureOneUI

final class ViewerHistogramTests: XCTestCase {
    private func makePatch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let patch = CIImage(color: CIColor(red: 0.4, green: 0.3, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48))
        try CIContext().writePNGRepresentation(of: patch, to: url, format: .RGBA8,
                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return url
    }

    func testInputStagesPreserveCropAndExposureAndDoNotIncludeTheirOwnControls() {
        var settings = IC_ProcessSettings()
        settings.geometry.cropRect = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        settings.exposure = -1
        settings.levels.levelsRGB.midtone = 2
        settings.levels.levelsR.shadow = 0.25
        settings.levels.levelsG.highlight = 0.75
        settings.levels.levelsB.targetHighlight = 0.9
        settings.gradationCurves.curveX.count = 3
        settings.isSoftProofingEnabled = true
        let rgb = HistogramSource.commonLevels.settings(from: settings)
        let channels = HistogramSource.separateLevels.settings(from: settings)
        for input in [rgb, channels] {
            XCTAssertEqual(input.geometry.cropRect, settings.geometry.cropRect)
            XCTAssertEqual(input.exposure, -1)
            XCTAssertEqual(input.levels.levelsRGB.midtone, 1)
            XCTAssertEqual(input.gradationCurves.curveX.count, ICGradationCurves().curveX.count)
            XCTAssertFalse(input.isSoftProofingEnabled)
        }
        XCTAssertEqual(rgb.levels.levelsR.shadow, 0.25)
        XCTAssertEqual(rgb.levels.levelsG.highlight, 0.75)
        XCTAssertEqual(rgb.levels.levelsB.targetHighlight, 0.9)
        XCTAssertEqual(channels.levels.levelsR.shadow, 0)
        XCTAssertEqual(channels.levels.levelsG.highlight, 1)
        XCTAssertEqual(channels.levels.levelsB.targetHighlight, 1)
        let output = HistogramSource.developed.settings(from: settings)
        XCTAssertEqual(output.levels.levelsRGB.midtone, 2)
        XCTAssertEqual(output.gradationCurves.curveX.count, 3)
        XCTAssertTrue(output.isSoftProofingEnabled)
    }

    @MainActor
    func testHiddenViewerAndLevelsSampleTheSelectedVariantWithoutEditingIt() throws {
        let url = try makePatch()
        let context = ObjectContext()
        let image = ImageBase(imageUUID: UUID().uuidString, path: url.path, context: context)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: context)
        variant.mcVariant = MCVariant(dictionary: ["ZLEVELS_MIDTONE_RGB": 2.0, "ZLEVELS_MIDTONE_R": 2.0])
        image.variants = [variant]
        let controller = AdjustmentToolController()
        controller.currentVariant = variant
        let originalChannel = controller.curvesSelectedChannel
        func read(_ model: ViewerHistogram, _ source: HistogramSource) throws -> Int {
            let ready = expectation(description: "Independent histogram")
            let token = model.$value.dropFirst().sink { _ in ready.fulfill() }
            model.scheduleRefresh(controller: controller, source: .developed)
            model.scheduleRefresh(controller: controller, source: source)
            wait(for: [ready], timeout: 8)
            token.cancel()
            return try XCTUnwrap(model.value.red.firstIndex(where: { $0 > 0 }))
        }
        let output = try read(controller.viewerHistogram, .developed)
        let rgb = try read(controller.levelsHistogram, .commonLevels)
        let red = try read(controller.levelsHistogram, .separateLevels)
        XCTAssertLessThan(red, rgb)
        XCTAssertLessThan(rgb, output)
        XCTAssertEqual(controller.currentHistogram.red.firstIndex(where: { $0 > 0 }), output)
        XCTAssertEqual(controller.curvesSelectedChannel, originalChannel)
        XCTAssertFalse(variant.isModified)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
        try FileManager.default.removeItem(at: url)
        controller.viewerHistogram.refresh(controller: controller, source: .developed)
        XCTAssertEqual(controller.currentHistogram.red.max(), 0)
        controller.currentVariant = nil
        XCTAssertEqual(controller.levelsHistogram.value.red.max(), 0)
    }

    @MainActor
    func testHostedLevelsRefreshesAfterEditUndoRedoAndChannelChange() throws {
        let url = try makePatch()
        let context = ObjectContext()
        let image = ImageBase(imageUUID: UUID().uuidString, path: url.path, context: context)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: context)
        variant.mcVariant = MCVariant(dictionary: [:])
        image.variants = [variant]
        let controller = AdjustmentToolController()
        controller.currentVariant = variant
        let model = controller.levelsHistogram
        func sampler(_ source: HistogramSource) -> some View {
            Color.clear.modifier(HistogramSampler(controller: controller, histogram: model, source: source))
        }
        let host = NSHostingView(rootView: sampler(.commonLevels))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 128, height: 128),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        defer { window.contentView = nil }
        func change(_ action: () -> Void, matching: @escaping ([Float]) -> Bool) -> [Float] {
            let ready = expectation(description: "Updated Levels input")
            let token = model.$value.dropFirst().filter { $0.red.max() == 1 && matching($0.red) }
                .first().sink { _ in ready.fulfill() }
            action()
            host.layoutSubtreeIfNeeded()
            wait(for: [ready], timeout: 5)
            token.cancel()
            return model.value.red
        }
        let base = change({ window.contentView = host }, matching: { _ in true })
        let edited = change({
            controller.levelsMidtoneR = 2
            controller.flushPendingAdjustments()
        }, matching: { $0 != base })
        let history = COUndoRedoManager.shared
        XCTAssertEqual(change({ history.undo(for: variant) }, matching: { $0 == base }), base)
        XCTAssertEqual(change({ history.redo(for: variant) }, matching: { $0 == edited }), edited)
        XCTAssertEqual(change({ host.rootView = sampler(.separateLevels) }, matching: { $0 == base }), base)
        XCTAssertEqual(controller.levelsMidtoneR, 2)
        XCTAssertEqual(controller.curvesSelectedChannel, 0)
    }

    @MainActor
    func testDevelopedExposureAndCropReachToolsWithoutAnotherAdjustment() throws {
        let controller = AdjustmentToolController()
        let display = controller.viewerHistogram
        let image = CIImage(color: CIColor(red: 0.3, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 8))
            .composited(over: CIImage(color: .green).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 8)))
        var changes = 0
        let observe = controller.objectWillChange.sink { changes += 1 }
        defer { observe.cancel() }
        func render(_ graph: CIImage) -> POHistogram {
            let ready = expectation(description: "Histogram published on main thread")
            let token = display.$value.dropFirst().sink { _ in
                XCTAssertTrue(Thread.isMainThread)
                ready.fulfill()
            }
            display.submit { graph }
            wait(for: [ready], timeout: 5)
            token.cancel()
            return controller.currentHistogram
        }
        let whole = render(image)
        let crop = image.cropped(to: CGRect(x: 0, y: 0, width: 16, height: 8))
        let cropped = render(crop)
        let developed = render(crop.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 1]))
        XCTAssertGreaterThan(whole.green[255], 0)
        XCTAssertEqual(cropped.green[255], 0)
        XCTAssertGreaterThan(try XCTUnwrap(developed.red.firstIndex(where: { $0 > 0 })),
                             try XCTUnwrap(cropped.red.firstIndex(where: { $0 > 0 })))
        XCTAssertEqual(changes, 0)
    }

    @MainActor
    func testSwitchDiscardsRunningAndQueuedGraphsAndPublishesOnlyLatest() {
        let controller = AdjustmentToolController()
        let display = controller.viewerHistogram
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Background preview")
        let finished = expectation(description: "Replacement preview")
        let rect = CGRect(x: 0, y: 0, width: 8, height: 8)
        display.submit {
            XCTAssertFalse(Thread.isMainThread)
            started.fulfill()
            _ = gate.wait(timeout: .now() + 5)
            return CIImage(color: .red).cropped(to: rect)
        }
        wait(for: [started], timeout: 5)
        display.submit { XCTFail("Obsolete graph evaluated"); return nil }
        controller.currentVariant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
        XCTAssertEqual(controller.currentHistogram.luminance.max(), 0)
        let token = display.$value.dropFirst().sink { histogram in
            XCTAssertEqual(histogram.blue[255], 1)
            XCTAssertEqual(histogram.red[255], 0)
            finished.fulfill()
        }
        display.submit { XCTFail("Intermediate slider value evaluated"); return nil }
        display.submit { CIImage(color: .blue).cropped(to: rect) }
        gate.signal()
        wait(for: [finished], timeout: 5)
        token.cancel()
        controller.currentVariant = nil
        XCTAssertEqual(controller.currentHistogram.blue.max(), 0)
    }
}
