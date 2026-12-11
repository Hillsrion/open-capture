import Foundation
import ImageIO

/// Reconstructed base for RAW image data representation.
/// Handles camera-specific metadata and provides processing engine interaction.
public class RawImageRep {
    public let cameraModel: String
    public let sensorSize: CGSize
    
    // EXIF Metadata (ENG-006)
    public var iso: Int = 0
    public var aperture: Double = 0.0
    public var shutterSpeed: Double = 0.0
    public var focalLength: Int = 0
    
    public init(model: String, size: CGSize) {
        self.cameraModel = model
        self.sensorSize = size
    }

    public struct ExposureMetadata {
        public let iso: Int?
        public let aperture: Double?
        public let shutterSpeed: Double?
        public let focalLength: Double?

        public init(imageProperties: [String: Any]) {
            let exif = imageProperties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
            func positive(_ value: Any?) -> Double? {
                guard let number = (value as? NSNumber)?.doubleValue, number > 0, number.isFinite else { return nil }
                return number
            }
            let ratings = exif[kCGImagePropertyExifISOSpeedRatings as String]
            iso = (positive((ratings as? [Any])?.first) ?? positive(ratings)
                ?? positive(exif[kCGImagePropertyExifRecommendedExposureIndex as String])
                ?? positive(exif[kCGImagePropertyExifISOSpeed as String])).flatMap { Int(exactly: $0) }
            aperture = positive(exif[kCGImagePropertyExifFNumber as String])
            shutterSpeed = positive(exif[kCGImagePropertyExifExposureTime as String])
            focalLength = positive(exif[kCGImagePropertyExifFocalLength as String])
        }

        public init(contentsOf url: URL) {
            let properties = OriginalImageInput.imageSource(at: url).flatMap {
                CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any]
            }
            self.init(imageProperties: properties ?? [:])
        }
    }

    public func extractMetadata(from url: URL) {
        let exposure = ExposureMetadata(contentsOf: url)
        iso = exposure.iso ?? 0
        aperture = exposure.aperture ?? 0
        shutterSpeed = exposure.shutterSpeed ?? 0
        focalLength = exposure.focalLength.flatMap { Int(exactly: $0.rounded()) } ?? 0
    }
    
    /// Returns the color conversion matrix for the given settings.
    /// Logic recovery from disassembly of CRawImageRep::GetMatrix.
    public func getMatrix(for settings: IC_ProcessSettings) -> [Double] {
        // Implementation will vary based on camera profile (ProStandard, etc.)
        return [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0]
    }
    
    public func adjustWhiteBalance(temperature: inout Double, tint: inout Double) {
        // Logic recovery: Map RAW coefficients to Kelvin/Tint
    }
}

/// Example of a camera-specific implementation inferred from symbols.
public class CanonRawImageRep: RawImageRep {
    public override func getMatrix(for settings: IC_ProcessSettings) -> [Double] {
        // Specific Canon color science logic
        return super.getMatrix(for: settings)
    }
}
