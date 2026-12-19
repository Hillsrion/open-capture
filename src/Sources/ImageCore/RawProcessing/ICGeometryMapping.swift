import CoreGraphics
import CoreImage

/// Shared source/output geometry used by ImageCore and viewer interaction tools.
/// Points exposed by this type use the viewer's normalized top-left coordinate system.
public struct ICGeometryMapping {
    public let sourceSize: CGSize
    public let outputSize: CGSize
    public let cropPixelRect: CGRect

    var mapsPixelAxes: Bool {
        let tolerance: CGFloat = 0.000_001
        let aligned = abs(sourceToRotated.b) < tolerance && abs(sourceToRotated.c) < tolerance
        let transposed = abs(sourceToRotated.a) < tolerance && abs(sourceToRotated.d) < tolerance
        return lens == nil && !appliesPerspective && (aligned || transposed)
    }

    private let lens: LensDistortionGeometry?
    private let sourceToRotated: CGAffineTransform
    private let rotatedToSource: CGAffineTransform
    private let rotatedSize: CGSize
    private let perspective: ProjectiveTransform
    private let inversePerspective: ProjectiveTransform
    private let unclippedInversePerspective: ProjectiveTransform?
    private let perspectiveCorners: PerspectiveCorners
    private let appliesPerspective: Bool

    public init(
        sourceSize: CGSize,
        rotationDegrees: Double = 0,
        cropRect: CGRect = .zero,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        keystoneTiltX: Double = 0,
        keystoneTiltY: Double = 0,
        keystoneAmount: Double = 100,
        keystoneAspect: Double = 0,
        keystoneSkew: Double = 0,
        keystoneFocalLength: Double = 35,
        nativeCanvasOrientation: NativeRawCanvasGeometry.Orientation? = nil,
        distortionProfile: LensDistortionProfile? = nil,
        distortion: Float = 0,
        hideDistortedAreas: Bool = true
    ) {
        let width = max(1, sourceSize.width)
        let height = max(1, sourceSize.height)
        self.sourceSize = CGSize(width: width, height: height)

        let radial = LensDistortionGeometry(profile: distortionProfile, amount: distortion, sourceSize: self.sourceSize)
        self.lens = radial
        let orientation = nativeCanvasOrientation.flatMap { $0.rotation.isFinite ? $0 : nil }
        if let orientation, let w = Int(exactly: width), let h = Int(exactly: height),
           let native = NativeRawCanvasGeometry(rawWidth: w, rawHeight: h, rotation: orientation.rotation, flip: orientation.flip,
                                                profile: distortionProfile, distortion: distortion,
                                                hideDistortedAreas: hideDistortedAreas) {
            sourceToRotated = native.rawToCanvasTransform
            rotatedSize = native.canvasSize
        } else {
            // UI-only legacy controls retain their clockwise/raw-axis semantics.
            let angle = orientation.map { $0.flip == .none ? -Double($0.rotation) : Double($0.rotation) } ?? rotationDegrees
            let corrected = radial?.canvasSize ?? self.sourceSize
            let fallback = Self.legacyRotation(width: corrected.width, height: corrected.height, rotationDegrees: angle,
                                               flipHorizontal: orientation.map { $0.flip == .horizontal } ?? flipHorizontal,
                                               flipVertical: orientation.map { $0.flip == .vertical } ?? flipVertical)
            if let radial {
                let bounds = radial.rotatedBounds(cosine: fallback.transform.a, sine: fallback.transform.b,
                                                  hideDistortedAreas: hideDistortedAreas)
                var transform = fallback.transform
                transform.tx += (bounds.width - fallback.size.width) / 2
                transform.ty += (bounds.height - fallback.size.height) / 2
                sourceToRotated = transform
                rotatedSize = bounds
            } else {
                sourceToRotated = fallback.transform
                rotatedSize = fallback.size
            }
        }
        rotatedToSource = sourceToRotated.inverted()

        let corners = Self.keystoneCorners(
            size: rotatedSize,
            tiltX: keystoneTiltX,
            tiltY: keystoneTiltY,
            amount: keystoneAmount,
            aspect: keystoneAspect,
            skew: keystoneSkew,
            focalLength: keystoneFocalLength
        )
        perspectiveCorners = corners
        perspective = ProjectiveTransform(
            bottomLeft: corners.bottomLeft,
            bottomRight: corners.bottomRight,
            topRight: corners.topRight,
            topLeft: corners.topLeft,
            sourceSize: rotatedSize
        )
        inversePerspective = perspective.inverted()
        unclippedInversePerspective = perspective.invertedIfPossible()
        appliesPerspective = Self.hasEffectiveKeystone(
            tiltX: keystoneTiltX,
            tiltY: keystoneTiltY,
            amount: keystoneAmount,
            aspect: keystoneAspect,
            skew: keystoneSkew
        )

        let normalizedCrop = Self.normalizedCrop(cropRect)
        // Both raw and developed files pass through normalized coordinates.
        // Remove floating-point drift before rounding fractional edges outward.
        let cropMinX = floor(Self.snap(normalizedCrop.minX * corners.size.width))
        let cropMinY = floor(Self.snap((1 - normalizedCrop.maxY) * corners.size.height))
        let cropMaxX = ceil(Self.snap(normalizedCrop.maxX * corners.size.width))
        let cropMaxY = ceil(Self.snap((1 - normalizedCrop.minY) * corners.size.height))
        let pixelCrop = CGRect(
            x: cropMinX,
            y: cropMinY,
            width: max(1, cropMaxX - cropMinX),
            height: max(1, cropMaxY - cropMinY)
        )
        if let radial, !Self.hasEffectiveCrop(cropRect), !appliesPerspective {
            let swap = abs(sourceToRotated.b) > 0.5
            let reset = swap ? CGSize(width: radial.resetSize.height, height: radial.resetSize.width) : radial.resetSize
            let orthogonal = min(abs(sourceToRotated.a), abs(sourceToRotated.b)) < 0.000001
            let target = hideDistortedAreas && orthogonal ? reset : corners.size
            let size = CGSize(width: max(1, target.width.rounded()), height: max(1, target.height.rounded()))
            cropPixelRect = CGRect(x: (corners.size.width - size.width) / 2,
                                   y: (corners.size.height - size.height) / 2,
                                   width: size.width, height: size.height)
        } else {
            cropPixelRect = pixelCrop
        }
        outputSize = cropPixelRect.size
    }

