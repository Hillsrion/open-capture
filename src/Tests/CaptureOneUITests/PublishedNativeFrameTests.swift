import AppCoreShared
import Foundation
import ImageCore
import XCTest
@testable import CaptureOneUI

/// The synchronous first-stroke frame (native parity: the original paints
/// the first stroke on a freshly authored repair layer within the same
/// press). The develop renders every visible layer's Cover in layer order,
/// so the fresh EMPTY Cover leaves the displayed pixels untouched and the
/// current frame serves the new layer once its identity is rebound.
final class PublishedNativeFrameTests: XCTestCase {
    private var temporaryRoot: URL!
    // Live sentinels: the frame's provenance identifiers must belong to
    // objects that stay alive, or a fresh allocation can reuse a dead
    // object's address and the ObjectIdentifiers would compare equal.
    private let imageObject = NSObject()
    private let variantObject = NSObject()
    private let otherObject = NSObject()

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("published-native-frame-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: temporaryRoot)
        temporaryRoot = nil
    }

    func testReboundFirstStrokeFrameKeepsProvenanceAndRebindsIdentity() throws {
        let display = try makeDisplay()
        let newLayer = makeLayer(name: "Heal 2")
        let newAsset = try makeEmptyAsset()
        var newSettings = display.settings
        newSettings.exposure += 0.1
        let rebound = display.reboundForFirstStroke(layer: newLayer, asset: newAsset, settings: newSettings)

        // The adoption keeps the frame and the render provenance verbatim:
        // the developed geometry, the generation, the image, the variant,
        // the document state and the pose all survive so the stroke's
        // projection stays valid.
        XCTAssertEqual(rebound.frame.rawCanvas, display.frame.rawCanvas)
        XCTAssertEqual(rebound.frame.cropPixelRect, display.frame.cropPixelRect)
        XCTAssertEqual(rebound.generation, display.generation)
        XCTAssertEqual(rebound.image, display.image)
        XCTAssertEqual(rebound.variant, display.variant)
        XCTAssertEqual(rebound.documentGeneration, display.documentGeneration)
        XCTAssertEqual(rebound.pose, display.pose)
        // Only the layer identity, the asset and the settings move to the
        // freshly authored layer.
        XCTAssertEqual(rebound.layer, ObjectIdentifier(newLayer))
        XCTAssertEqual(rebound.asset, newAsset)
        XCTAssertEqual(rebound.settings.exposure, display.settings.exposure + 0.1)
    }

    func testIsCurrentRequiresEveryProvenanceField() throws {
        let display = try makeDisplay()
        var otherPoseSettings = display.settings
        otherPoseSettings.geometry.rotation = 90
        let otherPose = GradientMaskViewportState(settings: otherPoseSettings, sourceSize: CGSize(width: 320, height: 256),
                                                  viewerSize: .zero, zoom: 1, viewport: .zero)
        XCTAssertNotEqual(otherPose, display.pose)
        XCTAssertTrue(display.isCurrent(generation: 7, image: display.image, variant: display.variant,
                                         documentGeneration: display.documentGeneration, pose: display.pose))
        XCTAssertFalse(display.isCurrent(generation: 8, image: display.image, variant: display.variant,
                                         documentGeneration: display.documentGeneration, pose: display.pose))
        XCTAssertFalse(display.isCurrent(generation: 7, image: ObjectIdentifier(otherObject), variant: display.variant,
                                         documentGeneration: display.documentGeneration, pose: display.pose))
        XCTAssertFalse(display.isCurrent(generation: 7, image: display.image, variant: ObjectIdentifier(otherObject),
                                         documentGeneration: display.documentGeneration, pose: display.pose))
        XCTAssertFalse(display.isCurrent(generation: 7, image: display.image, variant: display.variant,
                                         documentGeneration: UUID(), pose: display.pose))
        XCTAssertFalse(display.isCurrent(generation: 7, image: display.image, variant: display.variant,
                                         documentGeneration: display.documentGeneration, pose: otherPose))
    }

