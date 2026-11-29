import CoreGraphics
import ImageCore

/// Projection for one rendered frame and its viewer-local content area.
struct NativeRepairViewportProjection {
    /// The fitted frame in viewer points, after zoom and pan (before any UI clipping).
    let displayRect: CGRect

    private let geometry: NativeRawCanvasGeometry
    private let viewerSize: CGSize
    private let canvasCropOrigin: CGPoint
    private let viewPointsPerCanvasPixel: CGFloat
    private let canvasPixelsPerViewPoint: CGFloat
    private let sourceRadiusInRawPixels: Double

    /// cropPixelRect is the actual renderer window in bottom-left full-canvas pixels,
    /// including any rounding spill beyond the Float canvas extent.
    init?(geometry: NativeRawCanvasGeometry, cropPixelRect: CGRect,
          viewerSize: CGSize, zoomLevel: Double, viewportRect: CGRect) {
        guard Self.isFinite(cropPixelRect), cropPixelRect.size.width > 0, cropPixelRect.size.height > 0,
              Self.isFinite(viewportRect), viewportRect.size.width >= 0, viewportRect.size.height >= 0,
              viewerSize.width.isFinite, viewerSize.width > 0,
              viewerSize.height.isFinite, viewerSize.height > 0,
              zoomLevel.isFinite, zoomLevel > 0 else { return nil }

        let zoom = CGFloat(zoomLevel)
        let fit = min(viewerSize.width / cropPixelRect.width, viewerSize.height / cropPixelRect.height)
        let scale = fit * zoom
        let inverseScale = 1 / scale
        let radius = 12 * Double(inverseScale)
        let size = CGSize(width: cropPixelRect.width * scale, height: cropPixelRect.height * scale)
        // Like the displayed image: scale about the viewer center, then pan in
        // viewer-size units, not fitted-image units.
        let offsetX = (0.5 - viewportRect.midX) * viewerSize.width * zoom
        let offsetY = (0.5 - viewportRect.midY) * viewerSize.height * zoom
        let rect = CGRect(x: (viewerSize.width - size.width) / 2 + offsetX,
                          y: (viewerSize.height - size.height) / 2 + offsetY,
                          width: size.width, height: size.height)
        let cropOrigin = CGPoint(x: cropPixelRect.minX, y: geometry.canvasSize.height - cropPixelRect.maxY)
        guard scale.isFinite, scale > 0, radius.isFinite, radius > 0,
              Self.isFinite(rect), rect.maxX > rect.minX, rect.maxY > rect.minY,
              Self.isFinite(cropOrigin) else { return nil }

        self.geometry = geometry
        self.viewerSize = viewerSize
        displayRect = rect
        canvasCropOrigin = cropOrigin
        viewPointsPerCanvasPixel = scale
        canvasPixelsPerViewPoint = inverseScale
        sourceRadiusInRawPixels = radius
    }

    func topLeftCanvasPoint(fromViewerPoint point: CGPoint, clampToCanvas: Bool = false) -> CGPoint? {
        let x = canvasCropOrigin.x + (point.x - displayRect.minX) * canvasPixelsPerViewPoint
        let y = canvasCropOrigin.y + (point.y - displayRect.minY) * canvasPixelsPerViewPoint
        guard x.isFinite, y.isFinite else { return nil }
        // VariantGeometryTransformer constrains canvasRect, not the crop or raw footprint.
        if clampToCanvas {
            return CGPoint(x: min(max(0, x), geometry.canvasSize.width),
                           y: min(max(0, y), geometry.canvasSize.height))
        }
        return CGPoint(x: x, y: y)
    }

    func rawPoint(fromViewerPoint point: CGPoint, clampToCanvas: Bool = false) -> NativeCoverArrow.Point? {
        guard let raw = rawCGPoint(fromViewerPoint: point, clampToCanvas: clampToCanvas) else { return nil }
        return NativeCoverArrow.Point(x: Float(raw.x), y: Float(raw.y))
    }

    func containsImagePoint(_ point: CGPoint) -> Bool {
        displayRect.contains(point) && CGRect(origin: .zero, size: viewerSize).contains(point)
    }

    func containsRawPixel(_ point: NativeCoverArrow.Point) -> Bool {
        point.x >= 0 && point.y >= 0
            && CGFloat(point.x) < geometry.rawSize.width && CGFloat(point.y) < geometry.rawSize.height
    }

    func matchesRasterGrid(_ raster: NativeMaskArchive.Raster) -> Bool {
        geometry.rawSize == CGSize(width: raster.width, height: raster.height)
    }

    /// The repair raster's raw pixel size - the mode-101 analysis input
    /// space (the stored zone boxes and the brush size are raw pixels).
    var rawPixelSize: CGSize { geometry.rawSize }

