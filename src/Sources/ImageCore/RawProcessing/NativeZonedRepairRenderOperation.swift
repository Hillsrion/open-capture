import CoreGraphics
import CoreImage
import Foundation

package struct NativeZonedRepairInput {
    struct Arrow {
        let kind: NativeSingleRepairInput.Kind
        let box, analysisBox: NativeRepairReadback.RawRect
        let source, destination: NativeCoverArrow.Point
        let dx, dy: Int32
    }

    let kind: NativeSingleRepairInput.Kind
    let raster: NativeMaskArchive.Raster
    let map: NativeRepairStoredZone
    let drawingBox: NativeRepairReadback.RawRect
    let arrows: [Arrow?]
    var requiresHealBasis: Bool { arrows.contains { $0?.kind == .heal } }

    init?(cover: NativeMaskArchive.CoverMetadata, raster: NativeMaskArchive.Raster, map: NativeRepairStoredZone) {
        guard cover.type == 1 || cover.type == 2, cover.hasZoneMap, cover.arrows.count == map.boxes.count,
              map.width == raster.width, map.height == raster.height,
              let drawingBox = NativeRepairReadback.RawRect.coverage(of: raster),
              map.tiles.allSatisfy({ $0?.cells.allSatisfy({ $0.ids[0] == 0 }) ?? true }) else { return nil }
        var arrows: [Arrow?] = []
        let tileBounds = drawingBox.expandingToDrawingTiles(width: raster.width, height: raster.height)
        for (arrow, box) in zip(cover.arrows, map.boxes) {
            // Persisted repairs must not masquerade as Viewer-only previews.
            guard arrow.rawType == 1 || arrow.rawType == 2, arrow.canRenderPersistedRepair,
                  let dx = NativeSimpleClone.shift(from: arrow.sourceX, to: arrow.destinationX, scale: 1),
                  let dy = NativeSimpleClone.shift(from: arrow.sourceY, to: arrow.destinationY, scale: 1)
            else { return nil }
            let region = NativeRepairReadback.RawRect(left: Int(box[0]), top: Int(box[2]),
                width: Int(box[1] - box[0]), height: Int(box[3] - box[2]))
            guard let box = drawingBox.intersecting(region),
                  let analysisBox = tileBounds.intersecting(region) else { arrows.append(nil); continue }
            arrows.append(Arrow(kind: arrow.rawType == 2 ? .heal : .clone, box: box, analysisBox: analysisBox,
                source: .init(xBits: arrow.sourceXBits, yBits: arrow.sourceYBits),
                destination: .init(xBits: arrow.destinationXBits, yBits: arrow.destinationYBits), dx: dx, dy: dy))
        }
        guard arrows.contains(where: { $0 != nil }) else { return nil }
        kind = cover.type == 2 ? .heal : .clone
        self.raster = raster
        self.map = map
        self.drawingBox = drawingBox
        self.arrows = arrows
    }

    func placingSource(_ point: NativeCoverArrow.Point, at index: Int) -> Self? {
        guard arrows.indices.contains(index), let arrow = arrows[index],
              let dx = NativeSimpleClone.shift(from: point.x, to: arrow.destination.x, scale: 1),
              let dy = NativeSimpleClone.shift(from: point.y, to: arrow.destination.y, scale: 1) else { return nil }
        var moved = arrows
        moved[index] = Arrow(kind: arrow.kind, box: arrow.box, analysisBox: arrow.analysisBox,
                             source: point, destination: arrow.destination, dx: dx, dy: dy)
        return Self(copying: self, arrows: moved)
    }

    /// The measured destination placement keeps the source; the zone boxes
    /// come from the drawing, which does not move, so only the selected
    /// arrow's destination and sampling shift change.
    func placingDestination(_ point: NativeCoverArrow.Point, at index: Int) -> Self? {
        guard arrows.indices.contains(index), let arrow = arrows[index],
              let dx = NativeSimpleClone.shift(from: arrow.source.x, to: point.x, scale: 1),
              let dy = NativeSimpleClone.shift(from: arrow.source.y, to: point.y, scale: 1) else { return nil }
        var moved = arrows
        moved[index] = Arrow(kind: arrow.kind, box: arrow.box, analysisBox: arrow.analysisBox,
                             source: arrow.source, destination: point, dx: dx, dy: dy)
        return Self(copying: self, arrows: moved)
    }

    private init(copying input: Self, arrows: [Arrow?]) {
        kind = input.kind; raster = input.raster; map = input.map; drawingBox = input.drawingBox
        self.arrows = arrows
    }

    func analyze(_ image: CIImage, ordinal: Int, arrow: Arrow) -> NativeHealAnalysisPreparation.Result? {
        guard arrow.kind == .heal else { return nil }
        let box = arrow.analysisBox
        return NativeHealAnalysisPreparation.analyze(image: image, drawing: raster,
            bounds: .init(x: box.left, y: box.top, width: box.width, height: box.height),
            source: arrow.source, destination: arrow.destination,
            zoneWeight: { map.analysisWeight(ordinal: ordinal, x: $0, y: $1) })
    }
}

