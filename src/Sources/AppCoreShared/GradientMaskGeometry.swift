import Foundation
import ImageCore

/// Bridges native pixel-coordinate parameters and source-normalized editing tools.
/// Coverage always comes from the independently verified native Float32 evaluator,
/// never Core Image's linear/radial gradient filters.
public enum GradientMaskGeometry {
    public struct Dimensions {
        public let width: Int
        public let height: Int
        public init(width: Int, height: Int) { self.width = width; self.height = height }
    }

    public static func dimensions(layer: LayerBase, image: ImageBase?) throws -> Dimensions {
        if layer.maskWidth > 0, layer.maskHeight > 0 {
            return Dimensions(width: layer.maskWidth, height: layer.maskHeight)
        }
        guard let size = image?.size, size.width.isFinite, size.height.isFinite,
              size.width >= 1, size.height >= 1,
              size.width <= CGFloat(Int32.max), size.height <= CGFloat(Int32.max) else {
            throw failure("Gradient masks require the original image dimensions.")
        }
        return Dimensions(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
    }

    public static func hydrate(_ layer: LayerBase, parameters: NativeMaskArchive.ProceduralParameters?) throws {
        layer.nativeProceduralParameters = parameters
        layer.linearGradient = nil
        layer.radialGradient = nil
        guard let parameters else { return }
        let size = Dimensions(width: layer.maskWidth, height: layer.maskHeight)
        guard size.width > 0, size.height > 0 else { throw failure("Procedural mask dimensions are missing.") }
        switch parameters.kind {
        case .linear: layer.linearGradient = try linear(parameters, dimensions: size)
        case .radial: layer.radialGradient = try radial(parameters, dimensions: size)
        case .constant: break
        }
    }

    public static func parameters(for layer: LayerBase, dimensions: Dimensions) throws -> NativeMaskArchive.ProceduralParameters? {
        guard layer.linearGradient == nil || layer.radialGradient == nil else {
            throw failure("A mask cannot have both linear and radial geometry.")
        }
        if let gradient = layer.linearGradient {
            return try parameters(linear: gradient, dimensions: dimensions, previous: layer.nativeProceduralParameters)
        }
        if let gradient = layer.radialGradient {
            return try parameters(radial: gradient, dimensions: dimensions, previous: layer.nativeProceduralParameters)
        }
        return layer.nativeProceduralParameters?.kind == .constant ? layer.nativeProceduralParameters : nil
    }

    public static func parameters(linear gradient: LinearGradientMask, dimensions: Dimensions,
                                  previous: NativeMaskArchive.ProceduralParameters? = nil) throws -> NativeMaskArchive.ProceduralParameters {
        try validate(dimensions)
        guard [gradient.start.x, gradient.start.y, gradient.end.x, gradient.end.y,
               gradient.middle.x, gradient.middle.y].allSatisfy(\.isFinite) else {
            throw failure("Gradient coordinates must be finite.")
        }
        var preservedMidpoint: UInt32?
        if let previous, previous.kind == .linear {
            let old = try linear(previous, dimensions: dimensions)
            if old == gradient { return previous }
            let dx = gradient.start.x - old.start.x, dy = gradient.start.y - old.start.y
            let translated = abs(gradient.end.x - old.end.x - dx) < 1e-12
                && abs(gradient.end.y - old.end.y - dy) < 1e-12
                && abs(gradient.middle.x - old.middle.x - dx) < 1e-12
                && abs(gradient.middle.y - old.middle.y - dy) < 1e-12
            if translated { preservedMidpoint = try words(previous.data, count: 5)[4] }
        }
        let width = Double(dimensions.width), height = Double(dimensions.height)
        // UI start is 100%, end is 0%; native p0 is 0%, p1 is 100%.
        let x0 = Double(gradient.end.x) * width, y0 = Double(gradient.end.y) * height
        let x1 = Double(gradient.start.x) * width, y1 = Double(gradient.start.y) * height
        let dx = x1 - x0, dy = y1 - y0
        let length = dx * dx + dy * dy
        let projection = length > 0
            ? ((Double(gradient.middle.x) * width - x0) * dx
               + (Double(gradient.middle.y) * height - y0) * dy) / length : 0.5
        let values = [x0, y0, x1, y1, projection].map(Float.init)
        guard values.allSatisfy(\.isFinite) else { throw failure("Gradient coordinates exceed native Float32 storage.") }
        // TODO(native lifecycle parity): new native gradients derive their dither
        // seed from a transient mask-cache ID. Use a stable nonzero seed until that
        // allocator is reconstructed; loaded roots retain their exact saved seed.
        var bits = values.map(\.bitPattern)
        if let preservedMidpoint { bits[4] = preservedMidpoint }
        return .init(kind: .linear, data: encode(bits), randomSeed: previous?.randomSeed ?? 1)
    }

    public static func parameters(radial gradient: RadialGradientMask, dimensions: Dimensions,
                                  previous: NativeMaskArchive.ProceduralParameters? = nil) throws -> NativeMaskArchive.ProceduralParameters {
        try validate(dimensions)
        guard [Double(gradient.center.x), Double(gradient.center.y), Double(gradient.radius.width),
               Double(gradient.radius.height), gradient.rotation, gradient.feather].allSatisfy(\.isFinite),
              gradient.radius.width >= 0, gradient.radius.height >= 0 else {
            throw failure("Radial gradient coordinates and diameters must be finite and nonnegative.")
        }
        let old = try previous.flatMap { $0.kind == .radial ? try radial($0, dimensions: dimensions) : nil }
        if let previous, old == gradient { return previous }
        let centerX = Float(gradient.center.x * CGFloat(dimensions.width))
        let centerY = Float(gradient.center.y * CGFloat(dimensions.height))
        var values: [Float]
        var flag: UInt32 = gradient.isInverted ? 1 : 0
        var rotatesCorrectedAxes = false
        if let previous, let old, old.rotation != gradient.rotation {
            let axes = try floats(Data(previous.data.prefix(28)), count: 7)
            rotatesCorrectedAxes = max(axes[2] * axes[2] + axes[3] * axes[3],
                                      axes[4] * axes[4] + axes[5] * axes[5]) < 1
        }
        if let previous, let old, old.isInverted == gradient.isInverted {
            flag = try words(previous.data, count: 8)[7]
        }
        if let previous, let old, old.radius == gradient.radius, !rotatesCorrectedAxes {
            // Translation/feather/rotation edits retain native nonorthogonal axes.
            // Unedited fields must retain even tiny ratios and signed-zero bits.
            let words = try words(previous.data, count: 8)
            values = words.prefix(7).map(Float.init(bitPattern:))
            if old.center.x != gradient.center.x { values[0] = centerX }
            if old.center.y != gradient.center.y { values[1] = centerY }
            if old.feather != gradient.feather { values[6] = Float(1 - gradient.feather) }
            if old.rotation != gradient.rotation {
                let radians = (gradient.rotation - old.rotation) * .pi / 180
                for index in [2, 4] {
                    let x = Double(values[index]), y = Double(values[index + 1])
                    values[index] = Float(x * cos(radians) - y * sin(radians))
                    values[index + 1] = Float(x * sin(radians) + y * cos(radians))
                }
            }
        } else {
            let radians = gradient.rotation * .pi / 180
            let xRadius = Double(gradient.radius.width) * Double(dimensions.width) / 2
            let yRadius = Double(gradient.radius.height) * Double(dimensions.height) / 2
            values = [centerX, centerY, Float(xRadius * cos(radians)), Float(xRadius * sin(radians)),
                      Float(-yRadius * sin(radians)), Float(yRadius * cos(radians)), Float(1 - gradient.feather)]
            if rotatesCorrectedAxes {
                // Rotate the EFFECTIVE ellipse, not the pre-correction tiny axis:
                // native component replacement after rotation would change its angle.
                // Float rounding at unit radius must not re-enter that branch.
                let squared = values[2] * values[2] + values[3] * values[3]
                if squared > 0, squared < 1 {
                    let scale = (1 / sqrt(squared)).nextUp
                    values[2] *= scale; values[3] *= scale
                }
            }
            // TODO(native UI parity): prove arbitrary axis-handle resizing under
            // native modifiers; authored ellipses are orthogonal, not invented skew.
        }
        if let previous, let old {
            let raw = try words(previous.data, count: 8)
            if old.center.x == gradient.center.x { values[0] = Float(bitPattern: raw[0]) }
            if old.center.y == gradient.center.y { values[1] = Float(bitPattern: raw[1]) }
            if old.feather == gradient.feather { values[6] = Float(bitPattern: raw[6]) }
        }
        guard values.allSatisfy(\.isFinite) else { throw failure("Gradient coordinates exceed native Float32 storage.") }
        return .init(kind: .radial, data: encode(values.map(\.bitPattern) + [flag]), randomSeed: previous?.randomSeed ?? 1)
    }

    public static func linear(_ parameters: NativeMaskArchive.ProceduralParameters,
                              dimensions: Dimensions) throws -> LinearGradientMask {
        try validate(dimensions)
        guard parameters.kind == .linear else { throw failure("Not a linear gradient.") }
        let p = try floats(parameters.data, count: 5)
        let width = CGFloat(dimensions.width), height = CGFloat(dimensions.height)
        let start = CGPoint(x: CGFloat(p[2]) / width, y: CGFloat(p[3]) / height)
        let end = CGPoint(x: CGFloat(p[0]) / width, y: CGFloat(p[1]) / height)
        let midpoint = CGFloat(min(max(p[4], Float(bitPattern: 0x3ba3d70a)), Float(bitPattern: 0x3f7eb852)))
        var gradient = LinearGradientMask(start: start, end: end,
            middle: CGPoint(x: end.x + (start.x - end.x) * midpoint, y: end.y + (start.y - end.y) * midpoint))
        gradient.isAsymmetrical = p[4] < 0.49 || p[4] > 0.51
        return gradient
    }

    public static func radial(_ parameters: NativeMaskArchive.ProceduralParameters,
                              dimensions: Dimensions) throws -> RadialGradientMask {
        try validate(dimensions)
        guard parameters.kind == .radial else { throw failure("Not a radial gradient.") }
        let raw = try words(parameters.data, count: 8)
        let p = try floats(Data(parameters.data.prefix(28)), count: 7)
        // DrawRadialGradientGrey8 0x124c754...888: the larger vector fixes
        // the outer axis. The second vector is a point ON the ellipse, not
        // necessarily a perpendicular semiaxis. Recover the displayed ellipse
        // without changing its authoritative raw native parameters.
        let aa = Double(p[2]) * Double(p[2]) + Double(p[3]) * Double(p[3])
        let bb = Double(p[4]) * Double(p[4]) + Double(p[5]) * Double(p[5])
        var ax = Double(bb > aa ? p[4] : p[2]), ay = Double(bb > aa ? p[5] : p[3])
        let bx = Double(bb > aa ? p[2] : p[4]), by = Double(bb > aa ? p[3] : p[5])
        if ax * ax + ay * ay < 1 {
            if abs(ax) < abs(ay) { ay = ay < 0 ? -1 : 1 }
            else { ax = ax < 0 ? -1 : 1 }
        }
        let length = ax * ax + ay * ay
        let parallel = (bx * ax + by * ay) / sqrt(length)
        let perpendicular = (by * ax - bx * ay) / sqrt(length)
        let numerator = 1 - parallel * parallel / length
        var inverseMinor = 1 / length
        if numerator > inverseMinor * perpendicular * perpendicular {
            inverseMinor = inverseMinor * 10000
            if numerator < inverseMinor * perpendicular * perpendicular {
                inverseMinor = numerator / (perpendicular * perpendicular)
            }
        }
        guard length.isFinite, inverseMinor.isFinite, length > 0, inverseMinor > 0 else {
            throw failure("Radial geometry cannot be represented by finite editing handles.")
        }
        return RadialGradientMask(center: CGPoint(x: CGFloat(p[0]) / CGFloat(dimensions.width),
                                                  y: CGFloat(p[1]) / CGFloat(dimensions.height)),
            radius: CGSize(width: 2 * sqrt(length) / Double(dimensions.width),
                           height: 2 / sqrt(inverseMinor) / Double(dimensions.height)),
            rotation: atan2(ay, ax) * 180 / .pi, feather: 1 - Double(p[6]), isInverted: raw[7] != 0)
    }

    private static func validate(_ size: Dimensions) throws {
        guard size.width > 0, size.height > 0, size.width <= Int(Int32.max), size.height <= Int(Int32.max) else {
            throw failure("Gradient mask dimensions are invalid.")
        }
    }

    private static func floats(_ data: Data, count: Int) throws -> [Float] {
        let result = try words(data, count: count).map(Float.init(bitPattern:))
        guard result.allSatisfy(\.isFinite) else { throw failure("Native gradient coordinates must be finite.") }
        return result
    }

    private static func words(_ data: Data, count: Int) throws -> [UInt32] {
        guard data.count == count * 4 else { throw failure("Native gradient parameter length is invalid.") }
        let bytes = Array(data)
        return (0..<count).map { i in (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[i * 4 + $1]) << ($1 * 8) } }
    }

    private static func encode(_ values: [UInt32]) -> Data {
        Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeGradientMask", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