    /// Keep the image, mask overlay and tool coordinates on one settings path.
    public init(sourceSize: CGSize, settings: IC_ProcessSettings) {
        self.init(sourceSize: sourceSize, rotationDegrees: settings.geometry.rotation,
                  cropRect: settings.geometry.cropRect, flipHorizontal: settings.flipHorizontal,
                  flipVertical: settings.flipVertical, keystoneTiltX: Double(settings.geometry.keystoneTiltX),
                  keystoneTiltY: Double(settings.geometry.keystoneTiltY), keystoneAmount: Double(settings.geometry.keystoneAmount),
                  keystoneAspect: Double(settings.geometry.keystoneAspect), keystoneSkew: Double(settings.geometry.keystoneSkew),
                  keystoneFocalLength: Double(settings.geometry.keystoneFocalLength),
                  nativeCanvasOrientation: settings.geometry.nativeCanvasOrientation,
                  distortionProfile: settings.lensCorrection.distortionProfile,
                  distortion: settings.lensCorrection.distortion,
                  hideDistortedAreas: settings.lensCorrection.hideDistortedAreas)
    }

    private static func legacyRotation(width: CGFloat, height: CGFloat, rotationDegrees: Double,
                                       flipHorizontal: Bool, flipVertical: Bool) -> (transform: CGAffineTransform, size: CGSize) {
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

        let rotatedCorners = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: width, y: 0),
            CGPoint(x: 0, y: height),
            CGPoint(x: width, y: height)
        ].map { $0.applying(transform) }
        let minX = Self.snap(rotatedCorners.map(\.x).min() ?? 0)
        let minY = Self.snap(rotatedCorners.map(\.y).min() ?? 0)
        let maxX = Self.snap(rotatedCorners.map(\.x).max() ?? width)
        let maxY = Self.snap(rotatedCorners.map(\.y).max() ?? height)
        transform.tx -= minX
        transform.ty -= minY
        return (transform, CGSize(width: max(1, maxX - minX), height: max(1, maxY - minY)))
    }

    public static func hasEffectiveCrop(_ rect: CGRect) -> Bool {
        let crop = normalizedCrop(rect)
        return abs(crop.minX) > 0.000_001
            || abs(crop.minY) > 0.000_001
            || abs(crop.width - 1) > 0.000_001
            || abs(crop.height - 1) > 0.000_001
    }

    static func hasEffectiveOrientation(_ settings: IC_ProcessSettings) -> Bool {
        if let orientation = settings.geometry.nativeCanvasOrientation, orientation.rotation.isFinite {
            return orientation.rotation != 0 || orientation.flip != .none
        }
        return settings.flipHorizontal || settings.flipVertical || abs(settings.geometry.rotation) > 0.000_001
    }

    public static func hasEffectiveKeystone(
        tiltX: Double,
        tiltY: Double,
        amount: Double,
        aspect: Double,
        skew: Double
    ) -> Bool {
        guard abs(amount) > 0.000_001 else { return false }
        return abs(tiltX) > 0.000_001
            || abs(tiltY) > 0.000_001
            || abs(aspect) > 0.000_001
            || abs(skew) > 0.000_001
    }

    /// Applies flips, clockwise rotation and the normalized crop, rebasing the output at zero.
    public func apply(to image: CIImage) -> CIImage {
        let normalizedInput = image.transformed(by: CGAffineTransform(
            translationX: -image.extent.minX,
            y: -image.extent.minY
        ))
        let extent = CGRect(origin: .zero, size: rotatedSize)
        var rotated: CIImage
        if let lens {
            guard let corrected = lens.warp(normalizedInput, extent: extent, inverse: rotatedToSource) else {
                return .empty()
            }
            rotated = corrected
        } else {
            rotated = normalizedInput.transformed(by: sourceToRotated).cropped(to: extent)
        }
        if appliesPerspective {
            rotated = rotated.applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": CIVector(cgPoint: perspectiveCorners.topLeft),
                "inputTopRight": CIVector(cgPoint: perspectiveCorners.topRight),
                "inputBottomRight": CIVector(cgPoint: perspectiveCorners.bottomRight),
                "inputBottomLeft": CIVector(cgPoint: perspectiveCorners.bottomLeft)
            ]).cropped(to: CGRect(origin: .zero, size: perspectiveCorners.size))
        }
        return rotated
            .cropped(to: cropPixelRect)
            .transformed(by: CGAffineTransform(
                translationX: -cropPixelRect.minX,
                y: -cropPixelRect.minY
            ))
            .cropped(to: CGRect(origin: .zero, size: outputSize))
    }

    private func rawPixel(_ point: CGPoint) -> CGPoint {
        let corrected = point.applying(rotatedToSource)
        return lens?.sourcePoint(corrected) ?? corrected
    }

    private func rotateSourcePixel(_ point: CGPoint) -> CGPoint {
        (lens?.correctedPoint(point) ?? point).applying(sourceToRotated)
    }

    /// Converts a point on the rendered/cropped image back into source-image space.
    public func sourceNormalizedPoint(fromOutputNormalizedPoint point: CGPoint) -> CGPoint? {
        guard Self.containsNormalized(point) else { return nil }
        let outputPixel = CGPoint(
            x: point.x * outputSize.width + cropPixelRect.minX,
            y: (1 - point.y) * outputSize.height + cropPixelRect.minY
        )
        let rotatedPixel = inversePerspective.applying(to: outputPixel)
        let sourcePixel = rawPixel(rotatedPixel)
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
        let rotatedPixel = rotateSourcePixel(sourcePixel)
        let outputPixel = perspective.applying(to: rotatedPixel)
        guard cropPixelRect.insetBy(dx: -0.000_001, dy: -0.000_001).contains(outputPixel) else {
            return nil
        }
        let normalized = CGPoint(
            x: (outputPixel.x - cropPixelRect.minX) / outputSize.width,
            y: 1 - (outputPixel.y - cropPixelRect.minY) / outputSize.height
        )
        return CGPoint(x: Self.clamp(normalized.x), y: Self.clamp(normalized.y))
    }

    /// Projects an output-normalized point into source-normalized space without
    /// testing either image's bounds or clamping the result. Coordinates are top-left
    /// based, including outside the crop/source. Invalid or near-horizon projections
    /// (and a noninvertible perspective transform) return nil.
    public func unclippedSourceNormalizedPoint(fromOutputNormalizedPoint point: CGPoint) -> CGPoint? {
        guard let source = unclippedRawPoint(fromOutputNormalizedPoint: point) else { return nil }
        return CGPoint(x: source.x / sourceSize.width, y: 1 - source.y / sourceSize.height)
    }

    /// The displayed image's projection back to unflipped raw pixels. This
    /// composes renderer crop/perspective with raw canvas geometry, without a
    /// second raw Y flip. It is not a claim of native lens/keystone parity.
    public func unclippedRawPoint(fromOutputNormalizedPoint point: CGPoint) -> CGPoint? {
        guard Self.isFinite(point) else { return nil }
        let outputPixel = CGPoint(
            x: point.x * outputSize.width + cropPixelRect.minX,
            y: (1 - point.y) * outputSize.height + cropPixelRect.minY
        )
        guard let rotatedPixel = unclippedInversePerspective?.projectedPoint(outputPixel) else { return nil }
        let sourcePixel = rawPixel(rotatedPixel)
        return Self.isFinite(sourcePixel) ? sourcePixel : nil
    }

    /// Projects a source-normalized point into output-normalized space without
    /// testing source/crop bounds or clamping the result. Uses the rendering pipeline's
    /// exact flips, rotation, perspective and pixel-aligned crop. Invalid or
    /// near-horizon projections return nil rather than substituting an identity map.
    public func unclippedOutputNormalizedPoint(fromSourceNormalizedPoint point: CGPoint) -> CGPoint? {
        guard Self.isFinite(point) else { return nil }
        let sourcePixel = CGPoint(
            x: point.x * sourceSize.width,
            y: (1 - point.y) * sourceSize.height
        )
        return unclippedOutputNormalizedPoint(fromRawPoint: sourcePixel)
    }

    /// Native Cover points already use raw pixels. Do not feed them into the
    /// normalized source-point path (which would scale and flip them again).
    public func unclippedOutputNormalizedPoint(fromRawPoint point: CGPoint) -> CGPoint? {
        guard Self.isFinite(point) else { return nil }
        let rotatedPixel = rotateSourcePixel(point)
        guard let outputPixel = perspective.projectedPoint(rotatedPixel) else { return nil }
        let normalized = CGPoint(
            x: (outputPixel.x - cropPixelRect.minX) / outputSize.width,
            y: 1 - (outputPixel.y - cropPixelRect.minY) / outputSize.height
        )
        return Self.isFinite(normalized) ? normalized : nil
    }

    private static func isFinite(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite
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

    private static func keystoneCorners(
        size: CGSize,
        tiltX: Double,
        tiltY: Double,
        amount: Double,
        aspect: Double,
        skew: Double,
        focalLength: Double
    ) -> PerspectiveCorners {
        guard hasEffectiveKeystone(
            tiltX: tiltX,
            tiltY: tiltY,
            amount: amount,
            aspect: aspect,
            skew: skew
        ) else {
            return PerspectiveCorners.identity(size: size)
        }
        let strength = CGFloat(max(-1, min(1, amount / 100)))
        let angleX = CGFloat(tiltX * .pi / 180) * strength
        let angleY = CGFloat(tiltY * .pi / 180) * strength
        let cosineX = cos(angleX)
        let sineX = sin(angleX)
        let cosineY = cos(angleY)
        let sineY = sin(angleY)
        let imageAspect = size.width / max(1, size.height)
        let focal = max(0.35, CGFloat(focalLength / 24))
        let aspectScale = max(0.2, 1 + CGFloat(aspect / 100) * strength)
        let skewScale = CGFloat(skew / 100) * strength

        func project(x: CGFloat, y: CGFloat) -> CGPoint {
            let planeX = x * imageAspect
            let rotatedX = cosineY * planeX
            let depthAfterY = -sineY * planeX
            let rotatedY = cosineX * y - sineX * depthAfterY
            let depth = sineX * y + cosineX * depthAfterY
            let projection = focal / max(0.08, focal + depth)
            let normalizedX = (rotatedX * projection / imageAspect) * aspectScale
                + skewScale * rotatedY * projection
            let normalizedY = rotatedY * projection
            return CGPoint(
                x: (normalizedX + 0.5) * size.width,
                y: (normalizedY + 0.5) * size.height
            )
        }

        let raw = [
            project(x: -0.5, y: -0.5),
            project(x: 0.5, y: -0.5),
            project(x: 0.5, y: 0.5),
            project(x: -0.5, y: 0.5)
        ]
        let minX = raw.map(\.x).min() ?? 0
        let minY = raw.map(\.y).min() ?? 0
        let maxX = raw.map(\.x).max() ?? size.width
        let maxY = raw.map(\.y).max() ?? size.height
        let exactWidth = max(1, maxX - minX)
        let exactHeight = max(1, maxY - minY)
        let pixelWidth = ceil(exactWidth)
        let pixelHeight = ceil(exactHeight)
        let paddingX = (pixelWidth - exactWidth) * 0.5
        let paddingY = (pixelHeight - exactHeight) * 0.5
        let rebased = raw.map {
            CGPoint(x: $0.x - minX + paddingX, y: $0.y - minY + paddingY)
        }
        return PerspectiveCorners(
            bottomLeft: rebased[0],
            bottomRight: rebased[1],
            topRight: rebased[2],
            topLeft: rebased[3],
            size: CGSize(width: pixelWidth, height: pixelHeight)
        )
    }
}

