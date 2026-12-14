import SwiftUI
import ImageCore

/// A comparison must have two developed frames in the same representation.
/// A tiled Viewer can supply both graphs without ever requesting a thumbnail.
enum ViewerComparisonFrames {
    case graphs(before: CIImage, after: CIImage)
    case bitmaps(before: NSImage, after: NSImage)

    init?(beforeCI: CIImage?, afterCI: CIImage?, beforeBitmap: NSImage?, afterBitmap: NSImage?) {
        if let beforeCI, let afterCI {
            self = .graphs(before: beforeCI, after: afterCI)
        } else if let beforeBitmap, let afterBitmap {
            self = .bitmaps(before: beforeBitmap, after: afterBitmap)
        } else {
            return nil
        }
    }
}

/// Reconstructed rendering component for the Before/After comparison tool (UI-013).
/// The original draws the tool as a Viewer overlay (the release notes list
/// Before/After among the Client Viewer overlays): one canvas, the Viewer's
/// own zoom and center for both images, and a vertical line at the split
/// position times the Viewer width (Main 0x100213898). The full view and the
/// long press show the Before alone. Nothing is rescaled to fit half the
/// Viewer, so a zoomed Photoshop document keeps its full resolution on both
/// sides of the line.
public struct COViewerComparisonRenderer: View {
    @ObservedObject var controller = COBeforeAfterToolController.shared

    let frames: ViewerComparisonFrames
    let presentation: ViewerViewportPresentation
    let viewerSize: CGSize
    /// The drawable's pixel size, for the frame rendered without Metal.
    let drawableSize: CGSize
    var hasSplitTone = false
    /// Renders a composed frame on the CPU for the software Viewer.
    var softwareRenderer: (CIImage, CGSize) -> NSImage? = { _, _ in nil }

    public var body: some View {
        // The full view and the long press show the Before over the whole Viewer.
        let split = controller.mode == .splitScreen && !controller.isLongPressingBefore
            ? controller.splitPosition : nil
        ZStack {
            surface(split: split)
                .frame(width: viewerSize.width, height: viewerSize.height)
                .clipped()
            if let split {
                COSplitViewHandle(position: split, viewerSize: viewerSize) { controller.splitPosition = $0 }
            }
        }
    }

    @ViewBuilder
    private func surface(split: Double?) -> some View {
        switch frames {
        case let .graphs(before, after) where COMTRView.supportsMetal:
            if let split {
                COMTRView(image: after, presentation: presentation,
                          comparison: ViewerComparison(before: before, split: split),
                          hasSplitTone: hasSplitTone, didPresent: nil)
            } else {
                COMTRView(image: before, presentation: presentation, didPresent: nil)
            }
        case let .graphs(before, after):
            let composed = split.map {
                presentation.comparisonFrame(before: before, after: after, split: $0, in: drawableSize)
            } ?? presentation.frame(before, in: drawableSize)
            if let bitmap = softwareRenderer(composed, drawableSize) {
                Image(nsImage: bitmap).resizable()
            }
        case let .bitmaps(beforeImage, afterImage):
            if let split {
                COSplitViewStateManager(beforeImage: beforeImage, afterImage: afterImage,
                                        presentation: presentation, splitPosition: CGFloat(split), viewerSize: viewerSize)
            } else {
                ViewerBitmapSurface(image: beforeImage, presentation: presentation, viewerSize: viewerSize)
            }
        }
    }
}

/// The Viewer's bitmap surface: the image fitted to the Viewer, then scaled
/// and moved by the presentation.
struct ViewerBitmapSurface: View {
    let image: NSImage
    let presentation: ViewerViewportPresentation
    let viewerSize: CGSize

    var body: some View {
        let zoom = presentation.zoom
        let center = presentation.center
        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            .scaleEffect(zoom)
            .offset(x: (0.5 - center.x) * viewerSize.width * zoom,
                    y: (0.5 - center.y) * viewerSize.height * zoom)
    }
}

/// The split line and its handle. The line is kept inside the Viewer
/// (Main 0x10021396c..0x100213970 min/max against the width).
struct COSplitViewHandle: View {
    let position: Double
    let viewerSize: CGSize
    let onDrag: (Double) -> Void

    private var x: CGFloat {
        CGFloat(min(max(position.isFinite ? position : 0.5, 0), 1)) * viewerSize.width
    }

    var body: some View {
        Rectangle()
            .fill(Color.white)
            .frame(width: 1)
            .overlay(
                Circle()
                    .fill(Color.white)
                    .frame(width: 24, height: 24)
                    .shadow(color: .black.opacity(0.3), radius: 4)
                    .overlay(
                        Image(systemName: "arrow.left.and.right")
                            .font(.system(size: 10))
                            .foregroundColor(.black)
                    )
            )
            .position(x: x, y: viewerSize.height / 2)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard viewerSize.width > 0 else { return }
                        onDrag(Double(max(0, min(1, value.location.x / viewerSize.width))))
                    }
            )
    }
}
