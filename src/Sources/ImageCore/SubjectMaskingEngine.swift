import CoreML
import Foundation
import Vision

/// AI segmentation used by Capture One's Select Subject and Select Background actions.
public final class SubjectMaskingEngine {
    public static let shared = SubjectMaskingEngine()

    private static let modelSize = 320
    private let model: SubjectMaskingFP16?

    private init() {
        do {
            model = try SubjectMaskingFP16(configuration: AIConfiguration.default)
            print("[AI] SubjectMaskingFP16 model loaded successfully.")
        } catch {
            model = nil
            print("[AI] Warning: subjectMaskingFP16 is unavailable: \(error)")
        }
    }

    /// Runs the bundled Capture One subject model and returns the native rectangular mask.
    public func selectSubjectResult(
        for image: ICImageMetadataProvider,
        completion: @escaping (ICMaskResult?) -> Void
    ) {
        guard let imageURL = image.maskingImageURL else {
            completion(nil)
            return
        }
        print("[AI] Running Select Subject for \(image.displayName)")

        DispatchQueue.global(qos: .userInitiated).async { [model] in
            let result: ICMaskResult?
            do {
                let prepared = try SegmentationImagePreprocessor.prepare(
                    imageURL: imageURL,
                    targetSize: Self.modelSize,
                    normalization: .zeroToOne
                )
                if let model {
                    let output = try model.prediction(
                        input: SubjectMaskingFP16Input(input: prepared.input)
                    )
                    result = prepared.maskResult(
                        from: Self.floatSamples(from: output.output1),
                        squareSize: Self.modelSize
                    )
                } else {
                    result = try Self.visionFallback(imageURL: imageURL, prepared: prepared)
                }
            } catch {
                print("[AI] Subject segmentation model failed, trying Vision: \(error)")
                result = try? Self.visionFallback(imageURL: imageURL, prepared: nil)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Compatibility API retained for callers that do not yet carry mask dimensions.
    public func selectSubject(
        for image: ICImageMetadataProvider,
        completion: @escaping ([Float]?) -> Void
    ) {
        selectSubjectResult(for: image) { completion($0?.samples) }
    }

    public func selectBackgroundResult(
        for image: ICImageMetadataProvider,
        completion: @escaping (ICMaskResult?) -> Void
    ) {
        selectSubjectResult(for: image) { completion($0?.inverted()) }
    }

    /// Compatibility API retained for the reconstructed Objective-C-shaped surface.
    public func selectBackground(
        for image: ICImageMetadataProvider,
        completion: @escaping ([Float]?) -> Void
    ) {
        selectBackgroundResult(for: image) { completion($0?.samples) }
    }

    private static func floatSamples(from multiArray: MLMultiArray) -> [Float] {
        let count = multiArray.count
        if multiArray.dataType == .float32 {
            let pointer = multiArray.dataPointer.assumingMemoryBound(to: Float.self)
            return (0..<count).map { min(1, max(0, pointer[$0])) }
        }
        return (0..<count).map { min(1, max(0, multiArray[$0].floatValue)) }
    }

    private static func visionFallback(
        imageURL: URL,
        prepared existingPrepared: SegmentationPreparedImage?
    ) throws -> ICMaskResult? {
        let cgImage = try SegmentationImagePreprocessor.loadCGImage(imageURL: imageURL)
        let prepared = try existingPrepared ?? SegmentationImagePreprocessor.prepare(
            cgImage: cgImage,
            targetSize: modelSize,
            normalization: .zeroToOne
        )
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up)

        if #available(macOS 14.0, *) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])
            if let observation = request.results?.first,
               !observation.allInstances.isEmpty {
                let pixelBuffer = try observation.generateScaledMaskForImage(
                    forInstances: observation.allInstances,
                    from: handler
                )
                if let samples = SegmentationImagePreprocessor.samples(
                    from: pixelBuffer,
                    width: prepared.contentWidth,
                    height: prepared.contentHeight
                ) {
                    return ICMaskResult(
                        samples: samples,
                        width: prepared.contentWidth,
                        height: prepared.contentHeight
                    )
                }
            }
        }

        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        try handler.perform([request])
        guard let observation = request.results?.first,
              let samples = SegmentationImagePreprocessor.samples(
                  from: observation.pixelBuffer,
                  width: prepared.contentWidth,
                  height: prepared.contentHeight
              ) else { return nil }

        // Measured BLOCKED(original parity): the private edge-aware matting entry
        // exists and is measured - IC_SegmentationMaskRefine at 0x11e35d0, with
        // logged validation of image, originalMaskBitmap, refinedMaskBitmap and
        // settings, plus IC_SegmentationMaskCreateFullResolutionBitmap 0x11e15d4
        // and the full session family (CreateV1 0x11e173c, FindMaskForSubjectV1
        // 0x11e315c) - but its matting math is compiled inside the C kernel, so
        // Vision saliency stays only the deterministic fallback when the bundled
        // model cannot execute.
        return ICMaskResult(
            samples: normalizeSaliency(samples),
            width: prepared.contentWidth,
            height: prepared.contentHeight
        )
    }

    static func normalizeSaliency(_ samples: [Float]) -> [Float] {
        guard let minimum = samples.min(), let maximum = samples.max(), maximum > minimum else {
            return samples.map { min(1, max(0, $0)) }
        }
        let span = maximum - minimum
        return samples.map { value in
            let normalized = (value - minimum) / span
            return min(1, max(0, (normalized - 0.08) / 0.84))
        }
    }
}