/// Unit-scale ApplyZoneMap. Reduce the central cell's ordered candidates
/// against one immutable source; never apply Gray8 once per arrow.
enum NativeZonedRepairRenderOperation {
    private struct SourcePatch {
        let box: NativeRepairReadback.RawRect
        let xs, ys: [Int]
        let width: Int
        let rgba: [Float]
        let gain: NativeHealGainGrid?

        func corrected(atX x: Int, y: Int) -> SIMD3<Float>? {
            guard box.contains(x: x, y: y) else { return nil }
            let offset = (ys[y - box.top] * width + xs[x - box.left]) * 4
            let g = gain?.gain(atRawPixel: .init(Float(x), Float(y))) ?? .init(repeating: 1)
            return SIMD3(rgba[offset], rgba[offset + 1], rgba[offset + 2]) * g
        }
    }

    static func apply(input: CIImage, repair: NativeZonedRepairInput, opacity: Float, analysisSource: CIImage,
                      previewPriorities: [Float]? = nil, usesCameraRGB: Bool = false) -> CIImage? {
        let w = repair.raster.width, h = repair.raster.height
        let extent = CGRect(x: 0, y: 0, width: w, height: h)
        guard input.extent == extent, analysisSource.extent == extent, (0...1).contains(opacity),
              (previewPriorities?.count ?? repair.arrows.count) == repair.arrows.count else { return nil }
        guard opacity > 0 else { return input }

        // Fit each arrow on its complete analysis box before splitting the
        // destination. A tile boundary must not change its gain grid.
        var gains = [NativeHealGainGrid?](repeating: nil, count: repair.arrows.count)
        if previewPriorities == nil {
            for (i, arrow) in repair.arrows.enumerated() {
                guard let arrow, arrow.kind == .heal else { continue }
                guard let fit = repair.analyze(analysisSource, ordinal: i, arrow: arrow) else { return nil }
                gains[i] = fit.gain
            }
        }

        let box = repair.drawingBox
        let arrows = repair.arrows.compactMap { $0 }
        let sourceArea = arrows.reduce(0) { $0 + $1.box.area }
        let budget = NativeRepairReadback.maximumPatchPixels
        let regions: [NativeRepairReadback.RawRect]
        if box.area <= budget && sourceArea <= budget {
            regions = [box]
        } else {
            // Budget for every arrow contributing a full tile. The read
            // also checks the actual bounds after coordinate conversion.
            var side = 256
            while side * side > budget / arrows.count { side /= 2 }
            regions = box.occupiedRegions(in: repair.raster, side: side)
        }

        var result = input
        for region in regions {
            guard let patch = renderPatch(input: input, repair: repair, box: region, opacity: opacity,
                analysisSource: analysisSource, gains: gains, previewPriorities: previewPriorities,
                usesCameraRGB: usesCameraRGB) else { return nil }
            result = patch.composited(over: result)
        }
        return result.cropped(to: extent)
    }

