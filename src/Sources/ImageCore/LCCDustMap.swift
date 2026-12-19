import Foundation
import RawSensorBridge

/// XCon v6 SpotList and SpotData are ordered. Rectangles can overlap, so
/// combining them into a single gain image would lose intermediate rounding.
package struct LCCDustMap: Hashable, Sendable {
    package let width: Int
    package let height: Int
    package let records: [UInt16]
    package let codes: [UInt8]

    static func analyze(_ pixels: [UInt16], width: Int, height: Int, black: UInt16) throws -> (map: Self?, severe: Bool) {
        guard (1000...8192).contains(width), (1000...8192).contains(height),
              pixels.count == width * height else { throw LCCColorCast.Failure.unsupported }
        var severe = false
        var words = 4000, bytes = 540000
        var records = [UInt16](repeating: 0, count: words)
        var codes = [UInt8](repeating: 0, count: bytes)
        guard OpenC1MeasureLCCDust(pixels, pixels.count, Int32(width), Int32(height), black,
                                   &records, &words, &codes, &bytes, &severe) else { throw LCCColorCast.Failure.unsupported }
        guard words > 0 else { return (nil, false) }
        let map = try Self(width: width, height: height, records: Array(records.prefix(words)),
                           codes: Array(codes.prefix(bytes)))
        return (map, severe)
    }

    package init(width: Int, height: Int, records: [UInt16], codes: [UInt8]) throws {
        guard (128...65536).contains(width), (128...65536).contains(height),
              records.count <= 500 * 8, codes.count <= 540000,
              OpenC1ValidateLCCDust(records, records.count, codes.count, Int32(width), Int32(height))
        else { throw LCCColorCast.Failure.invalidProfile }
        self.width = width
        self.height = height
        self.records = records
        self.codes = codes
    }
}
