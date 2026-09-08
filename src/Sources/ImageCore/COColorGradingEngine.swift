import Foundation

public struct ColorGradingTransfer: Equatable, Sendable {
    public let targetVariantUUID: String
    public let referenceAnalysis: MatchLookAnalysis
    public let targetAnalysis: MatchLookAnalysis
    public let impact: Float

    public init(
        targetVariantUUID: String,
        referenceAnalysis: MatchLookAnalysis,
        targetAnalysis: MatchLookAnalysis,
        impact: Float
    ) {
        self.targetVariantUUID = targetVariantUUID
        self.referenceAnalysis = referenceAnalysis
        self.targetAnalysis = targetAnalysis
        self.impact = impact
    }
}

public enum ColorGradingEngineError: LocalizedError {
    case missingSourceImage(variantUUID: String)

    public var errorDescription: String? {
        switch self {
        case let .missingSourceImage(variantUUID):
            return "Variant \(variantUUID) has no readable source image for Match Look."
        }
    }
}

/// High-fidelity Color Grading Engine (IMG-009).
/// Performs AI-based color transfer from the bundled Capture One models.
public final class COColorGradingEngine {
    public static let shared = COColorGradingEngine()

    private let analyzer: MatchLookAnalyzing
    private let queue: DispatchQueue

    public init(
        analyzer: MatchLookAnalyzing = MatchLookAnalyzer.shared,
        queue: DispatchQueue = DispatchQueue(label: "com.captureone.match-look", qos: .userInitiated)
    ) {
        self.analyzer = analyzer
        self.queue = queue
    }

    public func transferGrade(
        from reference: ColorGradingTarget,
        to targets: [ColorGradingTarget],
        options: MatchLookAdjustmentOptions = .all,
        impact: Float,
        completion: @escaping (Result<[ColorGradingTransfer], Error>) -> Void
    ) {
        queue.async {
            let result = Result {
                let referenceAnalysis = try self.analyze(reference, options: options)
                return try targets.map { target in
                    return ColorGradingTransfer(
                        targetVariantUUID: target.variantUUID,
                        referenceAnalysis: referenceAnalysis,
                        targetAnalysis: try self.analyze(target, options: options),
                        impact: min(1, max(0, impact))
                    )
                }
            }
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private func analyze(
        _ target: ColorGradingTarget,
        options: MatchLookAdjustmentOptions
    ) throws -> MatchLookAnalysis {
        if let image = target.colorGradingImage {
            return try analyzer.analyze(cgImage: image, options: options)
        }
        if let url = target.colorGradingImageURL {
            return try analyzer.analyze(imageURL: url, options: options)
        }
        throw ColorGradingEngineError.missingSourceImage(variantUUID: target.variantUUID)
    }
}
