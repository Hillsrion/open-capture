import Foundation

/// Native tile compression. The save's candidate selection (0x1250730) runs
/// the method-1 RLE (CompressTile 0x12699cc) only when the level word sits in
/// 25...49; the drawing save passes 60, so RLE is skipped, its standing size
/// defaults to the raw 4096 pixels, and the method-2 Delta candidate
/// (Compress64x64Delta 0x126aeb0) runs with the limit 3*4096/4 = 3072 -
/// Delta wins by beating three quarters of the standing candidate, and the
/// raw method-0 block is the fallback.
enum NativeMaskTileEncoder {
    static func encode(_ pixels: [UInt8], level: Int = 60) throws -> Data {
        guard pixels.count == 4096 else { throw NativeMaskArchive.RasterError.malformedRaster }
        if (25...49).contains(level) {
            let rle = try rle(pixels)
            return rle.count < 4097 ? rle : Data([0] + pixels)
        }
        guard level >= 50 else { return Data([0] + pixels) }
        if let delta = delta(pixels, level: level), delta.count <= 3 * 4096 / 4 { return delta }
        return Data([0] + pixels)
    }

    /// CompressTile 0x12699cc: seed, <=64-byte literal runs, and >=3 repeats
    /// of the PREVIOUS pixel.
    private static func rle(_ pixels: [UInt8]) throws -> Data {
        var output = Data([1, pixels[0]])
        var position = 1, literalStart = 1, literalCount = 0
        func flush() {
            guard literalCount > 0 else { return }
            output.append(UInt8(literalCount - 1))
            output.append(contentsOf: pixels[literalStart..<(literalStart + literalCount)])
            literalCount = 0
        }
        while position < pixels.count {
            var repeats = 0
            while repeats < 64, position + repeats < pixels.count,
                  pixels[position + repeats] == pixels[position - 1] { repeats += 1 }
            if repeats >= 3 {
                flush()
                output.append(UInt8(63 + repeats))
                position += repeats
                literalStart = position
            } else {
                if literalCount == 0 { literalStart = position }
                literalCount += 1
                position += 1
                if literalCount == 64 { flush(); literalStart = position }
            }
        }
        flush()
        return output
    }

    // MARK: - Method 2: Compress64x64Delta 0x126aeb0

