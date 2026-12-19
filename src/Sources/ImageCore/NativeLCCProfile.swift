import Foundation

/// CaptureOne LCC v6 stores the calibration tables as XCon aliases.
/// These files can carry camera serial numbers. Keep the metadata local.
package struct NativeLCCProfile {
    package let model: String
    package let bitmapHash: String
    package let color: LCCColorCast
    package let light: LCCLightModel
    package let dust: LCCDustMap?

    package init(data: Data) throws {
        guard data.count <= 16 * 1024 * 1024 else { throw LCCColorCast.Failure.invalidProfile }
        var reader = Reader(bytes: Array(data))
        let root = try reader.node()
        guard reader.offset == data.count, root.name == "XCon", root.payload == [0xbe,0xba,0xfe,0xca,0,2],
              try root.child("TYPE").payload == Array("CaptureOne LCC".utf8),
              try root.child("VER").payload == [6, 0] else { throw LCCColorCast.Failure.invalidProfile }
        let camera = try root.child("Camera")
        let name = try camera.child("Model").payload
        guard !name.isEmpty, name.count <= 512, let model = String(bytes: name, encoding: .utf8) else {
            throw LCCColorCast.Failure.invalidProfile
        }
        let rawNode = try root.child("RAW")
        let raw = rawNode.payload
        let hash = try rawNode.child("hash").payload
        guard raw.count == 16, hash.count == 16 else { throw LCCColorCast.Failure.invalidProfile }
        bitmapHash = hash.map { String(format: "%02X", $0) }.joined()
        func dimension(_ i: Int) -> Int {
            Int(raw[i]) | Int(raw[i + 1]) << 8 | Int(raw[i + 2]) << 16 | Int(raw[i + 3]) << 24
        }
        let width = dimension(0), height = dimension(4)
        let chroma = try root.child("Chroma")
        let header = try chroma.child("Hdr").words()
        let means = try chroma.child("RGBMean").words()
        func binary(_ table: Node) throws -> Node {
            let key = try table.child("REF").payload
            let records = root.children.filter { $0.name == "DAT" && $0.payload == key }
            guard !key.isEmpty, records.count == 1, table.children.count == 1 else {
                throw LCCColorCast.Failure.invalidProfile
            }
            return try records[0].child("BIN")
        }
        guard header.count == 6, means.count == 3, header[4] == 128, header[5] == 128,
              Int(header[0]) == width / 128 + 1, Int(header[1]) == height / 128 + 1,
              width <= 65536, height <= 65536 else { throw LCCColorCast.Failure.invalidProfile }
        let bin = try binary(chroma.child("RBTable"))
        guard bin.payload.count == 4 * Int(header[0]) * Int(header[1]),
              let color = LCCColorCast(width: width, height: height, means: SIMD3(means[0], means[1], means[2]),
                                       gains: try bin.words()) else { throw LCCColorCast.Failure.invalidProfile }
        // The serialized grid uses full sensor coordinates. The renderer
        // samples the active crop. Reject an unverified origin convention.
        let left = model == "Canon EOS R" ? 156 : 0
        let top = model == "Canon EOS R" ? 58 : 0
        guard Int(header[2]) == left + color.originX, Int(header[3]) == top + color.originY else {
            throw LCCColorCast.Failure.invalidProfile
        }
        let falloff = try root.child("LightFalloff")
        let info = try falloff.child("Hdr").words()
        guard info.count == 8, info[0] == 16, info[5] == info[6], info[7] == 1,
              info[1] <= 64, info[2] <= 64 else { throw LCCColorCast.Failure.invalidProfile }
        let values = try binary(falloff.child("Model"))
        guard values.payload.count == 6 * Int(info[1]) * Int(info[2]) else {
            throw LCCColorCast.Failure.invalidProfile
        }
        light = try LCCLightModel(width: width, height: height, step: Int(info[5]), words: values.words())
        guard Int(info[1]) == light.columns, Int(info[2]) == light.rows,
              Int(info[3]) == light.left, Int(info[4]) == light.top else {
            throw LCCColorCast.Failure.invalidProfile
        }
        if root.children.contains(where: { $0.name == "SpotRemoval" }) {
            let spots = try root.child("SpotRemoval")
            let hdr = try spots.child("Hdr").words()
            let list = try binary(spots.child("SpotList"))
            let raster = try binary(spots.child("SpotData"))
            guard hdr.count == 6, hdr[0] == 1, hdr[1] == 0,
                  list.payload.count == 16 * (Int(hdr[2]) + (Int(hdr[3]) << 16)),
                  raster.payload.count == Int(hdr[4]) + (Int(hdr[5]) << 16)
            else { throw LCCColorCast.Failure.invalidProfile }
            dust = try LCCDustMap(width: width, height: height, records: list.words(), codes: raster.payload)
        } else {
            dust = nil
        }
        self.model = model
        self.color = color
    }

    private struct Node {
        let name: String
        let payload: [UInt8]
        let children: [Node]

        func child(_ name: String) throws -> Node {
            let matching = children.filter { $0.name == name }
            guard matching.count == 1 else { throw LCCColorCast.Failure.invalidProfile }
            return matching[0]
        }

        func words() throws -> [UInt16] {
            guard payload.count.isMultiple(of: 2) else { throw LCCColorCast.Failure.invalidProfile }
            return stride(from: 0, to: payload.count, by: 2).map {
                UInt16(payload[$0]) | UInt16(payload[$0 + 1]) << 8
            }
        }
    }

    // Unlike mask packs, a node with bit zero set has no inline length.
    // Parse the tree first, then resolve the RBTable and Model aliases.
    private struct Reader {
        let bytes: [UInt8]
        var offset = 0
        var nodes = 0

        mutating func byte() throws -> UInt8 {
            guard offset < bytes.count else { throw LCCColorCast.Failure.invalidProfile }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func number() throws -> Int {
            let initial = try byte()
            guard initial < 128 else { throw LCCColorCast.Failure.invalidProfile }
            if initial < 64 { return Int(initial) }
            var value = Int(initial & 63)
            for _ in 1..<5 {
                let digit = try byte()
                guard digit < 128 else { throw LCCColorCast.Failure.invalidProfile }
                value = value * 64 + Int(digit & 63)
                if digit & 64 != 0 { return value }
            }
            throw LCCColorCast.Failure.invalidProfile
        }

        mutating func take(_ n: Int) throws -> [UInt8] {
            guard n <= bytes.count - offset else { throw LCCColorCast.Failure.invalidProfile }
            defer { offset += n }
            return Array(bytes[offset..<(offset + n)])
        }

        mutating func padding() {
            while offset < bytes.count && bytes[offset] == 0xff { offset += 1 }
        }

        mutating func node(depth: Int = 0) throws -> Node {
            guard depth < 12, nodes < 512 else { throw LCCColorCast.Failure.invalidProfile }
            nodes += 1
            let start = offset
            let length = try number()
            guard (1...128).contains(length), let name = String(bytes: try take(length), encoding: .ascii)
            else { throw LCCColorCast.Failure.invalidProfile }
            let flags = try byte()
            _ = try byte() // alignment
            padding()
            let payload = flags & 1 == 0 ? try take(number()) : []
            var children: [Node] = []
            while true {
                padding()
                guard offset < bytes.count else { throw LCCColorCast.Failure.invalidProfile }
                if bytes[offset] == 0xfe { break }
                children.append(try node(depth: depth + 1))
            }
            offset += 1
            let span = offset - start
            guard try number() == span else { throw LCCColorCast.Failure.invalidProfile }
            return Node(name: name, payload: payload, children: children)
        }
    }
}