    func testServesRequiresTheActiveLayerItsAssetAndTheCurrentGeneration() throws {
        let layer = makeLayer(name: "Heal 1")
        let asset = try makeEmptyAsset()
        layer.setNativeMaskAsset(asset)
        let display = try makeDisplay(layer: layer, asset: asset)

        // The frame published for the freshly authored layer serves that
        // layer - the suppression that keeps the first stroke alive across
        // the active-layer change's re-render.
        XCTAssertTrue(display.serves(layer: layer, generation: 7))
        XCTAssertFalse(display.serves(layer: layer, generation: 8), "a stale generation never serves")
        XCTAssertFalse(display.serves(layer: nil, generation: 7))

        let other = makeLayer(name: "Heal 2")
        XCTAssertFalse(display.serves(layer: other, generation: 7), "another layer never serves")
        // A frame whose asset no longer matches the layer's owned asset
        // (the stroke committed a replacement) stops serving.
        layer.setNativeMaskAsset(try makeEmptyAsset())
        XCTAssertFalse(display.serves(layer: layer, generation: 7))
    }

    // MARK: - Fixtures

    private func makeDisplay(layer: LayerBase? = nil, asset: NativeMaskAsset? = nil) throws -> PublishedNativeFrame {
        let frame = try developFixtureFrame()
        let layer = layer ?? makeLayer(name: "Heal 1")
        let asset = try asset ?? makeEmptyAsset()
        if layer.nativeMaskAsset == nil { layer.setNativeMaskAsset(asset) }
        let settings = IC_ProcessSettings()
        return PublishedNativeFrame(frame: frame, generation: 7,
                                     image: ObjectIdentifier(imageObject), variant: ObjectIdentifier(variantObject),
                                     layer: ObjectIdentifier(layer), documentGeneration: UUID(),
                                     pose: GradientMaskViewportState(settings: settings, sourceSize: CGSize(width: 320, height: 256),
                                                                    viewerSize: .zero, zoom: 1, viewport: .zero),
                                     asset: asset, settings: settings)
    }

    private func makeLayer(name: String) -> LayerBase {
        LayerBase(uuid: UUID().uuidString, name: name, type: .heal, context: nil)
    }

    private func makeEmptyAsset() throws -> NativeMaskAsset {
        let id = UUID()
        let raster = NativeMaskArchive.Raster(width: 4, height: 4, pixels: [UInt8](repeating: 0, count: 16))
        let archive = try NativeMaskArchive.drawingMasks([.init(id: id, raster: raster, zeroPadEdges: true)], coverType: 2)
        return try NativeMaskAsset(archive: archive, id: id)
    }

    private func developFixtureFrame() throws -> RawImageEngine.NativeViewerFrame {
        let url = temporaryRoot.appendingPathComponent("synthetic-rggb-up.dng")
        try Self.dng(orientation: .up).write(to: url)
        let settings = IC_ProcessSettings()
        return try XCTUnwrap(RawImageEngine.shared.developNativeViewerFrame(
            at: url, expectedRawSize: CGSize(width: Self.width, height: Self.height), with: settings))
    }

    private static let width = 320
    private static let height = 256

