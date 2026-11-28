import CoreGraphics
import Foundation

/// Pixel-based source search for Heal and Clone operations.
///
/// The pick itself is the decoded native algorithm: the port of
/// `P19::MaskCover::SimpleSourceSearch` in `NativeAutoSourceSearch`, running on
/// the preview raster the masking image provides. The fallback below only
/// serves undecodable/offline image sources.
public final class RetouchEngine {
    public static let shared = RetouchEngine()

    /// An existing layer arrow the native search must account for: its
    /// destination joins the cover mask (the layer's rasterized coverage that
    /// candidates are penalized for overlapping), and its translation joins
    /// the arrow-reuse pass. All values use the UI's normalized coordinates.
    /// `drawingRevision` is the drawing revision the arrow's stroke captured
    /// at BeginPath - the seed of its dithered blend into the coverage.
    public struct ExistingArrow {
        public let source: CGPoint
        public let destination: CGPoint
        public let radius: CGFloat
        public let hardness: Float
        public let opacity: Float
        public let drawingRevision: UInt32

        public init(source: CGPoint, destination: CGPoint,
                    radius: CGFloat, hardness: Float, opacity: Float,
                    drawingRevision: UInt32 = 0) {
            self.source = source
            self.destination = destination
            self.radius = radius
            self.hardness = hardness
            self.opacity = opacity
            self.drawingRevision = drawingRevision
        }
    }

    private struct Raster {
        let rgba: [UInt8]
        let width: Int
        let height: Int
    }

    private let cacheLock = NSLock()
    private var cachedRaster: (url: URL, modificationDate: Date?, raster: Raster)?

    private init() {}

    /// Finds the source the native automatic search would pick for a Heal or
    /// Clone spot at `targetPoint`.
    ///
    /// - Parameters:
    ///   - targetPoint: the spot center, normalized 0...1.
    ///   - brushRadius: the brush radius, relative to the image's longest edge
    ///     (same convention as `RepairArrow.radius`).
    ///   - existingArrows: the layer's other arrows.
    ///   - drawingRevision: the drawing revision the new stroke's BeginPath
    ///     captures - the seed of its dithered blend into the coverage. The
    ///     app-side layer model does not track revisions yet; 0 stands in
    ///     until it does (TODO(native parity)).
    /// - Returns: the picked source center, normalized 0...1.
    public func autoPickSource(
        for targetPoint: CGPoint,
        brushRadius: CGFloat = 0.02,
        hardness: Float = 0.5,
        opacity: Float = 1,
        existingArrows: [ExistingArrow] = [],
        drawingRevision: UInt32 = 0,
        in image: Any
    ) -> CGPoint {
        print("[RetouchEngine] Auto-picking source for target at \(targetPoint)")
        if let provider = unwrapImageProvider(image),
           let raster = raster(for: provider),
           let source = Self.nativeSearchSource(
               target: targetPoint,
               brushRadius: brushRadius,
               hardness: hardness,
               opacity: opacity,
               existingArrows: existingArrows,
               drawingRevision: drawingRevision,
               rgba: raster.rgba,
               width: raster.width,
               height: raster.height
           ) {
            return source
        }
        return fallbackSource(for: targetPoint)
    }

