import CoreML
import Foundation
import Vision

/// Options exposed by Capture One's People Masking panel.
public struct SkinMaskingOptions: Equatable, Sendable {
    public var includeBodySkin: Bool
    public var includeFaceSkin: Bool
    public var includeEyebrows: Bool
    public var includeLips: Bool
    public var includeHair: Bool
    public var includeIrisAndPupil: Bool
    public var includeSclera: Bool
    public var includeClothes: Bool

    public init(
        includeBodySkin: Bool = true,
        includeFaceSkin: Bool = true,
        includeEyebrows: Bool = false,
        includeLips: Bool = false,
        includeHair: Bool = false,
        includeIrisAndPupil: Bool = false,
        includeSclera: Bool = false,
        includeClothes: Bool = false
    ) {
        self.includeBodySkin = includeBodySkin
        self.includeFaceSkin = includeFaceSkin
        self.includeEyebrows = includeEyebrows
        self.includeLips = includeLips
        self.includeHair = includeHair
        self.includeIrisAndPupil = includeIrisAndPupil
        self.includeSclera = includeSclera
        self.includeClothes = includeClothes
    }
}

/// Real-pixel People/Skin segmentation backed by Capture One's bundled model.
public final class SkinSegmentationEngine {
    public static let shared = SkinSegmentationEngine()

    private static let modelSize = 513
    private static let classCount = 14
    private let model: FaceMaskingModel?

    private init() {
        do {
            model = try FaceMaskingModel()
            print("[AI] FaceMaskingModel loaded successfully for People Masking.")
        } catch {
            model = nil
            print("[AI] Warning: FaceMaskingModel is unavailable: \(error)")
        }
    }

