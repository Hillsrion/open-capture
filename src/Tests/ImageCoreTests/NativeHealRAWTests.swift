import Compression
import CoreImage
import Foundation
import XCTest
@testable import ImageCore

final class NativeHealRAWTests: XCTestCase {
    private let reference = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tools/NativeMaskReference")
    private let source = NativeCoverArrow.Point(x: 32, y: 112)
    private let destination = NativeCoverArrow.Point(x: 160, y: 144)
    private let drawing = NativeMaskArchive.Raster(width: 320, height: 256, pixels: (0..<(320 * 256)).map { i in
        (128..<192).contains(i % 320) && (112..<176).contains(i / 320) ? 255 : 0
    })

    func testFullRAWDecodePreparesGainsCloseToTheOriginal() throws {
        let url = try writeTexturedDNG()
        let decoded = try FullResolutionImageSource.loadWithMetadata(from: url)
        XCTAssertTrue(decoded.isRAW)
        XCTAssertTrue(decoded.hasLinearSRGBCoverBasis)
        let zone = try XCTUnwrap(NativeRepairSimpleZone(drawing: drawing))
        let prepared = try XCTUnwrap(NativeHealAnalysisPreparation.analyze(image: decoded.image,
            drawing: drawing, zone: zone, bounds: zone.bounds, source: source, destination: destination))
        let actual = try XCTUnwrap(prepared.gain)
        let expected = try readReferenceGain()
        for y: Float in [112, 144, 176] {
            for x: Float in [128, 160, 192] {
                let point = SIMD2(x, y)
                let a = actual.gain(atRawPixel: point), b = expected.gain(atRawPixel: point)
                // Independent original capture. Apple's demosaic differs,
                // but a display gamma/profile here materially changes the fit.
                for c in 0..<3 { XCTAssertEqual(a[c], b[c], accuracy: 0.004) }
            }
        }
    }

