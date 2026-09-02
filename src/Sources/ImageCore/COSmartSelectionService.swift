import Foundation
import Accelerate

/// High-fidelity Smart Selection Service (GAP-202).
/// Performs region-growing and luminance-based flood-fill for Magic Brush.
public class COSmartSelectionService {
    public static let shared = COSmartSelectionService()
    
    private let engine = MagicBrushEngine.shared
    
    /// Performs a selection based on a point and tolerance.
    /// - Parameters:
    ///   - point: The sample point in image coordinates (0.0 - 1.0 or pixels).
    ///   - tolerance: The color/luma tolerance (0.0 - 1.0).
    ///   - image: The source image to sample from.
    ///   - settings: Current Magic Brush settings.
    /// - Returns: A binary mask array [Float].
    public func selectRegion(at point: CGPoint, 
                            tolerance: Float, 
                            in image: SmartSelectionImageProvider, 
                            settings: MagicBrushSettings) -> [Float] {
        
        let analysisSize = image.lumaBufferSize
        let width = Int(analysisSize.width)
        let height = Int(analysisSize.height)
        guard width > 0, height > 0 else { return [] }
        var mask = [Float](repeating: 0.0, count: width * height)
        
        print("[SmartSelection] Starting region grow at \(point) with tolerance \(tolerance)")
        
        let buffer = image.getLumaBuffer()
        guard buffer.count == mask.count else { return [] }
        
        // 2. Execute region growing algorithm
        engine.growMask(from: buffer, 
                        into: &mask, 
                        size: analysisSize,
                        startPoint: point, 
                        tolerance: tolerance)
        
        // 3. Optional: Refine edges if requested
        if settings.refineEdge > 0 {
            engine.refineEdges(mask: &mask, size: analysisSize, radius: Float(settings.refineEdge))
        }
        
        return mask
    }
    
    /// Updates an existing selection with real-time feedback.
    public func updateSelection(at point: CGPoint, 
                               tolerance: Float, 
                               currentMask: inout [Float], 
                               image: SmartSelectionImageProvider) {
        // Real-time update for live preview while dragging
        // This is usually a lighter-weight version of selectRegion
    }
}
