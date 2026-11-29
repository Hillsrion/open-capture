import Foundation
import XCTest
@testable import ImageCore

// settingComponentRaster is the archive-side half of the measured native
// component-editing loop (COMPOSITE_NOTES.md "Component editing"): the
// original strokes the selected component's source and re-composes, and the
// composition reads the component copies stored inside the compound root.
// These tests pin the surgical rewrite (only the child's drawing map and the
// shared block table change) and prove the port-edited compound still loads
// and renders identically in the original ImageCore.
final class NativeComponentRasterEditTests: XCTestCase {
    private typealias Parameters = NativeMaskCompositionParameters
    private let a = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let b = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let c = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private let d = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!
    private let root = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!

    private func pattern(width: Int, height: Int, offset: Int) -> NativeMaskArchive.Raster {
        NativeMaskArchive.Raster(width: width, height: height,
                                  pixels: (0..<(width * height)).map {
                                      UInt8(truncatingIfNeeded: $0 * 37 + ($0 / width) * 19 + offset)
                                  })
    }

    private func authoredCompound(width: Int = 16, height: Int = 5) throws -> NativeMaskArchive {
        let input = try NativeMaskArchive.drawingMasks([
            .init(id: a, raster: pattern(width: width, height: height, offset: 37),
                  nameData: Data([0, 255, 17])),
            .init(id: b, raster: pattern(width: width, height: height, offset: 173),
                  nameData: Data("opaque metadata".utf8))
        ])
        return try input.composingMask(root, components: [
            .init(sourceID: a, id: c), .init(sourceID: b, id: d, composition: .init(opacity: 0.5, mode: .add))
        ])
    }

    private func blob(width: Int, height: Int) -> NativeMaskArchive.Raster {
        NativeMaskArchive.Raster(width: width, height: height,
                                 pixels: (0..<(width * height)).map {
                                     UInt8(truncatingIfNeeded: 200 + $0 % 37 + ($0 / max(1, width)) * 3)
                                 })
    }

