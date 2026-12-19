import CoreImage
import Foundation
import ImageCore

@main
struct PrecisionCheck {
    enum Failure: Error { case arguments, dimensions, reference, rendering, cache, consistency }
    static let width = 6720, height = 4480
    static let count = width * height
    static let bounds = CGRect(x: 0, y: 0, width: width, height: height)

    struct Differences {
        var histogram = [Int](repeating: 0, count: 65536)
        var sum = 0

        mutating func add(_ a: Int, _ b: Int) {
            let error = abs(a - b)
            histogram[error] += 1
            sum += error
        }

        func report(_ label: String) throws {
            let n = histogram.reduce(0, +)
            guard n == count * 3 else { throw Failure.dimensions }
            var cumulative = 0
            func rank(_ index: Int) -> Int {
                cumulative = 0
                for (value, frequency) in histogram.enumerated() {
                    cumulative += frequency
                    if cumulative > index { return value }
                }
                return 0
            }
            let median = Double(rank((n - 1) / 2) + rank(n / 2)) / 2
            print(label, "channels", n, "different", n - histogram[0],
                  "max", histogram.lastIndex(where: { $0 > 0 }) ?? 0,
                  "median", median, "mean", Double(sum) / Double(n))
        }
    }

    static func measure<T>(_ label: String, _ operation: () throws -> T) rethrows -> T {
        let start = ProcessInfo.processInfo.systemUptime
        let result = try operation()
        print(label, String(format: "%.3f", (ProcessInfo.processInfo.systemUptime - start) * 1000), "ms")
        return result
    }

    static func checkGuide(_ mode: MaskRefineGuideRenderer.Destination,
                           raw: URL, settings: IC_ProcessSettings) throws {
        let label = "guide\(mode.rawValue)"
        let file = URL(fileURLWithPath: label + ".rgb")
        let reference = try Data(contentsOf: file, options: .mappedIfSafe)
        guard reference.count == count * 6 else { throw Failure.reference }
        let result = try measure("OpenC1 " + label) {
            try MaskRefineGuideRenderer.render(from: raw, settings: settings, width: width,
                                                height: height, destination: mode)
        }
        guard result.width == width, result.height == height,
              result.rgb16.count == count * 3 else { throw Failure.dimensions }
        var stats = Differences()
        reference.withUnsafeBytes { bytes in
            let expected = bytes.bindMemory(to: UInt16.self)
            for i in result.rgb16.indices { stats.add(Int(result.rgb16[i]), Int(expected[i])) }
        }
        try stats.report(label)
    }

    static func checkBitmap(raw: URL, settings: IC_ProcessSettings, output: CGColorSpace) throws {
        let engine = RawImageEngine.shared
        let context = CIContext(options: [.workingFormat: CIFormat.RGBAf, .cacheIntermediates: false])
        func pixels(_ image: CIImage?, _ format: CIFormat, _ space: CGColorSpace?, _ bpp: Int) throws -> Data {
            guard let image, image.extent == bounds else { throw Failure.dimensions }
            var data = Data(count: count * bpp)
            try data.withUnsafeMutableBytes { bytes in
                guard let address = bytes.baseAddress else { throw Failure.rendering }
                let destination = CIRenderDestination(bitmapData: address, width: width, height: height,
                                                      bytesPerRow: width * bpp, format: format)
                destination.colorSpace = space
                destination.alphaMode = .premultiplied
                destination.isFlipped = true
                let task = try context.startTask(toRender: image, from: bounds, to: destination, at: .zero)
                _ = try task.waitUntilCompleted()
            }
            return data
        }
        func develop(_ quality: IC_ProcessQuality) -> CIImage? {
            engine.developImage(at: raw, with: settings, quality: quality)
        }
        let viewer = try measure("Viewer first") { try pixels(develop(.render), .RGBA16, nil, 8) }
        let repeated = try measure("Viewer repeat") { try pixels(develop(.render), .RGBA16, nil, 8) }
        guard repeated == viewer else { throw Failure.cache }
        let exported = try measure("Export graph") { try pixels(develop(.export), .RGBA16, nil, 8) }
        var internalStats = Differences()
        try viewer.withUnsafeBytes { a in
            try exported.withUnsafeBytes { b in
                let x = a.bindMemory(to: UInt16.self), y = b.bindMemory(to: UInt16.self)
                for i in stride(from: 0, to: x.count, by: 4) {
                    guard x[i+3] == .max, y[i+3] == .max else { throw Failure.rendering }
                    for c in 0..<3 { internalStats.add(Int(x[i+c]), Int(y[i+c])) }
                }
            }
        }
        try internalStats.report("ViewerToExport16")
        let reference = try Data(contentsOf: URL(fileURLWithPath: "bitmap.argb"), options: .mappedIfSafe)
        guard reference.count == count * 4 else { throw Failure.reference }
        let bitmap = try measure("OpenC1 bitmap") { try pixels(develop(.export), .RGBA8, output, 4) }
        var stats = Differences()
        try reference.withUnsafeBytes { a in
            try bitmap.withUnsafeBytes { b in
                let x = a.bindMemory(to: UInt8.self), y = b.bindMemory(to: UInt8.self)
                for i in stride(from: 0, to: x.count, by: 4) {
                    guard x[i] == 255, y[i+3] == 255 else { throw Failure.reference }
                    for c in 0..<3 { stats.add(Int(x[i+1+c]), Int(y[i+c])) }
                }
            }
        }
        try stats.report("bitmap8")
        guard internalStats.sum == 0 else { throw Failure.consistency }
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 6, ["0", "1"].contains(args[3]), let light = Float(args[4]),
              [0, 25, 100].contains(light) else { throw Failure.arguments }
        let raw = URL(fileURLWithPath: args[1])
        let profile = try NativeLCCProfile(data: Data(contentsOf: URL(fileURLWithPath: args[2])))
        let resources = URL(fileURLWithPath: args[5])
            .appendingPathComponent("ImageProcessing.framework/Versions/A/Resources")
        let icc = try Data(contentsOf: resources.appendingPathComponent("Profiles/Output/sRGB Color Space Profile.icm"))
        guard let output = CGColorSpace(iccData: icc as CFData) else { throw Failure.reference }
        var settings = IC_ProcessSettings()
        settings.geometry.nativeCanvasOrientation = .init(rotation: 0, flip: .none)
        settings.inputProfileID = "CanonEOSR-ProStandard.icm"
        settings.toneCurveID = "CanonEOSR-Auto.fcrv"
        if args[3] == "1" { settings.lensCorrection.lccColorCast = profile.color }
        if light > 0 {
            settings.lensCorrection.lccLightModel = profile.light
            settings.lensCorrection.lccLightFalloffAmount = light
        }
        for mode in MaskRefineGuideRenderer.Destination.allCases {
            try autoreleasepool { try checkGuide(mode, raw: raw, settings: settings) }
        }
        try autoreleasepool { try checkBitmap(raw: raw, settings: settings, output: output) }
    }
}
