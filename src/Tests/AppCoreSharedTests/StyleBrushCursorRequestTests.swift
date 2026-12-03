import AppCoreShared
import XCTest

final class StyleBrushCursorRequestTests: XCTestCase {
    /// The style-brush flow routes cursor selection through the shared command
    /// surface as a notification, keeping AppCoreShared independent of the UI module.
    func testSelectBrushRequestsDrawMaskCursorTool() throws {
        let brush = try XCTUnwrap(COStyleBrushModel.defaults.first)
        let variant = VariantBase(variantUUID: "style-brush", image: nil, context: nil)

        var requestedToolIDs: [String] = []
        let observer = NotificationCenter.default.addObserver(
            forName: .COStyleBrushDidRequestCursorTool, object: nil, queue: nil
        ) { notification in
            if let toolID = notification.userInfo?["toolID"] as? String {
                requestedToolIDs.append(toolID)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        COStyleBrushBrowserController.shared.selectBrush(brush, for: variant)

        XCTAssertEqual(requestedToolIDs, ["DrawMask"])
    }
}
