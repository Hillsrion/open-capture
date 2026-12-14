import SwiftUI
import CoreImage
import ImageCore
import AppCoreShared

/// The rectangular portion of a developed image that fits in a Viewer.
/// Centers stored by the Viewer are relative to the drawable. The tools
/// use coordinates relative to the cropped image, including letterboxing.
struct ViewerInspectionGeometry: Equatable {
    let image: CGSize
    let drawable: CGSize
    let actual: Double

    init?(image: CGSize, drawable: CGSize) {
        guard let actual = ViewerViewportPresentation.pixelZoom(image: image, drawable: drawable) else { return nil }
        self.image = image
        self.drawable = drawable
        self.actual = actual
    }

    private var fit: CGSize {
        CGSize(width: image.width / actual / drawable.width, height: image.height / actual / drawable.height)
    }

    func visibleRect(_ pose: ViewerViewportPresentation) -> CGRect {
        let center = pose.visibleCenter(image: image, drawable: drawable)
        let size = CGSize(width: min(1, 1 / (pose.zoom * fit.width)), height: min(1, 1 / (pose.zoom * fit.height)))
        return CGRect(x: 0.5 + (center.x - 0.5) / fit.width - size.width / 2,
                      y: 0.5 + (center.y - 0.5) / fit.height - size.height / 2,
                      width: size.width, height: size.height)
    }

    func imagePoint(_ point: CGPoint, in size: CGSize, pose: ViewerViewportPresentation) -> CGPoint? {
        guard size.width > 0, size.height > 0 else { return nil }
        let center = pose.visibleCenter(image: image, drawable: drawable)
        let x = 0.5 + (center.x - 0.5 + (point.x / size.width - 0.5) / pose.zoom) / fit.width
        let y = 0.5 + (center.y - 0.5 + (point.y / size.height - 0.5) / pose.zoom) / fit.height
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        return CGPoint(x: x, y: y)
    }

    func presentation(center: CGPoint, zoom: Double) -> ViewerViewportPresentation {
        let translated = CGPoint(x: 0.5 + (center.x - 0.5) * fit.width, y: 0.5 + (center.y - 0.5) * fit.height)
        let pose = ViewerViewportPresentation(zoom: zoom, center: translated)
        return ViewerViewportPresentation(zoom: zoom, center: pose.visibleCenter(image: image, drawable: drawable),
                                          keepsImageVisible: true)
    }
}

/// Published separately from the adjustment model so a frame update never
/// triggers another render or writes a variant property.
final class ViewerInspection: ObservableObject {
    struct Frame {
        let id = UUID()
        let path: String
        let geometry: ViewerInspectionGeometry
        let preview: () -> CIImage?
        let detail: () -> CIImage?
        var hasSplitTone = false
    }
    @Published var frame: Frame?
}

struct InspectionSurface: View {
    let frame: ViewerInspection.Frame
    let focus: CGPoint?
    let magnification: Double
    @Environment(\.displayScale) private var scale
    @State private var graph: CIImage?
    @State private var path: String?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let drawable = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
            if let graph, path == frame.path,
               let geometry = ViewerInspectionGeometry(image: graph.extent.size, drawable: drawable) {
                let pose = focus.map { geometry.presentation(center: $0, zoom: geometry.actual * magnification) }
                    ?? ViewerViewportPresentation.fit
                if COMTRView.supportsMetal {
                    COMTRView(image: graph, presentation: pose, hasSplitTone: frame.hasSplitTone, didPresent: nil)
                } else if let result = COViewerView.softwareRenderer(viewSize: size, hasSplitTone: frame.hasSplitTone)(
                    pose.frame(graph, in: drawable), drawable) {
                    Image(nsImage: result).resizable()
                }
            }
        }
        .task(id: frame.id) {
            let load = focus == nil ? frame.preview : frame.detail
            let result = await Task.detached(priority: .userInitiated) { load() }.value
            guard !Task.isCancelled else { return }
            path = frame.path
            graph = result
        }
    }
}