    func testSingleHealMatchesTheOriginalCorrectionInViewerAndCroppedExport() throws {
        let url = try writeTexturedDNG()
        let engine = RawImageEngine.shared
        let rawSize = CGSize(width: drawing.width, height: drawing.height)
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        settings.sharpening.amount = 0
        settings.noiseReduction.luminance = 0
        settings.noiseReduction.color = 0
        settings.noiseReduction.singlePixel = 0
        func viewer(_ settings: IC_ProcessSettings) throws -> RawImageEngine.NativeViewerFrame {
            try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: rawSize, with: settings))
        }
        let before = try viewer(settings)
        let id = NativeHealArchiveTests.first
        let archived = try NativeHealArchiveTests.read("analysed-heal")
        let asset = try NativeMaskAsset(archive: archived, id: id)
        guard case .heal? = asset.nativeRepair else { return XCTFail("Expected a renderable saved Heal") }
        settings.localAdjustments[0].nativeRepair = asset.nativeRepair
        let after = try viewer(settings)
        let clone = try XCTUnwrap(NativeCloneRenderOperationTests.makeClone(width: drawing.width, height: drawing.height,
            pixels: drawing.pixels, source: source, destination: destination))
        var cloneSettings = settings
        cloneSettings.localAdjustments[0].nativeRepair = .clone(clone)
        let cloneFrame = try viewer(cloneSettings)

        let outputSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = CIContext(options: [.workingColorSpace: NativeRepairReadback.colorSpace, .workingFormat: CIFormat.RGBAf])
        func channels(_ image: CIImage, x: CGFloat, y: CGFloat) -> [Int] {
            var rgba = [UInt8](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                    format: .RGBA8, colorSpace: outputSpace)
            }
            return rgba.map(Int.init)
        }
        let point = CGPoint(x: 156, y: drawing.height - 1 - 140)
        let healed = channels(after.image, x: point.x, y: point.y)
        let cloned = channels(cloneFrame.image, x: point.x, y: point.y)
        // Native sampled [117,117,117] before analysis and [120,125,130]
        // after. Compare the Heal contribution, not the baseline tone curves.
        for c in 0..<3 {
            let delta = healed[c] - cloned[c]
            XCTAssertEqual(Double(delta), [3.0, 8.0, 13.0][c], accuracy: 3, "Heal \(healed), Clone \(cloned)")
        }
        XCTAssertEqual(healed[3], 255)
        XCTAssertEqual(channels(after.image, x: 127, y: point.y), channels(before.image, x: 127, y: point.y))

        // Native bare load/save does not retain its runtime gain cache.
        let reopened = try NativeHealArchiveTests.read("reopened-heal")
        var other = settings
        other.localAdjustments[0].nativeRepair = try NativeMaskAsset(archive: reopened, id: id).nativeRepair
        XCTAssertEqual(channels(try viewer(other).image, x: point.x, y: point.y), healed)

        // Keep the Gray8 drawing and BBox, but clear the saved zone cell
        // covering the sample. A renderer that recreates the zone from
        // Gray8 would still heal this pixel.
        var bytes = archived.serialized()
        let firstID = try XCTUnwrap(bytes.range(of: Data([0x48, 0x10, 0x27, 8]))).lowerBound
        let sampleCell = firstID + 2 + (140 / 4 - 112 / 4) * 64 + (156 / 4 - 128 / 4)
        XCTAssertEqual(bytes[sampleCell], 8)
        bytes[sampleCell] = 0
        let hole = try NativeMaskAsset(archive: NativeMaskArchive(data: bytes), id: id)
        XCTAssertEqual(hole.raster, asset.raster)
        other.localAdjustments[0].nativeRepair = hole.nativeRepair
        XCTAssertEqual(channels(try viewer(other).image, x: point.x, y: point.y),
                       channels(before.image, x: point.x, y: point.y))

        settings.geometry.cropRect = CGRect(x: 0.35, y: 0.25, width: 0.45, height: 0.5)
        let cropped = try viewer(settings)
        XCTAssertFalse(cropped.cropPixelRect.contains(CGPoint(x: 32, y: drawing.height - 1 - 112)))
        XCTAssertTrue(cropped.cropPixelRect.contains(point))
        let exported = try XCTUnwrap(engine.developImage(at: url, with: settings, quality: .export))
        XCTAssertEqual(exported.extent, cropped.image.extent)
        XCTAssertEqual(channels(exported, x: point.x - cropped.cropPixelRect.minX,
            y: point.y - cropped.cropPixelRect.minY), healed)
    }

    func testCameraProfileMismatchDoesNotSubstituteDevelopedRGBForSensorSpace() throws {
        let url = try writeTexturedDNG(differentProfile: true)
        let loaded = try FullResolutionImageSource.loadWithMetadata(from: url)
        XCTAssertTrue(loaded.isRAW)
        XCTAssertFalse(loaded.hasLinearSRGBCoverBasis)
        let engine = RawImageEngine.shared
        let size = CGSize(width: drawing.width, height: drawing.height)
        var settings = IC_ProcessSettings()
        let before = try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
        settings.localAdjustments[0].nativeRepair = .heal(try healCover())
        let guarded = try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
        let rect = NativeRepairReadback.RawRect(left: 156, top: 140, width: 1, height: 1)
        XCTAssertEqual(try XCTUnwrap(NativeRepairReadback.read(guarded.image, rawRect: rect,
            width: drawing.width, height: drawing.height)), try XCTUnwrap(NativeRepairReadback.read(before.image,
            rawRect: rect, width: drawing.width, height: drawing.height)))
    }

    private func healCover() throws -> NativeSingleRepairInput {
        let arrow = NativeCoverArrow(rawType: 2, sourceXBits: source.xBits, sourceYBits: source.yBits,
            destinationXBits: destination.xBits, destinationYBits: destination.yBits, options: 16)
        return try XCTUnwrap(NativeSingleRepairInput(cover: .init(maskIndex: 0, type: 2, arrowCount: 1, arrows: [arrow]),
            raster: drawing))
    }

    private func writeTexturedDNG(differentProfile: Bool = false) throws -> URL {
        let name = differentProfile ? "heal-cover-textured-profile.dng.deflate" : "heal-cover-textured.dng.deflate"
        let data = try Data(contentsOf: reference.appendingPathComponent(name))
        var bytes = [UInt8](repeating: 0, count: 164534)
        let count = bytes.withUnsafeMutableBufferPointer { output in
            data.withUnsafeBytes { input in
                guard let dst = output.baseAddress,
                      let src = input.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dst, output.count, src, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        XCTAssertEqual(count, bytes.count)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("heal-cover-\(UUID()).dng")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try Data(bytes).write(to: url)
        return url
    }

    private func readReferenceGain() throws -> NativeHealGainGrid {
        let text = try String(contentsOf: reference.appendingPathComponent("heal-gain-dng-golden.ndjson"), encoding: .utf8)
        let line = try XCTUnwrap(text.split(separator: "\n").dropFirst().first)
        let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let hex = Array(try XCTUnwrap(row["gainData"] as? String))
        let bytes = try Data(Swift.stride(from: 0, to: hex.count - 1, by: 2).map {
            try XCTUnwrap(UInt8(String(hex[$0...($0 + 1)]), radix: 16))
        })
        return try XCTUnwrap(NativeHealGainGrid(data: bytes))
    }
}
