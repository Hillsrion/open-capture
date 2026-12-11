import XCTest
import AppCoreShared
@testable import CaptureOneUI

final class BrowserSelectionTests: XCTestCase {
    func testTableImageSelectionMapsToVariantSelection() {
        let first = image("first")
        let second = image("second")
        let interactor = ImageBrowserInteractor()
        interactor.updateDataSource(with: [first, second])

        interactor.selectImages(["first", "second"], from: [first, second])
        XCTAssertEqual(interactor.selectedVariants, ["first-variant", "second-variant"])
        XCTAssertEqual(interactor.primaryVariantUUID, "first-variant")
        interactor.selectImages(["second"], from: [first, second])
        XCTAssertEqual(interactor.selectedVariants, ["second-variant"])
        XCTAssertEqual(interactor.primaryVariantUUID, "second-variant")
    }

    func testChangingBrowserScopeDropsStaleSelection() {
        let first = image("first")
        let second = image("second")
        let interactor = ImageBrowserInteractor()
        interactor.updateDataSource(with: [first, second])
        interactor.selectImages(["first", "second"], from: [first, second])

        interactor.updateDataSource(with: [second])
        XCTAssertEqual(interactor.selectedVariants, ["second-variant"])
        XCTAssertEqual(interactor.primaryVariantUUID, "second-variant")
    }

    func testContextActionUsesSelectionOnlyWhenClickedImageIsSelected() {
        let first = image("first")
        let second = image("second")
        let third = image("third")
        let images = [first, second, third]
        let interactor = ImageBrowserInteractor()
        interactor.updateDataSource(with: images)
        interactor.selectImages(["first", "second"], from: images)

        XCTAssertEqual(interactor.actionVariants(for: first, in: images).map(\.variantUUID),
                       ["first-variant", "second-variant"])
        XCTAssertEqual(interactor.actionVariants(for: third, in: images).map(\.variantUUID),
                       ["third-variant"])
    }

    func testCommandClickDeselectsWithoutSendingTheRemovedVariantToTheViewer() throws {
        let original = image("one")
        let first = try XCTUnwrap(original.primaryVariant)
        let second = VariantBase(variantUUID: "same-original-second", image: original, context: nil)
        let third = VariantBase(variantUUID: "same-original-third", image: original, context: nil)
        original.variants.append(contentsOf: [second, third])
        let interactor = ImageBrowserInteractor()
        interactor.updateVariants([first, second, third])

        var current = interactor.selectFromBrowser(first, current: nil, modifiers: [])
        current = interactor.selectFromBrowser(second, current: current, modifiers: .command)
        XCTAssertTrue(current === second)
        current = interactor.selectFromBrowser(first, current: current, modifiers: .command)
        XCTAssertTrue(current === second)
        XCTAssertEqual(interactor.selectedVariants, [second.variantUUID])

        current = interactor.selectFromBrowser(third, current: current, modifiers: .shift)
        XCTAssertTrue(current === third)
        XCTAssertEqual(interactor.actionVariants(for: third).map(\.variantUUID), [second.variantUUID, third.variantUUID])
        current = interactor.selectFromBrowser(third, current: current, modifiers: .command)
        XCTAssertTrue(current === second)
        XCTAssertEqual(interactor.primaryVariantUUID, second.variantUUID)

        current = interactor.selectFromBrowser(second, current: current, modifiers: .command)
        XCTAssertNil(current)
        XCTAssertNil(interactor.primaryVariantUUID)
        XCTAssertTrue(interactor.selectedVariants.isEmpty)
    }

    private func image(_ uuid: String) -> ImageBase {
        let image = ImageBase(imageUUID: uuid, path: "/tmp/\(uuid).nef", context: nil)
        image.variants = [VariantBase(variantUUID: "\(uuid)-variant", image: image, context: nil)]
        return image
    }
}
