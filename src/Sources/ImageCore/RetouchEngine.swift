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

    /// One committed erase vec for the automatic source search's
    /// subtractive cover replay: the stroke's raw-pixel samples (the
    /// signed integers the Viewer passed to the odd brush mode), its
    /// drawing seed and its airbrush rate. The public mirror of the
    /// package `NativeCoverBrushStroke.Sample` list the engine
    /// re-deposits; the raw stamp survives unserialised Cover state.
    public struct NativeEraseStrokeInput: Sendable {
        public struct Sample: Sendable {
            public let x: Int32
            public let y: Int32
            public let time: Int32
            public let size: Float
            public let hardness: Float
            public let opacity: Float
            public let flow: Float

            public init(x: Int32, y: Int32, time: Int32, size: Float, hardness: Float,
                        opacity: Float, flow: Float) {
                self.x = x; self.y = y; self.time = time; self.size = size
                self.hardness = hardness; self.opacity = opacity; self.flow = flow
            }
        }
        public let samples: [Sample]
        public let seed: UInt32
        public let rate: Int32

        public init(samples: [Sample], seed: UInt32, rate: Int32) {
            self.samples = samples; self.seed = seed; self.rate = rate
        }
    }

    /// The mode-101 auto source for a NATIVE repair Cover (the deferred
    /// Heal stroke's resolution): the sealed rects come from the cover's
    /// stored zone boxes - the per-arrow ownership extents in raw top-down
    /// pixels - and the arrows enter as normalized source/destination
    /// pairs, because Cover Vecs carry no brush footprint of their own.
    /// The committed erase vecs replay subtractively (the
    /// `heal-auto-erased-dng` probe). The search and the inpaint are the
    /// decoded byte-parity stages; the remaining live-input approximation
    /// is the VEC ORDER (see nativeSearchSource(_:arrows:rawZoneBoxes:)).
    public func autoPickNativeSource(
        for targetPoint: CGPoint,
        brushRadius: CGFloat,
        hardness: Float,
        opacity: Float,
        existingArrows: [(source: CGPoint, destination: CGPoint)],
        rawZoneBoxes: [SIMD4<Int32>],
        rawSize: CGSize,
        eraseStrokes: [NativeEraseStrokeInput] = [],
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
               eraseStrokes: eraseStrokes,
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
        return searchWithSealedRects(
            layer: head.layer, width: width, height: height,
            centerPixelX: head.centerPixelX, centerPixelY: head.centerPixelY,
            pixelRadius: head.radius, hardness: hardness, opacity: opacity,
            strokeBox: head.strokeBox, strokeMask: head.strokeMask,
            arrowOffsets: arrowOffsets,
            sealedRects: sealedRects, drawingRevision: drawingRevision)
    }

    /// The mode-101 search for a NATIVE repair Cover: the sealed rects come
    /// from the stored zone boxes (the per-arrow ownership, raw top-down
    /// pixels, [left, right, top, bottom]) scaled into the analysis raster,
    /// and the arrows enter as their normalized source/destination pairs -
    /// the Cover Vecs carry no brush footprint of their own. The erase
    /// strokes replay subtractively (the `heal-auto-erased-dng` probe: the
    /// rect render minus the erase vec's soft stamp), their raw-pixel
    /// samples scaled into the analysis raster the same proportional way.
    /// The search and the inpaint are the decoded byte-parity stages; the
    /// remaining live-input approximation is the VEC ORDER: a draw committed
    /// after an erase refills its rect over the erased hole natively, while
    /// this wiring subtracts every tracked erase stroke after the whole
    /// rect union (exact for the common erase-then-heal flow the probe
    /// froze).
    static func nativeSearchSource(
        target: CGPoint,
        brushRadius: CGFloat,
        hardness: Float,
        opacity: Float,
        arrows: [(source: CGPoint, destination: CGPoint)],
        rawZoneBoxes: [SIMD4<Int32>],
        rawSize: CGSize,
        eraseStrokes: [NativeEraseStrokeInput] = [],
        drawingRevision: UInt32,
        rgba: [UInt8],
        width: Int,
        height: Int
    ) -> CGPoint? {
        guard let head = searchHead(target: target, brushRadius: brushRadius,
                                    hardness: hardness, opacity: opacity,
                                    rgba: rgba, width: width, height: height),
              rawSize.width > 0, rawSize.height > 0 else { return nil }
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
        // The erase vecs replay as their stamps: the raw-pixel sample list
        // re-deposited, then scaled into the analysis raster - the centers
        // proportionally per axis, the brush size by the longest-edge ratio
        // (the same normalization the new stroke's own dab enters through).
        var eraseDabs: [(dabs: [NativeCoverBrushDab], seed: UInt32)] = []
        let longestEdge = max(rawSize.width, rawSize.height)
        let sizeScale = CGFloat(max(width, height)) / longestEdge
        for erase in eraseStrokes {
            let samples = erase.samples.map {
                NativeCoverBrushStroke.Sample(x: $0.x, y: $0.y, time: $0.time, size: $0.size,
                                               hardness: $0.hardness, opacity: $0.opacity, flow: $0.flow)
            }
            guard let dabs = try? NativeCoverBrushStroke.deposits(
                for: samples, rate: erase.rate, maximumDeposits: 65_536) else { continue }
            eraseDabs.append((dabs.map {
                NativeCoverBrushDab(x: $0.x * Float(width) / Float(rawSize.width),
                                    y: $0.y * Float(height) / Float(rawSize.height),
                                    size: $0.size * Float(sizeScale),
                                    hardness: $0.hardness, opacity: $0.opacity, flow: $0.flow)
            }, erase.seed))
        }
        return searchWithSealedRects(
            layer: head.layer, width: width, height: height,
            centerPixelX: head.centerPixelX, centerPixelY: head.centerPixelY,
            pixelRadius: head.radius, hardness: hardness, opacity: opacity,
            strokeBox: head.strokeBox, strokeMask: head.strokeMask,
            arrowOffsets: arrowOffsets,
            sealedRects: sealedRects, eraseStrokes: eraseDabs,
            drawingRevision: drawingRevision)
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

    /// The shared search tail: the cover raster from the sealed rects plus
    /// the new stroke's dab, the inpaint region and the search itself.
    private static func searchWithSealedRects(
        layer: NativeAutoSourceSearch.RGB16Plane,
        width: Int, height: Int,
        centerPixelX: CGFloat, centerPixelY: CGFloat,
        pixelRadius: CGFloat,
        hardness: Float, opacity: Float,
        strokeBox: (x: Int, y: Int, w: Int, h: Int),
        strokeMask: NativeAutoSourceSearch.Grey8Plane,
        arrowOffsets: [NativeAutoSourceSearch.ArrowOffset],
        sealedRects: [(x: Int, y: Int, w: Int, h: Int)],
        eraseStrokes: [(dabs: [NativeCoverBrushDab], seed: UInt32)] = [],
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
            sealedRects: sealedRects,
            eraseStrokes: eraseStrokes,
            stroke: (NativeCoverBrushDab(
                x: Float(centerPixelX), y: Float(centerPixelY),
                size: Float(2) * Float(pixelRadius),
                hardness: hardness * 100,
                opacity: opacity * 100,
                flow: 100), drawingRevision),
            width: width, height: height)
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

    /// The layer's coverage raster the search scores against: the analysed
    /// arrows' sealed rects filled solid, then the ERASE vecs' stamps
    /// subtracted through the erase branch of the decoded EndPathLocked
    /// blend (the Porter-Duff destination-out), then the new stroke's dab
    /// drawn through the draw branch at the drawing revision its BeginPath
    /// captured. A live stroke blends onto the rects it overlaps (the Q16
    /// dithered union of `NativeCoverBrushDab.applying`). Verified
    /// byte-exact against the full frozen probe covers - every pixel of the
    /// 320x256 buffers, no region excluded (`RetouchAutoSourceTests`): the
    /// big probe's brush-26 cases (the bare (200,100) case at revision 5,
    /// the corner (10,10) case at 49) and the giant probe's brush-150 case
    /// (revision 27).
    ///
    /// The erase ordering is the `heal-auto-erased-dng` probe's law: the
    /// archived vec renders its sealed rect (NOT its brush stamp), and the
    /// erase vec subtracts its own soft STAMP - not its rect - from it.
    /// The probe's residue chain is byte-exact: the rect's corner (92,44)
    /// carries the erase's destination-out residue (255 -> 12 at the
    /// weight 974/1024 falloff) under the new dab's deposit, and the
    /// rect's half-open max-edge pixels (100,44), (92,52), (100,52) sit at
    /// the dab-over-zero value 233 - the seeded 9x9 coverage model would
    /// give 234 there. The erase stroke's own seed is unobservable in the
    /// frozen cover (its residue unions never cross a byte boundary), so
    /// any seed reproduces it; the new dab's revision is 9.
    static func searchCoverRaster(
        sealedRects: [(x: Int, y: Int, w: Int, h: Int)],
        eraseStrokes: [(dabs: [NativeCoverBrushDab], seed: UInt32)] = [],
        stroke: (dab: NativeCoverBrushDab, revision: UInt32)? = nil,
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
        var raster = NativeMaskArchive.Raster(width: width, height: height, pixels: pixels)
        for erase in eraseStrokes {
            guard let erased = try? NativeCoverBrushDab.applying(
                erase.dabs, to: raster, seed: erase.seed,
                maximumPixels: 64 * 1024 * 1024, erasing: true) else { continue }
            raster = erased
        }
        if let stroke,
           let blended = try? stroke.dab.applying(to: raster, seed: stroke.revision) {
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
