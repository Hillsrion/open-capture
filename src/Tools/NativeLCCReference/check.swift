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

    static func apply(_ color: LCCColorCast?, dust: LCCDustMap?, plane: inout [UInt16], black: UInt32) throws {
        if let color, !OpenC1ApplyLCC(&plane, 6720 * 4480, 6720, 6720, 4480, black, 1, color.gains, color.gains.count) {
            throw Failure.render
        }
        if let dust, !OpenC1ApplyLCCDust(&plane, 6720 * 4480, 6720, 6720, 4480, black, 156, 58,
                                          dust.records, dust.records.count, dust.codes, dust.codes.count) {
            throw Failure.render
        }
    }

    static func checkMosaic(_ color: LCCColorCast?, dust: LCCDustMap? = nil, file: URL) throws {
        let w = 6720, h = 4480, size = 128
        let reference = try Data(contentsOf: file)
        guard reference.count == 2 * 27 * size * size else {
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
            try apply(color, dust: dust, plane: &plane, black: black)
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
        guard (color == nil || changes > 0), unequal == 0 else { throw Failure.mismatch }
    }

    static func checkFull(_ color: LCCColorCast?, dust: LCCDustMap? = nil, raw: URL, file: URL) throws {
        let w = 6720, h = 4480
        let reference = try Data(contentsOf: file, options: .mappedIfSafe)
        var plane = [UInt16](repeating: 0, count: w * h)
        var black: UInt16 = 0
        guard reference.count == 2 * w * h,
              OpenC1ReadEOSRBayerMosaic(raw.path, nil, 0, &plane, w * h, &black) else { throw Failure.arguments }
        let uncorrected = (dust != nil && color == nil) ? plane : []
        var production = plane.map { $0 >> 2 }
        // Keep the storage private before timing the C operation.
        plane.withUnsafeMutableBufferPointer { _ in }
        let start = ProcessInfo.processInfo.systemUptime
        try apply(color, dust: dust, plane: &plane, black: UInt32(black))
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        if let dust, color == nil {
            var covered = [Bool](repeating: false, count: w * h)
            for i in stride(from: 0, to: dust.records.count, by: 8) {
                let x = Int(dust.records[i]) - 156, y = Int(dust.records[i + 1]) - 58
                let right = min(w, x + Int(dust.records[i + 2]))
                let bottom = min(h, y + Int(dust.records[i + 3]))
                guard max(0, x) < right, max(0, y) < bottom else { continue }
                for row in max(0, y)..<bottom {
                    for col in max(0, x)..<right { covered[row * w + col] = true }
                }
            }
            var inside = 0, changes = 0, outsideChanges = 0
            for i in plane.indices {
                if covered[i] { inside += 1 }
                if plane[i] != uncorrected[i] {
                    if covered[i] { changes += 1 } else { outsideChanges += 1 }
                }
            }
            print("OpenC1 support", inside, "changed", changes, "outside", w * h - inside, "changed", outsideChanges)
            guard outsideChanges == 0 else { throw Failure.mismatch }
        }
        let gains = color?.gains ?? [], records = dust?.records ?? [], codes = dust?.codes ?? []
        if color != nil || dust != nil {
            guard OpenC1CalibrateEOSR16(&production, w * h, w, black, gains, gains.count, records, records.count,
                                         codes, codes.count) else { throw Failure.render }
        } else { production = plane }
        var unequal = 0, peak = 0, productionErrors = 0, discarded = 0, maxLoss = 0
        reference.withUnsafeBytes { bytes in
            for i in plane.indices {
                let expected = Int(bytes.loadUnaligned(fromByteOffset: 2 * i, as: UInt16.self))
                if Int(plane[i]) != expected {
                    unequal += 1
                    peak = max(peak, abs(Int(plane[i]) - expected))
                }
                if Int(production[i]) != expected { productionErrors += 1 }
                let legacy = min(16383, (expected + 2) / 4)
                let loss = abs(4 * legacy - expected)
                if loss > 0 { discarded += 1; maxLoss = max(loss, maxLoss) }
            }
        }
        print("OpenC1 full mosaic", plane.count, "unequal", unequal, "peak", peak, "production unequal", productionErrors,
              "rounding", discarded, "loss", maxLoss, "time", ms, "ms")
        guard unequal == 0, productionErrors == 0 else { throw Failure.mismatch }
    }

    static func checkFixture(_ path: String, reference: NativeLCCProfile, flags: Int, status: Int) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: path + ".plane"))
        guard let black = UInt16(try String(contentsOfFile: path + ".black", encoding: .utf8)),
              data.count == 1536 * 1024 * 2 else { throw Failure.arguments }
        let pixels = data.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
        var words = 4000, bytes = 540000, severe = false
        var records = [UInt16](repeating: 0, count: words), codes = [UInt8](repeating: 0, count: bytes)
        if flags & 1 == 0 {
            guard OpenC1MeasureLCCDust(pixels, pixels.count, 1536, 1024, black,
                                       &records, &words, &codes, &bytes, &severe) else { throw Failure.render }
        } else { words = 0; bytes = 0 }
        let identical = records.prefix(words).elementsEqual(reference.dust?.records ?? []) &&
                        codes.prefix(bytes).elementsEqual(reference.dust?.codes ?? [])
        let step = 64 // Both grids reach the minimum spacing on this fixture.
        var light = [UInt16](repeating: 0, count: 3 * 24 * 16)
        let warning = OpenC1MeasureLCCLight(pixels, pixels.count, 1536, 1024, black, Int32(step),
                                            black &- 0x1126, &light, 3 * 24 * 16)
        let computed = warning == 0 && severe ? 47 : Int(warning)
        print("OpenC1 fixture", (path as NSString).lastPathComponent, flags, "regions", words / 8,
              "bytes", bytes, "identical", identical, "status", computed, "expected", status)
        guard identical, status == computed else { throw Failure.mismatch }
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 6, let expectedStatus = Int(args[4]), let flags = Int(args[3]), (0...3).contains(flags) else {
            throw Failure.arguments
        }
        let technical = flags & 2 != 0, includeDust = flags & 1 == 0
        let raw = URL(fileURLWithPath: args[1])
        let original = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        let reference = try NativeLCCProfile(data: original)
        if raw.pathExtension.lowercased() == "dng" {
            return try checkFixture(args[5], reference: reference, flags: flags, status: expectedStatus)
        }
        let start = ProcessInfo.processInfo.systemUptime
        let (profile, exposure, archive) = try LCCCalibration.analyze(at: raw, technical: technical, includeDust: includeDust)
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
        if includeDust {
            print("OpenC1 dust", (profile.dust?.records.count ?? 0) / 8, "codes", profile.dust?.codes.count ?? 0,
                  "identical", profile.dust == reference.dust)
        }
        guard profile.color == reference.color, profile.light == reference.light, profile.dust == reference.dust,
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
        if includeDust {
            for mode in ["dust", "both"] {
                let color = mode == "both" ? profile.color : nil
                let name = args[5] + "." + mode
                print("OpenC1 mode", mode)
                try checkMosaic(color, dust: profile.dust, file: URL(fileURLWithPath: name))
                if raw.pathExtension.lowercased() == "cr3" {
                    try checkFull(color, dust: profile.dust, raw: raw, file: URL(fileURLWithPath: name + ".full"))
                }
            }
        }
        if !technical, !includeDust, ProcessInfo.processInfo.environment["CHECK_RENDER"] == "1" {
            try compareRenders(raw: raw, calibration: profile.color)
        }
    }
}
