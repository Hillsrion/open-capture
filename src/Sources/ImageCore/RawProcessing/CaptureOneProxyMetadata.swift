import Foundation

/// Capture One's serialized tag directory in a Sturdy JPEG or JPEG XL proxy.
struct CaptureOneProxyMetadata {
    let whiteBalance: OriginalWhiteBalance
    let rawSize: CGSize
    let orientation: Int32
    let iso: Int?
    let exposureIndex: Double

    private typealias Reader = RawTIFFMetadata.Reader
    private typealias Failure = RawTIFFMetadata.Failure

    static func read(at url: URL) -> Self? {
        guard let version = RawImageEngine.SourceVersion(at: url),
              let reader = try? Reader(url: url),
              let tags = try? readTags(reader),
              let metadata = try? decode(tags), RawImageEngine.SourceVersion(at: url) == version else { return nil }
        return metadata
    }

    private static func readTags(_ reader: Reader) throws -> Data {
        let header = try reader.read(offset: 0, count: 104)
        if header.prefix(12).elementsEqual([0, 0, 0, 12, 0x4a, 0x58, 0x4c, 0x20, 0x0d, 0x0a, 0x87, 0x0a]) {
            return try jpegXLTags(reader)
        }
        guard try reader.integer(header, at: 0x10, bytes: 4) == 27 else { throw Failure.malformed }
        let imageOffset = try reader.integer(header, at: 0x3c, bytes: 4)
        let count = try reader.integer(header, at: 0x60, bytes: 4)
        let offset = try reader.integer(header, at: 0x64, bytes: 4)
        guard offset >= 104, offset <= imageOffset, imageOffset <= reader.fileSize,
              count <= imageOffset - offset else { throw Failure.malformed }
        return try reader.read(offset: offset, count: Int(count))
    }

    private static func jpegXLTags(_ reader: Reader) throws -> Data {
        reader.littleEndian = false
        var offset: UInt64 = 12
        let fileSize = UInt64(reader.fileSize)
        var version: Data?
        var metadata: Range<UInt64>?
        while fileSize - offset >= 8, version == nil || metadata == nil {
            let header = try reader.read(offset: offset, count: 8)
            let type = try reader.integer(header, at: 4, bytes: 4)
            var size = try reader.integer(header, at: 0, bytes: 4)
            var headerSize: UInt64 = 8
            if size == 1 {
                let extended = try reader.read(offset: offset + 8, count: 8)
                size = try reader.integer(extended, at: 0, bytes: 8)
                headerSize = 16
            } else if size == 0 {
                size = fileSize - offset
            }
            guard size >= headerSize, size <= fileSize - offset else { throw Failure.malformed }
            let payload = offset + headerSize
            if type == 0x43317076 { // C1pv
                guard size - headerSize == 4 else { throw Failure.malformed }
                version = try reader.read(offset: payload, count: 4)
            } else if type == 0x4331706d { // C1pm
                metadata = payload..<(offset + size)
            }
            offset += size
        }
        guard version == Data([31, 0, 0, 0]), let metadata else { throw Failure.malformed }
        let bytes = try reader.read(offset: metadata.lowerBound, count: metadata.count)
        reader.littleEndian = true
        let signature = Data("CaptureOneProxyMetadata\0".utf8)
        guard bytes.count >= 52, bytes.prefix(24) == signature,
              try reader.integer(bytes, at: 24, bytes: 8) == bytes.count else { throw Failure.malformed }
        let lengths = try stride(from: 32, to: 48, by: 4).map { try reader.integer(bytes, at: $0, bytes: 4) }
        let tagOffset = 52 + Int(lengths.reduce(0, +))
        guard tagOffset <= bytes.count else { throw Failure.malformed }
        return bytes.subdata(in: tagOffset..<bytes.count)
    }

    private struct Tag {
        let type: UInt32
        let count: UInt32
        let payload: Range<Int>
    }

    private struct Directory {
        let id: UInt32
        let name: String
        let tags: [UInt32: Tag]
        let children: [Directory]
    }

