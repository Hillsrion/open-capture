import SwiftUI

/// Renderer for the red mask overlay (Reference: 2-HZ7HSYXUQ).
public struct COMaskOverlayRenderer: View {
    let maskImage: NSImage?
    let zoomLevel: Double
    let viewportRect: CGRect
    let color: Color
    
    public var body: some View {
        if let mask = maskImage {
            GeometryReader { proxy in
                let size = proxy.size
                let offsetX = (0.5 - (viewportRect.origin.x + viewportRect.width / 2))
                    * size.width * zoomLevel
                let offsetY = (0.5 - (viewportRect.origin.y + viewportRect.height / 2))
                    * size.height * zoomLevel
                Image(nsImage: mask)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(zoomLevel)
                    .offset(x: offsetX, y: offsetY)
                    .clipped()
                    .opacity(0.5)
                    .colorMultiply(color)
                    .allowsHitTesting(false)
            }
        }
    }
}
