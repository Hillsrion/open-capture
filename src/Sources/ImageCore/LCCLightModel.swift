import CoreImage
import Foundation
import RawSensorBridge

/// LightFalloff/Model stores one unsigned Q13 intercept and two signed Q13
/// gradients per grid point. Unlike Chroma, the origin is crop-relative.
package struct LCCLightModel: Hashable, Sendable {
    let width: Int
    let height: Int
    package let step: Int
    package let words: [UInt16]

    var columns: Int { (width + step / 2) / step }
    var rows: Int { (height + step / 2) / step }
    var left: Int { (width - step * (columns - 1)) / 4 * 2 }
    var top: Int { (height - step * (rows - 1)) / 4 * 2 }

    static func spacing(_ width: Int, _ height: Int, technical: Bool) -> Int {
        let n = max(64, max(width, height) / (technical ? 48 : 24))
        return n + n % 2
    }

    init(width: Int, height: Int, step: Int, words: [UInt16]) throws {
        guard (128...65536).contains(width), (128...65536).contains(height),
              width % 2 == 0, height % 2 == 0,
              [false, true].contains(where: { Self.spacing(width, height, technical: $0) == step })
        else { throw LCCColorCast.Failure.invalidProfile }
        self.width = width
        self.height = height
        self.step = step
        self.words = words
        guard columns > 0, rows > 0, words.count == 3 * columns * rows else {
            throw LCCColorCast.Failure.invalidProfile
        }
    }

    static func analyze(_ pixels: [UInt16], width: Int, height: Int, black: UInt16,
                        technical: Bool, clippingLevel: UInt16) throws -> (Self, LCCCalibration.Exposure) {
        guard (128...65536).contains(width), (128...65536).contains(height),
              pixels.count == width * height else { throw LCCColorCast.Failure.unsupported }
        let step = spacing(width, height, technical: technical)
        let count = 3 * ((width + step / 2) / step) * ((height + step / 2) / step)
        var words = [UInt16](repeating: 0, count: count)
        let status = OpenC1MeasureLCCLight(pixels, pixels.count, Int32(width), Int32(height), black,
                                         Int32(step), clippingLevel, &words, count)
        guard let exposure = LCCCalibration.Exposure(rawValue: Int(status)) else {
            throw LCCColorCast.Failure.unsupported
        }
        return try (Self(width: width, height: height, step: step, words: words), exposure)
    }
}

package struct LCCCalibration: Hashable, Sendable {
    package enum Exposure: Int, Sendable {
        case normal = 0, clipped = 45, poor = 46, severeSpots = 47

        func includingDustWarning(_ severe: Bool) -> Self {
            self == .normal && severe ? .severeSpots : self
        }
    }
    package let color: LCCColorCast
    package let light: LCCLightModel
    package let dust: LCCDustMap?

    package init(color: LCCColorCast, light: LCCLightModel, dust: LCCDustMap? = nil) throws {
        if let dust, dust.width != color.width || dust.height != color.height {
            throw LCCColorCast.Failure.invalidProfile
        }
        self.dust = dust
        guard color.width == light.width, color.height == light.height else {
            throw LCCColorCast.Failure.invalidProfile
        }
        self.color = color
        self.light = light
    }

    // 0x121c188..0x121c21c. The EOS R virtual IsPhaseOneImage returns
    // false, so the 16-bit store wraps black - 0x1126.
    static func eosRClippingLevel(black: UInt16) -> UInt16 { black &- 0x1126 }

    package static func analyze(at url: URL, technical: Bool, includeDust: Bool = false) throws
        -> (profile: Self, exposure: Exposure, archive: Data) {
        let input = try OriginalImageInput(at: url)
        guard let raw = input.eosRBayerMosaic() else { throw LCCColorCast.Failure.unsupported }
        let metadata = try input.eosRLCCMetadata()
        let size = CaptureOneCameraProfile.eosRSize
        let w = Int(size.width), h = Int(size.height)
        let color = try LCCColorCast.analyze(raw.pixels, width: w, height: h, black: raw.blackLevel)
        let clip = eosRClippingLevel(black: raw.blackLevel)
        let (light, exposure) = try LCCLightModel.analyze(raw.pixels, width: w, height: h, black: raw.blackLevel,
                                                         technical: technical, clippingLevel: clip)
        let (dust, severe) = includeDust
            ? try LCCDustMap.analyze(raw.pixels, width: w, height: h, black: raw.blackLevel)
            : (nil, false)
        let profile = try Self(color: color, light: light, dust: dust)
        let hash = try NativeLCCProfile.bitmapHash(raw.pixels, width: w, height: h)
        let archive = try NativeLCCProfile.encode(profile, metadata: metadata, hash: hash)
        return (profile, exposure.includingDustWarning(severe), archive)
    }
}

extension LCCLightModel {
    private final class Provider: NSObject {
        let model: LCCLightModel
        let amount: Float

        init(model: LCCLightModel, amount: Float) {
            self.model = model
            self.amount = amount
        }

        override func provideImageData(
            _ data: UnsafeMutableRawPointer, bytesPerRow rowBytes: Int, origin x: Int, _ y: Int,
            size width: Int, _ height: Int, userInfo: Any?
        ) {
            let stride = rowBytes / MemoryLayout<Float>.size
            let output = data.assumingMemoryBound(to: Float.self)
            let success = OpenC1LCCLightTile(output, stride, Int32(x), Int32(y), Int32(width), Int32(height),
                                             model.words, model.words.count, Int32(model.columns), Int32(model.rows),
                                             Int32(model.step), Int32(model.left), Int32(model.top), amount)
            // Core Image may ask for padding outside the extent of the image.
            if !success {
                for row in 0..<height {
                    output.advanced(by: row * stride).initialize(repeating: 1, count: width)
                }
            }
        }
    }

    private static let kernel = CIColorKernel(source: """
        kernel vec4 uniformLight(__sample image, __sample gain) {
            return vec4(image.rgb * gain.r, image.a);
        }
        """)

    package func apply(to source: CIImage, amount: Float) -> CIImage? {
        guard amount.isFinite, (0...100).contains(amount),
              source.extent == CGRect(x: 0, y: 0, width: width, height: height),
              columns >= 2, rows >= 2 else { return nil }
        guard amount >= 0.01 else { return source }
        // Model and provider both use sensor scanline order. A full-size
        // float map for the EOS R would otherwise consume 115 MiB per change.
        let gains = CIImage(imageProvider: Provider(model: self, amount: amount), size: width, height,
                            format: .Rf, colorSpace: nil, options: [.providerTileSize: 256])
        return Self.kernel?.apply(extent: source.extent, arguments: [source, gains])
    }
}
