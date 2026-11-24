/// Zoned CDrawBuf::CoverArrowsDelete / CZoneMap::RemoveZone, as opposed to
/// metadata-only deletion on a Cover which has never had a zone map.
enum NativeRepairZoneRemoval {
    typealias Zone = NativeRepairStoredZone

    static func remove(_ ordinal: Int, from map: Zone, drawing: NativeMaskArchive.Raster)
        -> (zone: Zone?, drawing: NativeMaskArchive.Raster) {
        let box = map.boxes[ordinal], last = map.boxes.count - 1
        var pixels = drawing.pixels
        // Subtract the removed arrow's ORIGINAL upsampled contribution.
        // The zero halo at the old box edge intentionally leaves residue,
        // even when this is the final arrow.
        for y in Int(box[2])..<min(drawing.height, Int(box[3])) {
            for x in Int(box[0])..<min(drawing.width, Int(box[1])) {
                let index = y * drawing.width + x
                let old = Int(pixels[index])
                if old == 0 { continue }
                let deleted = Int(map.analysisWeight(ordinal: ordinal, x: x, y: y))
                pixels[index] = UInt8(old - ((257 * old * deleted + 0x8080) >> 16))
            }
        }
        let residue = NativeMaskArchive.Raster(width: drawing.width, height: drawing.height, pixels: pixels)
        guard last > 0 else { return (nil, residue) }

        var boxes = map.boxes
        let lastBox = boxes.removeLast()
        if ordinal < boxes.count { boxes[ordinal] = lastBox }
        let removed = UInt16(Zone.idBase + ordinal), tail = UInt16(Zone.idBase + last)
        let tiles = map.tiles.map { tile in
            tile.map {
                Zone.Tile(columns: $0.columns, cells: $0.cells.map { removing(removed, replacing: tail, from: $0) })
            }
        }
        return (Zone(width: map.width, height: map.height, boxes: boxes, tiles: tiles), residue)
    }

    private static func removing(_ id: UInt16, replacing tail: UInt16, from cell: Zone.Cell) -> Zone.Cell {
        var ids = cell.ids
        var a = cell.first, b = cell.second
        if ids[1] == id || ids[2] == id || ids[3] == id {
            // C moves into a vacated explicit slot, rather than shifting
            // slots. Then normalize the two remaining explicit weights.
            if ids[1] == id {
                a = cell.third; ids[1] = ids[3]; ids[3] = 0
            }
            if ids[2] == id {
                b = Zone.Cell.full &- a &- b; ids[2] = ids[3]; ids[3] = 0
            }
            if ids[3] == id { ids[3] = 0 }
            for lane in 0..<4 {
                let sum = Int(a[lane]) + Int(b[lane])
                if sum != 0 {
                    b[lane] = UInt8((255 / Float(sum)) * Float(b[lane]))
                    a[lane] = 255 - b[lane]
                }
            }
        }
        // The last Vec and its box move into the vacated ordinal. Its
        // cell ID follows it; intermediate Vecs are not shifted.
        if id != tail {
            for slot in 1...3 where ids[slot] == tail { ids[slot] = id }
        }
        return ids == .zero ? .blank : .init(ids: ids, first: a, second: b)
    }
}
