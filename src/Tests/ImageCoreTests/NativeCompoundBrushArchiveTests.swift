import Foundation
import XCTest
@testable import ImageCore

// The native component-editing semantics, measured with the geometry oracle's
// compound-brush modes against the original ImageCore (the probes and their
// outcome are documented in Tools/NativeMaskReference/COMPOSITE_NOTES.md):
//
// 1. IC_MaskBeginPath on a loaded compound ROOT succeeds; the stroke paints
//    the raw dab into the FIRST materialized drawing handle (loader chain
//    order), never into a graph-resolved component. The reversed-components
//    fixture pins that the component list order does not redirect the stroke.
// 2. The compound's composition reads the frozen component copies stored
//    inside the root; the stroked source buffer is invisible to the render.
// 3. The app-level edit loop is: stroke the selected component's SOURCE mask,
//    then re-compose (IC_MaskCompositionSet per source + IC_MaskCompositeBuild).
//    Only the recomposed root's component copies - and its render - include
//    the stroke. The recomposed children retain their source UUIDs.
final class NativeCompoundBrushArchiveTests: XCTestCase {
    private static let a = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private static let b = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private static let c = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    private static let d = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
    private static let root = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!
    private static let reversedRoot = UUID(uuidString: "66666666-6666-6666-6666-666666666666")!
    private static let recomposed = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!

    private static let width = 16, height = 5
    private static let gradientA: [UInt8] =
        (0..<(width * height)).map { UInt8(truncatingIfNeeded: $0 * 37 + ($0 / 16) * 19 + 37) }
    private static let gradientB: [UInt8] =
        (0..<(width * height)).map { UInt8(truncatingIfNeeded: $0 * 37 + ($0 / 16) * 19 + 173) }

