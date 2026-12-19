import CoreImage

extension LensDistortionGeometry {
    // Evaluate displacement, not the whole radius, to retain subpixel offsets.
    // The fifth segment extends the final tangent of the five-point profile.
    private static let warpKernel = CIWarpKernel(source: """
        kernel vec2 radialWarp(vec2 center, vec4 inverseAxes, vec2 translation,
                               vec4 knots, float unit,
                               vec4 c0, vec4 c1, vec4 c2, vec4 c3, vec4 c4) {
            vec2 p = destCoord();
            vec2 v = vec2(dot(inverseAxes.xy, p), dot(inverseAxes.zw, p)) + translation;
            float radius = length(v);
            float start = 0.0;
            vec4 coeff = c0;
            if (radius >= knots.x) { start = knots.x; coeff = c1; }
            if (radius >= knots.y) { start = knots.y; coeff = c2; }
            if (radius >= knots.z) { start = knots.z; coeff = c3; }
            if (radius >= knots.w) { start = knots.w; coeff = c4; }
            float t = radius - start;
            float delta = coeff.x + t * (coeff.y + t * (coeff.z + t * coeff.w));
            float scale = radius > unit ? 1.0 + delta / max(radius, unit) : 1.0;
            return center + v * scale;
        }
        """)

    /// Compose inverse orientation and the radial map for a single resample.
    func warp(_ source: CIImage, extent: CGRect, inverse: CGAffineTransform) -> CIImage? {
        guard let kernel = Self.warpKernel else { return nil }
        var padded = segments
        if let end = segments.last, padded.count == 4 { padded.append(end) }
        guard padded.count == 5 else { return nil }
        let dx = sourceSize.width / 2, dy = sourceSize.height / 2
        let cx = canvasSize.width / 2, cy = canvasSize.height / 2
        var arguments: [Any] = [
            CIVector(x: dx, y: dy),
            CIVector(x: inverse.a, y: inverse.c, z: inverse.b, w: inverse.d),
            CIVector(x: inverse.tx - cx, y: inverse.ty - cy),
            CIVector(x: padded[1].start, y: padded[2].start, z: padded[3].start, w: padded[4].start),
            NSNumber(value: unit)
        ]
        for segment in padded {
            arguments.append(CIVector(x: segment.value - segment.start, y: segment.slope - 1,
                                      z: segment.quadratic, w: segment.cubic))
        }
        // Bound each polynomial's displacement with the absolute sum of its
        // terms over its interval, including corners outside the last knot.
        let radius = hypot(extent.width, extent.height) / 2
        var margin = 0.0
        for (i, segment) in segments.enumerated() {
            let end = i + 1 < segments.count ? segments[i + 1].start : radius
            let length = max(0, end - segment.start)
            let high = abs(segment.quadratic) + length * abs(segment.cubic)
            let displacement = abs(segment.value - segment.start) + length * (abs(segment.slope - 1) + length * high)
            margin = max(margin, displacement)
        }
        let pad = ceil(margin) + 2
        return kernel.apply(extent: extent, roiCallback: { _, rect in
            rect.applying(inverse).offsetBy(dx: dx - cx, dy: dy - cy).insetBy(dx: -pad, dy: -pad)
        }, image: source, arguments: arguments)
    }
}