    /// The analysis image's normalized space (the full canvas, origin top
    /// left): the auto-source search (RetouchEngine) takes and returns its
    /// points there. The raw pixel is the Cover's top-down scanline space,
    /// so the bridge composes the geometry's raw<->canvas transform the
    /// same way the viewer-point paths do.
    func normalizedImagePoint(fromRawPixel point: NativeCoverArrow.Point) -> CGPoint? {
        let framePoint = CGPoint(x: CGFloat(point.x), y: geometry.rawSize.height - CGFloat(point.y))
        guard let canvas = geometry.topLeftCanvasPoint(fromRawPoint: framePoint),
              geometry.canvasSize.width > 0, geometry.canvasSize.height > 0 else { return nil }
        let normalized = CGPoint(x: canvas.x / geometry.canvasSize.width,
                                 y: canvas.y / geometry.canvasSize.height)
        return Self.isFinite(normalized) ? normalized : nil
    }

    func rawPixel(fromNormalizedImagePoint point: CGPoint) -> NativeCoverArrow.Point? {
        let canvas = CGPoint(x: point.x * geometry.canvasSize.width,
                             y: point.y * geometry.canvasSize.height)
        guard let framePoint = geometry.rawPoint(fromTopLeftCanvasPoint: canvas) else { return nil }
        return NativeCoverArrow.Point(x: Float(framePoint.x),
                                      y: Float(geometry.rawSize.height - framePoint.y))
    }

    /// VariantLABaseLayer click: rounds the local AppKit point in Float32
    /// before projecting it. AppKit Y increases up; this adapter's Y increases down.
    func rawManualSource(at point: CGPoint) -> NativeCoverArrow.Point? {
        guard containsImagePoint(point) else { return nil }
        let rounded = CGPoint(x: CGFloat(Float(point.x).rounded(.toNearestOrAwayFromZero)),
                              y: viewerSize.height
                                  - CGFloat(Float(viewerSize.height - point.y).rounded(.toNearestOrAwayFromZero)))
        guard let raw = rawPoint(fromViewerPoint: rounded), containsRawPixel(raw) else { return nil }
        return raw
    }

    /// Projects either visual endpoint without clipping to the displayed crop.
    func viewerPoint(fromRawPoint point: CGPoint) -> CGPoint? {
        // Cover coordinates index top-down RAW scanlines (see the diagonal
        // Clone bitmap oracle). The presented Core Image frame is bottom-up.
        let framePoint = CGPoint(x: point.x, y: geometry.rawSize.height - point.y)
        guard let canvas = geometry.topLeftCanvasPoint(fromRawPoint: framePoint) else { return nil }
        let viewer = CGPoint(x: displayRect.minX + (canvas.x - canvasCropOrigin.x) * viewPointsPerCanvasPixel,
                             y: displayRect.minY + (canvas.y - canvasCropOrigin.y) * viewPointsPerCanvasPixel)
        return Self.isFinite(viewer) ? viewer : nil
    }

    /// Returns an ordinal in the supplied vector, never a runtime ID. This tests
    /// geometry only, with no crop or viewer hit gate; original event routing and
    /// overlay visibility at those boundaries are not established by the hit rule.
    func firstSourceHit(at point: CGPoint, arrows: [NativeCoverArrow]) -> Int? {
        firstHandleHit(at: point, arrows: arrows) { ($0.sourceX, $0.sourceY) }
    }

    /// The destination handle uses the same original 12-px transformSize
    /// radius rule against the Vec destination points.
    func firstDestinationHit(at point: CGPoint, arrows: [NativeCoverArrow]) -> Int? {
        firstHandleHit(at: point, arrows: arrows) { ($0.destinationX, $0.destinationY) }
    }

    private func firstHandleHit(at point: CGPoint, arrows: [NativeCoverArrow],
                                coordinates: (NativeCoverArrow) -> (Float, Float)) -> Int? {
        guard let raw = rawCGPoint(fromViewerPoint: point, clampToCanvas: false) else { return nil }
        let x = Double(raw.x), y = Double(raw.y)
        // VariantLABaseLayer 0x1013b2e4c..0x1013b2e7c uses the WIDTH of
        // transformSize:(12, 12), then sqrt(fma(dx, dx, dy * dy)) <= radius.
        // This subset's unit-aspect rotation and flip preserve raw-pixel lengths.
        return arrows.firstIndex { arrow in
            let (hx, hy) = coordinates(arrow)
            let dx = x - Double(hx)
            let dy = y - Double(hy)
            guard dx.isFinite, dy.isFinite else { return false }
            return (dy * dy).addingProduct(dx, dx).squareRoot() <= sourceRadiusInRawPixels
        }
    }

    private func rawCGPoint(fromViewerPoint point: CGPoint, clampToCanvas: Bool) -> CGPoint? {
        guard let canvas = topLeftCanvasPoint(fromViewerPoint: point, clampToCanvas: clampToCanvas),
              let framePoint = geometry.rawPoint(fromTopLeftCanvasPoint: canvas) else { return nil }
        return CGPoint(x: framePoint.x, y: geometry.rawSize.height - framePoint.y)
    }

    private static func isFinite(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite
    }

    private static func isFinite(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && isFinite(rect.origin)
            && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.maxX.isFinite && rect.maxY.isFinite
    }
}
