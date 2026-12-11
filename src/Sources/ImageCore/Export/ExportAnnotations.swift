import CoreGraphics
import CoreText
import Foundation

/// Value snapshot of the annotations and their source grid when an export is queued.
package struct ExportAnnotations {
    private struct Stroke {
        let points: [CGPoint]
        let color: String
        let width: CGFloat
    }

    private struct Note {
        let text: String
        let position: CGPoint
    }

    struct Raster {
        let image: CGImage
        /// Layer rectangle in PSD and viewer coordinates (origin at the top left).
        let bounds: CGRect

        func cropped(to region: CGRect) throws -> Raster? {
            let clipped = bounds.intersection(region)
            guard !clipped.isEmpty, !clipped.isNull else { return nil }
            if clipped == bounds { return self }
            let local = clipped.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            guard let image = image.cropping(to: local) else { throw PSDWriter.Error.renderFailed }
            return Raster(image: image, bounds: clipped)
        }

        func composite(over background: CGImage, at origin: CGPoint = .zero) throws -> CGImage {
            let space = background.colorSpace ?? CGColorSpaceCreateDeviceRGB()
            let depth = background.bitsPerComponent
            var info = CGImageAlphaInfo.premultipliedLast.rawValue
            if depth == 16 { info |= CGBitmapInfo.byteOrder16Little.rawValue }
            guard let context = CGContext(data: nil, width: background.width, height: background.height,
                                          bitsPerComponent: depth, bytesPerRow: 0, space: space, bitmapInfo: info) else {
                throw PSDWriter.Error.renderFailed
            }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(background, in: CGRect(x: 0, y: 0, width: background.width, height: background.height))
            context.setBlendMode(.normal)
            context.draw(image, in: CGRect(x: bounds.minX - origin.x, y: origin.y + CGFloat(background.height) - bounds.maxY,
                                           width: bounds.width, height: bounds.height))
            guard let result = context.makeImage() else { throw PSDWriter.Error.renderFailed }
            return result
        }
    }

    struct Drawing {
        let bounds: CGRect
        let canvasHeight: CGFloat
        let colorSpace: CGColorSpace
        let draw: (CGContext) -> Void

        func raster(in region: CGRect) throws -> Raster? {
            let clipped = bounds.intersection(region)
            guard !clipped.isEmpty, !clipped.isNull else { return nil }
            guard let context = CGContext(data: nil, width: Int(clipped.width), height: Int(clipped.height),
                                          bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw PSDWriter.Error.renderFailed
            }
            context.translateBy(x: -clipped.minX, y: clipped.maxY - canvasHeight)
            draw(context)
            guard let rendered = context.makeImage() else { throw PSDWriter.Error.renderFailed }
            return Raster(image: rendered, bounds: clipped)
        }
    }

    private let strokes: [Stroke]
    private let notes: [Note]
    private let sourceSize: CGSize
    let separateLayer: Bool

    package init(annotations: MCAnnotations, sourceSize: CGSize, separateLayer: Bool) {
        strokes = annotations.lines.map { Stroke(points: $0.points, color: $0.colorHex, width: $0.width) }
        notes = annotations.notes.map { Note(text: $0.text, position: $0.position) }
        self.sourceSize = sourceSize
        self.separateLayer = separateLayer
    }

    func rasterize(settings: IC_ProcessSettings, fallbackSourceSize: CGSize, size: CGSize) throws -> Raster? {
        try drawing(settings: settings, fallbackSourceSize: fallbackSourceSize, size: size)?
            .raster(in: CGRect(origin: .zero, size: size))
    }

    func drawing(settings: IC_ProcessSettings, fallbackSourceSize: CGSize, size: CGSize) -> Drawing? {
        let source = sourceSize.width > 0 && sourceSize.height > 0 ? sourceSize : fallbackSourceSize
        let mapping = ICGeometryMapping(sourceSize: source, settings: settings)
        let scale = min(size.width / mapping.outputSize.width, size.height / mapping.outputSize.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let frame = CGRect(origin: .zero, size: size)
        func position(_ point: CGPoint) -> CGPoint? {
            // The viewer stores new points normalized and legacy notes or strokes in pixels.
            let normalized = (0...1).contains(point.x) && (0...1).contains(point.y)
                ? point : CGPoint(x: point.x / source.width, y: point.y / source.height)
            guard let mapped = mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: normalized) else { return nil }
            return CGPoint(x: mapped.x * size.width, y: size.height - mapped.y * size.height)
        }

        let shapes: [(path: CGPath, color: CGColor)] = strokes.compactMap { stroke in
            let points = stroke.points.compactMap(position)
            guard let first = points.first, stroke.width.isFinite, stroke.width > 0,
                  let color = Self.color(stroke.color, in: space), color.alpha > 0 else { return nil }
            let width = max(0.5, stroke.width * scale)
            if points.count == 1 {
                let dot = CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width)
                return (CGPath(ellipseIn: dot, transform: nil), color)
            }
            let path = CGMutablePath()
            path.addLines(between: points)
            return (path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10), color)
        }

        let font = CTFontCreateUIFontForLanguage(.system, max(4, 12 * scale), nil)
        let labelPadding = max(1, 4 * scale)
        let labels: [(lines: [CTLine], baseline: CGPoint, leading: CGFloat, box: CGRect)] = notes.compactMap { note in
            guard !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let center = position(note.position), let font else { return nil }
            let lines = note.text.components(separatedBy: .newlines).map { line in
                CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
                ]))
            }
            let width = lines.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) }.max() ?? 0
            let step = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
            let height = CGFloat(lines.count) * step
            let box = CGRect(x: center.x - width / 2 - labelPadding, y: center.y - height / 2 - labelPadding,
                             width: width + 2 * labelPadding, height: height + 2 * labelPadding)
            let baseline = CGPoint(x: box.minX + labelPadding, y: box.maxY - labelPadding - CTFontGetAscent(font))
            return (lines, baseline, step, box)
        }

        var bounds = CGRect.null
        for shape in shapes { bounds = bounds.union(shape.path.boundingBoxOfPath) }
        for label in labels { bounds = bounds.union(label.box) }
        bounds = bounds.integral.intersection(frame)
        guard !bounds.isEmpty, !bounds.isNull else { return nil }
        let topLeft = CGRect(x: bounds.minX, y: size.height - bounds.maxY,
                             width: bounds.width, height: bounds.height)
        return Drawing(bounds: topLeft, canvasHeight: size.height, colorSpace: space) { context in
            for shape in shapes {
                context.setFillColor(shape.color)
                context.addPath(shape.path)
                context.fillPath()
            }
            for label in labels {
                context.setFillColor(red: 1, green: 0.94, blue: 0.3, alpha: 0.8)
                context.fill(label.box)
                context.textMatrix = .identity
                for (index, line) in label.lines.enumerated() {
                    context.textPosition = CGPoint(x: label.baseline.x, y: label.baseline.y - CGFloat(index) * label.leading)
                    CTLineDraw(line, context)
                }
            }
        }
    }

    private static func color(_ hex: String, in space: CGColorSpace) -> CGColor? {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : hex[...]
        guard let value = UInt32(digits, radix: 16) else { return nil }
        var rgb = value
        let alpha: CGFloat
        switch digits.count {
        case 3:
            rgb = ((value >> 8) * 17 << 16) | ((value >> 4 & 15) * 17 << 8) | ((value & 15) * 17)
            alpha = 1
        case 6:
            alpha = 1
        case 8:
            rgb = value >> 8
            alpha = CGFloat(value & 255) / 255
        default:
            return nil
        }
        return CGColor(colorSpace: space, components: [
            CGFloat(rgb >> 16) / 255, CGFloat(rgb >> 8 & 255) / 255, CGFloat(rgb & 255) / 255, alpha
        ])
    }
}