    private static func renderPatch(input: CIImage, repair: NativeZonedRepairInput, box: NativeRepairReadback.RawRect,
                                    opacity: Float, analysisSource: CIImage, gains: [NativeHealGainGrid?],
                                    previewPriorities: [Float]?, usesCameraRGB: Bool) -> CIImage? {
        let w = repair.raster.width, h = repair.raster.height
        var patches: [SourcePatch?] = []
        var remainingBudget = NativeRepairReadback.maximumPatchPixels
        for (i, value) in repair.arrows.enumerated() {
            guard let arrow = value, let box = arrow.box.intersecting(box) else { patches.append(nil); continue }
            if let previewPriorities, previewPriorities[i] == 1 { patches.append(nil); continue }
            let xs = (box.left..<box.right).map { NativeSimpleClone.reflected(Int32($0) &+ arrow.dx, limit: w - 1) }
            let ys = (box.top..<box.bottom).map { NativeSimpleClone.reflected(Int32($0) &+ arrow.dy, limit: h - 1) }
            guard let x = xs.min(), let y = ys.min(), let right = xs.max(), let bottom = ys.max() else { return nil }
            let source = NativeRepairReadback.RawRect(left: x, top: y, width: right - x + 1, height: bottom - y + 1)
            // All candidates read the immutable source. The input of this
            // destination patch already contains earlier repair layers.
            guard source.area <= remainingBudget,
                  let rgba = NativeRepairReadback.read(analysisSource, rawRect: source, width: w, height: h) else { return nil }
            remainingBudget -= source.area
            patches.append(SourcePatch(box: box, xs: xs.map { $0 - x }, ys: ys.map { $0 - y },
                                       width: source.width, rgba: rgba, gain: gains[i]))
        }
        guard var pixels = NativeRepairReadback.read(input, rawRect: box, width: w, height: h) else { return nil }
        let opacityPerByte = opacity / 255
        for y in box.top..<box.bottom {
            for x in box.left..<box.right {
                let coverage = repair.raster.pixels[y * w + x]
                guard coverage != 0 else { continue }
                let offset = ((y - box.top) * box.width + x - box.left) * 4
                let previous = SIMD3(pixels[offset], pixels[offset + 1], pixels[offset + 2])
                guard let fill = fillColor(map: repair.map, x: x, y: y, background: previous,
                    source: { i in
                        let priority = previewPriorities?[i] ?? 0
                        if priority == 1 { return previous }
                        guard let corrected = patches[i]?.corrected(atX: x, y: y) else { return nil }
                        if priority == 0 { return corrected }
                        // Attenuate the RGB contribution, not its zone weight.
                        return previous * priority + corrected * (1 - priority)
                    }) else { continue }
                let alpha = opacityPerByte * Float(coverage)
                let mixed = previous * (1 - alpha) + fill * alpha
                pixels[offset] = mixed[0]; pixels[offset + 1] = mixed[1]; pixels[offset + 2] = mixed[2]
            }
        }
        let rect = box.bitmapRect(rawHeight: h)
        let bytes = pixels.withUnsafeBytes { Data($0) }
        return CIImage(bitmapData: bytes, bytesPerRow: box.width * 16, size: rect.size,
                            format: .RGBAf, colorSpace: usesCameraRGB ? nil : NativeRepairReadback.colorSpace).transformed(by: .init(
                                translationX: rect.minX, y: rect.minY))
    }

    static func fillColor(map: NativeRepairStoredZone, x: Int, y: Int, background: SIMD3<Float>,
                          source: (Int) -> SIMD3<Float>?) -> SIMD3<Float>? {
        let col = x / 4, row = y / 4
        let ids = map.cell(x: col, y: row).ids
        if ids == .zero { return nil }
        let base = UInt16(NativeRepairStoredZone.idBase)
        if ids[1] >= base, map.hasFullNeighborhood(id: ids[1], x: col, y: row) {
            return source(Int(ids[1] - base))
        }
        var sum = SIMD3<Float>.zero, weightSum: Float = 0
        for slot in 1...3 {
            let id = ids[slot]
            if (slot >= 2 && id == ids[1]) || (slot == 3 && id == ids[2]) { continue }
            let weight = map.renderWeight(id: id, x: x, y: y)
            guard weight > 0 else { continue }
            // Only IDs in the central cell are candidates; adding
            // 255 - sum(repair) would invent a background vote at an edge.
            guard let color = id < base ? background : source(Int(id - base)) else { continue }
            sum += color * weight
            weightSum += weight
        }
        guard weightSum > 0 else { return nil }
        return sum * (1 / weightSum)
    }
}
