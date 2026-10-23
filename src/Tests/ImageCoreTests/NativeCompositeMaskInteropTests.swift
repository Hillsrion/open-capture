import Foundation
import XCTest
@testable import ImageCore

final class NativeCompositeMaskInteropTests: XCTestCase {
    private typealias Parameters = NativeMaskCompositionParameters
    private let a = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let b = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let root = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let c = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private let d = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!

    func testOriginalAll65536Gray8PairsInEveryCompositionMode() throws {
        try withOracle { oracle in
            let base = (0..<65536).map { UInt8($0 >> 8) }
            let source = (0..<65536).map { UInt8($0 & 255) }
            let input = try NativeMaskArchive.drawingMasks([
                .init(id: a, raster: .init(width: 256, height: 256, pixels: base)),
                .init(id: b, raster: .init(width: 256, height: 256, pixels: source))
            ])
            for mode in Parameters.Mode.allCases {
                let parameters = try record(mode: mode, opacity: 0.375)
                let actual = try oracle.build(input, root: root, components: [(a, Parameters()), (b, parameters)])
                let expected = try Parameters.blending(source, over: base, mode: mode)
                XCTAssertTrue(actual.pixels == expected, "Original blend differs for mode \(mode)")
                let graph = try XCTUnwrap(actual.archive.compositeMask(for: root))
                XCTAssertEqual(graph.components.map(\.id), [a, b])
                XCTAssertEqual(graph.components[1].composition, parameters)
                XCTAssertTrue(try graph.rawRaster().pixels == actual.pixels)
                XCTAssertEqual(actual.archive.serialized(), actual.bytes)
            }
        }
    }

    func testOriginalReloadsAuthoredCompoundAndPreservesEveryRetainedRoot() throws {
        try withOracle { oracle in
            for (width, height) in [(1, 1), (15, 3), (16, 5), (17, 7), (65, 70), (513, 514)] {
                let first = pattern(width: width, height: height, offset: 37)
                let second = pattern(width: width, height: height, offset: 173)
                let input = try NativeMaskArchive.drawingMasks([
                    .init(id: a, raster: first, nameData: Data([0, 255, 17])),
                    .init(id: b, raster: second, nameData: Data("opaque metadata".utf8))
                ])
                let bytes = input.serialized()
                for mode in Parameters.Mode.allCases {
                    let parameters = try record(mode: mode, opacity: 0.5)
                    let authored = try input.composingMask(root, components: [
                        .init(sourceID: a, id: c), .init(sourceID: b, id: d, composition: parameters)
                    ])
                    let actual = try oracle.load(authored, root: root)
                    let expected = try Parameters.blending(second.pixels, over: first.pixels, mode: mode)
                    XCTAssertTrue(actual.pixels == expected, "Authored native reload differs \(width)x\(height) \(mode)")
                    let graph = try XCTUnwrap(actual.archive.compositeMask(for: root))
                    XCTAssertEqual(graph.components.map(\.id), [c, d])
                    XCTAssertEqual(graph.components[1].composition, parameters)
                    XCTAssertEqual(graph.components.map(\.nameData), [Data([0, 255, 17]), Data("opaque metadata".utf8)])
                    XCTAssertTrue(try graph.rawRaster().pixels == actual.pixels)
                    XCTAssertEqual(try authored.raster(for: a), first)
                    XCTAssertEqual(try authored.raster(for: b), second)
                    // Select retained roots from the SAME authored pack in the
                    // original engine too, rather than only checking Swift views.
                    for (id, expectedRaster, expectedName) in [(a, first, Data([0, 255, 17])),
                                                               (b, second, Data("opaque metadata".utf8))] {
                        let retained = try oracle.load(authored, root: id)
                        XCTAssertTrue(retained.pixels == expectedRaster.pixels)
                        XCTAssertEqual(try retained.archive.nameData(for: id), expectedName)
                    }
                    XCTAssertEqual(input.serialized(), bytes)
                }
            }
        }
    }

