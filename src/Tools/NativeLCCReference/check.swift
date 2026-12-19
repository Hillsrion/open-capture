import Foundation
import CoreImage
import ImageCore
import RawSensorBridge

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

    static func checkLight(_ model: LCCLightModel, file: URL) throws {
        let reference = try Data(contentsOf: file)
        let side = 96, channels = side * side * 3 * 6
        guard reference.count == channels * MemoryLayout<Float>.size else { throw Failure.arguments }
        let context = CIContext(options: [.workingFormat: CIFormat.RGBAf,
                                          .workingColorSpace: NSNull(), .useSoftwareRenderer: true])
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 6720, height: 4480))
        var index = 0, unequal = 0
        var maxError: Float = 0
        for amount: Float in [25, 100] {
            guard let image = model.apply(to: source, amount: amount) else { throw Failure.render }
            for tile in 0..<3 {
                let area = CGRect(x: 3312 * tile, y: 4480 - side - 2192 * tile, width: side, height: side)
                var values = [Float](repeating: 0, count: side * side * 4)
                context.render(image, toBitmap: &values, rowBytes: side * 16, bounds: area,
                               format: .RGBAf, colorSpace: nil)
                try reference.withUnsafeBytes { bytes in
                    for i in values.indices {
                        if i % 4 == 3 {
                            guard values[i] == 1 else { throw Failure.render }
                            continue
                        }
                        let expected = bytes.loadUnaligned(fromByteOffset: index * 4, as: Float.self)
                        if values[i] != expected {
                            if unequal < 3 { print("light mismatch", index, "actual", values[i], "expected", expected) }
                            unequal += 1
                            maxError = max(maxError, abs(values[i] - expected))
                        }
                        index += 1
                    }
                }
            }
        }
        print("OpenC1 uniform light", index, "unequal", unequal, "max error", maxError)
        guard index == channels, unequal == 0 else { throw Failure.mismatch }
    }

    static func checkMosaic(_ color: LCCColorCast, file: URL) throws {
        let w = 6720, h = 4480, size = 128
        let reference = try Data(contentsOf: file)
        guard color.width == w, color.height == h, reference.count == 2 * 27 * size * size else {
            throw Failure.arguments
        }
        var plane = [UInt16](repeating: 0, count: w * h)
        var offset = 0, unequal = 0, peak = 0, changes = 0
        for black: UInt32 in [0, 2048, 8192] {
            for y in [0, 2176, 4352] {
                for x in [0, 3296, 6592] {
                    for i in 0..<(size * size) {
                        plane[(y + i / size) * w + x + i % size] = UInt16(truncatingIfNeeded: i * 337 + x + y)
                    }
                }
            }
            guard OpenC1ApplyLCC(&plane, w * h, w, Int32(w), Int32(h), black, 1, color.gains, color.gains.count)
            else { throw Failure.render }
            reference.withUnsafeBytes { bytes in
                for y in [0, 2176, 4352] {
                    for x in [0, 3296, 6592] {
                        for i in 0..<(size * size) {
                            let actual = plane[(y + i / size) * w + x + i % size]
                            let expected = bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
                            offset += 2
                            if expected != UInt16(truncatingIfNeeded: i * 337 + x + y) { changes += 1 }
                            if actual != expected {
                                if unequal < 4 { print("mosaic mismatch", x, y, i, black, actual, expected) }
                                unequal += 1
                                peak = max(peak, abs(Int(actual) - Int(expected)))
                            }
                        }
                    }
                }
            }
        }
        print("OpenC1 mosaic", offset / 2, "changed", changes, "unequal", unequal, "max error", peak)
        guard changes > 0, unequal == 0 else { throw Failure.mismatch }
    }

    static func checkFull(_ color: LCCColorCast, raw: URL, file: URL) throws {
        let w = 6720, h = 4480
        let reference = try Data(contentsOf: file, options: .mappedIfSafe)
        var plane = [UInt16](repeating: 0, count: w * h)
        var black: UInt16 = 0
        guard reference.count == 2 * w * h,
              OpenC1ReadEOSRBayerMosaic(raw.path, nil, 0, &plane, w * h, &black) else { throw Failure.arguments }
        var reduced = plane.map { $0 >> 2 }
        let start = ProcessInfo.processInfo.systemUptime
        guard OpenC1ApplyLCC(&plane, w * h, w, Int32(w), Int32(h), UInt32(black), 1, color.gains, color.gains.count)
        else { throw Failure.render }
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        guard OpenC1ApplyLCC(&reduced, w * h, w, Int32(w), Int32(h), UInt32(black), 4, color.gains, color.gains.count)
        else { throw Failure.render }
        var unequal = 0, peak = 0, reducedErrors = 0, discarded = 0, maxLoss = 0
        reference.withUnsafeBytes { bytes in
            for i in plane.indices {
                let expected = Int(bytes.loadUnaligned(fromByteOffset: 2 * i, as: UInt16.self))
                if Int(plane[i]) != expected {
                    unequal += 1
                    peak = max(peak, abs(Int(plane[i]) - expected))
                }
                if Int(reduced[i]) != min(16383, (expected + 2) / 4) { reducedErrors += 1 }
                let loss = abs(4 * Int(reduced[i]) - expected)
                if loss > 0 { discarded += 1; maxLoss = max(loss, maxLoss) }
            }
        }
        print("OpenC1 full mosaic", plane.count, "unequal", unequal, "peak", peak, "14bit unequal", reducedErrors,
              "rounding", discarded, "loss", maxLoss, "time", ms, "ms")
        guard unequal == 0, reducedErrors == 0 else { throw Failure.mismatch }
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 6, let expectedStatus = Int(args[4]), ["1","3"].contains(args[3]) else {
            throw Failure.arguments
        }
        let technical = args[3] == "3"
        let raw = URL(fileURLWithPath: args[1])
        let original = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        let reference = try NativeLCCProfile(data: original)
        let start = ProcessInfo.processInfo.systemUptime
        let (profile, exposure, archive) = try LCCCalibration.analyze(at: raw, technical: technical)
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let color = zip(profile.color.gains, reference.color.gains).filter { $0 != $1 }.count
        let light = zip(profile.light.words, reference.light.words).enumerated().filter { $0.element.0 != $0.element.1 }
        print("OpenC1", raw.lastPathComponent, "flags", args[3], "including decode", ms, "ms",
              "status", exposure.rawValue, "expected", expectedStatus, "means", profile.color.means == reference.color.means,
              "color", profile.color.gains.count, "unequal", color,
              "light", profile.light.words.count, "unequal", light.count)
        for (index, pair) in light.prefix(5) {
            print("light mismatch", index, "actual", pair.0, "native", pair.1)
        }
        guard profile.color == reference.color, profile.light == reference.light,
              exposure.rawValue == expectedStatus else { throw Failure.mismatch }
        let offsets = zip(original, archive).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
        print("OpenC1 archive", archive.count, "expected", original.count, "different offsets", offsets.count,
              "first positions", Array(offsets.prefix(8)))
        guard original == archive else { throw Failure.mismatch }
        try checkLight(profile.light, file: URL(fileURLWithPath: args[5]))
        try checkMosaic(profile.color, file: URL(fileURLWithPath: args[5] + ".u16"))
        if raw.pathExtension.lowercased() == "cr3" {
            try checkFull(profile.color, raw: raw, file: URL(fileURLWithPath: args[5] + ".u16.full"))
        }
        if !technical, ProcessInfo.processInfo.environment["CHECK_RENDER"] == "1" {
            try compareRenders(raw: raw, calibration: profile.color)
        }
    }
}
