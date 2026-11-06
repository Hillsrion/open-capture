import AppCoreShared
import CoreGraphics
import ImageCore

/// Pointer samples for an already selected original source handle. No sample
/// before the original strict L1 threshold is allowed to mutate the archive.
struct NativeRepairSourceDrag {
    let session: NativeCoverArrowSourceSession
    let projection: NativeRepairViewportProjection
    let generation: UInt64
    let viewport: GradientMaskViewportState
    private var lastLocation: CGPoint
    private var travel: CGFloat = 0
    private var invalidSample = false

    init(session: NativeCoverArrowSourceSession, projection: NativeRepairViewportProjection,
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
        try session.updateSource(sample)
    }

    @discardableResult
    mutating func finish(at point: CGPoint) throws -> Bool {
        let final = sample(at: point)
        if invalidSample {
            session.cancel()
            return false
        }
        return try session.commitSource(final)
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
