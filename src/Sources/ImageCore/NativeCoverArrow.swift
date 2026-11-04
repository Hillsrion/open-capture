import Foundation

/// One native version-2 Cover/Vec record. The numeric type is NOT the legacy
/// Heal/Clone enum, and coordinates are native parameters, not viewer geometry.
/// Runtime GetInfo IDs are regenerated on load and are deliberately absent.
public struct NativeCoverArrow: Equatable {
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
    public var sourceX: Float { Float(bitPattern: sourceXBits) }
    public var sourceY: Float { Float(bitPattern: sourceYBits) }
    public var destinationX: Float { Float(bitPattern: destinationXBits) }
    public var destinationY: Float { Float(bitPattern: destinationYBits) }

    // Keep even unknown numeric values/NaN payloads as opaque metadata. Actual
    // point editing/rendering needs finite coordinates and proven type/options
    // semantics; preservation alone never grants that capability.
    private func word(_ offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(data[offset + $1]) << ($1 * 8) }
    }
}
