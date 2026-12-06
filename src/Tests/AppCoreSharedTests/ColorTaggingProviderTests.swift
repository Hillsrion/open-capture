import AppKit
import XCTest
@testable import AppCoreShared

/// The measured ColorTaggingProvider laws (milestone 88 - the
/// class struct 0x670f00, the nine-method surface
/// 0x10c9cc..0x10d254): the shared singleton, the 8-entry color
/// table with its calibrated components and localization keys,
/// the display-provider demands, the tag-id clamp and the
/// ColorTagFilter display criterion over the shared provider.
final class ColorTaggingProviderTests: XCTestCase {

    /// The recording display provider: counts the three measured
    /// demands (menuImageForColor:, editImageForColor:name: and
    /// drawSwatchForColor:inBezierPath:).
    private final class RecordingDisplayProvider: NSObject,
        ColorTaggingDisplayProvider
    {
        var menuImageCalls = 0
        var editImageCalls = 0
        var drawSwatchCalls = 0
        var firstMenuColor: NSColor?
        var lastMenuColor: NSColor?
        var lastEditColor: NSColor?
        var lastEditName: String?
        var lastDrawColor: NSColor?
        var lastDrawPath: NSBezierPath?
        var answerImages = true

        private lazy var image = NSImage(
            size: NSSize(width: 1, height: 1))

        func menuImage(for color: NSColor?) -> NSImage? {
            if menuImageCalls == 0 {
                firstMenuColor = color
            }
            menuImageCalls += 1
            lastMenuColor = color
            return answerImages ? image : nil
        }

        func editImage(for color: NSColor?, name: String?) -> NSImage? {
            editImageCalls += 1
            lastEditColor = color
            lastEditName = name
            return answerImages ? image : nil
        }

        func drawSwatch(for color: NSColor?, in bezierPath: NSBezierPath?) {
            drawSwatchCalls += 1
            lastDrawColor = color
            lastDrawPath = bezierPath
        }
    }

    // MARK: - the singleton (0x10c9cc..0x10ca1c)

    func testTheSharedProviderLifecycle() {
        // +initSharedProviderWithDisplayProvider: (0x10c9cc):
        // the alloc-init answer lands in the slot AND is the
        // return value.
        let first = ColorTaggingProvider.initSharedProvider(
            withDisplayProvider: nil)
        XCTAssertTrue(ColorTaggingProvider.shared() === first)

        // A second install replaces the slot (the store at
        // 0x10ca0c).
        let second = ColorTaggingProvider.initSharedProvider(
            withDisplayProvider: nil)
        XCTAssertTrue(ColorTaggingProvider.shared() === second)
        XCTAssertFalse(ColorTaggingProvider.shared() === first)

        // -initWithDisplayProvider: (0x10ca28): the provider
        // lands at +0x8 - a nil provider is the legal empty state.
        XCTAssertNil(second.displayProvider)
        let provider = RecordingDisplayProvider()
        let third = ColorTaggingProvider.initSharedProvider(
            withDisplayProvider: provider)
        XCTAssertTrue(third.displayProvider === provider)
    }

    // MARK: - the color table (0x10caa0..0x10d0e8)

    func testTheColorTable() {
        let provider = ColorTaggingProvider.initSharedProvider(
            withDisplayProvider: nil)
        let items = provider.colorTaggingItems()

        // The measured 8-entry table.
        XCTAssertEqual(items.count, 8)

        // The names localize through the main bundle - the
        // missing table answers the localization KEY itself (the
        // m86 convention).
        let names = items.compactMap { $0["name"] as? String }
        XCTAssertEqual(names.count, 8)
        XCTAssertEqual(
            names, ["None", "Red", "Orange", "Yellow", "Green", "Blue",
                     "Pink", "Purple"])

        // The NSNull tag 0: the [NSColor cast:] answers nil, so
        // the "color" entry NEVER sets.
        XCTAssertNil(items[0]["color"])
        XCTAssertNil(provider.color(forColorTagId: 0))

        // The swatch alpha: the binary's float-rounded 0.7 double
        // (0x4a2fe0).
        let red = items[1]["color"] as? NSColor
        XCTAssertNotNil(red)
        XCTAssertEqual(red!.redComponent, 1, accuracy: 1e-9)
        XCTAssertEqual(red!.alphaComponent, 0.699999988079071, accuracy: 1e-12)

        // The three calibrated components: tag 5 "Blue" (0,
        // 0.501960813999176, 1), tag 6 "Pink" (1, 0, 1), tag 7
        // "Purple" (0.5019607843137255, 0, 1).
        let blue = items[5]["color"] as? NSColor
        XCTAssertNotNil(blue)
        XCTAssertEqual(blue!.redComponent, 0, accuracy: 1e-9)
        XCTAssertEqual(blue!.greenComponent, 0.501960813999176, accuracy: 1e-12)
        XCTAssertEqual(blue!.blueComponent, 1, accuracy: 1e-9)

        let pink = items[6]["color"] as? NSColor
        XCTAssertNotNil(pink)
        XCTAssertEqual(pink!.redComponent, 1, accuracy: 1e-9)
        XCTAssertEqual(pink!.greenComponent, 0, accuracy: 1e-9)
        XCTAssertEqual(pink!.blueComponent, 1, accuracy: 1e-9)

        let purple = items[7]["color"] as? NSColor
        XCTAssertNotNil(purple)
        XCTAssertEqual(purple!.redComponent, 0.5019607843137255, accuracy: 1e-12)
        XCTAssertEqual(purple!.greenComponent, 0, accuracy: 1e-9)
        XCTAssertEqual(purple!.blueComponent, 1, accuracy: 1e-9)

        // Without a display provider the menu/edit entries stay
        // absent.
        XCTAssertNil(items[3]["menuImage"])
        XCTAssertNil(items[3]["editImage"])
    }

