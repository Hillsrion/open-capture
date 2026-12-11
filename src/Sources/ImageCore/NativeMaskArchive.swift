import Foundation

/// Structural cloning for the native little-endian, version-3 XCon mask pack.
/// Cloning preserves raster data, type-1 metadata and unknown chunks verbatim.
/// raster(for:) independently decodes Gray8 drawing and supported procedural masks.
/// ImageCore IC_MaskSave64 0x11d8868 -> saveDrawBuf 0x126cdf8 -> writeDrawBufList
/// 0x126df9c. SetUserBlock 0x1257000 binds type-0 Info / type-1 Name separately.
/// Real IC_MaskSave64 empty/filled and 128x128 patterned goldens and repeated clones
/// are reloaded by the optional original-engine oracle, including all pixels and UUIDs.
/// Measured BLOCKED(original parity): face masks ride the compiled SmartAnalysis
/// matting (GetFaceMaskRGB16's GrabCut pipeline over FaceDetectionFP16/faceMesh/
/// FaceMaskingModel), and composite recompilation needs IC_MaskCompositeBuild's
/// compiled blend; both stay unported until the engine is measurable. Structural
/// cloning preserves procedural parameters verbatim.
public struct NativeMaskArchive {
    public enum ArchiveError: Error, Equatable {
        case malformedContainer
        case unsupportedFormat
        case unsupportedReferences
        case invalidMaskTree
        case invalidMaskID
        case duplicateMaskID
        case invalidReplacementID
        case maskNotFound(UUID)
        case submaskSelectionUnsupported(UUID)
        case submaskIndexOutOfBounds(UUID, Int)
    }

    public struct Mask: Equatable {
        public let id: UUID
        public let index: UInt32
        public let submasks: [Mask]
    }

    public enum RasterError: Error, Equatable {
        case malformedRaster
        case unsupportedRaster
        case pixelLimitExceeded
        case unsupportedCompression(UInt8)
        case unsupportedDeltaCategory(Int)
    }

    public struct Raster: Equatable {
        public let width: Int
        public let height: Int
        /// Row-major Gray8 coverage; 0 is transparent, 255 is fully masked.
        public let pixels: [UInt8]

        public init(width: Int, height: Int, pixels: [UInt8]) {
            self.width = width
            self.height = height
            self.pixels = pixels
        }
    }

    public struct DrawingMask {
        public let id: UUID
        public let raster: Raster
        /// Native type-1 userdata is independent from type-0 UUID userdata.
        public let nameData: Data
        /// Rasterize's SetRect path classifies all 4096 bytes of partial storage
        /// blocks, including their zero padding. Empty-drawing Fill does not.
        public let zeroPadEdges: Bool
        public init(id: UUID, raster: Raster, nameData: Data = Data(), zeroPadEdges: Bool = false) {
            self.id = id
            self.raster = raster
            self.nameData = nameData
            self.zeroPadEdges = zeroPadEdges
        }
    }

    /// Native type-257 mask: editable range parameters AND a persisted Gray8
    /// cache. Unlike gradients, this cache cannot be regenerated without the
    /// developed RGB guide and the full FeatherFast / Refine pipeline.
    public struct CachedLumaMask: Equatable {
        public let id: UUID
        public let raster: Raster
        public let parameters: NativeLumaRangeParameters
        public let nameData: Data

        public init(id: UUID, raster: Raster, parameters: NativeLumaRangeParameters, nameData: Data = Data()) {
            self.id = id
            self.raster = raster
            self.parameters = parameters
            self.nameData = nameData
        }
    }

    /// A flat native type-255 graph. Each component retains a standalone view
    /// of its original chunks/shared blocks; coverage is decoded lazily, never
    /// substituted for editable gradient/Luma parameters during serialization.
    public struct CompositeMask {
        public struct Component {
            public let id: UUID
            /// The child copy's own native MaskType (0 = drawing, 1/3/4 the
            /// procedural kinds, 257 the cached Luma); a deposit can rasterize
            /// a procedural child in place (the measured maskByRasterizingMask:
            /// on the selected submask).
            public let maskType: UInt32
            public let composition: NativeMaskCompositionParameters
            public let nameData: Data
            public let archive: NativeMaskArchive
        }

        public let id: UUID
        public let width: Int
        public let height: Int
        public let composition: NativeMaskCompositionParameters
        public let nameData: Data
        public let components: [Component]

        /// Native full-rectangle Gray8 GetRectLocked coverage, not the GPU cover
        /// / layer-opacity result. First enabled child is COPIED regardless of
        /// its mode; only following enabled children blend. No enabled child = 0.
        public func rawRaster(maximumPixels: Int = 64 * 1024 * 1024) throws -> Raster {
            let count = width.multipliedReportingOverflow(by: height)
            guard !count.overflow, maximumPixels > 0, count.partialValue <= maximumPixels else {
                throw RasterError.pixelLimitExceeded
            }
            var result: [UInt8]?
            for component in components where component.composition.enabled {
                let pixels: [UInt8]
                if let luma = try component.archive.cachedLumaMask(for: component.id, maximumPixels: maximumPixels) {
                    pixels = luma.raster.pixels
                } else {
                    pixels = try component.archive.raster(for: component.id, maximumPixels: maximumPixels).pixels
                }
                if let base = result {
                    guard let mode = component.composition.mode else {
                        throw NativeMaskCompositionParameters.Failure.unsupportedMode(component.composition.rawMode)
                    }
                    result = try NativeMaskCompositionParameters.blending(pixels, over: base, mode: mode)
                } else { result = pixels }
            }
            return Raster(width: width, height: height, pixels: result ?? Array(repeating: 0, count: count.partialValue))
        }
    }

    /// Explicit copy-on-write references: source chunks stay in this pack for
    /// history/shared variants; every new root/component identity must be fresh.
    public struct CompositeSource {
        public let sourceID: UUID
        /// Disambiguates a native child that shares its compound root's UUID.
        public let containingRootID: UUID?
        public let id: UUID
        public let composition: NativeMaskCompositionParameters?
        public let nameData: Data?

        public init(sourceID: UUID, id: UUID, composition: NativeMaskCompositionParameters? = nil,
                    nameData: Data? = nil, containingRootID: UUID? = nil) {
            self.sourceID = sourceID
            self.containingRootID = containingRootID
            self.id = id
            self.composition = composition
            self.nameData = nameData
        }
    }

    public enum GraphEdit {
        case add(sourceID: UUID)
        case replace(componentID: UUID, sourceID: UUID)
        case remove(componentID: UUID)
    }

