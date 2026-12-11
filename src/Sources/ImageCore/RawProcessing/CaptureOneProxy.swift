import CTurboJPEG
import Foundation

/// Reads the camera-RGB previews stored by Capture One in .cop files.
enum CaptureOneProxy {
    typealias RGB16Plane = NativeAutoSourceSearch.RGB16Plane

    static func readForAutomaticWhiteBalance(at url: URL, minimumDate: Date,
                                             rawWidth: Int, rawHeight: Int) -> RGB16Plane? {
        guard var plane = readFull(at: url, minimumDate: minimumDate),
              matchesRawSize(plane, CGSize(width: rawWidth, height: rawHeight)) else { return nil }
        // The native cache offers up to three half reductions and auto white
        // balance selects the smallest level with at least 640 columns.
        for _ in 0..<3 where plane.width / 2 >= 640 && plane.height >= 2 {
            plane = halfResolution(plane)
        }
        return plane
    }

    static func matchesRawSize(_ plane: RGB16Plane, _ rawSize: CGSize) -> Bool {
        guard rawSize.width > 0, rawSize.height > 0 else { return false }
        let scale = CGFloat(max(plane.width, plane.height)) / max(rawSize.width, rawSize.height)
        return abs(CGFloat(plane.width) - rawSize.width * scale) <= 1
            && abs(CGFloat(plane.height) - rawSize.height * scale) <= 1
    }

    private static func halfResolution(_ plane: RGB16Plane) -> RGB16Plane {
        let width = plane.width / 2
        let height = plane.height / 2
        if width * 2 == plane.width, height * 2 == plane.height {
            return NativeAutoSourceSearch.resizeSuperHalf(plane)
        }

        // Odd source dimensions use the full extent in the separable area
        // resampler, even though the destination dimensions round down.
        let dx = Double(plane.width) / Double(width)
        let dy = Double(plane.height) / Double(height)
        let inverseArea = Float(1 / (dx * dy))
        let bias = Float(dx * dy) * 0.5
        var result = [UInt16](repeating: 0, count: width * height * 3)
        var row = [Float](repeating: 0, count: plane.width * 3)
        for y in 0..<height {
            let top = Double(y) * dy
            let bottom = min(Double(plane.height), Double(y + 1) * dy)
            let rows = Int(top)..<Int(bottom.rounded(.up))
            for index in row.indices {
                var sum: Float = 0
                for sy in rows {
                    let weight = Float(min(Double(sy + 1), bottom) - max(Double(sy), top))
                    sum += Float(plane.data[sy * row.count + index]) * weight
                }
                row[index] = sum
            }
            for x in 0..<width {
                let left = Double(x) * dx
                let right = min(Double(plane.width), Double(x + 1) * dx)
                var sum = SIMD3<Float>(repeating: bias)
                for sx in Int(left)..<Int(right.rounded(.up)) {
                    let weight = Float(min(Double(sx + 1), right) - max(Double(sx), left))
                    let index = sx * 3
                    sum += SIMD3(row[index], row[index + 1], row[index + 2]) * weight
                }
                let index = (y * width + x) * 3
                let pixel = sum * inverseArea
                result[index] = UInt16(min(pixel.x, 65_535))
                result[index + 1] = UInt16(min(pixel.y, 65_535))
                result[index + 2] = UInt16(min(pixel.z, 65_535))
            }
        }
        return RGB16Plane(data: result, width: width, height: height)
    }

