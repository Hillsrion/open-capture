import Foundation

extension NativeMaskArchive.ProceduralParameters {
    /// CDrawBuf::Invert (0x1253564, 0x12537c8, 0x12537dc): edit raw
    /// Float32 parameters, not 1-minus-raster coverage. Dithering stays procedural.
    public func inverted() throws -> Self {
        let count: Int
        switch kind { case .constant: count = 4; case .linear: count = 20; case .radial: count = 32 }
        guard data.count == count else { throw NativeMaskArchive.RasterError.malformedRaster }
        var bytes = Array(data)
        func word(_ offset: Int) -> UInt32 {
            (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << ($1 * 8) }
        }
        let floatCount = kind == .radial ? 7 : count / 4
        guard (0..<floatCount).allSatisfy({ Float(bitPattern: word($0 * 4)).isFinite }) else {
            throw NativeMaskArchive.RasterError.unsupportedRaster
        }
        let offset: Int
        let replacement: UInt32
        switch kind {
        case .constant:
            offset = 0
            replacement = (Float(1) - Float(bitPattern: word(0))).bitPattern
        case .linear:
            let start = Array(bytes[0..<8])
            bytes.replaceSubrange(0..<8, with: bytes[8..<16])
            bytes.replaceSubrange(8..<16, with: start)
            offset = 16
            replacement = (Float(1) - Float(bitPattern: word(16))).bitPattern
        case .radial:
            offset = 28
            // Native treats EVERY nonzero flag as true, and writes exactly 0/1.
            replacement = word(28) == 0 ? 1 : 0
        }
        bytes.replaceSubrange(offset..<(offset + 4), with:
            (0..<4).map { UInt8(truncatingIfNeeded: replacement >> ($0 * 8)) })
        return Self(kind: kind, data: Data(bytes), randomSeed: randomSeed)
    }
}