private struct PerspectiveCorners {
    let bottomLeft: CGPoint
    let bottomRight: CGPoint
    let topRight: CGPoint
    let topLeft: CGPoint
    let size: CGSize

    static func identity(size: CGSize) -> PerspectiveCorners {
        PerspectiveCorners(
            bottomLeft: .zero,
            bottomRight: CGPoint(x: size.width, y: 0),
            topRight: CGPoint(x: size.width, y: size.height),
            topLeft: CGPoint(x: 0, y: size.height),
            size: size
        )
    }
}

private struct ProjectiveTransform {
    let values: [CGFloat]

    init(
        bottomLeft: CGPoint,
        bottomRight: CGPoint,
        topRight: CGPoint,
        topLeft: CGPoint,
        sourceSize: CGSize
    ) {
        let x0 = bottomLeft.x, y0 = bottomLeft.y
        let x1 = bottomRight.x, y1 = bottomRight.y
        let x2 = topRight.x, y2 = topRight.y
        let x3 = topLeft.x, y3 = topLeft.y
        let dx1 = x1 - x2, dx2 = x3 - x2, dx3 = x0 - x1 + x2 - x3
        let dy1 = y1 - y2, dy2 = y3 - y2, dy3 = y0 - y1 + y2 - y3
        let denominator = dx1 * dy2 - dx2 * dy1
        let g: CGFloat
        let h: CGFloat
        if abs(denominator) < 0.000_000_1 {
            g = 0
            h = 0
        } else {
            g = (dx3 * dy2 - dx2 * dy3) / denominator
            h = (dx1 * dy3 - dx3 * dy1) / denominator
        }
        let width = max(1, sourceSize.width)
        let height = max(1, sourceSize.height)
        values = [
            (x1 - x0 + g * x1) / width,
            (x3 - x0 + h * x3) / height,
            x0,
            (y1 - y0 + g * y1) / width,
            (y3 - y0 + h * y3) / height,
            y0,
            g / width,
            h / height,
            1
        ]
    }

