import Foundation

/// Saved CZoneMap: one cell covers four by four RAW pixels, with four
/// half-resolution samples per weighted contributor.
struct NativeRepairStoredZone {
    static let idBase = 10_000
    static let tileSide = 64
    static let maximumTileBytes = 1 + tileSide * tileSide * 17

    struct Cell: Equatable {
        static let full = SIMD4<UInt8>(repeating: 255)
        static let blank = Self(ids: .zero, first: .zero, second: .zero)

        // Native slot 0 is an auxiliary identifier, not a fourth weight.
        // Slots 1...3 keep their original order for composition.
        let ids: SIMD4<UInt16>
        let first, second: SIMD4<UInt8>
        var third: SIMD4<UInt8> { Self.full &- first &- second }

        func weights(for id: UInt16) -> SIMD4<UInt8> {
            var weights = SIMD4<UInt8>.zero
            if ids[1] == id { weights = weights &+ first }
            if ids[2] == id { weights = weights &+ second }
            if ids[3] == id { weights = weights &+ third }
            return weights
        }
    }

    struct Tile: Equatable {
        let columns: Int
        let cells: [Cell]
    }

    let width, height: Int
    let boxes: [SIMD4<Int32>]
    let tiles: [Tile?]
    var columns: Int { (width + 3) / 4 }
    var rows: Int { (height + 3) / 4 }
    var tileColumns: Int { (columns + Self.tileSide - 1) / Self.tileSide }

    func cell(x: Int, y: Int) -> Cell {
        let side = Self.tileSide
        guard (0..<columns).contains(x), (0..<rows).contains(y),
              let tile = tiles[(y / side) * tileColumns + x / side] else { return .blank }
        return tile.cells[(y % side) * tile.columns + x % side]
    }

    func analysisWeight(ordinal: Int, x: Int, y: Int) -> UInt8 {
        let box = boxes[ordinal], id = UInt16(Self.idBase + ordinal)
        guard x >= box[0], x < box[1], y >= box[2], y < box[3] else { return 0 }
        func sample(_ x: Int, _ y: Int) -> UInt8 {
            // GetZoneMask resizes its cropped half-grid with a zero halo.
            guard x >= Int(box[0]) / 2, x < Int(box[1]) / 2,
                  y >= Int(box[2]) / 2, y < Int(box[3]) / 2 else { return 0 }
            return cell(x: x / 2, y: y / 2).weights(for: id)[(y & 1) * 2 + (x & 1)]
        }
        let (left, top, fx, fy) = Self.halfGrid(x, y)
        let upper = (4 - fx) * Int(sample(left, top)) + fx * Int(sample(left + 1, top))
        let lower = (4 - fx) * Int(sample(left, top + 1)) + fx * Int(sample(left + 1, top + 1))
        return UInt8(((4 - fy) * upper + fy * lower + 8) / 16)
    }

    func renderWeight(id: UInt16, x: Int, y: Int) -> Float {
        func sample(_ u: Int, _ v: Int) -> Float {
            // ApplyZoneMap clamps the block, not its half-grid quadrant.
            let col = min(max(u >> 1, 0), columns - 1), row = min(max(v >> 1, 0), rows - 1)
            return Float(cell(x: col, y: row).weights(for: id)[(v & 1) * 2 + (u & 1)])
        }
        let (left, top, fx, fy) = Self.halfGrid(x, y)
        let a = Float(fx) / 4, b = Float(fy) / 4
        let upper = (1 - a) * sample(left, top) + a * sample(left + 1, top)
        let lower = (1 - a) * sample(left, top + 1) + a * sample(left + 1, top + 1)
        return (1 - b) * upper + b * lower
    }

    func hasFullNeighborhood(id: UInt16, x: Int, y: Int) -> Bool {
        for j in max(0, y - 1)...min(rows - 1, y + 1) {
            for i in max(0, x - 1)...min(columns - 1, x + 1) {
                let neighbor = cell(x: i, y: j)
                if neighbor.ids[1] != id || neighbor.first != Cell.full { return false }
            }
        }
        return true
    }

    private static func halfGrid(_ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
        // u = x / 2 - 0.25, v = y / 2 - 0.25.
        (x / 2 - (x.isMultiple(of: 2) ? 1 : 0), y / 2 - (y.isMultiple(of: 2) ? 1 : 0),
         x.isMultiple(of: 2) ? 3 : 1, y.isMultiple(of: 2) ? 3 : 1)
    }

    /// Only the original background/full-weight single-ID kernel is used
    /// here. A weighted single-Vec archive is not a simple drawing mask.
    var simpleZone: NativeRepairSimpleZone? {
        guard boxes.count == 1 else { return nil }
        let id = UInt16(Self.idBase)
        var active = [Bool](repeating: false, count: columns * rows)
        for (i, tile) in tiles.enumerated() {
            guard let tile else { continue }
            let left = (i % tileColumns) * Self.tileSide, top = (i / tileColumns) * Self.tileSide
            for (j, cell) in tile.cells.enumerated() {
                let weights = cell.weights(for: id)
                guard cell.ids[0] == 0, weights == .zero || weights == Cell.full else { return nil }
                if weights != .zero {
                    active[(top + j / tile.columns) * columns + left + j % tile.columns] = true
                }
            }
        }
        return NativeRepairSimpleZone(width: width, height: height, active: active)
    }

    /// Mirrors CalculateZoneBoundingBoxes: whole 4x4 cells and a zero box
    /// for a Vec with no weighted cells. Rounding only clips at render time.
    func matchesStoredBoxes() -> Bool {
        computedBoxes(arrowCount: boxes.count) == boxes
    }

