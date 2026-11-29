/// CPU working-buffer port of ImageCore's CloneBlend::ApplySimple (0x1396408).
/// Single arrow with an optional precomputed Heal grid and simple zone map.
/// This is not a renderer for a Cover archive or for display/encoded RGB pixels.
enum NativeSimpleClone {
    // The Heal analysis is REBUILT by the render caller and verified
    // byte-exact against the original's stored grid: the fit over the
    // drawing-derived zone reproduces the saved Cover/Data gains of the
    // heal-gain-dng golden (NativeHealGainAnalysisTests), and this apply
    // interpolates that grid exactly like the original's simple path
    // 0x1396a9c..be0 - the destination-pixel lookup, the node clamp and
    // the bilinear floors are bit-pinned by NativeHealGainGridTests
    // against the original's own saved samples. The bare Load64 (flags 0,
    // no new analysis) renders without the correction in the original;
    // the application-level reopen re-analyses, which is the behavior the
    // app's render-time refit follows.
    // Original RGB32F color conversion, multiple arrows, zones and GPU are separate.
    static func apply(
        base: [Float], coverage: [UInt8], width: Int, height: Int,
        rgbRowStride: Int, maskRowStride: Int,
        source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point,
        scale: Double, opacity: Float, healGain: NativeHealGainGrid? = nil, zone: NativeRepairSimpleZone? = nil
    ) -> [Float]? {
        // Strides are measured in elements, not bytes. A dimension's reflected
        // upper limit, 2*(dimension-1), must fit the original signed int.
        let maxDimension = Int(Int32.max) / 2 + 1
        guard (1...maxDimension).contains(width), (1...maxDimension).contains(height),
              rgbRowStride >= width * 3, maskRowStride >= width,
              opacity.isFinite, (0...1).contains(opacity),
              scale.isFinite, scale > 0 else { return nil }
        let (rgbCount, rgbOverflow) = rgbRowStride.multipliedReportingOverflow(by: height)
        let (maskCount, maskOverflow) = maskRowStride.multipliedReportingOverflow(by: height)
        guard !rgbOverflow, !maskOverflow, rgbCount == base.count, maskCount == coverage.count,
              let dx = shift(from: Float(bitPattern: source.xBits), to: Float(bitPattern: destination.xBits), scale: scale),
              let dy = shift(from: Float(bitPattern: source.yBits), to: Float(bitPattern: destination.yBits), scale: scale)
        else { return nil }

        let rawPixelsPerCanvasPixel = Float(1 / scale)
        guard healGain == nil || rawPixelsPerCanvasPixel.isFinite else { return nil }
        if let zone, zone.width != width || zone.height != height || scale != 1 { return nil }
        let opacityPerByte = opacity / Float(255)
        var output = base
        for y in 0..<height {
            let dstRow = y * rgbRowStride
            let srcRow = reflected(Int32(y) &+ dy, limit: height - 1) * rgbRowStride
            let maskRow = y * maskRowStride
            for x in 0..<width {
                let byte = coverage[maskRow + x]
                guard byte != 0 else { continue }
                let alpha = opacityPerByte * Float(byte)
                let remainder = Float(1) - alpha
                let dst = dstRow + x * 3
                let src = srcRow + reflected(Int32(x) &+ dx, limit: width - 1) * 3
                // Read the immutable base even where source overlaps coverage.
                // Separate Float32 products/add, not addingProduct (FMA).
                if let zone, !zone.isFastInterior(x: x, y: y) {
                    let weight = zone.renderWeight(x: x, y: y)
                    guard weight > 0 else { continue }
                    let gain = healGain?.gain(atRawPixel: .init(Float(x), Float(y))) ?? .init(repeating: 1)
                    // ApplyZoneMap averages source and background in Float32,
                    // THEN blends that result with the per-layer drawing.
                    for channel in 0..<3 {
                        let corrected = base[src + channel] * gain[channel]
                        let average = NativeRepairSimpleZone.average(source: corrected, background: base[dst + channel], repairWeight: weight)
                        output[dst + channel] = base[dst + channel] * remainder + average * alpha
                    }
                } else if let healGain {
                    let gain = healGain.gain(atRawPixel: .init(Float(x) * rawPixelsPerCanvasPixel,
                                                              Float(y) * rawPixelsPerCanvasPixel))
                    for channel in 0..<3 {
                        let corrected = base[src + channel] * gain[channel]
                        output[dst + channel] = base[dst + channel] * remainder + corrected * alpha
                    }
                } else {
                    for channel in 0..<3 {
                        output[dst + channel] = base[dst + channel] * remainder + base[src + channel] * alpha
                    }
                }
            }
        }
        return output
    }

    static func shift(from source: Float, to destination: Float, scale: Double) -> Int32? {
        // 0x1393c80: subtract at Float32 precision, scale as Double, narrow,
        // then round ties away from zero. Reject non-representable results.
        let scaled = Float(Double(source - destination) * scale)
        return Int32(exactly: scaled.rounded(.toNearestOrAwayFromZero))
    }

    static func reflected(_ coordinate: Int32, limit: Int) -> Int {
        // Clamp before a single reflection; not a periodic mirror.
        let doubled = 2 * limit
        let magnitude = abs(min(max(Int(coordinate), -limit), doubled))
        return min(magnitude, doubled - magnitude)
    }
}
