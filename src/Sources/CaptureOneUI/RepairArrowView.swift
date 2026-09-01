import SwiftUI
import AppCoreShared

/// Reconstructed high-fidelity visual overlay for Heal/Clone arrows (UI-006).
public struct RepairArrowView: View {
    @ObservedObject var arrow: RepairArrow
    let viewerSize: CGSize
    let onBeginEditing: () -> Void
    let onChange: () -> Void
    let onEndEditing: () -> Void
    @State private var isEditing = false
    
    public var body: some View {
        ZStack {
            // 1. Connection Line
            Path { path in
                path.move(to: viewerPoint(arrow.sourcePoint))
                path.addLine(to: viewerPoint(arrow.destinationPoint))
            }
            .stroke(arrow.type == .heal ? Color.orange : Color.blue, style: StrokeStyle(lineWidth: 1, dash: [2]))
            
            // 2. Source Point (Crosshair)
            Circle()
                .stroke(Color.white, lineWidth: 1)
                .frame(width: 8, height: 8)
                .position(viewerPoint(arrow.sourcePoint))
                .gesture(
                    DragGesture()
                        .onChanged { gesture in
                            beginEditingIfNeeded()
                            arrow.sourcePoint = normalizedPoint(gesture.location)
                            onChange()
                        }
                        .onEnded { _ in endEditingIfNeeded() }
                )
            
            // 3. Destination Point (Circle)
            Circle()
                .stroke(Color.white, lineWidth: 2)
                .background(Circle().fill(arrow.type == .heal ? Color.orange : Color.blue).opacity(0.3))
                .frame(width: 12, height: 12)
                .position(viewerPoint(arrow.destinationPoint))
                .gesture(
                    DragGesture()
                        .onChanged { gesture in
                            beginEditingIfNeeded()
                            arrow.destinationPoint = normalizedPoint(gesture.location)
                            onChange()
                        }
                        .onEnded { _ in endEditingIfNeeded() }
                )
        }
    }

    private func viewerPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * viewerSize.width, y: point.y * viewerSize.height)
    }

    private func normalizedPoint(_ point: CGPoint) -> CGPoint {
        guard viewerSize.width > 0, viewerSize.height > 0 else { return .zero }
        return CGPoint(
            x: max(0, min(1, point.x / viewerSize.width)),
            y: max(0, min(1, point.y / viewerSize.height))
        )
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
