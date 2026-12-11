import CoreGraphics
import Foundation

/// Writes an RGB composite with optional background and annotation layers.
public enum PSDWriter {
    struct AlphaChannel {
        let name: String
        let coverage: Data
    }

    public enum Error: LocalizedError {
        case invalidDimensions
        case renderFailed
        case documentTooLarge

        public var errorDescription: String? {
            switch self {
            case .invalidDimensions: return "PSD dimensions must be between 1 and 30,000 pixels."
            case .renderFailed: return "Could not create the Photoshop pixel buffer."
            case .documentTooLarge: return "The exported document exceeds the PSD file size limit."
            }
        }
    }

    public static func write(
        image: CGImage, bitsPerChannel: Int32, to url: URL, xmp: Data? = nil, resolution: Double? = nil
    ) throws {
        try write(image: image, bitsPerChannel: bitsPerChannel, to: url, xmp: xmp, resolution: resolution, layers: nil)
    }

    static func write(
        image: CGImage, bitsPerChannel: Int32, to url: URL, xmp: Data?, resolution: Double?,
        layers: (background: CGImage, annotation: ExportAnnotations.Raster)?, masks: [AlphaChannel] = []
    ) throws {
        guard (1...30_000).contains(image.width), (1...30_000).contains(image.height) else {
            throw Error.invalidDimensions
        }
        let depth: UInt16 = bitsPerChannel > 8 ? 16 : 8
        let sampleCount = image.width * image.height
        let channelCount = 3 + masks.count
        guard channelCount <= 56, sampleCount * channelCount * Int(depth / 8) <= Int(Int32.max) else {
            throw Error.documentTooLarge
        }
        guard masks.allSatisfy({ $0.coverage.count == sampleCount }) else { throw Error.invalidDimensions }
        let pixels: Data
        do {
            pixels = try ExportRGBSamples.pack(
                image, width: image.width, height: image.height, bits: Int(depth), into: .planarBigEndian
            )
        } catch {
            throw Error.renderFailed
        }
        var data = Data("8BPS".utf8)
        data.appendBigEndian(UInt16(1))
        data.append(Data(repeating: 0, count: 6))
        data.appendBigEndian(UInt16(channelCount))
        data.appendBigEndian(UInt32(image.height))
        data.appendBigEndian(UInt32(image.width))
        data.appendBigEndian(depth)
        data.appendBigEndian(UInt16(3))
        data.appendBigEndian(UInt32(0)) // Color mode data
        let profile = image.colorSpace.flatMap { $0.model == .rgb ? $0.copyICCData() as Data? : nil }
        let resources = imageResources(xmp: xmp, profile: profile, resolution: resolution, maskNames: masks.map(\.name))
        data.appendBigEndian(UInt32(resources.count))
        data.append(resources)
        if let layers {
            let layerMask = try layerSection(background: layers.background, annotation: layers.annotation, depth: depth)
            guard data.count + 6 + layerMask.count + sampleCount * channelCount * Int(depth / 8) <= Int(Int32.max) else {
                throw Error.documentTooLarge
            }
            data.appendBigEndian(UInt32(layerMask.count))
            data.append(layerMask)
        } else {
            data.appendBigEndian(UInt32(0)) // No Layer and Mask Information.
        }
        data.appendBigEndian(UInt16(0)) // Raw image data

        data.append(pixels)
        for mask in masks {
            data.append(maskBytes(mask.coverage, depth: Int(depth)))
        }
        try data.write(to: url, options: .atomic)
    }

    private static func layerSection(background: CGImage, annotation: ExportAnnotations.Raster, depth: UInt16) throws -> Data {
        let backgroundRect = CGRect(x: 0, y: 0, width: background.width, height: background.height)
        let layers = [
            try layer(name: "Background", image: background, bounds: backgroundRect, depth: depth, alpha: false),
            try layer(name: "Annotation (Capture One)", image: annotation.image, bounds: annotation.bounds,
                      depth: depth, alpha: true, colorSpace: background.colorSpace)
        ]
        var records = Data()
        records.appendBigEndian(Int16(layers.count))
        for layer in layers { records.append(layer.record) }
        for layer in layers { records.append(layer.channels) }
        if records.count % 2 != 0 { records.append(0) }
        guard records.count <= Int(Int32.max) else { throw Error.documentTooLarge }

        var section = Data()
        if depth == 16 {
            section.appendBigEndian(UInt32(0)) // Legacy 8-bit Layer Info.
            section.appendBigEndian(UInt32(0)) // Global Layer Mask.
            section.append(Data("8BIMLr16".utf8))
            section.appendBigEndian(UInt32(records.count))
            section.append(records)
            while section.count % 4 != 0 { section.append(0) }
        } else {
            section.appendBigEndian(UInt32(records.count))
            section.append(records)
            section.appendBigEndian(UInt32(0)) // Global Layer Mask.
        }
        return section
    }

    private static func layer(
        name: String, image: CGImage, bounds: CGRect, depth: UInt16, alpha: Bool, colorSpace: CGColorSpace? = nil
    ) throws -> (record: Data, channels: Data) {
        let ids: [Int16] = alpha ? [0, 1, 2, -1] : [0, 1, 2]
        let pixels = try ExportRGBSamples.pack(
            image, width: image.width, height: image.height, bits: Int(depth), into: .planarBigEndian,
            colorSpace: colorSpace, includeStraightAlpha: alpha
        )
        let bytesPerRow = image.width * Int(depth / 8)
        var channels = Data()
        var records: [(id: Int16, length: UInt64)] = []
        for (index, id) in ids.enumerated() {
            let channel = compressedChannel(pixels, firstRow: index * image.height, rowCount: image.height, bytesPerRow: bytesPerRow)
            guard channel.count <= Int(Int32.max) else { throw Error.documentTooLarge }
            records.append((id, UInt64(channel.count)))
            channels.append(channel)
        }
        return (layerRecord(name: name, bounds: bounds, channels: records, large: false), channels)
    }

