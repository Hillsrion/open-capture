import AppKit
import CoreImage

/// A Capture One `.fcrv` resource. Coordinates are normalized UInt32 pairs.
struct NativeFilmCurve {
    let name: String
    let master: [ICCurvePoint]
    let ccd: [ICCurvePoint]
    let contrast: [ICCurvePoint]
    let gain: Float

    init?(data: Data) {
        guard let decoded = try? Self.decode(data) else { return nil }
        self = decoded
    }

    private init(name: String, master: [ICCurvePoint], ccd: [ICCurvePoint], contrast: [ICCurvePoint], gain: Float) {
        self.name = name
        self.master = master
        self.ccd = ccd
        self.contrast = contrast
        self.gain = gain
    }

    private static func decode(_ data: Data) throws -> Self {
        let reader = RawTIFFMetadata.Reader(bytes: data)
        switch data.prefix(2) {
        case Data([0x49, 0x49]): reader.littleEndian = true
        case Data([0x4d, 0x4d]): reader.littleEndian = false
        default: throw RawTIFFMetadata.Failure.malformed
        }
        var offset = 2
        func take(_ size: Int) throws -> Data {
            let bytes = try reader.read(offset: UInt64(offset), count: size)
            offset += size
            return bytes
        }
        func word() throws -> UInt32 {
            UInt32(try reader.integer(take(4), at: 0, bytes: 4))
        }
        func string() throws -> String {
            String(decoding: try take(Int(word())), as: UTF8.self)
        }
        func points() throws -> [ICCurvePoint] {
            let count = Int(try word())
            let bytes = try take(count * 8)
            let maximum = Double(UInt32.max)
            var result: [ICCurvePoint] = []
            for index in stride(from: 0, to: bytes.count, by: 8) {
                let x = Float(Double(try reader.integer(bytes, at: index, bytes: 4)) / maximum)
                let y = Float(Double(try reader.integer(bytes, at: index + 4, bytes: 4)) / maximum)
                guard result.last.map({ $0.x < x }) ?? true else { throw RawTIFFMetadata.Failure.malformed }
                result.append(ICCurvePoint(x: x, y: y))
            }
            return result
        }

        // POFilmCurveCreateFromFile -> CreatePOFilmCurve at ImageCore 0x310278.
        let version = try word()
        guard [2, 4, 5, 6, 7].contains(version) else { throw RawTIFFMetadata.Failure.malformed }
        let master = try points()
        _ = try word() // Curve family.
        _ = try string() // Description.
        let name = try string()
        var gain: Float = 1
        if version >= 4 {
            _ = try word() // Flags.
            gain = Float(bitPattern: try word())
            _ = try take(version >= 5 ? 12 : 8) // Camera and curve selectors.
        }
        let ccd = version >= 6 ? try points() : []
        let contrast = version >= 6 ? try points() : []
        if version == 7 { _ = try word() } // Additional film gain.
        guard master.count >= 2, gain.isFinite, gain > 0 else { throw RawTIFFMetadata.Failure.malformed }
        return Self(name: name, master: master, ccd: ccd, contrast: contrast, gain: gain)
    }

    /// ApplyFilmcurveV9 evaluates a natural cubic spline separately on each channel.
    func applyMaster(to image: CIImage) -> CIImage? {
        guard let kernel = Self.kernel else { return nil }
        let values = CurvesKernels.generateLUT(from: master, count: master.count, lutSize: 4096)
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        let size = CGSize(width: values.count, height: 1)
        let table = CIImage(bitmapData: data, bytesPerRow: data.count, size: size, format: .Rf, colorSpace: nil)
        return kernel.apply(extent: image.extent, roiCallback: { index, rect in
            index == 0 ? rect : table.extent
        }, arguments: [image, table, Float(values.count - 1)])
    }

    private static let kernel = CIKernel(source: """
        kernel vec4 filmCurve(sampler image, sampler table, float lastIndex) {
            vec4 source = sample(image, samplerCoord(image));
            vec3 rgb = clamp(unpremultiply(source).rgb, 0.0, 1.0) * lastIndex + 0.5;
            float r = sample(table, samplerTransform(table, vec2(rgb.r, 0.5))).r;
            float g = sample(table, samplerTransform(table, vec2(rgb.g, 0.5))).r;
            float b = sample(table, samplerTransform(table, vec2(rgb.b, 0.5))).r;
            return premultiply(vec4(r, g, b, source.a));
        }
        """)
}

/// Reads optional camera resources from the local application or an OpenC1 bundle.
/// A resource file is read as data without loading the original framework.
enum CaptureOneColorResources {
    private static let roots: [URL] = {
        let framework = "Contents/Frameworks/ImageProcessing.framework/Resources"
        let bundleID = "com.captureone.captureone16"
        let manager = FileManager.default
        let directories = manager.urls(for: .applicationDirectory, in: [.userDomainMask, .localDomainMask])
        let installed = directories.flatMap { directory in
            (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [], options: .skipsHiddenFiles)) ?? []
        }.filter { $0.pathExtension == "app" && Bundle(url: $0)?.bundleIdentifier == bundleID }
        let applications = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID) + installed
        return [Bundle.main.resourceURL, Bundle.module.resourceURL].compactMap { $0 }
            + applications.map { $0.appendingPathComponent(framework, isDirectory: true) }
    }()

    static func filmCurve(named name: String) -> NativeFilmCurve? {
        guard let data = read(named: name, folder: "FilmCurves", extensions: ["fcrv"], limit: 64 * 1024) else { return nil }
        return NativeFilmCurve(data: data)
    }

    private static let profileFolder = "Profiles/Input"
    private static let profileExtensions: Set<String> = ["icc", "icm"]
    static let cameraProfileNames = Set(roots.flatMap { root in
        let directory = root.appendingPathComponent(profileFolder, isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }.filter { profileExtensions.contains(($0 as NSString).pathExtension.lowercased()) })

    static func cameraProfile(named name: String) -> Data? {
        read(named: name, folder: profileFolder, extensions: profileExtensions, limit: 8 * 1024 * 1024)
    }

    private static func read(named name: String, folder: String, extensions: Set<String>, limit: Int) -> Data? {
        guard name == (name as NSString).lastPathComponent,
              extensions.contains((name as NSString).pathExtension.lowercased()) else { return nil }
        for root in roots {
            let url = root.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, let size = values.fileSize, size > 0, size <= limit,
                  let data = try? Data(contentsOf: url), data.count == size else { continue }
            return data
        }
        return nil
    }
}

package enum CaptureOneFilmCurveID {
    package static func displayName(_ id: String) -> String {
        guard id.lowercased().hasSuffix(".fcrv") else { return id }
        let stem = String(id.dropLast(5))
        return stem.split(separator: "-", maxSplits: 1).last.map(String.init) ?? stem
    }

    package static func resourceName(_ selection: String, matching existing: String?) -> String {
        guard !selection.lowercased().hasSuffix(".fcrv"), let existing,
              existing.lowercased().hasSuffix(".fcrv"), let separator = existing.firstIndex(of: "-") else { return selection }
        let curve = selection.caseInsensitiveCompare("Linear") == .orderedSame ? "Linear Response" : selection
        return existing[...separator] + curve + ".fcrv"
    }

    static func isLinear(_ id: String) -> Bool {
        ["linear", "linear response"].contains(displayName(id).lowercased())
    }
}