    private init(values: [CGFloat]) {
        self.values = values
    }

    func applying(to point: CGPoint) -> CGPoint {
        let denominator = values[6] * point.x + values[7] * point.y + values[8]
        guard abs(denominator) > 0.000_000_1 else { return point }
        return CGPoint(
            x: (values[0] * point.x + values[1] * point.y + values[2]) / denominator,
            y: (values[3] * point.x + values[4] * point.y + values[5]) / denominator
        )
    }

    func inverted() -> ProjectiveTransform {
        let m = values
        let determinant = inversionDeterminant
        guard abs(determinant) > 0.000_000_1 else { return self }
        return ProjectiveTransform(values: [
            (m[4] * m[8] - m[5] * m[7]) / determinant,
            (m[2] * m[7] - m[1] * m[8]) / determinant,
            (m[1] * m[5] - m[2] * m[4]) / determinant,
            (m[5] * m[6] - m[3] * m[8]) / determinant,
            (m[0] * m[8] - m[2] * m[6]) / determinant,
            (m[2] * m[3] - m[0] * m[5]) / determinant,
            (m[3] * m[7] - m[4] * m[6]) / determinant,
            (m[1] * m[6] - m[0] * m[7]) / determinant,
            (m[0] * m[4] - m[1] * m[3]) / determinant
        ])
    }

