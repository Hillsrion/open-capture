import AppCoreShared
import Combine

struct BrowserItem: Identifiable, Equatable {
    let image: ImageBase
    let variant: VariantBase

    var id: String { variant.variantUUID }

    var variantNumber: Int? {
        guard image.variants.count > 1, let index = image.variants.firstIndex(where: { $0.variantUUID == id }) else {
            return nil
        }
        return index + 1
    }
}

public class CImageBrowser: ObservableObject {
    struct Content {
        let images: [ImageBase]
        var collectionItems: [BrowserItem]?
        var showsVariants = false

        var items: [BrowserItem] {
            collectionItems ?? images.compactMap { image in
                image.primaryVariant.map { BrowserItem(image: image, variant: $0) }
            }
        }
    }

    @Published private(set) var content = Content(images: [])
    private var presentedIDs: [String]?

    public init() {}

    public var dataSource: [ImageBase] {
        get { content.images }
        set { replaceContent(Content(images: newValue)) }
    }

    var items: [BrowserItem] { content.items }

    var collectionVariants: [VariantBase] {
        content.collectionItems?.map(\.variant) ?? dataSource.flatMap(\.variants)
    }

    /// The view supplies its visible order once it has applied the browser filters and sort.
    var navigationItems: [BrowserItem] {
        guard let presentedIDs else { return items }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return presentedIDs.compactMap { byID[$0] }
    }

    func updatePresentationOrder(_ items: [BrowserItem]) {
        presentedIDs = items.map(\.id)
    }

    func show(_ collection: CollectionBase, from images: [ImageBase]) {
        let expanded = CollectionGraphLoader.showsVariantRows(in: collection)
        var matchingImages: [ImageBase] = []
        var matchingItems: [BrowserItem] = []
        for image in images where !image.isTrashed {
            let matches = CollectionGraphLoader.matchingVariants(of: image, in: collection)
            if let first = matches.first {
                matchingImages.append(image)
                let variants = expanded ? matches : [first]
                matchingItems.append(contentsOf: variants.map { BrowserItem(image: image, variant: $0) })
            } else if image.variants.isEmpty, CollectionGraphLoader.contains(image, in: collection) {
                matchingImages.append(image)
            }
        }
        replaceContent(Content(images: matchingImages, collectionItems: matchingItems, showsVariants: expanded))
    }

    private func replaceContent(_ content: Content) {
        presentedIDs = nil
        self.content = content
    }
}
