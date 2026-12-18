import Foundation

package struct CameraWhiteBalancePreset: Equatable {
    package enum Mode: String, CaseIterable {
        case shot, auto, daylight, shade, cloudy, tungsten, fluorescent, flash
    }

    package let mode: Mode
    package let gains: String
    let sensorGains: SIMD3<Double>

    package func matches(gains current: String) -> Bool {
        let expected = gains.split(separator: ";").compactMap { Float($0) }
        let parts = current.split(separator: ";", omittingEmptySubsequences: false)
        let actual = parts.compactMap { Float($0) }
        return parts.count == 3 && actual.count == 3 && zip(expected, actual).allSatisfy { abs($0 - $1) < 0.000001 }
    }
}

/// EOS R still-image CTMD, Canon ColorData version 17. Read the metadata
/// sample by its track offsets without loading the RAW image or JPEG preview.
enum CR3WhiteBalanceMetadata {
    private typealias Reader = RawTIFFMetadata.Reader
    private typealias Failure = RawTIFFMetadata.Failure

    private struct Box {
        let kind: String
        let payload: Range<Int>
    }

    static func presets(reader: RawTIFFMetadata.Reader) throws -> [CameraWhiteBalancePreset] {
        reader.littleEndian = false
        let root = try boxes(in: 0..<reader.fileSize, reader: reader)
        guard let format = root.first, format.kind == "ftyp", format.payload.count >= 4,
              try reader.read(offset: UInt64(format.payload.lowerBound), count: 4) == Data("crx ".utf8),
              let movie = root.first(where: { $0.kind == "moov" }) else { return [] }

        for track in try boxes(in: movie.payload, reader: reader) where track.kind == "trak" {
            guard let media = try child("mdia", of: track, reader: reader),
                  let mediaInfo = try child("minf", of: media, reader: reader),
                  let sampleTable = try child("stbl", of: mediaInfo, reader: reader) else { continue }
            let sampleBoxes = try boxes(in: sampleTable.payload, reader: reader)
            guard let descriptions = sampleBoxes.first(where: { $0.kind == "stsd" }),
                  descriptions.payload.count >= 16,
                  let counts = sampleBoxes.first(where: { $0.kind == "stsz" }),
                  let offsets = sampleBoxes.first(where: { $0.kind == "co64" || $0.kind == "stco" }) else { continue }
            let description = try reader.read(offset: UInt64(descriptions.payload.lowerBound), count: 16)
            guard description[12..<16].elementsEqual("CTMD".utf8),
                  try reader.integer(description, at: 4, bytes: 4) == 1 else { continue }
            return try timedPresets(sizes: counts, offsets: offsets, reader: reader)
        }
        return []
    }

    private static func timedPresets(sizes: Box, offsets: Box, reader: Reader) throws -> [CameraWhiteBalancePreset] {
        let addressBytes = offsets.kind == "co64" ? 8 : 4
        guard sizes.payload.count >= 12, offsets.payload.count >= 8 + addressBytes else { throw Failure.malformed }
        let sizeBytes = try reader.read(offset: UInt64(sizes.payload.lowerBound), count: min(16, sizes.payload.count))
        let offsetBytes = try reader.read(offset: UInt64(offsets.payload.lowerBound), count: 8 + addressBytes)
        guard try reader.integer(sizeBytes, at: 8, bytes: 4) == 1,
              try reader.integer(offsetBytes, at: 4, bytes: 4) == 1 else { return [] }
        let fixedSize = try reader.integer(sizeBytes, at: 4, bytes: 4)
        let size = fixedSize == 0 ? try reader.integer(sizeBytes, at: 12, bytes: 4) : fixedSize
        let offset = try reader.integer(offsetBytes, at: 8, bytes: addressBytes)
        let sample = try reader.read(offset: offset, count: Int(size))
        reader.littleEndian = true
        var position = 0
        while position + 12 <= sample.count {
            let region = try payload(in: sample, at: position, header: 12, limit: sample.count, reader: reader)
            let type = try reader.integer(sample, at: position + 4, bytes: 2)
            position = region.upperBound
            guard type == 7 || type == 8 else { continue }
            var entry = region.lowerBound
            while entry + 8 <= region.upperBound {
                let tiff = try payload(in: sample, at: entry, header: 8, limit: region.upperBound, reader: reader)
                let tag = try reader.integer(sample, at: entry + 4, bytes: 4)
                entry = tiff.upperBound
                if tag == 0x927c, let presets = try colorData(in: sample, tiff: tiff, reader: reader) { return presets }
            }
        }
        return []
    }

