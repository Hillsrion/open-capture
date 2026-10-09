import Foundation

/// Bounded metadata-only TIFF/DNG inspection. Never reads a preview/pixel strip.
enum RawTIFFMetadata {
    struct DNGInfo {
        var isDNG = false
        var hasFullResolutionImage = false
    }

    enum Failure: Error { case malformed, resourceLimit }

    static func inspectDNG(at url: URL) throws -> DNGInfo {
        let reader = try Reader(url: url)
        defer { try? reader.handle.close() }
        let header = try reader.read(offset: 0, count: min(16, reader.fileSize))
        guard header.count >= 8,
              header.prefix(2) == Data([0x49, 0x49]) || header.prefix(2) == Data([0x4d, 0x4d]) else {
            return DNGInfo()
        }
        reader.littleEndian = header[0] == 0x49
        let magic = try reader.integer(header, at: 2, bytes: 2)
        let big = magic == 43
        guard magic == 42 || big else { return DNGInfo() }
        if big {
            guard header.count == 16,
                  try reader.integer(header, at: 4, bytes: 2) == 8,
                  try reader.integer(header, at: 6, bytes: 2) == 0 else { throw Failure.malformed }
        }
        let offsetBytes = big ? 8 : 4, countBytes = big ? 8 : 2, entryBytes = big ? 20 : 12
        let root = try reader.integer(header, at: big ? 8 : 4, bytes: offsetBytes)
        var pending = [root], visited = Set<UInt64>(), result = DNGInfo()
        while let directory = pending.popLast() {
            guard directory >= UInt64(big ? 16 : 8), visited.insert(directory).inserted else {
                throw Failure.malformed
            }
            guard visited.count <= 256 else { throw Failure.resourceLimit }
            let countData = try reader.read(offset: directory, count: countBytes)
            let count = try reader.integer(countData, at: 0, bytes: countBytes)
            guard count <= 65535 else { throw Failure.resourceLimit }
            let entries = try reader.read(offset: directory + UInt64(countBytes), count: Int(count) * entryBytes + offsetBytes)
            var subfileType: UInt64 = 0, photometric: UInt64 = 0, width: UInt64 = 0, height: UInt64 = 0
            for index in 0..<Int(count) {
                let offset = index * entryBytes
                let tag = try reader.integer(entries, at: offset, bytes: 2)
                let type = try reader.integer(entries, at: offset + 2, bytes: 2)
                let values = try reader.integer(entries, at: offset + 4, bytes: big ? 8 : 4)
                let valueOffset = offset + (big ? 12 : 8)
                if directory == root, tag == 50706, type == 1, values == 4 { result.isDNG = true }
                guard [254, 256, 257, 262, 330].contains(tag) else { continue }
                let size: Int
                switch type {
                case 3: size = 2 // SHORT
                case 4, 13: size = 4 // LONG / IFD
                case 16, 18: size = 8 // LONG8 / IFD8
                default: throw Failure.malformed
                }
                guard values > 0, values <= 256, tag == 330 || values == 1 else { throw Failure.malformed }
                let data: Data
                if Int(values) * size <= offsetBytes {
                    data = entries.subdata(in: valueOffset..<(valueOffset + Int(values) * size))
                } else {
                    let address = try reader.integer(entries, at: valueOffset, bytes: offsetBytes)
                    data = try reader.read(offset: address, count: Int(values) * size)
                }
                let value = try reader.integer(data, at: 0, bytes: size)
                switch tag {
                case 254: subfileType = value
                case 256: width = value
                case 257: height = value
                case 262: photometric = value
                case 330:
                    for index in 0..<Int(values) {
                        pending.append(try reader.integer(data, at: index * size, bytes: size))
                    }
                default: break
                }
            }
            // DNG image IFDs use CFA or LinearRaw photometric interpretation.
            // JPEG/YCC/RGB reduced-resolution IFDs alone are not a RAW source,
            // even when CIRAWFilter reports a valid DNG decoder and outputImage.
            if subfileType & 1 == 0, width > 0, height > 0,
               photometric == 32803 || photometric == 34892 {
                result.hasFullResolutionImage = true
            }
            if directory == root, !result.isDNG { return result }
            let next = try reader.integer(entries, at: Int(count) * entryBytes, bytes: offsetBytes)
            if next != 0 { pending.append(next) }
        }
        return result
    }

    private final class Reader {
        let handle: FileHandle
        let fileSize: Int
        var littleEndian = true
        private var remaining = 2 * 1024 * 1024

        init(url: URL) throws {
            handle = try FileHandle(forReadingFrom: url)
            let size = try handle.seekToEnd()
            guard size <= UInt64(Int.max) else {
                try handle.close()
                throw Failure.resourceLimit
            }
            fileSize = Int(size)
        }

        func read(offset: UInt64, count: Int) throws -> Data {
            guard count >= 0, offset <= UInt64(fileSize), UInt64(count) <= UInt64(fileSize) - offset else {
                throw Failure.malformed
            }
            guard count <= remaining else { throw Failure.resourceLimit }
            remaining -= count
            try handle.seek(toOffset: offset)
            let data = try handle.read(upToCount: count) ?? Data()
            guard data.count == count else { throw Failure.malformed }
            return data
        }

        func integer(_ data: Data, at offset: Int, bytes: Int) throws -> UInt64 {
            guard offset >= 0, offset <= data.count, bytes <= data.count - offset else { throw Failure.malformed }
            var value: UInt64 = 0
            for index in 0..<bytes {
                value |= UInt64(data[offset + index]) << ((littleEndian ? index : bytes - index - 1) * 8)
            }
            return value
        }
    }
}
