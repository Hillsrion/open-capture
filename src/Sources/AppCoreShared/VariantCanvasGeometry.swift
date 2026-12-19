import AppKit
import ImageCore

/// Reads original document geometry while keeping the existing clockwise UI
/// controls. Cached RAW rasters use the display rotation of the native preview.
public struct VariantCanvasGeometry {
    static let persistedKeys = ["ZROTATION", "ZFLIP", "ZCROP"]

    public let rotationAngle: Double
    public let flipHorizontal: Bool
    public let flipVertical: Bool
    public let cropRect: CGRect
    public let nativeOrientation: NativeRawCanvasGeometry.Orientation?

    public init(for variant: VariantBase) {
        let image = variant.image
        let camera = image?.originalWhiteBalance
        let cachedGeometry = image?.isOffline == true ? camera?.cachedGeometry : nil
        // The Canon EOS R decoder and its cached proxy use the same top-down
        // sensor raster. Only the proxy needs a fallback EXIF transform here.
        // The online decoder already applies EXIF when no pose is stored.
        self.init(properties: variant.mcVariant?.properties ?? [:], rawSize: cachedGeometry?.size ?? image?.size,
                  proxyOrientation: cachedGeometry?.orientation, usesSensorScanlines: camera != nil,
                  calibratedSensor: camera?.profile.cameraModel == "Canon EOS R")
    }

    public init(properties: [String: Any], rawSize: @autoclosure () -> CGSize?) {
        self.init(properties: properties, rawSize: rawSize(), proxyOrientation: nil)
    }

    init(properties: [String: Any], rawSize: @autoclosure () -> CGSize?,
         proxyOrientation: NativeRawCanvasGeometry.Orientation?, usesSensorScanlines: Bool = false,
         calibratedSensor: Bool = true) {
        let storedRotation = Self.number(properties["ZROTATION"]).map(Float.init).flatMap { $0.isFinite ? $0 : nil }
        let storedFlip = Self.number(properties["ZFLIP"]).flatMap(Int.init(exactly:))
        let crop = Self.nativeCrop(properties["ZCROP"] as? String)
        let flip = storedFlip.flatMap(NativeRawCanvasGeometry.Flip.init(rawValue:)) ?? .none
        // The native proxy renderer rotates scanlines in a top-down raster.
        // Core Image rotates the same frame in a bottom-up coordinate space.
        let topDown = usesSensorScanlines || proxyOrientation != nil
        let angle = storedRotation.map { topDown ? -$0 : $0 } ?? 0
        // A single post-canvas reflection is equivalent to a raw-axis
        // reflection with the opposite rotation. The UI uses the latter.
        let displayedAngle = flip == .none ? -Double(angle) : Double(angle)
        let horizontal = flip == .horizontal, vertical = flip == .vertical
        let legacyAngle = Self.number(properties["ZROTATION_ANGLE"]).flatMap { Float($0).isFinite ? $0 : nil }
        rotationAngle = legacyAngle ?? displayedAngle
        flipHorizontal = Self.legacyBool(properties["ZFLIP_HORIZONTAL"]) ?? horizontal
        flipVertical = Self.legacyBool(properties["ZFLIP_VERTICAL"]) ?? vertical
        if storedRotation != nil || storedFlip != nil || crop != nil {
            if rotationAngle == displayedAngle, flipHorizontal == horizontal, flipVertical == vertical {
                nativeOrientation = .init(rotation: angle, flip: flip)
            } else {
                // Keep the edited UI pose in the same native geometry path.
                // Two raw-axis flips are equivalent to a half turn.
                let singleFlip = flipHorizontal != flipVertical
                nativeOrientation = .init(
                    rotation: Float(singleFlip ? rotationAngle : (flipHorizontal ? 180 : 0) - rotationAngle),
                    flip: singleFlip ? (flipHorizontal ? .horizontal : .vertical) : .none)
            }
        } else if let proxyOrientation {
            let horizontal = flipHorizontal != (proxyOrientation.flip == .horizontal)
            let vertical = flipVertical != (proxyOrientation.flip == .vertical)
            let singleFlip = horizontal != vertical
            nativeOrientation = .init(
                rotation: proxyOrientation.rotation + Float(singleFlip ? rotationAngle : (horizontal ? 180 : 0) - rotationAngle),
                flip: singleFlip ? (horizontal ? .horizontal : .vertical) : .none)
        } else {
            nativeOrientation = nil
        }

        let legacyCrop = properties["ZCROP_RECT"]
        if let rect = legacyCrop as? CGRect { cropRect = rect }
        else if let string = legacyCrop as? String { cropRect = NSRectFromString(string) }
        else if let crop, let size = rawSize(), let orientation = nativeOrientation {
            let center = topDown ? CGPoint(x: crop.center.x, y: size.height - crop.center.y) : crop.center
            cropRect = Self.projectedCrop(center: center, size: crop.size, rawSize: size, orientation: orientation,
                                          lens: calibratedSensor ? LensAdjustment.read(properties) : nil) ?? .zero
        } else { cropRect = .zero }
    }

    static func number(_ value: Any?) -> Double? {
        let parsed = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
        return parsed.flatMap { $0.isFinite ? $0 : nil }
    }

    private static func legacyBool(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String { return ["1", "true", "yes"].contains(string.lowercased()) }
        return nil
    }

    private struct StoredCrop {
        let center: CGPoint
        let size: CGSize
    }

    private static func nativeCrop(_ string: String?) -> StoredCrop? {
        // AppCoreShared 0x1b82d0 / 0x1b83dc: semicolon-separated Float32
        // rawCenterX;rawCenterY;canvasWidth;canvasHeight, NOT a corner rect.
        guard let string else { return nil }
        let fields = string.split(separator: ";", omittingEmptySubsequences: false)
        let values = fields.compactMap { Float($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard fields.count == 4, values.count == 4, values.allSatisfy(\.isFinite), values[2] > 1, values[3] > 1 else { return nil }
        return StoredCrop(center: CGPoint(x: CGFloat(values[0]), y: CGFloat(values[1])),
                          size: CGSize(width: CGFloat(values[2]), height: CGFloat(values[3])))
    }

    private static func projectedCrop(center rawCenter: CGPoint, size: CGSize, rawSize: CGSize,
                                      orientation: NativeRawCanvasGeometry.Orientation, lens: LensAdjustment?) -> CGRect? {
        guard let w = Int(exactly: rawSize.width), let h = Int(exactly: rawSize.height),
              let map = NativeRawCanvasGeometry(rawWidth: w, rawHeight: h, rotation: orientation.rotation, flip: orientation.flip,
                                                profile: lens?.profile, distortion: lens?.renderAmount ?? 0,
                                                hideDistortedAreas: lens?.hideDistortedAreas ?? false),
              let center = map.topLeftCanvasPoint(fromRawPoint: rawCenter) else { return nil }
        // Original canvasCropRect 0x26cdbc transforms the center only. Width
        // and height are already in canvas axes. The normal native settings
        // path keeps valid saved sizes; don't run IC_LimitCropSize here.
        // TODO(native crop constraints): interactive allow-outside and
        // perspective parity. ICGeometryMapping still clips/rounds this window.
        return CGRect(x: (center.x - size.width / 2) / map.canvasSize.width,
                      y: (center.y - size.height / 2) / map.canvasSize.height,
                      width: size.width / map.canvasSize.width, height: size.height / map.canvasSize.height)
    }
}
