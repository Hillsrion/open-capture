import CoreImage
import CTurboJPEG
import ImageIO
import UniformTypeIdentifiers

/// The monochrome .cof is in sensor axes. Keep bytes out of the color pipeline
/// and threshold only after resampling to the destination.
package struct FocusMaskSignal: Sendable {
    let bytes: Data
    let width: Int
    let height: Int
    let orientation: Int32
    let fromProxy: Bool

    package func projected(settings: IC_ProcessSettings) -> CIImage {
        var signal = CIImage(bitmapData: bytes, bytesPerRow: width,
                             size: CGSize(width: width, height: height), format: .A8, colorSpace: nil)
        if settings.geometry.nativeCanvasOrientation == nil {
            signal = signal.oriented(forExifOrientation: orientation)
        }
        return ICGeometryMapping(sourceSize: signal.extent.size, settings: settings).apply(to: signal)
    }

    static func decode(_ url: URL, orientation: Int32) -> Self? {
        guard let stamp = RawImageEngine.SourceVersion(at: url), stamp.byteCount <= 16_777_216,
              let data = try? Data(contentsOf: url), data.count == stamp.byteCount else { return nil }
        return decode(data, orientation: orientation, fromProxy: true)
    }

    private static func decode(_ data: Data, orientation: Int32, fromProxy: Bool) -> Self? {
        guard data.count > 4, let decoder = tj3Init(Int32(TJINIT_DECOMPRESS.rawValue)) else { return nil }
        defer { tj3Destroy(decoder) }
        return data.withUnsafeBytes { buffer in
            guard let input = buffer.bindMemory(to: UInt8.self).baseAddress,
                  tj3DecompressHeader(decoder, input, data.count) == 0,
                  tj3Get(decoder, Int32(TJPARAM_COLORSPACE.rawValue)) == Int32(TJCS_GRAY.rawValue)
            else { return nil }
            let w = Int(tj3Get(decoder, Int32(TJPARAM_JPEGWIDTH.rawValue)))
            let h = Int(tj3Get(decoder, Int32(TJPARAM_JPEGHEIGHT.rawValue)))
            guard (1...4096).contains(w), (1...4096).contains(h) else { return nil }
            var output = Data(count: w * h)
            let success = output.withUnsafeMutableBytes { pixels in
                tj3Decompress8(decoder, input, data.count, pixels.bindMemory(to: UInt8.self).baseAddress,
                               Int32(w), Int32(TJPF_GRAY.rawValue)) == 0
            }
            guard success else { return nil }
            return Self(bytes: output, width: w, height: h, orientation: orientation, fromProxy: fromProxy)
        }
    }

    // The proxy's lossy encoding affects threshold decisions. Keep the
    // round trip in memory so Capture One's cache is never modified.
    static func encodedSignal(_ pixels: Data, width: Int, height: Int, orientation: Int32) -> Self? {
        guard (1...4096).contains(width), (1...4096).contains(height), pixels.count == width * height,
              let encoder = tj3Init(Int32(TJINIT_COMPRESS.rawValue)) else { return nil }
        var jpeg: UnsafeMutablePointer<UInt8>?
        var length = 0
        defer {
            if let jpeg { tj3Free(jpeg) }
            tj3Destroy(encoder)
        }
        guard tj3Set(encoder, Int32(TJPARAM_QUALITY.rawValue), 80) == 0,
              tj3Set(encoder, Int32(TJPARAM_SUBSAMP.rawValue), Int32(TJSAMP_GRAY.rawValue)) == 0,
              pixels.withUnsafeBytes({ source in
                  tj3Compress8(encoder, source.bindMemory(to: UInt8.self).baseAddress, Int32(width),
                               Int32(width), Int32(height), Int32(TJPF_GRAY.rawValue), &jpeg, &length)
              }) == 0, let jpeg else { return nil }
        return decode(Data(bytes: jpeg, count: length), orientation: orientation, fromProxy: false)
    }

    static func estimate(_ input: OriginalImageInput, orientation: Int32, context: CIContext) -> Self? {
        guard !Task.isCancelled else { return nil }
        if let pixels = input.eosRFocus() {
            guard !Task.isCancelled else { return nil }
            return encodedSignal(pixels, width: 1000, height: 667, orientation: orientation)
        }
        // Other sensors still use an unsharpened camera decode.
        guard !Task.isCancelled else { return nil }
        guard let raw = input.rawFilter(using: { CIRAWFilter(imageURL: $0) }),
              raw.decoderVersion != .none else { return nil }
        raw.orientation = .up
        let longest = max(raw.nativeSize.width, raw.nativeSize.height)
        guard longest > 0 else { return nil }
        raw.scaleFactor = Float(min(1, 2000 / longest))
        if raw.isSharpnessSupported { raw.sharpnessAmount = 0 }
        if raw.isDetailSupported { raw.detailAmount = 0 }
        guard let image = raw.outputImage,
              (2...4096).contains(image.extent.width), (2...4096).contains(image.extent.height) else { return nil }
        let w = Int(image.extent.width), h = Int(image.extent.height)
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        context.render(image, toBitmap: &rgba, rowBytes: w * 4, bounds: image.extent, format: .RGBA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let width = w / 2, height = h / 2
        var output = Data(count: width * height)
        for y in 0..<height {
            if Task.isCancelled { return nil }
            for x in 0..<width {
                let i = (y * 2 * w + x * 2) * 4 + 1
                let a = Int(rgba[i]), b = Int(rgba[i + 4])
                let c = Int(rgba[i + w * 4]), d = Int(rgba[i + w * 4 + 4])
                output[y * width + x] = UInt8(clamping: abs(a - b) + abs(c - d) + abs(a - c) + abs(b - d))
            }
        }
        return Self(bytes: output, width: width, height: height, orientation: orientation, fromProxy: false)
    }
}

/// Serialize expensive cold RAW decodes and reuse the immutable signal across
/// thumbnails, variants and Viewer. A changed file invalidates all three.
package actor FocusMaskStore {
    package static let shared = FocusMaskStore()
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private struct Key: Hashable {
        let url: URL
        let original, mask, preview: RawImageEngine.SourceVersion?
    }
    private var cache: [Key: FocusMaskSignal] = [:]
    private var order: [Key] = []

    package func signal(original url: URL, mask: URL?, preview: URL?) -> FocusMaskSignal? {
        func key() -> Key {
            Key(url: url, original: .init(at: url), mask: mask.flatMap(RawImageEngine.SourceVersion.init(at:)),
                preview: preview.flatMap(RawImageEngine.SourceVersion.init(at:)))
        }
        guard !Task.isCancelled else { return nil }
        let version = key()
        if let signal = cache[version] { return signal }
        let orientation: Int32
        var input: OriginalImageInput?
        if version.original != nil {
            guard let original = try? OriginalImageInput(at: url),
                  let source = original.imageSource(options: [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  FullResolutionImageSource.isRAW(typeIdentifier: CGImageSourceGetType(source) as String?,
                                                  properties: properties) else { return nil }
            input = original
            orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
        } else {
            guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true,
                  let preview, let metadata = CaptureOneProxyMetadata.read(at: preview) else { return nil }
            orientation = metadata.orientation
        }
        guard !Task.isCancelled, let signal = mask.flatMap({ FocusMaskSignal.decode($0, orientation: orientation) })
                ?? input.flatMap({ FocusMaskSignal.estimate($0, orientation: orientation, context: context) }),
              !Task.isCancelled, version == key() else { return nil }
        while !order.isEmpty && (order.count >= 48 || cache.values.reduce(signal.bytes.count, { $0 + $1.bytes.count }) > 48 * 1024 * 1024) {
            cache.removeValue(forKey: order.removeFirst())
        }
        order.append(version)
        cache[version] = signal
        return signal
    }
}
