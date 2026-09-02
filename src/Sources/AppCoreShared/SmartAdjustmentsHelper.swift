import Foundation
import ImageCore

/// Reconstructed helper for Smart Adjustments (AI-002).
/// Bridges AppCoreShared models to ImageCore engine.
public class SmartAdjustmentsHelper {
    /// Analyzes the rendered preview or source pixels used by the real Smart
    /// Adjustments manager and converts linear face luminance to exposure EV.
    public static func analyzeVariant(_ variant: VariantBase) -> SmartAdjustmentsReference {
        if let measured = COSmartAdjustmentManager.shared.analyzeVariant(variant) {
            return SmartAdjustmentsReference(
                exposure: log2(max(measured.luma, 0.000_001)),
                kelvin: measured.kelvin,
                tint: measured.tint
            )
        }

        // Keep legacy callers deterministic when their variant has no decodable
        // image. This represents stored settings rather than measured pixels.
        // TODO(original parity): Capture One's IC_CreateSmartAdjustmentsSession
        // returns an explicit failure here; migrate the legacy non-optional API
        // once every caller can surface that failure to the UI.
        let mc = variant.mcVariant
        let exp = (mc?.objectForKey("ZEXPOSURE") as? Double) ?? 0.0
        let kelvin = (mc?.objectForKey("ZKELVIN") as? Double) ?? 5000.0
        let tint = (mc?.objectForKey("ZTINT") as? Double) ?? 0.0

        return SmartAdjustmentsReference(
            exposure: exp,
            kelvin: kelvin,
            tint: tint
        )
    }
}
