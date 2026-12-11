import Foundation

/// One native version-2 Cover/Vec record. The numeric type is NOT the legacy
/// Heal/Clone enum, and coordinates are native parameters, not viewer geometry.
/// Runtime GetInfo IDs are regenerated on load and are deliberately absent.
public struct NativeCoverArrow: Equatable {
    public struct Point: Equatable {
        public let xBits: UInt32
        public let yBits: UInt32
        package var x: Float { Float(bitPattern: xBits) }
        package var y: Float { Float(bitPattern: yBits) }
        public init(xBits: UInt32, yBits: UInt32) { self.xBits = xBits; self.yBits = yBits }
        public init(x: Float, y: Float) { xBits = x.bitPattern; yBits = y.bitPattern }
    }
    public let data: Data

    public init(data: Data) throws {
        guard data.count == 24 else { throw NativeMaskArchive.RasterError.malformedRaster }
        self.data = Data(Array(data))
    }

    public init(rawType: UInt32, sourceXBits: UInt32, sourceYBits: UInt32,
                destinationXBits: UInt32, destinationYBits: UInt32, options: UInt32 = 0) {
        data = Data([rawType, sourceXBits, sourceYBits, destinationXBits, destinationYBits, options].flatMap { word in
            (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) }
        })
    }

    public var rawType: UInt32 { word(0) }
    public var sourceXBits: UInt32 { word(4) }
    public var sourceYBits: UInt32 { word(8) }
    public var destinationXBits: UInt32 { word(12) }
    public var destinationYBits: UInt32 { word(16) }
    public var options: UInt32 { word(20) }
    // Resolved automatic Heal sources set 0x08. Once stored, the native
    // compositor uses the same point and weights as for a placed source.
    var canRenderPersistedRepair: Bool { options & ~(rawType == 2 ? 0x18 : 0x10) == 0 }
    public var sourceX: Float { Float(bitPattern: sourceXBits) }
    public var sourceY: Float { Float(bitPattern: sourceYBits) }
    public var destinationX: Float { Float(bitPattern: destinationXBits) }
    public var destinationY: Float { Float(bitPattern: destinationYBits) }

    static func placing(_ index: Int, in arrows: [Self], source: Point, destination: Point,
                        mode: NativeCoverArrowPlacementMode) -> [Self] {
        arrows.enumerated().map { ordinal, arrow in
            let selected = ordinal == index
            return Self(rawType: arrow.rawType,
                sourceXBits: selected ? source.xBits : arrow.sourceXBits,
                sourceYBits: selected ? source.yBits : arrow.sourceYBits,
                destinationXBits: selected ? destination.xBits : arrow.destinationXBits,
                destinationYBits: selected ? destination.yBits : arrow.destinationYBits,
                options: arrow.placementOptions(selected: selected, mode: mode))
        }
    }

    func placementOptions(selected: Bool, mode: NativeCoverArrowPlacementMode) -> UInt32 {
        if selected { return (options | 0x10) & ~UInt32(4) }
        return mode == .mode1 ? options | 4 : options & ~UInt32(4)
    }

    // Keep even unknown numeric values/NaN payloads as opaque metadata. Actual
    // point editing/rendering needs finite coordinates and proven type/options
    // semantics; preservation alone never grants that capability.
    private func word(_ offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(data[offset + $1]) << ($1 * 8) }
    }
}

/// Numeric native placement modes. Do not invent UI meaning for these values:
/// mode1 sets other records' bit2; mode0/2 clear it. All modes mark the selected
/// record's bit4 and clear its bit2. Cover/Data analysis is a separate contract.
public enum NativeCoverArrowPlacementMode: UInt32 {
    case mode0 = 0
    case mode1 = 1
    case mode2 = 2
}

public enum NativeCoverArrowEdit {
    /// Selection is an ordinal in the FROZEN persisted vector order, not an ID.
    case delete(index: Int)
    case clear
    /// Appends one explicit raw-point Vec to an already typed Cover.
    /// This does not paint its mask, select a source automatically or analyze it.
    case insert(rawType: UInt32, source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point)
    case placement(index: Int, source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point,
                   mode: NativeCoverArrowPlacementMode)
    /// Original source-point update keeps the selected destination bits intact.
    /// The point is already in native coordinates, NOT normalized viewer space.
    case sourcePlacement(index: Int, source: NativeCoverArrow.Point, mode: NativeCoverArrowPlacementMode)
    /// Original destination update keeps the selected source bits intact: the
    /// measured placement never moves the source with the destination
    /// (NATIVE_REPAIR_DESTINATION_MOVE_NOTES.md). The point is already in
    /// native coordinates, NOT normalized viewer space.
    case destinationPlacement(index: Int, destination: NativeCoverArrow.Point, mode: NativeCoverArrowPlacementMode)
}
