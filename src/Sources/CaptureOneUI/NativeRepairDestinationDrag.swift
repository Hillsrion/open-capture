import AppCoreShared
import CoreGraphics
import ImageCore

/// Pointer samples for an already selected original destination handle. The
/// original strict L1 travel threshold and canvas clamping match the source
/// drag; only the placement's moving end differs.
struct NativeRepairDestinationDrag {
    let session: NativeCoverArrowDestinationSession
    let projection: NativeRepairViewportProjection
    let generation: UInt64
    let viewport: GradientMaskViewportState
    private var lastLocation: CGPoint
    private var travel: CGFloat = 0
    private var invalidSample = false

    init(session: NativeCoverArrowDestinationSession, projection: NativeRepairViewportProjection,
         generation: UInt64, viewport: GradientMaskViewportState, start: CGPoint) {
        self.session = session; self.projection = projection
        self.generation = generation; self.viewport = viewport
        lastLocation = start
    }

    func retainContext(generation: UInt64, viewport: GradientMaskViewportState, asset: NativeMaskAsset) -> Bool {
        guard self.generation == generation, self.viewport == viewport, session.source == asset else {
            session.cancel()
            return false
        }
        return true
    }

    mutating func advance(to point: CGPoint) throws {
        guard let sample = sample(at: point) else {
            if invalidSample { session.cancel() }
            return
        }
        try session.updateDestination(sample)
    }

    @discardableResult
    mutating func finish(at point: CGPoint) throws -> Bool {
        let final = sample(at: point)
        if invalidSample {
            session.cancel()
            return false
        }
        return try session.commitDestination(final)
    }

    private mutating func sample(at point: CGPoint) -> NativeCoverArrow.Point? {
        guard !invalidSample, point.x.isFinite, point.y.isFinite else {
            invalidSample = true
            return nil
        }
        travel += abs(point.x - lastLocation.x) + abs(point.y - lastLocation.y)
        lastLocation = point
        guard travel.isFinite else { invalidSample = true; return nil }
        guard travel > 6 else { return nil }
        guard let raw = projection.rawPoint(fromViewerPoint: point, clampToCanvas: true) else {
            invalidSample = true
            return nil
        }
        return raw
    }
}