    private static func colorData(in sample: Data, tiff: Range<Int>, reader: Reader) throws -> [CameraWhiteBalancePreset]? {
        let start = tiff.lowerBound
        guard tiff.count >= 8, sample[start..<(start + 4)].elementsEqual([0x49, 0x49, 42, 0]) else { return nil }
        let directory = Int(try reader.integer(sample, at: start + 4, bytes: 4))
        guard directory >= 8, directory <= tiff.count - 2 else { throw Failure.malformed }
        let entryStart = start + directory + 2
        let count = Int(try reader.integer(sample, at: entryStart - 2, bytes: 2))
        guard count <= (tiff.upperBound - entryStart) / 12 else { throw Failure.malformed }
        for index in 0..<count {
            let entry = entryStart + index * 12
            guard try reader.integer(sample, at: entry, bytes: 2) == 0x4001,
                  try reader.integer(sample, at: entry + 2, bytes: 2) == 3 else { continue }
            let words = Int(try reader.integer(sample, at: entry + 4, bytes: 4))
            let offset = Int(try reader.integer(sample, at: entry + 8, bytes: 4))
            guard offset >= 8, offset <= tiff.count, words >= 170,
                  words <= (tiff.count - offset) / 2 else { throw Failure.malformed }
            let dataStart = start + offset
            return try presets(colorData: sample, at: dataStart, end: dataStart + words * 2, reader: reader)
        }
        return nil
    }

    static func presets(colorData: Data, at start: Int, end: Int, reader: RawTIFFMetadata.Reader) throws -> [CameraWhiteBalancePreset]? {
        guard end - start >= 340, try reader.integer(colorData, at: start, bytes: 2) == 17 else { return nil }
        return try zip(CameraWhiteBalancePreset.Mode.allCases, [71, 76, 136, 141, 146, 151, 156, 166]).compactMap { mode, index in
            let address = start + index * 2
            let red = try reader.integer(colorData, at: address, bytes: 2)
            let green1 = try reader.integer(colorData, at: address + 2, bytes: 2)
            let green2 = try reader.integer(colorData, at: address + 4, bytes: 2)
            let blue = try reader.integer(colorData, at: address + 6, bytes: 2)
            guard red > 0, green1 > 0, green2 > 0, blue > 0 else { return nil }
            let green = Double(green1 + green2) / 2
            let sensorGains = SIMD3(Double(red) / green, 1, Double(blue) / green)
            let gains = String(format: "%.3f;1;%.3f", locale: Locale(identifier: "en_US_POSIX"),
                               sensorGains.x, sensorGains.z)
            return CameraWhiteBalancePreset(mode: mode, gains: gains, sensorGains: sensorGains)
        }
    }

    private static func payload(in sample: Data, at start: Int, header: Int, limit: Int, reader: Reader) throws -> Range<Int> {
        let length = Int(try reader.integer(sample, at: start, bytes: 4))
        guard length >= header, length <= limit - start else { throw Failure.malformed }
        return (start + header)..<(start + length)
    }

