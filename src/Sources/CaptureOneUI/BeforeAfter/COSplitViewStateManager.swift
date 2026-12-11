import SwiftUI
import ImageCore

/// Reconstructed split-view management for the comparison tool without a
/// Core Image surface (UI-013). The two bitmaps take the Viewer's zoom and
/// center like any other Viewer image; the Before is masked to the left of
/// the split line.
public struct COSplitViewStateManager: View {
    let beforeImage: NSImage
    let afterImage: NSImage
    let presentation: ViewerViewportPresentation
    let splitPosition: CGFloat
    let viewerSize: CGSize

    public var body: some View {
        ZStack {
            // "After" Image (Full Width Background)
            ViewerBitmapSurface(image: afterImage, presentation: presentation, viewerSize: viewerSize)

            // "Before" Image (Masked)
            ViewerBitmapSurface(image: beforeImage, presentation: presentation, viewerSize: viewerSize)
                .mask(
                    HStack(spacing: 0) {
                        Rectangle().frame(width: viewerSize.width * CGFloat(min(max(splitPosition, 0), 1)))
                        Spacer(minLength: 0)
                    }
                )
                .clipped()
        }
    }
}
