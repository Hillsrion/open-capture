import SwiftUI
import AppCoreShared
import ImageCore

/// Reconstructed high-fidelity visual overlay for Heal/Clone arrows (UI-006).
public struct RepairArrowView: View {
    @ObservedObject var arrow: RepairArrow
    let viewerSize: CGSize
    let mapping: ICGeometryMapping
    let zoomLevel: Double
    let viewportRect: CGRect
    let onBeginEditing: () -> Void
    let onChange: () -> Void
    let onEndEditing: () -> Void
    @State private var isEditing = false
    
    public var body: some View {
        ZStack {
            if let source = viewerPoint(arrow.sourcePoint),
               let destination = viewerPoint(arrow.destinationPoint) {
                Path { path in
                    path.move(to: source)
                    path.addLine(to: destination)
                }
                .stroke(
                    arrow.type == .heal ? Color.orange : Color.blue,
                    style: StrokeStyle(lineWidth: 1, dash: [2])
                )

                Circle()
                    .stroke(Color.white, lineWidth: 1)
                    .frame(width: 8, height: 8)
                    .position(source)
                    .gesture(
                        DragGesture()
                            .onChanged { gesture in
                                guard let point = sourcePoint(fromViewerPoint: gesture.location) else { return }
                                beginEditingIfNeeded()
                                arrow.sourcePoint = point
                                onChange()
                            }
                            .onEnded { _ in endEditingIfNeeded() }
                    )

                Circle()
                    .stroke(Color.white, lineWidth: 2)
                    .background(Circle().fill(arrow.type == .heal ? Color.orange : Color.blue).opacity(0.3))
                    .frame(width: 12, height: 12)
                    .position(destination)
                    .gesture(
                        DragGesture()
                            .onChanged { gesture in
                                guard let point = sourcePoint(fromViewerPoint: gesture.location) else { return }
                                beginEditingIfNeeded()
                                arrow.destinationPoint = point
                                onChange()
                            }
                            .onEnded { _ in endEditingIfNeeded() }
                    )
            }
        }
    }

    private var displayRect: CGRect {
        let scale = min(
            viewerSize.width / mapping.outputSize.width,
            viewerSize.height / mapping.outputSize.height
        )
        let fitted = CGSize(
            width: mapping.outputSize.width * scale,
            height: mapping.outputSize.height * scale
        )
        return CGRect(
            x: (viewerSize.width - fitted.width) * 0.5,
            y: (viewerSize.height - fitted.height) * 0.5,
            width: fitted.width,
            height: fitted.height
        )
    }

    private var displayOffset: CGPoint {
        CGPoint(
            x: (0.5 - (viewportRect.origin.x + viewportRect.width / 2))
                * viewerSize.width * zoomLevel,
            y: (0.5 - (viewportRect.origin.y + viewportRect.height / 2))
                * viewerSize.height * zoomLevel
        )
    }

    private func viewerPoint(_ point: CGPoint) -> CGPoint? {
        guard let output = mapping.outputNormalizedPoint(fromSourceNormalizedPoint: point) else {
            return nil
        }
        let base = CGPoint(
            x: displayRect.minX + output.x * displayRect.width,
            y: displayRect.minY + output.y * displayRect.height
        )
        let center = CGPoint(x: viewerSize.width * 0.5, y: viewerSize.height * 0.5)
        return CGPoint(
            x: center.x + (base.x - center.x) * zoomLevel + displayOffset.x,
            y: center.y + (base.y - center.y) * zoomLevel + displayOffset.y
        )
    }

    private func sourcePoint(fromViewerPoint point: CGPoint) -> CGPoint? {
        guard viewerSize.width > 0, viewerSize.height > 0,
              displayRect.width > 0, displayRect.height > 0 else { return nil }
        let center = CGPoint(x: viewerSize.width * 0.5, y: viewerSize.height * 0.5)
        let base = CGPoint(
            x: center.x + (point.x - displayOffset.x - center.x) / max(0.01, zoomLevel),
            y: center.y + (point.y - displayOffset.y - center.y) / max(0.01, zoomLevel)
        )
        guard displayRect.contains(base) else { return nil }
        let output = CGPoint(
            x: (base.x - displayRect.minX) / displayRect.width,
            y: (base.y - displayRect.minY) / displayRect.height
        )
        return mapping.sourceNormalizedPoint(fromOutputNormalizedPoint: output)
    }

    private func beginEditingIfNeeded() {
        guard !isEditing else { return }
        isEditing = true
        onBeginEditing()
    }

    private func endEditingIfNeeded() {
        guard isEditing else { return }
        isEditing = false
        onEndEditing()
    }
}