    // EOS R stores the shooting time with its own offset and the two
    // distance limits in the Canon uuid atom. Read only the required fields.
    static func lccMetadata(reader: RawTIFFMetadata.Reader) throws -> NativeLCCProfile.Metadata {
        reader.littleEndian = false
        let identifier = Data([0x85,0xc0,0xb6,0x87,0x82,0x0f,0x11,0xe0,0x81,0x11,0xf4,0xce,0x46,0x2b,0x6a,0x48])
        guard let movie = try boxes(in: 0..<reader.fileSize, reader: reader).first(where: { $0.kind == "moov" }) else {
            throw Failure.malformed
        }
        let atom = try boxes(in: movie.payload, reader: reader).first { box in
            guard box.kind == "uuid", box.payload.count >= 16 else { return false }
            return try reader.read(offset: UInt64(box.payload.lowerBound), count: 16) == identifier
        }
        guard let atom else { throw Failure.malformed }
        let atoms = try boxes(in: (atom.payload.lowerBound + 16)..<atom.payload.upperBound, reader: reader)
        reader.littleEndian = true

        func entries(in kind: String, matching tags: Set<Int>) throws -> [Int: Data] {
            guard let box = atoms.first(where: { $0.kind == kind }), box.payload.count <= 1024 * 1024 else {
                throw Failure.malformed
            }
            let tiff = try reader.read(offset: UInt64(box.payload.lowerBound), count: box.payload.count)
            guard tiff.starts(with: [0x49, 0x49, 42, 0]) else { throw Failure.malformed }
            func word(_ i: Int, _ size: Int) throws -> Int { Int(try reader.integer(tiff, at: i, bytes: size)) }
            let start = try word(4, 4)
            let count = try word(start, 2)
            guard start >= 8, count <= (tiff.count - start - 2) / 12 else { throw Failure.malformed }
            var result: [Int: Data] = [:]
            for i in 0..<count {
                let offset = start + 2 + i * 12
                let tag = try word(offset, 2)
                guard tags.contains(tag) else { continue }
                let type = try word(offset + 2, 2), n = try word(offset + 4, 4)
                let expected = tag == 0x93 ? 3 : (tag == 0x829d || tag == 0x920a ? 5 : 2)
                let length = n * (type == 5 ? 8 : type == 3 ? 2 : 1)
                let pos = try length <= 4 ? offset + 8 : word(offset + 8, 4)
                guard type == expected, length <= 4096, pos <= tiff.count, length <= tiff.count - pos,
                      result[tag] == nil else { throw Failure.malformed }
                result[tag] = tiff.subdata(in: pos..<(pos + length))
            }
            return result
        }
        let exif = try entries(in: "CMT2", matching: [0x9003, 0x9011, 0x9010, 0xa431, 0x829d, 0x920a])
        func string(_ tag: Int) -> String? {
            guard let bytes = exif[tag], bytes.count <= 64 else { return nil }
            return String(bytes: bytes.prefix { $0 != 0 }, encoding: .ascii)
        }
        func scaled(_ tag: Int) throws -> UInt32 {
            guard let bytes = exif[tag], bytes.count == 8 else { throw Failure.malformed }
            let numerator = try reader.integer(bytes, at: 0, bytes: 4)
            let denominator = try reader.integer(bytes, at: 4, bytes: 4)
            guard denominator > 0, let result = UInt32(exactly: numerator * 1000 / denominator) else {
                throw Failure.malformed
            }
            return result
        }
        guard let date = string(0x9003), let zone = string(0x9011) ?? string(0x9010) else { throw Failure.malformed }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
        guard let time = formatter.date(from: date + zone), let timestamp = UInt64(exactly: time.timeIntervalSince1970)
        else { throw Failure.malformed }
        let info = try entries(in: "CMT3", matching: [0x93])
        var distance: UInt32 = 0
        if let fileInfo = info[0x93], fileInfo.count >= 44 {
            let far = try reader.integer(fileInfo, at: 40, bytes: 2)
            let near = try reader.integer(fileInfo, at: 42, bytes: 2)
            distance = UInt32((far + near) / 2 * 10)
        }
        return try .init(serial: string(0xa431) ?? "", timestamp: timestamp,
                         aperture: scaled(0x829d), focal: scaled(0x920a), distance: distance)
    }

    private static func child(_ name: String, of box: Box, reader: Reader) throws -> Box? {
        try boxes(in: box.payload, reader: reader).first { $0.kind == name }
    }

    private static func boxes(in region: Range<Int>, reader: Reader) throws -> [Box] {
        var result: [Box] = []
        var position = region.lowerBound
        while position < region.upperBound {
            let remaining = region.upperBound - position
            guard remaining >= 8, result.count < 256 else { throw Failure.malformed }
            let bytes = try reader.read(offset: UInt64(position), count: 8)
            let kind = String(decoding: bytes[4..<8], as: UTF8.self)
            var size = try reader.integer(bytes, at: 0, bytes: 4)
            var header = 8
            if size == 1 {
                guard remaining >= 16 else { throw Failure.malformed }
                let extended = try reader.read(offset: UInt64(position + 8), count: 8)
                size = try reader.integer(extended, at: 0, bytes: 8)
                header = 16
            } else if size == 0 {
                size = UInt64(remaining)
            }
            guard size >= header, size <= remaining else { throw Failure.malformed }
            let end = position + Int(size)
            result.append(Box(kind: kind, payload: (position + header)..<end))
            position = end
        }
        return result
    }
}