    public func generateSkinMaskResult(
        for image: ICImageMetadataProvider,
        options: SkinMaskingOptions = SkinMaskingOptions(),
        completion: @escaping (ICMaskResult?) -> Void
    ) {
        guard let imageURL = image.maskingImageURL else {
            completion(nil)
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [model] in
            let result: ICMaskResult?
            do {
                let cgImage = try SegmentationImagePreprocessor.loadCGImage(imageURL: imageURL)
                let prepared = try SegmentationImagePreprocessor.prepare(
                    cgImage: cgImage,
                    targetSize: Self.modelSize,
                    normalization: .imageNet
                )
                let faces = try Self.detectFaces(in: cgImage)

                if let model {
                    let rois = try Self.makeROIInput(from: faces)
                    let output = try model.prediction(
                        input: FaceMaskingModelInput(input: prepared.input, rois: rois)
                    )
                    let semanticMask = Self.semanticMask(
                        from: output.output,
                        selectedChannels: Self.selectedChannels(for: options)
                    )
                    result = prepared.maskResult(
                        from: semanticMask,
                        squareSize: Self.modelSize
                    )
                } else {
                    result = Self.pixelSkinFallback(
                        prepared: prepared,
                        faces: faces,
                        options: options
                    )
                }
            } catch {
                print("[AI] People segmentation failed, trying pixel fallback: \(error)")
                result = try? Self.fallbackResult(imageURL: imageURL, options: options)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Compatibility API for the earlier array-only reconstruction.
    public func generateSkinMask(
        for image: ICImageMetadataProvider,
        completion: @escaping ([Float]?) -> Void
    ) {
        generateSkinMaskResult(for: image) { completion($0?.samples) }
    }

    private static func selectedChannels(for options: SkinMaskingOptions) -> Set<Int> {
        var channels = Set<Int>()
        if options.includeBodySkin { channels.insert(1) }
        if options.includeFaceSkin { channels.insert(2) }
        if options.includeEyebrows { channels.formUnion([3, 4]) }
        if options.includeLips { channels.formUnion([5, 6]) }
        if options.includeHair { channels.insert(7) }
        if options.includeIrisAndPupil { channels.formUnion([8, 9]) }
        if options.includeSclera { channels.formUnion([10, 11]) }
        if options.includeClothes { channels.insert(12) }

        // Measured BLOCKED(original parity): the skin entry exists and is measured
        // (IC_SegmentationSessionFindMaskForSkinV1 at 0x11e2cf4, over the session
        // family CreateV1 0x11e173c/Preflight/IsReady/Terminate), but the output
        // channel semantics for 1...13 live inside the compiled model wrapper, so
        // the mapping is not statically recoverable. The grouping above follows the
        // eight recovered MCSkinOptions and the paired facial classes; channel 13
        // remains intentionally unselected until its proprietary label is recovered
        // from the original runtime.
        return channels
    }

    static func semanticMask(
        from output: MLMultiArray,
        selectedChannels: Set<Int>,
        classCount: Int = 14
    ) -> [Float] {
        guard classCount > 0, output.count.isMultiple(of: classCount) else { return [] }
        let pixelCount = output.count / classCount
        guard pixelCount > 0,
              !selectedChannels.isEmpty else {
            return [Float](repeating: 0, count: pixelCount)
        }

        var result = [Float](repeating: 0, count: pixelCount)
        for pixel in 0..<pixelCount {
            var maximum = -Float.greatestFiniteMagnitude
            for channel in 0..<classCount {
                maximum = max(maximum, value(output, at: channel * pixelCount + pixel))
            }
            var denominator: Float = 0
            var selected: Float = 0
            for channel in 0..<classCount {
                let probability = exp(value(output, at: channel * pixelCount + pixel) - maximum)
                denominator += probability
                if selectedChannels.contains(channel) { selected += probability }
            }
            result[pixel] = denominator > 0 ? min(1, max(0, selected / denominator)) : 0
        }
        return result
    }

    private static func value(_ array: MLMultiArray, at index: Int) -> Float {
        if array.dataType == .float32 {
            return array.dataPointer.assumingMemoryBound(to: Float.self)[index]
        }
        return array[index].floatValue
    }

    private static func detectFaces(in image: CGImage) throws -> [VNFaceObservation] {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        try handler.perform([request])
        return request.results ?? []
    }

    private static func makeROIInput(from faces: [VNFaceObservation]) throws -> MLMultiArray {
        let rois = try MLMultiArray(shape: [1, 15], dataType: .float32)
        let pointer = rois.dataPointer.assumingMemoryBound(to: Float.self)
        for index in 0..<rois.count { pointer[index] = 0 }
        for (index, face) in faces.prefix(3).enumerated() {
            let offset = index * 5
            pointer[offset] = face.confidence
            pointer[offset + 1] = Float(face.boundingBox.minX)
            pointer[offset + 2] = Float(face.boundingBox.minY)
            pointer[offset + 3] = Float(face.boundingBox.width)
            pointer[offset + 4] = Float(face.boundingBox.height)
        }
        // The recovered CoreML graph ends with `identity(rois)` and does not feed
        // this tensor into its output. Populating it still preserves the original
        // generated model contract and makes the data ready if the model is replaced.
        return rois
    }

    private static func fallbackResult(
        imageURL: URL,
        options: SkinMaskingOptions
    ) throws -> ICMaskResult? {
        let cgImage = try SegmentationImagePreprocessor.loadCGImage(imageURL: imageURL)
        let prepared = try SegmentationImagePreprocessor.prepare(
            cgImage: cgImage,
            targetSize: modelSize,
            normalization: .zeroToOne
        )
        return pixelSkinFallback(
            prepared: prepared,
            faces: try detectFaces(in: cgImage),
            options: options
        )
    }

    private static func pixelSkinFallback(
        prepared: SegmentationPreparedImage,
        faces: [VNFaceObservation],
        options: SkinMaskingOptions
    ) -> ICMaskResult? {
        guard options.includeBodySkin || options.includeFaceSkin else { return nil }
        let width = prepared.contentWidth
        let height = prepared.contentHeight
        let offsetX = Int(prepared.contentRect.minX.rounded())
        let offsetY = Int(prepared.contentRect.minY.rounded())
        var samples = [Float](repeating: 0, count: width * height)

        for y in 0..<height {
            for x in 0..<width {
                let sourceIndex = ((y + offsetY) * prepared.targetSize + x + offsetX) * 4
                let red = Float(prepared.pixels[sourceIndex]) / 255
                let green = Float(prepared.pixels[sourceIndex + 1]) / 255
                let blue = Float(prepared.pixels[sourceIndex + 2]) / 255
                var weight = skinLikelihood(red: red, green: green, blue: blue)
                if !options.includeBodySkin {
                    weight *= faceRegionWeight(x: x, y: y, width: width, height: height, faces: faces)
                }
                samples[y * width + x] = weight
            }
        }

        // Measured BLOCKED(original parity): the People-matting pipeline is the
        // compiled segmentation family (session CreateV1 0x11e173c, FindMaskForSkinV1
        // 0x11e2cf4, MaskRefine 0x11e35d0 with its original/refined bitmap + settings
        // ABI) over the bundled FaceMaskingModel.mlmodelc. This color/face fallback is
        // deliberately pixel-derived, but it cannot reproduce semantic body-skin
        // separation when the bundled model is unavailable.
        return ICMaskResult(samples: samples, width: width, height: height)
    }

    static func skinLikelihood(red: Float, green: Float, blue: Float) -> Float {
        let maximum = max(red, max(green, blue))
        let minimum = min(red, min(green, blue))
        let chroma = maximum - minimum
        let cb = 0.5 - 0.168736 * red - 0.331264 * green + 0.5 * blue
        let cr = 0.5 + 0.5 * red - 0.418688 * green - 0.081312 * blue
        let cbWeight = softRange(cb, low: 0.24, high: 0.53, feather: 0.08)
        let crWeight = softRange(cr, low: 0.52, high: 0.75, feather: 0.08)
        let colorWeight = min(1, max(0, (chroma - 0.015) / 0.12))
        let luminanceWeight = min(1, max(0, (maximum - 0.035) / 0.18))
        return min(1, max(0, cbWeight * crWeight * colorWeight * luminanceWeight))
    }

    private static func softRange(_ value: Float, low: Float, high: Float, feather: Float) -> Float {
        let lower = min(1, max(0, (value - (low - feather)) / feather))
        let upper = min(1, max(0, ((high + feather) - value) / feather))
        return min(lower, upper)
    }

    private static func faceRegionWeight(
        x: Int,
        y: Int,
        width: Int,
        height: Int,
        faces: [VNFaceObservation]
    ) -> Float {
        guard !faces.isEmpty else { return 0 }
        let pointX = CGFloat(x) / CGFloat(width)
        let pointY = CGFloat(y) / CGFloat(height)
        for face in faces {
            let box = face.boundingBox
            let topOriginBox = CGRect(
                x: box.minX,
                y: 1 - box.maxY,
                width: box.width,
                height: box.height
            ).insetBy(dx: -box.width * 0.2, dy: -box.height * 0.2)
            let faceAndNeck = CGRect(
                x: topOriginBox.minX,
                y: topOriginBox.minY,
                width: topOriginBox.width,
                height: topOriginBox.height * 1.45
            )
            if faceAndNeck.contains(CGPoint(x: pointX, y: pointY)) { return 1 }
        }
        return 0
    }
}
