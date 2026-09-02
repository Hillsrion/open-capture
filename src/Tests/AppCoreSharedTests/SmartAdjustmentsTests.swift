import XCTest
@testable import AppCoreShared
import CoreGraphics
import ImageIO
import ImageCore

final class SmartAdjustmentsTests: XCTestCase {
    
    func testSmartAdjustmentDeltaCalculation() {
        let reference = COFaceExposureNormalizer.FaceReference(luma: 0.8, kelvin: 5500.0, tint: 10.0)
        let target = COFaceExposureNormalizer.FaceReference(luma: 0.5, kelvin: 5000.0, tint: 5.0)
        
        let normalizer = COFaceExposureNormalizer()
        let deltas = normalizer.calculateDeltas(reference: reference, target: target)
        
        XCTAssertEqual(deltas.exposure, log2(0.8 / 0.5), accuracy: 0.001)
        XCTAssertEqual(deltas.kelvin, 500.0, "Kelvin delta should be 500")
        XCTAssertEqual(deltas.tint, 5.0, "Tint delta should be 5")
    }
    
    func testSmartAdjustmentManagerReferenceUsesVariantImage() throws {
        let url = try makeTemporaryPNG(red: 180, green: 140, blue: 100)
        defer { try? FileManager.default.removeItem(at: url) }
        let image = ImageBase(imageUUID: "reference-image", path: url.path, context: nil)
        let variant = VariantBase(variantUUID: "reference-variant", image: image, context: nil)
        let manager = COSmartAdjustmentManager(
            normalizer: COFaceExposureNormalizer(detectsFaces: false)
        )

        XCTAssertTrue(manager.setAsReference(variant))
        let expected = try manager.analyzeImage(at: url)

        XCTAssertEqual(manager.referenceVariantID, variant.variantUUID)
        XCTAssertEqual(try XCTUnwrap(manager.reference).luma, expected.luma, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(manager.reference).kelvin, expected.kelvin, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(manager.reference).tint, expected.tint, accuracy: 0.001)
    }

    func testSmartAdjustmentManagerDoesNotReplaceReferenceForMissingImage() throws {
        let url = try makeTemporaryPNG(red: 128, green: 128, blue: 128)
        defer { try? FileManager.default.removeItem(at: url) }
        let manager = COSmartAdjustmentManager(
            normalizer: COFaceExposureNormalizer(detectsFaces: false)
        )
        let validImage = ImageBase(imageUUID: "valid", path: url.path, context: nil)
        let validVariant = VariantBase(variantUUID: "valid", image: validImage, context: nil)
        XCTAssertTrue(manager.setAsReference(validVariant))
        let originalReference = manager.reference

        let missingVariant = VariantBase(variantUUID: "missing", image: nil, context: nil)
        XCTAssertFalse(manager.setAsReference(missingVariant))
        XCTAssertEqual(manager.reference, originalReference)
        XCTAssertEqual(manager.referenceVariantID, validVariant.variantUUID)
    }

    func testApplyingToRealVariantImagesIsRepeatable() throws {
        let referenceURL = try makeTemporaryPNG(red: 200, green: 200, blue: 200)
        let targetURL = try makeTemporaryPNG(red: 80, green: 80, blue: 80)
        defer {
            try? FileManager.default.removeItem(at: referenceURL)
            try? FileManager.default.removeItem(at: targetURL)
        }

        let manager = COSmartAdjustmentManager(
            normalizer: COFaceExposureNormalizer(detectsFaces: false)
        )
        let referenceImage = ImageBase(imageUUID: "reference", path: referenceURL.path, context: nil)
        let referenceVariant = VariantBase(variantUUID: "reference", image: referenceImage, context: nil)
        XCTAssertTrue(manager.setAsReference(referenceVariant))

        let first = makeVariant(uuid: "target-1", path: targetURL.path)
        let second = makeVariant(uuid: "target-2", path: targetURL.path)
        manager.applyToVariants([first, second])

        let firstExposure = try XCTUnwrap(first.mcVariant?.objectForKey("ZEXPOSURE") as? Double)
        let secondExposure = try XCTUnwrap(second.mcVariant?.objectForKey("ZEXPOSURE") as? Double)
        XCTAssertGreaterThan(firstExposure, 0)
        XCTAssertEqual(firstExposure, secondExposure, accuracy: 0.000_001)
        XCTAssertEqual(first.mcVariant?.objectForKey("ZKELVIN") as? Double, 5_000)
        XCTAssertEqual(first.mcVariant?.objectForKey("ZTINT") as? Double, 0)
        XCTAssertTrue(first.isModified)
    }

    func testLegacyHelperMeasuresRealPixelsDeterministically() throws {
        let url = try makeTemporaryPNG(red: 180, green: 140, blue: 100)
        defer { try? FileManager.default.removeItem(at: url) }
        let image = ImageBase(imageUUID: "helper-image", path: url.path, context: nil)
        let variant = VariantBase(variantUUID: "helper-variant", image: image, context: nil)

        let first = SmartAdjustmentsHelper.analyzeVariant(variant)
        let second = SmartAdjustmentsHelper.analyzeVariant(variant)
        let measured = try COSmartAdjustmentManager.shared.analyzeImage(at: url)

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.faceExposure, log2(measured.luma), accuracy: 0.000_001)
        XCTAssertEqual(first.faceKelvin, measured.kelvin, accuracy: 0.001)
        XCTAssertEqual(first.faceTint, measured.tint, accuracy: 0.001)
    }

    func testLegacyHelperFallsBackToStoredSettingsWithoutRandomness() {
        let variant = VariantBase(variantUUID: "missing-image", image: nil, context: nil)
        variant.mcVariant = MCVariant(dictionary: [
            "ZEXPOSURE": 1.25,
            "ZKELVIN": 6_200.0,
            "ZTINT": -4.0
        ])

        let first = SmartAdjustmentsHelper.analyzeVariant(variant)
        let second = SmartAdjustmentsHelper.analyzeVariant(variant)

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.faceExposure, 1.25)
        XCTAssertEqual(first.faceKelvin, 6_200)
        XCTAssertEqual(first.faceTint, -4)
    }
    
    func testSmartDescriptorPersistence() {
        let descriptor = SmartAdjustmentsDescriptor(exposureEnabled: true, whiteBalanceEnabled: false)
        
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        
        do {
            let data = try encoder.encode(descriptor)
            let decoded = try decoder.decode(SmartAdjustmentsDescriptor.self, from: data)
            
            XCTAssertTrue(decoded.exposureEnabled)
            XCTAssertFalse(decoded.whiteBalanceEnabled)
        } catch {
            XCTFail("Serialization failed: \(error)")
        }
    }

    private func makeVariant(uuid: String, path: String) -> VariantBase {
        let image = ImageBase(imageUUID: "image-\(uuid)", path: path, context: nil)
        let variant = VariantBase(variantUUID: uuid, image: image, context: nil)
        variant.mcVariant = MCVariant(dictionary: [:])
        return variant
    }

    private func makeTemporaryPNG(red: UInt8, green: UInt8, blue: UInt8) throws -> URL {
        let width = 16
        let height = 16
        let pixel = [red, green, blue, UInt8.max]
        let pixels = [UInt8](repeating: 0, count: width * height * 4).enumerated().map {
            pixel[$0.offset % 4]
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("png")
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
}