    func testOriginalEnabledOrderAndIgnoredRawOpacityMatchInsteadOfAssumedAlpha() throws {
        try withOracle { oracle in
            let first = NativeMaskArchive.Raster(width: 17, height: 3, pixels: Array(repeating: 255, count: 51))
            let second = pattern(width: 17, height: 3, offset: 97)
            let input = try NativeMaskArchive.drawingMasks([.init(id: a, raster: first), .init(id: b, raster: second)])
            for opacity: Float in [-1, 0, 0.125, 0.5, 1, 2] {
                for mode in Parameters.Mode.allCases {
                    let firstDisabled = try oracle.build(input, root: root, components: [
                        (a, Parameters(enabled: false)), (b, Parameters(opacity: opacity, mode: mode))
                    ])
                    XCTAssertTrue(firstDisabled.pixels == second.pixels, "First enabled mode must be ignored")
                    let secondDisabled = try oracle.build(input, root: root, components: [
                        (a, Parameters(opacity: opacity)), (b, Parameters(enabled: false, mode: mode))
                    ])
                    XCTAssertTrue(secondDisabled.pixels == first.pixels, "Raw coverage must not invent opacity multiplication")
                }
            }
            let disabled = try oracle.build(input, root: root,
                components: [(a, Parameters(enabled: false)), (b, Parameters(enabled: false))])
            XCTAssertTrue(disabled.pixels.allSatisfy { $0 == 0 })
            let singleton = try oracle.build(input, root: root, components: [(b, Parameters(mode: .subtract))])
            XCTAssertTrue(singleton.pixels == second.pixels)
        }
    }

    func testOriginalReloadsComputedLumaWithConstantAndDrawingAndCopiedReplacement() throws {
        try withOracle { oracle in
            let width = 65, height = 70
            let constant = NativeMaskArchive.ProceduralParameters(kind: .constant, data: words([Float(0.625).bitPattern]))
            let initial = try NativeMaskArchive.proceduralMasks([.init(id: a, width: width, height: height, parameters: constant)])
            let drawing = pattern(width: width, height: height, offset: 77)
            let source = try initial.settingDrawingMask(.init(id: b, raster: drawing, nameData: Data([0, 255])))
            let parameters = try NativeLumaRangeParameters(start: 55, end: 190, falloffStart: 0, falloffEnd: 255,
                                                          radius: 3, sensitivity: 80, inverted: true)
            let guide = (0..<(width * height * 3)).map { UInt16(truncatingIfNeeded: $0 * 19997 + 123) }
            let luma = try NativeLumaRangeMask.computedMask(guideRGB16: guide, width: width, height: height, parameters: parameters)
            let lumaID = UUID(), first = UUID(), second = UUID(), third = UUID()
            let input = try source.addingCachedLumaMask(.init(id: lumaID, raster: luma, parameters: parameters, nameData: Data([17, 255, 1])))
            let composition = try record(mode: .intersect, opacity: 0.375)
            let graph = try input.composingMask(root, components: [
                .init(sourceID: a, id: first), .init(sourceID: b, id: second, composition: Parameters(mode: .add)),
                .init(sourceID: lumaID, id: third, composition: composition)
            ])
            let actual = try oracle.load(graph, root: root)
            let model = try XCTUnwrap(actual.archive.compositeMask(for: root))
            XCTAssertTrue(try model.rawRaster().pixels == actual.pixels)
            XCTAssertEqual(try model.components[0].archive.proceduralParameters(for: first), constant)
            XCTAssertEqual(try model.components[1].archive.raster(for: second), drawing)
            XCTAssertEqual(try model.components[2].archive.cachedLumaMask(for: third)?.parameters, parameters)
            XCTAssertEqual(model.components[2].composition, composition)
            let copyID = UUID()
            let copied = try graph.copyingMask(root, to: copyID)
            let reloaded = try oracle.load(copied, root: copyID)
            XCTAssertTrue(reloaded.pixels == actual.pixels)
            let copy = try XCTUnwrap(reloaded.archive.compositeMask(for: copyID))
            XCTAssertEqual(copy.components.map(\.composition), model.components.map(\.composition))
            XCTAssertTrue(Set(copy.components.map(\.id)).isDisjoint(with: model.components.map(\.id)))
            XCTAssertTrue(try graph.compositeMask(for: root)?.rawRaster().pixels == actual.pixels)
        }
    }

