import Foundation

/// Lossless UUID rebinding for the native little-endian, version-3 XCon mask pack.
/// Raster data, metadata, numeric indices, unknown chunks, and framing are opaque.
/// ImageCore IC_MaskSave64 0x11d8868 -> saveDrawBuf 0x126cdf8 -> writeDrawBufList
/// 0x126df9c. SetUserBlock 0x1257000 binds type-0 Info / type-1 Name separately.
/// TODO(original parity): selective per-variant extraction, distinct clones of shared
/// masks, native composite recompilation and matching SQL UUID rebinding. This whole-
/// archive fixed-width transformation alone is not the native import pipeline.
public struct NativeMaskArchive {
    public enum ArchiveError: Error, Equatable {
        case malformedContainer
        case unsupportedFormat
        case unsupportedReferences
        case invalidMaskTree
        case invalidMaskID
        case duplicateMaskID
        case invalidReplacementID
    }

    public struct Mask: Equatable {
        public let id: UUID
        public let index: UInt32
        public let submasks: [Mask]
    }

    public struct CloneResult {
        public let archive: NativeMaskArchive
        /// Includes both local-layer masks and compound submasks.
        public let idMap: [UUID: UUID]
    }

    public let masks: [Mask]
    private let root: Chunk

    public init(data: Data) throws {
        var reader = Reader(bytes: Array(data))
        let root = try reader.chunk(depth: 0)
        guard reader.offset == reader.bytes.count else {
            throw ArchiveError.malformedContainer
        }
        // xconWriteOpen(NULL, 8), HeadS_native, CDrawBufManager::saveDrawBuf.
        guard root.isNamed("XCon"), root.flags == 0xc0, root.alignment == 0x42,
              root.payload == Data([0xbe, 0xba, 0xfe, 0xca, 0, 2]),
              try root.onlyChild("TYPE").payload == Data("CaptureOne Mask".utf8),
              try root.onlyChild("VER").payload == Data([3, 0]) else {
            throw ArchiveError.unsupportedFormat
        }
        let info = try root.onlyChild("MaskInfo")
        let header = try info.onlyChild("Hdr")
        guard header.payload.count == 24 else { throw ArchiveError.invalidMaskTree }
        var ids = Set<UUID>()
        let masks = try info.children.filter { $0.isNamed("MaskIndex") }.map {
            try Self.mask(from: $0, ids: &ids)
        }
        guard try Self.uint32(header.payload.prefix(4)) == UInt32(masks.count) else {
            throw ArchiveError.invalidMaskTree
        }
        try Self.checkIndices(masks)
        self.root = root
        self.masks = masks
    }

    /// Reassembles parsed chunks without canonicalizing padding or unknown data.
    public func serialized() -> Data {
        var data = Data()
        root.append(to: &data)
        return data
    }

    /// Matches clone option 1's fresh UUID userdata; does not clear type-1 metadata.
    /// The caller must rebind SQL ZMASKUUID using the returned map, not MaskIndex.
    public func cloningMaskIDs(makeUUID: () -> UUID = { UUID() }) throws -> CloneResult {
        var copy = root
        var idMap: [UUID: UUID] = [:]
        var used = Set<UUID>()
        func collect(_ masks: [Mask]) {
            for mask in masks {
                used.insert(mask.id)
                collect(mask.submasks)
            }
        }
        collect(masks)
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        for index in copy.children[infoIndex].children.indices {
            if copy.children[infoIndex].children[index].isNamed("MaskIndex") {
                try Self.rebind(
                    &copy.children[infoIndex].children[index],
                    makeUUID: makeUUID, used: &used, idMap: &idMap
                )
            }
        }
        var data = Data()
        copy.append(to: &data)
        return CloneResult(archive: try NativeMaskArchive(data: data), idMap: idMap)
    }

    private static func mask(from chunk: Chunk, ids: inout Set<UUID>) throws -> Mask {
        let index = try uint32(chunk.payload)
        let userInfo = try chunk.onlyChild("UserInfo")
        let id = try maskID(userInfo.onlyChild("Info"))
        guard ids.insert(id).inserted else { throw ArchiveError.duplicateMaskID }
        let type = try uint32(chunk.onlyChild("MaskType").payload)
        let composites = chunk.children.filter { $0.isNamed("CompositeMask") }
        var submasks: [Mask] = []
        if type == 0xff {
            guard composites.count == 1 else { throw ArchiveError.invalidMaskTree }
            let composite = composites[0]
            submasks = try composite.children.filter { $0.isNamed("MaskIndex") }.map {
                try mask(from: $0, ids: &ids)
            }
            guard try uint32(composite.payload) == UInt32(submasks.count) else {
                throw ArchiveError.invalidMaskTree
            }
            try checkIndices(submasks)
        } else if !composites.isEmpty {
            throw ArchiveError.invalidMaskTree
        }
        return Mask(id: id, index: index, submasks: submasks)
    }

    private static func checkIndices(_ masks: [Mask]) throws {
        for (index, mask) in masks.enumerated() {
            guard mask.index == UInt32(index) else { throw ArchiveError.invalidMaskTree }
        }
    }

    private static func maskID(_ chunk: Chunk) throws -> UUID {
        guard chunk.children.isEmpty, chunk.payload.count == 36,
              let text = String(data: chunk.payload, encoding: .utf8),
              let id = UUID(uuidString: text), id.uuidString.lowercased() == text.lowercased() else {
            throw ArchiveError.invalidMaskID
        }
        return id
    }

