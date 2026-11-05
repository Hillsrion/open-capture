import Foundation
import Accelerate

/// Unused legacy prototype helpers, NOT original Cover/Clone/Heal rendering.
/// TODO(original parity): replace with independently proven repair evaluation;
/// the clone expression below also lacks the destination's unmasked term.
public struct RepairKernels {
    
    /// Reconstructed Clone kernel: Exact copy from source to destination.
    public static func clone(source: UnsafePointer<Float>,
                             destination: UnsafeMutablePointer<Float>,
                             mask: UnsafePointer<Float>,
                             count: Int) {
        // Destination = Source * Mask + Destination * (1 - Mask)
        var negativeMask = [Float](repeating: 0, count: count)
        var one: Float = 1.0
        vDSP_vsadd(mask, 1, &one, &negativeMask, 1, vDSP_Length(count))
        
        var invertedMask = [Float](repeating: 0, count: count)
        vDSP_vneg(&negativeMask, 1, &invertedMask, 1, vDSP_Length(count))
        
        var finalNegativeMask = [Float](repeating: 0, count: count)
        vDSP_vsadd(&invertedMask, 1, &one, &finalNegativeMask, 1, vDSP_Length(count))
        
        var sourcePart = [Float](repeating: 0, count: count)
        vDSP_vmul(source, 1, mask, 1, &sourcePart, 1, vDSP_Length(count))
        
        var destPart = [Float](repeating: 0, count: count)
        vDSP_vmul(destination, 1, &finalNegativeMask, 1, &destPart, 1, vDSP_Length(count))
        
        vDSP_vadd(&sourcePart, 1, &destPart, 1, destination, 1, vDSP_Length(count))
    }
    
    /// Reconstructed Heal kernel: Blend source texture into destination.
    /// Matches color/light of the destination area.
    public static func heal(source: UnsafePointer<Float>,
                            destination: UnsafeMutablePointer<Float>,
                            mask: UnsafePointer<Float>,
                            count: Int) {
        // Simplified Heal: Blend source high-frequency (detail) 
        // with destination low-frequency (color/light).
        print("[ImageCore] Applying Heal blending kernel")
        
        // TODO(original Heal): its algorithm has not been established here.
        // A Clone alias is not original Heal; do not use this for owned Cover.
        clone(source: source, destination: destination, mask: mask, count: count)
    }
}