    private static func archive(_ name: String) throws -> NativeMaskArchive {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "comask",
                                                  subdirectory: "NativeCompoundBrush"))
        return try NativeMaskArchive(data: Data(contentsOf: url))
    }

    private static func gray8(_ name: String) throws -> [UInt8] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "gray8",
                                                  subdirectory: "NativeCompoundBrush"))
        return [UInt8](try Data(contentsOf: url))
    }

    private func assertPristine(_ component: NativeMaskArchive.CompositeMask.Component,
                               pixels: [UInt8], file: StaticString = #filePath,
                               line: UInt = #line) throws {
        let raster = try component.archive.raster(for: component.id)
        XCTAssertEqual(raster.width, Self.width, file: file, line: line)
        XCTAssertEqual(raster.height, Self.height, file: file, line: line)
        XCTAssertEqual(raster.pixels, pixels, file: file, line: line)
    }

    func testAuthoredCompoundBaselineStructure() throws {
        let authored = try Self.archive("compound-authored")
        XCTAssertEqual(authored.masks.map(\.id), [Self.a, Self.b, Self.root])
        XCTAssertEqual(try authored.raster(for: Self.a).pixels, Self.gradientA)
        XCTAssertEqual(try authored.raster(for: Self.b).pixels, Self.gradientB)
        let composite = try XCTUnwrap(authored.compositeMask(for: Self.root))
        XCTAssertEqual(composite.components.map(\.id), [Self.c, Self.d])
        XCTAssertEqual(composite.components.map(\.composition.enabled), [true, true])
        XCTAssertEqual(composite.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(composite.components.map(\.composition.mode), [.add, .add])
        try assertPristine(composite.components[0], pixels: Self.gradientA)
        try assertPristine(composite.components[1], pixels: Self.gradientB)
        XCTAssertEqual(try composite.rawRaster().pixels, try Self.gray8("compound-root-render"))
    }

    func testRootStrokePaintsTheFirstDrawingHandleNotTheComponentGraph() throws {
        let brushed = try Self.archive("compound-brushed")
        XCTAssertEqual(brushed.masks.map(\.id), [Self.a, Self.b, Self.root])
        // The dab landed in the FIRST materialized drawing mask.
        let painted = try brushed.raster(for: Self.a)
        XCTAssertNotEqual(painted.pixels, Self.gradientA)
        XCTAssertEqual(try brushed.raster(for: Self.b).pixels, Self.gradientB)
        // The root's component copies stay frozen.
        let composite = try XCTUnwrap(brushed.compositeMask(for: Self.root))
        XCTAssertEqual(composite.components.map(\.id), [Self.c, Self.d])
        try assertPristine(composite.components[0], pixels: Self.gradientA)
        try assertPristine(composite.components[1], pixels: Self.gradientB)
        // The composition is blind to the stroke: the render keeps the
        // authored compound's exact bytes.
        XCTAssertEqual(try composite.rawRaster().pixels, try Self.gray8("compound-root-render"))
        let authoredComposite = try XCTUnwrap(try Self.archive("compound-authored")
            .compositeMask(for: Self.root))
        XCTAssertEqual(try composite.rawRaster().pixels, try authoredComposite.rawRaster().pixels)
    }

    func testReversedComponentOrderDoesNotRedirectTheRootStroke() throws {
        let reversed = try Self.archive("compound-brushed-reversed")
        XCTAssertEqual(reversed.masks.map(\.id), [Self.a, Self.b, Self.reversedRoot])
        // Component order is [d (source b), c (source a)], yet the stroke still
        // painted the first drawing handle a; b stays pristine.
        let composite = try XCTUnwrap(reversed.compositeMask(for: Self.reversedRoot))
        XCTAssertEqual(composite.components.map(\.id), [Self.d, Self.c])
        XCTAssertEqual(composite.components.map(\.composition.opacity), [0.5, 1])
        try assertPristine(composite.components[0], pixels: Self.gradientB)
        try assertPristine(composite.components[1], pixels: Self.gradientA)
        XCTAssertNotEqual(try reversed.raster(for: Self.a).pixels, Self.gradientA)
        XCTAssertEqual(try reversed.raster(for: Self.b).pixels, Self.gradientB)
        XCTAssertEqual(try composite.rawRaster().pixels, try Self.gray8("compound-root-render"))
    }

    func testRecomposedRootComponentsAreTheEditedSources() throws {
        let recomposed = try Self.archive("compound-recomposed")
        XCTAssertEqual(recomposed.masks.map(\.id), [Self.recomposed])
        let composite = try XCTUnwrap(recomposed.compositeMask(for: Self.recomposed))
        // IC_MaskCompositionSet children retain their source UUIDs: the
        // recomposed components ARE the source masks, first one stroked.
        XCTAssertEqual(composite.components.map(\.id), [Self.a, Self.b])
        XCTAssertEqual(composite.components.map(\.composition.enabled), [true, true])
        XCTAssertEqual(composite.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(composite.components.map(\.composition.mode), [.add, .add])
        let edited = try composite.components[0].archive.raster(for: Self.a)
        XCTAssertEqual(edited.width, Self.width)
        XCTAssertEqual(edited.height, Self.height)
        XCTAssertNotEqual(edited.pixels, Self.gradientA)
        try assertPristine(composite.components[1], pixels: Self.gradientB)
        // The dab now flows through the composition.
        XCTAssertEqual(try composite.rawRaster().pixels,
                       try Self.gray8("compound-recomposed-render"))
        XCTAssertNotEqual(try composite.rawRaster().pixels, try Self.gray8("compound-root-render"))
    }

    func testRecomposeChainKeepsTheFrozenOldRootAndTheEditedSource() throws {
        let chain = try Self.archive("compound-recompose-chain")
        XCTAssertEqual(chain.masks.map(\.id), [Self.a, Self.b, Self.root])
        XCTAssertNotEqual(try chain.raster(for: Self.a).pixels, Self.gradientA)
        XCTAssertEqual(try chain.raster(for: Self.b).pixels, Self.gradientB)
        let composite = try XCTUnwrap(chain.compositeMask(for: Self.root))
        XCTAssertEqual(composite.components.map(\.id), [Self.c, Self.d])
        try assertPristine(composite.components[0], pixels: Self.gradientA)
        try assertPristine(composite.components[1], pixels: Self.gradientB)
        XCTAssertEqual(try composite.rawRaster().pixels, try Self.gray8("compound-root-render"))
    }
}
