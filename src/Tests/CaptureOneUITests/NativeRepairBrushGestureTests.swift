import AppCoreShared
import ImageCore
import XCTest
@testable import CaptureOneUI

final class NativeRepairBrushGestureTests: XCTestCase {
    func testManualGestureCommitsOnReleaseWithNativeRoundingShiftAndSizePressure() throws {
        let (variant, layer, original, projection, viewport) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        var settings = BrushSettings()
        settings.size = 3; settings.opacity = 85; settings.flow = 60; settings.penPressureEnabled = true
        let transaction = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let start = CGPoint(x: 0.2, y: 1.4), source = NativeCoverArrow.Point(x: 2, y: 1)
        let gesture = try XCTUnwrap(NativeRepairBrushGesture(transaction: transaction, projection: projection,
            generation: 7, viewport: viewport, seed: 21, target: .manual(source: source, rawType: 2),
            start: start, time: 100,
            settings: settings, tabletPressure: 0.25))
        XCTAssertTrue(gesture.append(at: CGPoint(x: 2.7, y: 0.1), time: 100.012, settings: settings,
                                     tabletPressure: 0.5, lockAxis: true))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)

        // The first pressure only changes size, clamped by the engine to 1.
        // Shift fixes the second sample's Y to the start, not to the raw edge.
        let samples: [NativeCoverBrushStroke.Sample] = [
            .init(x: 0, y: 1, time: 0, size: 0.75, hardness: 50, opacity: 85, flow: 60),
            .init(x: 2, y: 1, time: 12, size: 1.5, hardness: 50, opacity: 85, flow: 60)
        ]
        let expected = try NativeCoverBrushStroke.applying(samples, to: original.raster, seed: 21)
        XCTAssertNotEqual(expected, original.raster)
        XCTAssertTrue(try gesture.finish())
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(installed.raster, expected)
        let arrows = try XCTUnwrap(installed.coverMetadata?.arrows)
        XCTAssertEqual(arrows.count, 1)
        XCTAssertEqual(arrows[0].rawType, 2)
        XCTAssertEqual(arrows[0].sourceXBits, source.xBits)
        XCTAssertEqual(arrows[0].sourceYBits, source.yBits)
        XCTAssertEqual(arrows[0].destinationXBits, gesture.destination.xBits)
        XCTAssertEqual(arrows[0].destinationYBits, gesture.destination.yBits)
        XCTAssertFalse(try gesture.finish())
        history.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
        history.redo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, installed)
    }

    func testNoOpAndInvalidatedGestureLeaveNoArrowOrHistory() throws {
        let (variant, layer, original, projection, viewport) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        func makeGesture(opacity: Float) throws -> NativeRepairBrushGesture {
            var settings = BrushSettings()
            settings.opacity = opacity
            let transaction = try NativeCoverArrowTransaction(variant: variant, layer: layer)
            return try XCTUnwrap(NativeRepairBrushGesture(transaction: transaction, projection: projection,
                generation: 7, viewport: viewport, seed: 21, target: .manual(source: .init(x: 2, y: 1), rawType: 2),
                start: CGPoint(x: 1, y: 1), time: 0, settings: settings, tabletPressure: nil))
        }
        XCTAssertTrue(try makeGesture(opacity: 0).finish())
        let stale = try makeGesture(opacity: 100)
        XCTAssertFalse(stale.retainContext(generation: 8, viewport: viewport, asset: original))
        XCTAssertFalse(try stale.finish())
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
    }

    func testSelectedArrowExtendsCoverageWithoutChangingItsVectorOrOpeningAnotherArrow() throws {
        let (variant, layer, initial, projection, viewport) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        let arrows = [Float(1), 2].map {
            NativeCoverArrow(rawType: 2, sourceXBits: $0.bitPattern, sourceYBits: Float(1).bitPattern,
                             destinationXBits: 0, destinationYBits: 0, options: 0x10)
        }
        let before = try NativeMaskAsset(archive: initial.archive.settingCoverArrows(arrows, for: initial.id),
                                         id: initial.id)
        layer.setNativeMaskAsset(before)
        history.clearHistory(for: variant)
        let edit = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        XCTAssertThrowsError(try edit.extendStroke(samples: [], seed: 21, index: 2))
        XCTAssertNil(NativeRepairBrushGesture(transaction: edit, projection: projection,
            generation: 7, viewport: viewport, seed: 21, target: .selected(index: 2),
            start: CGPoint(x: 1, y: 1), time: 0, settings: BrushSettings(), tabletPressure: nil))
        let gesture = try XCTUnwrap(NativeRepairBrushGesture(transaction: edit, projection: projection,
            generation: 7, viewport: viewport, seed: 21, target: .selected(index: 1),
            start: CGPoint(x: 1, y: 1), time: 0, settings: BrushSettings(), tabletPressure: nil))
        XCTAssertNil(gesture.manualSource)
        XCTAssertTrue(try gesture.finish())
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(installed.raster, before.raster)
        XCTAssertEqual(installed.coverMetadata?.arrows, arrows)
        XCTAssertEqual(gesture.selection(in: installed), 1)
        history.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, before)
        XCTAssertFalse(history.canUndo)
    }

    func testEraseGestureSubtractsCoverageWithoutChangingArrowsOrSelection() throws {
        let (variant, layer, original, projection, viewport) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        var settings = BrushSettings()
        settings.size = 3; settings.opacity = 85; settings.flow = 60
        let source = NativeCoverArrow.Point(x: 2, y: 1), start = CGPoint(x: 0.2, y: 1.4)
        let draw = try XCTUnwrap(NativeRepairBrushGesture(
            transaction: try NativeCoverArrowTransaction(variant: variant, layer: layer),
            projection: projection, generation: 7, viewport: viewport, seed: 21,
            target: .manual(source: source, rawType: 2), start: start, time: 100,
            settings: settings, tabletPressure: nil))
        XCTAssertTrue(try draw.finish())
        let drawn = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertEqual(try XCTUnwrap(drawn.coverMetadata?.arrows).count, 1)
        XCTAssertNotEqual(drawn.raster, original.raster)

        let erase = try XCTUnwrap(NativeRepairBrushGesture(
            transaction: try NativeCoverArrowTransaction(variant: variant, layer: layer),
            projection: projection, generation: 7, viewport: viewport, seed: 22,
            target: .erasing, start: start, time: 100, settings: settings, tabletPressure: nil))
        XCTAssertNil(erase.manualSource)
        XCTAssertTrue(try erase.finish())
        let erased = try XCTUnwrap(layer.nativeMaskAsset)
        // One sample deposits one dab with the sample's brush.
        let dab = NativeCoverBrushDab(x: 0, y: 1, size: 3, hardness: 50, opacity: 85, flow: 60)
        let expected = try dab.erasing(from: drawn.raster, seed: 22)
        XCTAssertEqual(erased.raster, expected)
        XCTAssertNotEqual(erased.raster, drawn.raster)
        XCTAssertEqual(try erased.coverMetadata?.arrows, try drawn.coverMetadata?.arrows)
        XCTAssertNil(erase.selection(in: erased))
        XCTAssertFalse(try erase.finish())
        history.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, drawn)
        history.redo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, erased)
    }

    func testCursorToolRoutingMatchesDecodedViewerSurface() {
        // The repair Cover owns the Heal/Clone authoring presses and the erase
        // cursor tool; DrawMask on a repair layer is not one of the decoded
        // surfaces (its mode-2 draw is not ported).
        XCTAssertTrue(NativeRepairBrushToolRouting.ownsCover(toolID: "Heal", layerType: .heal, coverType: 2))
        XCTAssertTrue(NativeRepairBrushToolRouting.ownsCover(toolID: "Clone", layerType: .clone, coverType: 1))
        XCTAssertTrue(NativeRepairBrushToolRouting.ownsCover(toolID: "EraseMask", layerType: .heal, coverType: 2))
        XCTAssertTrue(NativeRepairBrushToolRouting.ownsCover(toolID: "EraseMask", layerType: .clone, coverType: 1))
        XCTAssertFalse(NativeRepairBrushToolRouting.ownsCover(toolID: "EraseMask", layerType: .heal, coverType: 1))
        XCTAssertFalse(NativeRepairBrushToolRouting.ownsCover(toolID: "Heal", layerType: .clone, coverType: 2))
        XCTAssertFalse(NativeRepairBrushToolRouting.ownsCover(toolID: "DrawMask", layerType: .heal, coverType: 2))

        // Only the erase cursor tool routes to .erasing; the authoring tools
        // keep the manual-source and selected-arrow targets.
        if case .erasing = NativeRepairBrushToolRouting.eraseTarget(toolID: "EraseMask") {} else {
            XCTFail("the erase cursor tool must route to .erasing")
        }
        XCTAssertNil(NativeRepairBrushToolRouting.eraseTarget(toolID: "Heal"))
        XCTAssertNil(NativeRepairBrushToolRouting.eraseTarget(toolID: "Clone"))
        XCTAssertNil(NativeRepairBrushToolRouting.eraseTarget(toolID: "DrawMask"))
    }

    func testAirbrushSettingRoutesTheDecodedRateIntoEraseStrokes() throws {
        // -[VariantBrushLayer drawParametersWithCursor:] (0x101284328..358):
        // the rate word is 100 when the Airbrush Build-up Effect checkbox is
        // on, else 0 - a fixed dab period, not a slider.
        XCTAssertEqual(BrushSettings().nativeAirbrushRate, 0)
        var airbrush = BrushSettings()
        airbrush.airbrushEnabled = true
        airbrush.size = 3; airbrush.opacity = 85; airbrush.flow = 60
        XCTAssertEqual(airbrush.nativeAirbrushRate, 100)

        let (variant, layer, original, projection, viewport) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        var plain = BrushSettings()
        plain.size = 3; plain.opacity = 85; plain.flow = 60
        let start = CGPoint(x: 0.2, y: 1.4), source = NativeCoverArrow.Point(x: 2, y: 1)
        let draw = try XCTUnwrap(NativeRepairBrushGesture(
            transaction: try NativeCoverArrowTransaction(variant: variant, layer: layer),
            projection: projection, generation: 7, viewport: viewport, seed: 21,
            target: .manual(source: source, rawType: 2), start: start, time: 100,
            settings: plain, tabletPressure: nil))
        XCTAssertTrue(try draw.finish())
        let drawn = try XCTUnwrap(layer.nativeMaskAsset)

        // A stationary hold with advancing timestamps. The same seed for both
        // erases isolates the rate: the movement-only law deposits just the
        // press dab, the 100-tick clock deposits one dab per held period.
        func heldErase(_ settings: BrushSettings) throws -> NativeMaskAsset {
            // The undo restores the layer stack, so the target is whatever
            // layer object is active now, not the fixture's instance.
            let current = try XCTUnwrap(variant.activeLayer)
            let erase = try XCTUnwrap(NativeRepairBrushGesture(
                transaction: try NativeCoverArrowTransaction(variant: variant, layer: current),
                projection: projection, generation: 7, viewport: viewport, seed: 22,
                target: .erasing, start: start, time: 1, settings: settings, tabletPressure: nil))
            for tick in 1...6 { XCTAssertTrue(erase.append(at: start, time: 1 + Double(tick) * 0.1, settings: settings,
                                                          tabletPressure: nil, lockAxis: false)) }
            XCTAssertTrue(try erase.finish())
            return try XCTUnwrap(current.nativeMaskAsset)
        }
        let plainErase = try heldErase(plain)
        history.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, drawn)
        let airbrushErase = try heldErase(airbrush)
        XCTAssertNotEqual(plainErase.raster, drawn.raster)
        XCTAssertNotEqual(airbrushErase.raster, drawn.raster)
        XCTAssertNotEqual(airbrushErase.raster, plainErase.raster)
    }

    func testHoldFeedEmitsOnlyAfterTheDecodedMaxWaitingWindow() throws {
        // COMouseEventGeneratorWithCursorTool: (0x10128436c) hands the
        // Viewer a generator with maxWaitingTime 0.033 s (the f64 at
        // 0x101638b10): a hold sample is due only after an idle window,
        // a real sample resets it, and the feed dies with the gesture.
        let (variant, layer, original, projection, viewport) = try fixture()
        defer { COUndoRedoManager.shared.clearHistory(for: variant) }
        var airbrush = BrushSettings()
        airbrush.airbrushEnabled = true
        airbrush.size = 3
        var plain = BrushSettings()
        plain.size = 3
        let start = CGPoint(x: 0.2, y: 1.4), source = NativeCoverArrow.Point(x: 2, y: 1)

        let erase = try XCTUnwrap(NativeRepairBrushGesture(
            transaction: try NativeCoverArrowTransaction(variant: variant, layer: layer),
            projection: projection, generation: 7, viewport: viewport, seed: 22,
            target: .erasing, start: start, time: 10, settings: airbrush, tabletPressure: nil))
        XCTAssertFalse(erase.holdSampleIsDue(now: 10.01))
        XCTAssertTrue(erase.holdSampleIsDue(now: 10.05))
        XCTAssertTrue(erase.appendHoldSample(now: 10.05, settings: airbrush))
        XCTAssertFalse(erase.holdSampleIsDue(now: 10.06))
        XCTAssertTrue(erase.holdSampleIsDue(now: 10.1))
        // The feed's samples land at the last location with the press time
        // advancing, so the clock law sees a stationary hold.
        XCTAssertEqual(erase.lastLocation, start)
        XCTAssertTrue(try erase.finish())
        XCTAssertFalse(erase.holdSampleIsDue(now: 10.5))
        XCTAssertFalse(erase.appendHoldSample(now: 10.5, settings: airbrush))

        // Without the airbrush rate the feed never emits.
        let plainGesture = try XCTUnwrap(NativeRepairBrushGesture(
            transaction: try NativeCoverArrowTransaction(variant: variant, layer: layer),
            projection: projection, generation: 7, viewport: viewport, seed: 22,
            target: .manual(source: source, rawType: 2), start: start, time: 10,
            settings: plain, tabletPressure: nil))
        XCTAssertFalse(plainGesture.holdSampleIsDue(now: 10.1))
        XCTAssertFalse(plainGesture.appendHoldSample(now: 10.1, settings: plain))
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, original)
    }

    func testAutoGestureCommitsCoverageWithTheResolvedArrowOptions() throws {
        // Mode 101's resolution (NATIVE_HEAL_AUTO_SOURCE_NOTES): the golden's
        // refit arrow keeps options 0x08 where an explicit placement keeps
        // 0x10, with the auto-computed source and the stroke's destination.
        // The release resolves the deferred stroke (the native's EndPath
        // flow): the resolver runs on the committed samples and the commit
        // publishes the RESOLVED source and destination - not the press
        // point.
        let (variant, layer, original, projection, viewport) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        var settings = BrushSettings()
        settings.size = 3; settings.opacity = 85; settings.flow = 60
        let start = CGPoint(x: 0.2, y: 1.4), source = NativeCoverArrow.Point(x: 2, y: 0)
        let resolvedDestination = NativeCoverArrow.Point(x: 7, y: 9)
        let gesture = try XCTUnwrap(NativeRepairBrushGesture(
            transaction: try NativeCoverArrowTransaction(variant: variant, layer: layer),
            projection: projection, generation: 7, viewport: viewport, seed: 21,
            target: .auto(resolver: { samples, rate in
                XCTAssertFalse(samples.isEmpty)
                XCTAssertGreaterThanOrEqual(rate, 0)
                return (source: source, destination: resolvedDestination)
            }), start: start, time: 100,
            settings: settings, tabletPressure: nil))
        XCTAssertTrue(try gesture.finish())
        let installed = try XCTUnwrap(layer.nativeMaskAsset)
        XCTAssertNotEqual(installed.raster, original.raster)
        let arrows = try XCTUnwrap(installed.coverMetadata?.arrows)
        XCTAssertEqual(arrows.count, 1)
        XCTAssertEqual(arrows[0].rawType, 2)
        XCTAssertEqual(arrows[0].sourceXBits, source.xBits)
        XCTAssertEqual(arrows[0].sourceYBits, source.yBits)
        XCTAssertEqual(arrows[0].destinationXBits, resolvedDestination.xBits)
        XCTAssertEqual(arrows[0].destinationYBits, resolvedDestination.yBits)
        XCTAssertNotEqual(arrows[0].destinationXBits, gesture.destination.xBits,
                          "the commit must use the resolver's destination, not the press point")
        // The resolved Vec keeps the golden's options 0x08.
        XCTAssertEqual(arrows[0].options, 0x08)
        XCTAssertTrue(installed.nativeRepair?.isRenderable == true)
        XCTAssertEqual(gesture.selection(in: installed), 0)
        history.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
    }

    func testAutoPickInputsUseTheSelectedFootprintAndExcludeItsBox() throws {
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 100, rawHeight: 100))
        // Two arrows: the selected (index 1) at destination (50, 60) with a
        // 20x12 zone box; the other at (10, 10) with its own box.
        let arrows = [
            NativeCoverArrow(rawType: 2, sourceXBits: Float(5).bitPattern, sourceYBits: Float(5).bitPattern,
                             destinationXBits: Float(10).bitPattern, destinationYBits: Float(10).bitPattern),
            NativeCoverArrow(rawType: 2, sourceXBits: Float(20).bitPattern, sourceYBits: Float(10).bitPattern,
                             destinationXBits: Float(50).bitPattern, destinationYBits: Float(60).bitPattern)
        ]
        let boxes: [SIMD4<Int32>] = [SIMD4(4, 16, 4, 16), SIMD4(40, 60, 54, 66)]
        let inputs = try XCTUnwrap(NativeRepairAutoPickInputs.rePick(arrowIndex: 1, arrows: arrows,
                                                                     zoneBoxes: boxes,
                                                                     rawSize: CGSize(width: 100, height: 100),
                                                                     geometry: geometry))
        XCTAssertEqual(inputs.target.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(inputs.target.y, 0.6, accuracy: 1e-6)
        // The re-pick window: the arrow's own box extent (20 wide) as the
        // neutral full-falloff brush radius.
        XCTAssertEqual(inputs.brushRadius, 0.1, accuracy: 1e-6)
        // Only the OTHER arrow enters as existing, with its own box.
        XCTAssertEqual(inputs.existingArrows.count, 1)
        XCTAssertEqual(inputs.existingArrows[0].source.x, 0.05, accuracy: 1e-6)
        XCTAssertEqual(inputs.existingArrows[0].source.y, 0.05, accuracy: 1e-6)
        XCTAssertEqual(inputs.existingArrows[0].destination.x, 0.1, accuracy: 1e-6)
        XCTAssertEqual(inputs.existingArrows[0].destination.y, 0.1, accuracy: 1e-6)
        XCTAssertEqual(inputs.rawZoneBoxes, [SIMD4(4, 16, 4, 16)])
        XCTAssertEqual(inputs.rawSize, CGSize(width: 100, height: 100))
        XCTAssertNil(NativeRepairAutoPickInputs.rePick(arrowIndex: 2, arrows: arrows, zoneBoxes: boxes,
                                                       rawSize: CGSize(width: 100, height: 100),
                                                       geometry: geometry))
    }

    private func fixture() throws -> (VariantBase, LayerBase, NativeMaskAsset, NativeRepairViewportProjection,
                                      GradientMaskViewportState) {
        let bytes = try XCTUnwrap(Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbyAiAANIZHIAIv8Y" +
            "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTEx" +
            "MTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
            "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAIA//4K////BUNvdmVyACIA////A0hkcgAi/wwCAAAA" +
            "AgAAAAAAAAD+Ff4j/kNJ/kN8//8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA" +
            "/gj+N/5FbQ=="))
        let id = try XCTUnwrap(UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
        let archive = try NativeMaskArchive(data: bytes).clearingCoverDrawing(for: id)
        let asset = try NativeMaskAsset(archive: archive, id: id)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: nil)
        let layer = LayerBase(uuid: UUID().uuidString, name: "Heal", type: .heal, context: nil)
        layer.setNativeMaskAsset(asset)
        variant.layers.append(layer)
        variant.activeLayerIndex = 1
        COUndoRedoManager.shared.clearHistory(for: variant)
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 3, rawHeight: 2))
        let viewport = GradientMaskViewportState(settings: IC_ProcessSettings(), sourceSize: geometry.rawSize,
            viewerSize: geometry.canvasSize, zoom: 1, viewport: CGRect(x: 0, y: 0, width: 1, height: 1))
        let projection = try XCTUnwrap(NativeRepairViewportProjection(geometry: geometry,
            cropPixelRect: CGRect(origin: .zero, size: geometry.canvasSize), viewerSize: viewport.viewerSize,
            zoomLevel: viewport.zoom, viewportRect: viewport.viewport))
        return (variant, layer, asset, projection, viewport)
    }
}
