import Foundation

/// IC_MaskRangeParametersLuma / the native `LumaRange` chunk (28 bytes).
/// The last word is a Bool byte followed by three opaque padding bytes, not a
/// UInt32 inversion flag. Imported padding is retained byte-for-byte.
public struct NativeLumaRangeParameters: Equatable, Codable, Sendable {
    /// _COLumaMaskDefaultParameters: arm64 ImageProcessing 0x44910 -> 0x4b578.
    /// Runtime presentation copies this record, not the nib's saved control state.
    public static let nativeDefault = try! NativeLumaRangeParameters(
        start: 20, end: 235, falloffStart: 0, falloffEnd: 255, radius: 0, sensitivity: 50)
    public let data: Data

    public init(data: Data) throws {
        guard data.count == 28 else { throw NativeLumaRangeMask.Failure.invalidParameters }
        let bytes = Array(data)
        for offset in stride(from: 0, to: 24, by: 4) {
            guard Float(bitPattern: Self.word(bytes, at: offset)).isFinite else {
                throw NativeLumaRangeMask.Failure.invalidParameters
            }
        }
        guard bytes[24] <= 1 else { throw NativeLumaRangeMask.Failure.invalidParameters }
        self.data = Data(bytes)
    }

    public init(start: Float, end: Float, falloffStart: Float, falloffEnd: Float,
                radius: Float = 0, sensitivity: Float = 50, inverted: Bool = false) throws {
        let values = [start, end, falloffStart, falloffEnd, radius, sensitivity]
        var bytes = values.flatMap { value in
            (0..<4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) }
        }
        bytes.append(contentsOf: [inverted ? 1 : 0, 0, 0, 0])
        try self.init(data: Data(bytes))
    }

    public var start: Float { value(at: 0) }
    public var end: Float { value(at: 4) }
    public var falloffStart: Float { value(at: 8) }
    public var falloffEnd: Float { value(at: 12) }
    public var radius: Float { value(at: 16) }
    public var sensitivity: Float { value(at: 20) }
    public var inverted: Bool { data[data.startIndex + 24] != 0 }

    private func value(at offset: Int) -> Float { Float(bitPattern: Self.word(Array(data), at: offset)) }
    private static func word(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << ($1 * 8) }
    }

    // Synthesized Decodable would bypass the validating raw-data initializer.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        try self.init(data: container.decode(Data.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(data)
    }
}

/// Independent arm64 Luma Range RGB16 -> Gray8 raster stages. Developing the
/// full-resolution RGB guide and composing the layer's source mask are separate
/// caller responsibilities, not replaced with thumbnail luminance here.
public enum NativeLumaRangeMask {
    public enum Attachment {
        case add(NativeMaskCompositionParameters.Mode)
        case edit(UUID)
    }

    /// AppCoreShared LumaMaskingPreviewHelper policy, above ImageProcessing's
    /// generic add/replace wrapper. Adding to a compound restores its numeric
    /// selection (0x3d27f0..0x3d280c), not arbitrary old root metadata.
    ///
    /// The measured apply names the incoming handle BEFORE the add
    /// (AppCoreShared 0x3d2724..0x3d274c: uniqueSubmaskName:targetMask: over
    /// the SUBMASK_LUMA template, then
    /// setSubmaskNameOnMaskHandle:newSubmaskName:error:), so the add's caller
    /// supplies the already-uniquified submask name; nil keeps the incoming
    /// mask's own userdata untouched (the edit/replace path never renames).
    public static func attaching(_ mask: NativeMaskArchive.CachedLumaMask, to source: NativeMaskArchive,
                                 operation: Attachment, newSubmaskName: String? = nil) throws -> NativeMaskAsset {
        guard source.masks.count == 1, let rootID = source.masks.first?.id else { throw Failure.invalidParameters }
        var input = try source.addingCachedLumaMask(mask)
        let edit: NativeMaskArchive.GraphEdit
        switch operation {
        case let .add(mode):
            guard mode == .add || mode == .intersect || mode == .subtract else { throw Failure.invalidParameters }
            input = try input.settingCompositionParameters(NativeMaskCompositionParameters(mode: mode), for: mask.id)
            if let newSubmaskName {
                input = try input.settingNameData(
                    NativeMaskMetadata.settingSubmaskName(newSubmaskName, in: mask.nameData), for: mask.id)
            }
            edit = .add(sourceID: mask.id)
        case let .edit(component): edit = .replace(componentID: component, sourceID: mask.id)
        }
        var result = try input.editingGraph(for: rootID, edit)
        if case .add = operation, let original = try source.compositeMask(for: rootID) {
            let name = try NativeMaskMetadata.settingSelectedSubmaskIndex(
                NativeMaskMetadata.selectedSubmaskIndex(in: original.nameData), in: Data())
            result = try result.settingNameData(name, for: rootID)
        }
        return try NativeMaskAsset(archive: result, id: rootID)
    }

    public enum Failure: Error, Equatable {
        case invalidGeometry
        case invalidGuide
        case invalidParameters
        case pixelLimitExceeded
    }