    private static func rebind(
        _ chunk: inout Chunk, makeUUID: () -> UUID,
        used: inout Set<UUID>, idMap: inout [UUID: UUID]
    ) throws {
        let userIndex = try chunk.onlyChildIndex("UserInfo")
        let infoIndex = try chunk.children[userIndex].onlyChildIndex("Info")
        let oldID = try maskID(chunk.children[userIndex].children[infoIndex])
        let newID = makeUUID()
        guard used.insert(newID).inserted else { throw ArchiveError.invalidReplacementID }
        idMap[oldID] = newID
        // SetUserBlock(type: 0) -> CDrawBuf+0x200 -> UserInfo/Info, exactly 36 UTF-8 bytes.
        // Fixed width leaves every native length footer and alignment unchanged.
        chunk.children[userIndex].children[infoIndex].payload = Data(newID.uuidString.utf8)
        for index in chunk.children.indices where chunk.children[index].isNamed("CompositeMask") {
            for subIndex in chunk.children[index].children.indices {
                if chunk.children[index].children[subIndex].isNamed("MaskIndex") {
                    try rebind(
                        &chunk.children[index].children[subIndex],
                        makeUUID: makeUUID, used: &used, idMap: &idMap
                    )
                }
            }
        }
    }

    private static func uint32(_ data: Data) throws -> UInt32 {
        guard data.count == 4 else { throw ArchiveError.invalidMaskTree }
        return data.enumerated().reduce(0) { $0 | UInt32($1.element) << ($1.offset * 8) }
    }

    private struct Chunk {
        let identifier: Data
        let flags: UInt8
        let alignment: UInt8
        let prefix: Data
        var payload: Data
        var children: [Chunk]
        let suffix: Data
        var leadingPadding = Data()

        func isNamed(_ name: String) -> Bool { identifier == Data(name.utf8) }

        func onlyChildIndex(_ name: String) throws -> Int {
            let indices = children.indices.filter { children[$0].isNamed(name) }
            guard indices.count == 1 else { throw ArchiveError.invalidMaskTree }
            return indices[0]
        }

        func onlyChild(_ name: String) throws -> Chunk {
            children[try onlyChildIndex(name)]
        }

        func append(to data: inout Data) {
            data.append(leadingPadding)
            data.append(prefix)
            data.append(payload)
            for child in children { child.append(to: &data) }
            data.append(suffix)
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        mutating func byte() throws -> UInt8 {
            guard offset < bytes.count else { throw ArchiveError.malformedContainer }
            defer { offset += 1 }
            return bytes[offset]
        }

        // Native encodeNum/ReadNum: big-endian six-bit groups, 0x40 on first/last
        // multi-byte groups. 0xff is padding; 0xfe ends a chunk before its span.
        mutating func number() throws -> Int {
            let first = try byte()
            if first < 0x40 { return Int(first) }
            guard first < 0x80 else { throw ArchiveError.malformedContainer }
            var value = Int(first & 0x3f)
            for _ in 1..<10 {
                let next = try byte()
                guard next < 0x80, value <= (Int.max >> 6) else {
                    throw ArchiveError.malformedContainer
                }
                value = (value << 6) | Int(next & 0x3f)
                if next & 0x40 != 0 { return value }
            }
            throw ArchiveError.malformedContainer
        }

        mutating func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= bytes.count - offset else {
                throw ArchiveError.malformedContainer
            }
            defer { offset += count }
            return Data(bytes[offset..<(offset + count)])
        }

        mutating func padding() {
            while offset < bytes.count, bytes[offset] == 0xff { offset += 1 }
        }

        mutating func chunk(depth: Int) throws -> Chunk {
            guard depth < 128 else { throw ArchiveError.malformedContainer }
            let start = offset
            let nameLength = try number()
            guard nameLength > 0 else { throw ArchiveError.malformedContainer }
            let identifier = try take(nameLength)
            let flags = try byte()
            let alignment = try byte()
            // The proven native mask writer never emits XCon REF/DAT/BIN aliases.
            guard flags & 1 == 0 else { throw ArchiveError.unsupportedReferences }
            guard !(flags & 0xc0 == 0xc0 && ["REF", "DAT", "BIN"].contains {
                identifier == Data($0.utf8)
            }) else { throw ArchiveError.unsupportedReferences }
            padding()
            let payloadLength = try number()
            let prefix = Data(bytes[start..<offset])
            let payload = try take(payloadLength)
            var children: [Chunk] = []
            while true {
                let gapStart = offset
                padding()
                guard offset < bytes.count else { throw ArchiveError.malformedContainer }
                if bytes[offset] == 0xfe {
                    offset += 1
                    let span = offset - start
                    guard try number() == span else { throw ArchiveError.malformedContainer }
                    return Chunk(
                        identifier: identifier, flags: flags, alignment: alignment,
                        prefix: prefix, payload: payload, children: children,
                        suffix: Data(bytes[gapStart..<offset])
                    )
                }
                let gap = Data(bytes[gapStart..<offset])
                var child = try chunk(depth: depth + 1)
                child.leadingPadding = gap
                children.append(child)
            }
        }
    }
}
