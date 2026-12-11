import CoreImage

/// Adapter from the app's neutral full-resolution RAW decode to the RGB16
/// cover-analysis input. The original has its own CFA and camera profile
/// pipeline: Apple-decoded linear sRGB is measured, not bit-identical.
enum NativeHealAnalysisPreparation {
    private enum ReadError: Error { case invalidPixels }

    struct Result {
        // A successful analysis can have too little evidence for gain.
        let gain: NativeHealGainGrid?
    }

    static func analyze(image: CIImage, drawing: NativeMaskArchive.Raster, zone: NativeRepairSimpleZone,
                        bounds: NativeHealGainAnalysis.Bounds,
                        source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point) -> Result? {
        guard zone.width == drawing.width, zone.height == drawing.height else { return nil }
        return analyze(image: image, drawing: drawing, bounds: bounds, source: source,
                       destination: destination, zoneWeight: zone.analysisWeight)
    }

    static func analyze(image: CIImage, drawing: NativeMaskArchive.Raster, bounds: NativeHealGainAnalysis.Bounds,
                        source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point,
                        zoneWeight: (Int, Int) -> UInt8) -> Result? {
        let width = drawing.width, height = drawing.height
        guard width > 0, height > 0, image.extent == CGRect(x: 0, y: 0, width: width, height: height),
              (0..<width).contains(bounds.x), (0..<height).contains(bounds.y),
              (1...(width - bounds.x)).contains(bounds.width), (1...(height - bounds.y)).contains(bounds.height),
              let dx = NativeHealGainAnalysis.offset(source.x, destination.x),
              let dy = NativeHealGainAnalysis.offset(source.y, destination.y) else { return nil }

        let box = NativeRepairReadback.RawRect(left: bounds.x, top: bounds.y, width: bounds.width, height: bounds.height)
        var cached: RGB16Pair?
        do {
            let gain = try NativeHealGainAnalysis.build(drawing: drawing, bounds: bounds, source: source,
                destination: destination, zoneWeight: zoneWeight, pixelsForWindow: { window in
                    if let cached, cached.contains(window) { return cached.sample }
                    // Release the previous pair before allocating the next.
                    cached = nil
                    let patch = readRegion(for: window, in: box)
                    guard let dest = read(image, patch, width: width, height: height),
                          let shifted = patch.reflected(dx: dx, dy: dy, width: width, height: height),
                          let src = read(image, shifted, width: width, height: height) else { throw ReadError.invalidPixels }
                    let pair = RGB16Pair(destination: dest, source: src)
                    cached = pair
                    return pair.sample
                })
            return Result(gain: gain)
        } catch {
            return nil
        }
    }

    private static func readRegion(for window: NativeHealGainAnalysis.Bounds,
                                   in box: NativeRepairReadback.RawRect) -> NativeRepairReadback.RawRect {
        let budget = NativeRepairReadback.maximumPatchPixels
        if box.area <= budget { return box }
        // Fit windows are at most 64 pixels wide and high. Keep that overlap
        // on the trailing edges so the fit sees the same pixels at a seam.
        let windowSide = NativeHealGainAnalysis.fitWindowSide
        let overlap = windowSide - 1
        // Prefer full-width bands while keeping room for at least one
        // window of new rows, in addition to the overlap.
        let columns = min(box.width, budget / (2 * windowSide) - overlap)
        let rows = budget / (columns + overlap) - overlap
        let left = box.left + (window.x - box.left) / columns * columns
        let top = box.top + (window.y - box.top) / rows * rows
        return .init(left: left, top: top, width: min(box.right - left, columns + overlap),
                     height: min(box.bottom - top, rows + overlap))
    }

    private struct RGB16Pair {
        let destination, source: RGB16Tile

        func contains(_ window: NativeHealGainAnalysis.Bounds) -> Bool {
            destination.rect.contains(x: window.x, y: window.y) &&
                destination.rect.contains(x: window.x + window.width - 1, y: window.y + window.height - 1)
        }

        func sample(_ x: Int, _ y: Int) -> SIMD3<UInt16> {
            destination.rect.contains(x: x, y: y) ? destination.sample(x, y) : source.sample(x, y)
        }
    }

    private struct RGB16Tile {
        let rect: NativeRepairReadback.RawRect
        let values: [SIMD3<UInt16>]

        func sample(_ x: Int, _ y: Int) -> SIMD3<UInt16> {
            values[(y - rect.top) * rect.width + (x - rect.left)]
        }
    }

    private static func read(_ image: CIImage, _ rect: NativeRepairReadback.RawRect, width: Int, height: Int) -> RGB16Tile? {
        guard let rgba = NativeRepairReadback.read(image, rawRect: rect, width: width, height: height) else { return nil }
        // Native Convert32fTo16 (0x13c2194) truncates saturated sensor units.
        func quantize(_ v: Float) -> UInt16 { UInt16(min(max(v, 0), 1) * 65535) }
        let values: [SIMD3<UInt16>] = stride(from: 0, to: rgba.count, by: 4).map {
            .init(quantize(rgba[$0]), quantize(rgba[$0 + 1]), quantize(rgba[$0 + 2]))
        }
        return RGB16Tile(rect: rect, values: values)
    }
}
