import Compression
import CoreImage
import Foundation
import XCTest
@testable import ImageCore

/// Multiple active native repair layers. The original runs one CloneBlend over
/// all layer slots in index order: each layer samples the immutable pre-repair
/// source and blends into the accumulated output (multi-layer-dng golden).
final class NativeMultiLayerRepairTests: XCTestCase {
    private let reference = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tools/NativeMaskReference")
    private let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    // Oracle geometry from multi-layer-dng-golden.ndjson on the 320x256 grid.
    private let destinationA = NativeCoverArrow.Point(x: 96, y: 48)
    private let sourceB = NativeCoverArrow.Point(x: 96, y: 48)
    private let destinationB = NativeCoverArrow.Point(x: 200, y: 100)
    private let destinationC = NativeCoverArrow.Point(x: 98, y: 50)

    private func coverageRaster(x: Range<Int>, y: Range<Int>) -> NativeMaskArchive.Raster {
        NativeMaskArchive.Raster(width: 320, height: 256, pixels: (0..<(320 * 256)).map { i in
            x.contains(i % 320) && y.contains(i / 320) ? 255 : 0
        })
    }

    private func makeClone(coverage: NativeMaskArchive.Raster, source: NativeCoverArrow.Point,
                           destination: NativeCoverArrow.Point) throws -> NativeSingleRepairInput {
        let arrow = NativeCoverArrow(rawType: 1, sourceXBits: source.xBits, sourceYBits: source.yBits,
            destinationXBits: destination.xBits, destinationYBits: destination.yBits, options: 16)
        return try XCTUnwrap(NativeSingleRepairInput(cover: .init(maskIndex: 0, type: 1, arrowCount: 1, arrows: [arrow]),
            raster: coverage))
    }

    private lazy var cloneARaster = coverageRaster(x: 92..<100, y: 44..<52)
    private lazy var cloneBRaster = coverageRaster(x: 196..<204, y: 96..<104)
    private lazy var cloneCRaster = coverageRaster(x: 94..<102, y: 46..<54)

