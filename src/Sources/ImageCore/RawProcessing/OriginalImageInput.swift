import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import RawSensorBridge

/// A physical image file, or the exact RAW member of an EIP. Limits ImageIO
/// and Core Image to the member bytes while keeping the package URL as the
/// document and render-cache identity.
package struct OriginalImageInput {
    let url: URL
    let extensionHint: String
    private let containedBytes: Data?

    package static func isPackage(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "eip"
    }

    init(at url: URL) throws {
        self.url = url
        if Self.isPackage(url) {
            let directory = try EIPZIPDirectory(url: url)
            let raw = try directory.original()
            extensionHint = (raw.path as NSString).pathExtension
            containedBytes = try directory.contents(of: raw)
        } else {
            extensionHint = url.pathExtension
            containedBytes = nil
        }
    }

    package static func imageSource(at url: URL, options: CFDictionary? = nil) -> CGImageSource? {
        (try? Self(at: url))?.imageSource(options: options)
    }

    package static func thumbnail(at url: URL, maximumSize: Int) -> CGImage? {
        guard maximumSize > 0, let source = imageSource(at: url) else { return nil }
        return thumbnail(from: source, maximumSize: maximumSize)
    }

    package static func thumbnail(from source: CGImageSource, maximumSize: Int) -> CGImage? {
        guard maximumSize > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func imageSource(options: CFDictionary? = nil) -> CGImageSource? {
        if let containedBytes {
            return CGImageSourceCreateWithData(containedBytes as CFData, options)
        }
        if PhotoshopImageDocument.matchesExtension(url) {
            return PhotoshopImageDocument.imageSource(at: url, options: options)
        }
        return CGImageSourceCreateWithURL(url as CFURL, options)
    }

    func rawFilter(using factory: (URL) -> CIRAWFilter?) -> CIRAWFilter? {
        if let containedBytes {
            let hint = UTType(filenameExtension: extensionHint)?.identifier
            return CIRAWFilter(imageData: containedBytes, identifierHint: hint)
        }
        return factory(url)
    }

    func inspectDNG() throws -> RawTIFFMetadata.DNGInfo {
        if let containedBytes { return try RawTIFFMetadata.inspectDNG(in: containedBytes) }
        return try RawTIFFMetadata.inspectDNG(at: url)
    }

    func eosRLCCMetadata() throws -> NativeLCCProfile.Metadata {
        guard extensionHint.lowercased() == "cr3" else { throw LCCColorCast.Failure.unsupported }
        let reader = try containedBytes.map(RawTIFFMetadata.Reader.init(bytes:)) ?? RawTIFFMetadata.Reader(url: url)
        return try CR3WhiteBalanceMetadata.lccMetadata(reader: reader)
    }

    func canonWhiteBalancePresets() throws -> [CameraWhiteBalancePreset] {
        guard extensionHint.lowercased() == "cr3" else { return [] }
        let reader = try containedBytes.map(RawTIFFMetadata.Reader.init(bytes:)) ?? RawTIFFMetadata.Reader(url: url)
        return try CR3WhiteBalanceMetadata.presets(reader: reader)
    }

    func eosRCameraRGB(lcc: LCCColorCast? = nil, dust: LCCDustMap? = nil) -> CIImage? {
        guard extensionHint.lowercased() == "cr3" else { return nil }
        let size = CaptureOneCameraProfile.eosRSize
        if let dust, size != CGSize(width: dust.width, height: dust.height) { return nil }
        if let lcc, size != CGSize(width: lcc.width, height: lcc.height) { return nil }
        let rowBytes = Int(size.width) * 4 * MemoryLayout<UInt16>.size
        var bitmap = Data(count: rowBytes * Int(size.height))
        let success = bitmap.withUnsafeMutableBytes { rawOutput in
            let output = rawOutput.bindMemory(to: UInt16.self)
            let gains = lcc?.gains ?? []
            let records = dust?.records ?? []
            let codes = dust?.codes ?? []
            func develop(_ path: UnsafePointer<CChar>?, _ bytes: UnsafeRawPointer?, _ count: Int) -> Bool {
                OpenC1DevelopEOSRWithLCC(path, bytes, count, output.baseAddress, output.count, gains, gains.count,
                                        records, records.count, codes, codes.count)
            }
            if let containedBytes {
                return containedBytes.withUnsafeBytes { develop(nil, $0.baseAddress, $0.count) }
            }
            return url.withUnsafeFileSystemRepresentation { develop($0, nil, 0) }
        }
        guard success else { return nil }
        return CIImage(bitmapData: bitmap, bytesPerRow: rowBytes, size: size, format: .RGBA16, colorSpace: nil)
    }

    func sampleWhiteBalance(at point: CGPoint, width: Int32, height: Int32) -> OpenC1WhiteBalanceGains? {
        var gains = OpenC1WhiteBalanceGains()
        let success: Bool
        if let containedBytes {
            success = containedBytes.withUnsafeBytes { bytes in
                OpenC1PickSensorWhiteBalance(nil, bytes.baseAddress, bytes.count, width, height,
                                            point.x, point.y, &gains)
            }
        } else {
            success = url.withUnsafeFileSystemRepresentation { path in
                OpenC1PickSensorWhiteBalance(path, nil, 0, width, height, point.x, point.y, &gains)
            }
        }
        return success ? gains : nil
    }

    func eosRBayerPatch(left: Int, top: Int, side: Int) -> (pixels: [UInt16], blackLevel: UInt16)? {
        var pixels = [UInt16](repeating: 0, count: side * side)
        var blackLevel: UInt16 = 0
        let success = pixels.withUnsafeMutableBufferPointer { output in
            if let containedBytes {
                return containedBytes.withUnsafeBytes { bytes in
                    OpenC1ReadEOSRBayerPatch(nil, bytes.baseAddress, bytes.count, Int32(left), Int32(top),
                                            Int32(side), output.baseAddress, output.count, &blackLevel)
                }
            }
            return url.withUnsafeFileSystemRepresentation { path in
                OpenC1ReadEOSRBayerPatch(path, nil, 0, Int32(left), Int32(top), Int32(side),
                                        output.baseAddress, output.count, &blackLevel)
            }
        }
        return success ? (pixels, blackLevel) : nil
    }

    func eosRFocus() -> Data? {
        guard extensionHint.lowercased() == "cr3" else { return nil }
        var pixels = Data(count: 1000 * 667)
        let success = pixels.withUnsafeMutableBytes { buffer in
            let output = buffer.bindMemory(to: UInt8.self)
            if let containedBytes {
                return containedBytes.withUnsafeBytes { source in
                    OpenC1ReadEOSRFocus(nil, source.baseAddress, source.count, output.baseAddress, output.count)
                }
            }
            return url.withUnsafeFileSystemRepresentation { path in
                OpenC1ReadEOSRFocus(path, nil, 0, output.baseAddress, output.count)
            }
        }
        return success ? pixels : nil
    }

    func eosRBayerMosaic() -> (pixels: [UInt16], blackLevel: UInt16)? {
        guard extensionHint.lowercased() == "cr3" else { return nil }
        let size = CaptureOneCameraProfile.eosRSize
        var pixels = [UInt16](repeating: 0, count: Int(size.width) * Int(size.height))
        var blackLevel: UInt16 = 0
        let success = pixels.withUnsafeMutableBufferPointer { output in
            if let containedBytes {
                return containedBytes.withUnsafeBytes { source in
                    OpenC1ReadEOSRBayerMosaic(nil, source.baseAddress, source.count,
                                             output.baseAddress, output.count, &blackLevel)
                }
            }
            return url.withUnsafeFileSystemRepresentation { path in
                OpenC1ReadEOSRBayerMosaic(path, nil, 0, output.baseAddress, output.count, &blackLevel)
            }
        }
        return success ? (pixels, blackLevel) : nil
    }

    func sensorProxy(width: Int32, height: Int32, proxyWidth: Int32, proxyHeight: Int32) -> [UInt16]? {
        var values = [UInt16](repeating: 0, count: Int(proxyWidth) * Int(proxyHeight) * 3)
        let success = values.withUnsafeMutableBufferPointer { output in
            if let containedBytes {
                return containedBytes.withUnsafeBytes { bytes in
                    OpenC1ReadSensorProxy(nil, bytes.baseAddress, bytes.count, width, height,
                                         proxyWidth, proxyHeight, output.baseAddress, output.count)
                }
            }
            return url.withUnsafeFileSystemRepresentation { path in
                OpenC1ReadSensorProxy(path, nil, 0, width, height,
                                     proxyWidth, proxyHeight, output.baseAddress, output.count)
            }
        }
        return success ? values : nil
    }
}
