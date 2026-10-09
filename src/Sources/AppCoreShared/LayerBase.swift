import Foundation
import ImageCore

/// Reconstructed Base class for Layer entities in AppCoreShared.
/// Based on _TtC12AppCoreShared9LayerBase metadata.

public class LayerBase: BaseObject, ICMaskableLayer, Identifiable {
    
    public var id: String { uuid }
    
    public enum LayerType: Int {
        case background = 0
        case adjustment = 1
        case clone = 2
        case heal = 3
    }
    
    // MARK: - Properties
    public let uuid: String
    public var name: String
    public var opacity: Float // 0.0 to 1.0
    public var isVisible: Bool
    public var type: LayerType
    /// Database identity is separate from the mask asset's UUID.
    public var databaseRowID: Int64?
    public var maskUUID: String? {
        didSet {
            maskPreview = nil
            if maskUUID == nil { maskLoadingError = nil }
        }
    }
    /// Runtime diagnostic; missing/unsupported native masks stay unrendered, not filled.
    public internal(set) var maskLoadingError: String?
    
    // MARK: - Mask Data (AI-001)
    /// The grayscale mask data for this layer.
    /// In original C1, this is an ICMask object pointing to a GPU texture.
    public var mask: [Float]? {
        didSet {
            maskPreview = nil
            if mask != nil { maskLoadingError = nil }
            if mask == nil {
                maskWidth = 0
                maskHeight = 0
            }
        }
    }
    /// Dimensions carried by the original opaque `ICMaskHandle`.
    /// Native drawing and linear/radial/constant coverage loading preserves these
    /// dimensions. TODO(native parity): hydrate editable gradient geometry from
    /// native parameters, author procedural saves, and evaluate composite/face masks.
    public private(set) var maskWidth: Int = 0
    public private(set) var maskHeight: Int = 0

    private struct MaskPreview {
        let owner: UUID
        let samples: [Float]
        let width: Int
        let height: Int
    }
    private var maskPreview: MaskPreview?

    /// Viewer-only transient samples. History, clipboard, persistence and exports
    /// continue to use `mask`; merely showing a preview is not an adjustment edit.
    public var renderingMask: [Float]? { maskPreview?.samples ?? mask }
    public var maskPreviewOwner: UUID? { maskPreview?.owner }

    @discardableResult
    public func setMaskPreview(_ samples: [Float], width: Int, height: Int, owner: UUID) -> Bool {
        let size = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !size.overflow, size.partialValue == samples.count,
              samples.count <= 64 * 1024 * 1024, samples.allSatisfy(\.isFinite),
              maskPreview == nil || maskPreview?.owner == owner else { return false }
        maskPreview = MaskPreview(owner: owner, samples: samples, width: width, height: height)
        objectWillChange.send()
        return true
    }

    public func clearMaskPreview(owner: UUID) {
        guard maskPreview?.owner == owner else { return }
        maskPreview = nil
        objectWillChange.send()
    }

    public func resolvedRenderingMaskSize(imageSize: CGSize? = nil) -> CGSize? {
        if let maskPreview { return CGSize(width: maskPreview.width, height: maskPreview.height) }
        return resolvedMaskSize(imageSize: imageSize)
    }

    public var maskSize: CGSize? {
        guard maskWidth > 0, maskHeight > 0 else { return nil }
        return CGSize(width: maskWidth, height: maskHeight)
    }

    public func setMask(_ samples: [Float]?, width: Int, height: Int) {
        guard let samples else {
            mask = nil
            maskWidth = 0
            maskHeight = 0
            return
        }
        guard width > 0, height > 0, width * height == samples.count else {
            assertionFailure("Mask dimensions must match the sample count")
            return
        }
        mask = samples
        maskWidth = width
        maskHeight = height
    }

    public func setMask(_ samples: [Float]?, size: CGSize) {
        setMask(samples, width: Int(size.width.rounded()), height: Int(size.height.rounded()))
    }

    public func setMask(_ samples: [Float]?, preferredSize: CGSize?) {
        guard let samples else {
            setMask(nil, width: 0, height: 0)
            return
        }
        if let preferredSize {
            let width = Int(preferredSize.width.rounded())
            let height = Int(preferredSize.height.rounded())
            if width > 0, height > 0, width * height == samples.count {
                setMask(samples, width: width, height: height)
                return
            }
        }
        let side = Int(Double(samples.count).squareRoot().rounded())
        if side > 0, side * side == samples.count {
            setMask(samples, width: side, height: side)
        } else {
            // Keep legacy data available, but do not invent dimensions for it.
            mask = samples
            maskWidth = 0
            maskHeight = 0
        }
    }

    /// Resolves legacy masks that predate explicit runtime dimensions.
    public func resolvedMaskSize(imageSize: CGSize? = nil) -> CGSize? {
        guard let mask, !mask.isEmpty else { return nil }
        if let maskSize, Int(maskSize.width) * Int(maskSize.height) == mask.count {
            return maskSize
        }
        if let imageSize {
            let width = Int(imageSize.width.rounded())
            let height = Int(imageSize.height.rounded())
            if width > 0, height > 0, width * height == mask.count {
                return CGSize(width: width, height: height)
            }
        }
        let side = Int(Double(mask.count).squareRoot().rounded())
        guard side * side == mask.count else { return nil }
        return CGSize(width: side, height: side)
    }
    
    // MARK: - Repair Arrows (UI-006)
    public var repairArrows: [RepairArrow] = []
    
    // MARK: - Gradient Masks (UI-204)
    public var linearGradient: LinearGradientMask?
    public var radialGradient: RadialGradientMask?
    
    public var isMagicBrush: Bool {
        return self is VariantMagicBrushLayer
    }
    
    // MARK: - Internal Row State
    public var mcLayer: MCAdjLayer?
    
    public init(uuid: String, name: String, type: LayerType = .adjustment, context: ObjectContext?) {
        self.uuid = uuid
        self.name = name
        self.opacity = 1.0
        self.isVisible = true
        self.type = type
        super.init(managedObjectContext: context)
    }
}

public struct LinearGradientMask: Codable {
    public var start: CGPoint // Normalized
    public var end: CGPoint   // Normalized
    public var middle: CGPoint // Normalized
    public var isAsymmetrical: Bool = false

    public init(start: CGPoint, end: CGPoint, middle: CGPoint? = nil) {
        self.start = start
        self.end = end
        self.middle = middle ?? CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
    }
}
public struct RadialGradientMask: Codable {
    public var center: CGPoint // Normalized
    public var radius: CGSize  // Normalized
    public var rotation: Double // Degrees
    public var feather: Double  // 0.0 to 1.0
    
    public init(center: CGPoint, radius: CGSize, rotation: Double, feather: Double) {
        self.center = center
        self.radius = radius
        self.rotation = rotation
        self.feather = feather
    }
}
