@testable import AppCoreShared
import CaptureOneUI
import DataCore
import ImageCore
import XCTest

final class VariantCanvasGeometryTests: XCTestCase {
    func testStoredCameraRotationAndCropRemainStableWhenOriginalReconnects() throws {
        let size = CGSize(width: 6720, height: 4480)
        let exif = NativeRawCanvasGeometry.Orientation(rotation: 90, flip: .none)
        for flip in [0, 1, 2] {
            let properties: [String: Any] = ["ZROTATION": 270.0, "ZFLIP": flip, "ZCROP": "2240;1120;1600;1200"]
            let online = VariantCanvasGeometry(properties: properties, rawSize: size, proxyOrientation: nil, usesSensorScanlines: true)
            let cached = VariantCanvasGeometry(properties: properties, rawSize: size, proxyOrientation: exif)
            XCTAssertEqual(online.nativeOrientation, cached.nativeOrientation)
            XCTAssertEqual(online.cropRect, cached.cropRect)
            let map = ICGeometryMapping(sourceSize: size, cropRect: online.cropRect, nativeCanvasOrientation: online.nativeOrientation)
            let center = try XCTUnwrap(map.sourceNormalizedPoint(fromOutputNormalizedPoint: CGPoint(x: 0.5, y: 0.5)))
            XCTAssertEqual(center.x, 1.0 / 3, accuracy: 1e-7)
            XCTAssertEqual(center.y, 0.25, accuracy: 1e-7)
        }
        let original = VariantCanvasGeometry(properties: [:], rawSize: size, proxyOrientation: nil, usesSensorScanlines: true)
        XCTAssertNil(original.nativeOrientation)
    }

    func testOfflinePortraitMapsViewerPointsIntoRawScanlines() throws {
        let size = CGSize(width: 6720, height: 4480)
        let exif = NativeRawCanvasGeometry.Orientation(rotation: 90, flip: .none)
        let variants: [[String: Any]] = [[:], ["ZROTATION": 270, "ZFLIP": 0]]
        for properties in variants {
            let canvas = VariantCanvasGeometry(properties: properties, rawSize: size, proxyOrientation: exif)
            let map = ICGeometryMapping(sourceSize: size, nativeCanvasOrientation: canvas.nativeOrientation)
            XCTAssertEqual(map.outputSize, CGSize(width: 4480, height: 6720))
            let raw = try XCTUnwrap(map.sourceNormalizedPoint(fromOutputNormalizedPoint: CGPoint(x: 0.3, y: 0.5)))
            XCTAssertEqual(raw.x, 0.5, accuracy: 1e-7)
            XCTAssertEqual(raw.y, 0.3, accuracy: 1e-7)
        }
        let cropped = VariantCanvasGeometry(properties: ["ZROTATION": 270, "ZCROP": "2240;1120;1600;1200"],
                                            rawSize: size, proxyOrientation: exif)
        let map = ICGeometryMapping(sourceSize: size, cropRect: cropped.cropRect,
                                    nativeCanvasOrientation: cropped.nativeOrientation)
        XCTAssertEqual(map.outputSize, CGSize(width: 1600, height: 1200))
        let center = try XCTUnwrap(map.sourceNormalizedPoint(fromOutputNormalizedPoint: CGPoint(x: 0.5, y: 0.5)))
        XCTAssertEqual(center.x, 1.0 / 3, accuracy: 1e-7)
        XCTAssertEqual(center.y, 0.25, accuracy: 1e-7)
    }

