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

    /// Outer overrides shared by the two high-resolution native destinations.
    /// The caller excludes layer handles according to the requested destination.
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
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let hasNativeRepair = !settings.nativeRepairLayers.isEmpty
        let hasEarlierLayer = settings.localAdjustments.contains {
            $0.isVisible && $0.opacity > 0 && ($0.maskData != nil || !$0.repairArrows.isEmpty)
        }
        let canReadEarly = !hasNativeRepair && !hasEarlierLayer
        let canUseCamera = destination == .computedLuma23 || !hasEarlierLayer
        if canUseCamera,
           let guide = try renderEOSR(from: url, settings: settings, bounds: bounds, destination: destination) {
            return guide
        }
        guard !settings.lensCorrection.requiresLCC else { throw Failure.renderFailed }
        let source = try FullResolutionImageSource.loadWithMetadata(from: url, whiteBalance: settings.rawWhiteBalance,
                                                                   preserveEncodedRGB: canReadEarly)
        if hasNativeRepair {
            guard source.hasLinearSRGBCoverBasis,
                  settings.rawWhiteBalance.map({ $0.target == $0.asShot }) != false,
                  let repaired = NativeCoverRenderOperation.apply(input: source.image, repairs: settings.nativeRepairLayers,
                                                                  analysisSource: source.image) else { throw Failure.renderFailed }
            if destination == .automask20 && !hasEarlierLayer {
                return try renderSensorGuide(source: repaired, gains: .init(repeating: 1), bounds: bounds)
            }
            return try render(source: repaired, settings: settings, width: width, height: height, destination: destination)
        }
        if !source.isRAW && canReadEarly {
            // The developed-image path preserves the original encoded RGB samples.
            return try readGuide(source.image, bounds: bounds, encodedRGB: true)
        }
        return try render(source: source.image, settings: settings, width: width, height: height, destination: destination)
    }

    static func render(source: CIImage, settings: IC_ProcessSettings,
                       width: Int, height: Int, destination: Destination = .automask20) throws -> Guide {
        guard validGeometry(width: width, height: height) else { throw Failure.invalidGeometry }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard source.extent == bounds else { throw Failure.sourceDimensionsMismatch }
        guard let context else { throw Failure.colorSpaceUnavailable }
        let pipeline = RawImageEngine.RenderPipeline(sourceImage: source, context: context)
        guard let image = pipeline.process(settings: settings, quality: .render, isLiveDrag: false,
                                           viewport: nil, destination: destination.renderDestination),
              image.extent == bounds else { throw Failure.renderFailed }
        return try readGuide(image, bounds: bounds, encodedRGB: false)
    }

    private static func renderEOSR(from url: URL, settings: IC_ProcessSettings, bounds: CGRect,
                                   destination: Destination) throws -> Guide? {
        guard bounds.size == CaptureOneCameraProfile.eosRSize,
              url.pathExtension.lowercased() == "cr3" || OriginalImageInput.isPackage(url) else { return nil }
        if destination == .computedLuma23 {
            let profile = settings.inputProfileID ?? CaptureOneCameraProfile.eosRDefault
            guard profile.hasPrefix("CanonEOSR-"), CaptureOneCameraProfile.colorSpace(named: profile) != nil else { return nil }
        }
        guard let version = RawImageEngine.SourceVersion(at: url), let input = try? OriginalImageInput(at: url),
              input.extensionHint.lowercased() == "cr3", let camera = OriginalWhiteBalance(original: input),
              !settings.lensCorrection.requiresLCC || settings.lensCorrection.hasLCCCalibration,
              let source = input.eosRCameraRGB(lcc: settings.lensCorrection.lccColorCast,
                                              dust: settings.lensCorrection.activeLCCDust),
              RawImageEngine.SourceVersion(at: url) == version,
              let repaired = RawImageEngine.repairCameraRGB(source, settings: settings) else { return nil }
        switch destination {
        case .automask20:
            guard let gains = camera.sensorGains(for: settings),
                  let lit = RawImageEngine.applyUniformLight(to: repaired, lens: settings.lensCorrection)
            else { return nil }
            return try renderSensorGuide(source: lit, gains: gains, bounds: bounds)
        case .computedLuma23:
            guard let (developed, remaining) = RawImageEngine.prepareCameraRGB(repaired, camera: camera,
                                                                               settings: guideSettings(from: settings))
            else { return nil }
            return try render(source: developed, settings: remaining, width: Int(bounds.width),
                              height: Int(bounds.height), destination: destination)
        }
    }

    static func renderSensorGuide(source: CIImage, gains: SIMD3<Double>, bounds: CGRect) throws -> Guide {
        guard source.extent == bounds else { throw Failure.sourceDimensionsMismatch }
        let balanced = RawImageEngine.applyCameraGains(gains, to: source)
        // RAW output 20 exits before exposure, film and output ICC at 0x15298f8.
        // Convert32fTo16 (0x13c2194) truncates saturated sensor codes.
        guard let pixels = truncateSensorCodes?.apply(extent: bounds, arguments: [balanced]) else {
            throw Failure.renderFailed
        }
        return try readGuide(pixels, bounds: bounds, encodedRGB: true)
    }

    private static let truncateSensorCodes = CIColorKernel(source: """
        kernel vec4 truncateSensorCodes(__sample pixel) {
            vec3 codes = floor(clamp(unpremultiply(pixel).rgb, 0.0, 1.0) * 65535.0);
            return premultiply(vec4(codes / 65535.0, pixel.a));
        }
        """)

    private static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
    private static let context = workingSpace.map { space in
        CIContext(options: [.workingFormat: CIFormat.RGBAf, .workingColorSpace: space, .cacheIntermediates: false])
    }

    private static func readGuide(_ image: CIImage, bounds: CGRect, encodedRGB: Bool) throws -> Guide {
        guard image.extent == bounds else { throw Failure.sourceDimensionsMismatch }
        let width = Int(bounds.width), height = Int(bounds.height)
        let output = encodedRGB ? workingSpace : CGColorSpace(name: CGColorSpace.adobeRGB1998)
        guard let output, let context else { throw Failure.colorSpaceUnavailable }
        // A CGImage round trip can quantize opaque RGB16 inputs even with a
        // float working format. Read native-endian RGBA16 into owned storage.
        let count = width * height
        var rgba = [UInt16](repeating: 0, count: count * 4)
        do {
            try rgba.withUnsafeMutableBytes { bytes in
                guard let address = bytes.baseAddress else { throw Failure.renderFailed }
                let destination = CIRenderDestination(bitmapData: address, width: width, height: height,
                                                      bytesPerRow: width * 8, format: .RGBA16)
                destination.colorSpace = output
                destination.alphaMode = .premultiplied
                destination.isFlipped = true // Drawing masks start with the top scanline.
                let task = try context.startTask(toRender: image, from: bounds, to: destination, at: .zero)
                _ = try task.waitUntilCompleted()
            }
        } catch {
            throw Failure.renderFailed
        }
        var rgb = [UInt16](repeating: 0, count: count * 3)
        for pixel in 0..<count {
            rgb[pixel * 3] = rgba[pixel * 4]
            rgb[pixel * 3 + 1] = rgba[pixel * 4 + 1]
            rgb[pixel * 3 + 2] = rgba[pixel * 4 + 2]
        }
        return Guide(width: width, height: height, rgb16: rgb)
    }

    private static func validGeometry(width: Int, height: Int) -> Bool {
        (1...16384).contains(width) && (1...16384).contains(height)
            && width * height <= 64 * 1024 * 1024
    }
}
