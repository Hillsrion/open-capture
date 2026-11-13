import AppCoreShared
import CoreGraphics
import ImageCore

/// One keyboard gesture, using the same frozen render context as a source drag.
struct NativeRepairSourceNudge {
    enum Direction {
        case up, down, left, right

        func offset(shift: Bool) -> CGPoint {
            let step: CGFloat = shift ? 5 : 1
            // The reconstructed viewer has a top-left origin. The original
            // key handler adds the opposite vertical delta in AppKit space.
            switch self {
            case .up: return CGPoint(x: 0, y: -step)
            case .down: return CGPoint(x: 0, y: step)
            case .left: return CGPoint(x: -step, y: 0)
            case .right: return CGPoint(x: step, y: 0)
            }
        }
    }

    let session: NativeCoverArrowSourceSession
    let projection: NativeRepairViewportProjection
    let generation: UInt64
    let viewport: GradientMaskViewportState
    private(set) var previewArrows: [NativeCoverArrow]

    init(session: NativeCoverArrowSourceSession, projection: NativeRepairViewportProjection,
         generation: UInt64, viewport: GradientMaskViewportState) {
        self.session = session; self.projection = projection
        self.generation = generation; self.viewport = viewport
        previewArrows = session.previewArrows
    }

    func retainContext(generation: UInt64, viewport: GradientMaskViewportState, asset: NativeMaskAsset) -> Bool {
        guard self.generation == generation, self.viewport == viewport, session.source == asset else {
            session.cancel()
            return false
        }
        return session.state == .active
    }

    mutating func advance(_ direction: Direction, shift: Bool) throws -> Bool {
        guard let point = project(offset: direction.offset(shift: shift)) else {
            session.cancel()
            return false
        }
        try session.updateSource(point)
        previewArrows = session.previewArrows
        return session.state == .active
    }

    func finish() throws -> Bool {
        // Original key-up reprojects the current preview with a zero delta.
        // It does not repeat the movement or just reuse the last raw sample.
        guard let point = project(offset: .zero) else { session.cancel(); return false }
        return try session.commitNudgedSource(point)
    }

    private func project(offset: CGPoint) -> NativeCoverArrow.Point? {
        guard session.state == .active, previewArrows.indices.contains(session.index) else { return nil }
        let arrow = previewArrows[session.index]
        guard let current = projection.viewerPoint(fromRawPoint: CGPoint(x: Double(arrow.sourceX), y: Double(arrow.sourceY)))
        else { return nil }
        return projection.rawPoint(fromViewerPoint: CGPoint(x: current.x + offset.x, y: current.y + offset.y),
                                   clampToCanvas: true)
    }
}
