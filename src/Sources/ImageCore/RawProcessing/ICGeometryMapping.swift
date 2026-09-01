import CoreGraphics
import CoreImage

/// Shared source/output geometry used by ImageCore and viewer interaction tools.
/// Points exposed by this type use the viewer's normalized top-left coordinate system.
public struct ICGeometryMapping {
    public let sourceSize: CGSize
    public let outputSize: CGSize
    public let cropPixelRect: CGRect

    private let sourceToRotated: CGAffineTransform
    private let rotatedToSource: CGAffineTransform
    private let rotatedSize: CGSize

    public init(
        sourceSize: CGSize,
        rotationDegrees: Double = 0,
        cropRect: CGRect = .zero,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false
    ) {
        let width = max(1, sourceSize.width)
        let height = max(1, sourceSize.height)
        self.sourceSize = CGSize(width: width, height: height)

        // Capture One stores positive rotation values for clockwise turns. Core Image
        // uses the mathematical, counter-clockwise direction in its bottom-left space.
        let radians = CGFloat(-rotationDegrees * .pi / 180)
        let cosine = cos(radians)
        let sine = sin(radians)
        let centerX = width * 0.5
        let centerY = height * 0.5
        let scaleX: CGFloat = flipHorizontal ? -1 : 1
        let scaleY: CGFloat = flipVertical ? -1 : 1
        let flipOffsetX: CGFloat = flipHorizontal ? width : 0
        let flipOffsetY: CGFloat = flipVertical ? height : 0

        var transform = CGAffineTransform(
            a: cosine * scaleX,
            b: sine * scaleX,
            c: -sine * scaleY,
            d: cosine * scaleY,
            tx: cosine * (flipOffsetX - centerX) - sine * (flipOffsetY - centerY) + centerX,
            ty: sine * (flipOffsetX - centerX) + cosine * (flipOffsetY - centerY) + centerY
        )

        let corners = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: width, y: 0),
            CGPoint(x: 0, y: height),
            CGPoint(x: width, y: height)
        ].map { $0.applying(transform) }
        let minX = Self.snap(corners.map(\.x).min() ?? 0)
        let minY = Self.snap(corners.map(\.y).min() ?? 0)
        let maxX = Self.snap(corners.map(\.x).max() ?? width)
        let maxY = Self.snap(corners.map(\.y).max() ?? height)
        transform.tx -= minX
        transform.ty -= minY
        sourceToRotated = transform
        rotatedToSource = transform.inverted()
        rotatedSize = CGSize(width: max(1, maxX - minX), height: max(1, maxY - minY))

        let normalizedCrop = Self.normalizedCrop(cropRect)
        let pixelCrop = CGRect(
            x: normalizedCrop.minX * rotatedSize.width,
            y: (1 - normalizedCrop.maxY) * rotatedSize.height,
            width: normalizedCrop.width * rotatedSize.width,
            height: normalizedCrop.height * rotatedSize.height
        )
        cropPixelRect = pixelCrop
        outputSize = pixelCrop.size
    }

    public static func hasEffectiveCrop(_ rect: CGRect) -> Bool {
        let crop = normalizedCrop(rect)
        return abs(crop.minX) > 0.000_001
            || abs(crop.minY) > 0.000_001
            || abs(crop.width - 1) > 0.000_001
            || abs(crop.height - 1) > 0.000_001
    }

    /// Applies flips, clockwise rotation and the normalized crop, rebasing the output at zero.
    public func apply(to image: CIImage) -> CIImage {
        let normalizedInput = image.transformed(by: CGAffineTransform(
            translationX: -image.extent.minX,
            y: -image.extent.minY
        ))
        let rotated = normalizedInput
            .transformed(by: sourceToRotated)
            .cropped(to: CGRect(origin: .zero, size: rotatedSize))
        return rotated
            .cropped(to: cropPixelRect)
            .transformed(by: CGAffineTransform(
                translationX: -cropPixelRect.minX,
                y: -cropPixelRect.minY
            ))
            .cropped(to: CGRect(origin: .zero, size: outputSize))
    }

    /// Converts a point on the rendered/cropped image back into source-image space.
    public func sourceNormalizedPoint(fromOutputNormalizedPoint point: CGPoint) -> CGPoint? {
        guard Self.containsNormalized(point) else { return nil }
        let outputPixel = CGPoint(
            x: point.x * outputSize.width + cropPixelRect.minX,
            y: (1 - point.y) * outputSize.height + cropPixelRect.minY
        )
        let sourcePixel = outputPixel.applying(rotatedToSource)
        let normalized = CGPoint(
            x: sourcePixel.x / sourceSize.width,
            y: 1 - sourcePixel.y / sourceSize.height
        )
        guard Self.containsNormalized(normalized, tolerance: 0.000_001) else { return nil }
        return CGPoint(x: Self.clamp(normalized.x), y: Self.clamp(normalized.y))
    }

    /// Converts a source-space point into the rendered/cropped image coordinate system.
    public func outputNormalizedPoint(fromSourceNormalizedPoint point: CGPoint) -> CGPoint? {
        guard Self.containsNormalized(point) else { return nil }
        let sourcePixel = CGPoint(
            x: point.x * sourceSize.width,
            y: (1 - point.y) * sourceSize.height
        )
        let rotatedPixel = sourcePixel.applying(sourceToRotated)
        guard cropPixelRect.insetBy(dx: -0.000_001, dy: -0.000_001).contains(rotatedPixel) else {
            return nil
        }
        let normalized = CGPoint(
            x: (rotatedPixel.x - cropPixelRect.minX) / outputSize.width,
            y: 1 - (rotatedPixel.y - cropPixelRect.minY) / outputSize.height
        )
        return CGPoint(x: Self.clamp(normalized.x), y: Self.clamp(normalized.y))
    }

    private static func normalizedCrop(_ rect: CGRect) -> CGRect {
        guard rect.width > 0, rect.height > 0,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let crop = rect.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !crop.isNull, crop.width > 0, crop.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        return crop
    }

    private static func containsNormalized(_ point: CGPoint, tolerance: CGFloat = 0) -> Bool {
        point.x >= -tolerance && point.x <= 1 + tolerance
            && point.y >= -tolerance && point.y <= 1 + tolerance
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        max(0, min(1, value))
    }

    private static func snap(_ value: CGFloat) -> CGFloat {
        let rounded = value.rounded()
        return abs(value - rounded) < 0.000_000_1 ? rounded : value
    }
}
