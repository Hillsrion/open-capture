import AppCoreShared
import DataCore
import XCTest

final class MetadataEditingTests: XCTestCase {
    func testVariantMetadataEditUpdatesModelAndPostsPersistencePayload() {
        let variant = VariantBase(variantUUID: "metadata-variant", image: nil, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: ["ZCONTACT_CREATOR": "Before"])

        let persisted = expectation(
            forNotification: .DCVariantIPTCMetadataDidChange,
            object: variant
        ) { notification in
            guard let userInfo = notification.userInfo,
                  userInfo["uuid"] as? String == "metadata-variant",
                  let metadata = userInfo["metadata"] as? [String: Any] else { return false }
            return metadata["ZCONTACT_CREATOR"] as? String == "After"
        }

        variant.setMetadataValue("After", for: .creator)

        wait(for: [persisted], timeout: 1)
        XCTAssertEqual(variant.metadataValue(for: .creator), "After")
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZCONTACT_CREATOR") as? String, "After")
    }

    func testMetadataEditInitializesMissingModelCoreVariant() {
        let variant = VariantBase(variantUUID: "empty-metadata-variant", image: nil, context: nil)
        XCTAssertNil(variant.mcVariant)

        variant.setMetadataValue("Paris", for: .city)

        XCTAssertEqual(variant.metadataValue(for: .city), "Paris")
        XCTAssertNotNil(variant.mcVariant)
    }
}