    /// Unlike legacy point queries, interactive off-image projections must never
    /// substitute the input point at a projective horizon.
    func projectedPoint(_ point: CGPoint) -> CGPoint? {
        guard point.x.isFinite, point.y.isFinite, values.allSatisfy(\.isFinite) else { return nil }
        let denominator = values[6] * point.x + values[7] * point.y + values[8]
        guard denominator.isFinite, abs(denominator) > 0.000_000_1 else { return nil }
        let result = CGPoint(
            x: (values[0] * point.x + values[1] * point.y + values[2]) / denominator,
            y: (values[3] * point.x + values[4] * point.y + values[5]) / denominator
        )
        return result.x.isFinite && result.y.isFinite ? result : nil
    }

    func invertedIfPossible() -> ProjectiveTransform? {
        let determinant = inversionDeterminant
        guard determinant.isFinite, abs(determinant) > 0.000_000_1 else { return nil }
        let inverse = inverted()
        return inverse.values.allSatisfy(\.isFinite) ? inverse : nil
    }

    private var inversionDeterminant: CGFloat {
        let m = values
        return m[0] * (m[4] * m[8] - m[5] * m[7])
            - m[1] * (m[3] * m[8] - m[5] * m[6])
            + m[2] * (m[3] * m[7] - m[4] * m[6])
    }
}
