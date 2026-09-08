import CoreGraphics
import Foundation

/// Protocol for objects that can receive color grading transfers.
public protocol ColorGradingTarget {
    var variantUUID: String { get }
    var colorGradingImage: CGImage? { get }
    var colorGradingImageURL: URL? { get }
}
