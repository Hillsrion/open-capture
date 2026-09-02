import Foundation

/// Internal protocol to break circular dependency between AppCore and ImageCore for masking.
public protocol ICMaskableLayer {
    var name: String { get }
    var isMagicBrush: Bool { get }
}

public protocol ICImageMetadataProvider {
    var displayName: String { get }
    var maskingImageURL: URL? { get }
}

public extension ICImageMetadataProvider {
    var maskingImageURL: URL? { nil }
}

/// A mask and its native raster dimensions.
///
/// Capture One carries this information in its opaque `ICMaskHandle`. Keeping it
/// next to the samples prevents rectangular AI masks from being mistaken for a
/// square texture while they travel through AppCore.
public struct ICMaskResult: Equatable, Sendable {
    public let samples: [Float]
    public let width: Int
    public let height: Int

    public init(samples: [Float], width: Int, height: Int) {
        precondition(width > 0 && height > 0 && samples.count == width * height)
        self.samples = samples
        self.width = width
        self.height = height
    }

    public func inverted() -> ICMaskResult {
        ICMaskResult(
            samples: samples.map { 1 - min(1, max(0, $0)) },
            width: width,
            height: height
        )
    }
}
