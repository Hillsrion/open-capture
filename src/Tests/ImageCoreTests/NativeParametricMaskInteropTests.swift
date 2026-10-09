import Foundation
import XCTest
@testable import ImageCore

final class NativeParametricMaskInteropTests: XCTestCase {
    private typealias Parameters = NativeMaskArchive.ProceduralParameters
    private let first = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let second = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    func testOriginalReadsEverySwiftAuthoredProceduralGolden() throws {
        try withOracle { oracle in
            for golden in NativeParametricMaskFixture.goldens {
                let original = try NativeMaskArchive(data: golden.archive)
                let parameters = try XCTUnwrap(original.proceduralParameters(for: first))
                let archive = try NativeMaskArchive.proceduralMasks([
                    .init(id: second, width: golden.width, height: golden.height, parameters: parameters)
                ])
                try oracle.check(archive, parameters: parameters, id: second, width: golden.width, height: golden.height,
                                 expected: golden.pixels)
            }
        }
    }

    func testOriginalReadsMixedRootsAndReplacementsWithoutLosingDrawingBlocks() throws {
        try withOracle { oracle in
            var archive = try NativeMaskArchive.drawingMasks([
                .init(id: first, raster: .init(width: 17, height: 13, pixels: (0..<(17 * 13)).map { UInt8($0 % 256) }))
            ])
            for golden in NativeParametricMaskFixture.goldens where golden.width == 17 && golden.height == 13 {
                let original = try NativeMaskArchive(data: golden.archive)
                let parameters = try XCTUnwrap(original.proceduralParameters(for: first))
                let source = archive.masks.contains(where: { $0.id == second }) ? second : first
                archive = try archive.settingProceduralMask(.init(id: second, width: 17, height: 13, parameters: parameters),
                                                           copyingMetadataFrom: source)
                try oracle.check(archive, parameters: parameters, id: second, width: 17, height: 13, expected: golden.pixels)
                XCTAssertEqual(try archive.raster(for: first).pixels, (0..<(17 * 13)).map { UInt8($0 % 256) })
            }
            let constant = Parameters(kind: .constant, data: words([Float(0.375).bitPattern]))
            archive = try archive.settingProceduralMask(.init(id: first, width: 17, height: 13, parameters: constant))
            try oracle.check(archive, parameters: constant, id: first, width: 17, height: 13,
                             expected: try constant.raster(width: 17, height: 13).pixels)
        }
    }

    func testOriginalVerifiesRawFlagsSeedsAndRejectsWrongParametersUUIDOrDimensions() throws {
        try withOracle { oracle in
            let golden = try XCTUnwrap(NativeParametricMaskFixture.goldens.first { $0.name == "radial-inverted" })
            for flag: UInt32 in [0, 2, .max] {
                for seed: UInt32 in [0, 1, .max] {
                    var bytes = golden.parameters
                    bytes.replaceSubrange(28..<32, with: words([flag]))
                    let parameters = Parameters(kind: .radial, data: bytes, randomSeed: seed)
                    let archive = try NativeMaskArchive.proceduralMasks([
                        .init(id: first, width: 17, height: 13, parameters: parameters)
                    ])
                    try oracle.check(archive, parameters: parameters, id: first, width: 17, height: 13,
                                     expected: try parameters.raster(width: 17, height: 13).pixels)
                }
            }
            let archive = try NativeMaskArchive(data: golden.archive)
            let parameters = try XCTUnwrap(archive.proceduralParameters(for: first))
            var wrong = parameters.data
            wrong.replaceSubrange(0..<4, with: words([Float(900).bitPattern]))
            try oracle.check(archive, parameters: .init(kind: .radial, data: wrong, randomSeed: parameters.randomSeed),
                             id: first, width: 17, height: 13, expected: nil)
            try oracle.check(archive, parameters: parameters, id: second, width: 17, height: 13, expected: nil)
            try oracle.check(archive, parameters: parameters, id: first, width: 18, height: 13, expected: nil)
        }
    }

    private func withOracle(_ body: (Oracle) throws -> Void) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_PARAMETRIC_MASK_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_PARAMETRIC_MASK_REFERENCE for original procedural writer interop")
        }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ParametricWriterInterop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(Oracle(executable: executable, library: library, root: root))
    }

    private struct Oracle {
        let executable: String
        let library: String
        let root: URL

        func check(_ archive: NativeMaskArchive, parameters: Parameters, id: UUID,
                   width: Int, height: Int, expected: [UInt8]?,
                   file: StaticString = #filePath, line: UInt = #line) throws {
            let name = UUID().uuidString
            let input = root.appendingPathComponent(name + ".comask")
            let params = root.appendingPathComponent(name + ".parameters")
            let output = root.appendingPathComponent(name + ".gray8")
            let bytes = archive.serialized()
            try bytes.write(to: input)
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: input.path)
            try parameters.data.write(to: params)
            let kind: String
            switch parameters.kind { case .constant: kind = "constant"; case .linear: kind = "linear"; case .radial: kind = "radial" }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, "check-" + kind, String(width), String(height), params.path, input.path, output.path,
                                 "seed=\(parameters.randomSeed)", "uuid=\(id.uuidString)"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run(); process.waitUntilExit()
            if let expected {
                XCTAssertEqual(process.terminationStatus, 0, file: file, line: line)
                if process.terminationStatus == 0 {
                    XCTAssertEqual(Array(try Data(contentsOf: output)), expected, file: file, line: line)
                }
            } else {
                XCTAssertNotEqual(process.terminationStatus, 0, "Oracle must reject mismatched expectations", file: file, line: line)
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), file: file, line: line)
            }
            XCTAssertEqual(try Data(contentsOf: input), bytes, "Original oracle must not modify input", file: file, line: line)
        }
    }

    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
    }
}
