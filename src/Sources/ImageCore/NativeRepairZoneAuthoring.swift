/// Explicit mode-102 Heal stroke followed by the geometry part of CoverUpdate.
/// Color-dependent gain fitting stays in the renderer; this layer writes
/// only the arrow ownership map measured on the two Gray8 buffers.
enum NativeRepairZoneAuthoring {
    typealias Zone = NativeRepairStoredZone
    typealias Cell = Zone.Cell
    typealias Failure = NativeMaskArchive.RasterError

    struct Result {
        let zone: Zone
        let keptOrdinals: [Int]
    }

    static func paint(drawing: NativeMaskArchive.Raster, previous: Zone?, replay: NativeCoverBrushDab.ZoneReplay,
                      arrowCount: Int, selected: Int) throws -> Result {
        let width = drawing.width, height = drawing.height
        guard replay.width == width, replay.height == height,
              (0..<arrowCount).contains(selected), arrowCount <= 0xffff - Zone.idBase,
              (previous?.width ?? width) == width, (previous?.height ?? height) == height else {
            throw Failure.unsupportedRaster
        }
        let columns = (width + 3) / 4, rows = (height + 3) / 4
        let side = Zone.tileSide
        let tileColumns = (columns + side - 1) / side, tileRows = (rows + side - 1) / side
        var tiles = [Zone.Tile?](repeating: nil, count: tileColumns * tileRows)
        let touched = Set(replay.tiles.keys.map { ($0.y / (side * 4)) * tileColumns + $0.x / (side * 4) })
        let target = UInt16(Zone.idBase + selected)
        let first = Cell(ids: .init(0, UInt16(Zone.idBase), 0, 0), first: Cell.full, second: .zero)

        for i in tiles.indices {
            let prior = previous?.tiles[i]
            if previous != nil && prior == nil && !touched.contains(i) { continue }
            let left = (i % tileColumns) * side, top = (i / tileColumns) * side
            let cols = min(side, columns - left), count = cols * min(side, rows - top)
            var cells = [Cell]()
            cells.reserveCapacity(count)
            var nonempty = false
            let readStroke = touched.contains(i)
            for j in 0..<count {
                let x = 4 * (left + j % cols), y = 4 * (top + j / cols)
                var committed = SIMD4<UInt16>.zero
                var stroke = SIMD4<UInt16>.zero
                for row in 0..<min(4, height - y) {
                    let offset = (y + row) * width + x
                    for column in 0..<min(4, width - x) {
                        let lane = (row / 2) * 2 + column / 2
                        committed[lane] += UInt16(drawing.pixels[offset + column])
                        if readStroke { stroke[lane] += UInt16(replay.pixel(x: x + column, y: y + row)) }
                    }
                }
                let cell: Cell
                if committed == .zero {
                    // CleanupArrows removes zones not under any drawing byte.
                    cell = .blank
                } else {
                    // CMaskCover::Update bootstraps the combined drawing to
                    // Vec 0 if the asset previously had no zone map.
                    let old = prior?.cells[j] ?? (previous == nil ? first : .blank)
                    guard old.ids[0] == 0 else { throw Failure.unsupportedRaster }
                    cell = stroke == .zero ? old : blend(old, into: target, amount: stroke, drawing: committed)
                }
                cells.append(cell)
                nonempty = nonempty || cell != .blank
            }
            if nonempty { tiles[i] = .init(columns: cols, cells: cells) }
        }

        let expanded = Zone(width: width, height: height, boxes: [], tiles: tiles)
        let boxes = expanded.computedBoxes(arrowCount: arrowCount)
        let kept = boxes.indices.filter { boxes[$0] != .zero }
        if kept.count != arrowCount {
            var remap = [UInt16](repeating: 0, count: arrowCount)
            for (i, previous) in kept.enumerated() { remap[previous] = UInt16(Zone.idBase + i) }
            tiles = tiles.map { tile in
                tile.map {
                    Zone.Tile(columns: $0.columns, cells: $0.cells.map { cell in
                        var ids = cell.ids
                        for i in 1...3 where ids[i] != 0 { ids[i] = remap[Int(ids[i]) - Zone.idBase] }
                        return .init(ids: ids, first: cell.first, second: cell.second)
                    })
                }
            }
        }
        return Result(zone: Zone(width: width, height: height, boxes: kept.map { boxes[$0] }, tiles: tiles),
                      keptOrdinals: kept)
    }

    static func blend(_ old: Cell, into target: UInt16, amount: SIMD4<UInt16>, drawing: SIMD4<UInt16>) -> Cell {
        // PaintZone's four quadrants use sums of 2x2 replay and post-dither
        // Gray8 bytes. Background IDs contribute no mass to the reduction.
        var ids = SIMD4(old.ids[1], old.ids[2], old.ids[3], target)
        let n = SIMD4<Float>(amount), m = SIMD4<Float>(drawing)
        var ratio = SIMD4<Float>.zero
        for i in 0..<4 { ratio[i] = n[i] / max(drawing[i] == 0 ? 1 : m[i], n[i]) }
        let keep = (1 - ratio) * m
        let reciprocal = Float(bitPattern: 0x3b808081)
        var masses = [
            keep * (SIMD4<Float>(old.first) * reciprocal),
            keep * (SIMD4<Float>(old.second) * reciprocal),
            keep * (SIMD4<Float>(old.third) * reciprocal),
            ratio * m
        ]
        for i in 0..<4 where Int(ids[i]) < Zone.idBase { masses[i] = .zero }
        // Equal ID layouts for all four lanes take the native fast reducer.
        for (from, candidates) in [(3, [2, 0, 1]), (2, [0, 1]), (1, [0])] {
            if let to = candidates.first(where: { ids[$0] == ids[from] }) {
                masses[to] += masses[from]
                masses[from] = .zero; ids[from] = 0
            }
        }
        func total(_ mass: SIMD4<Float>) -> Float { (mass[0] + mass[1]) + (mass[2] + mass[3]) }
        var drop = 0
        for i in 1..<4 where total(masses[i]) < total(masses[drop]) { drop = i }
        if drop != 3 { ids[drop] = ids[3]; masses[drop] = masses[3] }

        var a = Cell.full, b = SIMD4<UInt8>.zero, c = SIMD4<UInt8>.zero
        for lane in 0..<4 {
            let sum = (masses[0][lane] + masses[1][lane]) + masses[2][lane]
            let k: Float = sum > 0 ? 255 / sum : 0
            b[lane] = UInt8(masses[1][lane] * k)
            c[lane] = UInt8(masses[2][lane] * k)
            a[lane] = 255 - b[lane] - c[lane]
        }
        let out = SIMD4<UInt16>(0, a == .zero ? 0 : ids[0], b == .zero ? 0 : ids[1], c == .zero ? 0 : ids[2])
        return out == .zero ? .blank : .init(ids: out, first: a, second: b)
    }
}