    /// IC_MaskRangeLumaCompute AFTER its ProcessHighresImage call: threshold,
    /// sensitivity-dependent FeatherFast, then FeatherFast or raw-guide Refine.
    /// Raw parameter bytes remain separate so callers can publish type 257 with
    /// the resulting cache without losing padding, inversion or undo identity.
    public static func computedMask(
        guideRGB16: [UInt16], width: Int, height: Int, parameters: NativeLumaRangeParameters,
        maximumPixels: Int = 64 * 1024 * 1024
    ) throws -> NativeMaskArchive.Raster {
        let radius = parameters.radius, sensitivity = parameters.sensitivity
        guard (0...300).contains(radius), (0...100).contains(sensitivity) else { throw Failure.invalidParameters }
        var mask = try thresholdMask(guideRGB16: guideRGB16, width: width, height: height,
                                     parameters: parameters, maximumPixels: maximumPixels)
        // Separate Float32 instructions match 0x11dc3f0...0x11dc424; do not
        // substitute Double percentages, blending or a fused multiply-add.
        let scaledSensitivity = sensitivity * Float(bitPattern: 0xbc23d70a)
        let remaining = scaledSensitivity + 1
        let amount = remaining * Float(bitPattern: 0x3dcccccd)
        let sigma = radius * amount
        if sigma > Float(bitPattern: 0x3c23d70a) {
            mask = try NativeDrawingMaskFeatherFast.feather(mask, radius: sigma)
        }
        if radius > Float(bitPattern: 0x3c23d70a) {
            if sensitivity < 0.5 {
                mask = try NativeDrawingMaskFeatherFast.feather(mask, radius: radius * 1.25)
            } else {
                let epsilon = refinementEpsilon(sensitivity: sensitivity)
                mask = try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: guideRGB16,
                    radius: radius, epsilon: epsilon, squareRootGuide: false)
            }
        }
        return mask
    }

    static func refinementEpsilon(sensitivity: Float) -> Float {
        let fraction = sensitivity / -50
        let shifted = fraction + 1
        let exponent = shifted * 6
        let base = exp2f(exponent) * 4096
        let tail = exp2f(-sensitivity) * 1000000
        return max(32, tail + base)
    }

    public static func thresholdMask(
        guideRGB16: [UInt16], width: Int, height: Int, parameters: NativeLumaRangeParameters,
        maximumPixels: Int = 64 * 1024 * 1024
    ) throws -> NativeMaskArchive.Raster {
        let count = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !count.overflow else { throw Failure.invalidGeometry }
        guard maximumPixels > 0, count.partialValue <= maximumPixels else { throw Failure.pixelLimitExceeded }
        let samples = count.partialValue.multipliedReportingOverflow(by: 3)
        guard !samples.overflow, guideRGB16.count == samples.partialValue else { throw Failure.invalidGuide }

        // Native > 0.1 comparison is intentional: hard and crossed handles use
        // finite +/-2550 slopes, not an ideal step or reordered/clamped handles.
        let risingWidth = parameters.start - parameters.falloffStart
        let fallingWidth = parameters.falloffEnd - parameters.end
        let rising: Float = risingWidth > 0.1 ? 255 / risingWidth : 2550
        let falling: Float = fallingWidth > 0.1 ? -255 / fallingWidth : -2550
        let start = parameters.start, end = parameters.end, inverted = parameters.inverted
        let redWeight = Float(bitPattern: 0x3a987e08)
        let greenWeight = Float(bitPattern: 0x3b15aff2)
        let blueWeight = Float(bitPattern: 0x39e89045)
        var pixels = [UInt8](repeating: 0, count: count.partialValue)
        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                let red = Float(guideRGB16[index * 3]) * redWeight
                let green = Float(guideRGB16[index * 3 + 1]) * greenWeight
                let blue = Float(guideRGB16[index * 3 + 2]) * blueWeight
                let redGreen = red + green
                let luma = redGreen + blue
                let lower = (luma - start) * rising
                let upper = (luma - end) * falling
                // Worker tiles are 256x64. The final <4-column tile dispatches
                // REF; SIMD4 inverts BEFORE nearest-even conversion, REF AFTER.
                // These differ at half-integers (255 is odd). Preserve both.
                let tileWidth = min(256, width - (x / 256) * 256)
                if tileWidth >= 4 {
                    let value = min(lower, upper) + 255
                    let selected = inverted ? 255 - value : value
                    pixels[index] = gray8(selected)
                } else {
                    let value = min(lower + 255, upper + 255)
                    let byte = gray8(value)
                    pixels[index] = inverted ? 255 - byte : byte
                }
            }
        }
        return .init(width: width, height: height, pixels: pixels)
    }

    private static func gray8(_ value: Float) -> UInt8 {
        // Saturation precedes Int conversion, including finite-parameter slopes
        // whose Float intermediate overflows. No unchecked Float -> Int traps.
        if value <= 0 { return 0 }
        if value >= 255 { return 255 }
        return UInt8(value.rounded(.toNearestOrEven))
    }
}