    static func readFull(at url: URL, minimumDate: Date, width: Int? = nil, height: Int? = nil) -> RGB16Plane? {
        guard let preview = RawImageEngine.SourceVersion(at: url), preview.modified >= minimumDate,
              preview.byteCount > 84, preview.byteCount <= 64 * 1024 * 1024,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Int(preview.byteCount) + 1), data.count == Int(preview.byteCount),
              RawImageEngine.SourceVersion(at: url) == preview else { return nil }
        return data.withUnsafeBytes { bytes in
            if CaptureOneJPEGXLProxy.hasSignature(bytes) {
                return CaptureOneJPEGXLProxy.decode(bytes, width: width, height: height)
            }
            return decodeSturdyJPEG(bytes, width: width, height: height)
        }
    }

    private struct Level {
        let offset: Int
        let end: Int
        let width: Int
        let height: Int

        var pixelCount: Int { width * height }
    }

    private static func decodeSturdyJPEG(_ bytes: UnsafeRawBufferPointer, width: Int?, height: Int?) -> RGB16Plane? {
        let payload = integer(bytes, at: 0x3c)
        guard integer(bytes, at: 0x10) == 27, payload >= 84, payload <= bytes.count - 196,
              integer(bytes, at: 0x48) == bytes.count - payload,
              integer(bytes, at: payload) == 0x47504a53,
              integer(bytes, at: payload + 4) == 0xcafebabe,
              integer(bytes, at: payload + 8) == 196, integer(bytes, at: payload + 12) == 3 else { return nil }
        let largestWidth = integer(bytes, at: payload + 0x10)
        let largestHeight = integer(bytes, at: payload + 0x14)
        let depth = integer(bytes, at: payload + 0x18)
        guard (1...8).contains(depth), (32...8192).contains(largestWidth), (32...8192).contains(largestHeight),
              width.map({ $0 == largestWidth }) ?? true, height.map({ $0 == largestHeight }) ?? true,
              largestWidth == integer(bytes, at: 0x34), largestHeight == integer(bytes, at: 0x38) else { return nil }
        let paddedWidth = (largestWidth + 7) & ~7
        let paddedHeight = (largestHeight + 7) & ~7

        var levels: [Level] = []
        var end = bytes.count
        for index in 0...depth {
            let offset = payload + integer(bytes, at: payload + 0x1c + index * 4)
            let w = integer(bytes, at: payload + 0x6c + index * 4)
            let h = integer(bytes, at: payload + 0x94 + index * 4)
            guard offset >= payload + 196, offset < end,
                  (2...paddedWidth).contains(w), (2...paddedHeight).contains(h),
                  index == depth || (w % 2 == 0 && h % 2 == 0) else { return nil }
            if let larger = levels.last {
                guard w >= larger.width / 2, h >= larger.height / 2 else { return nil }
            } else if w < largestWidth || h < largestHeight {
                return nil
            }
            levels.append(Level(offset: offset, end: end, width: w, height: h))
            end = offset
        }

        let scales = (0..<3).map { word(bytes, at: payload + 0xbc + 2 * $0) }
        guard scales.allSatisfy({ $0 > 0 }), let smallest = levels.last,
              smallest.pixelCount * 6 <= smallest.end - smallest.offset,
              let jpeg = tj3Init(Int32(TJINIT_DECOMPRESS.rawValue)) else { return nil }
        defer { tj3Destroy(jpeg) }
        // The smallest preview stores uncompressed square-root encoded RGB samples.
        var pixels = (0..<smallest.pixelCount * 3).map { Float(word(bytes, at: smallest.offset + $0 * 2)) }
        var previous = smallest
        for level in levels.dropLast().reversed() {
            guard let refined = refine(pixels, from: previous, to: level, bytes: bytes, jpeg: jpeg) else { return nil }
            pixels = refined
            previous = level
        }
        let normalization = scales.map { (Float(32) / Float($0)) / 65_535 }
        // The encoded JPEG maps can be padded to an eight-pixel boundary.
        var rgb = [UInt16](repeating: 0, count: largestWidth * largestHeight * 3)
        for y in 0..<largestHeight {
            let source = y * previous.width * 3
            let destination = y * largestWidth * 3
            for x in 0..<(largestWidth * 3) {
                let value = pixels[source + x]
                rgb[destination + x] = UInt16(truncatingIfNeeded: Int(value * value * normalization[x % 3]))
            }
        }
        return RGB16Plane(data: rgb, width: largestWidth, height: largestHeight)
    }

    private static func refine(_ lower: [Float], from previous: Level, to level: Level,
                               bytes: UnsafeRawBufferPointer, jpeg: tjhandle) -> [Float]? {
        guard level.end - level.offset >= 44 else { return nil }
        func plane(at field: Int, defaultValue: UInt8) -> [UInt8]? {
            let offset = integer(bytes, at: level.offset + field)
            let size = integer(bytes, at: level.offset + field + 4)
            if size == 0 { return [UInt8](repeating: defaultValue, count: level.pixelCount) }
            guard offset >= 44, offset <= level.end - level.offset,
                  size <= level.end - level.offset - offset else { return nil }
            return jpegTiles(bytes, in: (level.offset + offset)..<(level.offset + offset + size),
                             level: level, jpeg: jpeg)
        }
        guard let red = plane(at: 20, defaultValue: 120),
              let green = plane(at: 28, defaultValue: 120),
              let blue = plane(at: 36, defaultValue: 120),
              var gain = plane(at: 0, defaultValue: 120),
              applyGainLimits(to: &gain, level: level, bytes: bytes) else { return nil }
        let hasColor = (0..<3).contains { integer(bytes, at: level.offset + 24 + $0 * 8) > 0 }
        let hasGain = integer(bytes, at: level.offset + 4) > 0
        let gains = (0..<256).map { sample -> Float in
            let correction = (Float(sample) - 120) * Float(bitPattern: 0x3bda740e)
            return 1 + (0.25 * correction) / (1 - abs(correction))
        }
        var pixels = [Float](repeating: 0, count: level.pixelCount * 3)
        for y in 0..<level.height {
            let top = y / 2 * previous.width
            let bottom = min(y / 2 + 1, previous.height - 1) * previous.width
            for x in 0..<level.width {
                let left = x / 2
                let right = min(left + 1, previous.width - 1)
                let index = y * level.width + x
                let factor = hasGain ? gains[Int(gain[index])] : 1
                let offsets = SIMD3<Float>(Float(red[index]), Float(green[index]), Float(blue[index])) - 128
                for channel in 0..<3 {
                    let a = lower[(top + left) * 3 + channel]
                    var value = a
                    if x % 2 != 0 {
                        let row = a + lower[(top + right) * 3 + channel]
                        value = y % 2 == 0 ? row * 0.5
                            : (row + (lower[(bottom + left) * 3 + channel] + lower[(bottom + right) * 3 + channel])) * 0.25
                    } else if y % 2 != 0 {
                        value = (a + lower[(bottom + left) * 3 + channel]) * 0.5
                    }
                    if hasColor {
                        value = min(65_535, max(0, value + (value + 1_024) * (offsets[channel] / 256)))
                    }
                    pixels[index * 3 + channel] = min(65_535, value * factor)
                }
            }
        }
        return pixels
    }

    private struct Tile {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
        let size: Int

        func intersects(_ other: Tile) -> Bool {
            x < other.x + other.width && other.x < x + width &&
                y < other.y + other.height && other.y < y + height
        }
    }

    private static func jpegTiles(_ bytes: UnsafeRawBufferPointer, in range: Range<Int>,
                                  level: Level, jpeg: tjhandle) -> [UInt8]? {
        var cursor = range.lowerBound
        guard let count = variableInteger(bytes, cursor: &cursor, end: range.upperBound),
              (1...16).contains(count) else { return nil }
        var tiles: [Tile] = []
        for _ in 0..<count {
            guard let x = variableInteger(bytes, cursor: &cursor, end: range.upperBound),
                  let y = variableInteger(bytes, cursor: &cursor, end: range.upperBound),
                  let w = variableInteger(bytes, cursor: &cursor, end: range.upperBound),
                  let h = variableInteger(bytes, cursor: &cursor, end: range.upperBound),
                  let size = variableInteger(bytes, cursor: &cursor, end: range.upperBound),
                  w > 0, h > 0, x + w <= level.width, y + h <= level.height, size > 0 else { return nil }
            let tile = Tile(x: x, y: y, width: w, height: h, size: size)
            guard !tiles.contains(where: { tile.intersects($0) }) else { return nil }
            tiles.append(tile)
        }
        guard tiles.reduce(0, { $0 + $1.width * $1.height }) == level.pixelCount else { return nil }
        var result = [UInt8](repeating: 0, count: level.pixelCount)
        let decoded = result.withUnsafeMutableBufferPointer { output in
            for tile in tiles {
                guard tile.size <= range.upperBound - cursor,
                      let source = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self).advanced(by: cursor),
                      let target = output.baseAddress?.advanced(by: tile.y * level.width + tile.x),
                      tj3DecompressHeader(jpeg, source, tile.size) == 0,
                      tj3Get(jpeg, Int32(TJPARAM_JPEGWIDTH.rawValue)) == Int32(tile.width),
                      tj3Get(jpeg, Int32(TJPARAM_JPEGHEIGHT.rawValue)) == Int32(tile.height),
                      tj3Decompress8(jpeg, source, tile.size, target,
                                     Int32(level.width), Int32(TJPF_GRAY.rawValue)) == 0 else { return false }
                cursor += tile.size
            }
            return cursor == range.upperBound
        }
        return decoded ? result : nil
    }

    private static func applyGainLimits(to gain: inout [UInt8], level: Level, bytes: UnsafeRawBufferPointer) -> Bool {
        let limitsSize = integer(bytes, at: level.offset + 16)
        if limitsSize == 0 { return true }
        let directoryOffset = integer(bytes, at: level.offset + 12)
        let limitsOffset = integer(bytes, at: level.offset + 8)
        guard directoryOffset >= limitsOffset, limitsOffset >= 44,
              directoryOffset - limitsOffset <= limitsSize,
              limitsSize <= level.end - level.offset - limitsOffset else { return false }
        var directory = level.offset + directoryOffset
        var cursor = level.offset + limitsOffset
        let endOfDirectory = cursor + limitsSize
        let lastLimit = directory
        for row in 0..<(level.height / 8) {
            guard let length = variableInteger(bytes, cursor: &directory, end: endOfDirectory),
                  length <= lastLimit - cursor else { return false }
            let end = cursor + length
            var column = 0
            while cursor < end {
                guard column < level.width / 8 else { return false }
                let flags = bytes[cursor]
                cursor += 1
                if flags == 0 {
                    guard let skipped = variableInteger(bytes, cursor: &cursor, end: end) else { return false }
                    column += skipped + 1
                    continue
                }
                let hasMinimum = flags & 0x0f != 0
                let hasMaximum = flags & 0xf0 != 0
                let extraBytes = (hasMinimum ? 1 : 0) + (hasMaximum ? 1 : 0)
                guard extraBytes <= end - cursor else { return false }
                let minimum = hasMinimum ? bytes[cursor] : 0
                cursor += hasMinimum ? 1 : 0
                let maximum = hasMaximum ? bytes[cursor] : 255
                cursor += hasMaximum ? 1 : 0
                for quadrant in 0..<4 {
                    let lower = flags & (1 << quadrant) != 0 ? minimum : 0
                    let upper = flags & (16 << quadrant) != 0 ? maximum : 255
                    let x = column * 8 + (quadrant % 2) * 4
                    let y = row * 8 + (quadrant / 2) * 4
                    for dy in 0..<4 {
                        for dx in 0..<4 {
                            let index = (y + dy) * level.width + x + dx
                            gain[index] = min(upper, max(lower, gain[index]))
                        }
                    }
                }
                column += 1
            }
            guard column <= level.width / 8 else { return false }
        }
        return directory == endOfDirectory && cursor == lastLimit
    }

    private static func integer(_ bytes: UnsafeRawBufferPointer, at offset: Int) -> Int {
        Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
    }

    private static func word(_ bytes: UnsafeRawBufferPointer, at offset: Int) -> UInt16 {
        UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
    }

    private static func variableInteger(_ bytes: UnsafeRawBufferPointer, cursor: inout Int, end: Int) -> Int? {
        var value = 0
        for _ in 0..<5 {
            guard cursor < end else { return nil }
            let byte = bytes[cursor]
            cursor += 1
            value = (value << 7) | Int(byte & 0x7f)
            if byte & 0x80 == 0 { return value }
        }
        return nil
    }
}
