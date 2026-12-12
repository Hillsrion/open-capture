import AppCoreShared
import Combine
import ImageCore
import SwiftUI
import XCTest
@testable import CaptureOneUI

final class BlackAndWhiteToolTests: XCTestCase {
    @MainActor
    func testWheelsPublishOnlyEditedComponentsAndIgnoreDisabledLightness() {
        let model = AdjustmentToolController()
        let panel = model.blackAndWhiteController
        XCTAssertTrue(panel === model.blackAndWhiteController)
        var hueUpdates: [Double] = [], saturationUpdates: [Double] = []
        let hue = model.$bwSplitToneHighlightHue.dropFirst().sink { hueUpdates.append($0) }
        let saturation = model.$bwSplitToneHighlightSaturation.dropFirst().sink { saturationUpdates.append($0) }
        var changes = 0
        let observation = panel.objectWillChange.sink { changes += 1 }
        defer { hue.cancel(); saturation.cancel(); observation.cancel() }

        model.bwSplitToneHighlightHue = 28
        XCTAssertEqual(panel.highlightValue, ColorBalanceValue(hue: 28))
        panel.highlightValue = ColorBalanceValue(hue: 32, saturation: 22)
        panel.highlightValue = ColorBalanceValue(hue: 32, saturation: 22, brightness: 70)
        XCTAssertEqual(hueUpdates, [28, 32])
        XCTAssertEqual(saturationUpdates, [22])
        XCTAssertEqual(panel.highlightValue.brightness, 0)
        XCTAssertEqual(changes, 3)

        panel.shadowValue.hue = 198
        model.bwSplitToneShadowSaturation = 31
        XCTAssertEqual(panel.shadowValue, ColorBalanceValue(hue: 198, saturation: 31))
        XCTAssertEqual(model.bwSplitToneShadowHue, 198)
        model.bwRed = 27
        panel.resetToDefaults()
        XCTAssertEqual(panel.highlightValue, .neutral)
        XCTAssertEqual(panel.shadowValue, .neutral)
        XCTAssertEqual(model.bwRed, 0)
        let count = changes
        panel.resetToDefaults()
        XCTAssertEqual(changes, count)
    }

    @MainActor
    func testMountedPanelTracksHistoryAndVariantSwitchWithoutWritingDuringRefresh() {
        let context = ObjectContext()
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/tones.raw", context: context)
        let first = VariantBase(variantUUID: UUID().uuidString, image: image, context: context)
        let other = VariantBase(variantUUID: UUID().uuidString, image: image, context: context)
        first.mcVariant = MCVariant(dictionary: ["ZBW_ENABLED": true, "ZBW_ST_HL_HUE": 15.0])
        other.mcVariant = MCVariant(dictionary: ["ZBW_ENABLED": true, "ZBW_ST_SH_HUE": 220.0])
        image.variants = [first, other]
        let model = AdjustmentToolController()
        let panel = model.blackAndWhiteController
        let host = NSHostingView(rootView: BlackAndWhiteToolView(controller: panel))
        host.frame = NSRect(x: 0, y: 0, width: 340, height: 600)
        model.bind(to: first)
        host.layoutSubtreeIfNeeded()
        let history = COUndoRedoManager.shared
        XCTAssertFalse(history.stack(for: first).canUndo)
        XCTAssertEqual(panel.highlightValue.hue, 15)
        panel.highlightValue = ColorBalanceValue(hue: 50, saturation: 12)
        panel.shadowValue = ColorBalanceValue(hue: 192, saturation: 33)
        model.flushPendingAdjustments()
        let settings = VariantProcessSettingsBuilder.makeSettings(for: first).blackAndWhite
        XCTAssertEqual(settings.splitToneHighlightHue, 50)
        XCTAssertEqual(settings.splitToneHighlightSaturation, 12)
        XCTAssertEqual(settings.splitToneShadowHue, 192)
        XCTAssertEqual(settings.splitToneShadowSaturation, 33)
        history.undo(for: first)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(panel.highlightValue, ColorBalanceValue(hue: 15))
        XCTAssertEqual(panel.shadowValue, .neutral)
        history.redo(for: first)
        XCTAssertEqual(panel.highlightValue, ColorBalanceValue(hue: 50, saturation: 12))
        XCTAssertEqual(panel.shadowValue, ColorBalanceValue(hue: 192, saturation: 33))
        model.bind(to: other)
        host.layoutSubtreeIfNeeded()
        model.flushPendingAdjustments()
        XCTAssertEqual(panel.highlightValue, .neutral)
        XCTAssertEqual(panel.shadowValue, ColorBalanceValue(hue: 220))
        XCTAssertFalse(history.stack(for: other).canUndo)
        XCTAssertFalse(other.isModified)
        model.bind(to: first)
        XCTAssertEqual(panel.highlightValue.hue, 50)
        XCTAssertEqual(panel.shadowValue.saturation, 33)
    }

    @MainActor
    func testClosingPanelReleasesTheAdapter() {
        let model = AdjustmentToolController()
        weak var previous: COBlackAndWhiteToolController?
        autoreleasepool {
            let panel = model.blackAndWhiteController
            previous = panel
            panel.shadowValue.hue = 230
        }
        XCTAssertNil(previous)
        XCTAssertEqual(model.blackAndWhiteController.shadowValue.hue, 230)
    }
}
