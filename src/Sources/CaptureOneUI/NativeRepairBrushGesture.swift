import AppCoreShared
import CoreGraphics
import Foundation
import ImageCore

/// The Viewer's cursor-tool surface that picks between drawing and erasing on
/// a repair layer, decoded from the original binary: `-[VariantBrushLayer
/// brushModeForCursorTool:]` (0x101284038) maps the active cursor tool to the
/// IC brush mode — tool 29 (Draw Mask) -> (autoMask ? 2 : 0), tool 31 (Erase
/// Mask) -> (autoMask ? 3 : 1), tool 45 (Heal) -> 101 + source/selection,
/// tool 46 (Clone) -> 103, tool 51 -> 1, others -> 0. The erase is the odd
/// (erasing) mode selected BY THE TOOL, and the autoMaskValue flag swaps the
/// paint family, not the polarity. A repair layer has no brush subclass of
/// its own, so it reuses the VariantBrushLayer mapping, and at ImageCore
/// every odd mode erases the Cover identically (NATIVE_REPAIR_ERASE_NOTES).
/// The erase cursor tool therefore routes a press to `.erasing`, never to
/// the arrow targets.
enum NativeRepairBrushToolRouting {
    static let eraseToolID = "EraseMask"

    /// The cursor tools whose presses a repair Cover owns: Heal and Clone
    /// author strokes (the Add flow), Erase Mask subtracts coverage.
    static func ownsCover(toolID: String, layerType: LayerBase.LayerType, coverType: UInt32) -> Bool {
        switch (toolID, layerType, coverType) {
        case ("Clone", .clone, 1), ("Heal", .heal, 2),
             ("EraseMask", .clone, 1), ("EraseMask", .heal, 2):
            return true
        default:
            return false
        }
    }

    /// `.erasing` for the erase cursor tool, nil otherwise. An erasing press
    /// never places, extends or drags an arrow — the odd modes keep the Vecs
    /// and the ownership map untouched — so it takes precedence over the
    /// manual-source and selected-arrow targets and leaves a pending manual
    /// source unconsumed.
    static func eraseTarget(toolID: String) -> NativeRepairBrushGesture.Target? {
        toolID == eraseToolID ? .erasing : nil
    }
}

/// The analysis inputs for re-picking a selected repair arrow's source
/// ("Auto-Pick Source"): the target is the arrow's destination in the
/// analysis image's normalized space, the other arrows enter as their
/// normalized source/destination pairs with their stored zone boxes as
/// the sealed rects, and the re-pick window is the arrow's OWN recorded
/// footprint - its zone box, rebuilt as the neutral full-falloff brush
/// whose stamp regenerates that extent. The original's exact re-pick
/// window is not decoded; the arrow's own coverage is the choice that
/// needs no tool state.
struct NativeRepairAutoPickInputs {
    let target: CGPoint
    let brushRadius: CGFloat
    let existingArrows: [(source: CGPoint, destination: CGPoint)]
    let rawZoneBoxes: [SIMD4<Int32>]
    let rawSize: CGSize

    static func rePick(arrowIndex: Int, arrows: [NativeCoverArrow], zoneBoxes: [SIMD4<Int32>],
                      rawSize: CGSize, geometry: NativeRawCanvasGeometry) -> Self? {
        guard arrows.indices.contains(arrowIndex), arrowIndex < zoneBoxes.count,
              rawSize.width > 0, rawSize.height > 0 else { return nil }
        let arrow = arrows[arrowIndex]
        guard let target = geometry.normalizedImagePoint(
                  fromRawPixel: NativeCoverArrow.Point(x: arrow.destinationX, y: arrow.destinationY)) else { return nil }
        var existing: [(source: CGPoint, destination: CGPoint)] = []
        var boxes: [SIMD4<Int32>] = []
        for (ordinal, other) in arrows.enumerated() where ordinal != arrowIndex {
            guard ordinal < zoneBoxes.count,
                  let source = geometry.normalizedImagePoint(
                      fromRawPixel: NativeCoverArrow.Point(x: other.sourceX, y: other.sourceY)),
                  let destination = geometry.normalizedImagePoint(
                      fromRawPixel: NativeCoverArrow.Point(x: other.destinationX, y: other.destinationY))
            else { continue }
            existing.append((source, destination))
            boxes.append(zoneBoxes[ordinal])
        }
        // The neutral full-falloff stamp (hardness 100) regenerates the box
        // extent exactly: falloff 100 makes the outer extent the brush size.
        let box = zoneBoxes[arrowIndex]
        let extent = max(box[1] - box[0], box[3] - box[2])
        guard extent > 0 else { return nil }
        let longestEdge = max(rawSize.width, rawSize.height)
        return Self(target: target, brushRadius: CGFloat(extent) / 2 / longestEdge,
                    existingArrows: existing, rawZoneBoxes: boxes, rawSize: rawSize)
    }
}

