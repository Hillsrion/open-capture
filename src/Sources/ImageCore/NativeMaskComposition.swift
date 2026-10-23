import Foundation

/// Native 16-byte CompParam, not four interchangeable UInt32 fields. The
/// enabled Bool's padding and the final opaque word survive imported edits.
public struct NativeMaskCompositionParameters: Equatable, Codable, Sendable {
    public enum Mode: UInt32, CaseIterable, Codable, Sendable {
        case add = 0, erase = 1, intersect = 2, maximum = 3, minimum = 4, subtract = 5
    }

    public enum Failure: Error, Equatable {
        case invalidParameters
        case invalidPixels
        case unsupportedMode(UInt32)
    }

    public let data: Data

    public init(data: Data) throws {
        let bytes = Array(data)
        guard bytes.count == 16, bytes[0] <= 1,
              Float(bitPattern: Self.word(bytes, at: 4)).isFinite else { throw Failure.invalidParameters }
        self.data = Data(bytes)
    }

    public init(enabled: Bool = true, opacity: Float = 1, mode: Mode = .add) throws {
        let words: [UInt32] = [enabled ? 1 : 0, opacity.bitPattern, mode.rawValue, 0]
        try self.init(data: Data(words.flatMap { word in
            (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) }
        }))
    }

    public var enabled: Bool { data[data.startIndex] != 0 }
    public var opacity: Float { Float(bitPattern: Self.word(Array(data), at: 4)) }
    public var rawMode: UInt32 { Self.word(Array(data), at: 8) }
    public var mode: Mode? { Mode(rawValue: rawMode) }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        try self.init(data: container.decode(Data.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(data)
    }

    private static func word(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << ($1 * 8) }
    }

    /// CDrawBuf::BlendBitmap Gray8 arithmetic, including nearest /255 rounding.
    /// The native raw GetRectLocked path does NOT apply CompParam opacity: keep
    /// it in the descriptor for the separate cover/rendering contract. Do not
    /// invent opacity blending here merely because that would look plausible.
    public static func blending(_ source: [UInt8], over base: [UInt8], mode: Mode) throws -> [UInt8] {
        guard source.count == base.count else { throw Failure.invalidPixels }
        return zip(base, source).map { a, b in
            let a = Int(a), b = Int(b)
            switch mode {
            case .add: return UInt8(255 - rounded255((255 - a) * (255 - b)))
            case .erase: return UInt8(rounded255(a * (255 - b)))
            case .intersect: return UInt8(rounded255(a * b))
            case .maximum: return UInt8(max(a, b))
            case .minimum: return UInt8(min(a, b))
            case .subtract: return UInt8(max(0, a - b))
            }
        }
    }

    private static func rounded255(_ product: Int) -> Int {
        // Native Multiply_REF / SIMD use (product*257 + 0x8080) >> 16.
        // This equals nearest /255 for every pair of Gray8 inputs.
        (product * 257 + 0x8080) >> 16
    }
}
