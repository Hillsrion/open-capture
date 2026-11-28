import Foundation
import XCTest
@testable import ImageCore

/// Calls actual LocalAdjustmentMask wrappers, including their JSON setter passes.
final class NativeMaskMetadataInteropTests: XCTestCase {
    private let id = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!

    func testOriginalRemovalMatchesPolicyForRecognizedGeneratorsAndUnrelatedJSON() throws {
        try withOracle { oracle in
            for generator in ["AISubject", "AIBackground", "AISkin"] {
                for skin: Any in [NSNull(), ["mode": 3], [1, 2], "custom"] {
                    let source = try JSONSerialization.data(withJSONObject: [
                        "MaskGenerator": generator, "SkinOptions": skin, "Keep": "h\u{00e9}llo / path",
                        "Nested": ["MaskGenerator": "AISubject", "SkinOptions": true], "Number": 1.25
                    ], options: .sortedKeys)
                    let expected = try NativeMaskMetadata.removingAI(from: source)
                    let actual = try oracle.run("remove", input: drawing(name: source)).metadata
                    XCTAssertEqual(try dictionary(actual), try dictionary(expected))
                    XCTAssertNil(try dictionary(actual)["MaskGenerator"])
                    XCTAssertNil(try dictionary(actual)["SkinOptions"])
                    XCTAssertTrue(actual.contains(10), "Native setter uses prettyPrinted, not compact JSON")
                }
            }
            let source = Data(#"{"MaskGenerator":"AISkin","SkinOptions":null}"#.utf8)
            let actual = try oracle.run("remove", input: drawing(name: source)).metadata
            XCTAssertEqual(try dictionary(actual), NSDictionary())
            XCTAssertFalse(actual.isEmpty)
        }
    }

    func testOriginalPreservesUnrecognizedMalformedAndOpaqueDataByteForByte() throws {
        try withOracle { oracle in
            let inputs = [Data(), Data([0, 255, 9]), Data("not JSON".utf8), Data("[]".utf8), Data("null".utf8),
                Data(#"{ "MaskGenerator": "AISelect", "SkinOptions": {"Keep":true} }"#.utf8),
                Data(#"{"MaskGenerator":"Other","SkinOptions":1}"#.utf8),
                Data(#"{"MaskGenerator":null,"SkinOptions":1}"#.utf8),
                Data(#"{"MaskGenerator":3,"SkinOptions":1}"#.utf8),
                Data(#"{"Keep":"MaskGenerator AISubject","SkinOptions":1}"#.utf8)]
            for source in inputs {
                let actual = try oracle.run("remove", input: drawing(name: source)).metadata
                XCTAssertEqual(actual, source)
                XCTAssertEqual(try NativeMaskMetadata.removingAI(from: source), source)
            }
        }
    }

    func testOnlyClearAndRasterizeWrappersCleanAIWhileInvertAndFillKeepMetadata() throws {
        try withOracle { oracle in
            for generator in ["AISubject", "AIBackground", "AISkin", "AISelect"] {
                let source = Data("{\"MaskGenerator\":\"\(generator)\",\"SkinOptions\":{},\"Keep\":true}".utf8)
                for operation in ["clear", "rasterize", "invert", "fill"] {
                    let actual = try oracle.run(operation, input: drawing(name: source)).metadata
                    if operation == "clear" || operation == "rasterize" {
                        if generator == "AISelect" { XCTAssertEqual(actual, source) }
                        else { XCTAssertEqual(try dictionary(actual), try dictionary(NativeMaskMetadata.removingAI(from: source))) }
                    } else { XCTAssertEqual(actual, source) }
                }
            }
        }
    }

    func testOriginalMetadataOnlyCopyPreservesAllocatedZeroBlocks() throws {
        try withOracle { oracle in
            let fixture = Data(base64Encoded: "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8YAQAAAEAAAABAAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAMJAAD+C/5CY/5DVgNCbGsAIgD/A0hkcgAi/xABAAAAAAAAAAAAAAAAAAAA/hn//wNJZHgAIv8CQgD+CwNkYXQAAEFCAQB/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39+/kFL/kF+/kZN")!
            let source = try NativeMaskArchive(data: fixture).settingNameData(Data(#"{"MaskGenerator":"AISubject","Keep":3}"#.utf8), for: id)
            let expected = try source.drawingAllocation(for: id)
            for operation in ["remove", "rasterize"] {
                let actual = try oracle.run(operation, input: source)
                let outputID = try XCTUnwrap(actual.archive.masks.first?.id)
                XCTAssertEqual(try actual.archive.drawingAllocation(for: outputID), expected)
                XCTAssertEqual(try actual.archive.raster(for: outputID).pixels, Array(repeating: 0, count: 4096))
                XCTAssertEqual(try dictionary(actual.metadata), ["Keep": 3] as NSDictionary)
            }
        }
    }

    func testOriginalUnserializableNumbersRejectBeforeAnyOutputIncludingIntermediateSkinOptions() throws {
        try withOracle { oracle in
            for key in ["Keep", "SkinOptions"] {
                let data = Data("{\"MaskGenerator\":\"AISubject\",\"\(key)\":-1e400}".utf8)
                let object = try JSONSerialization.jsonObject(with: data)
                XCTAssertFalse(JSONSerialization.isValidJSONObject(object), "The native negative-infinity failure fixture must actually be exercised")
                XCTAssertThrowsError(try NativeMaskMetadata.removingAI(from: data))
                for operation in ["remove", "clear", "rasterize"] {
                    _ = try oracle.run(operation, input: drawing(name: data), expectedFailure: true)
                }
            }
        }
    }

    func testOriginalSelectsCleanMetadataCopyWithoutTouchingRetainedSourceRoot() throws {
        try withOracle { oracle in
            let name = Data(#"{"MaskGenerator":"AISubject","SkinOptions":{},"Keep":13}"#.utf8)
            let source = try drawing(name: name)
            let newID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
            let cleaned = try NativeMaskMetadata.removingAI(from: name)
            let copied = try source.copyingMask(id, to: newID, nameData: cleaned)
            let actual = try oracle.run("remove", input: copied, selecting: newID)
            XCTAssertEqual(actual.metadata, cleaned)
            XCTAssertEqual(actual.archive.masks.map(\.id), [newID])
            XCTAssertEqual(try copied.nameData(for: id), name)
            XCTAssertEqual(try copied.nameData(for: newID), cleaned)
        }
    }

    func testOriginalReloadsAuthoredAndDeletedRepairZonesWithoutLosingWeights() throws {
        try withOracle { oracle in
            let base = try NativeHealArchiveTests.read("stroke-heal-base")
            let id = try XCTUnwrap(base.masks.first?.id)
            let appended = try base.paintingExplicitRepairStroke(for: id, samples: [
                .init(x: 184, y: 156, time: 0, size: 22, hardness: 25, opacity: 100, flow: 100)
            ], seed: 8, edit: .append(source: .init(x: 250, y: 46), destination: .init(x: 184, y: 156)))
            let triple = try NativeHealArchiveTests.read("delete-heal-triple-base")
            let deleted = try triple.editingCoverArrows(for: NativeHealArchiveTests.multiple, .delete(index: 0))
            let overwritten = try NativeHealArchiveTests.read("stroke-heal-overwritten")
            let overwrittenID = try XCTUnwrap(overwritten.masks.first?.id)
            let empty = try overwritten.editingCoverArrows(for: overwrittenID, .delete(index: 2))
            let clone = try NativeZonedCloneArchiveTests.read("clone-fresh")
            let cloneID = try XCTUnwrap(clone.masks.first?.id)
            let painted = try clone.paintingExplicitRepairStroke(for: cloneID, samples: [
                .init(x: 160, y: 144, time: 0, size: 22, hardness: 25, opacity: 100, flow: 100)
            ], seed: 34, edit: .append(source: .init(x: 32, y: 112), destination: .init(x: 160, y: 144)))
            for input in [appended, deleted, empty, painted] {
                let root = try XCTUnwrap(input.masks.first?.id)
                let owned = try NativeMaskAsset(archive: input, id: root)
                // No AI metadata is present: this command uses the real
                // loader and serializer without requesting any drawing edit.
                let output = try oracle.run("remove", input: owned.archive).archive
                XCTAssertEqual(try output.coverMetadata(for: root), owned.coverMetadata)
                XCTAssertTrue(try output.coveredDrawingRaster(for: root) == owned.raster)
                let before = try XCTUnwrap(owned.archive.storedRepairZoneMap(for: root))
                let after = try XCTUnwrap(output.storedRepairZoneMap(for: root))
                XCTAssertEqual(after.boxes, before.boxes)
                XCTAssertTrue(after.tiles == before.tiles)
            }
        }
    }

    private func drawing(name: Data) throws -> NativeMaskArchive {
        try NativeMaskArchive.drawingMasks([.init(id: id, raster: .init(width: 8, height: 8, pixels: Array(repeating: 0, count: 64)), nameData: name)])
    }

    private func dictionary(_ data: Data) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    private func withOracle(_ body: (Oracle) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_MASK_METADATA_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_MASK_METADATA_REFERENCE for original ImageProcessing wrapper comparisons")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MaskMetadataInterop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(Oracle(executable: executable, core: XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"]),
                        processing: XCTUnwrap(env["CAPTURE_NATIVE_IMAGEPROCESSING"]), root: root))
    }

    private struct Oracle {
        let executable: String, core: String, processing: String
        let root: URL

        func run(_ operation: String, input: NativeMaskArchive, expectedFailure: Bool = false,
                 selecting id: UUID? = nil) throws -> (archive: NativeMaskArchive, metadata: Data) {
            let name = UUID().uuidString
            let source = root.appendingPathComponent(name + ".source.comask"), output = root.appendingPathComponent(name + ".result.comask")
            let metadata = root.appendingPathComponent(name + ".metadata")
            let bytes = input.serialized()
            try bytes.write(to: source)
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: source.path)
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [core, processing, operation, source.path, output.path, metadata.path]
            if let id { process.arguments?.append("uuid=\(id.uuidString)") }
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(try Data(contentsOf: source), bytes)
            if expectedFailure {
                XCTAssertNotEqual(process.terminationStatus, 0)
                XCTAssertTrue(String(decoding: diagnostics, as: UTF8.self).contains("Original wrapper exception"))
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertFalse(FileManager.default.fileExists(atPath: metadata.path))
                return (input, Data())
            }
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
            let archive = try NativeMaskArchive(data: Data(contentsOf: output))
            let data = try Data(contentsOf: metadata)
            XCTAssertEqual(try archive.nameData(for: XCTUnwrap(archive.masks.first?.id)), data)
            return (archive, data)
        }
    }
}
