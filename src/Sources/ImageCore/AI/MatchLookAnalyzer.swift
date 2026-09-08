import CoreGraphics
import CoreML
import Foundation

/// Adjustment flags recovered from `IC_LookMatchingAdjustmentsFlags` in ImageCore.
public struct MatchLookAdjustmentOptions: OptionSet, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let contrast = Self(rawValue: 1 << 1)
    public static let brightness = Self(rawValue: 1 << 2)
    public static let saturation = Self(rawValue: 1 << 3)
    public static let hdrWhiteBlack = Self(rawValue: 1 << 4)
    public static let basicColorEdits = Self(rawValue: 1 << 5)
    public static let lumaCurve = Self(rawValue: 1 << 6)
    public static let colorChannelCurves = Self(rawValue: 1 << 7)
    public static let colorBalanceHMS = Self(rawValue: 1 << 8)
    public static let blackAndWhite = Self(rawValue: 1 << 9)
    public static let exposure = Self(rawValue: 1 << 10)
    public static let whiteBalance = Self(rawValue: 1 << 11)
    public static let hdrHighlightShadow = Self(rawValue: 1 << 12)
    public static let targetLevels = Self(rawValue: 1 << 13)
    public static let colorBalanceMaster = Self(rawValue: 1 << 14)

    public static let colorModel: Self = [
        .basicColorEdits,
        .hdrHighlightShadow,
        .hdrWhiteBlack,
        .colorBalanceHMS,
        .colorBalanceMaster,
        .targetLevels,
        .colorChannelCurves,
        .lumaCurve,
        .saturation
    ]

    public static let all: Self = [
        .brightness,
        .contrast,
        .colorModel,
        .blackAndWhite,
        .exposure,
        .whiteBalance
    ]
}

public struct MatchLookExposureWhiteBalance: Equatable, Sendable {
    public let exposure: Float
    public let temperature: Float
    public let tint: Float

    public init(exposure: Float, temperature: Float, tint: Float) {
        self.exposure = exposure
        self.temperature = temperature
        self.tint = tint
    }
}

public struct MatchLookBrightnessContrast: Equatable, Sendable {
    public let contrast: Float
    public let brightness: Float

    public init(contrast: Float, brightness: Float) {
        self.contrast = contrast
        self.brightness = brightness
    }
}

public struct MatchLookBasicColorEdit: Equatable, Sendable {
    public let hue: Float
    public let saturation: Float
    public let lightness: Float

    public init(hue: Float, saturation: Float, lightness: Float) {
        self.hue = hue
        self.saturation = saturation
        self.lightness = lightness
    }
}

public struct MatchLookColorAnalysis: Equatable, Sendable {
    public let unusedModelPrefix: [Float]
    public let highlightsShadows: [Float]
    public let whitesBlacks: [Float]
    public let targetLevels: [Float]
    public let colorBalanceMaster: [Float]
    public let colorBalanceHMS: [Float]
    public let saturation: Float
    public let basicColorEdits: [MatchLookBasicColorEdit]
    public let lumaCurve: [Float]
    public let colorChannelCurves: [Float]

    public init(
        unusedModelPrefix: [Float],
        highlightsShadows: [Float],
        whitesBlacks: [Float],
        targetLevels: [Float],
        colorBalanceMaster: [Float],
        colorBalanceHMS: [Float],
        saturation: Float,
        basicColorEdits: [MatchLookBasicColorEdit],
        lumaCurve: [Float],
        colorChannelCurves: [Float]
    ) {
        self.unusedModelPrefix = unusedModelPrefix
        self.highlightsShadows = highlightsShadows
        self.whitesBlacks = whitesBlacks
        self.targetLevels = targetLevels
        self.colorBalanceMaster = colorBalanceMaster
        self.colorBalanceHMS = colorBalanceHMS
        self.saturation = saturation
        self.basicColorEdits = basicColorEdits
        self.lumaCurve = lumaCurve
        self.colorChannelCurves = colorChannelCurves
    }
}

public struct MatchLookBlackAndWhiteAnalysis: Equatable, Sendable {
    public let enabledProbability: Float
    public let colorSensitivities: [Float]

    public init(enabledProbability: Float, colorSensitivities: [Float]) {
        self.enabledProbability = enabledProbability
        self.colorSensitivities = colorSensitivities
    }
}

public struct MatchLookAnalysis: Equatable, Sendable {
    public let exposureWhiteBalance: MatchLookExposureWhiteBalance?
    public let brightnessContrast: MatchLookBrightnessContrast?
    public let color: MatchLookColorAnalysis?
    public let blackAndWhite: MatchLookBlackAndWhiteAnalysis?

