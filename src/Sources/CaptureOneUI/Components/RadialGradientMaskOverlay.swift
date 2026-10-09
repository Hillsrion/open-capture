import SwiftUI
import AppCoreShared
import ImageCore

/// Samples the source ellipse before projection, including perspective/keystone.
public struct RadialGradientMaskOverlay: View {
    let gradient: RadialGradientMask
    private let geometry: GradientMaskViewerGeometry?

    public init(gradient: RadialGradientMask, viewerSize: CGSize, mapping: ICGeometryMapping,
                zoomLevel: Double, viewportRect: CGRect) {
        self.gradient = gradient
        geometry = GradientMaskViewerGeometry(mapping: mapping, viewerSize: viewerSize,
                                              zoomLevel: zoomLevel, viewportRect: viewportRect)
    }

    public var body: some View {
        ZStack {
            if let geometry {
                // radius stores normalized DIAMETERS, not semiaxes. Inversion changes
                // coverage only; it does not change the native ellipse or its guides.
                curve(geometry.radialCurve(gradient, factor: CGFloat(1 - gradient.feather)), geometry: geometry)
                    .stroke(Color.white, lineWidth: 2)
                curve(geometry.radialCurve(gradient), geometry: geometry)
                    .stroke(Color.white.opacity(0.6), lineWidth: 1)
                let handles = geometry.radialHandles(gradient)
                if let feather = handles.first(where: { $0.0 == .feather }) {
                    let origin = geometry.radialPoint(gradient, angle: 0, factor: CGFloat(1 - gradient.feather))
                    if origin != feather.1 {
                        curve([origin, feather.1], geometry: geometry)
                            .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4]))
                    }
                }
                if let top = handles.first(where: { $0.0 == .top }),
                   let rotation = handles.first(where: { $0.0 == .rotation }) {
                    curve([top.1, rotation.1], geometry: geometry)
                        .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4]))
                }
                ForEach(handles.indices, id: \.self) { index in
                    if let point = geometry.viewerPoint(handles[index].1) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: index == 0 ? 8 : 6, height: index == 0 ? 8 : 6)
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

    private func curve(_ points: [CGPoint], geometry: GradientMaskViewerGeometry) -> Path {
        var path = Path()
        var previous: CGPoint?
        for source in points {
            guard let point = geometry.viewerPoint(source) else { previous = nil; continue }
            // Do not join a sampled conic across a projective horizon.
            if let previous, hypot(point.x - previous.x, point.y - previous.y)
                < hypot(geometry.viewerSize.width, geometry.viewerSize.height) * 4 {
                path.addLine(to: point)
            } else { path.move(to: point) }
            previous = point
        }
        return path
    }
}
