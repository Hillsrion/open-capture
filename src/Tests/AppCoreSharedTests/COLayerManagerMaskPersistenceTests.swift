import DataCore
import Foundation
import ImageCore
import XCTest
@testable import AppCoreShared

/// Pins the AI-caller persistence wiring: layers created through COLayerManager
/// with a generated raster persist through the measured native path (.comask pack
/// plus the ZVARIANTLAYER ZMASKUUID binding), the same commit the Layers inspector runs.
final class COLayerManagerMaskPersistenceTests: XCTestCase {
    private var directory: URL!
    private var databaseURL: URL!
    private var variant: VariantBase!
    private var maskURL: URL { directory.appendingPathComponent("CaptureOne/Settings1674/frame.nef.comask") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("COLayerManagerDocument-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        databaseURL = directory.appendingPathComponent("Session.cosessiondb")
        let image = directory.appendingPathComponent("frame.nef")
        try Data([0]).write(to: image)
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(
            uuid: "image", path: image.path, fileName: image.lastPathComponent, copyIntoCatalog: false
        )
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        variant = try XCTUnwrap(try images().first?.primaryVariant)
        COUndoRedoManager.shared.clearHistory(for: variant)
    }

    override func tearDownWithError() throws {
        if let variant { COUndoRedoManager.shared.clearHistory(for: variant) }
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: directory)
    }

    func testGeneratedSubjectRasterPersistsToComaskPackAndRow() throws {
        XCTAssertTrue(variant.hasLoadedPersistedLayers)
        let layer = COLayerManager.shared.createLayer(for: variant, name: "Subject", type: .adjustment)
        let samples = (0..<64).map { Float($0 % 2) }
        layer.setMask(samples, width: 8, height: 8)

        COLayerManager.shared.persistGeneratedMask(on: variant)

        let boundID = try XCTUnwrap(layer.maskUUID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: maskURL.path))
        let archive = try NativeMaskArchive(data: Data(contentsOf: maskURL))
        XCTAssertEqual(archive.masks.map(\.id.uuidString), [boundID])
        let rootID = try XCTUnwrap(archive.masks.first?.id)
        let raster = try archive.raster(for: rootID)
        XCTAssertEqual(raster.width, 8)
        XCTAssertEqual(raster.height, 8)
        XCTAssertEqual(raster.pixels, samples.map { UInt8(($0 * 255).rounded()) })

        let rows = try DataCoreManager.shared.reader().fetchVariantLayerRows(variantUUID: "variant")
        let row = try XCTUnwrap(rows.first { $0["ZNAME"] as? String == "Subject" })
        XCTAssertEqual(row["ZMASKUUID"] as? String, boundID)

        // The reload path restores the mask from the persisted pack.
        let reloaded = try XCTUnwrap(try images().first?.primaryVariant?.layers.first { $0.name == "Subject" })
        XCTAssertEqual(reloaded.maskUUID, boundID)
        XCTAssertNotNil(reloaded.mask)
    }

    func testPersistGeneratedMaskLeavesDetachedVariantInMemory() throws {
        // A variant without a persisted stack keeps its raster in memory only;
        // the commit reports false instead of inventing a document location.
        let detached = VariantBase(variantUUID: "detached", image: nil, context: nil)
        let layer = COLayerManager.shared.createLayer(for: detached, name: "Background", type: .adjustment)
        layer.setMask([0, 0.5, 1, 0.25], width: 2, height: 2)

        XCTAssertFalse(try LayerStackPersistence.synchronize(detached))
        XCTAssertFalse(FileManager.default.fileExists(atPath: maskURL.path))
        XCTAssertNotNil(layer.mask)
        XCTAssertNil(layer.maskUUID)
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil)
    }
}
