import SwiftUI
import MetalKit
import ImageCore
import CoreImage

struct ViewerViewportPresentation {
    let zoom: CGFloat
    let center: CGPoint
    let keepsImageVisible: Bool
    let overlays: COClippingOverlayManager

    static let fit = ViewerViewportPresentation(zoom: 1, center: CGPoint(x: 0.5, y: 0.5))

    init(zoom: Double, center: CGPoint, keepsImageVisible: Bool = false,
         overlays: COClippingOverlayManager = .init()) {
        self.zoom = zoom.isFinite && zoom > 0 ? CGFloat(zoom) : 1
        self.center = center
        self.keepsImageVisible = keepsImageVisible
        self.overlays = overlays
    }

    static func pixelZoom(image: CGSize, drawable: CGSize) -> Double? {
        guard image.width > 0, image.height > 0, drawable.width > 0, drawable.height > 0 else { return nil }
        let ratio = max(image.width / drawable.width, image.height / drawable.height)
        return ratio.isFinite ? Double(ratio) : nil
    }

    func visibleCenter(image: CGSize, drawable: CGSize) -> CGPoint {
        guard let actualPixels = Self.pixelZoom(image: image, drawable: drawable) else { return center }
        let scale = zoom / actualPixels
        let horizontal = max(0, (image.width * scale - drawable.width) / (2 * drawable.width * zoom))
        let vertical = max(0, (image.height * scale - drawable.height) / (2 * drawable.height * zoom))
        return CGPoint(x: min(0.5 + horizontal, max(0.5 - horizontal, center.x)),
                       y: min(0.5 + vertical, max(0.5 - vertical, center.y)))
    }

    func image(_ image: CIImage, in drawable: CGSize) -> CIImage {
        self.image(image, in: drawable, canvas: image.extent.size)
    }

    /// `canvas` is the extent the zoom is measured against. The comparison
    /// tool places its two images on one canvas, whatever their own extents.
    func image(_ image: CIImage, in drawable: CGSize, canvas: CGSize) -> CIImage {
        guard let actualPixels = Self.pixelZoom(image: canvas, drawable: drawable) else { return .empty() }
        let scale = zoom / actualPixels
        let center = keepsImageVisible ? visibleCenter(image: canvas, drawable: drawable) : center
        let x = drawable.width / 2 + (0.5 - center.x) * drawable.width * zoom - image.extent.midX * scale
        // SwiftUI's vertical offset is top-down. Core Image's drawable has its origin at the bottom left.
        let y = drawable.height / 2 + (center.y - 0.5) * drawable.height * zoom - image.extent.midY * scale
        let atActualPixels = keepsImageVisible && abs(scale - 1) < 0.000_001
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                          tx: atActualPixels ? x.rounded() : x, ty: atActualPixels ? y.rounded() : y)
        return overlays.apply(to: image).transformed(by: transform)
    }

    func frame(_ image: CIImage, in drawable: CGSize) -> CIImage {
        let bounds = CGRect(origin: .zero, size: drawable)
        let backdrop = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: bounds)
        return self.image(image, in: drawable).composited(over: backdrop).cropped(to: bounds)
    }

    /// The comparison tool's split frame. The original draws it as a Viewer
    /// overlay: one canvas, one zoom and center for both images, and a
    /// vertical line at `split` times the Viewer width, kept inside the view
    /// (Main 0x100213898..0x100213974: `splitViewPosition * CGRectGetWidth`,
    /// then min/max against the width). The Before covers the left of the
    /// line, the After the right. Both sides keep the lazy full-resolution
    /// graph of the Viewer (Photoshop documents stay tiled), so the frame
    /// decodes only the visible tiles at the displayed zoom.
    func comparisonFrame(before: CIImage, after: CIImage, split: Double, in drawable: CGSize) -> CIImage {
        let bounds = CGRect(origin: .zero, size: drawable)
        let backdrop = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: bounds)
        guard Self.pixelZoom(image: after.extent.size, drawable: drawable) != nil else { return backdrop }
        let position = split.isFinite ? min(max(split, 0), 1) : 0.5
        let line = CGFloat(position) * drawable.width
        let beforeRect = CGRect(x: 0, y: 0, width: line, height: drawable.height)
        let afterRect = CGRect(x: line, y: 0, width: drawable.width - line, height: drawable.height)
        // Each side is cropped to its own rectangle: a tile on one side of
        // the line never evaluates the other image.
        let afterSide = image(after, in: drawable).cropped(to: afterRect).composited(over: backdrop)
        let beforeSide = image(before, in: drawable, canvas: after.extent.size).cropped(to: beforeRect)
        return beforeSide.composited(over: afterSide).cropped(to: bounds)
    }
}

