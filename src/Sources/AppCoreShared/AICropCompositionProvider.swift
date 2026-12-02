import Foundation
import CoreGraphics
import ImageCore

/// Reconstructed logic to calculate crop rectangles based on vision data (AI Crop Consistency).
public class AICropCompositionProvider {
    public static let shared = AICropCompositionProvider()
    
    private init() {}
    
    /// Calculates a stable crop rectangle for a target image based on a reference state.
    /// - Parameters:
    ///   - targetSubject: The detected subject in the target image.
    ///   - reference: The reference AI crop state to maintain consistency with.
    ///   - margins: User-defined margins to apply.
    /// - Returns: A normalized CGRect for the crop.
    public func calculateCrop(for targetSubject: COVisionSubject,
                              usingReference reference: AICropReference,
                              margins: AICropMargin) -> CGRect {
        let subject = targetSubject.rect.standardized.intersection(Self.unitRect)
        guard !subject.isEmpty else { return Self.unitRect }

        let aspect = CGFloat(max(0.01, reference.aspect))
        let occupancyWidth = min(1, max(0.01, reference.subjectSize.width))
        let occupancyHeight = min(1, max(0.01, reference.subjectSize.height))
        let referenceWidth = subject.width / occupancyWidth
        let referenceHeight = subject.height / occupancyHeight

        let horizontalMargin = CGFloat(max(0, margins.left + margins.right) / 100)
        let verticalMargin = CGFloat(max(0, margins.top + margins.bottom) / 100)
        let minimumWidth = subject.width * (1 + horizontalMargin)
        let minimumHeight = subject.height * (1 + verticalMargin)

        let widthCandidates = [referenceWidth, referenceHeight * aspect, minimumWidth, minimumHeight * aspect]
        let width: CGFloat
        switch reference.sizingMode {
        case 1: // Fill: preserve the tighter reference occupancy.
            width = max(minimumWidth, min(referenceWidth, referenceHeight * aspect))
        case 2: // Fixed: use the reference's horizontal subject occupancy.
            width = max(referenceWidth, max(minimumWidth, minimumHeight * aspect))
        default: // Fit: contain the subject while preserving both reference axes.
            width = widthCandidates.max() ?? 1
        }

        var cropSize = CGSize(width: width, height: width / aspect)
        if cropSize.width > 1 || cropSize.height > 1 {
            let scale = min(1 / cropSize.width, 1 / cropSize.height)
            cropSize.width *= scale
            cropSize.height *= scale
        }

        let subjectCenter = CGPoint(x: subject.midX, y: subject.midY)
        let alignmentX = min(1, max(0, reference.alignmentX))
        let alignmentY = min(1, max(0, reference.alignmentY))
        var origin = CGPoint(
            x: subjectCenter.x - alignmentX * cropSize.width,
            y: subjectCenter.y - alignmentY * cropSize.height
        )
        origin.x = min(1 - cropSize.width, max(0, origin.x))
        origin.y = min(1 - cropSize.height, max(0, origin.y))

        // BLOCKED on the compiled engine: the compositionType/method/anchor/sizing
        // enum values and the seven-value guides record live inside ImageCore's
        // auto-crop family (IC_AutoCropExtractComposition 0x11e0aa8,
        // IC_AutoCropCompositionGetPreferredMethod 0x11e0da0,
        // ...GetPreferredSizePriority 0x11e0e74, ...GetNumberOfFaces 0x11e0f60,
        // ...GetNumberOfSubjects 0x11e1024, ...ExtractGuides 0x11e111c,
        // ...LimitToCrop 0x11e0c18, ...TransformToCanvasCoordinateSpace 0x11e0b6c,
        // ...Free 0x11e0cc4) - AppCoreShared carries no ObjC wrapper around them,
        // so the numeric mappings are not statically recoverable.
        return CGRect(origin: origin, size: cropSize)
    }

    private static let unitRect = CGRect(x: 0, y: 0, width: 1, height: 1)
}