    func computedBoxes(arrowCount: Int) -> [SIMD4<Int32>] {
        var occupied = [SIMD4<Int32>](repeating: .zero, count: arrowCount)
        for (i, tile) in tiles.enumerated() {
            guard let tile else { continue }
            let left = (i % tileColumns) * Self.tileSide, top = (i / tileColumns) * Self.tileSide
            for (j, cell) in tile.cells.enumerated() where cell != .blank {
                let x = Int32(4 * (left + j % tile.columns)), y = Int32(4 * (top + j / tile.columns))
                for slot in 1...3 where cell.ids[slot] != 0 {
                    let index = Int(cell.ids[slot]) - Self.idBase
                    var box = occupied[index]
                    if box == .zero { box = .init(x, x + 4, y, y + 4) }
                    else {
                        box = .init(min(x, box[0]), max(x + 4, box[1]), min(y, box[2]), max(y + 4, box[3]))
                    }
                    occupied[index] = box
                }
            }
        }
        return occupied
    }

    /// CPackedZoneBlock::unpack, 0x12995c4. IDs persist across rows and
    /// blank cells, but never across tiles. Do not use the native reader's
    /// zero-padded tail behavior on a truncated payload.
    static func decodeTile(_ data: Data, columns: Int, rows: Int, arrows: Int) throws -> Tile {
        var bytes = NativeZoneBytes(data)
        guard try bytes.byte() == 0 else { throw NativeMaskArchive.RasterError.unsupportedRaster }
        var current = SIMD4<UInt16>.zero
        var cells = [Cell]()
        cells.reserveCapacity(columns * rows)
        for _ in 0..<(columns * rows) {
            let tag = try bytes.byte()
            if tag == 0 {
                cells.append(.blank)
                continue
            }
            current[0] = tag & 0x80 != 0 ? try bytes.littleEndianID() : 0
            if tag & 0x40 != 0 { current[1] = try bytes.littleEndianID() }
            if tag & 0x20 != 0 { current[2] = try bytes.littleEndianID() }
            if tag & 0x10 != 0 { current[3] = try bytes.littleEndianID() }
            let first: SIMD4<UInt8>
            switch tag & 0x0c {
            case 4: first = try bytes.quad()
            case 8: first = Cell.full
            default: first = .zero
            }
            let second: SIMD4<UInt8>
            switch tag & 3 {
            case 1: second = try bytes.quad()
            case 2: second = Cell.full &- first
            default: second = .zero
            }
            for i in 0..<4 where Int(first[i]) + Int(second[i]) > 255 {
                throw NativeMaskArchive.RasterError.malformedRaster
            }
            var ids = current
            if first == .zero { ids[1] = 0 }
            if second == .zero { ids[2] = 0 }
            if first &+ second == Cell.full { ids[3] = 0 }
            for i in 1...3 where ids[i] != 0 {
                guard (idBase..<(idBase + arrows)).contains(Int(ids[i])) else {
                    throw NativeMaskArchive.RasterError.unsupportedRaster
                }
            }
            cells.append(Cell(ids: ids, first: first, second: second))
        }
        guard bytes.isConsumed else { throw NativeMaskArchive.RasterError.malformedRaster }
        return Tile(columns: columns, cells: cells)
    }

    /// CPackedZoneBlock::pack (0x1299014..0x129923c). Slot order is
    /// significant. ID caches persist across blank cells and row boundaries.
    static func encodeTile(_ tile: Tile) -> Data? {
        var bytes = Data([0])
        bytes.reserveCapacity(1 + tile.cells.count)
        var previous = SIMD4<UInt16>.zero
        var hasContent = false
        for cell in tile.cells {
            let ids = cell.ids
            var a = cell.first, b = cell.second
            let cIsForeground = ids[3] != 0 && cell.third != .zero
            if ids[0] == 0 && (ids[1] == 0 || a == .zero) && (ids[2] == 0 || b == .zero) && !cIsForeground {
                bytes.append(0)
                continue
            }
            if !cIsForeground {
                if ids[1] == 0 { a = .zero }
                if ids[2] == 0 { b = .zero }
            }
            let aMode: UInt8 = a == .zero ? 0 : (a == Cell.full ? 8 : 4)
            let bMode: UInt8 = b == .zero ? 0 : (b == Cell.full &- a ? 2 : 1)
            var tag = aMode | bMode
            if ids[0] != 0 { tag |= 0x80 }
            if a != .zero && ids[1] != previous[1] { tag |= 0x40 }
            if b != .zero && ids[2] != previous[2] { tag |= 0x20 }
            if a &+ b != Cell.full && ids[3] != previous[3] { tag |= 0x10 }
            hasContent = hasContent || tag != 0
            bytes.append(tag)
            for i in 0..<4 where tag & (0x80 >> i) != 0 {
                bytes.append(UInt8(truncatingIfNeeded: ids[i]))
                bytes.append(UInt8(ids[i] >> 8))
                previous[i] = ids[i]
            }
            if aMode == 4 { for i in 0..<4 { bytes.append(a[i]) } }
            if bMode == 1 { for i in 0..<4 { bytes.append(b[i]) } }
        }
        return hasContent ? bytes : nil
    }
}

struct NativeZoneBytes {
    private let bytes: Data
    private var position: Int
    var isConsumed: Bool { position == bytes.endIndex }

    init(_ bytes: Data) { self.bytes = bytes; position = bytes.startIndex }

    mutating func byte() throws -> UInt8 {
        guard !isConsumed else { throw NativeMaskArchive.RasterError.malformedRaster }
        defer { position += 1 }
        return bytes[position]
    }

    mutating func littleEndianID() throws -> UInt16 {
        UInt16(try byte()) | UInt16(try byte()) << 8
    }

    mutating func quad() throws -> SIMD4<UInt8> {
        try .init(byte(), byte(), byte(), byte())
    }
}