    func testOriginalGradientCompoundsMatchTheirEffectivePostLoadSeeds() throws {
        try withOracle { oracle in
            for fixture in NativeParametricMaskFixture.goldens where fixture.type == "linear" || fixture.type == "radial" {
                let original = try NativeMaskArchive(data: fixture.archive)
                let parameters = try XCTUnwrap(original.proceduralParameters(for: a))
                let source = try original.settingDrawingMask(.init(id: b,
                    raster: pattern(width: fixture.width, height: fixture.height, offset: 97)))
                for mode in Parameters.Mode.allCases {
                    let composition = try record(mode: mode, opacity: 0.375)
                    let authored = try source.composingMask(root, components: [
                        .init(sourceID: a, id: c), .init(sourceID: b, id: d, composition: composition)
                    ])
                    for actual in [try oracle.load(authored, root: root),
                                   try oracle.build(source, root: root, components: [(a, Parameters()), (b, composition)])] {
                        let graph = try XCTUnwrap(actual.archive.compositeMask(for: root))
                        let child = try XCTUnwrap(graph.components.first)
                        let loadedParameters = try XCTUnwrap(child.archive.proceduralParameters(for: child.id))
                        XCTAssertEqual(loadedParameters.kind, parameters.kind)
                        XCTAssertEqual(loadedParameters.data, parameters.data)
                        // Native load reseeds gradients from transient cache IDs.
                        // Compare against the state the oracle actually saved,
                        // never against an invented deterministic load seed.
                        XCTAssertTrue(try graph.rawRaster().pixels == actual.pixels, "\(fixture.name) \(mode)")
                        XCTAssertEqual(graph.components[1].composition, composition)
                    }
                    let authoredChild = try XCTUnwrap(authored.compositeMask(for: root)?.components.first)
                    XCTAssertEqual(try authoredChild.archive.proceduralParameters(for: c), parameters)
                }
                XCTAssertEqual(original.serialized(), fixture.archive)
            }
        }
    }

    private func record(mode: Parameters.Mode, opacity: Float) throws -> Parameters {
        var bytes = try Parameters(opacity: opacity, mode: mode).data
        bytes.replaceSubrange(1..<4, with: [0x12, 0x34, 0x56])
        bytes.replaceSubrange(12..<16, with: [7, 0, 0, 0])
        return try Parameters(data: bytes)
    }

    private func pattern(width: Int, height: Int, offset: Int) -> NativeMaskArchive.Raster {
        .init(width: width, height: height,
              pixels: (0..<(width * height)).map { UInt8(truncatingIfNeeded: $0 * 37 + ($0 / width) * 19 + offset) })
    }

    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } })
    }

    private func withOracle(_ body: (Oracle) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_COMPOSITE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_COMPOSITE_REFERENCE for original compound-mask comparisons")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeComposite-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(Oracle(executable: executable, library: XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"]), folder: root))
    }

    private struct Oracle {
        let executable: String
        let library: String
        let folder: URL
        typealias Result = (archive: NativeMaskArchive, pixels: [UInt8], bytes: Data)

        func build(_ input: NativeMaskArchive, root: UUID, components: [(UUID, Parameters)]) throws -> Result {
            var extra: [String] = []
            for (id, parameters) in components {
                let path = folder.appendingPathComponent(UUID().uuidString + ".comp16")
                try parameters.data.write(to: path)
                try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: path.path)
                extra.append(contentsOf: [id.uuidString, path.path])
            }
            return try run("build", input: input, root: root, extra: extra)
        }

        func load(_ input: NativeMaskArchive, root: UUID) throws -> Result {
            try run("load", input: input, root: root, extra: [])
        }

        private func run(_ operation: String, input: NativeMaskArchive, root: UUID, extra: [String]) throws -> Result {
            let name = UUID().uuidString
            let source = folder.appendingPathComponent(name + ".input.comask")
            let output = folder.appendingPathComponent(name + ".output.comask")
            let gray = folder.appendingPathComponent(name + ".gray8")
            let original = input.serialized()
            try original.write(to: source)
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: source.path)
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, operation, source.path, output.path, gray.path, root.uuidString] + extra
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
            XCTAssertEqual(try Data(contentsOf: source), original)
            let data = try Data(contentsOf: output)
            let archive = try NativeMaskArchive(data: data)
            let pixels = Array(try Data(contentsOf: gray))
            if let graph = try archive.compositeMask(for: root) {
                XCTAssertEqual(pixels.count, graph.width * graph.height)
            } else if let luma = try archive.cachedLumaMask(for: root) {
                XCTAssertEqual(pixels.count, luma.raster.width * luma.raster.height)
            } else {
                let raster = try archive.raster(for: root)
                XCTAssertEqual(pixels.count, raster.width * raster.height)
            }
            return (archive, pixels, data)
        }
    }
}