    /// The decoded `SimpleSourceSearch` on an 8-bit RGBA raster.
    ///
    /// TODO(native parity): the native searches the pipeline's RGB16 image
    /// at full bit depth; this wiring scales the 8-bit preview raster by 257
    /// to 16 bits, and the inpaint region uses rounded disc boxes
    /// (see `nativeSearchSource`). The search and the inpaint itself are
    /// exact; the inputs are the approximation.
    static func nativeSearchSource(
        target: CGPoint,
        brushRadius: CGFloat,
        hardness: Float,
        opacity: Float,
        existingArrows: [ExistingArrow],
        drawingRevision: UInt32,
        rgba: [UInt8],
        width: Int,
        height: Int
    ) -> CGPoint? {
        guard width > 8,
              height > 8,
              rgba.count == width * height * 4,
              (0...1).contains(target.x),
              (0...1).contains(target.y),
              brushRadius > 0 else { return nil }

        var rgb16 = [UInt16](repeating: 0, count: width * height * 3)
        for pixel in 0..<(width * height) {
            for channel in 0..<3 {
                rgb16[pixel * 3 + channel] = UInt16(rgba[pixel * 4 + channel]) * 257
            }
        }
        let layer = NativeAutoSourceSearch.RGB16Plane(data: rgb16, width: width, height: height)

        let longestEdge = max(width, height)
        let radius = max(1, brushRadius * CGFloat(longestEdge))
        let centerPixelX = target.x * CGFloat(width)
        let centerPixelY = target.y * CGFloat(height)

        // The stroke box the native records for the dab, decoded from the
        // box sweep (15 live observations): the stamp footprint quantized
        // to 4-pixel grid units (the zone-map grid) and clipped to the
        // image. The brush size is the slider value the Viewer halves into
        // the relative radius, so `size = 2 * radius` in pixels.
        guard let strokeBox = strokeBox(
            centerX: Float(centerPixelX), centerY: Float(centerPixelY),
            brushSize: Float(2) * Float(radius), falloff: hardness * 100,
            width: width, height: height) else { return nil }
        let (strokeX, strokeY, boxWidth, boxHeight) = (strokeBox.x, strokeBox.y,
                                                       strokeBox.w, strokeBox.h)

        // The stroke's own mask window: the native records the dab's
        // zone-replay coverage (`SStroke.mask`) with the decoded
        // `DrawPathStroke` stamp law - full 255 core, the Q10 quadratic /
        // cubic falloff - not a linear disc approximation.
        let patch = NativeCoverBrushDab.strokeMaskStamp(
            size: Float(2) * Float(radius),
            hardness: hardness * 100,
            opacity: opacity * 100,
            flow: 100,
            width: boxWidth,
            height: boxHeight,
            centerX: Float(centerPixelX) - Float(strokeX),
            centerY: Float(centerPixelY) - Float(strokeY))
        let strokeMask = NativeAutoSourceSearch.Grey8Plane(
            data: patch, width: boxWidth, height: boxHeight, stride: boxWidth)

        // The cover mask: the layer's rasterized coverage. The native's
        // drawBuf coverage includes the spot being placed: the existing
        // arrows' strokes first, then the new stroke on top of whatever they
        // left. Every stroke goes through the decoded EndPathLocked blend -
        // the dithered Q16 Porter-Duff union with the per-tile seeded PRNG
        // (`NativeCoverBrushDab.applying`) - at the drawing revision its
        // BeginPath captured. Byte-exact against the frozen probe covers.
        var arrowOffsets: [NativeAutoSourceSearch.ArrowOffset] = []
        // The zone bbox the arrow-reuse keep test runs against: the union of
        // the recorded stroke boxes including the new stroke (the un-analysed
        // flow grows the zone before the search). All arrows of the cover
        // share the zone.
        var zoneMinX = strokeX, zoneMaxX = strokeX + boxWidth
        var zoneMinY = strokeY, zoneMaxY = strokeY + boxHeight
        var coverStrokes: [(dab: NativeCoverBrushDab, revision: UInt32)] = []
        for arrow in existingArrows {
            let arrowRadius = max(1, arrow.radius * CGFloat(longestEdge))
            let arrowX = arrow.destination.x * CGFloat(width)
            let arrowY = arrow.destination.y * CGFloat(height)
            coverStrokes.append((NativeCoverBrushDab(
                x: Float(arrowX), y: Float(arrowY),
                size: Float(2) * Float(arrowRadius),
                hardness: arrow.hardness * 100,
                opacity: arrow.opacity * 100,
                flow: 100), arrow.drawingRevision))
            zoneMinX = min(zoneMinX, Int((arrowX - arrowRadius).rounded(.down)))
            zoneMaxX = max(zoneMaxX, Int((arrowX + arrowRadius).rounded(.up)))
            zoneMinY = min(zoneMinY, Int((arrowY - arrowRadius).rounded(.down)))
            zoneMaxY = max(zoneMaxY, Int((arrowY + arrowRadius).rounded(.up)))
            arrowOffsets.append(.init(
                dx: Float((arrow.source.x - arrow.destination.x) * CGFloat(width)),
                dy: Float((arrow.source.y - arrow.destination.y) * CGFloat(height))))
        }
        for index in arrowOffsets.indices {
            arrowOffsets[index].zone = (zoneMinX, zoneMaxX, zoneMinY, zoneMaxY)
        }
        coverStrokes.append((NativeCoverBrushDab(
            x: Float(centerPixelX), y: Float(centerPixelY),
            size: Float(2) * Float(radius),
            hardness: hardness * 100,
            opacity: opacity * 100,
            flow: 100), drawingRevision))
        let coverRaster = searchCoverRaster(strokes: coverStrokes, width: width, height: height)
        let cover = NativeAutoSourceSearch.Grey8Plane(
            data: coverRaster.pixels, width: width, height: height, stride: width)

        // The native pipeline inpaints the covered area before the search
        // (`CMaskCover::Update` runs `P19::MaskCover::Inpaint` and hands its
        // RGB16 work buffer to `SimpleSourceSearch`), so the scored layer is
        // the inpainted image, not the raw one. The labeling region is the
        // drawing's bounds: the union of the stroke boxes.
        // TODO(native parity): the region here uses the rounded disc boxes;
        // the native's `CDrawBuf::BoundRectScaled` rounding of the recorded
        // stroke bounds differs by a pixel on soft brush edges.
        var region = NativeAutoSourceInpaint.Region(
            minX: strokeX, minY: strokeY,
            maxX: strokeX + boxWidth, maxY: strokeY + boxHeight)
        for arrow in existingArrows {
            let arrowRadius = max(1, arrow.radius * CGFloat(longestEdge))
            let arrowX = arrow.destination.x * CGFloat(width)
            let arrowY = arrow.destination.y * CGFloat(height)
            region.minX = min(region.minX, Int((arrowX - arrowRadius).rounded(.down)))
            region.minY = min(region.minY, Int((arrowY - arrowRadius).rounded(.down)))
            region.maxX = max(region.maxX, Int((arrowX + arrowRadius).rounded(.up)))
            region.maxY = max(region.maxY, Int((arrowY + arrowRadius).rounded(.up)))
        }
        let inpainted = NativeAutoSourceInpaint.inpaint(layer: layer, cover: cover, region: region)

        guard let result = NativeAutoSourceSearch.search(
            strokeX: strokeX,
            strokeY: strokeY,
            strokeWidth: boxWidth,
            strokeHeight: boxHeight,
            layer: inpainted.rgb,
            coverMask: cover,
            strokeMaskPatch: strokeMask,
            arrows: arrowOffsets
        ) else { return nil }
        // A stroke whose every candidate is out of bounds (a near-full-image
        // box, as in the giant-brush probe) still appends an arrow: the
        // native returns the seeded best (w/4, h/4) as a real pick, so the
        // FLT_MAX score is NOT rejected here.
        return CGPoint(
            x: CGFloat(result.sourceX) / CGFloat(width),
            y: CGFloat(result.sourceY) / CGFloat(height)
        )
    }