/// One non-airbrush repair gesture. Only final publication edits the
/// owned Cover; pending brush samples never enter layer or history state.
final class NativeRepairBrushGesture {
    enum Target {
        case manual(source: NativeCoverArrow.Point, rawType: UInt32)
        /// Mode 101, the Heal default without a source or selection: the
        /// press starts the deferred stroke and the RELEASE resolves it -
        /// the native's EndPath flow (the `heal-auto-multi-dab-dng` probe:
        /// the search sees the FULL path, and the auto Vec's destination
        /// is the stroke box's center). The resolver, built at the press
        /// with the analysis context, runs the decoded search on the
        /// committed samples and returns the auto Vec's source and
        /// destination in raw pixels.
        case auto(resolver: AutoSourceResolver)
        case selected(index: Int)
        /// The odd brush modes (1, 3, 5, 7): subtract from the Gray8
        /// drawing and drop the fitted gains; Vecs and the ownership
        /// map stay untouched, so the arrow selection cannot change.
        case erasing
    }

    typealias AutoSourceResolver = ([NativeCoverBrushStroke.Sample], Int32) ->
        (source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point)?

    private let transaction: NativeCoverArrowTransaction
    private let projection: NativeRepairViewportProjection
    private let generation: UInt64
    private let viewport: GradientMaskViewportState
    private let seed: UInt32
    private let target: Target
    /// The airbrush dab period from the stroke's brush settings
    /// (BrushSettings.nativeAirbrushRate): 100 with the Airbrush Build-up
    /// Effect checkbox on, else the movement-only spacing law.
    private let rate: Int32
    private let start: CGPoint
    private let firstTick: Double
    private var samples: [NativeCoverBrushStroke.Sample] = []
    private var isActive = true
    private enum Axis { case horizontal, vertical }
    private var axis: Axis?
    /// The last effective sample position (axis-clamped), where a synthetic
    /// hold sample re-samples.
    private(set) var lastLocation: CGPoint
    /// The wall-clock time of the last accepted sample, for the hold feed's
    /// idle gap.
    private var lastSampleWall: TimeInterval
    /// The press event's pen pressure. The original's synthetic events clone
    /// the triggering event (COMouseEventGenerator stores it at +0x8), so a
    /// hold sample carries the press pressure, not a neutral one.
    private let pressTabletPressure: Float?

    /// The synthetic drag-event feed's idle window: maxWaitingTime 0.033 s
    /// (the f64 at 0x101638b10, passed to
    /// +[COMouseEventGenerator mouseEventGeneratorWithEvent:mask:
    /// maxWaitingTime:] 0x10147b3e0 by
    /// -[VariantBrushLayer COMouseEventGeneratorWithCursorTool:event:]
    /// 0x10128436c). A hold sample is due when no sample arrived within it.
    static let airbrushHoldMaxWaitingTime: TimeInterval = 0.033

    let destination: NativeCoverArrow.Point
    var asset: NativeMaskAsset { transaction.source }
    var manualSource: NativeCoverArrow.Point? {
        if case let .manual(source, _) = target { return source }
        return nil
    }

    init?(transaction: NativeCoverArrowTransaction, projection: NativeRepairViewportProjection,
          generation: UInt64, viewport: GradientMaskViewportState, seed: UInt32, target: Target,
          start: CGPoint, time: TimeInterval,
          settings: BrushSettings, tabletPressure: Float?) {
        guard let destination = projection.rawPoint(fromViewerPoint: start),
              projection.matchesRasterGrid(transaction.source.raster),
              projection.containsImagePoint(start), projection.containsRawPixel(destination),
              time.isFinite else { return nil }
        switch target {
        case let .manual(source, _):
            guard projection.containsRawPixel(source) else { return nil }
        case .auto:
            break
        case let .selected(index):
            guard transaction.source.coverMetadata?.arrows.indices.contains(index) == true else { return nil }
        case .erasing:
            break
        }
        self.transaction = transaction; self.projection = projection
        self.generation = generation; self.viewport = viewport
        self.seed = seed; self.target = target
        self.rate = settings.nativeAirbrushRate
        self.destination = destination
        self.start = start
        firstTick = (time * 1000).rounded(.towardZero)
        lastLocation = start
        lastSampleWall = time
        pressTabletPressure = tabletPressure
        guard append(at: start, time: time, settings: settings, tabletPressure: tabletPressure,
                     lockAxis: false) else { return nil }
    }

