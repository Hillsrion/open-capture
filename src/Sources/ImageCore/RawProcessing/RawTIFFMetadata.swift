import Foundation

/// Bounded metadata-only TIFF/DNG inspection. Never reads a preview/pixel strip.
enum RawTIFFMetadata {
    struct DNGInfo {
        var isDNG = false
        var hasFullResolutionImage = false
        var hasLinearSRGBCoverBasis = false
    }

    enum Failure: Error { case malformed, resourceLimit }

    static func inspectDNG(at url: URL) throws -> DNGInfo {
        try inspectDNG(reader: Reader(url: url))
    }

    static func inspectDNG(in bytes: Data) throws -> DNGInfo {
        try inspectDNG(reader: Reader(bytes: bytes))
    }

    private static func inspectDNG(reader: Reader) throws -> DNGInfo {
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
            var coverBasis = CoverBasis()
            for index in 0..<Int(count) {
                let offset = index * entryBytes
                let tag = try reader.integer(entries, at: offset, bytes: 2)
                let type = try reader.integer(entries, at: offset + 2, bytes: 2)
                let values = try reader.integer(entries, at: offset + 4, bytes: big ? 8 : 4)
                let valueOffset = offset + (big ? 12 : 8)
                if directory == root, tag == 50706, type == 1, values == 4 { result.isDNG = true }
                if directory == root {
                    coverBasis.observe(tag: tag, type: type, count: values, entries: entries,
                                       offset: valueOffset, offsetBytes: offsetBytes, reader: reader)
                }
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
            if directory == root {
                result.hasLinearSRGBCoverBasis = result.isDNG && photometric == 32803 && subfileType == 0 && width > 0 && height > 0
                    && next == 0 && pending.isEmpty && coverBasis.isLinear
            }
            if next != 0 { pending.append(next) }
        }
        return result
    }

    private struct CoverBasis {
        // Output 21 is sensor RGB at unit WB. Apple's decoder already
        // applied the camera calibration before even its linear filter.
        // Until a general sensor-space prepass exists, prove a single,
        // neutral linear-sRGB camera basis; not just a DNG extension.
        private var seen = Set<UInt64>()
        private var compatible = true
        private var matrix = false, neutral = false, rgb = false, d65 = false, bayerSize = false, bayerPattern = false
        private static let simpleDNGTags: Set<UInt64> = [
            50706, 50707, 50708, 50709, 50710, 50711, 50712, 50713, 50714, 50715, 50716, 50717,
            50718, 50719, 50720, 50721, 50728, 50730, 50731, 50732, 50733, 50734,
            50736, 50737, 50738, 50739, 50778, 50780, 50781, 50829, 50830
        ]

        var isLinear: Bool { compatible && matrix && neutral && rgb && d65 && bayerSize && bayerPattern }

        mutating func observe(tag: UInt64, type: UInt64, count: UInt64, entries: Data,
                              offset: Int, offsetBytes: Int, reader: Reader) {
            guard compatible else { return }
            if (tag >= 50706 && !Self.simpleDNGTags.contains(tag)) || [301, 318, 319, 330, 34675].contains(tag) {
                compatible = false
                return
            }
            guard [33421, 33422, 50710, 50721, 50728, 50778].contains(tag) else { return }
            guard seen.insert(tag).inserted else { compatible = false; return }
            let size: Int
            switch (tag, type, count) {
            case (33421, 3, 2), (33422, 1, 4): size = 4
            case (50710, 1, 3): size = 3
            case (50721, 10, 9): size = 72
            case (50728, 5, 3): size = 24
            case (50778, 3, 1): size = 2
            default: compatible = false; return
            }
            let bytes: Data?
            if size <= offsetBytes {
                bytes = entries.subdata(in: offset..<(offset + size))
            } else if let address = try? reader.integer(entries, at: offset, bytes: offsetBytes) {
                bytes = try? reader.read(offset: address, count: size)
            } else {
                bytes = nil
            }
            guard let bytes else { compatible = false; return }
            func word(_ position: Int, _ n: Int = 4) -> UInt64 {
                (try? reader.integer(bytes, at: position, bytes: n)) ?? 0
            }
            switch tag {
            case 33421: bayerSize = word(0, 2) == 2 && word(2, 2) == 2
            case 33422:
                bayerPattern = [[0, 1, 1, 2], [1, 0, 2, 1], [1, 2, 0, 1], [2, 1, 1, 0]].contains(Array(bytes))
            case 50710: rgb = bytes == Data([0, 1, 2])
            case 50721:
                let xyzToLinearSRGB = [3.240454, -1.537139, -0.498531,
                                       -0.969266, 1.876011, 0.041556,
                                       0.055643, -0.204026, 1.057225]
                matrix = xyzToLinearSRGB.enumerated().allSatisfy { i, expected in
                    let numerator = Double(Int32(bitPattern: UInt32(word(i * 8))))
                    let denominator = Double(Int32(bitPattern: UInt32(word(i * 8 + 4))))
                    return denominator > 0 && abs(numerator / denominator - expected) < 1e-5
                }
            case 50728: neutral = (0..<3).allSatisfy { word($0 * 8) > 0 && word($0 * 8) == word($0 * 8 + 4) }
            case 50778: d65 = word(0, 2) == 21
            default: break
            }
        }
    }

    final class Reader {
        let handle: FileHandle?
        let bytes: Data?
        let fileSize: Int
        var littleEndian = true
        private var remaining = 2 * 1024 * 1024

        init(url: URL) throws {
            let handle = try FileHandle(forReadingFrom: url)
            let size = try handle.seekToEnd()
            guard size <= UInt64(Int.max) else {
                try handle.close()
                throw Failure.resourceLimit
            }
            self.handle = handle
            self.bytes = nil
            fileSize = Int(size)
        }

        init(bytes: Data) {
            handle = nil
            self.bytes = bytes
            fileSize = bytes.count
        }

        deinit { try? handle?.close() }

        func read(offset: UInt64, count: Int) throws -> Data {
            guard count >= 0, offset <= UInt64(fileSize), UInt64(count) <= UInt64(fileSize) - offset else {
                throw Failure.malformed
            }
            guard count <= remaining else { throw Failure.resourceLimit }
            remaining -= count
            if let bytes {
                let start = Int(offset)
                return bytes.subdata(in: start..<(start + count))
            }
            guard let handle else { throw Failure.malformed }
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
