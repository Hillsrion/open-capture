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

    private func image(_ uuid: String) -> ImageBase {
        let image = ImageBase(imageUUID: uuid, path: "/tmp/\(uuid).nef", context: nil)
        image.variants = [VariantBase(variantUUID: "\(uuid)-variant", image: image, context: nil)]
        return image
    }
}
