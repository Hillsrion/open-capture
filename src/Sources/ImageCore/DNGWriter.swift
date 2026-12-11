import CoreGraphics
import Foundation
import ImageIO

/// Writes sensor mosaics and developed linear images in a TIFF-based DNG container.
public final class DNGWriter {
    public static let shared = DNGWriter()

    private init() {}

    public func writeLinearDNG(image: CGImage, destination: String, xmp: Data? = nil) throws {
        let width = image.width
        let height = image.height
        guard width <= Int(UInt32.max) / 6 / height,
              let linearSRGB = CGColorSpace(name: CGColorSpace.linearSRGB),
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let pixels = try ExportRGBSamples.pack(
            image, width: width, height: height, bits: 16, into: .interleavedLittleEndian,
            colorSpace: linearSRGB
        )
        let scale = min(1, 256 / Double(max(width, height)))
        let previewWidth = max(1, Int((Double(width) * scale).rounded()))
        let previewHeight = max(1, Int((Double(height) * scale).rounded()))
        let preview = try ExportRGBSamples.pack(
            image, width: previewWidth, height: previewHeight, bits: 8, into: .interleavedLittleEndian,
            colorSpace: sRGB
        )

        var root = Directory(width: previewWidth, height: previewHeight, channels: 3, bits: 8,
                             photometric: 2, sampleFormat: 1, pixels: preview)
        root.entries += Self.containerEntries(model: "OpenC1 Linear sRGB", xmp: xmp)
        root.entries += [
            .long(254, 1),
            .short(274, 1),
            // XYZ D65 to linear sRGB, in row order and in millionths.
            .signedRational(50_721, [
                3_240_970, -1_537_383, -498_611,
                -969_244, 1_875_968, 41_555,
                55_630, -203_977, 1_056_972
            ], denominator: 1_000_000),
            Entry(50_728, 5, 3, Self.longArray([1, 1, 1, 1, 1, 1])),
            .short(50_778, 21)
        ]

        var raw = Directory(width: width, height: height, channels: 3, bits: 16,
                            photometric: 34_892, sampleFormat: 1, pixels: pixels)
        raw.entries += Self.rawEntries(width: width, height: height, whiteLevel: 65_535)
        raw.entries += [.long(254, 0), Entry(50_829, 4, 4, Self.longArray([0, 0, UInt32(height), UInt32(width)]))]

        try Self.write(root: root, raw: raw, to: URL(fileURLWithPath: destination))
    }