    /// The stroke box the native records for a dab, decoded from
    /// `CDrawBuf::GetStrokeBBox` + `GetPreviousStroke` and confirmed by the
    /// `heal-auto-source-box-sweep` and giant-brush probes: the stamp
    /// footprint `[floor(c - outer), ceil(c + outer) + 1]` per axis
    /// (fcvtms / fcvtps + 1), quantized to the 4-pixel grid
    /// `[lo & ~3, (hi + 3) & ~3]`, then clipped to the image. The mask plane
    /// is the unclipped box; the box returned here is the clipped window
    /// into it (the patch window the stamp reproduces). The `+1` on the max
    /// edge only shows on unclipped planes / big strokes - the giant probe
    /// exposed it (26@(5,7): plane [-20,32)x[-16,32); brush 150 at
    /// (200,100): plane [68,336)x[-32,236)).
    ///
    /// - `outer = max(1, (midpoint * 5 - core * 3) * 0.5)` with
    ///   `midpoint = size * 0.5` and `core = falloff * midpoint * 0.01`
    ///   (falloff in 0...100; falloff 50 gives `outer = 0.875 * size`).
    static func strokeBox(
        centerX: Float,
        centerY: Float,
        brushSize: Float,
        falloff: Float,
        width: Int,
        height: Int
    ) -> (x: Int, y: Int, w: Int, h: Int)? {
        guard brushSize.isFinite, brushSize > 0,
              centerX.isFinite, centerY.isFinite else { return nil }
        let falloff = min(max(falloff, 0), 100)
        let size = Double(brushSize)
        let midpoint = size * 0.5
        let core = Double(falloff) * midpoint * 0.01
        let outer = max(1.0, (midpoint * 5 - core * 3) * 0.5)
        let x0 = Int(floor(Double(centerX) - outer)) & ~3
        let x1 = (Int(ceil(Double(centerX) + outer)) + 1 + 3) & ~3
        let y0 = Int(floor(Double(centerY) - outer)) & ~3
        let y1 = (Int(ceil(Double(centerY) + outer)) + 1 + 3) & ~3
        let clippedX0 = max(0, x0)
        let clippedX1 = min(width, x1)
        let clippedY0 = max(0, y0)
        let clippedY1 = min(height, y1)
        guard clippedX1 > clippedX0, clippedY1 > clippedY0 else { return nil }
        return (clippedX0, clippedY0, clippedX1 - clippedX0, clippedY1 - clippedY0)
    }

