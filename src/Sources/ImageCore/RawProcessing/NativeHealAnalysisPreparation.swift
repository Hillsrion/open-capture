import CoreImage

/// Adapter from the app's neutral full-resolution RAW decode to the RGB16
/// cover-analysis input. The original has its own CFA and camera profile
/// pipeline: Apple-decoded linear sRGB is measured, not bit-identical.
enum NativeHealAnalysisPreparation {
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
        let box = NativeRepairReadback.RawRect(left: bounds.x, top: bounds.y, width: bounds.width, height: bounds.height)
        guard let dx = NativeHealGainAnalysis.offset(source.x, destination.x),
              let dy = NativeHealGainAnalysis.offset(source.y, destination.y),
              let dest = read(image, box, width: width, height: height),
              let shifted = box.reflected(dx: dx, dy: dy, width: width, height: height),
              let src = read(image, shifted, width: width, height: height) else { return nil }
        let gain = NativeHealGainAnalysis.build(pixel: { x, y in
            box.contains(x: x, y: y) ? dest.sample(x, y) : src.sample(x, y)
        }, drawing: drawing, bounds: bounds, source: source, destination: destination,
           zoneWeight: zoneWeight)
        return Result(gain: gain)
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