    // The synthetic RGGB DNG from SyntheticRAWGuideTests: classic
    // little-endian TIFF, one full-resolution CFA primary IFD, one
    // uncompressed UInt16 strip.
    private static func dng(orientation: CGImagePropertyOrientation) -> Data {
        func bytes(_ value: UInt32, count: Int = 4) -> [UInt8] {
            (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        func shorts(_ tag: UInt16, _ values: [UInt16]) -> Entry {
            Entry(tag: tag, type: 3, count: UInt32(values.count),
                  payload: values.flatMap { bytes(UInt32($0), count: 2) })
        }
        func longs(_ tag: UInt16, _ values: [UInt32]) -> Entry {
            Entry(tag: tag, type: 4, count: UInt32(values.count), payload: values.flatMap { bytes($0) })
        }
        func ascii(_ tag: UInt16, _ value: String) -> Entry {
            let payload = Array(value.utf8) + [0]
            return Entry(tag: tag, type: 2, count: UInt32(payload.count), payload: payload)
        }
        func rationals(_ tag: UInt16, _ values: [Int32], denominator: UInt32 = 1, signed: Bool = false) -> Entry {
            Entry(tag: tag, type: signed ? 10 : 5, count: UInt32(values.count),
                  payload: values.flatMap { bytes(UInt32(bitPattern: $0)) + bytes(denominator) })
        }
        let width = Self.width, height = Self.height
        var entries: [Entry] = [
            longs(254, [0]),
            longs(256, [UInt32(width)]), longs(257, [UInt32(height)]),
            shorts(258, [16]),
            shorts(259, [1]),
            shorts(262, [32803]),
            ascii(271, "Synthetic Test Camera"), ascii(272, "RGGB \(width)x\(height)"),
            longs(273, [0]),
            shorts(274, [UInt16(orientation.rawValue)]), shorts(277, [1]),
            longs(278, [UInt32(height)]), longs(279, [UInt32(width * height * 2)]),
            shorts(284, [1]), shorts(339, [1]),
            shorts(33421, [2, 2]),
            Entry(tag: 33422, type: 1, count: 4, payload: [0, 1, 1, 2]),
            Entry(tag: 50706, type: 1, count: 4, payload: [1, 4, 0, 0]),
            Entry(tag: 50707, type: 1, count: 4, payload: [1, 1, 0, 0]),
            ascii(50708, "Synthetic Test Camera RGGB \(width)x\(height)"),
            Entry(tag: 50710, type: 1, count: 3, payload: [0, 1, 2]),
            shorts(50711, [1]),
            shorts(50713, [1, 1]), rationals(50714, [64]),
            longs(50717, [65535]),
            rationals(50718, [1, 1]),
            shorts(50719, [0, 0]), longs(50720, [UInt32(width), UInt32(height)]),
            rationals(50721, [3240454, -1537139, -498531,
                             -969266, 1876011, 41556,
                             55643, -204026, 1057225], denominator: 1_000_000, signed: true),
            rationals(50728, [1, 1, 1]),
            rationals(50730, [0], signed: true),
            rationals(50731, [1]), rationals(50732, [1]), rationals(50734, [1]),
            shorts(50778, [21]),
            longs(50829, [0, 0, UInt32(height), UInt32(width)])
        ]
        entries.sort { $0.tag < $1.tag }
        let payloadStart = 8 + 2 + entries.count * 12 + 4
        var externalPayload: [UInt8] = []
        var valueFields: [[UInt8]] = []
        for entry in entries {
            if entry.payload.count <= 4 {
                valueFields.append(entry.payload + Array(repeating: 0, count: 4 - entry.payload.count))
            } else {
                if (payloadStart + externalPayload.count) % 2 != 0 { externalPayload.append(0) }
                valueFields.append(bytes(UInt32(payloadStart + externalPayload.count)))
                externalPayload += entry.payload
            }
        }
        if (payloadStart + externalPayload.count) % 2 != 0 { externalPayload.append(0) }
        let stripOffset = UInt32(payloadStart + externalPayload.count)
        var result = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0])
        result.append(contentsOf: bytes(UInt32(entries.count), count: 2))
        for (index, entry) in entries.enumerated() {
            result.append(contentsOf: bytes(UInt32(entry.tag), count: 2))
            result.append(contentsOf: bytes(UInt32(entry.type), count: 2))
            result.append(contentsOf: bytes(entry.count))
            result.append(contentsOf: entry.tag == 273 ? bytes(stripOffset) : valueFields[index])
        }
        result.append(contentsOf: bytes(0))
        result.append(contentsOf: externalPayload)
        let patches: [[UInt16]] = [[42000, 10000, 6000], [7000, 38000, 11000],
                                   [9000, 13000, 41000], [34000, 26000, 5000]]
        for row in 0..<height {
            for column in 0..<width {
                let patch = (row < height / 2 ? 0 : 2) + (column < width / 2 ? 0 : 1)
                let channel = row % 2 == 0 ? (column % 2 == 0 ? 0 : 1) : (column % 2 == 0 ? 1 : 2)
                let ramp = UInt16((column / 2) * 19 + (row / 2) * 31)
                result.append(contentsOf: bytes(UInt32(patches[patch][channel] + ramp), count: 2))
            }
        }
        return result
    }

    private struct Entry {
        let tag: UInt16
        let type: UInt16
        let count: UInt32
        let payload: [UInt8]
    }
}
