import CoreGraphics
import Foundation

/// Original Raw2Canvas/Canvas2Raw for square sensor pixels, a centered lens
/// and no keystone. Raw and engine canvas points are unflipped pixels
/// over full extents, NOT normalized fractions or pixel indices.
public struct NativeRawCanvasGeometry: Equatable {
    public enum Flip: Int, Equatable { case none = 0, horizontal = 1, vertical = 2 }

    public struct Orientation: Equatable {
        public let rotation: Float
        public let flip: Flip

        public init(rotation: Float, flip: Flip) {
            self.rotation = rotation
            self.flip = flip
        }

        package init(exif: Int32) {
            switch exif {
            case 2: self.init(rotation: 0, flip: .horizontal)
            case 3: self.init(rotation: 180, flip: .none)
            case 4: self.init(rotation: 0, flip: .vertical)
            case 5: self.init(rotation: 90, flip: .vertical)
            case 6: self.init(rotation: -90, flip: .none)
            case 7: self.init(rotation: -90, flip: .vertical)
            case 8: self.init(rotation: 90, flip: .none)
            default: self.init(rotation: 0, flip: .none)
            }
        }
    }

    public let rawSize: CGSize
    public let canvasSize: CGSize
    public let rotation: Float
    public let flip: Flip
    private let cosine: Double
    private let sine: Double
    private let minX: Double
    private let minY: Double
    private let width: Double
    private let height: Double

    let lens: LensDistortionGeometry?

    public init?(rawWidth: Int, rawHeight: Int, rotation: Float = 0, flip: Flip = .none,
                 profile: LensDistortionProfile? = nil, distortion: Float = 0,
                 hideDistortedAreas: Bool = false) {
        guard rawWidth > 0, rawHeight > 0, rawWidth <= Int(Int32.max), rawHeight <= Int(Int32.max),
              rotation.isFinite else { return nil }
        // ImageCore 0x159be6c..0x159be88 widens the POD Float, then multiplies
        // by this exact Double. pi/180 incorrectly snaps native near-zero corners.
        let angle = Double(rotation) * Double(bitPattern: 0x3f91df46a1fae711)
        let c = cos(angle), s = sin(angle)
        let source = CGSize(width: rawWidth, height: rawHeight)
        let lens = LensDistortionGeometry(profile: profile, amount: distortion, sourceSize: source)
        guard distortion == 0 || lens != nil else { return nil }
        self.lens = lens
        let w = Double(lens?.canvasSize.width ?? source.width)
        let h = Double(lens?.canvasSize.height ?? source.height)
        let xs = [0, c * w, -s * h, c * w - s * h]
        let ys = [0, s * w, c * h, s * w + c * h]
        let x0, y0, canvasWidth, canvasHeight: Double
        if let lens {
            // The rotated bounds surround the curved sensor edges, not
            // the four corners of an already expanded bounding rectangle.
            let bounds = lens.rotatedBounds(cosine: c, sine: s, hideDistortedAreas: hideDistortedAreas)
            canvasWidth = bounds.width
            canvasHeight = bounds.height
            x0 = (c * w - s * h - canvasWidth) / 2
            y0 = (s * w + c * h - canvasHeight) / 2
        } else {
            x0 = xs.min()!
            y0 = ys.min()!
            canvasWidth = xs.max()! - x0
            canvasHeight = ys.max()! - y0
        }
        rawSize = source
        canvasSize = CGSize(width: CGFloat(Float(canvasWidth)), height: CGFloat(Float(canvasHeight)))
        self.rotation = rotation; self.flip = flip
        cosine = c; sine = s; minX = x0; minY = y0
        width = canvasWidth; height = canvasHeight
    }

    /// Affine stage only, after any radial correction. Renderers apply
    /// this to a bottom-left, zero-origin image without Float32 rounding.
    public var rawToCanvasTransform: CGAffineTransform {
        let sx = flip == .horizontal ? -1.0 : 1.0
        let sy = flip == .vertical ? -1.0 : 1.0
        return CGAffineTransform(a: sx * cosine, b: sy * sine, c: -sx * sine, d: sy * cosine,
                                 tx: flip == .horizontal ? width + minX : -minX,
                                 ty: flip == .vertical ? height + minY : -minY)
    }