    public init(
        exposureWhiteBalance: MatchLookExposureWhiteBalance?,
        brightnessContrast: MatchLookBrightnessContrast?,
        color: MatchLookColorAnalysis?,
        blackAndWhite: MatchLookBlackAndWhiteAnalysis?
    ) {
        self.exposureWhiteBalance = exposureWhiteBalance
        self.brightnessContrast = brightnessContrast
        self.color = color
        self.blackAndWhite = blackAndWhite
    }
}

public enum MatchLookAnalyzerError: LocalizedError {
    case invalidImage
    case invalidOutput(model: MatchLookModel.Variant, expected: Int, actual: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "The Match Look source image could not be decoded."
        case let .invalidOutput(model, expected, actual):
            return "\(model.rawValue) returned \(actual) values; \(expected) were expected."
        }
    }
}

public protocol MatchLookAnalyzing {
    func analyze(imageURL: URL, options: MatchLookAdjustmentOptions) throws -> MatchLookAnalysis
    func analyze(cgImage: CGImage, options: MatchLookAdjustmentOptions) throws -> MatchLookAnalysis
}

/// Runs Capture One's bundled Match Look models using the contracts recovered from ImageCore.
public final class MatchLookAnalyzer: MatchLookAnalyzing {
    public static let shared = MatchLookAnalyzer()

    private var models: [MatchLookModel.Variant: MatchLookModel] = [:]
    private let modelLock = NSLock()

    public init() {}

    public func analyze(
        imageURL: URL,
        options: MatchLookAdjustmentOptions = .all
    ) throws -> MatchLookAnalysis {
        guard let image = try? MatchLookImagePreprocessor.loadCGImage(imageURL: imageURL) else {
            throw MatchLookAnalyzerError.invalidImage
        }
        return try analyze(cgImage: image, options: options)
    }

    public func analyze(
        cgImage: CGImage,
        options: MatchLookAdjustmentOptions = .all
    ) throws -> MatchLookAnalysis {
        var exposureOutput: [Float]?
        var brightnessOutput: [Float]?
        var colorOutput: [Float]?
        var blackAndWhiteOutput: [Float]?
        var prepared384: MLMultiArray?

        func input384() throws -> MLMultiArray {
            if let prepared384 {
                return prepared384
            }
            let input = try MatchLookImagePreprocessor.prepare(cgImage: cgImage, targetSize: 384)
            prepared384 = input
            return input
        }

        if !options.intersection([.exposure, .whiteBalance]).isEmpty {
            exposureOutput = try predict(variant: .exposure, input: input384())
        }

        if !options.intersection([.brightness, .contrast]).isEmpty {
            brightnessOutput = try predict(variant: .brightness, input: input384())
        }

        if !options.intersection(.colorModel).isEmpty {
            colorOutput = try predict(variant: .color, input: input384())
        }

        if options.contains(.blackAndWhite) {
            let input = try MatchLookImagePreprocessor.prepare(cgImage: cgImage, targetSize: 224)
            blackAndWhiteOutput = try predict(variant: .bw, input: input)
        }

        return try Self.decode(
            exposureOutput: exposureOutput,
            brightnessOutput: brightnessOutput,
            colorOutput: colorOutput,
            blackAndWhiteOutput: blackAndWhiteOutput
        )
    }

