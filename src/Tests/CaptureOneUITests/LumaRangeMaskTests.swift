import XCTest
import AppCoreShared
import CoreGraphics
import ImageIO
@testable import CaptureOneUI

@MainActor
final class LumaRangeMaskTests: XCTestCase {
    func testLumaRangeWritesDimensionedMaskAndParticipatesInUndo() async throws {
        let imageURL = try makeTemporaryPNG(width: 4, height: 2, value: 128)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let image = ImageBase(imageUUID: UUID().uuidString, path: imageURL.path, context: nil)
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: image,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(
            uuid: UUID().uuidString,
            name: "Luma Range",
            type: .adjustment,
            context: variant.managedObjectContext
        )
        variant.layers = [layer]
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let handler = COTetherCaptureService.shared.onVariantIngested
        defer { COTetherCaptureService.shared.onVariantIngested = handler }
        let controller = AdjustmentToolController()
        controller.bind(to: variant)

        controller.computeLumaRange(
            start: 0,
            end: 255,
            falloffStart: 0,
            falloffEnd: 255,
            radius: 0,
            sensitivity: 100
        )

        // The real source-grid operation is asynchronous, not an immediate
        // thumbnail-luminance replacement. Keep the original outcome/Undo gate.
        for _ in 0..<300 {
            if layer.nativeMaskAsset != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNotNil(layer.nativeMaskAsset)
        XCTAssertEqual(layer.mask?.count, 8)
        XCTAssertEqual(layer.maskSize, CGSize(width: 4, height: 2))
        XCTAssertTrue(layer.mask?.allSatisfy { $0 == 1 } == true)
        XCTAssertTrue(history.canUndo)

        history.undo(for: variant)
        let restored = try XCTUnwrap(variant.layers.first)
        XCTAssertNil(restored.mask)
        XCTAssertNil(restored.maskSize)
    }

    func testLumaRangeDoesNotInventMaskWithoutImagePixels() {
        let variant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
        let layer = LayerBase(uuid: UUID().uuidString, name: "Luma Range", type: .adjustment, context: nil)
        variant.layers = [layer]
        let handler = COTetherCaptureService.shared.onVariantIngested
        defer { COTetherCaptureService.shared.onVariantIngested = handler }
        let controller = AdjustmentToolController()
        controller.bind(to: variant)

        controller.computeLumaRange(
            start: 0,
            end: 255,
            falloffStart: 0,
            falloffEnd: 255,
            radius: 0,
            sensitivity: 100
        )

        XCTAssertNil(layer.mask)
    }

    private func makeTemporaryPNG(width: Int, height: Int, value: UInt8) throws -> URL {
        let pixels = [UInt8](repeating: value, count: width * height * 4).enumerated().map {
            $0.offset % 4 == 3 ? UInt8.max : $0.element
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