/// The comparison tool's input: the Before image and the split position.
public struct ViewerComparison: Equatable {
    public let before: CIImage
    public let split: Double

    public init(before: CIImage, split: Double) {
        self.before = before
        self.split = split
    }
}

public struct COMTRView: NSViewRepresentable {
    private static let sharedDevice = MTLCreateSystemDefaultDevice()
    public static var supportsMetal: Bool { sharedDevice != nil }
    public var image: CIImage?
    var hasSplitTone = false
    var presentation = ViewerViewportPresentation.fit
    /// When set, the image is the After of the comparison tool.
    var comparison: ViewerComparison?
    var didPresent: ((CIImage) -> Void)?

    public init(image: CIImage?) {
        self.image = image
    }

    init(image: CIImage?, presentation: ViewerViewportPresentation,
         comparison: ViewerComparison? = nil, hasSplitTone: Bool = false, didPresent: ((CIImage) -> Void)?) {
        self.image = image
        self.presentation = presentation
        self.comparison = comparison
        self.hasSplitTone = hasSplitTone
        self.didPresent = didPresent
    }
    
    public class Coordinator: NSObject, MTKViewDelegate {
        var image: CIImage?
        var presentation = ViewerViewportPresentation.fit
        var comparison: ViewerComparison?
        var didPresent: ((CIImage) -> Void)?
        let commandQueue: MTLCommandQueue?
        private let defaultContext: CIContext
        var hasSplitTone = false
        var context: CIContext { hasSplitTone ? SplitToneRendering.context : defaultContext }
        
        init(device: MTLDevice?) {
            self.commandQueue = device?.makeCommandQueue()
            
            // Setting workingFormat to .RGBAh (16-bit float) for high-precision live viewer
            let options: [CIContextOption: Any] = [
                .workingFormat: CIFormat.RGBAh,
                .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
                .cacheIntermediates: false,
                .useSoftwareRenderer: false
            ]
            
            if let device = device {
                self.defaultContext = CIContext(mtlDevice: device, options: options)
            } else {
                var softwareOptions = options
                softwareOptions[.useSoftwareRenderer] = true
                self.defaultContext = CIContext(options: softwareOptions)
            }
            super.init()
        }
        
        public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        
        public func draw(in view: MTKView) {
            guard let image = image,
                  let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue?.makeCommandBuffer() else {
                return
            }

            let viewSize = CGSize(width: drawable.texture.width, height: drawable.texture.height)
            let finalOutput = comparison.map {
                presentation.comparisonFrame(before: $0.before, after: image, split: $0.split, in: viewSize)
            } ?? presentation.frame(image, in: viewSize)

            // Render directly from CIImage to Metal Texture (Zero CPU readback)
            context.render(finalOutput,
                           to: drawable.texture,
                           commandBuffer: commandBuffer,
                           bounds: CGRect(origin: .zero, size: viewSize),
                           colorSpace: CGColorSpaceCreateDeviceRGB())

            if let didPresent {
                drawable.addPresentedHandler { _ in
                    DispatchQueue.main.async { didPresent(image) }
                }
            }
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
    
    public func makeCoordinator() -> Coordinator {
        return Coordinator(device: Self.sharedDevice)
    }
    
    public func makeNSView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.device = Self.sharedDevice
        mtkView.delegate = context.coordinator
        mtkView.framebufferOnly = false // Required for CoreImage CIContext rendering
        mtkView.clearColor = MTLClearColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1.0)
        mtkView.enableSetNeedsDisplay = true
        mtkView.isPaused = true
        return mtkView
    }
    
    public func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.image = image
        context.coordinator.hasSplitTone = hasSplitTone
        context.coordinator.presentation = presentation
        context.coordinator.comparison = comparison
        context.coordinator.didPresent = didPresent
        nsView.setNeedsDisplay(nsView.bounds)
    }
}