    func retainContext(generation: UInt64, viewport: GradientMaskViewportState, asset: NativeMaskAsset) -> Bool {
        guard isActive, self.generation == generation, self.viewport == viewport, self.asset == asset else {
            cancel()
            return false
        }
        return true
    }

    @discardableResult
    func append(at point: CGPoint, time: TimeInterval, settings: BrushSettings, tabletPressure: Float?,
                lockAxis: Bool) -> Bool {
        guard isActive, point.x.isFinite, point.y.isFinite, samples.count < 65_536 else {
            cancel()
            return false
        }
        var viewPoint = point
        if lockAxis {
            // 0x100f6b7dc..830: choose the first Shift direction from
            // the mouse-down point, with horizontal winning a tie.
            if axis == nil {
                axis = abs(Float(point.x - start.x)) >= abs(Float(point.y - start.y)) ? .horizontal : .vertical
            }
            if axis == .horizontal { viewPoint.y = start.y } else { viewPoint.x = start.x }
        }
        let elapsed = (time * 1000).rounded(.towardZero) - firstTick
        guard let timestamp = Int32(exactly: elapsed),
              let raw = projection.rawPoint(fromViewerPoint: viewPoint),
              let x = Int32(exactly: raw.x.rounded(.towardZero)),
              let y = Int32(exactly: raw.y.rounded(.towardZero)) else {
            cancel()
            return false
        }
        // The original multiplies only the size field for a tablet-point
        // event when pen pressure is enabled (0x100f6b100..124, 0x100f6b860..880).
        let size = settings.size * (settings.penPressureEnabled ? (tabletPressure ?? 1) : 1)
        samples.append(.init(x: x, y: y, time: timestamp, size: size, hardness: settings.hardness,
                             opacity: settings.opacity, flow: settings.flow))
        lastLocation = viewPoint
        lastSampleWall = time
        return true
    }

    /// True when the hold feed should emit: the stroke is active, the
    /// airbrush rate is on, and no sample arrived within the idle window.
    func holdSampleIsDue(now: TimeInterval) -> Bool {
        isActive && rate > 0 && now.isFinite
            && now - lastSampleWall >= Self.airbrushHoldMaxWaitingTime
    }

    /// The synthetic drag-event feed (COMouseEventGeneratorWithCursorTool:,
    /// 0x10128436c): with the airbrush on, the Viewer polls this on the
    /// main runloop; an idle window without samples re-samples at the last
    /// location with the press pressure, so a stationary hold keeps the
    /// stroke timestamps advancing for the dab clock.
    @discardableResult
    func appendHoldSample(now: TimeInterval, settings: BrushSettings) -> Bool {
        guard holdSampleIsDue(now: now) else { return false }
        return append(at: lastLocation, time: now, settings: settings,
                      tabletPressure: pressTabletPressure, lockAxis: false)
    }

    /// Mouse-up stops sampling (0x100f6b7); it is not another dab.
    /// The committed stroke's EndPath advances the process-wide
    /// drawing revision (RetouchEngine's shared counter - the native
    /// fetch-adds it in EndPathAuto) so the next stroke's BeginPath
    /// captures a fresh dither seed.
    func finish() throws -> Bool {
        guard isActive else { return false }
        isActive = false
        defer { samples.removeAll() }
        let committed: Bool
        switch target {
        case let .manual(source, rawType):
            committed = try transaction.commitStroke(samples: samples, seed: seed, rawType: rawType, rate: rate,
                                                 sourcePoint: source, destinationPoint: destination)
        case let .auto(resolver):
            // The release resolves the deferred stroke: the search runs on
            // the FULL path (the native's EndPath flow), and the commit
            // publishes the coverage plus the auto-resolved Vec (options
            // 0x08) with the box-center destination as one item.
            guard let resolved = resolver(samples, rate) else { return false }
            committed = try transaction.commitAutoStroke(samples: samples, seed: seed, rate: rate,
                                                    sourcePoint: resolved.source,
                                                    destinationPoint: resolved.destination)
        case let .selected(index):
            committed = try transaction.extendStroke(samples: samples, seed: seed, rate: rate, index: index)
        case .erasing:
            committed = try transaction.eraseStroke(samples: samples, seed: seed, rate: rate)
        }
        if committed {
            RetouchEngine.shared.advanceDrawingRevision()
        }
        return committed
    }

    func selection(in installed: NativeMaskAsset) -> Int? {
        guard installed != asset, let before = asset.coverMetadata, let after = installed.coverMetadata else { return nil }
        switch target {
        case .manual, .auto:
            return after.arrows.count == before.arrows.count + 1 ? before.arrows.count : nil
        case let .selected(index):
            return after.arrows == before.arrows ? index : nil
        case .erasing:
            return nil
        }
    }

    func cancel() {
        isActive = false
        samples.removeAll()
    }
}
