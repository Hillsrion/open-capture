import CoreGraphics
import Foundation

/// Minimal standards-based linear DNG writer.
/// The original uses Adobe's DNG SDK; this reconstruction emits the equivalent TIFF/DNG tags
/// directly so exported files are real DNG containers rather than renamed mock data.
public final class DNGWriter {
    public static let shared = DNGWriter()

    private init() {}

    public func writeLinearDNG(image: CGImage, destination: String) throws {
        let rgba = try Self.rgba8(image)
        var pixels = Data(capacity: image.width * image.height * 6)
        for index in stride(from: 0, to: rgba.count, by: 4) {
            pixels.appendLittleEndian(UInt16(rgba[index]) * 257)
            pixels.appendLittleEndian(UInt16(rgba[index + 1]) * 257)
            pixels.appendLittleEndian(UInt16(rgba[index + 2]) * 257)
        }
        let data = Self.makeDNG(
            width: image.width,
            height: image.height,
            samplesPerPixel: 3,
            bitsPerSample: 16,
            sampleFormat: 1,
            pixelData: pixels
        )
        try data.write(to: URL(fileURLWithPath: destination), options: .atomic)
    }

    public func write32BitLinearDNG(buffer: [Float], size: CGSize, destination: String) throws {
        let width = max(1, Int(size.width))
        let height = max(1, Int(size.height))
        guard buffer.count >= width * height else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var pixels = Data(capacity: width * height * 4)
        for value in buffer.prefix(width * height) {
            pixels.appendLittleEndian(value.bitPattern)
        }
        let data = Self.makeDNG(
            width: width,
            height: height,
            samplesPerPixel: 1,
            bitsPerSample: 32,
            sampleFormat: 3,
            pixelData: pixels
        )
        try data.write(to: URL(fileURLWithPath: destination), options: .atomic)
    }

    private struct Entry {
        let tag: UInt16
        let type: UInt16
        let count: UInt32
        var data: Data
    }

    private static func makeDNG(
        width: Int,
        height: Int,
        samplesPerPixel: UInt16,
        bitsPerSample: UInt16,
        sampleFormat: UInt16,
        pixelData: Data
    ) -> Data {
        var entries: [Entry] = [
            Entry(tag: 256, type: 4, count: 1, data: littleEndian(UInt32(width))),
            Entry(tag: 257, type: 4, count: 1, data: littleEndian(UInt32(height))),
            Entry(tag: 258, type: 3, count: UInt32(samplesPerPixel), data: repeatedShort(bitsPerSample, count: Int(samplesPerPixel))),
            Entry(tag: 259, type: 3, count: 1, data: littleEndian(UInt16(1))),
            Entry(tag: 262, type: 3, count: 1, data: littleEndian(UInt16(34_892))),
            Entry(tag: 273, type: 4, count: 1, data: littleEndian(UInt32(0))),
            Entry(tag: 274, type: 3, count: 1, data: littleEndian(UInt16(1))),
            Entry(tag: 277, type: 3, count: 1, data: littleEndian(samplesPerPixel)),
            Entry(tag: 278, type: 4, count: 1, data: littleEndian(UInt32(height))),
            Entry(tag: 279, type: 4, count: 1, data: littleEndian(UInt32(pixelData.count))),
            Entry(tag: 284, type: 3, count: 1, data: littleEndian(UInt16(1))),
            Entry(tag: 339, type: 3, count: UInt32(samplesPerPixel), data: repeatedShort(sampleFormat, count: Int(samplesPerPixel))),
            Entry(tag: 50_706, type: 1, count: 4, data: Data([1, 4, 0, 0])),
            Entry(tag: 50_707, type: 1, count: 4, data: Data([1, 1, 0, 0])),
            Entry(tag: 50_708, type: 2, count: 26, data: Data("Capture One Reconstructed\0".utf8)),
            Entry(tag: 50_717, type: 4, count: 1, data: littleEndian(bitsPerSample == 32 ? UInt32.max : UInt32(65_535))),
            Entry(tag: 50_719, type: 4, count: 2, data: longArray([0, 0])),
            Entry(tag: 50_720, type: 4, count: 2, data: longArray([UInt32(width), UInt32(height)])),
            Entry(tag: 50_778, type: 3, count: 1, data: littleEndian(UInt16(21)))
        ]

        if samplesPerPixel == 3 {
            entries.append(Entry(tag: 50_721, type: 10, count: 9, data: identitySRationalMatrix()))
            entries.append(Entry(tag: 50_728, type: 5, count: 3, data: rationalArray([(1, 1), (1, 1), (1, 1)])))
        }
        entries.sort { $0.tag < $1.tag }

        let ifdSize = 2 + entries.count * 12 + 4
        var extraOffset = 8 + ifdSize
        var externalOffsets: [Int: Int] = [:]
        for index in entries.indices where entries[index].data.count > 4 {
            externalOffsets[index] = extraOffset
            extraOffset += entries[index].data.count
            if extraOffset % 2 != 0 { extraOffset += 1 }
        }
        let pixelOffset = extraOffset
        if let stripIndex = entries.firstIndex(where: { $0.tag == 273 }) {
            entries[stripIndex].data = littleEndian(UInt32(pixelOffset))
        }

        var result = Data([0x49, 0x49])
        result.appendLittleEndian(UInt16(42))
        result.appendLittleEndian(UInt32(8))
        result.appendLittleEndian(UInt16(entries.count))
        for (index, entry) in entries.enumerated() {
            result.appendLittleEndian(entry.tag)
            result.appendLittleEndian(entry.type)
            result.appendLittleEndian(entry.count)
            if let offset = externalOffsets[index] {
                result.appendLittleEndian(UInt32(offset))
            } else {
                result.append(entry.data)
                result.append(Data(repeating: 0, count: 4 - entry.data.count))
            }
        }
        result.appendLittleEndian(UInt32(0))
        for index in entries.indices where entries[index].data.count > 4 {
            result.append(entries[index].data)
            if result.count % 2 != 0 { result.append(0) }
        }
        result.append(pixelData)
        return result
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
            throw CocoaError(.fileWriteUnknown)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    private static func littleEndian<T: FixedWidthInteger>(_ value: T) -> Data {
        var value = value.littleEndian
        return Data(bytes: &value, count: MemoryLayout<T>.size)
    }

    private static func repeatedShort(_ value: UInt16, count: Int) -> Data {
        var data = Data()
        for _ in 0..<count { data.appendLittleEndian(value) }
        return data
    }

    private static func longArray(_ values: [UInt32]) -> Data {
        var data = Data()
        for value in values { data.appendLittleEndian(value) }
        return data
    }

    private static func rationalArray(_ values: [(UInt32, UInt32)]) -> Data {
        var data = Data()
        for (numerator, denominator) in values {
            data.appendLittleEndian(numerator)
            data.appendLittleEndian(denominator)
        }
        return data
    }

    private static func identitySRationalMatrix() -> Data {
        var data = Data()
        for row in 0..<3 {
            for column in 0..<3 {
                data.appendLittleEndian(UInt32(bitPattern: Int32(row == column ? 1 : 0)))
                data.appendLittleEndian(UInt32(bitPattern: 1))
            }
        }
        return data
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var value = value.littleEndian
        append(Data(bytes: &value, count: MemoryLayout<T>.size))
    }
}
