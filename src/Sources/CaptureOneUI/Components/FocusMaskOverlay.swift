import AppKit
import CoreImage
import ImageCore
import SwiftUI

/// Renders deterministic high-frequency focus peaking over the displayed image.
public struct FocusMaskOverlay: View {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    let image: NSImage
    let ciImage: CIImage?
    let zoomLevel: Double
    let viewportRect: CGRect

    @ObservedObject private var settings = COFocusMaskSettings.shared
    @State private var overlayImage: NSImage?

    public init(
        image: NSImage,
        ciImage: CIImage? = nil,
        zoomLevel: Double = 1,
        viewportRect: CGRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
    ) {
        self.image = image
        self.ciImage = ciImage
        self.zoomLevel = zoomLevel
        self.viewportRect = viewportRect
    }

    public var body: some View {
        GeometryReader { proxy in
            if let overlayImage {
                let size = proxy.size
                let offsetX = (0.5 - (viewportRect.origin.x + viewportRect.width / 2))
                    * size.width * zoomLevel
                let offsetY = (0.5 - (viewportRect.origin.y + viewportRect.height / 2))
                    * size.height * zoomLevel
                Image(nsImage: overlayImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(zoomLevel)
                    .offset(x: offsetX, y: offsetY)
                    .clipped()
                    .allowsHitTesting(false)
            }
        }
        .task(id: renderKey) { overlayImage = renderOverlay() }
    }

    private var renderKey: RenderKey {
        RenderKey(
            imageID: ObjectIdentifier(image),
            ciImageID: ciImage.map(ObjectIdentifier.init),
            threshold: settings.threshold,
            opacity: settings.opacity,
            colorIndex: settings.colorIndex
        )
    }

    private func renderOverlay() -> NSImage? {
        let source: CIImage
        if let ciImage {
            source = ciImage
        } else {
            var proposedRect = CGRect(origin: .zero, size: image.size)
            guard let cgImage = image.cgImage(
                forProposedRect: &proposedRect,
                context: nil,
                hints: nil
            ) else { return nil }
            source = CIImage(cgImage: cgImage)
        }
        guard let overlay = COFocusMaskRenderer.overlay(
            for: source,
            threshold: settings.threshold / 100,
            opacity: settings.opacity / 100,
            color: settings.color
        ), let cgImage = Self.context.createCGImage(overlay, from: overlay.extent) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: overlay.extent.size)
    }

    private struct RenderKey: Hashable {
        let imageID: ObjectIdentifier
        let ciImageID: ObjectIdentifier?
        let threshold: Double
        let opacity: Double
        let colorIndex: Int
    }
}