    func testStackAppliesLayersInOrderFromTheImmutableBase() throws {
        let cloneA = try makeClone(coverage: cloneARaster, source: .init(x: 32, y: 24), destination: destinationA)
        let cloneB = try makeClone(coverage: cloneBRaster, source: sourceB, destination: destinationB)
        let cloneC = try makeClone(coverage: cloneCRaster, source: .init(x: 40, y: 60), destination: destinationC)
        // Distinct vertical stripes: A's painted pixels must differ from the
        // base at its destination, and A/C carry different source shifts.
        let extent = CGRect(x: 0, y: 0, width: 320, height: 256)
        var base = CIImage(color: .black).cropped(to: extent)
        for i in 0..<16 {
            let color = CIColor(red: CGFloat(i) / 16, green: CGFloat(i * 7 % 16) / 16, blue: CGFloat(i * 13 % 16) / 16)
            base = CIImage(color: color).cropped(to: CGRect(x: i * 20, y: 0, width: 20, height: 256))
                .composited(over: base)
        }
        // B samples the exact region A paints. In the ordered stack its
        // destination must copy the original base, not A's painted output.
        let stacked = try XCTUnwrap(NativeCoverRenderOperation.apply(input: base,
            repairs: [(.clone(cloneA), 1, nil), (.clone(cloneB), 1, nil)], analysisSource: base))
        let bAlone = try XCTUnwrap(NativeCoverRenderOperation.apply(input: base,
            repairs: [(.clone(cloneB), 1, nil)], analysisSource: base))
        let aAlone = try XCTUnwrap(NativeCoverRenderOperation.apply(input: base,
            repairs: [(.clone(cloneA), 1, nil)], analysisSource: base))
        let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAf])
        func pixels(_ image: CIImage, x: Int, y: Int) -> [Float] {
            var rgba = [Float](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 16,
                    bounds: CGRect(x: x, y: 255 - y, width: 1, height: 1), format: .RGBAf, colorSpace: space)
            }
            return rgba
        }
        for y in 96..<104 {
            for x in 196..<204 {
                XCTAssertEqual(pixels(stacked, x: x, y: y), pixels(bAlone, x: x, y: y), "B destination \(x),\(y)")
                XCTAssertEqual(pixels(stacked, x: x, y: y), pixels(base, x: x - 104, y: y - 52),
                               "B did not sample the immutable base at \(x),\(y)")
            }
        }
        for y in 44..<52 {
            for x in 92..<100 {
                XCTAssertEqual(pixels(stacked, x: x, y: y), pixels(aAlone, x: x, y: y), "A destination \(x),\(y)")
            }
        }
        // Overlapping destinations accumulate in layer order against the
        // shared output; reversing the order changes the overlap.
        let orderedAC = try XCTUnwrap(NativeCoverRenderOperation.apply(input: base,
            repairs: [(.clone(cloneA), 0.5, nil), (.clone(cloneC), 0.5, nil)], analysisSource: base))
        let orderedCA = try XCTUnwrap(NativeCoverRenderOperation.apply(input: base,
            repairs: [(.clone(cloneC), 0.5, nil), (.clone(cloneA), 0.5, nil)], analysisSource: base))
        let sequentialAC = try XCTUnwrap(NativeSingleRepairRenderOperation.apply(
            input: try XCTUnwrap(NativeSingleRepairRenderOperation.apply(
                input: base, repair: cloneA, opacity: 0.5, analysisSource: base)),
            repair: cloneC, opacity: 0.5, analysisSource: base))
        var overlapDifferences = 0
        for y in 46..<52 {
            for x in 94..<100 {
                XCTAssertEqual(pixels(orderedAC, x: x, y: y), pixels(sequentialAC, x: x, y: y), "accumulation \(x),\(y)")
                if pixels(orderedAC, x: x, y: y) != pixels(orderedCA, x: x, y: y) { overlapDifferences += 1 }
            }
        }
        XCTAssertGreaterThan(overlapDifferences, 0, "layer order must matter in the overlap")
    }

    func testDistantRepairsCompositeWithoutReadingTheGap() throws {
        let width = 3072, height = 2304
        // The far dab straddles the patch boundary at x=2832.
        let near = SIMD2(16, 16), far = SIMD2(2828, 2240)
        let groups = [near, far]
        var drawing = [UInt8](repeating: 0, count: width * height)
        let side = NativeRepairStoredZone.tileSide
        let tileColumns = width / (4 * side)
        var tiles = [NativeRepairStoredZone.Tile?](repeating: nil, count: tileColumns * (height / (4 * side)))
        var boxes: [SIMD4<Int32>] = []
        for (ordinal, point) in groups.enumerated() {
            let id = UInt16(NativeRepairStoredZone.idBase + ordinal)
            let x = point.x, y = point.y
            for row in y..<(y + 8) {
                let start = row * width + x
                drawing.replaceSubrange(start..<(start + 8), with: repeatElement(255, count: 8))
            }
            var cells = [NativeRepairStoredZone.Cell](repeating: .blank, count: side * side)
            for row in (y / 4 % side)..<(y / 4 % side + 2) {
                for column in (x / 4 % side)..<(x / 4 % side + 2) {
                    cells[row * side + column] = .init(ids: .init(0, id, 0, 0),
                        first: NativeRepairStoredZone.Cell.full, second: .zero)
                }
            }
            tiles[(y / (4 * side)) * tileColumns + x / (4 * side)] = .init(columns: side, cells: cells)
            boxes.append(.init(Int32(x), Int32(x + 8), Int32(y), Int32(y + 8)))
        }
        let raster = NativeMaskArchive.Raster(width: width, height: height, pixels: drawing)
        let simple = try makeClone(coverage: raster, source: .init(x: 52, y: 20), destination: .init(x: 20, y: 20))
        func arrow(from source: NativeCoverArrow.Point, to destination: NativeCoverArrow.Point) -> NativeCoverArrow {
            .init(rawType: 1, sourceXBits: source.xBits, sourceYBits: source.yBits,
                destinationXBits: destination.xBits, destinationYBits: destination.yBits, options: 16)
        }
        let metadata = NativeMaskArchive.CoverMetadata(maskIndex: 0, type: 1, arrowCount: 2, arrows: [
            arrow(from: .init(x: 84, y: 20), to: .init(x: 20, y: 20)),
            arrow(from: .init(x: 20, y: 20), to: .init(x: 2832, y: 2244))
        ], hasZoneMap: true)
        let weighted = try XCTUnwrap(NativeZonedRepairInput(cover: metadata, raster: raster,
            map: .init(width: width, height: height, boxes: boxes, tiles: tiles)))
        XCTAssertGreaterThan(weighted.drawingBox.area, NativeRepairReadback.maximumPatchPixels)

        var image = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        for (x, y, color) in [(48, 16, CIColor.green), (2860, 2240, .red), (80, 16, .blue)] {
            image = CIImage(color: color).cropped(to: CGRect(x: x, y: height - y - 8, width: 8, height: 8))
                .composited(over: image)
        }
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].nativeRepair = .clone(simple)
        settings.localAdjustments[15].nativeRepair = .zonedClone(weighted)
        settings.localAdjustments[15].opacity = 0.5
        let result = try XCTUnwrap(NativeCoverRenderOperation.apply(input: image, repairs: settings.nativeRepairLayers,
            analysisSource: image))
        func pixel(x: Int, y: Int) throws -> [Float] {
            try XCTUnwrap(NativeRepairReadback.read(result, rawRect: .init(left: x, top: y, width: 1, height: 1),
                width: width, height: height))
        }
        XCTAssertEqual(try pixel(x: 20, y: 20), [0, 0.5, 0.5, 1])
        // The last layer samples the unpainted black source under the first
        // layer's green destination, and blends it over the red destination.
        XCTAssertEqual(try pixel(x: 2831, y: 2244), [0.5, 0, 0, 1])
        XCTAssertEqual(try pixel(x: 2832, y: 2244), [0.5, 0, 0, 1])
        XCTAssertEqual(try pixel(x: 1024, y: 1024), [0, 0, 0, 1])
    }

    func testTwoNativeLayersRenderImmutableSourceAndOrderInViewerAndExport() throws {
        let url = try writeTexturedDNG()
        let engine = RawImageEngine.shared
        let rawSize = CGSize(width: 320, height: 256)
        func settings(_ assign: (inout IC_ProcessSettings) -> Void = { _ in }) -> IC_ProcessSettings {
            var value = IC_ProcessSettings()
            value.toneCurveID = "Linear"
            value.sharpening.amount = 0
            value.noiseReduction.luminance = 0
            value.noiseReduction.color = 0
            value.noiseReduction.singlePixel = 0
            assign(&value)
            return value
        }
        func viewer(_ value: IC_ProcessSettings) throws -> RawImageEngine.NativeViewerFrame {
            try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: rawSize, with: value))
        }
        let cloneA = try makeClone(coverage: cloneARaster, source: .init(x: 32, y: 24), destination: destinationA)
        let cloneB = try makeClone(coverage: cloneBRaster, source: sourceB, destination: destinationB)
        let cloneC = try makeClone(coverage: cloneCRaster, source: .init(x: 40, y: 60), destination: destinationC)
        let control = try viewer(settings())
        let aAlone = try viewer(settings { $0.localAdjustments[0].nativeRepair = .clone(cloneA) })
        let bAlone = try viewer(settings { $0.localAdjustments[0].nativeRepair = .clone(cloneB) })
        let caseA = try viewer(settings {
            $0.localAdjustments[0].nativeRepair = .clone(cloneA)
            $0.localAdjustments[1].nativeRepair = .clone(cloneB)
        })
        let outputSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = CIContext(options: [.workingColorSpace: NativeRepairReadback.colorSpace, .workingFormat: CIFormat.RGBAf])
        func channels(_ image: CIImage, x: Int, y: Int) -> [Int] {
            var bytes = [UInt8](repeating: 0, count: 4)
            bytes.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 4,
                    bounds: CGRect(x: x, y: 255 - y, width: 1, height: 1), format: .RGBA8, colorSpace: outputSpace)
            }
            return bytes.prefix(3).map(Int.init)
        }
        // A valid Clone and Heal in two different layers no longer suppress
        // each other: both destinations render in one Viewer frame.
        XCTAssertEqual(channels(caseA.image, x: 196, y: 100), channels(bAlone.image, x: 196, y: 100))
        XCTAssertEqual(channels(caseA.image, x: 96, y: 48), channels(aAlone.image, x: 96, y: 48))
        // B sampled the immutable base at A's region, not A's painted pixels
        // (original bDestinationVsAPainted=5286 vs bDestinationVsBAlone=0).
        XCTAssertNotEqual(channels(caseA.image, x: 196, y: 100), channels(aAlone.image, x: 96, y: 48))
        XCTAssertEqual(channels(caseA.image, x: 10, y: 10), channels(control.image, x: 10, y: 10))
        // Overlapping destinations at nontrivial opacity: order matters.
        let orderedAC = try viewer(settings {
            $0.localAdjustments[0].nativeRepair = .clone(cloneA)
            $0.localAdjustments[0].opacity = 0.5
            $0.localAdjustments[1].nativeRepair = .clone(cloneC)
            $0.localAdjustments[1].opacity = 0.5
        })
        let orderedCA = try viewer(settings {
            $0.localAdjustments[0].nativeRepair = .clone(cloneC)
            $0.localAdjustments[0].opacity = 0.5
            $0.localAdjustments[1].nativeRepair = .clone(cloneA)
            $0.localAdjustments[1].opacity = 0.5
        })
        XCTAssertNotEqual(channels(orderedAC.image, x: 96, y: 50), channels(orderedCA.image, x: 96, y: 50))
        XCTAssertNotEqual(channels(orderedAC.image, x: 96, y: 50), channels(aAlone.image, x: 96, y: 50))
        // An opacity-zero layer is inert behind an active layer.
        let zeroC = try viewer(settings {
            $0.localAdjustments[0].nativeRepair = .clone(cloneA)
            $0.localAdjustments[1].nativeRepair = .clone(cloneC)
            $0.localAdjustments[1].opacity = 0
        })
        for (x, y) in [(96, 48), (98, 50), (200, 100), (10, 10)] {
            XCTAssertEqual(channels(zeroC.image, x: x, y: y), channels(aAlone.image, x: x, y: y), "zero-opacity \(x),\(y)")
        }
        // Cropped export resolves both raw-grid repairs before the crop.
        var cropped = settings {
            $0.localAdjustments[0].nativeRepair = .clone(cloneA)
            $0.localAdjustments[1].nativeRepair = .clone(cloneB)
        }
        cropped.geometry.cropRect = CGRect(x: 0.5, y: 0.25, width: 0.4, height: 0.5)
        let croppedFrame = try viewer(cropped)
        XCTAssertTrue(croppedFrame.cropPixelRect.contains(CGPoint(x: 200, y: 255 - 100)))
        XCTAssertFalse(croppedFrame.cropPixelRect.contains(CGPoint(x: 96, y: 255 - 48)))
        let exported = try XCTUnwrap(engine.developImage(at: url, with: cropped, quality: .export))
        XCTAssertEqual(exported.extent, croppedFrame.image.extent)
        func bottomLeft(_ image: CIImage, x: Int, y: Int) -> [Int] {
            var bytes = [UInt8](repeating: 0, count: 4)
            bytes.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 4,
                    bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: outputSpace)
            }
            return bytes.prefix(3).map(Int.init)
        }
        XCTAssertEqual(bottomLeft(exported, x: 200 - Int(croppedFrame.cropPixelRect.minX),
            y: 255 - 100 - Int(croppedFrame.cropPixelRect.minY)), channels(caseA.image, x: 200, y: 100))
    }

    func testMixedCloneHealStackAndPreviewIsolation() throws {
        let url = try writeTexturedDNG()
        let engine = RawImageEngine.shared
        let rawSize = CGSize(width: 320, height: 256)
        func baseSettings() -> IC_ProcessSettings {
            var value = IC_ProcessSettings()
            value.toneCurveID = "Linear"
            value.sharpening.amount = 0
            value.noiseReduction.luminance = 0
            value.noiseReduction.color = 0
            value.noiseReduction.singlePixel = 0
            return value
        }
        func viewer(_ value: IC_ProcessSettings) throws -> RawImageEngine.NativeViewerFrame {
            try XCTUnwrap(engine.developNativeViewerFrame(at: url, expectedRawSize: rawSize, with: value))
        }
        let cloneA = try makeClone(coverage: cloneARaster, source: .init(x: 32, y: 24), destination: destinationA)
        let healArchive = try NativeHealArchiveTests.read("analysed-heal")
        let healID = NativeHealArchiveTests.first
        let healAsset = try NativeMaskAsset(archive: healArchive, id: healID)
        guard case .heal? = healAsset.nativeRepair else { return XCTFail("Expected a renderable saved Heal") }
        let outputSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = CIContext(options: [.workingColorSpace: NativeRepairReadback.colorSpace, .workingFormat: CIFormat.RGBAf])
        func channels(_ image: CIImage, x: Int, y: Int) -> [Int] {
            var bytes = [UInt8](repeating: 0, count: 4)
            bytes.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 4,
                    bounds: CGRect(x: x, y: 255 - y, width: 1, height: 1), format: .RGBA8, colorSpace: outputSpace)
            }
            return bytes.prefix(3).map(Int.init)
        }
        // The archived assets re-decode through the session reopen path.
        var cloneAloneSettings = baseSettings()
        cloneAloneSettings.localAdjustments[0].nativeRepair = .clone(cloneA)
        let cloneAlone = try viewer(cloneAloneSettings)
        var healAloneSettings = baseSettings()
        healAloneSettings.localAdjustments[0].nativeRepair = healAsset.nativeRepair
        healAloneSettings.localAdjustments[0].nativeRepairOwner = healID
        let healAlone = try viewer(healAloneSettings)
        var mixed = baseSettings()
        mixed.localAdjustments[0].nativeRepair = .clone(cloneA)
        mixed.localAdjustments[0].nativeRepairOwner = UUID()
        mixed.localAdjustments[1].nativeRepair = try NativeMaskAsset(archive: healArchive, id: healID).nativeRepair
        mixed.localAdjustments[1].nativeRepairOwner = healID
        let stacked = try viewer(mixed)
        // Original multi-layer-clone-heal: each layer renders its own
        // contribution identically to its alone control.
        XCTAssertEqual(channels(stacked.image, x: 96, y: 48), channels(cloneAlone.image, x: 96, y: 48))
        XCTAssertEqual(channels(stacked.image, x: 160, y: 144), channels(healAlone.image, x: 160, y: 144))

        // A mode-1 source-placement preview substitutes only its owned layer.
        let previewArchive = try NativeHealArchiveTests.read("heal-preview-base")
        let previewID = NativeHealArchiveTests.multiple
        let previewAsset = try NativeMaskAsset(archive: previewArchive, id: previewID)
        var stackSettings = baseSettings()
        stackSettings.localAdjustments[0].nativeRepair = .clone(cloneA)
        stackSettings.localAdjustments[0].nativeRepairOwner = UUID()
        stackSettings.localAdjustments[1].nativeRepair = previewAsset.nativeRepair
        stackSettings.localAdjustments[1].nativeRepairOwner = previewID
        let base = try viewer(stackSettings)
        let golden = try String(contentsOf: reference.appendingPathComponent("heal-preview-dng-golden.ndjson"),
                                 encoding: .utf8)
        let rows = try golden.split(separator: "\n").dropFirst().map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        let placement = try XCTUnwrap(rows.first { ($0["edge"] as? Int) == 0 })
        let point = try XCTUnwrap(placement["source"] as? [Float])
        let placed = try previewArchive.editingCoverArrows(for: previewID,
            .sourcePlacement(index: 1, source: .init(x: point[0], y: point[1]), mode: .mode1))
        let metadata = try XCTUnwrap(placed.coverMetadata(for: previewID))
        let preview = try XCTUnwrap(previewAsset.sourcePreview(arrows: metadata.arrows, selected: 1))
        let rendered = try XCTUnwrap(engine.developNativeRepairPreview(preview, from: base, with: stackSettings))
        XCTAssertEqual(channels(rendered.image, x: 96, y: 48), channels(base.image, x: 96, y: 48),
                       "the preview must not alter the unrelated Clone layer")
        XCTAssertEqual(channels(rendered.image, x: 10, y: 10), channels(base.image, x: 10, y: 10))
        // Export keeps the persisted stack and never carries the preview.
        let exported = try XCTUnwrap(engine.developImage(at: url, with: stackSettings, quality: .export))
        XCTAssertEqual(channels(exported, x: 96, y: 48), channels(base.image, x: 96, y: 48))
        // A preview whose owned layer is absent from the stack is rejected.
        var wrong = stackSettings
        wrong.localAdjustments[1].nativeRepairOwner = UUID()
        XCTAssertNil(engine.developNativeRepairPreview(preview, from: base, with: wrong))
    }

    private func writeTexturedDNG() throws -> URL {
        let data = try Data(contentsOf: reference.appendingPathComponent("heal-cover-textured.dng.deflate"))
        var bytes = [UInt8](repeating: 0, count: 164534)
        let count = bytes.withUnsafeMutableBufferPointer { output in
            data.withUnsafeBytes { input in
                guard let dst = output.baseAddress,
                      let src = input.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dst, output.count, src, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        XCTAssertEqual(count, bytes.count)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("multi-layer-\(UUID()).dng")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try Data(bytes).write(to: url)
        return url
    }
}