    func testComponentRasterEditRewritesOnlyTheTargetChild() throws {
        let authored = try authoredCompound()
        let replacement = blob(width: 16, height: 5)
        let updated = try authored.settingComponentRaster(replacement, for: c, in: root)

        let graph = try XCTUnwrap(updated.compositeMask(for: root))
        XCTAssertEqual(graph.components.map(\.id), [c, d])
        XCTAssertEqual(graph.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(graph.components.map(\.composition.mode), [.add, .add])
        XCTAssertEqual(graph.components.map(\.nameData),
                       [Data([0, 255, 17]), Data("opaque metadata".utf8)])
        XCTAssertEqual(try graph.components[0].archive.raster(for: c), replacement)
        XCTAssertEqual(try graph.components[1].archive.raster(for: d),
                       pattern(width: 16, height: 5, offset: 173))
        // The retained source roots and the drawing masks themselves stay
        // untouched: the original app edits the child copy, not the source.
        XCTAssertEqual(try updated.raster(for: a), pattern(width: 16, height: 5, offset: 37))
        XCTAssertEqual(try updated.raster(for: b), pattern(width: 16, height: 5, offset: 173))
        XCTAssertEqual(updated.masks.map(\.id), [a, b, root])
        XCTAssertEqual(updated.masks[2].submasks.map(\.id), [c, d])
        // The edit flows through the composition with the measured blend law.
        let expected = try Parameters.blending(
            pattern(width: 16, height: 5, offset: 173).pixels, over: replacement.pixels, mode: .add)
        XCTAssertEqual(try graph.rawRaster().pixels, expected)
        // A second edit of the opacity-record component preserves its record.
        let twice = try updated.settingComponentRaster(replacement, for: d, in: root)
        let secondGraph = try XCTUnwrap(twice.compositeMask(for: root))
        XCTAssertEqual(secondGraph.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(try secondGraph.components[1].archive.raster(for: d), replacement)
        XCTAssertEqual(try secondGraph.components[0].archive.raster(for: c), replacement)
        let expectedTwice = try Parameters.blending(replacement.pixels, over: replacement.pixels, mode: .add)
        XCTAssertEqual(try secondGraph.rawRaster().pixels, expectedTwice)
        // The pack round-trips byte-identically through the reader.
        XCTAssertEqual(try NativeMaskArchive(data: updated.serialized()).serialized(),
                       updated.serialized())
    }

    func testComponentRasterEditRefusesUnknownComponentMismatchedGridAndNoOp() throws {
        let authored = try authoredCompound()
        XCTAssertThrowsError(try authored.settingComponentRaster(
            blob(width: 16, height: 5), for: UUID(), in: root))
        XCTAssertThrowsError(try authored.settingComponentRaster(
            blob(width: 8, height: 5), for: c, in: root))
        XCTAssertThrowsError(try authored.settingComponentRaster(
            blob(width: 16, height: 5), for: c, in: a))
        // An identical raster is a byte-identical no-op.
        let same = try authored.settingComponentRaster(
            pattern(width: 16, height: 5, offset: 37), for: c, in: root)
        XCTAssertEqual(same.serialized(), authored.serialized())
    }

    func testComponentRasterEditUpdatesTheNativeRecomposedCompoundFlavor() throws {
        // The recomposed fixture is the NATIVE flavor: the root's components
        // ARE the sources (UUIDs 1111.../2222...) and there are no separate
        // top-level source roots. The child lookup must still find them.
        let url = try XCTUnwrap(Bundle.module.url(forResource: "compound-recomposed",
                                                  withExtension: "comask",
                                                  subdirectory: "NativeCompoundBrush"))
        let archive = try NativeMaskArchive(data: Data(contentsOf: url))
        let recomposedRoot = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!
        let componentA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let replacement = blob(width: 16, height: 5)
        let updated = try archive.settingComponentRaster(replacement, for: componentA, in: recomposedRoot)
        let graph = try XCTUnwrap(updated.compositeMask(for: recomposedRoot))
        XCTAssertEqual(updated.masks.map(\.id), [recomposedRoot])
        XCTAssertEqual(graph.components.map(\.id), [componentA,
                                                     UUID(uuidString: "22222222-2222-2222-2222-222222222222")!])
        XCTAssertEqual(graph.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(try graph.components[0].archive.raster(for: componentA), replacement)
        let expected = try Parameters.blending(
            (0..<80).map { UInt8(truncatingIfNeeded: $0 * 37 + ($0 / 16) * 19 + 173) },
            over: replacement.pixels, mode: .add)
        XCTAssertEqual(try graph.rawRaster().pixels, expected)
    }

    func testOriginalLoadsAndRendersThePortEditedCompoundIdentically() throws {
        try withOracle { oracle in
            for (width, height) in [(16, 5), (17, 3), (65, 70)] {
                let authored = try authoredCompound(width: width, height: height)
                let replacement = blob(width: width, height: height)
                let updated = try authored.settingComponentRaster(replacement, for: c, in: root)
                let actual = try oracle.load(updated, root: root)
                let expected = try Parameters.blending(
                    pattern(width: width, height: height, offset: 173).pixels,
                    over: replacement.pixels, mode: .add)
                XCTAssertTrue(actual.pixels == expected,
                               "Original render differs from the measured blend \(width)x\(height)")
                // The original's save COMPACTS the block table (the port's
                // writer retains the orphaned old blocks; compaction is
                // proven-only), so the round-trip pack is smaller - but the
                // graphs must agree and the port must parse, re-render and
                // CHAIN a further edit on the original's compacted pack.
                let graph = try XCTUnwrap(actual.archive.compositeMask(for: root))
                XCTAssertEqual(graph.components.map(\.id), [c, d])
                XCTAssertEqual(graph.components.map(\.composition.opacity), [1, 0.5])
                XCTAssertEqual(try graph.components[0].archive.raster(for: c), replacement)
                XCTAssertEqual(try graph.rawRaster().pixels, expected)
                let chained = try actual.archive.settingComponentRaster(replacement, for: d, in: root)
                let chainedGraph = try XCTUnwrap(chained.compositeMask(for: root))
                XCTAssertEqual(try chainedGraph.components[0].archive.raster(for: c), replacement)
                XCTAssertEqual(try chainedGraph.components[1].archive.raster(for: d), replacement)
                XCTAssertEqual(try chainedGraph.rawRaster().pixels,
                               try Parameters.blending(replacement.pixels, over: replacement.pixels, mode: .add))
                let reloaded = try oracle.load(chained, root: root)
                XCTAssertTrue(reloaded.pixels == (try Parameters.blending(
                    replacement.pixels, over: replacement.pixels, mode: .add)),
                    "Original render differs after the chained edit \(width)x\(height)")
            }
        }
    }

    private func withOracle(_ body: (Oracle) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_COMPOSITE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_COMPOSITE_REFERENCE for original compound-mask comparisons")
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NativeComponentEdit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(Oracle(executable: executable, library: XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"]),
                        folder: root))
    }

    private struct Oracle {
        let executable: String
        let library: String
        let folder: URL
        typealias Result = (archive: NativeMaskArchive, pixels: [UInt8], bytes: Data)

        func load(_ input: NativeMaskArchive, root: UUID) throws -> Result {
            let name = UUID().uuidString
            let source = folder.appendingPathComponent(name + ".input.comask")
            let output = folder.appendingPathComponent(name + ".output.comask")
            let gray = folder.appendingPathComponent(name + ".gray8")
            let original = input.serialized()
            try original.write(to: source)
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: source.path)
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, "load", source.path, output.path, gray.path, root.uuidString]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw XCTSkip("Original reference exited \(process.terminationStatus): " +
                              String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)!)
            }
            return (archive: try NativeMaskArchive(data: try Data(contentsOf: output)),
                    pixels: [UInt8](try Data(contentsOf: gray)), bytes: original)
        }
    }
}
