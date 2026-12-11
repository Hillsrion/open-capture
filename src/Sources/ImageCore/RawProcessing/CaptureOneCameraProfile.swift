import CoreImage

package enum CaptureOneCameraProfile {
    static let eosRDefault = "CanonEOSR-Generic.icm"
    static let eosRSize = CGSize(width: 6720, height: 4480)
    private static let profiles: NSCache<NSString, CGColorSpace> = {
        let cache = NSCache<NSString, CGColorSpace>()
        cache.countLimit = 12
        return cache
    }()

    /// Camera profiles are named by model followed by a profile variant.
    package static func installedNames(matching defaultID: String) -> [String] {
        guard let separator = defaultID.firstIndex(of: "-") else { return [] }
        let prefix = defaultID[...separator]
        return CaptureOneColorResources.cameraProfileNames.filter { $0.hasPrefix(prefix) }.sorted()
    }

    static func colorSpace(named name: String) -> CGColorSpace? {
        let key = name as NSString
        if let cached = profiles.object(forKey: key) { return cached }
        guard let data = CaptureOneColorResources.cameraProfile(named: name),
              let space = CGColorSpace(iccData: data as CFData), space.model == .rgb else { return nil }
        profiles.setObject(space, forKey: key)
        return space
    }

    /// ApplyGamma_REF (ImageCore 0x131fd58–0x131fe2c) encodes the camera RGB
    /// after exposure and film response. The ICC consumes these encoded values.
    static func convert(cameraRGB: CIImage, profile: CGColorSpace) -> CIImage? {
        guard let encoded = transfer?.apply(extent: cameraRGB.extent, arguments: [cameraRGB]) else { return nil }
        return encoded.matchedToWorkingSpace(from: profile)
    }

    /// ExposureCurve2012_REF joins a linear segment to a rational shoulder
    /// at output 0.5, keeping both the value and derivative continuous.
    static func expose(cameraRGB: CIImage, gain: Float) -> CIImage? {
        guard gain.isFinite, gain > 1 else { return nil }
        return exposure?.apply(extent: cameraRGB.extent, arguments: [cameraRGB, gain])
    }

    private static let exposure = CIColorKernel(source: """
        kernel vec4 cameraExposure(__sample color, float gain) {
            vec3 rgb = unpremultiply(color).rgb;
            float knee = 0.5 / gain;
            float span = 1.0 - knee;
            float slope = 2.0 * span * gain;
            vec3 distance = max(rgb - knee, vec3(0.0));
            vec3 shoulder = 0.5 + (0.5 * slope * distance) / (span + (slope - 1.0) * distance);
            return premultiply(vec4(mix(rgb * gain, shoulder, step(vec3(knee), rgb)), color.a));
        }
        """)

    private static let transfer = CIColorKernel(source: """
        kernel vec4 cameraProfileTransfer(__sample color) {
            vec3 rgb = max(unpremultiply(color).rgb, vec3(0.0));
            vec3 shadows = rgb * 3.85209989548;
            vec3 highlights = sqrt(rgb) * 1.07500004768 - 0.07500004768;
            vec3 encoded = mix(shadows, highlights, step(vec3(0.0194700006396), rgb));
            return premultiply(vec4(min(encoded, vec3(1.0)), color.a));
        }
        """)
}