    public func canvasPoint(fromRawPoint point: CGPoint) -> CGPoint? {
        guard let (x, y) = Self.nativePair(point) else { return nil }
        let point = lens?.correctedPoint(CGPoint(x: x, y: y)) ?? CGPoint(x: x, y: y)
        let u = cosine * point.x - sine * point.y - minX
        let v = sine * point.x + cosine * point.y - minY
        return Self.output(flip == .horizontal ? width - u : u, flip == .vertical ? height - v : v)
    }

    public func rawPoint(fromCanvasPoint point: CGPoint) -> CGPoint? {
        guard let (x, y) = Self.nativePair(point) else { return nil }
        // Original canvas2warp uses the Double offset from the canvas
        // center, then warp2raw adds back the raw optic center (0x159e61c).
        // A corner-origin inverse loses the original near-zero Float bits.
        let u = x - width / 2, v = y - height / 2
        let centeredX = flip == .horizontal ? -u : u
        let centeredY = flip == .vertical ? -v : v
        let size = lens?.canvasSize ?? rawSize
        let corrected = CGPoint(x: cosine * centeredX + sine * centeredY + Double(size.width) / 2,
                                y: cosine * centeredY - sine * centeredX + Double(size.height) / 2)
        let raw = lens?.sourcePoint(corrected) ?? corrected
        return Self.output(raw.x, raw.y)
    }

    /// VariantGeometryTransformer uses canvasHeight - y, with no raw Y flip.
    public func rawPoint(fromTopLeftCanvasPoint point: CGPoint) -> CGPoint? {
        rawPoint(fromCanvasPoint: CGPoint(x: point.x, y: canvasSize.height - point.y))
    }

    public func topLeftCanvasPoint(fromRawPoint point: CGPoint) -> CGPoint? {
        guard let canvas = canvasPoint(fromRawPoint: point) else { return nil }
        return CGPoint(x: canvas.x, y: canvasSize.height - canvas.y)
    }

    /// The analysis image's normalized space (the full canvas, origin top
    /// left): the auto-source search (RetouchEngine) takes and returns its
    /// points there. The raw pixel is the Cover's top-down scanline space,
    /// so the bridge composes the raw<->canvas transform with the scanline
    /// flip the viewer-point paths use.
    public func normalizedImagePoint(fromRawPixel point: NativeCoverArrow.Point) -> CGPoint? {
        let framePoint = CGPoint(x: CGFloat(point.x), y: rawSize.height - CGFloat(point.y))
        guard let canvas = topLeftCanvasPoint(fromRawPoint: framePoint),
              canvasSize.width > 0, canvasSize.height > 0 else { return nil }
        let normalized = CGPoint(x: canvas.x / canvasSize.width, y: canvas.y / canvasSize.height)
        return normalized.x.isFinite && normalized.y.isFinite ? normalized : nil
    }

    public func rawPixel(fromNormalizedImagePoint point: CGPoint) -> NativeCoverArrow.Point? {
        let canvas = CGPoint(x: point.x * canvasSize.width, y: point.y * canvasSize.height)
        guard let framePoint = rawPoint(fromTopLeftCanvasPoint: canvas) else { return nil }
        return NativeCoverArrow.Point(x: Float(framePoint.x),
                                      y: Float(rawSize.height - framePoint.y))
    }

    private static func nativePair(_ point: CGPoint) -> (Double, Double)? {
        let x = Float(point.x), y = Float(point.y)
        return x.isFinite && y.isFinite ? (Double(x), Double(y)) : nil
    }

    private static func output(_ x: Double, _ y: Double) -> CGPoint? {
        let a = Float(x), b = Float(y)
        return a.isFinite && b.isFinite ? CGPoint(x: CGFloat(a), y: CGFloat(b)) : nil
    }
}
