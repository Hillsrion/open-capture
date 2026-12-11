import Foundation
import zlib

/// Reads the ZIP directory without inflating the RAW. Capture One uses the
/// DOS timestamp of the contained RAW and a four-byte logical payload length
/// for stored members with space reserved for in-place updates.
package struct EIPZIPDirectory {
    package struct Entry {
        package let path: String
        package let date: Date?
        package let logicalSize: UInt64?
        package var isStored: Bool { method == 0 }

        package func describesSamePayload(as other: Entry) -> Bool {
            path == other.path && date == other.date && crc == other.crc
                && sizes.unpacked == other.sizes.unpacked && logicalSize == other.logicalSize
        }

        fileprivate let method: UInt16
        fileprivate let flags: UInt16
        fileprivate let crc: UInt32
        fileprivate let sizes: MemberSizes
    }

    fileprivate struct MemberSizes {
        let packed: UInt64
        let unpacked: UInt64
        let localHeader: UInt64
    }

    package static let rawExtensions: Set<String> = [
        "arw", "cr2", "cr3", "dng", "iiq", "mos", "nef", "nrw", "orf", "pef", "raf", "rw2"
    ]

    package let entries: [Entry]
    private let file: FileHandle
    private let directoryOffset: UInt64

    package init(url: URL) throws {
        try self.init(file: FileHandle(forReadingFrom: url))
    }

    package init(file: FileHandle) throws {
        let length = try file.seekToEnd()
        guard length >= 22 else { throw Self.invalidDirectory }
        let tailLength = Int(min(length, 65_557))
        let tail = try Self.read(file, offset: length - UInt64(tailLength), count: tailLength)
        guard let end = (0...(tailLength - 22)).reversed().first(where: {
            tail.zipUInt32(at: $0) == 0x0605_4b50 && $0 + 22 + Int(tail.zipUInt16(at: $0 + 20)) == tailLength
        }), tail.zipUInt16(at: end + 4) == 0, tail.zipUInt16(at: end + 6) == 0 else {
            throw Self.invalidDirectory
        }

        var count = UInt64(tail.zipUInt16(at: end + 10))
        var directorySize = UInt64(tail.zipUInt32(at: end + 12))
        var directoryOffset = UInt64(tail.zipUInt32(at: end + 16))
        let endOffset = length - UInt64(tailLength - end)
        if count == UInt64(UInt16.max) || directoryOffset == UInt64(UInt32.max) || directorySize == UInt64(UInt32.max) {
            guard endOffset >= 20 else { throw Self.invalidDirectory }
            let locator = try Self.read(file, offset: endOffset - 20, count: 20)
            guard locator.zipUInt32(at: 0) == 0x0706_4b50,
                  locator.zipUInt32(at: 4) == 0, locator.zipUInt32(at: 16) == 1 else {
                throw Self.invalidDirectory
            }
            let zip64Offset = locator.zipUInt64(at: 8)
            guard endOffset >= 76, zip64Offset <= endOffset - 76 else { throw Self.invalidDirectory }
            let zip64 = try Self.read(file, offset: zip64Offset, count: 56)
            guard zip64.zipUInt32(at: 0) == 0x0606_4b50,
                  zip64.zipUInt32(at: 16) == 0, zip64.zipUInt32(at: 20) == 0,
                  zip64.zipUInt64(at: 24) == zip64.zipUInt64(at: 32) else {
                throw Self.invalidDirectory
            }
            count = zip64.zipUInt64(at: 32)
            directorySize = zip64.zipUInt64(at: 40)
            directoryOffset = zip64.zipUInt64(at: 48)
        } else if tail.zipUInt16(at: end + 8) != tail.zipUInt16(at: end + 10) {
            throw Self.invalidDirectory
        }

        guard directoryOffset <= endOffset, directorySize <= endOffset - directoryOffset,
              count <= directorySize / 46 else { throw Self.invalidDirectory }
        let directoryEnd = directoryOffset + directorySize
        var position = directoryOffset
        var entries: [Entry] = []
        for _ in 0..<count {
            guard directoryEnd - position >= 46 else { throw Self.invalidDirectory }
            let header = try Self.read(file, offset: position, count: 46)
            guard header.zipUInt32(at: 0) == 0x0201_4b50 else { throw Self.invalidDirectory }
            let nameLength = Int(header.zipUInt16(at: 28))
            let extraLength = Int(header.zipUInt16(at: 30))
            let commentLength = Int(header.zipUInt16(at: 32))
            let entrySize = UInt64(46 + nameLength + extraLength + commentLength)
            guard entrySize <= directoryEnd - position, nameLength > 0 else { throw Self.invalidDirectory }
            let fields = try Self.read(file, offset: position + 46, count: nameLength + extraLength)
            let pathBytes = fields.prefix(nameLength)
            guard let path = String(data: pathBytes, encoding: .utf8) ?? String(data: pathBytes, encoding: .isoLatin1),
                  !path.contains("\0") else { throw Self.invalidDirectory }

            let sizes = try Self.memberSizes(header: header, extra: Data(fields.dropFirst(nameLength)))
            let method = header.zipUInt16(at: 10)
            var logicalSize: UInt64?
            if extraLength == 4, method == 0 {
                let size = fields.zipUInt32(at: nameLength)
                if size > 0, size < sizes.unpacked { logicalSize = UInt64(size) }
            }
            entries.append(Entry(
                path: path,
                date: Self.date(day: header.zipUInt16(at: 14), time: header.zipUInt16(at: 12)),
                logicalSize: logicalSize,
                method: method, flags: header.zipUInt16(at: 8), crc: header.zipUInt32(at: 16),
                sizes: sizes
            ))
            position += entrySize
        }
        self.entries = entries
        self.file = file
        self.directoryOffset = directoryOffset
    }

    package func original() throws -> Entry {
        if let manifest = entries.first(where: { $0.path.lowercased() == "manifest.xml" }) {
            let xml = try XMLDocument(data: contents(of: manifest, maximumSize: 1_048_576),
                                      options: [.nodeLoadExternalEntitiesNever])
            if let root = xml.rootElement() {
                let raw: String?
                switch root.name {
                case "Manifest":
                    raw = root.elements(forName: "File").first?.elements(forName: "RawPath").first?.stringValue?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                case "eipPackage":
                    raw = root.elements(forName: "originalRaw").first?.attribute(forName: "file")?.stringValue
                default:
                    throw Failure.invalidOriginal
                }
                let matches = entries.filter { $0.path == raw && Self.isRawMember($0) }
                guard matches.count == 1, let match = matches.first else { throw Failure.invalidOriginal }
                return match
            }
            throw Failure.invalidOriginal
        }
        let candidates = entries.filter(Self.isRawMember)
        guard candidates.count == 1, let entry = candidates.first else { throw Failure.invalidOriginal }
        return entry
    }

    /// Validates the local member header and returns only the named payload.
    /// Stored native entries are the same bounded file range used by CImageFileStd.
    package func contents(of entry: Entry, maximumSize: Int = Int.max) throws -> Data {
        let sizes = entry.sizes
        guard maximumSize >= 0, let count = Int(exactly: sizes.unpacked),
              let packedCount = Int(exactly: sizes.packed), count <= maximumSize,
              entry.flags & 1 == 0, sizes.localHeader < directoryOffset,
              directoryOffset - sizes.localHeader >= 30 else { throw Failure.invalidMember }
        let header = try Self.read(file, offset: sizes.localHeader, count: 30)
        guard header.zipUInt32(at: 0) == 0x0403_4b50, header.zipUInt16(at: 8) == entry.method,
              header.zipUInt16(at: 6) & 1 == 0 else { throw Failure.invalidMember }
        let nameLength = Int(header.zipUInt16(at: 26))
        let start = sizes.localHeader + UInt64(30 + nameLength + Int(header.zipUInt16(at: 28)))
        guard start <= directoryOffset, sizes.packed <= directoryOffset - start else { throw Failure.invalidMember }
        let name = try Self.read(file, offset: sizes.localHeader + 30, count: nameLength)
        let path = String(data: name, encoding: .utf8) ?? String(data: name, encoding: .isoLatin1)
        guard path == entry.path else { throw Failure.invalidMember }

        let packed = try Self.read(file, offset: start, count: packedCount)
        let data: Data
        switch entry.method {
        case 0:
            guard packedCount == count else { throw Failure.invalidMember }
            data = packed
        case 8:
            data = try Self.inflate(packed, count: count)
        default:
            throw Failure.unsupportedCompression
        }
        let crcCount = entry.logicalSize.map(Int.init) ?? data.count
        let checksum = data.withUnsafeBytes { bytes in
            UInt32(truncatingIfNeeded: crc32_z(0, bytes.bindMemory(to: UInt8.self).baseAddress, crcCount))
        }
        if checksum != entry.crc {
            // Some readers stored the CRC across the padding as well.
            guard entry.logicalSize != nil else { throw Failure.invalidMember }
            let allocatedChecksum = data.withUnsafeBytes { bytes in
                UInt32(truncatingIfNeeded: crc32_z(0, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count))
            }
            guard allocatedChecksum == entry.crc else { throw Failure.invalidMember }
        }
        return entry.logicalSize == nil ? data : Data(data.prefix(crcCount))
    }

    private static func isRawMember(_ entry: Entry) -> Bool {
        !entry.path.hasSuffix("/") && rawExtensions.contains((entry.path as NSString).pathExtension.lowercased())
    }

    private static func memberSizes(header: Data, extra: Data) throws -> MemberSizes {
        var packed = UInt64(header.zipUInt32(at: 20))
        var unpacked = UInt64(header.zipUInt32(at: 24))
        var local = UInt64(header.zipUInt32(at: 42))
        let sentinel = UInt64(UInt32.max)
        guard header.zipUInt16(at: 34) == 0 else { throw invalidDirectory }
        if packed == sentinel || unpacked == sentinel || local == sentinel {
            var field = 0
            while field <= extra.count - 4 {
                let length = Int(extra.zipUInt16(at: field + 2))
                let end = field + 4 + length
                guard end <= extra.count else { throw invalidDirectory }
                if extra.zipUInt16(at: field) == 1 {
                    var cursor = field + 4
                    func next() throws -> UInt64 {
                        guard cursor <= end - 8 else { throw invalidDirectory }
                        defer { cursor += 8 }
                        return extra.zipUInt64(at: cursor)
                    }
                    if unpacked == sentinel { unpacked = try next() }
                    if packed == sentinel { packed = try next() }
                    if local == sentinel { local = try next() }
                    return MemberSizes(packed: packed, unpacked: unpacked, localHeader: local)
                }
                field = end
            }
            throw invalidDirectory
        }
        return MemberSizes(packed: packed, unpacked: unpacked, localHeader: local)
    }

    private static func inflate(_ input: Data, count: Int) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw Failure.invalidMember
        }
        defer { inflateEnd(&stream) }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 1_048_576)
        let capacity = buffer.count
        return try input.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let base = bytes.baseAddress else { throw Failure.invalidMember }
            var supplied = 0
            while true {
                if stream.avail_in == 0, supplied < bytes.count {
                    let length = min(bytes.count - supplied, Int(UInt32.max))
                    stream.next_in = UnsafeMutablePointer(mutating: base.advanced(by: supplied))
                    stream.avail_in = UInt32(length)
                    supplied += length
                }
                let status = buffer.withUnsafeMutableBufferPointer {
                    stream.next_out = $0.baseAddress
                    stream.avail_out = UInt32(capacity)
                    return zlib.inflate(&stream, Z_NO_FLUSH)
                }
                let produced = capacity - Int(stream.avail_out)
                guard produced <= count - result.count else { throw Failure.invalidMember }
                result.append(contentsOf: buffer.prefix(produced))
                if status == Z_STREAM_END {
                    guard result.count == count, supplied - Int(stream.avail_in) == bytes.count else { throw Failure.invalidMember }
                    return result
                }
                guard status == Z_OK, produced > 0 || stream.avail_in > 0 || supplied < bytes.count else {
                    throw Failure.invalidMember
                }
            }
        }
    }

    private enum Failure: LocalizedError {
        case invalidDirectory, invalidOriginal, invalidMember, unsupportedCompression

        var errorDescription: String? {
            switch self {
            case .invalidDirectory: return "Invalid EIP ZIP directory"
            case .invalidOriginal: return "The EIP does not identify a single RAW member"
            case .invalidMember: return "Invalid EIP member payload"
            case .unsupportedCompression: return "Unsupported EIP member compression"
            }
        }
    }

    private static let invalidDirectory = Failure.invalidDirectory

    private static func read(_ file: FileHandle, offset: UInt64, count: Int) throws -> Data {
        if count == 0 { return Data() }
        try file.seek(toOffset: offset)
        guard var data = try file.read(upToCount: count), !data.isEmpty else { throw invalidDirectory }
        while data.count < count {
            guard let tail = try file.read(upToCount: count - data.count), !tail.isEmpty else { throw invalidDirectory }
            data.append(tail)
        }
        return data
    }

    private static func date(day: UInt16, time: UInt16) -> Date? {
        guard day != 0 else { return nil }
        let components = DateComponents(
            year: Int(day >> 9) + 1980,
            month: Int((day >> 5) & 0xF),
            day: Int(day & 0x1F),
            hour: Int(time >> 11),
            minute: Int((time >> 5) & 0x3F),
            second: Int(time & 0x1F) * 2
        )
        let calendar = Calendar(identifier: .gregorian)
        return components.isValidDate(in: calendar) ? calendar.date(from: components) : nil
    }
}

private extension Data {
    func zipUInt16(at offset: Int) -> UInt16 {
        withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
    }

    func zipUInt32(at offset: Int) -> UInt32 {
        withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }

    func zipUInt64(at offset: Int) -> UInt64 {
        withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
    }
}