    /// Encoder tables at 0x1aeb330/2f0/230/270/2b0 (file offset == vmaddr).
    /// value->category for the signed distance, the FindRunSequence cost model,
    /// the per-category short-command pool limits and code bases.
    private static let valueCategory: [Int] = {
        var table = [0, 1, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 4, 4, 4, 4]
        table += Array(repeating: 5, count: 16)
        return table
    }()
    private static let costBase = [0, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    private static let costStride = [0, 1, 2, 3, 4, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 8]
    private static let poolLimit = [64, 16, 16, 16, 16, 16, 16, 16, 8, 8, 8, 8, 8, 8, 8, 8]
    private static let commandBase: [UInt8] = [0, 0x40, 0x50, 0x60, 0x70, 0x80, 0x90, 0xa0,
                                               0xb0, 0xb8, 0xc0, 0xc8, 0xd0, 0xd8, 0xe0, 0xe8]
    private static let bigCost = 99_999
    /// The decoder's traversal order (the unrolled loop at 0x126b04c).
    private static let traversal = [0, 1, 65, 64, 128, 192, 193, 129, 130, 194, 195, 131, 67, 66, 2, 3]

    private static func delta(_ pixels: [UInt8], level: Int) -> Data? {
        // 1. Compress64x64Diff_REF 0x1269ce8: the vertical diff FIRST
        //    (backward, each row minus the still-raw row above), then the
        //    row-0 horizontal diff.
        var diff = pixels
        for index in stride(from: 4095, to: 63, by: -1) { diff[index] = diff[index] &- diff[index - 64] }
        for x in stride(from: 63, to: 0, by: -1) { diff[x] = diff[x] &- diff[x - 1] }
        // 2. The 4x4 traversal; byte 0 keeps the seed (the raw first pixel).
        var stream = [UInt8](repeating: 0, count: 4096)
        for by in 0..<16 {
            for bx in 0..<16 {
                for k in 0..<16 {
                    stream[(by * 16 + bx) * 16 + k] = diff[by * 256 + bx * 4 + traversal[k]]
                }
            }
        }
        // 3. FindRunSequence 0x126abc0 segments stream[1...]; the backward
        //    chain yields the runs.
        let runs = findRuns(Array(stream.dropFirst()), level: level)
        // 4. Commands and pools. A run's pool keeps `length + 1` entries:
        //    entry 0 is the baseline `-runMin` and entry i decodes
        //    `value_i - runMin` (mod 256, runMin = min(0, the run's values) -
        //    the scan's phantom 0 anchors the baseline). The pools are laid
        //    out per category (the decoder's prefix law): one = flags + cat1 +
        //    cat3.lsb + cat5.lsb; two = cat2 + cat3[1:3]; four = cat4 +
        //    cat5[2:6].
        var commands = [UInt8]()
        var literals = [UInt8]()
        var pool1 = [UInt8](), pool2 = [UInt8](), pool3 = [UInt8](), pool4 = [UInt8](), pool5 = [UInt8]()
        var cursor = 1
        for run in runs {
            let length = run.length, category = run.category
            if category == 15 {
                literals.append(contentsOf: stream[cursor..<(cursor + length)])
            } else if category != 0 {
                var runMin = 0
                for i in 0..<length { runMin = min(runMin, Int(Int8(bitPattern: stream[cursor + i]))) }
                let mask = UInt8((1 << min(category, 8)) - 1)
                let baseline = UInt8(truncatingIfNeeded: -runMin) & mask
                var entries = [UInt8](repeating: 0, count: length + 1)
                entries[0] = baseline
                for i in 0..<length { entries[i + 1] = stream[cursor + i] &- UInt8(bitPattern: Int8(runMin)) & mask }
                switch category {
                case 1: pool1.append(contentsOf: entries)
                case 2: pool2.append(contentsOf: entries)
                case 3: pool3.append(contentsOf: entries)
                case 4: pool4.append(contentsOf: entries)
                case 5: pool5.append(contentsOf: entries)
                default: return nil
                }
            }
            // 5. The command code: short form within the pool limit, long
            //    form `240 | category` then the length, one byte or two when
            //    bit 7 is set.
            if length <= poolLimit[category] {
                commands.append(commandBase[category] &+ UInt8(length - 1))
            } else {
                commands.append(UInt8(240 | category))
                let n = length - 1
                if n <= 127 {
                    commands.append(UInt8(n))
                } else {
                    commands.append(UInt8(0x80 | ((n >> 8) & 0x3f)))
                    commands.append(UInt8(n & 0xff))
                }
            }
            cursor += length
        }
        var one: [UInt8] = [0, 1, 0, 0]  // no transpose, the 4x4 traversal on, two reserved
        one.append(contentsOf: pool1)
        one.append(contentsOf: pool3.map { $0 & 1 })
        one.append(contentsOf: pool5.map { $0 & 1 })
        var two = pool2
        two.append(contentsOf: pool3.map { ($0 >> 1) & 3 })
        var four = pool4
        four.append(contentsOf: pool5.map { ($0 >> 1) & 15 })
        // 6. PackBits 0x126a894: the same 16-lane/4-lane/1-byte phases as the
        //    decoder's UnpackBits, plane-major within each group.
        var output = Data([2, stream[0]])
        output.append(contentsOf: commands)
        output.append(contentsOf: pack(one, bits: 1))
        output.append(contentsOf: pack(two, bits: 2))
        output.append(contentsOf: pack(four, bits: 4))
        output.append(contentsOf: literals)
        return output
    }

    /// CompressDeltaFindRunSequence 0x126abc0. The register w12 starts as
    /// 99999 and is CLOBBERED by each scan-win to the counts value at the
    /// winning candidate's start (the accumulated DP cost). The scan's
    /// min/max initialize to a phantom 0; the scan fires every `period`
    /// values and compares candidates against the continuation cost minus
    /// the `bonus`. Verified byte-exact against the live slot arrays.
    private static func findRuns(_ values: [UInt8], level: Int) -> [(length: Int, category: Int)] {
        let n = values.count
        let lookback = level > 99 ? 24 : 16
        let bonus = level > 99 ? 7 : 6
        let period = level > 99 ? 1 : (level > 79 ? 2 : 4)
        let maxRun = n - lookback
        var lengths = [Int](repeating: 0, count: n + 1)
        var categories = [Int](repeating: 0, count: n + 1)
        var counts = [Int](repeating: 0, count: 32)
        var category = 15, runLength = 0, baseline = 0, runMax = 0, accumulated = bigCost
        var marker = 0
        for p in 0..<n {
            let v = Int(Int8(bitPattern: values[p]))
            var newCategory = category
            if v - baseline < 0 {
                // The drop path: the category follows the max's distance and
                // the recorded baseline becomes the value.
                let drop = runMax - v
                newCategory = drop < 32 ? valueCategory[drop] : 15
                baseline = v
            } else if runMax < v {
                // The rise path moves the max; a stall keeps the category and
                // the baseline.
                let rise = v - baseline
                newCategory = rise > 31 ? 15 : valueCategory[rise]
                runMax = v
            }
            category = newCategory
            // The run counter saturates at the maximum single run
            // (4095 - lookback); the next value starts a fresh run.
            var newLength = runLength >= maxRun ? 1 : runLength + 1
            var cost = (costBase[category] + newLength) * costStride[category] + accumulated
            cost += runLength < poolLimit[category] ? 8 : 16
            cost += runLength > 127 ? 8 : 0
            if p >= marker {
                marker = p + period
                let threshold = cost - bonus
                var best = threshold
                var bestStart = -1, bestLength = 0, bestCategory = 0, bestMax = 0, bestMin = 0
                var smin = 0, smax = 0  // the phantom 0
                for j in 0...min(lookback, p) {
                    let start = p - j
                    let sv = Int(Int8(bitPattern: values[start]))
                    smin = min(smin, sv)
                    smax = max(smax, sv)
                    let range = smax - smin
                    let candidateCategory = range > 31 ? 15 : valueCategory[range]
                    var candidate = counts[start & 31] + (j + costBase[candidateCategory]) * costStride[candidateCategory]
                    candidate += costStride[candidateCategory]
                    candidate += j < poolLimit[candidateCategory] ? 8 : 16
                    if candidate < best {
                        best = candidate
                        bestStart = start
                        bestLength = j + 1
                        bestCategory = candidateCategory
                        bestMax = smax
                        bestMin = smin
                    }
                }
                if bestStart >= 0 {
                    cost = best
                    newLength = bestLength
                    category = bestCategory
                    runMax = bestMax
                    baseline = bestMin
                    accumulated = counts[bestStart & 31]
                }
            }
            lengths[p + 1] = newLength
            categories[p + 1] = category
            counts[(p + 1) & 31] = cost
            runLength = newLength
        }
        var runs: [(length: Int, category: Int)] = []
        var end = n
        while end > 0 {
            let length = lengths[end]
            guard length > 0, length <= end else { return [] }
            runs.append((length, categories[end]))
            end -= length
        }
        return runs.reversed()
    }

    /// PackBits_REF 0x126a894: packs bit planes across 16 lanes, then 4, then
    /// single bytes; within each group the values are plane-major, lane-minor
    /// and trailing slots pad with zero.
    private static func pack(_ values: [UInt8], bits: Int) -> [UInt8] {
        let planes = 8 / bits
        let mask = UInt8((1 << bits) - 1)
        var output = [UInt8]()
        var position = 0
        for lanes in [16, 4, 1] {
            while values.count - position >= lanes * planes || (lanes == 1 && position < values.count) {
                for j in 0..<lanes {
                    var byte = UInt8(0)
                    for plane in 0..<planes {
                        let index = position + plane * lanes + j
                        let value = index < values.count ? values[index] : 0
                        byte |= (value & mask) << (plane * bits)
                    }
                    output.append(byte)
                }
                position += lanes * planes
            }
        }
        return output
    }
}