    /// The layer's coverage raster the search scores against: every stroke's
    /// dab drawn through the decoded EndPathLocked blend in stroke order,
    /// each seeded with the drawing revision its BeginPath captured. A stroke
    /// blends onto the coverage the earlier strokes already left (the Q16
    /// dithered union of `NativeCoverBrushDab.applying`), which is why the
    /// order matters. Verified byte-exact against the frozen probe covers
    /// (`RetouchAutoSourceTests`): the big probe's brush-26 cases (the bare
    /// (200,100) case at revision 5, the corner (10,10) case at 49) and the
    /// giant probe's brush-150 case (revision 27).
    static func searchCoverRaster(
        strokes: [(dab: NativeCoverBrushDab, revision: UInt32)],
        width: Int,
        height: Int
    ) -> NativeMaskArchive.Raster {
        var raster = NativeMaskArchive.Raster(
            width: width, height: height,
            pixels: [UInt8](repeating: 0, count: width * height))
        for stroke in strokes {
            guard let blended = try? stroke.dab.applying(to: raster, seed: stroke.revision) else { continue }
            raster = blended
        }
        return raster
    }

    private func raster(for provider: ICImageMetadataProvider) -> Raster? {
        guard let url = provider.maskingImageURL else { return nil }
        let modificationDate = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate

        cacheLock.lock()
        if let cachedRaster,
           cachedRaster.url == url,
           cachedRaster.modificationDate == modificationDate {
            cacheLock.unlock()
            return cachedRaster.raster
        }
        cacheLock.unlock()

        guard let prepared = try? SegmentationImagePreprocessor.prepare(
            imageURL: url,
            targetSize: 512,
            normalization: .zeroToOne
        ) else { return nil }
        let width = prepared.contentWidth
        let height = prepared.contentHeight
        let offsetX = Int(prepared.contentRect.minX.rounded())
        let offsetY = Int(prepared.contentRect.minY.rounded())
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let sourceStart = ((y + offsetY) * prepared.targetSize + offsetX) * 4
            let destinationStart = y * width * 4
            pixels.replaceSubrange(
                destinationStart..<(destinationStart + width * 4),
                with: prepared.pixels[sourceStart..<(sourceStart + width * 4)]
            )
        }
        let raster = Raster(rgba: pixels, width: width, height: height)
        cacheLock.lock()
        cachedRaster = (url, modificationDate, raster)
        cacheLock.unlock()
        return raster
    }

    private func unwrapImageProvider(_ image: Any) -> ICImageMetadataProvider? {
        if let provider = image as? ICImageMetadataProvider { return provider }
        let mirror = Mirror(reflecting: image)
        if mirror.displayStyle == .optional,
           let value = mirror.children.first?.value as? ICImageMetadataProvider {
            return value
        }
        return nil
    }

    private func fallbackSource(for targetPoint: CGPoint) -> CGPoint {
        if (0...1).contains(targetPoint.x), (0...1).contains(targetPoint.y) {
            let horizontalOffset: CGFloat = targetPoint.x > 0.65 ? -0.12 : 0.12
            let verticalOffset: CGFloat = targetPoint.y > 0.65 ? -0.08 : 0.08
            // Only reached for undecodable/offline image sources; the native
            // search above is the parity path.
            return CGPoint(
                x: max(0, min(1, targetPoint.x + horizontalOffset)),
                y: max(0, min(1, targetPoint.y + verticalOffset))
            )
        }
        return CGPoint(x: targetPoint.x + 120, y: targetPoint.y + 120)
    }
}