    func writeEOSRBayer(
        pixels: [UInt16], blackLevel: UInt16, source: CGImageSource, properties: [CFString: Any],
        sensorGains: SIMD3<Double>?, destination: URL
    ) throws {
        let size = CaptureOneCameraProfile.eosRSize
        let width = Int(size.width)
        let height = Int(size.height)
        guard pixels.count == width * height, let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                  kCGImageSourceThumbnailMaxPixelSize: 160
              ] as CFDictionary) else { throw CocoaError(.fileWriteUnknown) }
        let previewPixels = try ExportRGBSamples.pack(
            preview, width: preview.width, height: preview.height, bits: 8,
            into: .interleavedLittleEndian, colorSpace: sRGB
        )
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        var root = Directory(width: preview.width, height: preview.height, channels: 3, bits: 8,
                             photometric: 2, sampleFormat: 1, pixels: previewPixels)
        root.entries += Self.containerEntries(model: "Canon EOS R", xmp: nil)
        root.entries += [
            .long(254, 1),
            .ascii(271, "Canon"),
            .ascii(272, "Canon EOS R"),
            .short(274, CGImagePropertyOrientation(rawValue: orientation).map { UInt16($0.rawValue) } ?? 1),
            // Tungsten and daylight color and forward matrices measured in the native EOS R DNG.
            .signedRational(50_721, [9_605, -3_678, -150, -4_268, 12_125, 2_412, -364, 1_578, 6_818],
                            denominator: 10_000),
            .signedRational(50_722, [8_293, -1_789, -1_094, -5_025, 12_925, 2_327, -1_199, 2_769, 6_108],
                            denominator: 10_000),
            Self.asShotNeutral(for: sensorGains),
            .signedRational(50_730, [584_962], denominator: 1_000_000),
            .short(50_778, 17),
            .short(50_779, 21),
            .signedRational(50_964, [5_064, 3_309, 1_270, 3_045, 6_588, 367, 1_468, 4, 6_779],
                            denominator: 10_000),
            .signedRational(50_965, [4_787, 2_720, 2_136, 2_773, 6_536, 691, 1_246, 10, 6_996],
                            denominator: 10_000)
        ]
        if let date = (properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFDateTime]
            as? String, !date.isEmpty {
            root.entries.append(.ascii(306, date))
        }

        let mosaic = pixels.withUnsafeBytes { Data($0) }
        var raw = Directory(width: width, height: height, channels: 1, bits: 16,
                            photometric: 32_803, sampleFormat: 1, pixels: mosaic)
        raw.entries += Self.rawEntries(width: width, height: height, whiteLevel: 65_535)
        raw.entries += [
            .long(254, 0),
            .short(33_421, 2, count: 2),
            Entry(33_422, 1, 4, Data([0, 1, 1, 2])),
            .short(50_711, 1),
            .rational(50_714, [UInt32(blackLevel)], denominator: 1),
            Entry(50_829, 4, 4, Self.longArray([0, 0, UInt32(height), UInt32(width)]))
        ]
        let exposure = RawImageRep.ExposureMetadata(imageProperties: properties as [String: Any])
        try Self.write(root: root, raw: raw, exif: Self.captureExif(exif, iso: exposure.iso), to: destination)
    }

    private static func write(root: Directory, raw: Directory, exif: [Entry] = [], to destination: URL) throws {
        var root = root
        let metadata = Directory(entries: exif)
        let subIFDIndex = root.entries.count
        root.entries.append(.long(330, 0))
        if !exif.isEmpty { root.entries.append(.long(34_665, 0)) }
        let rawOffset = Directory.firstOffset + root.byteCount
        let exifOffset = rawOffset + raw.byteCount
        guard exifOffset + metadata.byteCount <= Int(UInt32.max) else {
            throw CocoaError(.fileWriteUnknown)
        }
        root.entries[subIFDIndex] = .long(330, UInt32(rawOffset))
        if !exif.isEmpty { root.entries[subIFDIndex + 1] = .long(34_665, UInt32(exifOffset)) }
        var file = Self.tiffHeader()
        file.reserveCapacity(exifOffset + metadata.byteCount)
        root.append(to: &file)
        raw.append(to: &file)
        if !exif.isEmpty { metadata.append(to: &file) }
        try file.write(to: destination, options: .atomic)
    }

    private static func asShotNeutral(for sensorGains: SIMD3<Double>?) -> Entry {
        let gains = sensorGains ?? SIMD3(repeating: 1)
        let values = [gains.x, gains.y, gains.z].map { gain -> UInt32 in
            let neutral = gains.y / gain
            guard neutral.isFinite, neutral > 0 else { return 1_000_000 }
            return UInt32(min(Double(UInt32.max), (neutral * 1_000_000).rounded()))
        }
        return .rational(50_728, values, denominator: 1_000_000)
    }

    private static func captureExif(_ properties: [CFString: Any], iso: Int?) -> [Entry] {
        var entries: [Entry] = []
        for (tag, key) in [(33_434, kCGImagePropertyExifExposureTime), (33_437, kCGImagePropertyExifFNumber),
                           (37_386, kCGImagePropertyExifFocalLength)] as [(UInt16, CFString)] {
            if let value = (properties[key] as? NSNumber)?.doubleValue,
               value.isFinite, value > 0, value <= Double(UInt32.max) {
                let denominator = UInt32(min(100_000_000, (Double(UInt32.max) / value).rounded(.down)))
                let numerator = UInt32((value * Double(denominator)).rounded())
                entries.append(.rational(tag, [numerator], denominator: denominator))
            }
        }
        if let iso, let speed = UInt32(exactly: iso), speed > 0 {
            entries.append(.short(34_855, UInt16(clamping: speed)))
            entries.append(.short(34_864, 3)) // ISO Speed sensitivity type.
            entries.append(.long(34_867, speed))
        }
        for (tag, key) in [(36_867, kCGImagePropertyExifDateTimeOriginal),
                           (36_868, kCGImagePropertyExifDateTimeDigitized),
                           (42_035, kCGImagePropertyExifLensMake),
                           (42_036, kCGImagePropertyExifLensModel)] as [(UInt16, CFString)] {
            if let value = properties[key] as? String, !value.isEmpty {
                entries.append(.ascii(tag, value))
            }
        }
        return entries
    }

    public func write32BitLinearDNG(buffer: [Float], size: CGSize, destination: String) throws {
        let width = max(1, Int(size.width))
        let height = max(1, Int(size.height))
        guard width <= Int(UInt32.max) / 4 / height, buffer.count >= width * height else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var pixels = Data(capacity: width * height * 4)
        for value in buffer.prefix(width * height) {
            pixels.appendLittleEndian(value.bitPattern)
        }
        var root = Directory(width: width, height: height, channels: 1, bits: 32,
                             photometric: 34_892, sampleFormat: 3, pixels: pixels)
        root.entries += Self.rawEntries(width: width, height: height, whiteLevel: UInt32.max)
        root.entries += Self.containerEntries(model: "Capture One Reconstructed", xmp: nil)
        root.entries += [.short(274, 1), .short(50_778, 21)]
        guard Directory.firstOffset + root.byteCount <= Int(UInt32.max) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var file = Self.tiffHeader()
        root.append(to: &file)
        try file.write(to: URL(fileURLWithPath: destination), options: .atomic)
    }

    private static func tiffHeader() -> Data {
        var data = Data([0x49, 0x49])
        data.appendLittleEndian(UInt16(42))
        data.appendLittleEndian(UInt32(Directory.firstOffset))
        return data
    }

    private static func containerEntries(model: String, xmp: Data?) -> [Entry] {
        let name = Data((model + "\0").utf8)
        var entries = [
            Entry(50_706, 1, 4, Data([1, 4, 0, 0])),
            Entry(50_707, 1, 4, Data([1, 1, 0, 0])),
            Entry(50_708, 2, UInt32(name.count), name)
        ]
        if let xmp, !xmp.isEmpty {
            entries.append(Entry(700, 1, UInt32(xmp.count), xmp))
        }
        return entries
    }

    private static func rawEntries(width: Int, height: Int, whiteLevel: UInt32) -> [Entry] {
        [
            .long(50_717, whiteLevel),
            Entry(50_719, 4, 2, longArray([0, 0])),
            Entry(50_720, 4, 2, longArray([UInt32(width), UInt32(height)]))
        ]
    }

    private struct Entry {
        let tag: UInt16
        let type: UInt16
        let count: UInt32
        let data: Data

        init(_ tag: UInt16, _ type: UInt16, _ count: UInt32, _ data: Data) {
            self.tag = tag
            self.type = type
            self.count = count
            self.data = data
        }

        static func short(_ tag: UInt16, _ value: UInt16, count: UInt16 = 1) -> Entry {
            var data = Data()
            for _ in 0..<count { data.appendLittleEndian(value) }
            return Entry(tag, 3, UInt32(count), data)
        }

        static func long(_ tag: UInt16, _ value: UInt32) -> Entry {
            var data = Data()
            data.appendLittleEndian(value)
            return Entry(tag, 4, 1, data)
        }

        static func ascii(_ tag: UInt16, _ text: String) -> Entry {
            let bytes = Data((text + "\0").utf8)
            return Entry(tag, 2, UInt32(bytes.count), bytes)
        }

        static func rational(_ tag: UInt16, _ numerators: [UInt32], denominator: UInt32) -> Entry {
            Entry(tag, 5, UInt32(numerators.count), longArray(numerators.flatMap { [$0, denominator] }))
        }

        static func signedRational(_ tag: UInt16, _ numerators: [Int32], denominator: Int32) -> Entry {
            var data = Data()
            for numerator in numerators {
                data.appendLittleEndian(numerator)
                data.appendLittleEndian(denominator)
            }
            return Entry(tag, 10, UInt32(numerators.count), data)
        }
    }

    private struct Directory {
        static let firstOffset = 8

        var entries: [Entry]
        let pixels: Data

        init(entries: [Entry]) {
            self.entries = entries
            pixels = Data()
        }

        init(width: Int, height: Int, channels: UInt16, bits: UInt16, photometric: UInt16,
             sampleFormat: UInt16, pixels: Data) {
            self.pixels = pixels
            entries = [
                .long(256, UInt32(width)),
                .long(257, UInt32(height)),
                .short(258, bits, count: channels),
                .short(259, 1),
                .short(262, photometric),
                .long(273, 0),
                .short(277, channels),
                .long(278, UInt32(height)),
                .long(279, UInt32(pixels.count)),
                .short(284, 1),
                .short(339, sampleFormat, count: channels)
            ]
        }

        private var tableSize: Int { 2 + entries.count * 12 + 4 }

        private var payloadSize: Int {
            entries.reduce(0) { size, entry in
                size + (entry.data.count > 4 ? Self.paddedSize(entry.data.count) : 0)
            }
        }

        var byteCount: Int { tableSize + payloadSize + Self.paddedSize(pixels.count) }

        func append(to file: inout Data) {
            let entries = entries.sorted { $0.tag < $1.tag }
            var payloadOffset = file.count + tableSize
            let stripOffset = payloadOffset + payloadSize

            file.appendLittleEndian(UInt16(entries.count))
            for entry in entries {
                file.appendLittleEndian(entry.tag)
                file.appendLittleEndian(entry.type)
                file.appendLittleEndian(entry.count)
                if entry.tag == 273 {
                    file.appendLittleEndian(UInt32(stripOffset))
                } else if entry.data.count > 4 {
                    file.appendLittleEndian(UInt32(payloadOffset))
                    payloadOffset += Self.paddedSize(entry.data.count)
                } else {
                    file.append(entry.data)
                    file.append(Data(repeating: 0, count: 4 - entry.data.count))
                }
            }
            file.appendLittleEndian(UInt32(0))
            for entry in entries where entry.data.count > 4 {
                file.append(entry.data)
                if entry.data.count % 2 != 0 { file.append(0) }
            }
            file.append(pixels)
            if pixels.count % 2 != 0 { file.append(0) }
        }

        private static func paddedSize(_ size: Int) -> Int { size + size % 2 }
    }

    private static func longArray(_ values: [UInt32]) -> Data {
        var data = Data()
        for value in values { data.appendLittleEndian(value) }
        return data
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var value = value.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