    /// ImageProcessing LocalAdjustmentMask wrapper policies (0x5cd4/0x5edc/
    /// 0x61f0), distinct from the low-level copy/composition writer. Returns an
    /// OWNED single-root result with the same logical root identity. The source
    /// pack is unchanged; document publication must import this as a new version.
    /// Incoming masks must be independent primitive roots in this same pack.
    public func editingGraph(for id: UUID, _ edit: GraphEdit,
                             maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        let owned = try isolatingMask(id, maximumPixels: maximumPixels)
        let graph = try owned.compositeMask(for: id, maximumPixels: maximumPixels)
        let original = try owned.maskChunk(for: id)
        var children = try graph == nil ? [maskChunk(for: id)] : maskChunk(for: id).onlyChild("CompositeMask").children
        var rootName = Data()

        func incoming(_ sourceID: UUID) throws -> Chunk {
            guard sourceID != id, masks.contains(where: { $0.id == sourceID }),
                  !children.contains(where: { child in
                      (try? Self.maskID(child.onlyChild("UserInfo").onlyChild("Info"))) == sourceID
                  }) else { throw ArchiveError.invalidReplacementID }
            let source = try maskChunk(for: sourceID)
            guard try Self.uint32(source.onlyChild("MaskType").payload) != 255 else {
                throw RasterError.unsupportedRaster
            }
            // Validate the supported primitive contract without flattening it.
            let view = try projectingPrimitive(source)
            _ = try view.isolatingMask(sourceID, maximumPixels: maximumPixels)
            return source
        }

        func componentIndex(_ childID: UUID) throws -> Int {
            guard graph != nil, let index = try children.firstIndex(where: {
                try Self.maskID($0.onlyChild("UserInfo").onlyChild("Info")) == childID
            }) else { throw ArchiveError.maskNotFound(childID) }
            return index
        }

        switch edit {
        case let .add(sourceID):
            guard children.count < 1024 else { throw RasterError.pixelLimitExceeded }
            let added = try incoming(sourceID)
            if graph == nil {
                let userIndex = try children[0].onlyChildIndex("UserInfo")
                let name = try nameData(for: id)
                // The native wrapper logs setter errors and keeps opaque Name
                // bytes. Only the source clone loses its selection, not its name.
                if let cleared = try? NativeMaskMetadata.settingSelectedSubmaskIndex(nil, in: name) {
                    children[0].children[userIndex] = try Self.replacingName(children[0].children[userIndex], with: cleared)
                }
            }
            children.append(added)
        case let .replace(childID, sourceID):
            let index = try componentIndex(childID)
            var added = try incoming(sourceID)
            let old = children[index]
            let parameterIndex = try added.onlyChildIndex("CompParam")
            added.children[parameterIndex] = try old.onlyChild("CompParam")
            let oldName = graph!.components[index].nameData
            let newName = try nameData(for: sourceID)
            if NativeMaskMetadata.submaskName(in: newName) == nil,
               let inherited = NativeMaskMetadata.submaskName(in: oldName),
               let updated = try? NativeMaskMetadata.settingSubmaskName(inherited, in: newName) {
                let userIndex = try added.onlyChildIndex("UserInfo")
                added.children[userIndex] = try Self.replacingName(added.children[userIndex], with: updated)
            }
            children[index] = added
            rootName = try NativeMaskMetadata.settingSelectedSubmaskIndex(
                NativeMaskMetadata.selectedSubmaskIndex(in: graph!.nameData), in: Data())
        case let .remove(childID):
            let index = try componentIndex(childID)
            // Original wrapper succeeds without changing a singleton graph,
            // including its root metadata/selection. It does not delete the root.
            if children.count == 1 { return owned }
            children.remove(at: index)
        }

        var replacement: Chunk
        if children.count == 1 {
            replacement = children[0]
            let userIndex = try replacement.onlyChildIndex("UserInfo")
            let infoIndex = try replacement.children[userIndex].onlyChildIndex("Info")
            replacement.children[userIndex].children[infoIndex].payload = Data(id.uuidString.utf8)
            replacement.children[userIndex] = replacement.children[userIndex].rebuilt()
        } else {
            for index in children.indices {
                children[index].payload = Self.uint32Data(UInt32(index))
                children[index] = children[index].rebuilt()
            }
            replacement = Self.chunk("MaskIndex", original.payload, children: [
                Self.chunk("UserInfo", children: [Self.chunk("Info", Data(id.uuidString.utf8)), Self.chunk("Name", rootName)]),
                Self.chunk("MaskType", Self.uint32Data(255)),
                Self.chunk("CompParam", try NativeMaskCompositionParameters().data),
                Self.chunk("CompositeMask", Self.uint32Data(UInt32(children.count)), children: children)
            ])
        }
        // Replace in a temporary view instead of appending a duplicate UUID.
        // Isolation then remaps the exact compressed blocks referenced by the
        // surviving graph, including hidden pixels in partial blocks.
        var copy = root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        var info = copy.children[infoIndex]
        let index = try info.children.firstIndex {
            guard $0.isNamed("MaskIndex") else { return false }
            return try Self.maskID($0.onlyChild("UserInfo").onlyChild("Info")) == id
        }!
        replacement.payload = info.children[index].payload
        info.children[index] = replacement.rebuilt()
        // Drop other roots before parsing: an incoming root is now also a child.
        info.children.removeAll { child in
            child.isNamed("MaskIndex") && (try? Self.maskID(child.onlyChild("UserInfo").onlyChild("Info"))) != id
        }
        let headerIndex = try info.onlyChildIndex("Hdr")
        info.children[headerIndex].payload = Self.uint32Data(1) + info.children[headerIndex].payload.dropFirst(4)
        let maskIndex = try info.onlyChildIndex("MaskIndex")
        info.children[maskIndex].payload = Self.uint32Data(0)
        info.children[maskIndex] = info.children[maskIndex].rebuilt()
        copy.children[infoIndex] = info.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true)).isolatingMask(id, maximumPixels: maximumPixels)
    }

    /// Native BoundRect distinguishes referenced zero-valued blocks from absence.
    public enum DrawingAllocation: Equatable {
        case empty
        case bounds(x: Int, y: Int, width: Int, height: Int)
    }

    public func drawingAllocation(for id: UUID, maximumPixels: Int = 64 * 1024 * 1024) throws -> DrawingAllocation {
        guard try proceduralParameters(for: id) == nil else { throw RasterError.unsupportedRaster }
        let size = try proceduralDimensions()
        let count = size.width.multipliedReportingOverflow(by: size.height)
        guard !count.overflow, maximumPixels > 0, count.partialValue <= maximumPixels else { throw RasterError.pixelLimitExceeded }
        let roots = try root.onlyChild("MaskInfo").children.filter { $0.isNamed("MaskIndex") }
        guard let index = masks.firstIndex(where: { $0.id == id }) else { throw ArchiveError.maskNotFound(id) }
        guard let map = roots[index].children.first(where: { $0.isNamed("Map") }) else { return .empty }
        let bytes = Array(map.payload)
        var position = 0, constant: UInt8 = 0
        var left = size.width, right = 0, top = size.height, bottom = 0
        // proceduralParameters validated every tag, block reference and byte count.
        for y in 0..<((size.height + 63) / 64) {
            for x in 0..<((size.width + 63) / 64) {
                let tag = bytes[position]; position += 1
                let allocated: Bool
                switch tag {
                case 0: constant = bytes[position]; position += 1; allocated = constant != 0
                case 1: allocated = constant != 0
                default:
                    // parse_single_buffer 0x12742f8 marks EVERY referenced block
                    // allocated, even when decoding it yields nothing but zeros.
                    if tag != 8 { position += Int(tag - 7) }
                    allocated = true
                }
                if allocated {
                    left = min(left, x * 64); top = min(top, y * 64)
                    right = max(right, min(size.width, (x + 1) * 64))
                    bottom = max(bottom, min(size.height, (y + 1) * 64))
                }
            }
        }
        return right == 0 ? .empty : .bounds(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Raw native chunk data, including the radial UInt32 inversion flag.
    public struct ProceduralParameters: Equatable, Codable {
        public enum Kind: UInt32, Equatable, Codable {
            case constant = 1, linear = 3, radial = 4
        }

        public let kind: Kind
        public let data: Data
        public let randomSeed: UInt32

        public init(kind: Kind, data: Data, randomSeed: UInt32 = 0) {
            self.kind = kind
            self.data = data
            self.randomSeed = randomSeed
        }

        public func raster(width: Int, height: Int, maximumPixels: Int = 64 * 1024 * 1024) throws -> Raster {
            let pixels: [UInt8]
            switch kind {
            case .constant:
                pixels = try NativeParametricMaskRasterizer.constant(parameters: data, width: width, height: height,
                                                                    maximumPixels: maximumPixels)
            case .linear:
                pixels = try NativeParametricMaskRasterizer.linear(parameters: data, width: width, height: height,
                                                                  randomSeed: randomSeed, maximumPixels: maximumPixels)
            case .radial:
                pixels = try NativeParametricMaskRasterizer.radial(parameters: data, width: width, height: height,
                                                                  randomSeed: randomSeed, maximumPixels: maximumPixels)
            }
            return Raster(width: width, height: height, pixels: pixels)
        }

        fileprivate var chunkName: String {
            switch kind {
            case .constant: return "ConstantFill"
            case .linear: return "LinearGradient"
            case .radial: return "RadialGradient"
            }
        }
    }

    public struct ProceduralMask {
        public let id: UUID
        public let width: Int
        public let height: Int
        public let parameters: ProceduralParameters
        public let nameData: Data

        public init(id: UUID, width: Int, height: Int, parameters: ProceduralParameters, nameData: Data = Data()) {
            self.id = id
            self.width = width
            self.height = height
            self.parameters = parameters
            self.nameData = nameData
        }
    }

    public struct CloneResult {
        public let archive: NativeMaskArchive
        /// Includes both local-layer masks and compound submasks.
        public let idMap: [UUID: UUID]
    }

    public struct RequestedCloneResult {
        public let archive: NativeMaskArchive
        /// One root/submask map per local request, including repeated source roots.
        /// Retained retouch roots are not part of these rewrite maps.
        public let idMaps: [[UUID: UUID]]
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

    /// Authoritative native Cover/Hdr metadata, not MaskType or a repair enum.
    /// Version-2 drawing Cover metadata, including ordered raw Vec records.
    /// Generic raster/brush APIs continue to reject repair semantics.
    public struct CoverMetadata: Equatable {
        public let maskIndex: UInt16
        public let type: UInt32
        public let arrowCount: UInt32
        public let arrows: [NativeCoverArrow]
        let hasZoneMap: Bool
        // Data follows its Vec, and not every Vec has a cache. These bytes
        // are persisted unchanged, not trusted to describe the current RAW.
        let cachedGains: [Int: Data]

        init(maskIndex: UInt16, type: UInt32, arrowCount: UInt32, arrows: [NativeCoverArrow],
             hasZoneMap: Bool = false, cachedGains: [Int: Data] = [:]) {
            self.maskIndex = maskIndex
            self.type = type
            self.arrowCount = arrowCount
            self.arrows = arrows
            self.hasZoneMap = hasZoneMap
            self.cachedGains = cachedGains
        }

        var hasStoredAnalysis: Bool { hasZoneMap || !cachedGains.isEmpty }
        // A resolved automatic Heal Vec keeps bit 0x08 through editing.
        // A manual placement adds 0x10, and only the drag adds transient 0x04.
        private var persistedPlacementOptions: UInt32 { type == 2 ? 0x18 : 0x10 }
        package var supportsRepairEditing: Bool { supportsHomogeneousRepair(options: persistedPlacementOptions) }
        var supportsRepairPlacement: Bool { supportsHomogeneousRepair(options: persistedPlacementOptions | 0x04) }

        private func supportsHomogeneousRepair(options: UInt32) -> Bool {
            (type == 1 || type == 2) && arrows.allSatisfy { $0.rawType == type && $0.options & ~options == 0 }
        }
    }

    public func coverMetadata(for id: UUID) throws -> CoverMetadata? {
        try Self.coverMetadata(in: maskChunk(for: id))
    }

    /// Copy-on-write replacement of raw persisted Vec records. This is not a
    /// rendered repair or a normalized UI point API. Callers implement proven
    /// native operation policies separately; runtime IDs never enter the writer.
    public func settingCoverArrows(_ arrows: [NativeCoverArrow], for id: UUID) throws -> NativeMaskArchive {
        guard let metadata = try coverMetadata(for: id) else { throw RasterError.unsupportedRaster }
        if metadata.arrows == arrows { return self }
        // Arbitrary vector replacement has no proven zone invalidation policy.
        guard !metadata.hasStoredAnalysis else { throw RasterError.unsupportedRaster }
        return try replacingCoverVectors(arrows, for: id, metadata: metadata)
    }

    private func replacingCoverVectors(_ arrows: [NativeCoverArrow], for id: UUID,
                                       metadata: CoverMetadata) throws -> NativeMaskArchive {
        guard let count = UInt32(exactly: arrows.count) else { throw RasterError.unsupportedRaster }
        // Validate storage references without decompressing/re-encoding tiles
        // merely to move metadata. Publication validates the resulting asset.
        _ = try drawingWithoutCover(id).proceduralParameters(for: id, validatingTiles: false)
        let infoIndex = try root.onlyChildIndex("MaskInfo")
        var info = root.children[infoIndex]
        guard let maskIndex = try info.children.firstIndex(where: { chunk in
            guard chunk.isNamed("MaskIndex") else { return false }
            return try Self.uint32(chunk.payload) == UInt32(metadata.maskIndex)
        }) else { throw ArchiveError.maskNotFound(id) }
        var mask = info.children[maskIndex]
        let coverIndex = try mask.onlyChildIndex("Cover")
        if metadata.type == 0, arrows.isEmpty {
            // Native Save64 omits Cover only when BOTH type and vector count0.
            mask.children.remove(at: coverIndex)
        } else {
            var cover = mask.children[coverIndex], header = try cover.onlyChild("Hdr")
            header.payload.replaceSubrange(8..<12, with: Self.uint32Data(count))
            cover.children = [header.rebuilt()] + arrows.map { Self.chunk("Vec", $0.data) }
            mask.children[coverIndex] = cover.rebuilt()
        }
        info.children[maskIndex] = mask.rebuilt()
        var copy = root
        copy.children[infoIndex] = info.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    /// Independently measured Insert/Delete/Clear/SetPlacement effects. Native
    /// GetInfo IDs are not serialized: callers freeze vector order/ownership.
    /// Zoned deletion changes both the drawing and zone map; a
    /// source-only move invalidates gains without that topology change.
    public func editingCoverArrows(for id: UUID, _ edit: NativeCoverArrowEdit) throws -> NativeMaskArchive {
        guard let metadata = try coverMetadata(for: id) else {
            // Proven native Clear on an already-empty ordinary drawing does
            // not create an explicit type0/count0 Cover header.
            if case .clear = edit, try proceduralParameters(for: id) == nil { return self }
            throw RasterError.unsupportedRaster
        }
        var arrows = metadata.arrows
        switch edit {
        case .delete(let index):
            guard arrows.indices.contains(index) else { throw RasterError.malformedRaster }
            if metadata.hasStoredAnalysis {
                return try deletingWeightedRepairArrow(index, for: id, metadata: metadata)
            }
            arrows.remove(at: index)
        case .clear:
            arrows.removeAll()
        case let .insert(type, source, destination):
            // IC_MaskCoverArrowsInsert requires a nonzero CoverType and appends
            // with options zero (0x1135630, 0x11356b0..0x11356e4). Keep this
            // authoring API to the measured numeric types and finite points.
            guard metadata.type != 0, type <= 2,
                  [source.xBits, source.yBits, destination.xBits, destination.yBits]
                    .allSatisfy({ Float(bitPattern: $0).isFinite }) else { throw RasterError.unsupportedRaster }
            arrows.append(NativeCoverArrow(rawType: type,
                sourceXBits: source.xBits, sourceYBits: source.yBits,
                destinationXBits: destination.xBits, destinationYBits: destination.yBits))
        case let .sourcePlacement(index, source, mode):
            guard arrows.indices.contains(index) else { throw RasterError.malformedRaster }
            let selected = arrows[index]
            // ImageProcessing sourcePoint wrapper0x6c9c..0x6cf4 forwards the
            // EXISTING destination, not a delta-translated or clamped point.
            return try editingCoverArrows(for: id, .placement(index: index, source: source,
                destination: .init(xBits: selected.destinationXBits, yBits: selected.destinationYBits), mode: mode))
        case let .destinationPlacement(index, destination, mode):
            guard arrows.indices.contains(index) else { throw RasterError.malformedRaster }
            let selected = arrows[index]
            // The measured destination placement forwards the EXISTING source:
            // the source never follows a destination move
            // (NATIVE_REPAIR_DESTINATION_MOVE_NOTES.md).
            return try editingCoverArrows(for: id, .placement(index: index,
                source: .init(xBits: selected.sourceXBits, yBits: selected.sourceYBits),
                destination: destination, mode: mode))
        case let .placement(index, source, destination, mode):
            guard arrows.indices.contains(index) else { throw RasterError.malformedRaster }
            arrows = NativeCoverArrow.placing(index, in: arrows, source: source, destination: destination, mode: mode)
            if metadata.hasStoredAnalysis {
                if arrows == metadata.arrows { return self }
                // Native mode 0 and mode 1 placements leave the zone map
                // unchanged and clear ALL gain grids in the copied Cover.
                // Measured for destination moves too: the commit archive
                // differs from the base only in the Vec coordinate bits, and
                // the re-fitted gains reappear after the next analysis
                // (heal-destination-move-dng; TODO(native parity) only for
                // whether a destination move can ever reshape the zone
                // topology on strokes wider than the probe's).
                guard metadata.hasZoneMap, metadata.supportsRepairPlacement,
                      source.x.isFinite, source.y.isFinite,
                      destination.x.isFinite, destination.y.isFinite,
                      try storedRepairZoneMap(for: id) != nil else { throw RasterError.unsupportedRaster }
                return try replacingCoverVectors(arrows, for: id, metadata: metadata)
            }
        }
        return try settingCoverArrows(arrows, for: id)
    }

    private func deletingWeightedRepairArrow(_ index: Int, for id: UUID, metadata: CoverMetadata) throws -> NativeMaskArchive {
        guard metadata.supportsRepairEditing, let stored = try storedRepairZoneMap(for: id)
        else { throw RasterError.unsupportedRaster }
        let oldDrawing = try coveredDrawingRaster(for: id)
        let removed = NativeRepairZoneRemoval.remove(index, from: stored, drawing: oldDrawing)
        var arrows = metadata.arrows
        let tail = arrows.removeLast()
        if index < arrows.count { arrows[index] = tail }
        let unfitted = try replacingCoverVectors(arrows, for: id, metadata: metadata)
        let drawing = DrawingMask(id: id, raster: removed.drawing, zeroPadEdges: true)
        let changed = try unfitted.settingDrawingMask(drawing, copyingMetadataFrom: nil,
                                                       maximumPixels: 64 * 1024 * 1024, coveringStroke: true) ?? unfitted
        if let zone = removed.zone { return try changed.writingStoredRepairZone(zone, for: id) }
        var copy = changed.root
        try Self.settingStoredRepairZoneChunk(nil, for: id, in: &copy)
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    /// Original ImageProcessing Clear Mask (0x4668), NOT Clear Repair Arrows.
    /// Returns the cleared, isolated root. Callers publish it with a fresh UUID;
    /// shared drawing blocks and unrelated roots in the source remain untouched.
    public func clearingCoverDrawing(for id: UUID) throws -> NativeMaskArchive {
        guard let cover = try coverMetadata(for: id),
              !cover.hasStoredAnalysis || (cover.hasZoneMap && cover.supportsRepairEditing)
        else { throw RasterError.unsupportedRaster }
        let owned = try isolatingMask(id)
        let original = try owned.maskChunk(for: id)
        // The measured Clear wrapper accepts flat drawings and the verified
        // zoned Clone and Heal graphs. Isolation validates the old zone before we
        // discard it. Unknown procedural or analysis forms remain refused.
        let allowed = ["UserInfo", "MaskType", "CompParam", "Map", "Cover", "ZoneMap"]
        guard original.children.allSatisfy({ child in allowed.contains(where: child.isNamed) }) else {
            throw RasterError.unsupportedRaster
        }
        let name = try NativeMaskMetadata.removingAI(from: owned.nameData(for: id))
        let user = try Self.replacingName(original.onlyChild("UserInfo"), with: name)
        // Native clear-copy does not copy CompParam. The new drawing starts
        // with default combination/opacity and no allocated coverage blocks.
        let parameters = [UInt32(1), 0x3f800000, 0, 0].reduce(into: Data()) { $0.append(Self.uint32Data($1)) }
        var children = [user, Self.chunk("MaskType", Self.uint32Data(0)), Self.chunk("CompParam", parameters)]
        if cover.type != 0 {
            let header = Self.uint32Data(2) + Self.uint32Data(cover.type) + Self.uint32Data(0)
            children.append(Self.chunk("Cover", children: [Self.chunk("Hdr", header)]))
        }
        var copy = owned.root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        let maskIndex = try copy.children[infoIndex].onlyChildIndex("MaskIndex")
        copy.children[infoIndex].children[maskIndex] = Self.chunk("MaskIndex", Self.uint32Data(0), children: children)
        copy.children[infoIndex] = copy.children[infoIndex].rebuilt()
        copy.children[try copy.onlyChildIndex("Blk")] = try Self.blockPack([])
        copy.children.removeAll { $0.isNamed("ZoneBlk") }
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    private static func coverMetadata(in mask: Chunk) throws -> CoverMetadata? {
        let covers = mask.children.filter { $0.isNamed("Cover") }
        guard !covers.isEmpty else { return nil }
        guard covers.count == 1 else { throw RasterError.malformedRaster }
        let cover = covers[0]
        let kind = try mask.onlyChild("MaskType")
        guard kind.children.isEmpty, try uint32(kind.payload) == 0,
              cover.flags == 0, cover.alignment == 0x22, cover.payload.isEmpty,
              cover.children.first?.isNamed("Hdr") == true else { throw RasterError.unsupportedRaster }
        let header = try cover.onlyChild("Hdr")
        let bytes = Array(header.payload)
        guard header.children.isEmpty, header.flags == 0, header.alignment == 0x22,
              bytes.count == 12 else { throw RasterError.malformedRaster }
        let version = UInt16(bytes[0]) | UInt16(bytes[1]) << 8
        let index = UInt16(bytes[2]) | UInt16(bytes[3]) << 8
        let type = try uint32(Data(bytes[4..<8]))
        let count = try uint32(Data(bytes[8..<12]))
        // A type0 Cover still owns its arrows. Only type0 AND count0 omits
        // Cover in native Save64. Never silently discard nonempty Vec records.
        guard version == 2, [0, 1, 2, 101, 102].contains(type), type != 0 || count > 0 else {
            throw RasterError.unsupportedRaster
        }
        guard UInt32(index) == (try uint32(mask.payload)) else { throw RasterError.malformedRaster }
        let zoneCount = mask.children.filter { $0.isNamed("ZoneMap") }.count
        guard zoneCount <= 1 else { throw RasterError.malformedRaster }
        var arrows: [NativeCoverArrow] = [], gains: [Int: Data] = [:]
        for entry in cover.children.dropFirst() {
            guard entry.flags == 0, entry.alignment == 0x22, entry.children.isEmpty else { throw RasterError.unsupportedRaster }
            if entry.isNamed("Vec") {
                arrows.append(try NativeCoverArrow(data: entry.payload))
            } else if entry.isNamed("Data") {
                // writeDrawBufList 0x126e91c..0x126e998 emits one nonempty
                // gain payload immediately after its own Vec, not a table.
                let ordinal = arrows.count - 1
                guard let arrow = arrows.last, arrow.rawType == 2, gains[ordinal] == nil,
                      entry.payload.count <= 16 * 1024 * 1024,
                      NativeHealGainGrid(data: entry.payload) != nil else { throw RasterError.unsupportedRaster }
                gains[ordinal] = entry.payload
            } else {
                throw RasterError.unsupportedRaster
            }
        }
        guard UInt32(exactly: arrows.count) == count else { throw RasterError.malformedRaster }
        return CoverMetadata(maskIndex: index, type: type, arrowCount: count, arrows: arrows,
                             hasZoneMap: zoneCount == 1, cachedGains: gains)
    }

    /// Raw drawing coverage only, NOT native GetCover/repair/viewer output.
    public func coveredDrawingRaster(for id: UUID, maximumPixels: Int = 64 * 1024 * 1024) throws -> Raster {
        guard try coverMetadata(for: id) != nil else { throw RasterError.unsupportedRaster }
        return try drawingWithoutCover(id).raster(for: id, maximumPixels: maximumPixels)
    }

    /// Stores already deposited Gray8 coverage and its explicit arrow in one
    /// archive value. The raster must be the final full-size drawing on this
    /// Cover's grid, not an overlay or a cropped/normalized image.
    package func addingCoveredStroke(for id: UUID, raster: Raster, rawType: UInt32,
                                    source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point,
                                    maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        guard let cover = try coverMetadata(for: id), cover.type == 1 || cover.type == 2 else {
            throw RasterError.unsupportedRaster
        }
        // Native Begin/Draw require the arrow to exist first. This value is
        // never published alone: a no-op deposit must not leave a new handle.
        let drawing = DrawingMask(id: id, raster: raster, zeroPadEdges: true)
        let inserted = try editingCoverArrows(for: id, .insert(rawType: rawType, source: source,
                                                              destination: destination))
        return try inserted.settingDrawingMask(drawing, copyingMetadataFrom: nil,
                                               maximumPixels: maximumPixels, coveringStroke: true) ?? self
    }

    /// Mode 102/103 with an existing runtime arrow ID does not insert or
    /// reposition a Vec. The application resolves the equivalent frozen ordinal.
    package func extendingCoveredStroke(for id: UUID, raster: Raster, index: Int,
                                       maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        guard let cover = try coverMetadata(for: id), !cover.hasStoredAnalysis, cover.type == 1 || cover.type == 2,
              cover.arrows.indices.contains(index) else { throw RasterError.unsupportedRaster }
        let drawing = DrawingMask(id: id, raster: raster, zeroPadEdges: true)
        return try settingDrawingMask(drawing, copyingMetadataFrom: nil,
                                      maximumPixels: maximumPixels, coveringStroke: true) ?? self
    }

    package enum ExplicitRepairStroke {
        case append(source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point)
        case extend(index: Int)
        /// The mode-101 resolution (NATIVE_HEAL_AUTO_SOURCE_NOTES): the
        /// deferred stroke's Vec is inserted by IC_MaskCoverUpdate with the
        /// automatically computed source and options 0x08 - the golden's
        /// resolved arrow, unlike the 0x10 of explicit placements.
        case autoAppend(source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point)
    }

    /// Publish the drawing, Vecs and ownership map as one value. A new arrow
    /// can temporarily outnumber the map boxes in native EndPath, but that
    /// intermediate state is not a writable document.
    package func paintingExplicitRepairStroke(for id: UUID, samples: [NativeCoverBrushStroke.Sample],
                                              seed: UInt32, edit: ExplicitRepairStroke,
                                              rate: Int32 = 0, maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        guard let cover = try coverMetadata(for: id) else { throw RasterError.unsupportedRaster }
        let selected: Int
        var assignUnzonedDrawing = true
        var arrows = cover.arrows
        switch edit {
        case let .append(source, destination):
            // The append composes a NEW cover-typed arrow; the
            // homogeneous requirement stays (a mixed cover's append
            // is not probe-verified).
            guard cover.supportsRepairEditing,
                  [source.x, source.y, destination.x, destination.y].allSatisfy(\.isFinite)
            else { throw RasterError.unsupportedRaster }
            selected = arrows.count
            arrows.append(.init(rawType: cover.type, sourceXBits: source.xBits, sourceYBits: source.yBits,
                                destinationXBits: destination.xBits, destinationYBits: destination.yBits))
        case let .autoAppend(source, destination):
            guard cover.type == 2, cover.supportsRepairEditing,
                  [source.x, source.y, destination.x, destination.y].allSatisfy(\.isFinite)
            else { throw RasterError.unsupportedRaster }
            selected = arrows.count
            assignUnzonedDrawing = !arrows.isEmpty
            // The auto-resolved Vec keeps options 0x08 (the golden's
            // refit arrow), where an explicit placement keeps 0x10.
            arrows.append(.init(rawType: cover.type, sourceXBits: source.xBits, sourceYBits: source.yBits,
                                destinationXBits: destination.xBits, destinationYBits: destination.yBits,
                                options: 0x08))
        case let .extend(index):
            // The mixed-Vec probe (mixed-vec-dng): the native ACCEPTS
            // the weighted mode-102 stroke against a mixed cover, but
            // the result carries NO zone map - the zone composition
            // does not run for mixed covers at stroke time (the fit
            // regenerates it separately). The mixed extend therefore
            // routes to the RAW path in the transaction, and this
            // explicit path requires the homogeneous cover.
            guard cover.supportsRepairEditing,
                  arrows.indices.contains(index) else { throw RasterError.malformedRaster }
            selected = index
        }
        guard !samples.isEmpty else { return self }
        let before = try coveredDrawingRaster(for: id, maximumPixels: maximumPixels)
        let dabs = try NativeCoverBrushStroke.deposits(for: samples, rate: rate, maximumDeposits: 65_536)
        let drawing = try NativeCoverBrushDab.applying(dabs, to: before, seed: seed, maximumPixels: maximumPixels)
        let replay = try NativeCoverBrushDab.zoneReplay(dabs, on: before, maximumPixels: maximumPixels)
        let drawingChanged = drawing != before
        guard drawingChanged || !replay.tiles.isEmpty else { return self }
        let previous = try storedRepairZoneMap(for: id)
        let zone = try NativeRepairZoneAuthoring.paint(drawing: drawing, previous: previous, replay: replay,
            arrowCount: arrows.count, selected: selected, assignUnzonedDrawing: assignUnzonedDrawing)
        if !drawingChanged, arrows == cover.arrows, zone.boxes == previous?.boxes, zone.tiles == previous?.tiles {
            return self
        }

        // EndPath invalidates every fitted gain, even when only weights change.
        let unfitted = try replacingCoverVectors(arrows, for: id, metadata: cover)
        let dirty = drawingChanged
            ? try unfitted.settingDrawingMask(DrawingMask(id: id, raster: drawing, zeroPadEdges: true),
                                              copyingMetadataFrom: nil, maximumPixels: maximumPixels,
                                              coveringStroke: true) ?? unfitted
            : unfitted
        return try dirty.writingStoredRepairZone(zone, for: id)
    }

    /// Publish an erase stroke (brush modes 1, 3, 5, 7) as one value. The
    /// measured original subtracts the stroke from the Gray8 drawing and
    /// invalidates every fitted gain, but leaves the Vecs and the ownership
    /// map untouched: stale zone cells under an erased hole gate on the
    /// drawing, and even a no-coverage stroke clears the gains.
    package func erasingExplicitRepairStroke(for id: UUID, samples: [NativeCoverBrushStroke.Sample],
                                             seed: UInt32, rate: Int32 = 0,
                                             maximumPixels: Int = 64 * 1024 * 1024) throws
                                             -> NativeMaskArchive {
        guard let cover = try coverMetadata(for: id), cover.supportsRepairEditing
        else { throw RasterError.unsupportedRaster }
        guard !samples.isEmpty else { return self }
        let before = try coveredDrawingRaster(for: id, maximumPixels: maximumPixels)
        let dabs = try NativeCoverBrushStroke.deposits(for: samples, rate: rate, maximumDeposits: 65_536)
        let drawing = try NativeCoverBrushDab.applying(dabs, to: before, seed: seed,
                                                       maximumPixels: maximumPixels, erasing: true)
        let unfitted = try replacingCoverVectors(cover.arrows, for: id, metadata: cover)
        guard drawing != before else { return unfitted }
        return try unfitted.settingDrawingMask(DrawingMask(id: id, raster: drawing, zeroPadEdges: true),
                                               copyingMetadataFrom: nil, maximumPixels: maximumPixels,
                                               coveringStroke: true) ?? unfitted
    }

    private func drawingWithoutCover(_ id: UUID) throws -> NativeMaskArchive {
        var mask = try maskChunk(for: id)
        // This projection is for Gray8 only. Ownership still validates and
        // carries the Cover and zone subtree separately.
        mask.children.removeAll { $0.isNamed("Cover") || $0.isNamed("ZoneMap") }
        return try projectingPrimitive(mask.rebuilt())
    }

    private struct ZonePack {
        static let empty = Self(header: Data(repeating: 0, count: 16), blocks: [])
        let header: Data
        let blocks: [Data]
    }

    private func zonePack() throws -> ZonePack? {
        let matches = root.children.filter { $0.isNamed("ZoneBlk") }
        guard let pack = matches.first else { return nil }
        guard matches.count == 1, pack.flags == 0, pack.alignment == 0x22, pack.payload.isEmpty,
              let header = pack.children.first, header.isNamed("Hdr"), header.flags == 0,
              header.alignment == 0x22, header.children.isEmpty, header.payload.count == 16
        else { throw RasterError.malformedRaster }
        let blocks = pack.children.dropFirst()
        guard try Self.uint32(Data(header.payload.prefix(4))) == UInt32(exactly: blocks.count),
              blocks.allSatisfy({ $0.isNamed("dat") && $0.flags == 0 && $0.alignment == 0
                  && $0.children.isEmpty && (1...NativeRepairStoredZone.maximumTileBytes).contains($0.payload.count) })
        else { throw RasterError.malformedRaster }
        return ZonePack(header: header.payload, blocks: blocks.map(\.payload))
    }

    private static func encodingZonePack(_ pack: ZonePack, blocks: [Data]) throws -> Chunk {
        guard let count = UInt32(exactly: blocks.count) else { throw RasterError.pixelLimitExceeded }
        return chunk("ZoneBlk", children: [chunk("Hdr", uint32Data(count) + pack.header.dropFirst(4))]
                     + blocks.map { chunk("dat", $0, alignment: 0) })
    }

    private func writingStoredRepairZone(_ zone: NativeRepairStoredZone, for id: UUID) throws -> NativeMaskArchive {
        let current = try zonePack() ?? .empty
        var blocks = current.blocks
        var indices: [Data: Int] = [:]
        for (i, bytes) in blocks.enumerated() where indices[bytes] == nil { indices[bytes] = i + 1 }
        var refs = Data(), previous = 0
        for tile in zone.tiles {
            var index = 0
            if let tile, let bytes = NativeRepairStoredZone.encodeTile(tile) {
                if let existing = indices[bytes] { index = existing }
                else {
                    blocks.append(bytes)
                    index = blocks.count
                    indices[bytes] = index
                }
            }
            if index == previous { refs.append(12) }
            else { try Self.appendZoneReference(index, previous: previous, to: &refs) }
            previous = index
        }
        let oldMap = try maskChunk(for: id).children.first { $0.isNamed("ZoneMap") }
        var header = Data([2, 0, 0x10, 0x27, 64, 0])
        if let oldMap { header.append(try oldMap.onlyChild("Hdr").payload[6..<8]) }
        else { header.append(contentsOf: [0, 0]) }
        header.append(Self.uint32Data(UInt32(zone.boxes.count)))
        var boxes = Data()
        for box in zone.boxes {
            for i in 0..<4 { boxes.append(Self.uint32Data(UInt32(bitPattern: box[i]))) }
        }
        let map = Self.chunk("ZoneMap", children: [Self.chunk("Hdr", header), Self.chunk("BBox", boxes),
                                                   Self.chunk("Map", refs, alignment: 0)])
        var copy = root
        try Self.settingStoredRepairZoneChunk(map, for: id, in: &copy)
        if let packIndex = copy.children.firstIndex(where: { $0.isNamed("ZoneBlk") }) {
            if blocks.count != current.blocks.count {
                // Keep all earlier one-based references and their raw bytes.
                guard let count = UInt32(exactly: blocks.count) else { throw RasterError.pixelLimitExceeded }
                var pack = copy.children[packIndex]
                pack.children[0] = Self.chunk("Hdr", Self.uint32Data(count) + current.header.dropFirst(4))
                pack.children.append(contentsOf: blocks.dropFirst(current.blocks.count)
                    .map { Self.chunk("dat", $0, alignment: 0) })
                copy.children[packIndex] = pack.rebuilt()
            }
        } else if !blocks.isEmpty {
            copy.children.append(try Self.encodingZonePack(current, blocks: blocks))
        }
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    private static func settingStoredRepairZoneChunk(_ replacement: Chunk?, for id: UUID, in root: inout Chunk) throws {
        let infoIndex = try root.onlyChildIndex("MaskInfo")
        var info = root.children[infoIndex]
        guard let maskIndex = try info.children.firstIndex(where: { child in
            guard child.isNamed("MaskIndex") else { return false }
            return try Self.maskID(child.onlyChild("UserInfo").onlyChild("Info")) == id
        }) else { throw ArchiveError.maskNotFound(id) }
        var mask = info.children[maskIndex]
        if let index = mask.children.firstIndex(where: { $0.isNamed("ZoneMap") }) {
            if let replacement { mask.children[index] = replacement }
            else { mask.children.remove(at: index) }
        } else if let replacement {
            mask.children.insert(replacement, at: try mask.onlyChildIndex("Cover") + 1)
        }
        info.children[maskIndex] = mask.rebuilt()
        root.children[infoIndex] = info.rebuilt()
    }

    private struct ZoneSpec {
        let zone: NativeRepairStoredZone
        let references: [Int]
    }

    func storedRepairZone(for id: UUID) throws -> NativeRepairSimpleZone? {
        try storedRepairZoneMap(for: id)?.simpleZone
    }

    func storedRepairZoneMap(for id: UUID) throws -> NativeRepairStoredZone? {
        let mask = try maskChunk(for: id)
        guard let cover = try Self.coverMetadata(in: mask), cover.hasZoneMap else { return nil }
        let dimensions = try proceduralDimensions()
        return try validatedZone(in: mask, cover: cover, width: dimensions.width, height: dimensions.height).spec.zone
    }

    private func validatedZone(in mask: Chunk, cover: CoverMetadata, width: Int, height: Int) throws
        -> (spec: ZoneSpec, pack: ZonePack) {
        let map = try mask.onlyChild("ZoneMap")
        guard width > 0, height > 0, width <= 64 * 1024 * 1024 / height else { throw RasterError.pixelLimitExceeded }
        let arrowCount = cover.arrows.count
        // Deleting the sole active zone can leave empty Vecs and a
        // ZoneMap with only zero references. Native then omits ZoneBlk.
        // The mixed-Vec probe (mixed-vec-dng): the native's fit builds
        // and saves a zone map over MIXED arrow types (a Clone arrow in
        // a Heal cover and the mirror), so the zone geometry accepts
        // every numeric repair type, not just the cover's own.
        let pack = try zonePack() ?? .empty
        guard (1...(0xffff - NativeRepairStoredZone.idBase)).contains(arrowCount),
              cover.type == 1 || cover.type == 2,
              cover.arrows.allSatisfy({ $0.rawType == 1 || $0.rawType == 2 }),
              map.flags == 0, map.alignment == 0x22, map.payload.isEmpty,
              map.children.count == 3 else { throw RasterError.unsupportedRaster }
        let hdr = try map.onlyChild("Hdr"), bounds = try map.onlyChild("BBox"), refs = try map.onlyChild("Map")
        guard hdr.flags == 0, hdr.alignment == 0x22, hdr.children.isEmpty, hdr.payload.count == 12,
              bounds.flags == 0, bounds.alignment == 0x22, bounds.children.isEmpty,
              bounds.payload.count == 16 * arrowCount,
              refs.flags == 0, refs.alignment == 0, refs.children.isEmpty,
              hdr.payload.prefix(6) == Data([2, 0, 0x10, 0x27, 64, 0]),
              try Self.uint32(Data(hdr.payload.suffix(4))) == UInt32(arrowCount)
        else { throw RasterError.unsupportedRaster }
        // Zone coordinates have one cell per 4x4 RAW pixels, and one
        // packed block per 64x64 cells. Grid edge blocks are truncated.
        let side = NativeRepairStoredZone.tileSide
        let cols = (width + 3) / 4, rows = (height + 3) / 4
        let tilesX = (cols + side - 1) / side, tilesY = (rows + side - 1) / side
        var mapReader = NativeZoneBytes(refs.payload), references: [Int] = []
        var tiles: [NativeRepairStoredZone.Tile?] = []
        struct BlockKey: Hashable { let index, width, height: Int }
        var decoded: [BlockKey: NativeRepairStoredZone.Tile] = [:]
        var last = 0
        for by in 0..<tilesY {
            for bx in 0..<tilesX {
                let tag = try mapReader.byte()
                switch tag {
                case 8: last += 1
                case 9...11:
                    last = 0
                    for _ in 0..<Int(tag - 7) { last = last << 8 | Int(try mapReader.byte()) }
                case 12: break
                default: throw RasterError.unsupportedRaster
                }
                guard last <= pack.blocks.count else { throw RasterError.malformedRaster }
                references.append(last)
                guard last > 0 else { tiles.append(nil); continue }
                let w = min(side, cols - bx * side), h = min(side, rows - by * side)
                let key = BlockKey(index: last, width: w, height: h)
                if let tile = decoded[key] { tiles.append(tile) }
                else {
                    let tile = try NativeRepairStoredZone.decodeTile(pack.blocks[last - 1],
                        columns: w, rows: h, arrows: arrowCount)
                    decoded[key] = tile
                    tiles.append(tile)
                }
            }
        }
        guard mapReader.isConsumed else { throw RasterError.malformedRaster }
        let boxes = try stride(from: 0, to: bounds.payload.count, by: 16).map { offset in
            var box = SIMD4<Int32>.zero
            for i in 0..<4 {
                let start = offset + i * 4
                box[i] = Int32(bitPattern: try Self.uint32(bounds.payload.subdata(in: start..<start + 4)))
            }
            return box
        }
        let zone = NativeRepairStoredZone(width: width, height: height, boxes: boxes, tiles: tiles)
        guard zone.matchesStoredBoxes() else { throw RasterError.malformedRaster }
        return (ZoneSpec(zone: zone, references: references), pack)
    }

    private static func remappingZone(in mask: inout Chunk, references: [Int],
                                      reference: (Int) throws -> Int) throws {
        let zoneIndex = try mask.onlyChildIndex("ZoneMap")
        let mapIndex = try mask.children[zoneIndex].onlyChildIndex("Map")
        var output = Data(), previous = 0, changed = false
        for old in references {
            let new = old == 0 ? 0 : try reference(old - 1) + 1
            changed = changed || new != old
            try appendZoneReference(new, previous: previous, to: &output)
            previous = new
        }
        // Native accepts repeat-previous (0x0c) as well. When references did
        // not move, retain the original framing and bytes, including repeats.
        if changed {
            mask.children[zoneIndex].children[mapIndex].payload = output
            mask.children[zoneIndex].children[mapIndex] = mask.children[zoneIndex].children[mapIndex].rebuilt()
            mask.children[zoneIndex] = mask.children[zoneIndex].rebuilt()
            mask = mask.rebuilt()
        }
    }

    private static func appendZoneReference(_ index: Int, previous: Int, to output: inout Data) throws {
        guard UInt32(exactly: index) != nil else { throw RasterError.pixelLimitExceeded }
        if index == previous + 1 {
            output.append(8)
        } else {
            let length = index <= 0xffff ? 2 : (index <= 0xffffff ? 3 : 4)
            output.append(UInt8(length + 7))
            for shift in (0..<length).reversed() { output.append(UInt8(truncatingIfNeeded: index >> (shift * 8))) }
        }
    }

    private static func remappingCoverIndex(in mask: inout Chunk, to index: Int) throws {
        // Cover on nested components is a separate contract, not a root-index
        // remap. Refuse rather than normalizing away inconsistent source data.
        func containsCover(_ chunk: Chunk) -> Bool {
            chunk.isNamed("Cover") || chunk.children.contains(where: containsCover)
        }
        guard !mask.children.filter({ !$0.isNamed("Cover") }).contains(where: containsCover) else {
            throw RasterError.unsupportedRaster
        }
        guard try coverMetadata(in: mask) != nil else { return }
        guard let narrowed = UInt16(exactly: index) else { throw RasterError.pixelLimitExceeded }
        let coverIndex = try mask.onlyChildIndex("Cover")
        let headerIndex = try mask.children[coverIndex].onlyChildIndex("Hdr")
        var header = mask.children[coverIndex].children[headerIndex]
        header.payload.replaceSubrange(2..<4, with: [UInt8(truncatingIfNeeded: narrowed), UInt8(narrowed >> 8)])
        mask.children[coverIndex].children[headerIndex] = header.rebuilt()
        mask.children[coverIndex] = mask.children[coverIndex].rebuilt()
        mask = mask.rebuilt()
    }

    /// An owned, canonical single-root pack. Only supported root semantics and
    /// their referenced blocks travel with it; unknown global data stays in
    /// the source archive. Stored zone maps are checked before their bytes travel.
    /// Gray8 streams are not decoded here: NativeMaskAsset validates their
    /// integrity before publishing a runtime/history snapshot.
    public func isolatingMask(_ id: UUID, maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        let dimensions = try proceduralDimensions()
        let count = dimensions.width.multipliedReportingOverflow(by: dimensions.height)
        guard !count.overflow, maximumPixels > 0, count.partialValue <= maximumPixels else {
            throw RasterError.pixelLimitExceeded
        }
        guard masks.contains(where: { $0.id == id }) else {
            if Self.contains(id, in: masks) { throw ArchiveError.submaskSelectionUnsupported(id) }
            throw ArchiveError.maskNotFound(id)
        }
        if try compositeMask(for: id, maximumPixels: maximumPixels, validatingTiles: false) == nil,
           try lumaRangeParameters(for: id, validatingTiles: false) == nil {
            if try coverMetadata(for: id) != nil {
                _ = try drawingWithoutCover(id).proceduralParameters(for: id, validatingTiles: false)
            } else { _ = try proceduralParameters(for: id, validatingTiles: false) }
        }
        let sourceBlocks = try rasterBlocks()
        var selected = try maskChunk(for: id)
        var blocks: [Data] = [], indices: [Data: Int] = [:]
        try Self.remappingMaps(in: &selected, width: dimensions.width, height: dimensions.height,
                               blockCount: sourceBlocks.count) { reference in
            let bytes = sourceBlocks[reference]
            if let index = indices[bytes] { return index }
            let index = blocks.count
            blocks.append(bytes)
            indices[bytes] = index
            return index
        }
        var zoneBlockChunk: Chunk?
        if let cover = try Self.coverMetadata(in: selected), cover.hasZoneMap {
            let (spec, source) = try validatedZone(in: selected, cover: cover, width: dimensions.width, height: dimensions.height)
            var selectedBlocks: [Data] = [], selectedIndices: [Data: Int] = [:]
            try Self.remappingZone(in: &selected, references: spec.references) { reference in
                let bytes = source.blocks[reference]
                if let existing = selectedIndices[bytes] { return existing }
                let index = selectedBlocks.count
                selectedBlocks.append(bytes)
                selectedIndices[bytes] = index
                return index
            }
            if !selectedBlocks.isEmpty { zoneBlockChunk = try Self.encodingZonePack(source, blocks: selectedBlocks) }
        }
        try Self.remappingCoverIndex(in: &selected, to: 0)
        selected.payload = Self.uint32Data(0)
        let header = try root.onlyChild("MaskInfo").onlyChild("Hdr").payload
        var children: [Chunk] = [
            Self.chunk("TYPE", Data("CaptureOne Mask".utf8), flags: 0xc0, alignment: 0),
            Self.chunk("VER", Data([3, 0]), alignment: 0),
            Self.chunk("MaskInfo", children: [Self.chunk("Hdr", Self.uint32Data(1) + header.dropFirst(4)), selected.rebuilt()]),
            try Self.blockPack(blocks)
        ]
        if let zoneBlockChunk { children.append(zoneBlockChunk) }
        let container = Self.chunk("XCon", root.payload, flags: 0xc0, alignment: 0x42, children: children)
        return try NativeMaskArchive(data: container.encoded(preservingChildren: true))
    }

    /// Appends one independently owned root, preserving all target roots,
    /// unknown chunks, old blocks and reserved Blk header bytes. Block identity
    /// is exact compressed-byte equality, never equality of visible pixels.
    /// As with isolatingMask, compressed streams remain opaque during transfer;
    /// construct NativeMaskAsset when decoded-stream validation is required.
    public func importingMask(from source: NativeMaskArchive, id: UUID,
                              maximumPixels: Int = 64 * 1024 * 1024,
                              makeUUID: () -> UUID = { UUID() }) throws -> CloneResult {
        let isolated = try source.isolatingMask(id, maximumPixels: maximumPixels)
        let dimensions = try proceduralDimensions()
        let incomingDimensions = try isolated.proceduralDimensions()
        guard dimensions.width == incomingDimensions.width, dimensions.height == incomingDimensions.height else {
            throw RasterError.unsupportedRaster
        }
        guard masks.count < Int(Int32.max) else { throw RasterError.pixelLimitExceeded }
        var blocks = try rasterBlocks()
        let originalBlockCount = blocks.count
        let incomingBlocks = try isolated.rasterBlocks()
        var indices: [Data: Int] = [:]
        for (index, block) in blocks.enumerated() where indices[block] == nil { indices[block] = index }
        var added = try isolated.maskChunk(for: id)
        var zonePackReplacement: Chunk?
        if let cover = try Self.coverMetadata(in: added), cover.hasZoneMap {
            let (spec, incoming) = try isolated.validatedZone(in: added, cover: cover, width: dimensions.width,
                                                             height: dimensions.height)
            let target = try zonePack() ?? ZonePack(header: incoming.header, blocks: [])
            var merged = target.blocks, byBytes: [Data: Int] = [:]
            for (i, bytes) in target.blocks.enumerated() where byBytes[bytes] == nil { byBytes[bytes] = i }
            try Self.remappingZone(in: &added, references: spec.references) { reference in
                let bytes = incoming.blocks[reference]
                if let index = byBytes[bytes] { return index }
                let index = merged.count
                merged.append(bytes)
                byBytes[bytes] = index
                return index
            }
            if merged.count != target.blocks.count {
                zonePackReplacement = try Self.encodingZonePack(target, blocks: merged)
            }
        }
        var used = Set<UUID>()
        func collect(_ masks: [Mask]) {
            for mask in masks { used.insert(mask.id); collect(mask.submasks) }
        }
        collect(masks)
        collect(source.masks)
        var idMap: [UUID: UUID] = [:]
        try Self.rebind(&added, makeUUID: makeUUID, used: &used, idMap: &idMap)
        // rebind edits fixed-width payloads in place. Mark only the identity
        // ancestors dirty so unrelated imported metadata retains its framing.
        Self.rebuildingIdentityFrames(in: &added)
        try Self.remappingMaps(in: &added, width: dimensions.width, height: dimensions.height,
                               blockCount: incomingBlocks.count) { reference in
            let bytes = incomingBlocks[reference]
            if let index = indices[bytes] { return index }
            let index = blocks.count
            guard index < Int(Int32.max) else { throw RasterError.pixelLimitExceeded }
            blocks.append(bytes)
            indices[bytes] = index
            return index
        }
        try Self.remappingCoverIndex(in: &added, to: masks.count)
        added.payload = Self.uint32Data(UInt32(masks.count))
        var copy = root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        var info = copy.children[infoIndex]
        info.children.append(added.rebuilt())
        let headerIndex = try info.onlyChildIndex("Hdr")
        info.children[headerIndex].payload = Self.uint32Data(UInt32(masks.count + 1)) + info.children[headerIndex].payload.dropFirst(4)
        info.children[headerIndex] = info.children[headerIndex].rebuilt()
        copy.children[infoIndex] = info.rebuilt()
        if blocks.count != originalBlockCount {
            let blockIndex = try copy.onlyChildIndex("Blk")
            var pack = copy.children[blockIndex]
            let replacement = try Self.blockPack(blocks)
            for name in ["Hdr", "Idx", "dat"] {
                let index = try pack.onlyChildIndex(name)
                let payload = try replacement.onlyChild(name).payload
                pack.children[index].payload = name == "Hdr"
                    ? Data(payload.prefix(4)) + pack.children[index].payload.dropFirst(4) : payload
                pack.children[index] = pack.children[index].rebuilt()
            }
            copy.children[blockIndex] = pack.rebuilt()
        }
        if let zonePackReplacement {
            if let index = copy.children.firstIndex(where: { $0.isNamed("ZoneBlk") }) {
                // Append-only indices: other roots already reference these
                // blocks, so keep their child bytes and framing untouched.
                var old = copy.children[index]
                old.children[0] = zonePackReplacement.children[0]
                old.children.append(contentsOf: zonePackReplacement.children.dropFirst(old.children.count))
                copy.children[index] = old.rebuilt()
            } else {
                copy.children.append(zonePackReplacement)
            }
        }
        return CloneResult(archive: try NativeMaskArchive(data: copy.encoded(preservingChildren: true)), idMap: idMap)
    }

    private static func rebuildingIdentityFrames(in mask: inout Chunk) {
        for index in mask.children.indices {
            if mask.children[index].isNamed("UserInfo") {
                for child in mask.children[index].children.indices where mask.children[index].children[child].isNamed("Info") {
                    mask.children[index].children[child] = mask.children[index].children[child].rebuilt()
                }
                mask.children[index] = mask.children[index].rebuilt()
            } else if mask.children[index].isNamed("CompositeMask") {
                for child in mask.children[index].children.indices {
                    rebuildingIdentityFrames(in: &mask.children[index].children[child])
                }
                mask.children[index] = mask.children[index].rebuilt()
            }
        }
        mask = mask.rebuilt()
    }

    /// Map tag 8 is relative to the previous BLOCK, not the previous entry;
    /// constants/repeats leave both block cursors untouched.
    private static func remappingMaps(in mask: inout Chunk, width: Int, height: Int,
                                      blockCount: Int, reference: (Int) throws -> Int) throws {
        for index in mask.children.indices {
            if mask.children[index].isNamed("CompositeMask") {
                for child in mask.children[index].children.indices {
                    try remappingMaps(in: &mask.children[index].children[child], width: width, height: height,
                                      blockCount: blockCount, reference: reference)
                }
                mask.children[index] = mask.children[index].rebuilt()
            } else if mask.children[index].isNamed("Map") {
                let bytes = Array(mask.children[index].payload)
                var position = 0, previous = 0, remappedPrevious = 0
                var output = Data()
                func byte() throws -> UInt8 {
                    guard position < bytes.count else { throw RasterError.malformedRaster }
                    defer { position += 1 }
                    return bytes[position]
                }
                let tiles = ((width + 63) / 64) * ((height + 63) / 64)
                for _ in 0..<tiles {
                    let tag = try byte()
                    switch tag {
                    case 0: output.append(contentsOf: [0, try byte()])
                    case 1: output.append(1)
                    case 8...11:
                        var old = previous + 1
                        if tag != 8 {
                            var value: UInt32 = 0
                            for _ in 0..<Int(tag - 7) { value = (value << 8) | UInt32(try byte()) }
                            guard value <= UInt32(Int32.max) else { throw RasterError.malformedRaster }
                            old = Int(value)
                        }
                        guard old >= 0, old < blockCount else { throw RasterError.malformedRaster }
                        let new = try reference(old)
                        guard new >= 0, new < Int(Int32.max) else { throw RasterError.pixelLimitExceeded }
                        if new == remappedPrevious + 1 { output.append(8) } else {
                            let length = new <= 0xffff ? 2 : (new <= 0xffffff ? 3 : 4)
                            output.append(UInt8(length + 7))
                            for shift in (0..<length).reversed() { output.append(UInt8(truncatingIfNeeded: new >> (shift * 8))) }
                        }
                        previous = old
                        remappedPrevious = new
                    default: throw RasterError.unsupportedRaster
                    }
                }
                guard position == bytes.count else { throw RasterError.malformedRaster }
                if output != mask.children[index].payload {
                    mask.children[index].payload = output
                    mask.children[index] = mask.children[index].rebuilt()
                }
            }
        }
        mask = mask.rebuilt()
    }

    /// Userdata type 1 is structured mask metadata, NOT the SQL layer name.
    /// Missing Name is semantically empty, but unchanged roots retain its absence.
    public func nameData(for id: UUID) throws -> Data {
        let info = try root.onlyChild("MaskInfo")
        guard let index = masks.firstIndex(where: { $0.id == id }) else { throw ArchiveError.maskNotFound(id) }
        let mask = info.children.filter { $0.isNamed("MaskIndex") }[index]
        let user = try mask.onlyChild("UserInfo")
        let names = user.children.filter { $0.isNamed("Name") }
        guard names.count <= 1, names.allSatisfy({ $0.children.isEmpty }) else { throw ArchiveError.invalidMaskTree }
        return names.first?.payload ?? Data()
    }

    /// Changes only the selected root's type-1 userdata. Atomic document callers
    /// must copy an owned root to a fresh UUID first, never overwrite history.
    public func settingNameData(_ data: Data, for id: UUID) throws -> NativeMaskArchive {
        guard data.count <= 64 * 1024 * 1024 else { throw RasterError.pixelLimitExceeded }
        try validateSupportedOrCachedRoot(id)
        if try nameData(for: id) == data { return self }
        let infoIndex = try root.onlyChildIndex("MaskInfo")
        var info = root.children[infoIndex]
        let rootIndex = try info.children.firstIndex { child in
            guard child.isNamed("MaskIndex") else { return false }
            return try Self.maskID(child.onlyChild("UserInfo").onlyChild("Info")) == id
        }!
        var mask = info.children[rootIndex]
        let userIndex = try mask.onlyChildIndex("UserInfo")
        mask.children[userIndex] = try Self.replacingName(mask.children[userIndex], with: data)
        info.children[rootIndex] = mask.rebuilt()
        var copy = root
        copy.children[infoIndex] = info.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    /// LocalAdjustmentMask maskBySettingSubmaskName:submaskIndex:error:
    /// (ImageProcessing 0x1ff68 -> Swift 0x1fcb4): bounds-check the index
    /// against the compound's submasks, then rewrite only that component's
    /// type-1 Name bytes through the native metadata setter, keeping any
    /// other keys. The compound root's own metadata is untouched.
    public func settingSubmaskName(_ name: String, at index: Int, for id: UUID,
                                    maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        guard let graph = try compositeMask(for: id, maximumPixels: maximumPixels) else {
            throw ArchiveError.maskNotFound(id)
        }
        guard index >= 0, index < graph.components.count else {
            throw ArchiveError.submaskIndexOutOfBounds(id, index)
        }
        let updated = try NativeMaskMetadata.settingSubmaskName(
            name, in: graph.components[index].nameData)
        if updated == graph.components[index].nameData { return self }
        let infoIndex = try root.onlyChildIndex("MaskInfo")
        var info = root.children[infoIndex]
        let rootIndex = try info.children.firstIndex { child in
            guard child.isNamed("MaskIndex") else { return false }
            return try Self.maskID(child.onlyChild("UserInfo").onlyChild("Info")) == id
        }!
        var mask = info.children[rootIndex]
        let listIndex = try mask.children.firstIndex { $0.isNamed("CompositeMask") }
        guard let listIndex, mask.children[listIndex].children.indices.contains(index) else {
            throw ArchiveError.invalidMaskTree
        }
        var list = mask.children[listIndex]
        var child = list.children[index]
        let userIndex = try child.onlyChildIndex("UserInfo")
        child.children[userIndex] = try Self.replacingName(child.children[userIndex], with: updated)
        list.children[index] = child.rebuilt()
        mask.children[listIndex] = list.rebuilt()
        info.children[rootIndex] = mask.rebuilt()
        var copy = root
        copy.children[infoIndex] = info.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    /// Appends a supported root without re-encoding its drawing blocks, geometry
    /// or allocation. Metadata-only Rasterize must preserve referenced zero blocks.
    public func copyingMask(_ sourceID: UUID, to id: UUID, nameData: Data? = nil) throws -> NativeMaskArchive {
        guard !Self.contains(id, in: masks) else { throw ArchiveError.invalidReplacementID }
        if let nameData, nameData.count > 64 * 1024 * 1024 { throw RasterError.pixelLimitExceeded }
        if let compound = try compositeMask(for: sourceID) {
            return try composingMask(id, components: compound.components.map {
                CompositeSource(sourceID: $0.id, id: UUID(), containingRootID: sourceID)
            }, composition: compound.composition, copyingMetadataFrom: sourceID, nameData: nameData)
        }
        try validateSupportedOrCachedRoot(sourceID)
        let infoIndex = try root.onlyChildIndex("MaskInfo")
        var info = root.children[infoIndex]
        guard let sourceIndex = masks.firstIndex(where: { $0.id == sourceID }) else { throw ArchiveError.maskNotFound(sourceID) }
        guard masks.count < Int(Int32.max) else { throw RasterError.pixelLimitExceeded }
        var added = info.children.filter { $0.isNamed("MaskIndex") }[sourceIndex]
        added.payload = Self.uint32Data(UInt32(masks.count))
        let userIndex = try added.onlyChildIndex("UserInfo")
        var user = added.children[userIndex]
        user.children[try user.onlyChildIndex("Info")].payload = Data(id.uuidString.utf8)
        if let nameData { user = try Self.replacingName(user, with: nameData) }
        added.children[userIndex] = user
        info.children.append(added.rebuilt())
        let headerIndex = try info.onlyChildIndex("Hdr")
        info.children[headerIndex].payload = Self.uint32Data(UInt32(masks.count + 1)) + info.children[headerIndex].payload.dropFirst(4)
        var copy = root
        copy.children[infoIndex] = info.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    private static func replacingName(_ user: Chunk, with data: Data) throws -> Chunk {
        var user = user
        let names = user.children.indices.filter { user.children[$0].isNamed("Name") }
        guard names.count <= 1 else { throw ArchiveError.invalidMaskTree }
        if let index = names.first {
            guard user.children[index].children.isEmpty else { throw ArchiveError.invalidMaskTree }
            if user.children[index].payload == data { return user }
            user.children[index].payload = data
            user.children[index] = user.children[index].rebuilt()
        } else { user.children.append(chunk("Name", data)) }
        return user.rebuilt()
    }

    private func validateSupportedOrCachedRoot(_ id: UUID, maximumPixels: Int = 64 * 1024 * 1024) throws {
        if try compositeMask(for: id, maximumPixels: maximumPixels) != nil { return }
        if try lumaRangeParameters(for: id) == nil { _ = try proceduralParameters(for: id) }
    }

    /// Reads a type-257 root without mistaking its cached Map for an editable
    /// drawing. Generic proceduralParameters / raster intentionally still reject
    /// this semantic type until layer composition and recomputation are wired.
    public func cachedLumaMask(for id: UUID, maximumPixels: Int = 64 * 1024 * 1024) throws -> CachedLumaMask? {
        guard let parameters = try lumaRangeParameters(for: id) else { return nil }
        return CachedLumaMask(id: id,
            raster: try raster(for: id, maximumPixels: maximumPixels, includingCachedLuma: true),
            parameters: parameters, nameData: try nameData(for: id))
    }

    public func lumaRangeParameters(for id: UUID) throws -> NativeLumaRangeParameters? {
        try lumaRangeParameters(for: id, validatingTiles: true)
    }

    private func lumaRangeParameters(for id: UUID, validatingTiles: Bool) throws -> NativeLumaRangeParameters? {
        guard let index = masks.firstIndex(where: { $0.id == id }) else {
            if Self.contains(id, in: masks) { throw ArchiveError.submaskSelectionUnsupported(id) }
            throw ArchiveError.maskNotFound(id)
        }
        let mask = try root.onlyChild("MaskInfo").children.filter { $0.isNamed("MaskIndex") }[index]
        let type = try mask.onlyChild("MaskType")
        guard type.children.isEmpty else { throw RasterError.malformedRaster }
        guard try Self.uint32(type.payload) == 257 else { return nil }
        let dimensions = try proceduralDimensions()
        let accepted = ["UserInfo", "MaskType", "CompParam", "LumaRange", "Map"]
        guard mask.children.allSatisfy({ child in accepted.contains(where: child.isNamed) }) else {
            throw RasterError.unsupportedRaster
        }
        let user = try mask.onlyChild("UserInfo")
        guard user.payload.isEmpty,
              user.children.allSatisfy({ ($0.isNamed("Info") || $0.isNamed("Name")) && $0.children.isEmpty }),
              user.children.filter({ $0.isNamed("Name") }).count <= 1 else { throw RasterError.unsupportedRaster }
        let comp = try mask.onlyChild("CompParam")
        guard comp.children.isEmpty, comp.payload.count == 16,
              Float(bitPattern: try Self.uint32(Data(comp.payload.dropFirst(4).prefix(4)))).isFinite else {
            throw RasterError.malformedRaster
        }
        let payload = try mask.onlyChild("LumaRange")
        guard payload.children.isEmpty else { throw RasterError.malformedRaster }
        let parameters = try NativeLumaRangeParameters(data: payload.payload)
        try validateDrawingMap(mask, width: dimensions.width, height: dimensions.height, validatingTiles: validatingTiles)
        return parameters
    }

    /// Serializes already-computed caches. This does not compute Luma Range or
    /// replace a layer's source mask: that requires a native compound root.
    public static func cachedLumaMasks(_ masks: [CachedLumaMask], maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        let drawings = masks.map { DrawingMask(id: $0.id, raster: $0.raster, nameData: $0.nameData, zeroPadEdges: true) }
        let archive = try drawingMasks(drawings, maximumPixels: maximumPixels)
        var container = archive.root
        let infoIndex = try container.onlyChildIndex("MaskInfo")
        var info = container.children[infoIndex]
        var index = 0
        for childIndex in info.children.indices where info.children[childIndex].isNamed("MaskIndex") {
            var mask = info.children[childIndex]
            mask.children[try mask.onlyChildIndex("MaskType")].payload = uint32Data(257)
            // writeDrawBufList 0x126e648: the raw record precedes cached Map.
            mask.children.insert(chunk("LumaRange", masks[index].parameters.data), at: 3)
            info.children[childIndex] = mask.rebuilt()
            index += 1
        }
        container.children[infoIndex] = info.rebuilt()
        return try NativeMaskArchive(data: container.encoded(preservingChildren: true))
    }

    /// Adds a newly computed Luma component to an existing shared image pack.
    /// The source graph/cache is untouched; composition references it separately.
    public func addingCachedLumaMask(_ mask: CachedLumaMask, maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        guard !Self.contains(mask.id, in: masks) else { throw ArchiveError.invalidReplacementID }
        let drawing = DrawingMask(id: mask.id, raster: mask.raster, nameData: mask.nameData, zeroPadEdges: true)
        let added = try settingDrawingMask(drawing, maximumPixels: maximumPixels)
        var copy = added.root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        var info = copy.children[infoIndex]
        let index = try info.children.firstIndex { child in
            guard child.isNamed("MaskIndex") else { return false }
            return try Self.maskID(child.onlyChild("UserInfo").onlyChild("Info")) == mask.id
        }!
        var root = info.children[index]
        root.children[try root.onlyChildIndex("MaskType")].payload = Self.uint32Data(257)
        root.children.insert(Self.chunk("LumaRange", mask.parameters.data), at: 3)
        info.children[index] = root.rebuilt()
        copy.children[infoIndex] = info.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    /// Raw composition metadata can be read on roots and immediate children.
    /// Unscoped lookup prefers the root if it shares its UUID with a child;
    /// containingRootID explicitly selects that child. Changing parameters is
    /// a copy-on-write graph operation, not flattening.
    public func compositionParameters(for id: UUID, containingRootID: UUID? = nil) throws -> NativeMaskCompositionParameters {
        let mask = try maskChunk(for: id, containingRootID: containingRootID)
        let comp = try mask.onlyChild("CompParam")
        guard comp.children.isEmpty else { throw RasterError.malformedRaster }
        return try NativeMaskCompositionParameters(data: comp.payload)
    }

    /// Value-copy equivalent of IC_MaskCompositionSet (0x11dd43c), for an owned
    /// root/newly computed component. It changes only the raw 16-byte record;
    /// callers must publish a fresh version instead of overwriting a shared pack.
    public func settingCompositionParameters(_ parameters: NativeMaskCompositionParameters,
                                             for id: UUID) throws -> NativeMaskArchive {
        try validateSupportedOrCachedRoot(id)
        if try compositionParameters(for: id) == parameters { return self }
        var copy = root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        var info = copy.children[infoIndex]
        guard let index = try info.children.firstIndex(where: { child in
            guard child.isNamed("MaskIndex") else { return false }
            return try Self.maskID(child.onlyChild("UserInfo").onlyChild("Info")) == id
        }) else { throw ArchiveError.maskNotFound(id) }
        var mask = info.children[index]
        let parameterIndex = try mask.onlyChildIndex("CompParam")
        mask.children[parameterIndex].payload = parameters.data
        mask.children[parameterIndex] = mask.children[parameterIndex].rebuilt()
        info.children[index] = mask.rebuilt()
        copy.children[infoIndex] = info.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    /// Reads the native flat composition graph without promoting its children
    /// to independent editable layers or forgetting their original mask types.
    public func compositeMask(for id: UUID, maximumPixels: Int = 64 * 1024 * 1024) throws -> CompositeMask? {
        try compositeMask(for: id, maximumPixels: maximumPixels, validatingTiles: true)
    }

    private func compositeMask(for id: UUID, maximumPixels: Int, validatingTiles: Bool) throws -> CompositeMask? {
        guard let index = masks.firstIndex(where: { $0.id == id }) else {
            if Self.contains(id, in: masks) { throw ArchiveError.submaskSelectionUnsupported(id) }
            throw ArchiveError.maskNotFound(id)
        }
        let mask = try root.onlyChild("MaskInfo").children.filter { $0.isNamed("MaskIndex") }[index]
        let type = try mask.onlyChild("MaskType")
        guard type.children.isEmpty else { throw RasterError.malformedRaster }
        guard try Self.uint32(type.payload) == 255 else { return nil }
        let dimensions = try proceduralDimensions()
        let count = dimensions.width.multipliedReportingOverflow(by: dimensions.height)
        guard !count.overflow, maximumPixels > 0, count.partialValue <= maximumPixels else { throw RasterError.pixelLimitExceeded }
        let accepted = ["UserInfo", "MaskType", "CompParam", "CompositeMask"]
        guard mask.children.allSatisfy({ child in accepted.contains(where: child.isNamed) }) else { throw RasterError.unsupportedRaster }
        let user = try mask.onlyChild("UserInfo")
        guard user.payload.isEmpty,
              user.children.allSatisfy({ ($0.isNamed("Info") || $0.isNamed("Name")) && $0.children.isEmpty }),
              user.children.filter({ $0.isNamed("Name") }).count <= 1 else { throw RasterError.unsupportedRaster }
        let composition = try compositionParameters(for: id)
        let list = try mask.onlyChild("CompositeMask")
        guard !list.children.isEmpty, list.children.count <= 1024,
              list.children.allSatisfy({ $0.isNamed("MaskIndex") }) else { throw RasterError.unsupportedRaster }
        let components = try list.children.map { child -> CompositeMask.Component in
            guard try Self.uint32(child.onlyChild("MaskType").payload) != 255 else {
                // MakeCompositeMask rejects nested composites. Unknown/face/
                // ZoneBlk semantics still fail explicitly via the primitive view.
                throw RasterError.unsupportedRaster
            }
            let childID = try Self.maskID(child.onlyChild("UserInfo").onlyChild("Info"))
            let view = try projectingPrimitive(child)
            let parameters = try view.compositionParameters(for: childID)
            if try view.lumaRangeParameters(for: childID, validatingTiles: validatingTiles) == nil {
                _ = try view.proceduralParameters(for: childID, validatingTiles: validatingTiles)
            }
            return CompositeMask.Component(id: childID, maskType: try Self.uint32(child.onlyChild("MaskType").payload),
                composition: parameters,
                nameData: try view.nameData(for: childID), archive: view)
        }
        return CompositeMask(id: id, width: dimensions.width, height: dimensions.height,
                             composition: composition, nameData: try nameData(for: id), components: components)
    }

    /// Appends a fresh compound root and fresh component UUIDs, preserving every
    /// previous root and its compressed block references. Sources may be flat
    /// roots or immediate components of an existing supported compound graph.
    /// No drawing/gradient/Luma cache is re-encoded, quantized or recomputed.
    public func composingMask(_ id: UUID, components: [CompositeSource],
                              composition: NativeMaskCompositionParameters? = nil,
                              copyingMetadataFrom sourceRootID: UUID? = nil, nameData: Data? = nil,
                              maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        guard !Self.contains(id, in: masks) else { throw ArchiveError.invalidReplacementID }
        guard !components.isEmpty, components.count <= 1024, masks.count < Int(Int32.max) else {
            throw RasterError.pixelLimitExceeded
        }
        let dimensions = try proceduralDimensions()
        let count = dimensions.width.multipliedReportingOverflow(by: dimensions.height)
        guard !count.overflow, maximumPixels > 0, count.partialValue <= maximumPixels else { throw RasterError.pixelLimitExceeded }
        var newIDs: Set<UUID> = [id]
        var children: [Chunk] = []
        for (index, component) in components.enumerated() {
            guard !Self.contains(component.id, in: masks), newIDs.insert(component.id).inserted else {
                throw ArchiveError.invalidReplacementID
            }
            let source = try maskChunk(for: component.sourceID, containingRootID: component.containingRootID)
            guard try Self.uint32(source.onlyChild("MaskType").payload) != 255 else { throw RasterError.unsupportedRaster }
            let view = try projectingPrimitive(source)
            _ = try view.compositionParameters(for: component.sourceID)
            if try view.lumaRangeParameters(for: component.sourceID) == nil {
                _ = try view.proceduralParameters(for: component.sourceID)
            }
            var added = source
            added.payload = Self.uint32Data(UInt32(index))
            let userIndex = try added.onlyChildIndex("UserInfo")
            var user = added.children[userIndex]
            user.children[try user.onlyChildIndex("Info")].payload = Data(component.id.uuidString.utf8)
            if let nameData = component.nameData {
                guard nameData.count <= 64 * 1024 * 1024 else { throw RasterError.pixelLimitExceeded }
                user = try Self.replacingName(user, with: nameData)
            }
            added.children[userIndex] = user.rebuilt()
            if let parameters = component.composition {
                let parameterIndex = try added.onlyChildIndex("CompParam")
                added.children[parameterIndex].payload = parameters.data
                added.children[parameterIndex] = added.children[parameterIndex].rebuilt()
            }
            children.append(added.rebuilt())
        }
        if let nameData, nameData.count > 64 * 1024 * 1024 { throw RasterError.pixelLimitExceeded }
        var user: Chunk
        if let sourceRootID {
            guard masks.contains(where: { $0.id == sourceRootID }) else { throw ArchiveError.maskNotFound(sourceRootID) }
            try validateSupportedOrCachedRoot(sourceRootID, maximumPixels: maximumPixels)
            user = try maskChunk(for: sourceRootID).onlyChild("UserInfo")
            user.children[try user.onlyChildIndex("Info")].payload = Data(id.uuidString.utf8)
            if let nameData { user = try Self.replacingName(user, with: nameData) }
            user = user.rebuilt()
        } else {
            user = Self.chunk("UserInfo", children: [Self.chunk("Info", Data(id.uuidString.utf8)), Self.chunk("Name", nameData ?? Data())])
        }
        let parameters = try composition ?? NativeMaskCompositionParameters()
        let compound = Self.chunk("MaskIndex", Self.uint32Data(UInt32(masks.count)), children: [
            user, Self.chunk("MaskType", Self.uint32Data(255)), Self.chunk("CompParam", parameters.data),
            Self.chunk("CompositeMask", Self.uint32Data(UInt32(children.count)), children: children)
        ])
        var copy = root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        var info = copy.children[infoIndex]
        info.children.append(compound)
        let headerIndex = try info.onlyChildIndex("Hdr")
        info.children[headerIndex].payload = Self.uint32Data(UInt32(masks.count + 1)) + info.children[headerIndex].payload.dropFirst(4)
        info.children[headerIndex] = info.children[headerIndex].rebuilt()
        copy.children[infoIndex] = info.rebuilt()
        // This is the low-level writer. editingGraph applies the measured
        // wrapper selection/name policies; cloning UUIDs alone must not rewrite
        // numeric SelectedSubmaskIndex or opaque metadata strings.
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    private init(validatedRoot: Chunk, masks: [Mask]) {
        self.root = validatedRoot
        self.masks = masks
    }

    private func maskChunk(for id: UUID, containingRootID: UUID? = nil) throws -> Chunk {
        if let containingRootID {
            guard let parent = try root.onlyChild("MaskInfo").children.first(where: { child in
                guard child.isNamed("MaskIndex") else { return false }
                return try Self.maskID(child.onlyChild("UserInfo").onlyChild("Info")) == containingRootID
            }), try Self.uint32(parent.onlyChild("MaskType").payload) == 255 else {
                throw ArchiveError.maskNotFound(containingRootID)
            }
            let matches = try parent.onlyChild("CompositeMask").children.filter { child in
                guard child.isNamed("MaskIndex") else { return false }
                return try Self.maskID(child.onlyChild("UserInfo").onlyChild("Info")) == id
            }
            guard matches.count == 1 else { throw ArchiveError.maskNotFound(id) }
            return matches[0]
        }
        func find(_ mask: Chunk) throws -> Chunk? {
            if try Self.maskID(mask.onlyChild("UserInfo").onlyChild("Info")) == id { return mask }
            if let list = mask.children.first(where: { $0.isNamed("CompositeMask") }) {
                for child in list.children where child.isNamed("MaskIndex") {
                    if let found = try find(child) { return found }
                }
            }
            return nil
        }
        for mask in try root.onlyChild("MaskInfo").children where mask.isNamed("MaskIndex") {
            if let found = try find(mask) { return found }
        }
        throw ArchiveError.maskNotFound(id)
    }

    private func projectingPrimitive(_ mask: Chunk) throws -> NativeMaskArchive {
        var selected = mask
        selected.payload = Self.uint32Data(0)
        var copy = root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        var info = copy.children[infoIndex]
        info.children.removeAll { $0.isNamed("MaskIndex") }
        let headerIndex = try info.onlyChildIndex("Hdr")
        info.children[headerIndex].payload = Self.uint32Data(1) + info.children[headerIndex].payload.dropFirst(4)
        info.children[headerIndex] = info.children[headerIndex].rebuilt()
        info.children.append(selected.rebuilt())
        copy.children[infoIndex] = info.rebuilt()
        // This is a validated subtree of this archive, not an untrusted input.
        // Reframe only changed ancestors; reparsing the whole serialized pack
        // here would retain a private copy of ALL shared Blk data per component.
        var ids = Set<UUID>()
        let model = try Self.mask(from: selected, ids: &ids)
        return NativeMaskArchive(validatedRoot: try copy.rebuilt().framedPreservingChildren(), masks: [model])
    }

    /// Returns editable native parameters, never geometry inferred from coverage.
    /// Only a validated drawing root returns nil; unsupported semantics throw.
    public func proceduralParameters(for maskID: UUID) throws -> ProceduralParameters? {
        try proceduralParameters(for: maskID, validatingTiles: true)
    }

    private func proceduralParameters(for maskID: UUID, validatingTiles: Bool) throws -> ProceduralParameters? {
        let dimensions = try proceduralDimensions()
        guard let index = masks.firstIndex(where: { $0.id == maskID }) else {
            if Self.contains(maskID, in: masks) { throw ArchiveError.submaskSelectionUnsupported(maskID) }
            throw ArchiveError.maskNotFound(maskID)
        }
        let info = try root.onlyChild("MaskInfo")
        let mask = info.children.filter { $0.isNamed("MaskIndex") }[index]
        let typeChunk = try mask.onlyChild("MaskType")
        guard typeChunk.children.isEmpty else { throw RasterError.malformedRaster }
        let type = try Self.uint32(typeChunk.payload)
        let kind = ProceduralParameters.Kind(rawValue: type)
        guard type == 0 || kind != nil else { throw RasterError.unsupportedRaster }
        let name = kind.map { ProceduralParameters(kind: $0, data: Data()).chunkName } ?? "Map"
        let accepted = ["UserInfo", "MaskType", "CompParam", "RandSeed", name]
        guard mask.children.allSatisfy({ child in accepted.contains(where: child.isNamed) }) else {
            throw RasterError.unsupportedRaster
        }
        let user = try mask.onlyChild("UserInfo")
        guard user.payload.isEmpty,
              user.children.allSatisfy({ ($0.isNamed("Info") || $0.isNamed("Name")) && $0.children.isEmpty }),
              user.children.filter({ $0.isNamed("Name") }).count <= 1 else {
            throw RasterError.unsupportedRaster
        }
        let comp = try mask.onlyChild("CompParam")
        guard comp.children.isEmpty, comp.payload.count == 16 else { throw RasterError.malformedRaster }
        let opacity = try Self.uint32(Data(comp.payload.dropFirst(4).prefix(4)))
        guard Float(bitPattern: opacity).isFinite else { throw RasterError.malformedRaster }
        let seeds = mask.children.filter { $0.isNamed("RandSeed") }
        guard seeds.count <= 1 else { throw RasterError.malformedRaster }
        var randomSeed: UInt32 = 0
        if let seed = seeds.first {
            let bytes = Array(seed.payload)
            guard seed.children.isEmpty, bytes.count == 8 else { throw RasterError.malformedRaster }
            guard bytes[0] == 1, bytes[1] == 0, bytes[2] == 0, bytes[3] == 0 else {
                throw RasterError.unsupportedRaster
            }
            randomSeed = try Self.uint32(Data(bytes[4..<8]))
        }
        guard let kind else {
            try validateDrawingMap(mask, width: dimensions.width, height: dimensions.height, validatingTiles: validatingTiles)
            return nil
        }
        let payload = try mask.onlyChild(name)
        guard payload.children.isEmpty else { throw RasterError.malformedRaster }
        let parameters = ProceduralParameters(kind: kind, data: payload.payload, randomSeed: randomSeed)
        try Self.validate(parameters)
        return parameters
    }

    /// Creates native v3 procedural roots with a shared Gray8 header and empty Blk.
    /// Seed zero is the native undithered mode, represented by an absent RandSeed.
    public static func proceduralMasks(_ masks: [ProceduralMask], maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        guard let first = masks.first, masks.count <= Int(Int32.max) else { throw RasterError.malformedRaster }
        var ids = Set<UUID>(), roots: [Chunk] = []
        for mask in masks {
            try validate(mask, maximumPixels: maximumPixels)
            guard mask.width == first.width, mask.height == first.height else { throw RasterError.unsupportedRaster }
            guard ids.insert(mask.id).inserted else { throw ArchiveError.duplicateMaskID }
            roots.append(proceduralRoot(mask, index: UInt32(roots.count)))
        }
        let header = [UInt32(roots.count), UInt32(first.width), UInt32(first.height), 12, 0, 0]
            .reduce(into: Data()) { $0.append(uint32Data($1)) }
        let container = chunk("XCon", Data([0xbe, 0xba, 0xfe, 0xca, 0, 2]), flags: 0xc0, alignment: 0x42,
                              children: [chunk("TYPE", Data("CaptureOne Mask".utf8), flags: 0xc0, alignment: 0),
                                         chunk("VER", Data([3, 0]), alignment: 0),
                                         chunk("MaskInfo", children: [chunk("Hdr", header)] + roots),
                                         try blockPack([])])
        return try NativeMaskArchive(data: container.encoded())
    }

    /// Changes/adds one root, preserving other roots, old blocks, type-1 userdata
    /// and CompParam verbatim. Unsupported or corrupt targets are never flattened.
    /// A fresh root may inherit validated source userdata/composition metadata;
    /// its UUID, index, geometry, type and seed are always those of the new mask.
    /// Existing roots retain their own metadata, not another root's metadata.
    public func settingProceduralMask(_ mask: ProceduralMask, copyingMetadataFrom sourceID: UUID? = nil,
                                      maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        try Self.validate(mask, maximumPixels: maximumPixels)
        let dimensions = try proceduralDimensions()
        guard mask.width == dimensions.width, mask.height == dimensions.height else { throw RasterError.unsupportedRaster }
        let infoIndex = try root.onlyChildIndex("MaskInfo")
        var info = root.children[infoIndex]
        if let rootIndex = masks.firstIndex(where: { $0.id == mask.id }) {
            guard sourceID == nil || sourceID == mask.id else { throw ArchiveError.invalidReplacementID }
            let old = try proceduralParameters(for: mask.id)
            if old == mask.parameters { return self }
            let index = info.children.indices.filter { info.children[$0].isNamed("MaskIndex") }[rootIndex]
            var changed = info.children[index]
            let removed = ["Map", "ConstantFill", "LinearGradient", "RadialGradient", "RandSeed"]
            changed.children.removeAll { child in removed.contains(where: child.isNamed) }
            let typeIndex = try changed.onlyChildIndex("MaskType")
            changed.children[typeIndex].payload = Self.uint32Data(mask.parameters.kind.rawValue)
            changed.children[typeIndex] = changed.children[typeIndex].rebuilt()
            if let seed = Self.seedChunk(mask.parameters.randomSeed) {
                changed.children.insert(seed, at: try changed.onlyChildIndex("CompParam"))
            }
            changed.children.append(Self.chunk(mask.parameters.chunkName, mask.parameters.data))
            info.children[index] = changed.rebuilt()
        } else {
            if Self.contains(mask.id, in: masks) { throw ArchiveError.submaskSelectionUnsupported(mask.id) }
            guard masks.count < Int(Int32.max) else { throw RasterError.pixelLimitExceeded }
            var added = Self.proceduralRoot(mask, index: UInt32(masks.count))
            if let sourceID {
                // This also validates drawing maps without allocating full coverage
                // and rejects missing/nested/unsupported/corrupt source semantics.
                _ = try proceduralParameters(for: sourceID)
                guard let sourceIndex = masks.firstIndex(where: { $0.id == sourceID }) else {
                    throw ArchiveError.maskNotFound(sourceID)
                }
                let source = info.children.filter { $0.isNamed("MaskIndex") }[sourceIndex]
                var user = try source.onlyChild("UserInfo")
                let idIndex = try user.onlyChildIndex("Info")
                // Fixed-width UUID replacement retains userdata framing exactly;
                // opaque Name bytes (including UUID-shaped decoys) are untouched.
                user.children[idIndex].payload = Data(mask.id.uuidString.utf8)
                added.children[try added.onlyChildIndex("UserInfo")] = user
                added.children[try added.onlyChildIndex("CompParam")] = try source.onlyChild("CompParam")
            }
            info.children.append(added)
            let headerIndex = try info.onlyChildIndex("Hdr")
            info.children[headerIndex].payload = Self.uint32Data(UInt32(masks.count + 1)) + info.children[headerIndex].payload.dropFirst(4)
            info.children[headerIndex] = info.children[headerIndex].rebuilt()
        }
        // Check the retained block table without decoding unrelated/unknown tiles.
        _ = try rasterBlocks()
        var copy = root
        copy.children[infoIndex] = info.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    private func proceduralDimensions() throws -> (width: Int, height: Int) {
        let header = try root.onlyChild("MaskInfo").onlyChild("Hdr")
        guard header.children.isEmpty, header.payload.count == 24 else { throw RasterError.malformedRaster }
        func word(_ offset: Int) throws -> UInt32 {
            try Self.uint32(Data(header.payload.dropFirst(offset).prefix(4)))
        }
        guard try word(12) == 12, try word(16) == 0, try word(20) == 0 else { throw RasterError.unsupportedRaster }
        let width = Int(try word(4)), height = Int(try word(8))
        guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max) else {
            throw RasterError.malformedRaster
        }
        return (width, height)
    }

    private static func validate(_ parameters: ProceduralParameters) throws {
        // Reuse the proven payload/finite/coefficient checks without allocating a
        // full raster or duplicating procedural math. Raw bytes remain untouched.
        _ = try parameters.raster(width: 1, height: 1, maximumPixels: 1)
    }

    private static func validate(_ mask: ProceduralMask, maximumPixels: Int) throws {
        guard mask.width > 0, mask.height > 0, mask.width <= Int(Int32.max), mask.height <= Int(Int32.max) else {
            throw RasterError.malformedRaster
        }
        let (count, overflow) = mask.width.multipliedReportingOverflow(by: mask.height)
        guard !overflow, maximumPixels > 0, count <= maximumPixels else { throw RasterError.pixelLimitExceeded }
        try validate(mask.parameters)
    }

    private static func seedChunk(_ seed: UInt32) -> Chunk? {
        seed == 0 ? nil : chunk("RandSeed", Data([1, 0, 0, 0]) + uint32Data(seed))
    }

    private static func proceduralRoot(_ mask: ProceduralMask, index: UInt32) -> Chunk {
        let user = chunk("UserInfo", children: [chunk("Info", Data(mask.id.uuidString.utf8)), chunk("Name", mask.nameData)])
        var children = [user, chunk("MaskType", uint32Data(mask.parameters.kind.rawValue))]
        if let seed = seedChunk(mask.parameters.randomSeed) { children.append(seed) }
        let comp = [UInt32(1), 0x3f800000, 0, 0].reduce(into: Data()) { $0.append(uint32Data($1)) }
        children.append(chunk("CompParam", comp))
        children.append(chunk(mask.parameters.chunkName, mask.parameters.data))
        return chunk("MaskIndex", uint32Data(index), children: children)
    }

    /// Validate drawing references/tiles without allocating image-sized coverage.
    private func validateDrawingMap(_ mask: Chunk, width: Int, height: Int, validatingTiles: Bool = true) throws {
        let maps = mask.children.filter { $0.isNamed("Map") }
        guard maps.count <= 1 else { throw RasterError.malformedRaster }
        let blocks = try rasterBlocks()
        guard let map = maps.first else { return }
        guard map.children.isEmpty else { throw RasterError.malformedRaster }
        let bytes = Array(map.payload)
        let (tiles, overflow) = ((width + 63) / 64).multipliedReportingOverflow(by: (height + 63) / 64)
        guard !overflow, tiles <= bytes.count else { throw RasterError.malformedRaster }
        var position = 0, lastBlock = 0
        var checked = Set<Int>()
        func byte() throws -> UInt8 {
            guard position < bytes.count else { throw RasterError.malformedRaster }
            defer { position += 1 }
            return bytes[position]
        }
        for _ in 0..<tiles {
            let tag = try byte()
            switch tag {
            case 0: _ = try byte()
            case 1: break
            case 8...11:
                var block = lastBlock + 1
                if tag != 8 {
                    var value: UInt32 = 0
                    for _ in 0..<Int(tag - 7) { value = (value << 8) | UInt32(try byte()) }
                    guard value <= UInt32(Int32.max) else { throw RasterError.malformedRaster }
                    block = Int(value)
                }
                guard blocks.indices.contains(block) else { throw RasterError.malformedRaster }
                if validatingTiles, checked.insert(block).inserted { _ = try NativeMaskTileDecoder.decode(blocks[block]) }
                lastBlock = block
            default: throw RasterError.unsupportedRaster
            }
        }
        guard position == bytes.count else { throw RasterError.malformedRaster }
    }

    /// Decodes drawing coverage or evaluates a supported procedural root over
    /// one full-image rectangle. Native procedural dithering is request-dependent;
    /// independently requested tiles/point samples need not have identical bytes.
    /// Native v3 MaskInfo header, parse_single_buffer Map (0x1274120), and
    /// parse_blk (0x1270960) share 64x64 Gray8 blocks across all roots.
    public func raster(for maskID: UUID, maximumPixels: Int = 64 * 1024 * 1024) throws -> Raster {
        try raster(for: maskID, maximumPixels: maximumPixels, includingCachedLuma: false)
    }

    private func raster(for maskID: UUID, maximumPixels: Int, includingCachedLuma: Bool) throws -> Raster {
        let info = try root.onlyChild("MaskInfo")
        let header = Array(try info.onlyChild("Hdr").payload)
        func word(_ offset: Int) -> UInt32 {
            (0..<4).reduce(0) { $0 | UInt32(header[offset + $1]) << ($1 * 8) }
        }
        guard word(12) == 12, word(16) == 0, word(20) == 0 else { throw RasterError.unsupportedRaster }
        let width = Int(word(4)), height = Int(word(8))
        guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max) else {
            throw RasterError.malformedRaster
        }
        let (count, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, maximumPixels > 0, count <= maximumPixels else { throw RasterError.pixelLimitExceeded }
        let roots = info.children.filter { $0.isNamed("MaskIndex") }
        guard let index = masks.firstIndex(where: { $0.id == maskID }) else {
            // The original's loader materializes only the TOP-LEVEL masks as
            // selectable handles: IC_MaskLoad64 + IC_GetNextMask enumerate the
            // retained roots and the type-255 compound root, never the
            // nested components (the `composite ... list` probe on an
            // authored compound shows the two primitives and the root alone),
            // so a component UUID is refused exactly like this.
            if Self.contains(maskID, in: masks) { throw ArchiveError.submaskSelectionUnsupported(maskID) }
            throw ArchiveError.maskNotFound(maskID)
        }
        let mask = roots[index]
        let type = try Self.uint32(mask.onlyChild("MaskType").payload)
        let proceduralName: String?
        switch type {
        case 0: proceduralName = nil
        case 1: proceduralName = "ConstantFill"
        case 3: proceduralName = "LinearGradient"
        case 4: proceduralName = "RadialGradient"
        case 257 where includingCachedLuma: proceduralName = nil
        default: throw RasterError.unsupportedRaster
        }
        let accepted = ["UserInfo", "MaskType", "CompParam", "RandSeed", proceduralName ?? "Map"]
            + (includingCachedLuma ? ["LumaRange"] : [])
        guard mask.children.allSatisfy({ child in accepted.contains(where: child.isNamed) }) else {
            // The clone/heal cover leg is now MEASURED (the geometry oracle's
            // cover-deposit golden): the engine's IC_MaskCompositeBuild refuses
            // a cover operand in every position with status 4, and this reader
            // refuses the same shape. The remaining unknowns (face/luma and
            // ZoneBlk-child semantics) must not be ignored or replaced with
            // empty coverage - they stay explicit failures until measured.
            throw RasterError.unsupportedRaster
        }
        let seeds = mask.children.filter { $0.isNamed("RandSeed") }
        guard seeds.count <= 1 else { throw RasterError.malformedRaster }
        var randomSeed: UInt32 = 0
        // TODO(native lifecycle parity): parse_single_buffer calls Make*Gradient,
        // which can replace a loaded RandSeed with the transient cacheID
        // (0x1256814...6820 / 0x125782c...7838). Evaluate the serialized effective
        // seed deterministically here; native cache-allocation/load-order effects
        // require a separate document-lifecycle oracle, not guessed global state.
        if let seed = seeds.first {
            // parse_single_buffer 0x127434c...4388: UInt16 version, then
            // reserved UInt16 and UInt32 seed. Unknown versions fail closed.
            let bytes = Array(seed.payload)
            guard bytes.count == 8 else { throw RasterError.malformedRaster }
            guard bytes[0] == 1, bytes[1] == 0 else { throw RasterError.unsupportedRaster }
            randomSeed = try Self.uint32(Data(bytes[4..<8]))
        }
        if let name = proceduralName {
            let parameters = try mask.onlyChild(name).payload
            let pixels: [UInt8]
            switch type {
            case 1:
                pixels = try NativeParametricMaskRasterizer.constant(parameters: parameters, width: width, height: height,
                                                                   maximumPixels: maximumPixels)
            case 3:
                pixels = try NativeParametricMaskRasterizer.linear(parameters: parameters, width: width, height: height,
                                                                 randomSeed: randomSeed, maximumPixels: maximumPixels)
            default:
                pixels = try NativeParametricMaskRasterizer.radial(parameters: parameters, width: width, height: height,
                                                                 randomSeed: randomSeed, maximumPixels: maximumPixels)
            }
            return Raster(width: width, height: height, pixels: pixels)
        }
        let maps = mask.children.filter { $0.isNamed("Map") }
        guard maps.count <= 1 else { throw RasterError.malformedRaster }
        let blocks = try rasterBlocks()
        var pixels = Array(repeating: UInt8(0), count: count)
        // Native saves omit Map entirely for a newly created empty drawing mask.
        guard let map = maps.first else { return Raster(width: width, height: height, pixels: pixels) }
        let bytes = Array(map.payload)
        var position = 0, lastConstant: UInt8 = 0, lastBlock = 0
        var decoded: [Int: [UInt8]] = [:]
        func byte() throws -> UInt8 {
            guard position < bytes.count else { throw RasterError.malformedRaster }
            defer { position += 1 }
            return bytes[position]
        }
        let columns = (width + 63) / 64, rows = (height + 63) / 64
        for y in 0..<rows {
            for x in 0..<columns {
                let tag = try byte()
                let tile: [UInt8]?
                switch tag {
                case 0: lastConstant = try byte(); tile = nil
                case 1: tile = nil
                case 8...11:
                    let block: Int
                    if tag == 8 { block = lastBlock + 1 } else {
                        var value: UInt32 = 0
                        for _ in 0..<Int(tag - 7) { value = (value << 8) | UInt32(try byte()) }
                        guard value <= UInt32(Int32.max) else { throw RasterError.malformedRaster }
                        block = Int(value)
                    }
                    guard blocks.indices.contains(block) else { throw RasterError.malformedRaster }
                    if decoded[block] == nil { decoded[block] = try NativeMaskTileDecoder.decode(blocks[block]) }
                    tile = decoded[block]!
                    lastBlock = block
                default: throw RasterError.unsupportedRaster
                }
                for row in 0..<min(64, height - y * 64) {
                    let start = (y * 64 + row) * width + x * 64
                    for column in 0..<min(64, width - x * 64) {
                        pixels[start + column] = tile?[row * 64 + column] ?? lastConstant
                    }
                }
            }
        }
        guard position == bytes.count else { throw RasterError.malformedRaster }
        return Raster(width: width, height: height, pixels: pixels)
    }

    /// The shared drawing block table in file order. Package-level for
    /// block-parity tooling: native tile-allocation laws are proven by
    /// comparing the retained blocks, not only the decoded rasters.
    package func rasterBlocks() throws -> [Data] {
        let packs = root.children.filter { $0.isNamed("Blk") }
        guard packs.count == 1 else { throw RasterError.unsupportedRaster }
        let pack = packs[0]
        let header = try pack.onlyChild("Hdr").payload
        guard header.count == 16 else { throw RasterError.malformedRaster }
        let count = Int(try Self.uint32(Data(header.prefix(4))))
        let index = Array(try pack.onlyChild("Idx").payload)
        let data = try pack.onlyChild("dat").payload
        guard count <= index.count / 2, index.count == count * 2 else { throw RasterError.malformedRaster }
        var offset = 0
        var result: [Data] = []
        for block in 0..<count {
            let length = Int(index[block * 2]) | Int(index[block * 2 + 1]) << 8
            guard length > 1, length <= data.count - offset else { throw RasterError.malformedRaster }
            result.append(Data(data.dropFirst(offset).prefix(length)))
            offset += length
        }
        guard offset == data.count else { throw RasterError.malformedRaster }
        return result
    }

    private static func contains(_ id: UUID, in masks: [Mask]) -> Bool {
        masks.contains { $0.id == id || contains(id, in: $0.submasks) }
    }

    /// Creates a genuine native v3 drawing pack; all roots share the image dimensions.
    /// Constant tiles use Map entries; nonconstant tiles use native raw/RLE blocks.
    /// No proprietary engine is linked into this writer.
    public static func drawingMasks(_ drawings: [DrawingMask], maximumPixels: Int = 64 * 1024 * 1024,
                                    coverType: UInt32? = nil) throws -> NativeMaskArchive {
        if let coverType {
            // A repair layer owns exactly one root. The fresh zero-arrow Cover
            // is the measured native empty state saved before any stroke
            // (COVER_NOTES: version 2, mask index, type, count 0).
            guard drawings.count == 1, coverType == 1 || coverType == 2 else { throw RasterError.unsupportedRaster }
        }
        guard let first = drawings.first, drawings.count <= Int(Int32.max) else { throw RasterError.malformedRaster }
        try validate(first.raster, maximumPixels: maximumPixels)
        var ids = Set<UUID>(), blocks: [Data] = [], roots: [Chunk] = []
        for drawing in drawings {
            try validate(drawing.raster, maximumPixels: maximumPixels)
            guard drawing.raster.width == first.raster.width, drawing.raster.height == first.raster.height else {
                throw RasterError.unsupportedRaster
            }
            guard ids.insert(drawing.id).inserted else { throw ArchiveError.duplicateMaskID }
            let map = try drawingMap(drawing.raster, blocks: &blocks, zeroPadEdges: drawing.zeroPadEdges)
            let user = chunk("UserInfo", children: [chunk("Info", Data(drawing.id.uuidString.utf8)), chunk("Name", drawing.nameData)])
            let parameters = [UInt32(1), 0x3f800000, 0, 0].reduce(into: Data()) { $0.append(uint32Data($1)) }
            var children = [user, chunk("MaskType", uint32Data(0)), chunk("CompParam", parameters)]
            if let map { children.append(chunk("Map", map, alignment: 0)) }
            if let coverType { children.append(coverChunk(type: coverType, index: roots.count)) }
            roots.append(chunk("MaskIndex", uint32Data(UInt32(roots.count)), children: children))
        }
        let header = [UInt32(roots.count), UInt32(first.raster.width), UInt32(first.raster.height), 12, 0, 0]
            .reduce(into: Data()) { $0.append(uint32Data($1)) }
        let container = chunk("XCon", Data([0xbe, 0xba, 0xfe, 0xca, 0, 2]), flags: 0xc0, alignment: 0x42,
                              children: [chunk("TYPE", Data("CaptureOne Mask".utf8), flags: 0xc0, alignment: 0),
                                         chunk("VER", Data([3, 0]), alignment: 0),
                                         chunk("MaskInfo", children: [chunk("Hdr", header)] + roots),
                                         try blockPack(blocks)])
        return try NativeMaskArchive(data: container.encoded())
    }

    /// Changes/adds one drawing root (rasterizing a supported procedural root on
    /// a pixel change) without rewriting any other root's identity or
    /// raster references. Existing unknown/root/retouch data and old blocks survive.
    /// The caller must handle shared SQL ownership before changing a referenced UUID.
    public func settingDrawingMask(_ drawing: DrawingMask, copyingMetadataFrom sourceID: UUID? = nil,
                                   maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        try settingDrawingMask(drawing, copyingMetadataFrom: sourceID, maximumPixels: maximumPixels,
                               coveringStroke: false) ?? self
    }

    /// Replaces one compound component's drawing raster in place. The child's
    /// UUID, name, CompParam record, list position and every other byte of the
    /// pack are preserved; only the child's drawing map and the shared block
    /// table change. This is the archive-side half of the measured native
    /// component-editing loop (see COMPOSITE_NOTES.md "Component editing"):
    /// the original strokes the selected component's source and re-composes,
    /// and the composition reads the component copies stored inside the root,
    /// so an app edit must rewrite the child's raster directly. Only a drawing
    /// child can be edited (procedural/Luma/Cover children keep their own
    /// paths), and the new raster must match the child's current dimensions;
    /// no resampling is invented here. Unreferenced old blocks are retained:
    /// the port's save keeps the shared table, and compaction is proven-only.
    public func settingComponentRaster(_ raster: Raster, for componentID: UUID, in rootID: UUID,
                                       maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        try Self.validate(raster, maximumPixels: maximumPixels)
        guard let composite = try compositeMask(for: rootID, maximumPixels: maximumPixels),
              let component = composite.components.first(where: { $0.id == componentID }) else {
            throw ArchiveError.maskNotFound(componentID)
        }
        let current = try component.archive.raster(for: componentID, maximumPixels: maximumPixels)
        guard current.width == raster.width, current.height == raster.height else {
            throw RasterError.unsupportedRaster
        }
        if current == raster { return self }
        let child = try maskChunk(for: componentID, containingRootID: rootID)
        guard try Self.uint32(child.onlyChild("MaskType").payload) == 0,
              child.children.contains(where: { $0.isNamed("Map") }) else {
            throw RasterError.unsupportedRaster
        }
        var copy = root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        var info = copy.children[infoIndex]
        guard let rootIndex = try info.children.firstIndex(where: {
            guard $0.isNamed("MaskIndex") else { return false }
            return try Self.maskID($0.onlyChild("UserInfo").onlyChild("Info")) == rootID
        }), try Self.uint32(info.children[rootIndex].onlyChild("MaskType").payload) == 255 else {
            throw ArchiveError.maskNotFound(rootID)
        }
        var rootChunk = info.children[rootIndex]
        let compositeIndex = try rootChunk.onlyChildIndex("CompositeMask")
        var compositeChunk = rootChunk.children[compositeIndex]
        guard let childIndex = try compositeChunk.children.firstIndex(where: {
            guard $0.isNamed("MaskIndex") else { return false }
            return try Self.maskID($0.onlyChild("UserInfo").onlyChild("Info")) == componentID
        }) else { throw ArchiveError.maskNotFound(componentID) }
        var updated = compositeChunk.children[childIndex]
        var blocks = try rasterBlocks()
        guard let map = try Self.drawingMap(raster, blocks: &blocks, zeroPadEdges: false) else {
            throw RasterError.malformedRaster
        }
        updated.children.removeAll { $0.isNamed("Map") }
        updated.children.append(Self.chunk("Map", map, alignment: 0))
        compositeChunk.children[childIndex] = updated.rebuilt()
        rootChunk.children[compositeIndex] = compositeChunk.rebuilt()
        info.children[rootIndex] = rootChunk.rebuilt()
        copy.children[infoIndex] = info.rebuilt()
        let blockIndex = try copy.onlyChildIndex("Blk")
        let replacement = try Self.blockPack(blocks)
        var pack = copy.children[blockIndex]
        for name in ["Hdr", "Idx", "dat"] {
            let index = try pack.onlyChildIndex(name)
            let payload = try replacement.onlyChild(name).payload
            pack.children[index].payload = name == "Hdr"
                ? Data(payload.prefix(4)) + pack.children[index].payload.dropFirst(4)
                : payload
            pack.children[index] = pack.children[index].rebuilt()
        }
        copy.children[blockIndex] = pack.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    /// Converts one compound component's PROCEDURAL child copy into a drawing
    /// child with its evaluated coverage - the archive-side half of the measured
    /// `maskByRasterizingMask:` on the selected submask (ImageProcessing
    /// 0x4960: the engine rasterize plus the reload with the AI metadata
    /// stripped). The child's UUID, name, CompParam record, list position and
    /// every other component stay untouched; only the child's own type,
    /// parameter payload and drawing map change, so the recomposed root's
    /// coverage is byte-identical to the procedural evaluation. A drawing (or
    /// any non-procedural) child is returned unchanged: it is already raster.
    public func rasterizingComponent(_ componentID: UUID, in rootID: UUID,
                                      maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        let child = try maskChunk(for: componentID, containingRootID: rootID)
        let type = try Self.uint32(child.onlyChild("MaskType").payload)
        guard [1, 3, 4].contains(type) else { return self }
        // The evaluated coverage at the archive's own dimensions, exactly like
        // the native reload after the rasterize.
        let view = try projectingPrimitive(child)
        let raster = try view.raster(for: componentID, maximumPixels: maximumPixels)
        var converted = child
        converted.children.removeAll {
            $0.isNamed("ConstantFill") || $0.isNamed("LinearGradient") || $0.isNamed("RadialGradient")
                || $0.isNamed("RandSeed")
        }
        // The rasterized reload keeps the identity and the composition record
        // only; anything else on a procedural child is not a drawing's shape.
        guard converted.children.allSatisfy({ ["UserInfo", "MaskType", "CompParam"].contains(where: $0.isNamed) }) else {
            throw RasterError.unsupportedRaster
        }
        let typeIndex = try converted.onlyChildIndex("MaskType")
        converted.children[typeIndex].payload = Self.uint32Data(0)
        var blocks = try rasterBlocks()
        guard let map = try Self.drawingMap(raster, blocks: &blocks, zeroPadEdges: false) else {
            throw RasterError.malformedRaster
        }
        converted.children.append(Self.chunk("Map", map, alignment: 0))
        var copy = root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        var info = copy.children[infoIndex]
        guard let rootIndex = try info.children.firstIndex(where: {
            guard $0.isNamed("MaskIndex") else { return false }
            return try Self.maskID($0.onlyChild("UserInfo").onlyChild("Info")) == rootID
        }), try Self.uint32(info.children[rootIndex].onlyChild("MaskType").payload) == 255 else {
            throw ArchiveError.maskNotFound(rootID)
        }
        var rootChunk = info.children[rootIndex]
        let compositeIndex = try rootChunk.onlyChildIndex("CompositeMask")
        var compositeChunk = rootChunk.children[compositeIndex]
        guard let childIndex = try compositeChunk.children.firstIndex(where: {
            guard $0.isNamed("MaskIndex") else { return false }
            return try Self.maskID($0.onlyChild("UserInfo").onlyChild("Info")) == componentID
        }) else { throw ArchiveError.maskNotFound(componentID) }
        compositeChunk.children[childIndex] = converted.rebuilt()
        rootChunk.children[compositeIndex] = compositeChunk.rebuilt()
        info.children[rootIndex] = rootChunk.rebuilt()
        copy.children[infoIndex] = info.rebuilt()
        let blockIndex = try copy.onlyChildIndex("Blk")
        let replacement = try Self.blockPack(blocks)
        var pack = copy.children[blockIndex]
        for name in ["Hdr", "Idx", "dat"] {
            let index = try pack.onlyChildIndex(name)
            let payload = try replacement.onlyChild(name).payload
            pack.children[index].payload = name == "Hdr"
                ? Data(payload.prefix(4)) + pack.children[index].payload.dropFirst(4)
                : payload
            pack.children[index] = pack.children[index].rebuilt()
        }
        copy.children[blockIndex] = pack.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    /// Converts one compound component's cached-LUMA (type-257) child copy into
    /// a drawing child with the SUPPLIED coverage - the archive-side half of the
    /// measured compound deposit leg (AppCoreShared addMask 0x1cc000..0x1cc044:
    /// the layer mask's isComposite routes the flattened deposit result to
    /// maskByReplacingComponent:withComponent:, and the flat - a type-0 drawing
    /// that inherited the child's UUID and name - REPLACES the selected child).
    /// The compile takes the 257 operand DIRECTLY (the oracle's luma-deposit
    /// golden: IC_MaskCompositeBuild accepts it and the rasterize destroys the
    /// 257), so the child converts only at the deposit, never before, and the
    /// supplied raster is the flattened blend - already maximum/subtracted over
    /// the cached coverage. The child's UUID, name, CompParam record, list
    /// position and every other component stay untouched; only the child's own
    /// type, the LumaRange parameters payload and the drawing map change. A
    /// non-luma child is refused: a drawing child takes settingComponentRaster,
    /// a procedural child takes rasterizingComponent.
    public func convertingComponentRaster(_ raster: Raster, for componentID: UUID, in rootID: UUID,
                                          maximumPixels: Int = 64 * 1024 * 1024) throws -> NativeMaskArchive {
        try Self.validate(raster, maximumPixels: maximumPixels)
        let dimensions = try proceduralDimensions()
        guard raster.width == dimensions.width, raster.height == dimensions.height else {
            throw RasterError.unsupportedRaster
        }
        var converted = try maskChunk(for: componentID, containingRootID: rootID)
        guard try Self.uint32(converted.onlyChild("MaskType").payload) == 257 else {
            throw RasterError.unsupportedRaster
        }
        converted.children.removeAll { $0.isNamed("LumaRange") || $0.isNamed("Map") }
        // The flattened replacement keeps the identity and the composition
        // record only; anything else on a cached-Luma child is not a
        // drawing's shape.
        guard converted.children.allSatisfy({ ["UserInfo", "MaskType", "CompParam"].contains(where: $0.isNamed) }) else {
            throw RasterError.unsupportedRaster
        }
        let typeIndex = try converted.onlyChildIndex("MaskType")
        converted.children[typeIndex].payload = Self.uint32Data(0)
        var blocks = try rasterBlocks()
        guard let map = try Self.drawingMap(raster, blocks: &blocks, zeroPadEdges: false) else {
            throw RasterError.malformedRaster
        }
        converted.children.append(Self.chunk("Map", map, alignment: 0))
        var copy = root
        let infoIndex = try copy.onlyChildIndex("MaskInfo")
        var info = copy.children[infoIndex]
        guard let rootIndex = try info.children.firstIndex(where: {
            guard $0.isNamed("MaskIndex") else { return false }
            return try Self.maskID($0.onlyChild("UserInfo").onlyChild("Info")) == rootID
        }), try Self.uint32(info.children[rootIndex].onlyChild("MaskType").payload) == 255 else {
            throw ArchiveError.maskNotFound(rootID)
        }
        var rootChunk = info.children[rootIndex]
        let compositeIndex = try rootChunk.onlyChildIndex("CompositeMask")
        var compositeChunk = rootChunk.children[compositeIndex]
        guard let childIndex = try compositeChunk.children.firstIndex(where: {
            guard $0.isNamed("MaskIndex") else { return false }
            return try Self.maskID($0.onlyChild("UserInfo").onlyChild("Info")) == componentID
        }) else { throw ArchiveError.maskNotFound(componentID) }
        compositeChunk.children[childIndex] = converted.rebuilt()
        rootChunk.children[compositeIndex] = compositeChunk.rebuilt()
        info.children[rootIndex] = rootChunk.rebuilt()
        copy.children[infoIndex] = info.rebuilt()
        let blockIndex = try copy.onlyChildIndex("Blk")
        let replacement = try Self.blockPack(blocks)
        var pack = copy.children[blockIndex]
        for name in ["Hdr", "Idx", "dat"] {
            let index = try pack.onlyChildIndex(name)
            let payload = try replacement.onlyChild(name).payload
            pack.children[index].payload = name == "Hdr"
                ? Data(payload.prefix(4)) + pack.children[index].payload.dropFirst(4)
                : payload
            pack.children[index] = pack.children[index].rebuilt()
        }
        copy.children[blockIndex] = pack.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    private func settingDrawingMask(_ drawing: DrawingMask, copyingMetadataFrom sourceID: UUID?,
                                    maximumPixels: Int, coveringStroke: Bool) throws -> NativeMaskArchive? {
        try Self.validate(drawing.raster, maximumPixels: maximumPixels)
        let infoIndex = try root.onlyChildIndex("MaskInfo")
        let headerIndex = try root.children[infoIndex].onlyChildIndex("Hdr")
        let header = root.children[infoIndex].children[headerIndex].payload
        guard try Self.uint32(Data(header.dropFirst(12).prefix(4))) == 12,
              header.suffix(8).allSatisfy({ $0 == 0 }) else { throw RasterError.unsupportedRaster }
        guard try Self.uint32(Data(header.dropFirst(4).prefix(4))) == UInt32(drawing.raster.width),
              try Self.uint32(Data(header.dropFirst(8).prefix(4))) == UInt32(drawing.raster.height) else {
            // TODO(native parity): image/mask coordinate transforms and resampling;
            // changing the common dimensions would reinterpret every retained root.
            throw RasterError.unsupportedRaster
        }
        let existing = masks.first(where: { $0.id == drawing.id })
        if existing != nil {
            guard sourceID == nil || sourceID == drawing.id else { throw ArchiveError.invalidReplacementID }
            let old = try coveringStroke
                ? coveredDrawingRaster(for: drawing.id, maximumPixels: maximumPixels)
                : raster(for: drawing.id, maximumPixels: maximumPixels)
            if old == drawing.raster {
                if coveringStroke { return nil }
                // Explicit Rasterize still changes a procedural root's TYPE.
                // Already-drawing sources use native CopyLocked, preserving even
                // unusual allocation flags rather than canonicalizing a no-op.
                if !drawing.zeroPadEdges { return self }
                if try proceduralParameters(for: drawing.id) == nil { return self }
            }
        } else if Self.contains(drawing.id, in: masks) {
            throw ArchiveError.submaskSelectionUnsupported(drawing.id)
        } else if coveringStroke {
            throw ArchiveError.maskNotFound(drawing.id)
        }
        var copy = root
        var info = copy.children[infoIndex]
        var blocks = try rasterBlocks()
        // The native save REBUILDS the block table from the retained maps:
        // blocks referenced only by the replaced root's discarded map are
        // dropped (2 -> 3, not 2 -> 4). Compaction is proven-only: any
        // unknown top-level chunk or unparsable map keeps the whole table.
        let replacedIndex = try existing != nil
            ? info.children.firstIndex { child in
                guard child.isNamed("MaskIndex") else { return false }
                return try Self.maskID(child.onlyChild("UserInfo").onlyChild("Info")) == drawing.id
            }
            : nil
        if existing != nil, replacedIndex == nil { throw ArchiveError.maskNotFound(drawing.id) }
        try Self.compactingDrawingBlocks(&blocks, container: copy, info: &info, replacing: replacedIndex,
                                         width: drawing.raster.width, height: drawing.raster.height)
        let map = try Self.drawingMap(drawing.raster, blocks: &blocks, zeroPadEdges: drawing.zeroPadEdges)
        if existing != nil {
            let index = replacedIndex!
            // A changed procedural mask becomes a drawing, not a procedural
            // root with an ignored Map. Unchanged pixels returned above retain
            // their editable parameters. App persistence normally uses a new
            // UUID instead, preserving the old procedural root for Undo/Redo.
            let rasterized = ["Map", "ConstantFill", "LinearGradient", "RadialGradient", "RandSeed"]
            info.children[index].children.removeAll { child in rasterized.contains(where: child.isNamed) }
            let typeIndex = try info.children[index].onlyChildIndex("MaskType")
            info.children[index].children[typeIndex].payload = Self.uint32Data(0)
            if let map {
                let chunk = Self.chunk("Map", map, alignment: 0)
                if coveringStroke {
                    let coverIndex = try info.children[index].onlyChildIndex("Cover")
                    info.children[index].children.insert(chunk, at: coverIndex)
                } else {
                    info.children[index].children.append(chunk)
                }
            }
            // Keep the existing type-1 data (not a SQL layer name).
            info.children[index] = info.children[index].rebuilt()
        } else {
            guard masks.count < Int(Int32.max) else { throw RasterError.pixelLimitExceeded }
            let user = Self.chunk("UserInfo", children: [Self.chunk("Info", Data(drawing.id.uuidString.utf8)), Self.chunk("Name", drawing.nameData)])
            let parameters = [UInt32(1), 0x3f800000, 0, 0].reduce(into: Data()) { $0.append(Self.uint32Data($1)) }
            var children = [user, Self.chunk("MaskType", Self.uint32Data(0)), Self.chunk("CompParam", parameters)]
            if let map { children.append(Self.chunk("Map", map, alignment: 0)) }
            if let sourceID {
                _ = try proceduralParameters(for: sourceID)
                guard let sourceIndex = masks.firstIndex(where: { $0.id == sourceID }) else {
                    throw ArchiveError.maskNotFound(sourceID)
                }
                let source = info.children.filter { $0.isNamed("MaskIndex") }[sourceIndex]
                var user = try source.onlyChild("UserInfo")
                user.children[try user.onlyChildIndex("Info")].payload = Data(drawing.id.uuidString.utf8)
                children[0] = user
                children[2] = try source.onlyChild("CompParam")
            }
            let newRoot = Self.chunk("MaskIndex", Self.uint32Data(UInt32(masks.count)), children: children)
            info.children.append(newRoot)
            info.children[headerIndex].payload = Self.uint32Data(UInt32(masks.count + 1)) + header.dropFirst(4)
        }
        copy.children[infoIndex] = info.rebuilt()
        let blockIndex = try copy.onlyChildIndex("Blk")
        let replacement = try Self.blockPack(blocks)
        var pack = copy.children[blockIndex]
        for name in ["Hdr", "Idx", "dat"] {
            let index = try pack.onlyChildIndex(name)
            let payload = try replacement.onlyChild(name).payload
            pack.children[index].payload = name == "Hdr"
                ? Data(payload.prefix(4)) + pack.children[index].payload.dropFirst(4)
                : payload
            pack.children[index] = pack.children[index].rebuilt()
        }
        copy.children[blockIndex] = pack.rebuilt()
        return try NativeMaskArchive(data: copy.encoded(preservingChildren: true))
    }

    /// Drops blocks that no retained map references anymore. Proven-only:
    /// every top-level chunk must be known, every retained root's maps must
    /// parse, and the ZoneBlk table is untouched (zone maps reference it with
    /// one-based indices, a different law). Any surprise keeps the table.
    private static func compactingDrawingBlocks(_ blocks: inout [Data], container: Chunk, info: inout Chunk,
                                                replacing replacedIndex: Int?,
                                                width: Int, height: Int) throws {
        guard container.children.allSatisfy({ ["TYPE", "VER", "MaskInfo", "Blk", "ZoneBlk"].contains(where: $0.isNamed) }) else { return }
        var retained: Set<Int> = []
        for (index, child) in info.children.enumerated()
        where child.isNamed("MaskIndex") && index != replacedIndex {
            try collectMapReferences(in: child, width: width, height: height, into: &retained)
        }
        guard retained.count < blocks.count, retained.allSatisfy({ $0 < blocks.count }) else { return }
        let survivors = retained.sorted()
        var mapping = [Int: Int](minimumCapacity: blocks.count)
        for (new, old) in survivors.enumerated() { mapping[old] = new }
        let originalCount = blocks.count
        blocks = survivors.map { blocks[$0] }
        for (index, child) in info.children.enumerated()
        where child.isNamed("MaskIndex") && index != replacedIndex {
            var root = child
            var references: Set<Int> = []
            try collectMapReferences(in: root, width: width, height: height, into: &references)
            guard references.contains(where: { mapping[$0] != $0 }) else { continue }
            try remappingMaps(in: &root, width: width, height: height, blockCount: originalCount) { mapping[$0] ?? $0 }
            info.children[index] = root
        }
    }

    /// Collects the Blk table indices a root subtree references. Root maps,
    /// covered maps and composite tile maps share the tag law; the ZoneMap's
    /// Map child is skipped - it indexes the ZoneBlk table one-based.
    private static func collectMapReferences(in chunk: Chunk, width: Int, height: Int,
                                             into references: inout Set<Int>) throws {
        for child in chunk.children {
            if child.isNamed("ZoneMap") { continue }
            if child.isNamed("Map") {
                try collectRootMapReferences(Array(child.payload), width: width, height: height, into: &references)
            } else {
                try collectMapReferences(in: child, width: width, height: height, into: &references)
            }
        }
    }

    /// Map tag 8 is relative to the previous BLOCK, not the previous entry;
    /// constants and repeats leave the block cursor untouched.
    private static func collectRootMapReferences(_ bytes: [UInt8], width: Int, height: Int,
                                                 into references: inout Set<Int>) throws {
        var position = 0, previous = 0
        func byte() throws -> UInt8 {
            guard position < bytes.count else { throw RasterError.malformedRaster }
            defer { position += 1 }
            return bytes[position]
        }
        let tiles = ((width + 63) / 64) * ((height + 63) / 64)
        for _ in 0..<tiles {
            let tag = try byte()
            switch tag {
            case 0: _ = try byte()
            case 1: break
            case 8: previous += 1; references.insert(previous)
            case 9...11:
                var value = 0
                for _ in 0..<(tag - 7) { value = value << 8 | Int(try byte()) }
                previous = value
                references.insert(value)
            default: throw RasterError.malformedRaster
            }
        }
        guard position == bytes.count else { throw RasterError.malformedRaster }
    }

    private static func validate(_ raster: Raster, maximumPixels: Int) throws {
        guard raster.width > 0, raster.height > 0, raster.width <= Int(Int32.max), raster.height <= Int(Int32.max) else {
            throw RasterError.malformedRaster
        }
        let (count, overflow) = raster.width.multipliedReportingOverflow(by: raster.height)
        guard !overflow, maximumPixels > 0, count <= maximumPixels else { throw RasterError.pixelLimitExceeded }
        guard raster.pixels.count == count else { throw RasterError.malformedRaster }
    }

    private static func drawingMap(_ raster: Raster, blocks: inout [Data], zeroPadEdges: Bool = false) throws -> Data? {
        if raster.pixels.allSatisfy({ $0 == 0 }) { return nil }
        var map = Data(), lastConstant: UInt8 = 0, lastBlock = 0
        var blockIndices: [Data: Int] = [:]
        for (index, block) in blocks.enumerated() where blockIndices[block] == nil { blockIndices[block] = index }
        for y in stride(from: 0, to: raster.height, by: 64) {
            for x in stride(from: 0, to: raster.width, by: 64) {
                var tile = Array(repeating: UInt8(0), count: 4096)
                let partial = raster.width - x < 64 || raster.height - y < 64
                var constant: UInt8? = zeroPadEdges && partial ? 0 : raster.pixels[y * raster.width + x]
                for row in 0..<min(64, raster.height - y) {
                    for column in 0..<min(64, raster.width - x) {
                        let pixel = raster.pixels[(y + row) * raster.width + x + column]
                        tile[row * 64 + column] = pixel
                        if pixel != constant { constant = nil }
                    }
                }
                if let constant {
                    if constant == lastConstant { map.append(1) } else { map.append(contentsOf: [0, constant]); lastConstant = constant }
                } else {
                    let encoded = try NativeMaskTileEncoder.encode(tile)
                    let index: Int
                    if let existing = blockIndices[encoded] { index = existing } else {
                        index = blocks.count
                        guard index < Int(Int32.max) else { throw RasterError.pixelLimitExceeded }
                        blocks.append(encoded); blockIndices[encoded] = index
                    }
                    if index == lastBlock + 1 { map.append(8) } else {
                        let width = index <= 0xffff ? 2 : (index <= 0xffffff ? 3 : 4)
                        map.append(UInt8(width + 7))
                        for shift in (0..<width).reversed() { map.append(UInt8(truncatingIfNeeded: index >> (shift * 8))) }
                    }
                    lastBlock = index
                }
            }
        }
        return map
    }

    private static func blockPack(_ blocks: [Data]) throws -> Chunk {
        guard blocks.count <= Int(Int32.max) else { throw RasterError.pixelLimitExceeded }
        var lengths = Data(), bytes = Data()
        for block in blocks {
            guard let length = UInt16(exactly: block.count), length > 1 else { throw RasterError.malformedRaster }
            lengths.append(contentsOf: [UInt8(truncatingIfNeeded: length), UInt8(truncatingIfNeeded: length >> 8)])
            bytes.append(block)
        }
        return chunk("Blk", children: [chunk("Hdr", uint32Data(UInt32(blocks.count)) + Data(repeating: 0, count: 12)),
                                      chunk("Idx", lengths), chunk("dat", bytes, alignment: 0)])
    }

    private static func chunk(_ name: String, _ payload: Data = Data(), flags: UInt8 = 0,
                              alignment: UInt8 = 0x22, children: [Chunk] = []) -> Chunk {
        Chunk(identifier: Data(name.utf8), flags: flags, alignment: alignment,
              prefix: Data(), payload: payload, children: children, suffix: Data())
    }

    /// The native zero-arrow Cover: empty own payload, one 12-byte Hdr leaf
    /// (version, mask index, cover type, arrow count). Flags and alignment
    /// match the original Save64 fixtures; Vec children come only from edits.
    private static func coverChunk(type: UInt32, index: Int) -> Chunk {
        var header = Data([2, 0, UInt8(index & 0xff), UInt8((index >> 8) & 0xff)])
        header.append(uint32Data(type))
        header.append(uint32Data(0))
        return chunk("Cover", children: [chunk("Hdr", header)])
    }

    /// Matches clone option 1's fresh UUID userdata; does not clear type-1 metadata.
    /// The caller must rebind SQL ZMASKUUID using the returned map, not MaskIndex.
    /// This whole-archive helper must not be used to regenerate retouch identities.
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

    /// Clones ordered local-layer roots; each occurrence gets disjoint fresh IDs.
    /// Retouch roots in preservingMaskIDs are additionally retained exactly once,
    /// even when that same source root is also a local clone request. Output roots
    /// are clones in request order, then retained roots in source order.
    /// Only top-level roots are selectable; promoting a submask is not proven.
    /// Global Blk/ZoneBlk and unknown data are retained, not garbage-collected.
    /// Container selection/identity transformation, not composite recomputation.
    public func cloningMasks(
        _ maskIDs: [UUID], preservingMaskIDs: Set<UUID> = [],
        makeUUID: () -> UUID = { UUID() }
    ) throws -> RequestedCloneResult {
        let infoIndex = try root.onlyChildIndex("MaskInfo")
        let sourceRoots = root.children[infoIndex].children.filter { $0.isNamed("MaskIndex") }
        let rootsByID = Dictionary(uniqueKeysWithValues: zip(masks.map(\.id), sourceRoots))
        var used = Set<UUID>()
        func collect(_ masks: [Mask]) {
            for mask in masks {
                used.insert(mask.id)
                collect(mask.submasks)
            }
        }
        collect(masks)
        // Validate the entire selection before invoking the caller's UUID source.
        for id in maskIDs + preservingMaskIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard rootsByID[id] != nil else {
                if used.contains(id) { throw ArchiveError.submaskSelectionUnsupported(id) }
                throw ArchiveError.maskNotFound(id)
            }
        }
        guard let count = UInt32(exactly: maskIDs.count + preservingMaskIDs.count) else {
            throw ArchiveError.invalidMaskTree
        }
        // Validate embedded indices before invoking the caller's UUID supplier.
        // Retained roots also move when clones are prepended or reordered.
        var validationIndex = 0
        for id in maskIDs + masks.filter({ preservingMaskIDs.contains($0.id) }).map(\.id) {
            var root = rootsByID[id]!
            if try Self.coverMetadata(in: root)?.hasZoneMap == true {
                _ = try storedRepairZoneMap(for: id)
            }
            try Self.remappingCoverIndex(in: &root, to: validationIndex)
            validationIndex += 1
        }
        var selected: [Chunk] = []
        var idMaps: [[UUID: UUID]] = []
        for id in maskIDs {
            // Selection was checked above; no source tree is mutated.
            var clone = rootsByID[id]!
            var map: [UUID: UUID] = [:]
            try Self.rebind(&clone, makeUUID: makeUUID, used: &used, idMap: &map)
            try Self.remappingCoverIndex(in: &clone, to: selected.count)
            clone.payload = Self.uint32Data(UInt32(selected.count))
            selected.append(clone)
            idMaps.append(map)
        }
        for (mask, source) in zip(masks, sourceRoots) where preservingMaskIDs.contains(mask.id) {
            var retained = source
            try Self.remappingCoverIndex(in: &retained, to: selected.count)
            retained.payload = Self.uint32Data(UInt32(selected.count))
            selected.append(retained)
        }
        var copy = root
        var info = copy.children[infoIndex]
        let headerIndex = try info.onlyChildIndex("Hdr")
        info.children[headerIndex].payload = Self.uint32Data(count) + info.children[headerIndex].payload.dropFirst(4)
        var children: [Chunk] = []
        var inserted = false
        for child in info.children {
            if child.isNamed("MaskIndex") {
                if !inserted { children.append(contentsOf: selected); inserted = true }
            } else {
                children.append(child)
            }
        }
        if !inserted { children.append(contentsOf: selected) }
        info.children = children
        copy.children[infoIndex] = info
        // The app-level layer copy is now MEASURED end to end: the duplicate
        // flow (MOImage cloneMaskWithUUID:... AppCoreShared 0x14e818) calls
        // cloneWithOptions:1 - bit 0, the submask UUID remap; the names stay -
        // and cloneWithUUID (ImageProcessing 0x4234) runs IC_MaskClone
        // (ImageCore 0x11d58fc: a zero-offset tail into IC_MaskCloneMove ->
        // CDrawBufManager::copyDrawBufToItem, the PURE buffer copy), rewrites
        // the submask type-0 UUIDs, then compileCompositeMask (0x44c0 ->
        // IC_MaskCompositeBuild, the structural compile whose children are the
        // operands verbatim). NO LUMA RECOMPUTE EXISTS ANYWHERE in the clone
        // flow - a stale component cache (a Luma component whose cached raster
        // predates a parameter change) is PRESERVED by the original exactly
        // like this archive-level clone preserves it; the only re-evaluation
        // is the explicit Luma Range compute chain. The ARCHIVE carries no
        // compiled raster for a compound root (its accepted children are
        // UserInfo/MaskType/CompParam/CompositeMask - no Map), so the compile
        // is a render-time concern and the copied-replacement archive path is
        // verified against the original by the composite interop suite.
        return RequestedCloneResult(
            archive: try NativeMaskArchive(data: copy.encoded()), idMaps: idMaps
        )
    }

    private static func mask(from chunk: Chunk, ids: inout Set<UUID>,
                             allowingRootShadow: UUID? = nil, isRoot: Bool = true) throws -> Mask {
        let index = try uint32(chunk.payload)
        let userInfo = try chunk.onlyChild("UserInfo")
        let id = try maskID(userInfo.onlyChild("Info"))
        // Original ImageProcessing flat->compound Add clones the source without
        // changing its UUID, then reuses that UUID for the new root. Accept this
        // proven root/immediate-child alias, NOT arbitrary sibling/root duplicates.
        guard ids.insert(id).inserted || id == allowingRootShadow else { throw ArchiveError.duplicateMaskID }
        let type = try uint32(chunk.onlyChild("MaskType").payload)
        let composites = chunk.children.filter { $0.isNamed("CompositeMask") }
        var submasks: [Mask] = []
        if type == 0xff {
            guard composites.count == 1 else { throw ArchiveError.invalidMaskTree }
            let composite = composites[0]
            submasks = try composite.children.filter { $0.isNamed("MaskIndex") }.map {
                try mask(from: $0, ids: &ids, allowingRootShadow: isRoot ? id : nil, isRoot: false)
            }
            guard Set(submasks.map(\.id)).count == submasks.count else { throw ArchiveError.duplicateMaskID }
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
        let newID: UUID
        if let existing = idMap[oldID] {
            // Retain the proven root/child identity alias; never overwrite the
            // root's map entry with a different child ID used as an SQL binding.
            newID = existing
        } else {
            newID = makeUUID()
            guard used.insert(newID).inserted else { throw ArchiveError.invalidReplacementID }
            idMap[oldID] = newID
        }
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

    private static func uint32Data(_ value: UInt32) -> Data {
        Data((0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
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

        // Mark changed framing while preserving untouched descendants verbatim.
        func rebuilt() -> Chunk {
            Chunk(identifier: identifier, flags: flags, alignment: alignment,
                  prefix: Data(), payload: payload, children: children, suffix: Data())
        }

        /// Repairs dirty framing without serializing/copying untouched payloads.
        /// Used for read-only component views that share a potentially large Blk.
        func framedPreservingChildren() throws -> Chunk {
            if !prefix.isEmpty { return self }
            var header = Self.encodeNumber(identifier.count)
            header.append(identifier)
            header.append(contentsOf: [flags, alignment])
            let length = Self.encodeNumber(payload.count)
            if !payload.isEmpty { Self.align(&header, exponent: Int(alignment & 0x0f), extra: length.count) }
            header.append(length)
            var offset = header.count + payload.count
            var framed: [Chunk] = []
            for child in children {
                let parentAlignment = Int(alignment >> 4)
                guard parentAlignment >= Int(child.alignment >> 4),
                      parentAlignment >= Int(child.alignment & 0x0f) else { throw ArchiveError.unsupportedFormat }
                var retained = try child.framedPreservingChildren()
                let padding = (-offset) & ((1 << Int(child.alignment >> 4)) - 1)
                retained.leadingPadding = Data(repeating: 0xff, count: padding)
                offset += padding + retained.framedByteCount
                framed.append(retained)
            }
            let footer = Data([0xfe]) + Self.encodeNumber(offset + 1)
            var result = Chunk(identifier: identifier, flags: flags, alignment: alignment,
                               prefix: header, payload: payload, children: framed, suffix: footer)
            result.leadingPadding = leadingPadding
            return result
        }

        private var framedByteCount: Int {
            prefix.count + payload.count + suffix.count + children.reduce(0) { $0 + $1.leadingPadding.count + $1.framedByteCount }
        }

        // xconWriteChunk 0x767370 / Data 0x7677e0 / Done 0x767af8.
        // Alignment is relative to each chunk's start, not the file's offset.
        func encoded(preservingChildren: Bool = false) throws -> Data {
            var data = Self.encodeNumber(identifier.count)
            data.append(identifier)
            data.append(contentsOf: [flags, alignment])
            let length = Self.encodeNumber(payload.count)
            if !payload.isEmpty {
                Self.align(&data, exponent: Int(alignment & 0x0f), extra: length.count)
            }
            data.append(length)
            data.append(payload)
            for child in children {
                let parentAlignment = Int(alignment >> 4)
                guard parentAlignment >= Int(child.alignment >> 4),
                      parentAlignment >= Int(child.alignment & 0x0f) else {
                    throw ArchiveError.unsupportedFormat
                }
                Self.align(&data, exponent: Int(child.alignment >> 4), extra: 0)
                if preservingChildren, !child.prefix.isEmpty {
                    var retained = child
                    retained.leadingPadding = Data()
                    retained.append(to: &data)
                } else {
                    data.append(try child.encoded(preservingChildren: preservingChildren))
                }
            }
            data.append(0xfe)
            let span = data.count
            data.append(Self.encodeNumber(span))
            return data
        }

        private static func align(_ data: inout Data, exponent: Int, extra: Int) {
            let mask = (1 << exponent) - 1
            let count = (-(data.count + extra)) & mask
            data.append(Data(repeating: 0xff, count: count))
        }

        // Native encodeNum 0x768464: six-bit digits, high digit first, with
        // 0x40 on both ends of multi-byte numbers (not a LEB128 continuation).
        private static func encodeNumber(_ value: Int) -> Data {
            var value = value
            var digits = [UInt8(value & 0x3f)]
            value >>= 6
            while value != 0 { digits.append(UInt8(value & 0x3f)); value >>= 6 }
            digits.reverse()
            if digits.count > 1 {
                digits[0] |= 0x40
                digits[digits.count - 1] |= 0x40
            }
            return Data(digits)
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
