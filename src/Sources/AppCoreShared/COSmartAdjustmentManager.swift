import AppKit
import CoreGraphics
import Foundation
import ImageCore

/// Manages a measured Smart Adjustments reference and applies it to real variant images.
public final class COSmartAdjustmentManager {
    public struct Settings {
        public var exposureEnabled: Bool = true
        public var whiteBalanceEnabled: Bool = true

        public init(exposureEnabled: Bool = true, whiteBalanceEnabled: Bool = true) {
            self.exposureEnabled = exposureEnabled
            self.whiteBalanceEnabled = whiteBalanceEnabled
        }
    }

    public static let shared = COSmartAdjustmentManager()

    public private(set) var reference: COFaceExposureNormalizer.FaceReference?
    public private(set) var referenceVariantID: String?

    private let normalizer: COFaceExposureNormalizer

    public init(normalizer: COFaceExposureNormalizer = COFaceExposureNormalizer()) {
        self.normalizer = normalizer
    }

    /// Provides the URL-based entry point used by imported files before a UI preview exists.
    public func analyzeImage(at url: URL) throws -> COFaceExposureNormalizer.FaceReference {
        try normalizer.analyzeImage(at: url)
    }

    /// Analyzes the actual rendered preview, then the full image, then the source file.
    public func analyzeVariant(_ variant: VariantBase) -> COFaceExposureNormalizer.FaceReference? {
        guard let image = variant.image else { return nil }

        if let preview = image.previewImage,
           let cgImage = preview.analysisCGImage,
           let result = normalizer.analyzeFace(in: cgImage) {
            return result
        }
        if let fullImage = image.fullImage,
           let cgImage = fullImage.analysisCGImage,
           let result = normalizer.analyzeFace(in: cgImage) {
            return result
        }
        guard !image.path.isEmpty else { return nil }
        return try? analyzeImage(at: URL(fileURLWithPath: image.path))
    }

    /// Returns false and leaves the previous reference untouched when the variant cannot be decoded.
    @discardableResult
    public func setAsReference(_ variant: VariantBase) -> Bool {
        guard let measuredReference = analyzeVariant(variant) else {
            return false
        }

        reference = measuredReference
        referenceVariantID = variant.variantUUID
        return true
    }

    public func clearReference() {
        reference = nil
        referenceVariantID = nil
    }

    public func applyToVariants(_ variants: [VariantBase], settings: Settings = Settings()) {
        guard let reference else { return }

        for variant in variants {
            guard let target = analyzeVariant(variant), let mcVariant = variant.mcVariant else {
                continue
            }
            let deltas = normalizer.calculateDeltas(reference: reference, target: target)

            if settings.exposureEnabled {
                let currentExposure = (mcVariant.objectForKey("ZEXPOSURE") as? Double) ?? 0
                mcVariant.setObject(currentExposure + deltas.exposure, forKey: "ZEXPOSURE")
            }

            if settings.whiteBalanceEnabled {
                let currentKelvin = (mcVariant.objectForKey("ZKELVIN") as? Double) ?? 5_000
                let currentTint = (mcVariant.objectForKey("ZTINT") as? Double) ?? 0
                mcVariant.setObject(currentKelvin + deltas.kelvin, forKey: "ZKELVIN")
                mcVariant.setObject(currentTint + deltas.tint, forKey: "ZTINT")
            }

            variant.isModified = true
        }
    }
}

private extension NSImage {
    var analysisCGImage: CGImage? {
        var proposedRect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &proposedRect, context: nil, hints: nil)
    }
}