    static func decode(
        exposureOutput: [Float]? = nil,
        brightnessOutput: [Float]? = nil,
        colorOutput: [Float]? = nil,
        blackAndWhiteOutput: [Float]? = nil
    ) throws -> MatchLookAnalysis {
        let exposureWhiteBalance = try exposureOutput.map { output in
            try require(output, count: 3, model: .exposure)
            return MatchLookExposureWhiteBalance(
                exposure: output[0] * 8 - 4,
                temperature: output[1] * 28_000 - 14_000,
                tint: output[2] * 200 - 100
            )
        }

        let brightnessContrast = try brightnessOutput.map { output in
            try require(output, count: 2, model: .brightness)
            // The original MatchLookSettings declaration orders flag 0x2 as contrast
            // and flag 0x4 as brightness. The provider consumes output 0 for 0x4.
            return MatchLookBrightnessContrast(
                contrast: output[1] * 100 - 50,
                brightness: output[0] * 100 - 50
            )
        }

        let color = try colorOutput.map { output in
            try require(output, count: 68, model: .color)
            let edits = stride(from: 24, to: 48, by: 3).map { index in
                MatchLookBasicColorEdit(
                    hue: output[index] * 60 - 30,
                    saturation: output[index + 1] * 160 - 80,
                    lightness: output[index + 2] * 10 - 5
                )
            }
            return MatchLookColorAnalysis(
                // The original extractLook routine starts consuming this model at
                // index 5. Keep the prefix visible until its training contract is recovered.
                unusedModelPrefix: Array(output[0..<5]),
                highlightsShadows: Array(output[5..<7]).map { $0 * 200 - 100 },
                whitesBlacks: Array(output[7..<9]).map { $0 * 200 - 100 },
                targetLevels: Array(output[9..<11]),
                colorBalanceMaster: Array(output[11..<14]).map { $0 + 0.5 },
                colorBalanceHMS: Array(output[14..<23]).map { $0 + 0.5 },
                saturation: output[23] * 200 - 100,
                basicColorEdits: edits,
                lumaCurve: Array(output[48..<53]),
                colorChannelCurves: Array(output[53..<68])
            )
        }

        let blackAndWhite = try blackAndWhiteOutput.map { output in
            try require(output, count: 7, model: .bw)
            return MatchLookBlackAndWhiteAnalysis(
                enabledProbability: output[0],
                colorSensitivities: Array(output[1..<7]).map { $0 * 200 - 100 }
            )
        }

        return MatchLookAnalysis(
            exposureWhiteBalance: exposureWhiteBalance,
            brightnessContrast: brightnessContrast,
            color: color,
            blackAndWhite: blackAndWhite
        )
    }

    private static func require(
        _ output: [Float],
        count: Int,
        model: MatchLookModel.Variant
    ) throws {
        guard output.count == count else {
            throw MatchLookAnalyzerError.invalidOutput(model: model, expected: count, actual: output.count)
        }
    }

    private func predict(variant: MatchLookModel.Variant, input: MLMultiArray) throws -> [Float] {
        let output = try model(for: variant).prediction(input: MatchLookModelInput(input: input)).output
        return (0..<output.count).map { output[$0].floatValue }
    }

    private func model(for variant: MatchLookModel.Variant) throws -> MatchLookModel {
        modelLock.lock()
        defer { modelLock.unlock() }
        if let model = models[variant] {
            return model
        }
        let model = try MatchLookModel(variant: variant, configuration: AIConfiguration.default)
        models[variant] = model
        return model
    }
}

struct MatchLookPreparedImage {
    let input: MLMultiArray
    let pixels: [UInt8]
    let targetSize: Int
}

enum MatchLookImagePreprocessor {
    static func loadCGImage(imageURL: URL) throws -> CGImage {
        try SegmentationImagePreprocessor.loadCGImage(imageURL: imageURL)
    }

    static func prepare(cgImage: CGImage, targetSize: Int) throws -> MLMultiArray {
        try prepareImage(cgImage: cgImage, targetSize: targetSize).input
    }

    static func prepareImage(cgImage: CGImage, targetSize: Int) throws -> MatchLookPreparedImage {
        guard targetSize > 0, cgImage.width > 0, cgImage.height > 0 else {
            throw MatchLookAnalyzerError.invalidImage
        }

        var pixels = [UInt8](repeating: 0, count: targetSize * targetSize * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels,
                  width: targetSize,
                  height: targetSize,
                  bitsPerComponent: 8,
                  bytesPerRow: targetSize * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            throw MatchLookAnalyzerError.invalidImage
        }

        // ImageCore uses OpenCV blobFromImage(size, crop: false), which stretches
        // the complete source into the model square instead of letterboxing it.
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: CGFloat(targetSize))
        context.scaleBy(x: 1, y: -1)
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetSize, height: targetSize))

        let input = try MLMultiArray(
            shape: [1, 3, NSNumber(value: targetSize), NSNumber(value: targetSize)],
            dataType: .float32
        )
        let planeSize = targetSize * targetSize
        let values = input.dataPointer.assumingMemoryBound(to: Float.self)
        for index in 0..<planeSize {
            values[index] = (Float(pixels[index * 4]) - 127.5) / 127.5
            values[planeSize + index] = (Float(pixels[index * 4 + 1]) - 127.5) / 127.5
            values[planeSize * 2 + index] = (Float(pixels[index * 4 + 2]) - 127.5) / 127.5
        }

        return MatchLookPreparedImage(input: input, pixels: pixels, targetSize: targetSize)
    }
}
