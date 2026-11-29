import DataCore
import Foundation
import ImageCore
import XCTest
@testable import AppCoreShared

final class NativeMaskInitialAttachmentTests: XCTestCase {
    private var directory: URL!
    private var databaseURL: URL!
    private var variant: VariantBase!
    private var layer: LayerBase!
    private var maskURL: URL { directory.appendingPathComponent("CaptureOne/Settings1674/frame.nef.comask") }
    private let rootID = UUID(), unrelatedID = UUID()
    private let width = 65, height = 70

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("InitialNativeMask-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        databaseURL = directory.appendingPathComponent("Session.cosessiondb")
        let image = directory.appendingPathComponent("frame.nef")
        try Data([0]).write(to: image)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "image", path: image.path, fileName: image.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = LayerBase(uuid: "source", name: "Source", context: nil)
        layer.setMask(Array(repeating: 0, count: width * height), width: width, height: height)
        variant.layers.append(layer)
        variant.activeLayerIndex = 1
        XCTAssertTrue(try LayerStackPersistence.synchronize(variant))
    }

    override func tearDownWithError() throws {
        if let variant { COUndoRedoManager.shared.clearHistory(for: variant) }
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: directory)
    }

    func testDrawingAcquisitionIsReadOnlyAndOwnsExactNativeContent() throws {
        let input = try drawing()
        try install(input)
        let bytes = try Data(contentsOf: maskURL)
        let modified = variant.isModified
        let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
        XCTAssertEqual(source.masks.map(\.id), [rootID])
        XCTAssertEqual(source.serialized(), try input.isolatingMask(rootID).serialized())
        XCTAssertEqual(try source.nameData(for: rootID), try input.nameData(for: rootID))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertEqual(variant.isModified, modified)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    func testAddLumaMaySelectBoundRootFromSharedPackRatherThanRequiringAnOwnedProjection() throws {
        let input = try drawing()
        try install(input)
        XCTAssertEqual(input.masks.count, 2)
        XCTAssertTrue(try LayerNativeMaskEditor.addLuma(luma(), mode: .add, using: input, to: layer, in: variant))
        let saved = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertEqual(try saved.isolatingMask(rootID).serialized(), try input.isolatingMask(rootID).serialized())
        XCTAssertEqual(try saved.raster(for: unrelatedID), try input.raster(for: unrelatedID))
        XCTAssertNotNil(try savedLayer().nativeMaskAsset)
    }

    /// The measured apply names the incoming Luma mask BEFORE the add
    /// (AppCoreShared 0x3d2724..0x3d274c: uniqueSubmaskName:targetMask: over
    /// the SUBMASK_LUMA template): "Luma Range 1", then "Luma Range 2" over
    /// the grown compound, keeping the original submask's own name.
    func testAddLumaNamesTheNewSubmaskWithTheUniquifiedLumaTemplate() throws {
        let input = try drawing()
        try install(input)
        XCTAssertTrue(try LayerNativeMaskEditor.addLuma(luma(), mode: .add,
                using: LayerNativeMaskEditor.source(for: layer, in: variant), to: layer, in: variant))
        var asset = try XCTUnwrap(layer.nativeMaskAsset)
        var graph = try XCTUnwrap(try asset.archive.compositeMask(for: asset.id))
        XCTAssertEqual(graph.components.count, 2)
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[0].nameData), "source drawing")
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[1].nameData), "Luma Range 1")

        XCTAssertTrue(try LayerNativeMaskEditor.addLuma(luma(), mode: .subtract,
                using: LayerNativeMaskEditor.source(for: layer, in: variant), to: layer, in: variant))
        asset = try XCTUnwrap(layer.nativeMaskAsset)
        graph = try XCTUnwrap(try asset.archive.compositeMask(for: asset.id))
        XCTAssertEqual(graph.components.count, 3)
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[2].nameData), "Luma Range 2")
    }

    func testDrawingLumaAttachmentSupportsAllThreeNativeModesAndOneStepHistory() throws {
        for mode: NativeMaskCompositionParameters.Mode in [.add, .intersect, .subtract] {
            let input = try drawing()
            try install(input)
            let oldPixels = try XCTUnwrap(layer.mask)
            let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
            let mask = try luma()
            XCTAssertTrue(try LayerNativeMaskEditor.addLuma(mask, mode: mode, using: source, to: layer, in: variant))
            let result = try XCTUnwrap(layer.nativeMaskAsset)
            let graph = try XCTUnwrap(result.archive.compositeMask(for: result.id))
            XCTAssertEqual(graph.components.count, 2)
            XCTAssertEqual(graph.components[0].id, result.id)
            XCTAssertEqual(graph.components[0].composition, try source.compositionParameters(for: rootID))
            XCTAssertEqual(graph.components[1].composition, try NativeMaskCompositionParameters(mode: mode))
            XCTAssertEqual(try graph.components[1].archive.cachedLumaMask(for: graph.components[1].id)?.parameters, mask.parameters)
            XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[0].nameData), "source drawing")
            XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.components[0].nameData), -1)
            XCTAssertEqual(try graph.components[0].archive.raster(for: graph.components[0].id).pixels, oldPixels.map { UInt8(($0 * 255).rounded()) })
            let packBytes = try Data(contentsOf: maskURL)
            let pack = try NativeMaskArchive(data: packBytes)
            XCTAssertEqual(try pack.isolatingMask(rootID).serialized(), source.serialized())
            XCTAssertEqual(try pack.raster(for: unrelatedID), try input.raster(for: unrelatedID))
            XCTAssertEqual(try savedLayer().nativeMaskAsset, result)
            try verifyOriginal(root: result.id, expected: result.raster)
            COUndoRedoManager.shared.undo(for: variant)
            XCTAssertNil(variant.layers.last?.nativeMaskAsset)
            XCTAssertEqual(variant.layers.last?.maskUUID, rootID.uuidString)
            XCTAssertEqual(try savedLayer().mask, oldPixels)
            COUndoRedoManager.shared.redo(for: variant)
            XCTAssertEqual(variant.layers.last?.nativeMaskAsset, result)
            XCTAssertEqual(try savedLayer().nativeMaskAsset, result)
            XCTAssertEqual(try Data(contentsOf: maskURL), packBytes)
            layer = variant.layers.last
        }
    }

    func testGradientAcquisitionAndLumaAttachmentPreserveRawGeometryAndSeed() throws {
        let parameters = NativeMaskArchive.ProceduralParameters(kind: .linear,
            data: words([Float(1).bitPattern, 0, Float(64).bitPattern, Float(69).bitPattern, Float(0.37).bitPattern]), randomSeed: 7)
        let input = try NativeMaskArchive.proceduralMasks([.init(id: rootID, width: width, height: height,
            parameters: parameters, nameData: Data("gradient userdata".utf8))])
        try install(input)
        let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
        XCTAssertEqual(source.serialized(), try input.isolatingMask(rootID).serialized())
        XCTAssertTrue(try LayerNativeMaskEditor.addLuma(luma(), mode: .intersect, using: source, to: layer, in: variant))
        let result = try XCTUnwrap(layer.nativeMaskAsset)
        let child = try XCTUnwrap(result.archive.compositeMask(for: result.id)?.components.first)
        XCTAssertEqual(try child.archive.proceduralParameters(for: child.id), parameters)
        XCTAssertEqual(child.nameData, Data("gradient userdata".utf8))
        XCTAssertEqual(try savedLayer().nativeMaskAsset, result)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(variant.layers.last?.nativeProceduralParameters, parameters)
        XCTAssertEqual(try savedLayer().nativeProceduralParameters, parameters)
    }

    func testGenuineOriginalProceduralRootsCanReceiveLumaWithoutReencodingParameters() throws {
        let originalID = try XCTUnwrap(UUID(uuidString: NativeParametricDocumentFixture.id))
        for fixture in NativeParametricDocumentFixture.goldens {
            let original = try NativeMaskArchive(data: fixture.archive)
            try install(original.copyingMask(originalID, to: rootID))
            let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
            XCTAssertEqual(try source.raster(for: rootID).pixels, fixture.pixels)
            let parameters = try original.proceduralParameters(for: originalID)
            XCTAssertTrue(try LayerNativeMaskEditor.addLuma(luma(), mode: .intersect, using: source, to: layer, in: variant))
            let result = try XCTUnwrap(layer.nativeMaskAsset)
            let child = try XCTUnwrap(result.archive.compositeMask(for: result.id)?.components.first)
            XCTAssertEqual(try child.archive.proceduralParameters(for: child.id), parameters)
            XCTAssertEqual(try child.archive.raster(for: child.id).pixels, fixture.pixels)
            COUndoRedoManager.shared.undo(for: variant)
            XCTAssertEqual(try savedLayer().nativeProceduralParameters, parameters)
            layer = variant.layers.last
        }
    }

    func testEqualMaskUUIDOnAnotherVariantsRowDoesNotAuthorizeAcquisition() throws {
        try install(drawing())
        let imageID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchImageRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.writer().createVariant(uuid: "other", imagePK: imageID)
        try DataCoreManager.shared.execute(query: "INSERT INTO ZVARIANTLAYER (Z_ENT,ZVARIANT,ZINDEX,ZMASKUUID,ZENABLED,ZOPACITY) SELECT 23,Z_PK,0,'\(rootID.uuidString)',1,100 FROM ZVARIANT WHERE ZVARIANTUUID='other';")
        let reader = DataCoreManager.shared.reader()
        let otherID = try XCTUnwrap(try reader.fetchVariantRows().first { $0["ZVARIANTUUID"] as? String == "other" }?["Z_PK"] as? Int)
        let row = try XCTUnwrap(try reader.fetchVariantLayerRows().first {
            $0["ZVARIANT"] as? Int == otherID && $0["ZMASKUUID"] as? String == rootID.uuidString
        })
        layer.databaseRowID = Int64(try XCTUnwrap(row["Z_PK"] as? Int))
        let bytes = try Data(contentsOf: maskURL)
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    func testMissingRuntimeDescriptorDoesNotPromotePersistedCompositeToDrawing() throws {
        try install(drawing())
        let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
        XCTAssertTrue(try LayerNativeMaskEditor.addLuma(luma(), mode: .add, using: source, to: layer, in: variant))
        let bytes = try Data(contentsOf: maskURL)
        let pixels = try XCTUnwrap(layer.mask)
        layer.setMask(pixels, width: width, height: height)
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
    }

    func testDirtyPixelsOrGeometryAreNotReconstructedFromRenderCache() throws {
        try install(drawing())
        var pixels = try XCTUnwrap(layer.mask)
        pixels[0] = 1 - pixels[0]
        layer.setMask(pixels, width: width, height: height)
        let bytes = try Data(contentsOf: maskURL)
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        let parameters = NativeMaskArchive.ProceduralParameters(kind: .linear,
            data: words([0, 0, Float(64).bitPattern, Float(69).bitPattern, Float(0.37).bitPattern]), randomSeed: 7)
        try install(NativeMaskArchive.proceduralMasks([.init(id: rootID, width: width, height: height, parameters: parameters)]))
        layer.linearGradient?.start.x += 0.1
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    func testApplyRejectsSamePixelMetadataChangesSinceCapture() throws {
        try install(drawing())
        let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
        let changed = try NativeMaskArchive(data: Data(contentsOf: maskURL)).settingNameData(Data("new metadata".utf8), for: rootID)
        try changed.serialized().write(to: maskURL)
        let bytes = try Data(contentsOf: maskURL)
        XCTAssertThrowsError(try LayerNativeMaskEditor.addLuma(luma(), mode: .add, using: source, to: layer, in: variant))
        XCTAssertNil(layer.nativeMaskAsset)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    func testInitialAttachmentFailureRollsBackPrimitiveBindingAndDoesNotAddHistory() throws {
        try install(drawing())
        let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
        let pixels = layer.mask
        let bytes = try Data(contentsOf: maskURL)
        try DataCoreManager.shared.execute(query: "CREATE TRIGGER rejectInitial BEFORE UPDATE ON ZVARIANTLAYER BEGIN SELECT RAISE(ABORT,'reject attachment'); END;")
        XCTAssertFalse(try LayerNativeMaskEditor.addLuma(luma(), mode: .subtract, using: source, to: layer, in: variant))
        XCTAssertNil(variant.layers.last?.nativeMaskAsset)
        XCTAssertEqual(variant.layers.last?.maskUUID, rootID.uuidString)
        XCTAssertEqual(variant.layers.last?.mask, pixels)
        XCTAssertEqual(try savedLayer().maskUUID, rootID.uuidString)
        XCTAssertEqual(try Data(contentsOf: maskURL), bytes)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    func testInvalidBindingsMissingAssetsAndUnsupportedModesFailWithoutMutation() throws {
        try install(drawing())
        let source = try LayerNativeMaskEditor.source(for: layer, in: variant)
        let bytes = try Data(contentsOf: maskURL)
        for mode: NativeMaskCompositionParameters.Mode in [.erase, .maximum, .minimum] {
            XCTAssertThrowsError(try LayerNativeMaskEditor.addLuma(luma(), mode: mode, using: source, to: layer, in: variant))
        }
        let rowID = layer.databaseRowID
        layer.databaseRowID = -1
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
        layer.databaseRowID = rowID
        layer.maskUUID = unrelatedID.uuidString
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
        layer.maskUUID = rootID.uuidString
        variant.hasLoadedPersistedLayers = false
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
        variant.hasLoadedPersistedLayers = true
        try FileManager.default.removeItem(at: maskURL)
        XCTAssertThrowsError(try LayerNativeMaskEditor.source(for: layer, in: variant))
        try bytes.write(to: maskURL)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
    }

    private func drawing() throws -> NativeMaskArchive {
        let raster = NativeMaskArchive.Raster(width: width, height: height,
            pixels: (0..<(width * height)).map { UInt8(truncatingIfNeeded: $0 * 37 + $0 / width) })
        let source = try NativeMaskArchive.drawingMasks([
            .init(id: rootID, raster: raster, nameData: JSONSerialization.data(withJSONObject:
                ["SubmaskName": "source drawing", "SelectedSubmaskIndex": 7, "keep": true])),
            .init(id: unrelatedID, raster: .init(width: width, height: height, pixels: Array(raster.pixels.reversed())))
        ])
        var raw = try NativeMaskCompositionParameters(opacity: 0.375, mode: .subtract).data
        raw.replaceSubrange(1..<4, with: [0x12, 0x34, 0x56])
        raw.replaceSubrange(12..<16, with: [7, 0, 0, 0])
        return try source.settingCompositionParameters(NativeMaskCompositionParameters(data: raw), for: rootID)
    }

    private func luma() throws -> NativeMaskArchive.CachedLumaMask {
        let width = layer.maskWidth, height = layer.maskHeight
        return .init(id: UUID(), raster: .init(width: width, height: height,
            pixels: (0..<(width * height)).map { UInt8(truncatingIfNeeded: $0 * 11) }),
            parameters: try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255, radius: 17, sensitivity: 80))
    }

    private func install(_ archive: NativeMaskArchive) throws {
        try archive.serialized().write(to: maskURL)
        try DataCoreManager.shared.execute(query: "UPDATE ZVARIANTLAYER SET ZMASKUUID='\(rootID.uuidString)' WHERE Z_PK=\(layer.databaseRowID!);")
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        layer = try XCTUnwrap(variant.layers.first { $0.type != .background })
        variant.activeLayerIndex = 1
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil)
    }

    private func savedLayer() throws -> LayerBase {
        try XCTUnwrap(try images().first?.primaryVariant?.layers.first { $0.type != .background })
    }

    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
    }

    private func verifyOriginal(root: UUID, expected: NativeMaskArchive.Raster) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_COMPOSITE_REFERENCE"] else { return }
        let output = directory.appendingPathComponent("readback-\(UUID()).comask")
        let gray = output.appendingPathExtension("gray8")
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = [try XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"]), "load", maskURL.path, output.path, gray.path, root.uuidString]
        process.standardOutput = FileHandle.nullDevice; process.standardError = errors
        try process.run()
        let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
        XCTAssertEqual(Array(try Data(contentsOf: gray)), expected.pixels)
    }
}
