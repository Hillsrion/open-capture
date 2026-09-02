import Foundation

/// Protocol for images that can be used with Smart Selection (Magic Brush).
public protocol SmartSelectionImageProvider {
    var size: CGSize { get }
    var lumaBufferSize: CGSize { get }
    func getLumaBuffer() -> [Float]
}

public extension SmartSelectionImageProvider {
    var lumaBufferSize: CGSize { size }
}