    static func layerRecord(name: String, bounds: CGRect, channels: [(id: Int16, length: UInt64)], large: Bool) -> Data {
        var record = Data()
        for coordinate in [bounds.minY, bounds.minX, bounds.maxY, bounds.maxX] {
            record.appendBigEndian(Int32(coordinate))
        }
        record.appendBigEndian(UInt16(channels.count))
        for channel in channels {
            record.appendBigEndian(channel.id)
            if large { record.appendBigEndian(channel.length) }
            else { record.appendBigEndian(UInt32(channel.length)) }
        }
        record.append(Data("8BIMnorm".utf8))
        record.append(contentsOf: [255, 0, 0, 0]) // Opacity, clipping, flags, filler.
        var extra = Data(repeating: 0, count: 8) // Empty Layer Mask and Blending Ranges.
        let nameBytes = Data(name.utf8)
        extra.append(UInt8(nameBytes.count))
        extra.append(nameBytes)
        while extra.count % 4 != 0 { extra.append(0) }
        record.appendBigEndian(UInt32(extra.count))
        record.append(extra)
        return record
    }

    private static func compressedChannel(_ pixels: Data, firstRow: Int, rowCount: Int, bytesPerRow: Int) -> Data {
        var channel = Data()
        channel.appendBigEndian(UInt16(1)) // PackBits, with a byte count for each row.
        var encoded = Data()
        pixels.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            for row in firstRow..<(firstRow + rowCount) {
                let start = encoded.count
                appendPackBits(input, from: row * bytesPerRow, count: bytesPerRow, to: &encoded)
                channel.appendBigEndian(UInt16(encoded.count - start))
            }
        }
        channel.append(encoded)
        return channel
    }

    static func appendPackBits(_ bytes: UnsafeRawBufferPointer, from start: Int, count: Int, to encoded: inout Data) {
        let end = start + count
        var index = start
        while index < end {
            if index + 2 < end, bytes[index] == bytes[index + 1], bytes[index] == bytes[index + 2] {
                let value = bytes[index]
                var repeatEnd = index + 3
                while repeatEnd < min(end, index + 128), bytes[repeatEnd] == value { repeatEnd += 1 }
                encoded.append(UInt8(257 - (repeatEnd - index)))
                encoded.append(value)
                index = repeatEnd
            } else {
                let first = index
                index += 1
                while index < min(end, first + 128) {
                    if index + 2 < end, bytes[index] == bytes[index + 1], bytes[index] == bytes[index + 2] { break }
                    index += 1
                }
                encoded.append(UInt8(index - first - 1))
                encoded.append(contentsOf: bytes[first..<index])
            }
        }
    }

    static func maskBytes(_ coverage: Data, depth: Int) -> Data {
        guard depth == 16 else { return coverage }
        // Native exports expand each 8-bit coverage value to value × 257.
        var plane = Data(count: coverage.count * 2)
        plane.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            coverage.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
                for index in input.indices {
                    buffer[2 * index] = input[index]
                    buffer[2 * index + 1] = input[index]
                }
            }
        }
        return plane
    }

    static func imageResources(xmp: Data?, profile: Data?, resolution: Double?, maskNames: [String]) -> Data {
        var resources = Data()
        if !maskNames.isEmpty {
            var asciiNames = Data()
            var unicodeNames = Data()
            for name in maskNames {
                let ascii = name.unicodeScalars.prefix(255).map { $0.isASCII ? UInt8($0.value) : 63 }
                asciiNames.append(UInt8(ascii.count))
                asciiNames.append(contentsOf: ascii)
                let unicode = name.utf16
                unicodeNames.appendBigEndian(UInt32(unicode.count + 1))
                for codeUnit in unicode { unicodeNames.appendBigEndian(codeUnit) }
                unicodeNames.appendBigEndian(UInt16(0))
            }
            resources.appendImageResource(id: 1_006, payload: asciiNames)
            resources.appendImageResource(id: 1_045, payload: unicodeNames)
        }
        if let resolution, resolution.isFinite, resolution > 0 {
            let fixedDPI = UInt32(min((resolution * 65_536).rounded(), Double(UInt32.max)))
            var resolutionInfo = Data()
            for _ in 0..<2 {
                resolutionInfo.appendBigEndian(fixedDPI)
                resolutionInfo.appendBigEndian(UInt16(1)) // Pixels per inch.
                resolutionInfo.appendBigEndian(UInt16(2)) // Display dimensions in centimeters.
            }
            resources.appendImageResource(id: 1_005, payload: resolutionInfo)
        }
        if let profile, !profile.isEmpty { resources.appendImageResource(id: 1_039, payload: profile) }
        if let xmp, !xmp.isEmpty { resources.appendImageResource(id: 1_060, payload: xmp) }
        return resources
    }
}

extension Data {
    mutating func appendImageResource(id: UInt16, payload: Data) {
        append(Data("8BIM".utf8))
        appendBigEndian(id)
        append(contentsOf: [0, 0]) // Empty Pascal name with padding.
        appendBigEndian(UInt32(payload.count))
        append(payload)
        if payload.count % 2 != 0 { append(0) }
    }

    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var value = value.bigEndian
        append(Data(bytes: &value, count: MemoryLayout<T>.size))
    }
}
