import CoreGraphics
import CoreImage
import Foundation

/// Full source-coordinate RGB16 guide, never a viewer thumbnail or luminance proxy.
public enum MaskRefineGuideRenderer {
    public enum Destination: Int32, CaseIterable {
        case automask20 = 20
        case computedLuma23 = 23

        var renderDestination: IC_RenderDestination {
            switch self {
            case .automask20: return .automask20
            case .computedLuma23: return .computedLuma23
            }
        }
    }

    public struct Guide {
        public let width: Int
        public let height: Int
        public let rgb16: [UInt16]
    }

    public enum Failure: Error, Equatable {
        case invalidGeometry
        case sourceDimensionsMismatch
        case colorSpaceUnavailable
        case renderFailed
    }

    /// A dialog owns one immutable settings snapshot and one lazily rendered guide.
    /// Serializing the first render also prevents slider events from decoding the
    /// same full-resolution RAW concurrently. Failed loads are not cached as pixels.
    public final class Source {
        public let url: URL
        public let width: Int
        public let height: Int
        public let settings: IC_ProcessSettings
        public let destination: Destination
        private let lock = NSLock()
        private var cached: Result<Guide, Error>?

        public init(url: URL, width: Int, height: Int, settings: IC_ProcessSettings,
                    destination: Destination = .automask20) {
            self.url = url
            self.width = width
            self.height = height
            self.settings = settings
            self.destination = destination
        }

        public func load() throws -> Guide {
            lock.lock()
            defer { lock.unlock() }
            if let cached { return try cached.get() }
            let result = Result {
                try MaskRefineGuideRenderer.render(from: url, settings: settings,
                                                   width: width, height: height, destination: destination)
            }
            cached = result
            return try result.get()
        }
    }

    /// Recovered potHighresAutomask (20) outer overrides, applied to a value copy.
    /// TODO(original stage parity): output 20 and computed-Luma output 23 share
    /// these overrides but NOT their chains. RAW 20 exits at 0x15298f8; developed
    /// RGB 20/21 exit at 0x1530814. Output 23 keeps post-resampling exposure,
    /// curves and ICC before 0x152b704. The reconstructed chain below now has
    /// a distinct destination/cache identity for 23 with the proven
    /// source-grid/fixed-profile/finishing policy. Output 20's early cut and
    /// native development arithmetic are still missing; do not claim pixel parity.
    /// The caller applies destination-specific handle exclusion: Refine clears
    /// every current/later handle; Luma clears resolved zero-cover handles only.
    public static func guideSettings(from snapshot: IC_ProcessSettings) -> IC_ProcessSettings {
        var settings = snapshot
        // ProcessHighresImage 0x1139f50...0x1139f88 disables the global color
        // correction count and flip. 0x113a348...0x113a394 additionally neutralizes
        // Ex rotation/keystone, lens geometric aberration, scale and crop. The last
        // bool is false in IC_MaskRefine, so the crop is the entire source grid.
        settings.colorCorrectionList.count = 0
        settings.geometry = IC_KeystoneRaw()
        settings.flipHorizontal = false
        settings.flipVertical = false
        settings.lensCorrection.distortion = 0
        // +0xebfc is the global unsharp amount, not a geometry field:
        // SettingsToSettingsEx 0x115497c copies it to Ex+0xe0, consumed by
        // UnsharpMaskLinear::MatchSettings 0x14dec10. Highres clears it at
        // 0x1139f84...0x1139f88; earlier local sharpening remains unchanged.
        settings.sharpening.amount = 0
        // 0x113a2b8...0x113a318 forces builtin profile 8: Adobe RGB (1998).
        // Conversion happens once at readback, independently of viewer proofing.
        settings.outputProfileID = nil
        settings.isSoftProofingEnabled = false
        settings.proofingProfileID = nil
        settings.showGamutWarning = false
        return settings
    }

    public static func render(from url: URL, settings: IC_ProcessSettings,
                              width: Int, height: Int, destination: Destination = .automask20) throws -> Guide {
        guard validGeometry(width: width, height: height) else { throw Failure.invalidGeometry }
        let source = try FullResolutionImageSource.load(from: url)
        return try render(source: source, settings: settings, width: width, height: height, destination: destination)
    }

    static func render(source: CIImage, settings: IC_ProcessSettings,
                       width: Int, height: Int, destination: Destination = .automask20) throws -> Guide {
        guard validGeometry(width: width, height: height) else { throw Failure.invalidGeometry }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard source.extent == bounds else { throw Failure.sourceDimensionsMismatch }
        guard let outputSpace = CGColorSpace(name: CGColorSpace.adobeRGB1998),
              let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
            throw Failure.colorSpaceUnavailable
        }
        let context = CIContext(options: [
            .workingFormat: CIFormat.RGBAf,
            .workingColorSpace: workingSpace,
            .cacheIntermediates: false
        ])
        let pipeline = RawImageEngine.RenderPipeline(sourceImage: source, context: context)
        let image = pipeline.process(settings: guideSettings(from: settings), quality: .render,
                                     isLiveDrag: false, viewport: nil, destination: destination.renderDestination)
        // TODO(original RAW/color parity): replace Apple's CFA decoder and the
        // reconstructed development operations with the original destination-
        // specific stages (including output-20 cuts and pyramid prepasses). The
        // recovered source/layer/profile/destination contract
        // is implemented here, NOT bitwise native RAW/ICC parity. Apple's nominal
        // Adobe RGB profile is not asserted equal to builtin 8's matrix/TRC bits
        // (the native curv gamma is 563/256). Do not use a viewer/sRGB fallback.
        guard image.extent == bounds,
              let rendered = context.createCGImage(image, from: bounds, format: .RGBA16,
                                                   colorSpace: outputSpace, deferred: false),
              rendered.bitsPerComponent == 16, rendered.bitsPerPixel == 64,
              let data = rendered.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data),
              rendered.bytesPerRow >= width * 8,
              CFDataGetLength(data) >= rendered.bytesPerRow * height else {
            throw Failure.renderFailed
        }
        let littleEndian = rendered.bitmapInfo.contains(.byteOrder16Little)
        var rgb = [UInt16](repeating: 0, count: width * height * 3)
        // CGImage scanlines are top-down, matching drawing-mask row order.
        for row in 0..<height {
            for column in 0..<width {
                let offset = row * rendered.bytesPerRow + column * 8
                for channel in 0..<3 {
                    let first = UInt16(bytes[offset + channel * 2])
                    let second = UInt16(bytes[offset + channel * 2 + 1])
                    rgb[(row * width + column) * 3 + channel] = littleEndian
                        ? first | second << 8 : first << 8 | second
                }
            }
        }
        return Guide(width: width, height: height, rgb16: rgb)
    }

    private static func validGeometry(width: Int, height: Int) -> Bool {
        (1...16384).contains(width) && (1...16384).contains(height)
            && width * height <= 64 * 1024 * 1024
    }
}