    func testReopenUsesCombinedNativeGeometryAndProjectsOnlyRawCropCenter() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NativeCanvas-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Test.cosessiondb")
        let manager = DataCoreManager.shared
        try manager.createDatabase(at: url, for: 0)
        defer { manager.closeDatabase() }
        let writer = manager.writer()
        let pk = try writer.registerImportedImage(uuid: "geometry-image", path: folder.appendingPathComponent("synthetic.nef").path,
                                                  fileName: "synthetic.nef", copyIntoCatalog: false)
        try writer.createVariant(uuid: "geometry-variant", imagePK: pk)
        try manager.execute(query: "UPDATE ZIMAGE SET ZWIDTH=640, ZHEIGHT=480 WHERE Z_PK=\(pk);")
        try manager.execute(query: "UPDATE ZVARIANTLAYER SET ZROTATION=17.5, ZEXPOSURE=1 WHERE Z_ENT=18;")
        try manager.execute(query: "UPDATE ZVARIANTLAYER SET ZROTATION=-90, ZFLIP=2 WHERE Z_ENT=17;")
        try manager.execute(query: "UPDATE ZVARIANTLAYER SET ZROTATION=90, ZFLIP=1, ZCROP='128;144;120;80', ZEXPOSURE=9 WHERE Z_ENT=20;")
        let image = try XCTUnwrap(DatabaseImageLoader.loadImages(reader: manager.reader(), databaseURL: url, context: nil).first)
        let variant = try XCTUnwrap(image.primaryVariant)
        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        XCTAssertEqual(settings.exposure, 1) // This isn't a broad adjustment-layer merge.
        XCTAssertEqual(settings.geometry.nativeCanvasOrientation, .init(rotation: 90, flip: .horizontal))
        let map = ICGeometryMapping(sourceSize: image.size, settings: settings)
        XCTAssertEqual(map.cropPixelRect, CGRect(x: 84, y: 88, width: 120, height: 80))
        let center = try XCTUnwrap(map.unclippedOutputNormalizedPoint(fromRawPoint: CGPoint(x: 128, y: 144)))
        XCTAssertEqual(center.x, 0.5, accuracy: 1e-7)
        XCTAssertEqual(center.y, 0.5, accuracy: 1e-7)
        let raw = try XCTUnwrap(map.unclippedRawPoint(fromOutputNormalizedPoint: CGPoint(x: 0.5, y: 0.5)))
        XCTAssertEqual(raw.x, 128, accuracy: 1e-6)
        XCTAssertEqual(raw.y, 144, accuracy: 1e-6)
    }

    func testNativeGeometrySurvivesUnrelatedUICommitAndResetExceptGeometry() throws {
        let (image, variant) = makeVariant(["ZROTATION": 90, "ZFLIP": 0, "ZCROP": "128;144;120;80", "ZEXPOSURE": 2])
        let model = try XCTUnwrap(variant.mcVariant)
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        defer { controller.bind(to: nil); COUndoRedoManager.shared.clearHistory(for: variant) }
        XCTAssertEqual(controller.rotationAngle, -90)
        XCTAssertEqual(controller.cropRect, VariantCanvasGeometry(for: variant).cropRect)
        controller.exposure = 3
        controller.commitChanges(to: variant)
        for key in ["ZROTATION_ANGLE", "ZFLIP_HORIZONTAL", "ZFLIP_VERTICAL", "ZCROP_RECT"] {
            XCTAssertNil(model.objectForKey(key))
        }
        controller.rotationAngle = 35
        controller.commitChanges(to: variant)
        XCTAssertEqual(controller.toProcessSettings().geometry.rotation, 35)
        XCTAssertEqual(controller.toProcessSettings().geometry.nativeCanvasOrientation, .init(rotation: -35, flip: .none))
        XCTAssertEqual(model.objectForKey("ZROTATION") as? Int, 90)
        let projectedCrop = controller.toProcessSettings().geometry.cropRect
        XCTAssertEqual(controller.cropRect, projectedCrop)
        controller.exposure = 4
        controller.commitChanges(to: variant)
        XCTAssertNil(model.objectForKey("ZCROP_RECT"))
        XCTAssertEqual(controller.toProcessSettings().geometry.cropRect, projectedCrop)
        COAdjustmentResetService.shared.reset(variant, mode: .exceptGeometry)
        XCTAssertEqual(model.objectForKey("ZCROP") as? String, "128;144;120;80")
        XCTAssertEqual(VariantCanvasGeometry(for: variant).rotationAngle, 35)
        COAdjustmentResetService.shared.reset(variant, mode: .crop)
        XCTAssertEqual(VariantCanvasGeometry(for: variant).cropRect, .zero)
        XCTAssertEqual(VariantCanvasGeometry(for: variant).rotationAngle, 0)
        XCTAssertEqual(image.size, CGSize(width: 640, height: 480))
    }

    func testMalformedOrDegenerateCropAndUnknownNativeFlipAreNotInvented() {
        for crop in ["", "1;2;3", "1;2;1;120", "nan;144;120;80", "1;;3;4"] {
            let (image, variant) = makeVariant(["ZROTATION": 17.5, "ZFLIP": 3, "ZCROP": crop])
            withExtendedLifetime(image) {
                let geometry = VariantCanvasGeometry(for: variant)
                XCTAssertEqual(geometry.cropRect, .zero)
                XCTAssertEqual(geometry.nativeOrientation, .init(rotation: 17.5, flip: .none))
                XCTAssertEqual(geometry.rotationAngle, -17.5)
            }
        }
    }

    func testLegacyStringFlipOverridesTakePrecedenceOverNativeFlip() {
        let (_, variant) = makeVariant(["ZROTATION": 17.5, "ZFLIP": 1,
                                       "ZFLIP_HORIZONTAL": "false", "ZFLIP_VERTICAL": "YES"])
        let geometry = VariantCanvasGeometry(for: variant)
        XCTAssertFalse(geometry.flipHorizontal)
        XCTAssertTrue(geometry.flipVertical)
        XCTAssertEqual(geometry.nativeOrientation, .init(rotation: 17.5, flip: .vertical))
    }

    private func makeVariant(_ properties: [String: Any]) -> (ImageBase, VariantBase) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/synthetic-geometry.nef", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 640, "ZHEIGHT": 480])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        variant.mcVariant = MCVariant(dictionary: properties)
        return (image, variant)
    }
}
