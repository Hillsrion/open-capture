import XCTest
import SwiftUI
import DataCore
@testable import AppCoreShared
@testable import CaptureOneUI

final class LibraryToolViewTests: XCTestCase {
    
    func testSessionBaseExposesCollections() {
        let context = ObjectContext()
        let session = SessionBase(documentUUID: "test-session", type: 0, context: context)
        
        XCTAssertNotNil(session.arrangedUserAlbumCollections)
        XCTAssertNotNil(session.arrangedUserCachedFolderCollections)
        XCTAssertNotNil(session.arrangedUserFavouriteCollections)
    }

    func testLibraryToolViewInitialization() {
        let context = ObjectContext()
        let session = SessionBase(documentUUID: "test-session", type: 0, context: context)
        
        // Add sample data to ensure it can consume that data.
        let album = CollectionBase(uuid: "album-1", context: context)
        album.name = "My Test Album"
        session.arrangedUserAlbumCollections.append(album)
        
        let smartAlbum = SmartAlbum(uuid: "smart-1", context: context)
        smartAlbum.name = "5 Stars"
        session.arrangedUserAlbumCollections.append(smartAlbum)
        
        session.arrangedUserCachedFolderCollections.append("/Users/test/Pictures")
        
        let favorite = CollectionBase(uuid: "favorite-1", context: context)
        favorite.name = "Favorite Project"
        session.arrangedUserFavouriteCollections.append(favorite)
        
        let view = LibraryToolView(session: session)
        XCTAssertNotNil(view)
        
        // Since we cannot introspect the SwiftUI view reliably without ViewInspector,
        // we test that the underlying model state correctly holds the data that the UI will bind to.
        XCTAssertEqual(session.arrangedUserAlbumCollections.count, 2)
        XCTAssertEqual(session.arrangedUserCachedFolderCollections.count, 1)
        XCTAssertEqual(session.arrangedUserFavouriteCollections.count, 1)
    }

    @MainActor
    func testBrowserAppliesAdHocPredicateAlongsideSearchCriteria() {
        let previous = SearchManager.shared.criteria
        defer { SearchManager.shared.criteria = previous }
        SearchManager.shared.resetFilters()

        func image(_ uuid: String, name: String, rating: Int, tag: Int) -> ImageBase {
            let image = ImageBase(imageUUID: uuid, path: "/tmp/\(name)", context: nil)
            image.displayName = name
            let variant = VariantBase(variantUUID: "\(uuid)-variant", image: image, context: nil)
            variant.mcVariant = MCVariant(dictionary: ["ZRATING": rating, "ZCOLOR_TAG": tag])
            image.variants = [variant]
            return image
        }

        let browser = CImageBrowser()
        browser.dataSource = [
            image("one", name: "portrait.CR3", rating: 5, tag: 4),
            image("two", name: "landscape.CR3", rating: 3, tag: 1)
        ]
        let exactFive = COFilterPredicate(minRating: 5, maxRating: 5, colorTags: [4])
        let view = COImageBrowserView(browser: browser, predicate: .constant(exactFive),
                                     selectedVariant: .constant(nil))
        XCTAssertEqual(view.filteredImages.map(\.imageUUID), ["one"])

        let textView = COImageBrowserView(
            browser: browser, predicate: .constant(COFilterPredicate(searchText: "land")),
            selectedVariant: .constant(nil)
        )
        XCTAssertEqual(textView.filteredImages.map(\.imageUUID), ["two"])

        SearchManager.shared.criteria.minRating = 4
        XCTAssertTrue(textView.filteredImages.isEmpty)
    }
}
