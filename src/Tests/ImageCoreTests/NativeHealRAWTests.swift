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

    func testWeightedCloneRendersOriginalColorChangesInViewerAndCroppedExport() throws {
        let url = try writeTexturedDNG()
        let size = CGSize(width: drawing.width, height: drawing.height)
        let engine = RawImageEngine.shared
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        settings.sharpening.amount = 0
        settings.noiseReduction.luminance = 0
        settings.noiseReduction.color = 0
        settings.noiseReduction.singlePixel = 0
        func frame(_ settings: IC_ProcessSettings) throws -> RawImageEngine.NativeViewerFrame {
            try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
        }
        let unmasked = try frame(settings)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = CIContext(options: [.workingColorSpace: NativeRepairReadback.colorSpace, .workingFormat: CIFormat.RGBAf])
        func rgb(_ image: CIImage, _ point: CGPoint) -> [Int] {
            var rgba = [UInt8](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 4,
                    bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)), format: .RGBA8, colorSpace: space)
            }
            return rgba.prefix(3).map(Int.init)
        }
        func argb(_ value: Any) throws -> [Int] {
            let word = try XCTUnwrap(UInt32(try XCTUnwrap(value as? String), radix: 16))
            return [16, 8, 0].map { Int(word >> $0 & 255) }
        }
        let single = try NativeZonedCloneArchiveTests.read("single-clone-updated")
        let id = try XCTUnwrap(single.masks.first?.id)
        var singleSettings = settings
        singleSettings.localAdjustments[0].nativeRepair = try NativeMaskAsset(archive: single, id: id).nativeRepair
        let singleFrame = try frame(singleSettings)
        let golden = try String(contentsOf: reference.appendingPathComponent("zoned-clone-dng-golden.ndjson"), encoding: .utf8)
        for line in golden.split(separator: "\n").dropFirst() {
            let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            guard row["edge"] as? Int == 0 else { continue }
            let name = try XCTUnwrap(row["case"] as? String)
            let archive = try NativeZonedCloneArchiveTests.read(name)
            let asset = try NativeMaskAsset(archive: archive, id: id)
            guard case .zonedClone? = asset.nativeRepair else { return XCTFail("Expected weighted Clone") }
            XCTAssertEqual(asset.nativeRepair?.requiresHealBasis, false)
            var edited = settings
            edited.localAdjustments[0].nativeRepair = asset.nativeRepair
            edited.localAdjustments[0].nativeRepairOwner = id
            let weighted = try frame(edited)
            for sample in try XCTUnwrap(row["samples"] as? [[Any]]) {
                let x = try XCTUnwrap(sample[0] as? Int), y = try XCTUnwrap(sample[1] as? Int)
                let point = CGPoint(x: x, y: drawing.height - 1 - y)
                XCTAssertEqual(Int(asset.raster.pixels[y * drawing.width + x]), sample[2] as? Int)
                let before = rgb(unmasked.image, point), after = rgb(weighted.image, point)
                let singlePixel = rgb(singleFrame.image, point)
                let nativeBefore = try argb(sample[3]), nativeSingle = try argb(sample[5]), nativeAfter = try argb(sample[6])
                for c in 0..<3 {
                    // Compare the filter's contribution: Apple and Capture
                    // One demosaic and develop this RAW differently.
                    XCTAssertEqual(Double(after[c] - before[c]), Double(nativeAfter[c] - nativeBefore[c]),
                                   accuracy: 5, "\(name) \(x),\(y)")
                    XCTAssertEqual(Double(after[c] - singlePixel[c]), Double(nativeAfter[c] - nativeSingle[c]),
                                   accuracy: 5, "\(name) relative to single Clone at \(x),\(y)")
                }
            }
            if name == "overlapping-clone" {
                let moved = NativeCoverArrow.Point(x: 202, y: 144)
                let arrows = try XCTUnwrap(asset.mode1SourcePlacement(index: 1, source: moved))
                let originalPreview = try NativeZonedCloneArchiveTests.read("clone-source-preview")
                XCTAssertEqual(arrows, try originalPreview.coverMetadata(for: id)?.arrows)
                let preview = try XCTUnwrap(asset.sourcePreview(arrows: arrows, selected: 1))
                XCTAssertGreaterThan(preview.priorities[0], 0)
                XCTAssertEqual(preview.priorities[1], 0)
                let temporary = try XCTUnwrap(engine.developNativeRepairPreview(preview, from: weighted, with: edited))
                let originalRelease = try NativeZonedCloneArchiveTests.read("clone-source-commit")
                var released = edited
                released.localAdjustments[0].nativeRepair = try NativeMaskAsset(archive: originalRelease, id: id).nativeRepair
                let releasedFrame = try frame(released)
                let movedGolden = try String(contentsOf: reference.appendingPathComponent("zoned-clone-move-golden.ndjson"),
                                             encoding: .utf8)
                let first = try XCTUnwrap(movedGolden.split(separator: "\n").first)
                let movedRow = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(first.utf8)) as? [String: Any])
                XCTAssertEqual(movedRow["edge"] as? Int, 0)
                for sample in try XCTUnwrap(movedRow["samples"] as? [[Any]]) {
                    let x = try XCTUnwrap(sample[0] as? Int), y = try XCTUnwrap(sample[1] as? Int)
                    let point = CGPoint(x: x, y: drawing.height - 1 - y)
                    let base = rgb(weighted.image, point), final = rgb(releasedFrame.image, point)
                    let transient = rgb(temporary.image, point)
                    let nativeBase = try argb(sample[2]), nativeRelease = try argb(sample[3]), nativePreview = try argb(sample[4])
                    for c in 0..<3 {
                        XCTAssertEqual(Double(final[c] - base[c]), Double(nativeRelease[c] - nativeBase[c]),
                                       accuracy: 5, "Released Clone at \(x),\(y)")
                        XCTAssertEqual(Double(transient[c] - final[c]), Double(nativePreview[c] - nativeRelease[c]),
                                       accuracy: 5, "Clone priority at \(x),\(y)")
                    }
                }
                let priorityPoint = CGPoint(x: 145, y: drawing.height - 1 - 140)
                XCTAssertNotEqual(rgb(temporary.image, priorityPoint), rgb(releasedFrame.image, priorityPoint))
                let point = CGPoint(x: 177, y: drawing.height - 1 - 145)
                let expected = rgb(weighted.image, point)
                XCTAssertNotEqual(expected, rgb(singleFrame.image, point))
                edited.geometry.cropRect = CGRect(x: 0.4, y: 0.3, width: 0.35, height: 0.45)
                let crop = try frame(edited)
                let exported = try XCTUnwrap(engine.developImage(at: url, with: edited, quality: .export))
                XCTAssertFalse(crop.cropPixelRect.contains(CGPoint(x: 32, y: drawing.height - 1 - 112)))
                XCTAssertTrue(crop.cropPixelRect.contains(point))
                XCTAssertEqual(exported.extent, crop.image.extent)
                XCTAssertEqual(rgb(exported, CGPoint(x: point.x - crop.cropPixelRect.minX,
                                                     y: point.y - crop.cropPixelRect.minY)), expected)
            }
        }
    }

    func testSavedMultipleHealArrowsRenderAgainstNativeControlsInViewerAndExport() throws {
        let url = try writeTexturedDNG()
        let engine = RawImageEngine.shared
        let size = CGSize(width: drawing.width, height: drawing.height)
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        settings.sharpening.amount = 0
        settings.noiseReduction.luminance = 0
        settings.noiseReduction.color = 0
        settings.noiseReduction.singlePixel = 0
        func frame(_ settings: IC_ProcessSettings) throws -> RawImageEngine.NativeViewerFrame {
            try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
        }
        let raw = try FullResolutionImageSource.loadWithMetadata(from: url).image
        let disk = try Data(contentsOf: reference.appendingPathComponent("heal-cover-rgb16.deflate"))
        var exactRGB = [UInt16](repeating: 0, count: drawing.width * drawing.height * 3)
        let count = exactRGB.withUnsafeMutableBytes { output in
            disk.withUnsafeBytes { input in
                compression_decode_buffer(output.bindMemory(to: UInt8.self).baseAddress!, output.count,
                    input.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        XCTAssertEqual(count, exactRGB.count * 2)
        let unmasked = try frame(settings)
        let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = CIContext(options: [.workingColorSpace: NativeRepairReadback.colorSpace, .workingFormat: CIFormat.RGBAf])
        func rgb(_ image: CIImage, _ point: CGPoint) -> [Int] {
            var bytes = [UInt8](repeating: 0, count: 4)
            bytes.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 4,
                    bounds: CGRect(origin: point, size: .init(width: 1, height: 1)), format: .RGBA8, colorSpace: srgb)
            }
            return bytes.prefix(3).map(Int.init)
        }
        func argb(_ hex: String) throws -> [Int] {
            let word = try XCTUnwrap(UInt32(hex, radix: 16))
            return [16, 8, 0].map { Int(word >> $0 & 255) }
        }
        let golden = try String(contentsOf: reference.appendingPathComponent("multi-heal-dng-golden.ndjson"), encoding: .utf8)
        let id = NativeHealArchiveTests.multiple
        for line in golden.split(separator: "\n").dropFirst() {
            let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            guard row["edge"] as? Int == 0 else { continue }
            let name = try XCTUnwrap(row["case"] as? String)
            let archive = try NativeHealArchiveTests.read(name)
            let asset = try NativeMaskAsset(archive: archive, id: id)
            guard case let .zonedHeal(repair)? = asset.nativeRepair else { return XCTFail("Expected weighted Heal: \(name)") }
            let cover = try XCTUnwrap(asset.coverMetadata)
            for (ordinal, value) in repair.arrows.enumerated() {
                let arrow = try XCTUnwrap(value)
                let decoded = try XCTUnwrap(cover.cachedGains[ordinal].flatMap(NativeHealGainGrid.init(data:)))
                let analyzed = try XCTUnwrap(repair.analyze(raw, ordinal: ordinal, arrow: arrow)?.gain)
                let box = arrow.analysisBox
                let direct = try XCTUnwrap(NativeHealGainAnalysis.build(pixel: { x, y in
                    let offset = (y * self.drawing.width + x) * 3
                    return .init(exactRGB[offset], exactRGB[offset + 1], exactRGB[offset + 2])
                }, drawing: asset.raster, bounds: .init(x: box.left, y: box.top,
                    width: box.width, height: box.height), source: arrow.source, destination: arrow.destination,
                    zoneWeight: { repair.map.analysisWeight(ordinal: ordinal, x: $0, y: $1) }))
                for y in [box.top, (box.top + box.bottom) / 2, box.bottom] {
                    for x in [box.left, (box.left + box.right) / 2, box.right] {
                        let sample = SIMD2(Float(x), Float(y))
                        let a = analyzed.gain(atRawPixel: sample), b = decoded.gain(atRawPixel: sample)
                        let nativeRGB = direct.gain(atRawPixel: sample)
                        for c in 0..<3 {
                            XCTAssertEqual(nativeRGB[c], b[c], accuracy: 0.002, "\(name), arrow \(ordinal), \(sample), native RGB")
                            XCTAssertEqual(a[c], b[c], accuracy: 0.012, "\(name), arrow \(ordinal), \(sample), decoded RAW")
                        }
                    }
                }
            }
            var healed = settings
            healed.localAdjustments[0].nativeRepair = asset.nativeRepair
            let after = try frame(healed)
            let samples = try XCTUnwrap(row["samples"] as? [[Any]])
            for sample in samples {
                let x = try XCTUnwrap(sample[0] as? Int), y = try XCTUnwrap(sample[1] as? Int)
                let point = CGPoint(x: x, y: drawing.height - 1 - y)
                let nativeBefore = try argb(XCTUnwrap(sample[2] as? String))
                let nativeAfter = try argb(XCTUnwrap(sample[3] as? String))
                XCTAssertEqual(Int(asset.raster.pixels[y * drawing.width + x]), sample[4] as? Int)
                let beforePixel = rgb(unmasked.image, point), afterPixel = rgb(after.image, point)
                for c in 0..<3 {
                    XCTAssertEqual(Double(afterPixel[c] - beforePixel[c]), Double(nativeAfter[c] - nativeBefore[c]),
                                   accuracy: 5, "\(name) \(x),\(y): \(beforePixel) -> \(afterPixel)")
                }
            }
            if name == "overlapping-heal" {
                let reopened = try NativeHealArchiveTests.read("reopened-overlapping-heal")
                healed.localAdjustments[0].nativeRepair = try NativeMaskAsset(archive: reopened, id: id).nativeRepair
                let point = CGPoint(x: 177, y: drawing.height - 1 - 145)
                let expected = rgb(after.image, point)
                XCTAssertEqual(rgb(try frame(healed).image, point), expected)
                healed.geometry.cropRect = CGRect(x: 0.45, y: 0.3, width: 0.23, height: 0.3)
                let cropped = try frame(healed)
                XCTAssertTrue(cropped.cropPixelRect.contains(point))
                XCTAssertFalse(cropped.cropPixelRect.contains(CGPoint(x: 32, y: drawing.height - 1 - 112)))
                XCTAssertFalse(cropped.cropPixelRect.contains(CGPoint(x: 250, y: drawing.height - 1 - 46)))
                let exported = try XCTUnwrap(engine.developImage(at: url, with: healed, quality: .export))
                XCTAssertEqual(exported.extent, cropped.image.extent)
                XCTAssertEqual(rgb(exported, .init(x: point.x - cropped.cropPixelRect.minX,
                    y: point.y - cropped.cropPixelRect.minY)), expected)
            }
        }
    }

    func testTransientSourcePreviewMatchesBareNativePlacementAndKeepsFinalSettings() throws {
        let url = try writeTexturedDNG()
        let engine = RawImageEngine.shared
        let size = CGSize(width: drawing.width, height: drawing.height)
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        settings.sharpening.amount = 0
        settings.noiseReduction.luminance = 0
        settings.noiseReduction.color = 0
        settings.noiseReduction.singlePixel = 0
        let control = try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
        let archive = try NativeHealArchiveTests.read("heal-preview-base")
        let id = NativeHealArchiveTests.multiple
        let asset = try NativeMaskAsset(archive: archive, id: id)
        settings.localAdjustments[0].nativeRepair = asset.nativeRepair
        settings.localAdjustments[0].nativeRepairOwner = id
        let base = try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: size, with: settings))
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = CIContext(options: [.workingColorSpace: NativeRepairReadback.colorSpace, .workingFormat: CIFormat.RGBAf])
        func rgb(_ image: CIImage, _ x: Int, _ y: Int) -> [Int] {
            var bytes = [UInt8](repeating: 0, count: 4)
            bytes.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 4,
                    bounds: CGRect(x: x, y: drawing.height - 1 - y, width: 1, height: 1),
                    format: .RGBA8, colorSpace: colorSpace)
            }
            return bytes.prefix(3).map(Int.init)
        }
        func argb(_ input: Any) throws -> [Int] {
            let hex = try XCTUnwrap(input as? String)
            let word = try XCTUnwrap(UInt32(hex, radix: 16))
            return [16, 8, 0].map { Int(word >> $0 & 255) }
        }
        let text = try String(contentsOf: reference.appendingPathComponent("heal-preview-dng-golden.ndjson"), encoding: .utf8)
        let rows = try text.split(separator: "\n").dropFirst().map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }.filter { $0["edge"] as? Int == 0 }
        XCTAssertEqual(rows.count, 3)
        for (row, expectedPriority) in zip(rows, [Float(0), 0.45007408, 1]) {
            let point = try XCTUnwrap(row["source"] as? [Float])
            let placed = try archive.editingCoverArrows(for: id,
                .sourcePlacement(index: 1, source: .init(x: point[0], y: point[1]), mode: .mode1))
            let metadata = try XCTUnwrap(placed.coverMetadata(for: id))
            XCTAssertEqual(asset.mode1SourcePlacement(index: 1, source: .init(x: point[0], y: point[1])),
                           metadata.arrows)
            let preview = try XCTUnwrap(asset.sourcePreview(arrows: metadata.arrows, selected: 1))
            XCTAssertEqual(preview.priorities[0], expectedPriority, accuracy: 1e-6)
            XCTAssertEqual(preview.priorities[1], 0)
            let rendered = try XCTUnwrap(engine.developNativeRepairPreview(preview, from: base, with: settings))
            XCTAssertEqual(rendered.rawCanvas, base.rawCanvas)
            XCTAssertEqual(rendered.cropPixelRect, base.cropPixelRect)
            for sample in try XCTUnwrap(row["samples"] as? [[Any]]) {
                let x = try XCTUnwrap(sample[0] as? Int), y = try XCTUnwrap(sample[1] as? Int)
                let nativeControl = try argb(sample[2]), nativePreview = try argb(sample[3])
                let swControl = rgb(control.image, x, y), swPreview = rgb(rendered.image, x, y)
                for channel in 0..<3 {
                    XCTAssertEqual(Double(swPreview[channel] - swControl[channel]),
                                   Double(nativePreview[channel] - nativeControl[channel]), accuracy: 5,
                                   "source \(point), sample \(x),\(y)")
                }
            }
            if expectedPriority == 1 {
                XCTAssertEqual(rgb(rendered.image, 160, 130), rgb(control.image, 160, 130))
                XCTAssertNotEqual(rgb(rendered.image, 177, 145), rgb(control.image, 177, 145))
            }
            var wrong = settings
            wrong.localAdjustments[0].nativeRepairOwner = UUID()
            XCTAssertNil(engine.developNativeRepairPreview(preview, from: base, with: wrong))
            wrong = settings
            wrong.geometry.cropRect = CGRect(x: 0.25, y: 0.3, width: 0.4, height: 0.4)
            XCTAssertNil(engine.developNativeRepairPreview(preview, from: base, with: wrong))
        }
        let exported = try XCTUnwrap(engine.developImage(at: url, with: settings, quality: .export))
        XCTAssertEqual(rgb(exported, 177, 145), rgb(base.image, 177, 145))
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
