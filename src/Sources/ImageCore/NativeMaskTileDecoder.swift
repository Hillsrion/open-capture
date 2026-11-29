import Foundation

/// Native Gray8 64x64 blocks. No dependency on the reference framework.
/// GetRectLocked 0x124be10; RLE CompressTile 0x12699cc; Delta 0x126bc40.
enum NativeMaskTileDecoder {
    typealias Failure = NativeMaskArchive.RasterError
    static let sampleCount = 64 * 64

    static func decode(_ data: Data) throws -> [UInt8] {
        var input = Cursor(bytes: Array(data))
        let method = try input.byte() & 0x7f
        switch method {
        case 0:
            let pixels = try input.take(sampleCount)
            guard input.atEnd else { throw Failure.malformedRaster }
            return pixels
        case 1: return try rle(&input)
        case 2: return try delta(&input)
        default: throw Failure.unsupportedCompression(method)
        }
    }

    private static func rle(_ input: inout Cursor) throws -> [UInt8] {
        var pixels = [try input.byte()]
        while pixels.count < sampleCount {
            let code = Int(try input.byte())
            guard code < 128 else { throw Failure.malformedRaster }
            let count = code < 64 ? code + 1 : code - 63
            guard count <= sampleCount - pixels.count else { throw Failure.malformedRaster }
            if code < 64 {
                pixels.append(contentsOf: try input.take(count))
            } else {
                pixels.append(contentsOf: repeatElement(pixels.last!, count: count))
            }
        }
        guard input.atEnd else { throw Failure.malformedRaster }
        return pixels
    }

    private static func delta(_ input: inout Cursor) throws -> [UInt8] {
        let seed = try input.byte()
        // Literal tables at 0x1aeb3b0 / 0x1aeb428 in arm64 ImageCore.
        let categories = Array(repeating: 0, count: 8) + [1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7] + Array(8...15)
        let lengthMasks = Array(repeating: 63, count: 8) + Array(repeating: 15, count: 14) + Array(repeating: 7, count: 8)
        var commands: [(category: Int, length: Int)] = []
        var counts = Array(repeating: 0, count: 16)
        counts[1] = 4 // Transpose, 4x4 traversal, then two reserved flag bits.
        var remaining = sampleCount - 1
        while remaining > 0 {
            let code = Int(try input.byte())
            let category: Int
            let length: Int
            if code < 240 {
                category = categories[code >> 3]
                length = (code & lengthMasks[code >> 3]) + 1
            } else {
                category = code & 15
                let first = Int(try input.byte())
                length = (first < 128 ? first : ((first & 63) << 8) | Int(try input.byte())) + 1
            }
            guard length <= remaining else { throw Failure.malformedRaster }
            // Categories 6...14 have ZERO entries in the original's own
            // decode-offset table (the literals at 0x1aeb3b0), and the
            // encoder never writes the slots that map to them, so no
            // original-written archive can carry them. Measured on the
            // crafted probe (a one-byte patch of a real clone archive's
            // delta block to slot 18): the original's tile decode ABORTS
            // (SIGABRT) on the zero entry, while this guard fails
            // explicitly with the offending category.
            guard category <= 5 || category == 15 else { throw Failure.unsupportedDeltaCategory(category) }
            commands.append((category, length))
            counts[category] += length + ((1...5).contains(category) ? 1 : 0)
            remaining -= length
        }
        let one = try unpack(bits: 1, count: counts[1] + counts[3] + counts[5], input: &input)
        let two = try unpack(bits: 2, count: counts[2] + counts[3], input: &input)
        let four = try unpack(bits: 4, count: counts[4] + counts[5], input: &input)
        var pools = Array(repeating: [UInt8](), count: 16)
        pools[1] = Array(one.prefix(counts[1]))
        pools[2] = Array(two.prefix(counts[2]))
        pools[3] = (0..<counts[3]).map { one[counts[1] + $0] | (two[counts[2] + $0] << 1) }
        pools[4] = Array(four.prefix(counts[4]))
        pools[5] = (0..<counts[5]).map { one[counts[1] + counts[3] + $0] | (four[counts[4] + $0] << 1) }
        pools[15] = try input.take(counts[15])
        guard input.atEnd else { throw Failure.malformedRaster }
        guard one[2] == 0, one[3] == 0 else { throw Failure.unsupportedRaster }
        var offsets = Array(repeating: 0, count: 16)
        offsets[1] = 4
        var pixels = [seed]
        for command in commands {
            let category = command.category
            let length = command.length
            if category == 0 {
                pixels.append(contentsOf: repeatElement(0, count: length))
            } else {
                let start = offsets[category]
                let pool = pools[category]
                if category == 15 {
                    pixels.append(contentsOf: pool[start..<(start + length)])
                    offsets[category] += length
                } else {
                    // FormDeltaSequence_REF 0x126bb40: subtract run's baseline,
                    // NOT consecutive values; subtraction wraps in signed bytes.
                    pixels.append(contentsOf: pool[(start + 1)...(start + length)].map { $0 &- pool[start] })
                    offsets[category] += length + 1
                }
            }
        }
        if one[1] != 0 {
            // Native inverse 4x4 traversal, stores at 0x126c29c...0x126c318.
            let order = [0, 1, 65, 64, 128, 192, 193, 129, 130, 194, 195, 131, 67, 66, 2, 3]
            var raster = Array(repeating: UInt8(0), count: sampleCount)
            for y in 0..<16 {
                for x in 0..<16 {
                    for index in 0..<16 {
                        raster[y * 256 + x * 4 + order[index]] = pixels[(y * 16 + x) * 16 + index]
                    }
                }
            }
            pixels = raster
        }
        // Undiff_REF 0x1269ddc: horizontal prefix sum ONLY for the first row,
        // then vertical reconstruction for every remaining row.
        for x in 1..<64 { pixels[x] = pixels[x] &+ pixels[x - 1] }
        for index in 64..<sampleCount { pixels[index] = pixels[index] &+ pixels[index - 64] }
        if one[0] != 0 {
            for y in 0..<64 {
                for x in (y + 1)..<64 { pixels.swapAt(y * 64 + x, x * 64 + y) }
            }
        }
        return pixels
    }

    /// UnpackBits_REF 0x126a894 packs bit planes across 16 lanes, then 4,
    /// then single bytes. Ordinary contiguous bit unpacking is not equivalent.
    private static func unpack(bits: Int, count: Int, input: inout Cursor) throws -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(count)
        let planes = 8 / bits
        let mask = UInt8((1 << bits) - 1)
        for lanes in [16, 4, 1] {
            while count - result.count >= lanes * planes || (lanes == 1 && result.count < count) {
                let values = try input.take(lanes)
                for plane in 0..<planes {
                    for value in values where result.count < count {
                        result.append((value >> (plane * bits)) & mask)
                    }
                }
            }
        }
        return result
    }

    private struct Cursor {
        let bytes: [UInt8]
        var offset = 0
        var atEnd: Bool { offset == bytes.count }
        mutating func byte() throws -> UInt8 {
            guard offset < bytes.count else { throw Failure.malformedRaster }
            defer { offset += 1 }
            return bytes[offset]
        }
        mutating func take(_ count: Int) throws -> [UInt8] {
            guard count >= 0, count <= bytes.count - offset else { throw Failure.malformedRaster }
            defer { offset += count }
            return Array(bytes[offset..<(offset + count)])
        }
    }
}
