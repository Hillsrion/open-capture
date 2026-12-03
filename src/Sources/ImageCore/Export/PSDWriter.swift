import CoreGraphics
import Foundation

/// Flattened RGB PSD writer used when ImageIO has no Photoshop destination plug-in.
/// Measured BLOCKED(original parity): the native layered export is ImageCore's
/// compiled CWriteLayeredPSDFile over CPsdLibWrapper (with PsdExtract validating
/// the 8BPS signature, version 1/2 and reserved bytes, plus CFileSystemPsdImageRep
/// for reading); serializing adjustment layers, masks and annotations into PSD
/// layer records rides that compiled writer, so the port keeps the flattened form
/// rather than approximating Adobe's layer record layout.
public enum PSDWriter {
    public enum Error: LocalizedError {
        case invalidDimensions
        case renderFailed

        public var errorDescription: String? {
            switch self {
            case .invalidDimensions: return "PSD dimensions must be between 1 and 30,000 pixels."
            case .renderFailed: return "Could not create the interleaved PSD pixel buffer."
            }
        }
    }

    public static func write(image: CGImage, bitsPerChannel: Int32, to url: URL) throws {
        guard (1...30_000).contains(image.width), (1...30_000).contains(image.height) else {
            throw Error.invalidDimensions
        }
        let rgba = try rgba8(image)
        let depth: UInt16 = bitsPerChannel > 8 ? 16 : 8
        var data = Data("8BPS".utf8)
        data.appendBigEndian(UInt16(1))
        data.append(Data(repeating: 0, count: 6))
        data.appendBigEndian(UInt16(3))
        data.appendBigEndian(UInt32(image.height))
        data.appendBigEndian(UInt32(image.width))
        data.appendBigEndian(depth)
        data.appendBigEndian(UInt16(3))
        data.appendBigEndian(UInt32(0)) // Color mode data
        data.appendBigEndian(UInt32(0)) // Image resources
        data.appendBigEndian(UInt32(0)) // Layer and mask information
        data.appendBigEndian(UInt16(0)) // Raw image data

        for channel in 0..<3 {
            for index in stride(from: 0, to: rgba.count, by: 4) {
                if depth == 16 {
                    data.appendBigEndian(UInt16(rgba[index + channel]) * 257)
                } else {
                    data.append(rgba[index + channel])
                }
            }
        }
        try data.write(to: url, options: .atomic)
    }

    private static func rgba8(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        guard let context = CGContext(
            data: &bytes,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw Error.renderFailed
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }
}

private extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var value = value.bigEndian
        append(Data(bytes: &value, count: MemoryLayout<T>.size))
    }
}