    private static func decode(_ data: Data) throws -> Self? {
        guard data.count >= 28, word(data, 0) == 0xcafebabe, word(data, 4) == data.count else { return nil }
        var offset = 12
        let root = try readDirectory(data, offset: &offset, depth: 0)
        guard offset == data.count, root.name == "TIFF", let primary = root.children.first(where: { $0.name == "IFD0" }),
              let exif = primary.children.first(where: { $0.id == 0x8769 }),
              string(primary.tags[0x010f], in: data) == "Canon", string(primary.tags[0x0110], in: data) == "Canon EOS R",
              let profile = NativeWhiteBalanceProfile.canonEOSR,
              let width = integer(primary.tags[0x0100], in: data), let height = integer(primary.tags[0x0101], in: data)
        else { return nil }

        let extendedISO = integer(exif.tags[0x8832], in: data)
        let legacyISO = integer(exif.tags[0x8827], in: data)
        let iso = legacyISO.flatMap { $0 < 65_535 ? $0 : nil } ?? extendedISO ?? legacyISO
        let aperture = rational(exif.tags[0x829d], in: data)
        let exposureTime = rational(exif.tags[0x829a], in: data)
        let exposureIndex = if let aperture, let exposureTime, let iso {
            aperture * aperture / (exposureTime * Double(iso))
        } else { 0.0 }
        let makerNote = exif.children.first { $0.id == 0x927e }
        let colorData = makerNote?.tags[0x4001]
        let presets: [CameraWhiteBalancePreset]
        if let colorData, colorData.type == 3, Int(colorData.count) * 2 == colorData.payload.count {
            presets = try CR3WhiteBalanceMetadata.presets(colorData: data, at: colorData.payload.lowerBound,
                                                         end: colorData.payload.upperBound, reader: Reader(bytes: data)) ?? []
        } else {
            presets = []
        }
        return Self(whiteBalance: OriginalWhiteBalance(profile: profile, presets: presets),
                    rawSize: CGSize(width: width, height: height),
                    orientation: Int32(integer(primary.tags[0x0112], in: data).flatMap { (1...8).contains($0) ? $0 : nil } ?? 1),
                    iso: iso, exposureIndex: exposureIndex)
    }

    private static func readDirectory(_ data: Data, offset: inout Int, depth: Int) throws -> Directory {
        guard depth <= 16, data.count - offset >= 16 else { throw Failure.malformed }
        let id = word(data, offset)
        let childCount = Int(word(data, offset + 4) & 0x7fff_ffff)
        let tagCount = Int(word(data, offset + 8))
        let length = Int(word(data, offset + 12))
        offset += 16
        let paddedLength = (length + 4) & ~3
        guard paddedLength <= data.count - offset, data[offset + length] == 0 else { throw Failure.malformed }
        let name = String(decoding: data[offset..<(offset + length)], as: UTF8.self)
        offset += paddedLength
        guard tagCount + childCount <= (data.count - offset) / 16 else { throw Failure.malformed }
        var tags: [UInt32: Tag] = [:]
        for _ in 0..<tagCount {
            guard data.count - offset >= 16 else { throw Failure.malformed }
            let tagID = word(data, offset)
            let type = word(data, offset + 4)
            let count = word(data, offset + 8) & 0x7fff_ffff
            let length = Int32(bitPattern: word(data, offset + 12))
            offset += 16
            // A negative length marks a tag whose value was omitted from the cache.
            guard length >= 0 else { continue }
            let paddedLength = (Int(length) + 3) & ~3
            guard paddedLength <= data.count - offset else { throw Failure.malformed }
            tags[tagID] = Tag(type: type, count: count, payload: offset..<(offset + Int(length)))
            offset += paddedLength
        }
        var children: [Directory] = []
        for _ in 0..<childCount {
            children.append(try readDirectory(data, offset: &offset, depth: depth + 1))
        }
        return Directory(id: id, name: name, tags: tags, children: children)
    }

    private static func string(_ tag: Tag?, in data: Data) -> String? {
        guard let tag, tag.type == 2, tag.count == tag.payload.count else { return nil }
        return String(decoding: data[tag.payload].prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func integer(_ tag: Tag?, in data: Data) -> Int? {
        guard let tag, tag.count == 1 else { return nil }
        let offset = tag.payload.lowerBound
        let value: Int
        switch (tag.type, tag.payload.count) {
        case (3, 2):
            value = Int(UInt16(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self) }))
        case (4, 4):
            value = Int(word(data, offset))
        default:
            return nil
        }
        return value > 0 ? value : nil
    }

    private static func rational(_ tag: Tag?, in data: Data) -> Double? {
        guard let tag, tag.type == 5, tag.count == 1, tag.payload.count == 8 else { return nil }
        let numerator = word(data, tag.payload.lowerBound)
        let denominator = word(data, tag.payload.lowerBound + 4)
        guard numerator > 0, denominator > 0 else { return nil }
        return Double(numerator) / Double(denominator)
    }

    private static func word(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) })
    }
}
