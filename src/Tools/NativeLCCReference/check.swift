import Foundation
import CoreImage
import ImageCore

@main
struct LCCCheck {
    enum Failure: Error { case arguments, mismatch, render, cache }
    static func compareRenders(raw: URL, calibration: LCCColorCast) throws {
        let context = CIContext(options: [.workingColorSpace: CGColorSpaceCreateDeviceRGB(),
                                          .cacheIntermediates: false])
        func samples(_ profile: LCCColorCast?) throws -> [UInt16] {
            var settings = IC_ProcessSettings()
            settings.lensCorrection.lccColorCast = profile
            let start = ProcessInfo.processInfo.systemUptime
            guard let image = RawImageEngine.shared.developImage(at: raw, with: settings, quality: .export),
                  image.extent.width * image.extent.height == 6720 * 4480 else { throw Failure.render }
            var pixels = [UInt16]()
            for f in [0.15, 0.5, 0.85] {
                let area = CGRect(x: floor(image.extent.width * f), y: floor(image.extent.height * f),
                                  width: 128, height: 128)
                var roi = [UInt16](repeating: 0, count: 128 * 128 * 4)
                context.render(image, toBitmap: &roi, rowBytes: 128 * 8, bounds: area,
                               format: .RGBA16, colorSpace: CGColorSpaceCreateDeviceRGB())
                pixels += roi
            }
            print("render", profile == nil ? "neutral" : "LCC", (ProcessInfo.processInfo.systemUptime - start) * 1000, "ms")
            return pixels
        }
        let neutral = try autoreleasepool { try samples(nil) }
        let adjusted = try autoreleasepool { try samples(calibration) }
        let restored = try autoreleasepool { try samples(nil) }
        let repeated = try autoreleasepool { try samples(calibration) }
        let changed = zip(neutral, adjusted).filter { $0 != $1 }.count
        print("OpenC1", raw.lastPathComponent, "RGBA16", neutral.count, "changed", changed,
              "restored", neutral == restored, "repeated", adjusted == repeated)
        guard changed > 0, neutral == restored, adjusted == repeated else { throw Failure.cache }
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else { throw Failure.arguments }
        let raw = URL(fileURLWithPath: args[1])
        let reference = try NativeLCCProfile(data: Data(contentsOf: URL(fileURLWithPath: args[2]))).color
        let start = ProcessInfo.processInfo.systemUptime
        let actual = try LCCColorCast.analyze(at: raw)
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let differences = zip(actual.gains, reference.gains).map { abs(Int($0) - Int($1)) }
        print("OpenC1", raw.lastPathComponent, "including decode", ms, "ms",
              "means", actual.means, "reference", reference.means, "entries", differences.count,
              "unequal", differences.filter { $0 != 0 }.count, "maximum", differences.max() ?? 0)
        guard actual == reference else { throw Failure.mismatch }
        if ProcessInfo.processInfo.environment["CHECK_RENDER"] == "1" {
            try compareRenders(raw: raw, calibration: actual)
        }
    }
}
