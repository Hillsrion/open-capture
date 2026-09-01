import Foundation
import CoreGraphics

/// Reconstructed Retouching Engine for Heal and Clone operations (ENG-005).
/// Based on disassembly of CImgOpCloneBlend and CCloneSrcInfo.
public class RetouchEngine {
    public static let shared = RetouchEngine()
    
    private init() {}
    
    /// Automatically finds a suitable source point for a heal/clone operation.
    /// In the original app, this searches the surrounding area for a patch with similar 
    /// low-frequency characteristics (color/luma) but high-frequency detail preservation.
    public func autoPickSource(for targetPoint: CGPoint, in image: Any) -> CGPoint {
        print("[RetouchEngine] Auto-picking source for target at \(targetPoint)")

        // TODO: Reconstruct C1's texture-similarity search from CCloneSrcInfo so auto
        // source avoids faces, edges and previously repaired regions using real pixels.
        
        // Normalized points are used by the reconstructed variant model so repairs
        // remain stable across viewer zoom and export resolution.
        if (0...1).contains(targetPoint.x), (0...1).contains(targetPoint.y) {
            let horizontalOffset: CGFloat = targetPoint.x > 0.65 ? -0.12 : 0.12
            let verticalOffset: CGFloat = targetPoint.y > 0.65 ? -0.08 : 0.08
            return CGPoint(
                x: max(0, min(1, targetPoint.x + horizontalOffset)),
                y: max(0, min(1, targetPoint.y + verticalOffset))
            )
        }

        // Compatibility for callers that still provide image-space pixels.
        return CGPoint(x: targetPoint.x + 120, y: targetPoint.y + 120)
    }
}
