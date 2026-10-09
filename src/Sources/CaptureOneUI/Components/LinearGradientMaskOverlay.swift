import SwiftUI
import AppCoreShared
import ImageCore

/// Source-space 100% / 50% / 0% guides projected into the viewer.
public struct LinearGradientMaskOverlay: View {
    let gradient: LinearGradientMask
    private let geometry: GradientMaskViewerGeometry?

    public init(gradient: LinearGradientMask, viewerSize: CGSize, mapping: ICGeometryMapping,
                zoomLevel: Double, viewportRect: CGRect) {
        self.gradient = gradient
        geometry = GradientMaskViewerGeometry(mapping: mapping, viewerSize: viewerSize,
                                              zoomLevel: zoomLevel, viewportRect: viewportRect)
    }

    public var body: some View {
        ZStack {
            if let geometry {
                projectedPath([gradient.start, gradient.end], geometry: geometry)
                    .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4]))
                guide(gradient.start, geometry: geometry).stroke(Color.white, lineWidth: 2)
                guide(gradient.middle, geometry: geometry).stroke(Color.white.opacity(0.8), lineWidth: 1)
                guide(gradient.end, geometry: geometry).stroke(Color.white.opacity(0.6), lineWidth: 1)
                ForEach(0..<3, id: \.self) { index in
                    if let point = geometry.viewerPoint([gradient.start, gradient.middle, gradient.end][index]) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: index == 1 ? 8 : 6, height: index == 1 ? 8 : 6)
                            .position(point)
                            .shadow(radius: 2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .allowsHitTesting(false)
    }

    private func guide(_ center: CGPoint, geometry: GradientMaskViewerGeometry) -> Path {
        let points = geometry.linearLine(through: center, gradient: gradient).compactMap { geometry.viewerPoint($0) }
        guard points.count == 2 else { return Path() }
        let dx = points[1].x - points[0].x, dy = points[1].y - points[0].y
        let length = hypot(dx, dy)
        guard length > 0.000001 else { return Path() }
        let extent = hypot(geometry.viewerSize.width, geometry.viewerSize.height)
            + hypot(points[0].x, points[0].y)
        var path = Path()
        path.move(to: CGPoint(x: points[0].x - dx / length * extent, y: points[0].y - dy / length * extent))
        path.addLine(to: CGPoint(x: points[0].x + dx / length * extent, y: points[0].y + dy / length * extent))
        return path
    }

    private func projectedPath(_ points: [CGPoint], geometry: GradientMaskViewerGeometry) -> Path {
        var path = Path()
        var connected = false
        for source in points {
            guard let point = geometry.viewerPoint(source) else { connected = false; continue }
            if connected { path.addLine(to: point) } else { path.move(to: point) }
            connected = true
        }
        return path
    }
}
