import AppKit
import XCTest
@testable import CaptureOneUI

/// The token-pick insertion law measured at TokenFieldController.tokenPicked:
/// (Main 0x101395c14): the picked token replaces the completion range at the
/// cursor - never appended at the end of the format string.
final class TokenFormatFieldTests: XCTestCase {
    func testCursorInsidePlainTextInsertsAtTheEmptyRange() {
        // "[Image Name]_|" - the cursor after a completed token and separator.
        let content = "[Image Name]_" as NSString
        let range = TokenFormatFieldProxy.completionRange(
            content: content, selected: NSRange(location: content.length, length: 0)
        )
        XCTAssertEqual(range.location, content.length)
        XCTAssertEqual(range.length, 0)
    }

    func testCursorAfterAPartialTokenReplacesThePartialToken() {
        // "[Image Name]_[Seq|" - the cursor inside a started token.
        let content = "[Image Name]_[Seq" as NSString
        let range = TokenFormatFieldProxy.completionRange(
            content: content, selected: NSRange(location: content.length, length: 0)
        )
        XCTAssertEqual(range.location, "[Image Name]_".utf16.count)
        XCTAssertEqual(range.length, 4)
    }

    func testCursorAfterAClosedTokenInsertsAtTheCursor() {
        // "[Image Name]|" - the "]" stops the back-scan, so the token before
        // the cursor is not a completion range.
        let content = "[Image Name]" as NSString
        let range = TokenFormatFieldProxy.completionRange(
            content: content, selected: NSRange(location: content.length, length: 0)
        )
        XCTAssertEqual(range.location, content.length)
        XCTAssertEqual(range.length, 0)
    }

    func testSelectionIsTheReplacedRange() {
        let content = "[Image Name]_" as NSString
        let range = TokenFormatFieldProxy.completionRange(
            content: content, selected: NSRange(location: 0, length: content.length)
        )
        XCTAssertEqual(range, NSRange(location: 0, length: content.length))
    }

    func testMidTextInsertionLandsAtTheCursor() throws {
        // End to end: a live editor with the cursor mid-string, applying the
        // measured replaceCharactersInRange flow.
        let textView = NSTextView()
        textView.string = "[Image Name]_[Counter]_DSC"
        let mid = "[Image Name]_[Counter]_".utf16.count
        textView.setSelectedRange(NSRange(location: mid, length: 0))

        let rendered = "[Date]"
        let range = TokenFormatFieldProxy.completionRange(
            content: textView.string as NSString, selected: textView.selectedRange()
        )
        textView.textStorage?.replaceCharacters(in: range, with: rendered)
        textView.setSelectedRange(NSRange(location: range.location + (rendered as NSString).length, length: 0))

        XCTAssertEqual(textView.string, "[Image Name]_[Counter]_[Date]DSC")
        XCTAssertEqual(textView.selectedRange().location, range.location + (rendered as NSString).length)
    }

    func testPartialTokenCompletionIsReplacedNotDuplicated() throws {
        let textView = NSTextView()
        textView.string = "[Image Name]_[Da"
        let end = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: end, length: 0))

        let rendered = "[Date]"
        let range = TokenFormatFieldProxy.completionRange(
            content: textView.string as NSString, selected: textView.selectedRange()
        )
        textView.textStorage?.replaceCharacters(in: range, with: rendered)

        XCTAssertEqual(textView.string, "[Image Name]_[Date]")
    }
}