    func testTheDisplayProviderDemands() {
        let recording = RecordingDisplayProvider()
        let provider = ColorTaggingProvider.initSharedProvider(
            withDisplayProvider: recording)
        let items = provider.colorTaggingItems()

        // One menuImage and one editImage demand per tag - 8 of
        // each, the tag-0 nil swatch included (the menuImage
        // send runs on the NIL colorWithAlphaComponent result).
        XCTAssertEqual(recording.menuImageCalls, 8)
        XCTAssertEqual(recording.editImageCalls, 8)

        // The tag-0 demand carries the NIL swatch color (the
        // first call) and the item's own name re-read.
        XCTAssertNil(recording.firstMenuColor)
        XCTAssertEqual(recording.lastEditName, "Purple")

        // The images land under the measured keys.
        XCTAssertNotNil(items[0]["menuImage"])
        XCTAssertNotNil(items[0]["editImage"])
        XCTAssertNotNil(items[7]["menuImage"])
    }

    // MARK: - the tag-id lookups (0x10d0e8/0x10d18c)

    func testNameAndColorForTagId() {
        let provider = ColorTaggingProvider.initSharedProvider(
            withDisplayProvider: nil)

        // The names ride the localized keys.
        XCTAssertEqual(provider.name(forColorTagId: 0), "None")
        XCTAssertEqual(provider.name(forColorTagId: 1), "Red")
        XCTAssertEqual(provider.name(forColorTagId: 4), "Green")
        XCTAssertEqual(provider.name(forColorTagId: 5), "Blue")
        XCTAssertEqual(provider.name(forColorTagId: 6), "Pink")
        XCTAssertEqual(provider.name(forColorTagId: 7), "Purple")

        // The unsigned clamp: an id at or past the count reads
        // tag 0 - the NSNull entry whose color is absent.
        XCTAssertEqual(provider.name(forColorTagId: 8), "None")
        XCTAssertEqual(provider.name(forColorTagId: 99), "None")
        XCTAssertEqual(provider.name(forColorTagId: -3), "None")
        XCTAssertNil(provider.color(forColorTagId: 99))

        // The in-range color answers the swatch (the 0.7 alpha).
        let red = provider.color(forColorTagId: 1)
        XCTAssertNotNil(red)
        XCTAssertEqual(red!.redComponent, 1, accuracy: 1e-9)
        XCTAssertEqual(red!.alphaComponent, 0.699999988079071, accuracy: 1e-12)
    }

    // MARK: - drawSwatchForColor:inBezierPath: (0x10d230)

    func testDrawSwatchForwarding() {
        // The nil provider is the no-op.
        let empty = ColorTaggingProvider(displayProvider: nil)
        empty.drawSwatch(for: NSColor.red, in: nil)

        // The forwarding carries both arguments through
        // unchanged.
        let recording = RecordingDisplayProvider()
        let provider = ColorTaggingProvider(displayProvider: recording)
        let blue = NSColor.blue
        let path = NSBezierPath()
        provider.drawSwatch(for: blue, in: path)
        XCTAssertEqual(recording.drawSwatchCalls, 1)
        XCTAssertTrue(recording.lastDrawColor === blue)
        XCTAssertTrue(recording.lastDrawPath === path)
    }

    // MARK: - the ColorTagFilter display criterion (0x81228)

    func testColorTagFilterDisplayCriterion() {
        let recording = RecordingDisplayProvider()
        _ = ColorTaggingProvider.initSharedProvider(
            withDisplayProvider: recording)

        // Tag 5 renders the localized "Blue" through the shared
        // provider.
        let filter = ColorTagFilter.colorTagFilter(withTag: 5, operator: 0)
        XCTAssertNotNil(filter)
        XCTAssertEqual(filter!.displayCriterion, "Blue")

        // The compute walked the table TWICE per lookup
        // (nameForColorTagId:'s double colorTaggingItems call) -
        // 16 provider demands, and the +0x28 cache holds on the
        // second read.
        XCTAssertEqual(recording.menuImageCalls, 16)
        _ = filter!.displayCriterion
        XCTAssertEqual(
            recording.menuImageCalls, 16,
            "the second read answers from the +0x28 cache")

        // The clamp: an out-of-range tag renders tag 0's
        // localized None - another 16-demand compute.
        let clamped = ColorTagFilter.colorTagFilter(withTag: 99, operator: 0)
        XCTAssertEqual(clamped!.displayCriterion, "None")
        XCTAssertEqual(recording.menuImageCalls, 32)

        // setCriterion: clears the cache (the base family law) -
        // the next read recomputes through the provider.
        filter!.setCriterion(NSNumber(value: 1))
        XCTAssertEqual(filter!.displayCriterion, "Red")
        XCTAssertEqual(recording.menuImageCalls, 48)

        // A NIL criterion rides [nil integerValue] = 0.
        let nilCriterion = ColorTagFilter(
            filterKey: FilterKeys.defaultKeys().filterKeyForModelKey(
                "color_tag_index"))
        XCTAssertNotNil(nilCriterion)
        XCTAssertEqual(nilCriterion!.displayCriterion, "None")
    }
}
