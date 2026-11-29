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
    /// The arrows are the layer's analysed repairs: their coverage renders
    /// as the sealed rect of the archived stroke, not a brush disc.
    public struct ExistingArrow {
        public let source: CGPoint
        public let destination: CGPoint
        public let radius: CGFloat
        public let hardness: Float
        public let opacity: Float

        public init(source: CGPoint, destination: CGPoint,
                    radius: CGFloat, hardness: Float, opacity: Float) {
            self.source = source
            self.destination = destination
            self.radius = radius
            self.hardness = hardness
            self.opacity = opacity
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

    /// The process-wide drawing revision (decoded: the shared atomic
    /// behind the pointer at drawBuf +0x18, fetch-added by
    /// `CDrawBuf::EndPathAuto` at 0x1250c34 and captured by
    /// `BeginPath` at 0x1250ae4..af8 into the path's seed). The
    /// original's counter is process-wide and not serialized with
    /// the Cover, so every committed IC-analog stroke advances it:
    /// `BeginPath` reads the CURRENT value as the new path's dither
    /// seed, and the stroke's `EndPath` increments for the next one.
    private var drawingRevisionValue: UInt32 = 0

    /// The revision a new stroke's BeginPath captures.
    package func drawingRevision() -> UInt32 {
        drawingRevisionValue
    }

    /// The committed stroke's EndPath advance.
    package func advanceDrawingRevision() {
        drawingRevisionValue &+= 1
    }

    /// The image as the auto-mask analysis plane (the native's
    /// guide/AutoImage, `AutoMaskGetRGB16`'s source): the cached
    /// developed raster's RGBA8 scaled to the RGB16 domain the
    /// projections were decoded against.
    package func autoMaskPlane(for provider: ICImageMetadataProvider) -> NativeAutoMask.RGB16Plane? {
        guard let raster = raster(for: provider) else { return nil }
        return NativeAutoMask.RGB16Plane(rgba8: raster.rgba, width: raster.width, height: raster.height)
    }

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
    ///     callers pass the process-wide counter (`drawingRevision()`),
    ///     advanced by every committed stroke's EndPath.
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

    /// The mode-101 auto source for a NATIVE repair Cover (the deferred
    /// Heal stroke's resolution): the sealed rects come from the cover's
    /// stored zone boxes - the per-arrow ownership extents in raw top-down
    /// pixels - and the arrows enter as normalized source/destination
    /// pairs, because Cover Vecs carry no brush footprint of their own.
    /// The live input cover is the Cover's drawing mask (the archived
    /// Gray8 coverage, erases included - the `heal-auto-erased-dng` and
    /// `heal-auto-erased-reload-dng` probes), resampled into the analysis
    /// raster. The search and the inpaint are the decoded byte-parity
    /// stages; the application's preview-raster analysis image remains
    /// the wiring approximation.
    public func autoPickNativeSource(
        for targetPoint: CGPoint,
        brushRadius: CGFloat,
        hardness: Float,
        opacity: Float,
        existingArrows: [(source: CGPoint, destination: CGPoint)],
        rawZoneBoxes: [SIMD4<Int32>],
        rawSize: CGSize,
        drawing: NativeMaskArchive.Raster,
        drawingRevision: UInt32 = 0,
        in image: Any
    ) -> CGPoint {
        if let provider = unwrapImageProvider(image),
           let raster = raster(for: provider),
           let source = Self.nativeSearchSource(
               target: targetPoint,
               brushRadius: brushRadius,
               hardness: hardness,
               opacity: opacity,
               arrows: existingArrows,
               rawZoneBoxes: rawZoneBoxes,
               rawSize: rawSize,
               drawing: drawing,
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
        guard let head = searchHead(target: target, brushRadius: brushRadius,
                                    hardness: hardness, opacity: opacity,
                                    rgba: rgba, width: width, height: height) else { return nil }
        let longestEdge = max(width, height)
        var arrowOffsets: [NativeAutoSourceSearch.ArrowOffset] = []
        var sealedRects: [(x: Int, y: Int, w: Int, h: Int)] = []
        for arrow in existingArrows {
            let arrowRadius = max(1, arrow.radius * CGFloat(longestEdge))
            let arrowX = arrow.destination.x * CGFloat(width)
            let arrowY = arrow.destination.y * CGFloat(height)
            if let rect = sealedRect(centerX: Float(arrowX), centerY: Float(arrowY),
                                     brushSize: Float(2) * Float(arrowRadius),
                                     falloff: arrow.hardness * 100,
                                     width: width, height: height) {
                sealedRects.append(rect)
            }
            arrowOffsets.append(.init(
                dx: Float((arrow.source.x - arrow.destination.x) * CGFloat(width)),
                dy: Float((arrow.source.y - arrow.destination.y) * CGFloat(height))))
        }
        // The radius route carries no drawing mask: the rect-union base is
        // its approximation (the frozen probe covers' base, where the
        // archived drawing IS the rect union).
        let drawing = searchCoverRaster(sealedRects: sealedRects, width: width, height: height)
        return searchWithSealedRects(
            layer: head.layer, width: width, height: height,
            strokeBox: head.strokeBox, strokeMask: head.strokeMask,
            strokeDabs: [NativeCoverBrushDab(
                x: Float(head.centerPixelX), y: Float(head.centerPixelY),
                size: Float(2) * Float(head.radius), hardness: hardness * 100,
                opacity: opacity * 100, flow: 100)],
            arrowOffsets: arrowOffsets,
            sealedRects: sealedRects, drawing: drawing,
            drawingRevision: drawingRevision)
    }

    /// The mode-101 search for a NATIVE repair Cover: the sealed rects come
    /// from the stored zone boxes (the per-arrow ownership, raw top-down
    /// pixels, [left, right, top, bottom]) scaled into the analysis raster,
    /// and the arrows enter as their normalized source/destination pairs -
    /// the Cover Vecs carry no brush footprint of their own. The live input
    /// cover is the Cover's DRAWING MASK (the archived Gray8 coverage,
    /// erases included - the `heal-auto-erased-dng` and
    /// `heal-auto-erased-reload-dng` probes), resampled into the analysis
    /// raster by the decoded ResizeSuper kernel when the two differ. The
    /// search and the inpaint are the decoded byte-parity stages; the
    /// application's preview-raster analysis image (not the native's
    /// raw-grid one) remains the wiring approximation.
    static func nativeSearchSource(
        target: CGPoint,
        brushRadius: CGFloat,
        hardness: Float,
        opacity: Float,
        arrows: [(source: CGPoint, destination: CGPoint)],
        rawZoneBoxes: [SIMD4<Int32>],
        rawSize: CGSize,
        drawing: NativeMaskArchive.Raster,
        drawingRevision: UInt32,
        rgba: [UInt8],
        width: Int,
        height: Int
    ) -> CGPoint? {
        guard let head = searchHead(target: target, brushRadius: brushRadius,
                                    hardness: hardness, opacity: opacity,
                                    rgba: rgba, width: width, height: height),
              rawSize.width > 0, rawSize.height > 0,
              drawing.width > 0, drawing.height > 0,
              drawing.pixels.count == drawing.width * drawing.height else { return nil }
        var arrowOffsets: [NativeAutoSourceSearch.ArrowOffset] = []
        for arrow in arrows {
            arrowOffsets.append(.init(
                dx: Float((arrow.source.x - arrow.destination.x) * CGFloat(width)),
                dy: Float((arrow.source.y - arrow.destination.y) * CGFloat(height))))
        }
        // The zone boxes are the raw-pixel ownership extents; the analysis
        // raster's coverage uses each box's proportional window, coverage
        // preserving (floor on the low edges, ceil on the high edges).
        var sealedRects: [(x: Int, y: Int, w: Int, h: Int)] = []
        for box in rawZoneBoxes {
            let left = CGFloat(box[0]) / rawSize.width * CGFloat(width)
            let right = CGFloat(box[1]) / rawSize.width * CGFloat(width)
            let top = CGFloat(box[2]) / rawSize.height * CGFloat(height)
            let bottom = CGFloat(box[3]) / rawSize.height * CGFloat(height)
            let x0 = max(0, Int(floor(left)))
            let x1 = min(width, Int(ceil(right)))
            let y0 = max(0, Int(floor(top)))
            let y1 = min(height, Int(ceil(bottom)))
            guard x1 > x0, y1 > y0 else { continue }
            sealedRects.append((x0, y0, x1 - x0, y1 - y0))
        }
        // The drawing mask resampled into the analysis raster: the native
        // runs the analysis at the raw grid itself (the probes' covers are
        // 1:1), so the resample only serves the application's preview-raster
        // wiring; the decoded generic ResizeSuper kernel is the resample.
        var coverDrawing = drawing
        if drawing.width != width || drawing.height != height {
            let plane = NativeAutoSourceSearch.Grey8Plane(
                data: drawing.pixels, width: drawing.width, height: drawing.height,
                stride: drawing.width)
            let resampled = NativeAutoSourceSearch.resizeSuper(plane, toWidth: width, toHeight: height)
            var pixels = [UInt8](repeating: 0, count: width * height)
            for row in 0..<height {
                pixels.replaceSubrange(
                    row * width..<(row + 1) * width,
                    with: resampled.data[row * resampled.stride..<(row * resampled.stride + width)])
            }
            coverDrawing = NativeMaskArchive.Raster(width: width, height: height, pixels: pixels)
        }
        return searchWithSealedRects(
            layer: head.layer, width: width, height: height,
            strokeBox: head.strokeBox, strokeMask: head.strokeMask,
            strokeDabs: [NativeCoverBrushDab(
                x: Float(head.centerPixelX), y: Float(head.centerPixelY),
                size: Float(2) * Float(head.radius), hardness: hardness * 100,
                opacity: opacity * 100, flow: 100)],
            arrowOffsets: arrowOffsets,
            sealedRects: sealedRects, drawing: coverDrawing,
            drawingRevision: drawingRevision)
    }

    /// The mode-101 auto source for a FULL multi-sample stroke - the
    /// native's EndPath flow: the deferred stroke resolves at the RELEASE,
    /// after the whole path was drawn, so the search sees the full stroke
    /// (the `heal-auto-multi-dab-dng` probe). The raw-pixel samples are
    /// deposited through the decoded spacing law, scaled into the analysis
    /// raster (the centers proportionally per axis, the brush size by the
    /// longest-edge ratio), and the footprint drives the search: the
    /// stroke box is the union of the per-dab stroke-box laws, the mask
    /// patch is the full list's zone replay, and the returned DESTINATION
    /// - the auto Vec's destination - is the stroke box's CENTER. Both the
    /// source and the destination come back in the analysis image's
    /// normalized space.
    package func autoPickNativeSource(
        forStroke samples: [NativeCoverBrushStroke.Sample],
        rate: Int32,
        existingArrows: [(source: CGPoint, destination: CGPoint)],
        rawZoneBoxes: [SIMD4<Int32>],
        rawSize: CGSize,
        drawing: NativeMaskArchive.Raster,
        drawingRevision: UInt32,
        in image: Any
    ) -> (source: CGPoint, destination: CGPoint)? {
        guard let provider = unwrapImageProvider(image),
              let raster = raster(for: provider) else { return nil }
        return Self.nativeStrokeSearchSource(
            samples: samples, rate: rate, arrows: existingArrows,
            rawZoneBoxes: rawZoneBoxes, rawSize: rawSize, drawing: drawing,
            drawingRevision: drawingRevision, rgba: raster.rgba,
            width: raster.width, height: raster.height)
    }

    /// The multi-sample stroke's search: the footprint (the box union, the
    /// zone-replay patch, the box-center destination) over the scaled dab
    /// list, the drawing-mask cover with the full list's deposits, and the
    /// decoded search itself.
    static func nativeStrokeSearchSource(
        samples: [NativeCoverBrushStroke.Sample],
        rate: Int32,
        arrows: [(source: CGPoint, destination: CGPoint)],
        rawZoneBoxes: [SIMD4<Int32>],
        rawSize: CGSize,
        drawing: NativeMaskArchive.Raster,
        drawingRevision: UInt32,
        rgba: [UInt8],
        width: Int,
        height: Int
    ) -> (source: CGPoint, destination: CGPoint)? {
        guard width > 8, height > 8, rgba.count == width * height * 4,
              rawSize.width > 0, rawSize.height > 0,
              drawing.width > 0, drawing.height > 0,
              drawing.pixels.count == drawing.width * drawing.height,
              let dabs = try? NativeCoverBrushStroke.deposits(
                  for: samples, rate: rate, maximumDeposits: 65_536),
              !dabs.isEmpty else { return nil }
        var rgb16 = [UInt16](repeating: 0, count: width * height * 3)
        for pixel in 0..<(width * height) {
            for channel in 0..<3 {
                rgb16[pixel * 3 + channel] = UInt16(rgba[pixel * 4 + channel]) * 257
            }
        }
        let layer = NativeAutoSourceSearch.RGB16Plane(data: rgb16, width: width, height: height)
        // The raw-grid dabs scaled into the analysis raster: the centers
        // proportionally per axis, the size by the longest-edge ratio (the
        // same normalization the press route's single dab enters through).
        let sizeScale = CGFloat(max(width, height)) / max(rawSize.width, rawSize.height)
        let scaled = dabs.map {
            NativeCoverBrushDab(x: $0.x * Float(width) / Float(rawSize.width),
                                y: $0.y * Float(height) / Float(rawSize.height),
                                size: $0.size * Float(sizeScale),
                                hardness: $0.hardness, opacity: $0.opacity, flow: $0.flow)
        }
        guard let footprint = strokeFootprint(dabs: scaled, width: width, height: height) else { return nil }
        var arrowOffsets: [NativeAutoSourceSearch.ArrowOffset] = []
        for arrow in arrows {
            arrowOffsets.append(.init(
                dx: Float((arrow.source.x - arrow.destination.x) * CGFloat(width)),
                dy: Float((arrow.source.y - arrow.destination.y) * CGFloat(height))))
        }
        var sealedRects: [(x: Int, y: Int, w: Int, h: Int)] = []
        for box in rawZoneBoxes {
            let left = CGFloat(box[0]) / rawSize.width * CGFloat(width)
            let right = CGFloat(box[1]) / rawSize.width * CGFloat(width)
            let top = CGFloat(box[2]) / rawSize.height * CGFloat(height)
            let bottom = CGFloat(box[3]) / rawSize.height * CGFloat(height)
            let x0 = max(0, Int(floor(left)))
            let x1 = min(width, Int(ceil(right)))
            let y0 = max(0, Int(floor(top)))
            let y1 = min(height, Int(ceil(bottom)))
            guard x1 > x0, y1 > y0 else { continue }
            sealedRects.append((x0, y0, x1 - x0, y1 - y0))
        }
        var coverDrawing = drawing
        if drawing.width != width || drawing.height != height {
            let plane = NativeAutoSourceSearch.Grey8Plane(
                data: drawing.pixels, width: drawing.width, height: drawing.height,
                stride: drawing.width)
            let resampled = NativeAutoSourceSearch.resizeSuper(plane, toWidth: width, toHeight: height)
            var pixels = [UInt8](repeating: 0, count: width * height)
            for row in 0..<height {
                pixels.replaceSubrange(
                    row * width..<(row + 1) * width,
                    with: resampled.data[row * resampled.stride..<(row * resampled.stride + width)])
            }
            coverDrawing = NativeMaskArchive.Raster(width: width, height: height, pixels: pixels)
        }
        let strokeMask = NativeAutoSourceSearch.Grey8Plane(
            data: footprint.mask, width: footprint.box.w, height: footprint.box.h,
            stride: footprint.box.w)
        guard let source = searchWithSealedRects(
            layer: layer, width: width, height: height,
            strokeBox: footprint.box, strokeMask: strokeMask,
            strokeDabs: scaled,
            arrowOffsets: arrowOffsets,
            sealedRects: sealedRects, drawing: coverDrawing,
            drawingRevision: drawingRevision) else { return nil }
        return (source, CGPoint(x: CGFloat(footprint.destination.x) / CGFloat(width),
                                y: CGFloat(footprint.destination.y) / CGFloat(height)))
    }

    /// The analysis raster, the pixel-space stroke box and the stroke mask
    /// patch shared by both search entries.
    private static func searchHead(
        target: CGPoint,
        brushRadius: CGFloat,
        hardness: Float,
        opacity: Float,
        rgba: [UInt8],
        width: Int,
        height: Int
    ) -> (layer: NativeAutoSourceSearch.RGB16Plane,
          radius: CGFloat,
          centerPixelX: CGFloat, centerPixelY: CGFloat,
          strokeBox: (x: Int, y: Int, w: Int, h: Int),
          strokeMask: NativeAutoSourceSearch.Grey8Plane)? {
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
        return (layer, radius, centerPixelX, centerPixelY, strokeBox, strokeMask)
    }

    /// The shared search tail: the cover raster from the drawing plus the
    /// new stroke's DAB LIST, the inpaint region and the search itself.
    private static func searchWithSealedRects(
        layer: NativeAutoSourceSearch.RGB16Plane,
        width: Int, height: Int,
        strokeBox: (x: Int, y: Int, w: Int, h: Int),
        strokeMask: NativeAutoSourceSearch.Grey8Plane,
        strokeDabs: [NativeCoverBrushDab],
        arrowOffsets: [NativeAutoSourceSearch.ArrowOffset],
        sealedRects: [(x: Int, y: Int, w: Int, h: Int)],
        drawing: NativeMaskArchive.Raster,
        drawingRevision: UInt32
    ) -> CGPoint? {
        let (strokeX, strokeY, boxWidth, boxHeight) = (strokeBox.x, strokeBox.y,
                                                       strokeBox.w, strokeBox.h)
        // The zone bbox the arrow-reuse keep test runs against: the union of
        // the sealed rects and the new stroke's box (the un-analysed flow
        // grows the zone before the search). All arrows of the cover share
        // the zone.
        var arrowOffsets = arrowOffsets
        var zoneMinX = strokeX, zoneMaxX = strokeX + boxWidth
        var zoneMinY = strokeY, zoneMaxY = strokeY + boxHeight
        for rect in sealedRects {
            zoneMinX = min(zoneMinX, rect.x)
            zoneMaxX = max(zoneMaxX, rect.x + rect.w)
            zoneMinY = min(zoneMinY, rect.y)
            zoneMaxY = max(zoneMaxY, rect.y + rect.h)
        }
        for index in arrowOffsets.indices {
            arrowOffsets[index].zone = (zoneMinX, zoneMaxX, zoneMinY, zoneMaxY)
        }
        let coverRaster = searchCoverRaster(
            drawing: drawing,
            stroke: (strokeDabs, drawingRevision))
        let cover = NativeAutoSourceSearch.Grey8Plane(
            data: coverRaster.pixels, width: width, height: height, stride: width)

        // The native pipeline inpaints the covered area before the search
        // (`CMaskCover::Update` runs `P19::MaskCover::Inpaint` and hands its
        // RGB16 work buffer to `SimpleSourceSearch`), so the scored layer is
        // the inpainted image, not the raw one. The labeling region is
        // `CDrawBuf::BoundRectScaled` - the union of the drawing's recorded
        // bounds, which the heal-inpaint-shapes probes pin as: the LIVE
        // stroke's box contributes its interior shrunk by one pixel per side
        // (`[x+1, x+w-1] x [y+1, y+h-1]`, inclusive - the overlap probe's
        // skip pattern lands at x=73 for the box (72,24,48,48)), and an
        // archived vec's sealed rect contributes its edges expanded by one
        // on the left and two on the top (`[x-1, x+w-1] x [y-2, y+h-1]` -
        // the frozen probe's region (91,42,207,107) follows exactly).
        var region = NativeAutoSourceInpaint.Region(
            minX: strokeX + 1, minY: strokeY + 1,
            maxX: strokeX + boxWidth - 1, maxY: strokeY + boxHeight - 1)
        for rect in sealedRects {
            region.minX = min(region.minX, rect.x - 1)
            region.minY = min(region.minY, rect.y - 2)
            region.maxX = max(region.maxX, rect.x + rect.w - 1)
            region.maxY = max(region.maxY, rect.y + rect.h - 1)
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

    /// The sealed coverage rect of an analysed/archived vec: the stroke
    /// footprint [floor(c - outer), ceil(c + outer)) per axis, quantized to
    /// the 4-pixel zone-map grid and clipped to the image - the stroke-box
    /// law WITHOUT the +1 max edge. The archived clone vec in every frozen
    /// probe cover renders exactly this rect of solid 255s (brush 8 falloff
    /// 100 at (96,48) -> [92,100) x [44,52); the +1 would give [92,104)).
    /// Whether the rect is the quantized footprint itself or the grid cells
    /// the disc's falloff touches is indistinguishable on that one
    /// grid-aligned sample.
    static func sealedRect(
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
        let x1 = (Int(ceil(Double(centerX) + outer)) + 3) & ~3
        let y0 = Int(floor(Double(centerY) - outer)) & ~3
        let y1 = (Int(ceil(Double(centerY) + outer)) + 3) & ~3
        let clippedX0 = max(0, x0)
        let clippedX1 = min(width, x1)
        let clippedY0 = max(0, y0)
        let clippedY1 = min(height, y1)
        guard clippedX1 > clippedX0, clippedY1 > clippedY0 else { return nil }
        return (clippedX0, clippedY0, clippedX1 - clippedX0, clippedY1 - clippedY0)
    }

    /// The full-path stroke footprint of the native's resolution-mode
    /// search - the deferred mode-101 stroke is resolved at EndPath, AFTER
    /// the whole path was drawn, so the search sees the FULL stroke, not
    /// the press dab: the dab list from the samples (the decoded spacing
    /// law), the stroke box (the UNION of the per-dab stroke-box laws over
    /// every dab - the `heal-auto-multi-dab-dng` probe's symmetric window
    /// (80,32,56,44) and offset window (80,32,60,48) both follow exactly),
    /// the stroke's zone-replay mask patch over that box, and the auto
    /// Vec's destination - THE STROKE BOX'S CENTER (the symmetric path's
    /// [108,54], the offset path's [110,56]; the offset variant falsifies
    /// the samples' mean (74,53), and the dabs' centroid stays a fraction
    /// off both).
    static func strokeFootprint(
        samples: [NativeCoverBrushStroke.Sample], rate: Int32,
        width: Int, height: Int
    ) -> (box: (x: Int, y: Int, w: Int, h: Int),
          mask: [UInt8],
          destination: (x: Float, y: Float))? {
        guard let dabs = try? NativeCoverBrushStroke.deposits(
                  for: samples, rate: rate, maximumDeposits: 65_536) else { return nil }
        return strokeFootprint(dabs: dabs, width: width, height: height)
    }

    /// The footprint core over an already-deposited dab list.
    static func strokeFootprint(
        dabs: [NativeCoverBrushDab], width: Int, height: Int
    ) -> (box: (x: Int, y: Int, w: Int, h: Int),
          mask: [UInt8],
          destination: (x: Float, y: Float))? {
        guard !dabs.isEmpty else { return nil }
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        for dab in dabs {
            guard let box = strokeBox(centerX: dab.x, centerY: dab.y, brushSize: dab.size,
                                     falloff: dab.hardness, width: width, height: height) else { continue }
            minX = min(minX, box.x)
            minY = min(minY, box.y)
            maxX = max(maxX, box.x + box.w)
            maxY = max(maxY, box.y + box.h)
        }
        guard minX < maxX, minY < maxY else { return nil }
        let box = (x: minX, y: minY, w: maxX - minX, h: maxY - minY)
        let mask = NativeCoverBrushDab.strokeMaskPatch(dabs: dabs, box: box)
        return (box, mask, (Float(box.x + box.w / 2), Float(box.y + box.h / 2)))
    }

    /// The layer's coverage raster the search scores against: the Cover's
    /// DRAWING MASK - the accumulated Gray8 coverage exactly as the
    /// archive stores it, the strokes' deposits and the erases'
    /// destination-out subtractions all folded in - plus the new stroke's
    /// dab drawn through the decoded EndPathLocked blend at the drawing
    /// revision its BeginPath captured. A live stroke blends onto the
    /// drawing it overlaps (the Q16 dithered union of
    /// `NativeCoverBrushDab.applying`).
    ///
    /// The `heal-auto-erased-reload-dng` probe pins this against the
    /// vec-replay reading: a Save64/Load64 round-trip drops the drawBuf's
    /// erase vecs (they are not serialized in Cover), yet the reloaded
    /// document's search cover still shows the erased hole - so the cover
    /// follows the ARCHIVED DRAWING, which the reload preserves, not a
    /// replayed vec list. The reload cover is byte-exact at drawing
    /// revision 16, the pre-reload erased cover at revision 9
    /// (`RetouchAutoSourceTests`). The earlier "sealed rect render"
    /// reading was the fixture's degeneracy: the seeded drawing mask IS
    /// the half-open rect [92,100) x [44,52).
    static func searchCoverRaster(
        drawing: NativeMaskArchive.Raster,
        stroke: (dabs: [NativeCoverBrushDab], revision: UInt32)? = nil
    ) -> NativeMaskArchive.Raster {
        var raster = drawing
        if let stroke,
           let blended = try? NativeCoverBrushDab.applying(
               stroke.dabs, to: raster, seed: stroke.revision,
               maximumPixels: 64 * 1024 * 1024) {
            raster = blended
        }
        return raster
    }

    /// The probe-fixture base: the drawing raster reconstructed from the
    /// sealed rects - exact for the frozen probe covers, whose archived
    /// drawing IS the rect union, and the radius route's approximation
    /// for callers that carry no drawing mask.
    static func searchCoverRaster(
        sealedRects: [(x: Int, y: Int, w: Int, h: Int)],
        stroke: (dabs: [NativeCoverBrushDab], revision: UInt32)? = nil,
        width: Int,
        height: Int
    ) -> NativeMaskArchive.Raster {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for rect in sealedRects {
            for y in rect.y..<(rect.y + rect.h) {
                for x in rect.x..<(rect.x + rect.w) {
                    pixels[y * width + x] = 255
                }
            }
        }
        return searchCoverRaster(
            drawing: NativeMaskArchive.Raster(width: width, height: height, pixels: pixels),
            stroke: stroke)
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
