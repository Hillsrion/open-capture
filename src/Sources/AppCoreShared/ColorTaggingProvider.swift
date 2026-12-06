import AppKit
import Foundation

/// The measured ColorTaggingProvider (milestone 88 - the class
/// struct 0x670f00, super NSObject, instanceSize 16): the
/// color-tag singleton the ColorTagFilter display criterion and
/// the tag UI ride. The measured ivar: _displayProvider +0x8
/// (the property typed <ColorTaggingDisplayProviderProtocol>,
/// the storeStrong accessor pair 0x10d240/0x10d248).
///
/// The measured display-provider demands in use (the protocol's
/// three sends): menuImageForColor: (0x4569c0),
/// editImageForColor:name: (0x4489e0) and
/// drawSwatchForColor:inBezierPath: (0x4487c0).
@objc public protocol ColorTaggingDisplayProvider: AnyObject {
    func menuImage(for color: NSColor?) -> NSImage?

    func editImage(for color: NSColor?, name: String?) -> NSImage?

    func drawSwatch(for color: NSColor?, in bezierPath: NSBezierPath?)
}

public final class ColorTaggingProvider: NSObject {
    /// Measured _displayProvider (the ivar +0x8): the protocol
    /// object the items table asks for the menu/edit images.
    public var displayProvider: ColorTaggingDisplayProvider?

    /// Measured +shared (0x10ca1c): the global slot 0x68e030 -
    /// nil until +initSharedProviderWithDisplayProvider:
    /// installs the singleton (the slot store at 0x10ca0c).
    private static var sharedProvider: ColorTaggingProvider?

    /// Measured +shared (0x10ca1c): the raw slot load - the
    /// uninstalled state answers nil.
    public static func shared() -> ColorTaggingProvider? {
        sharedProvider
    }

    /// Measured +initSharedProviderWithDisplayProvider:
    /// (0x10c9cc): alloc initWithDisplayProvider: then the slot
    /// store - the answer is the new instance.
    public static func initSharedProvider(
        withDisplayProvider provider: ColorTaggingDisplayProvider?
    ) -> ColorTaggingProvider {
        let instance = ColorTaggingProvider(displayProvider: provider)
        sharedProvider = instance
        return instance
    }

    /// Measured -initWithDisplayProvider: (0x10ca28): the super
    /// init (the msgSendSuper over the NSObject classref
    /// 0x66a000+0xe38) then the +0x8 storeStrong - a nil provider
    /// is the legal empty state.
    public init(displayProvider: ColorTaggingDisplayProvider? = nil) {
        self.displayProvider = displayProvider
        super.init()
    }

    /// Measured -colorTaggingItems (0x10caa0): the fresh 8-entry
    /// table rebuilt on every call. The measured color array (the
    /// arrayWithObjects:count:8 at 0x10cbe8): the NSNull tag 0,
    /// then the four system colors red/orange/yellow/green, then
    /// the three calibrated components - tag 5 "Blue" (0,
    /// 0.501960813999176, 1, 1 - the green component is the
    /// binary's float-rounded 128/255 double at 0x4a2fd0), tag 6
    /// "Pink" (1, 0, 1, 1) and tag 7 "Purple" (0.5019607843137255,
    /// 0, 1, 1 - the pure double 128/255 at 0x4a2fd8). The names
    /// localize through the main bundle with the empty-string
    /// fallback (localizedStringForKey:value:@"" table:nil, the
    /// CFStrings None/Red/Orange/Yellow/Green/Blue/Pink/Purple).
    ///
    /// The per-index loop (0x10cebc..0x10d080): the fresh
    /// [NSMutableDictionary dictionary] (the classref 0x6697e0)
    /// takes "name" (the CFString 0x5d1f40) from the names array,
    /// then [NSColor cast:] over the color and the
    /// colorWithAlphaComponent: 0.7 (the float-rounded double
    /// 0.699999988079071 at 0x4a2fe0) under "color" (0x5e64e0) -
    /// the NSNull tag 0 casts to nil and its color entry NEVER
    /// sets. A display provider contributes "menuImage"
    /// (0x5e6500, the menuImageForColor: send over the SWATCH
    /// color - nil for tag 0) and "editImage" (0x5e6520, the
    /// editImageForColor:name: send over the swatch color and the
    /// item's own "name" re-read). Every item joins as a [dict
    /// copy] and the answer is the [items copy] (0x10d084).
    public func colorTaggingItems() -> [[String: Any]] {
        let colors: [Any] = [
            NSNull(),
            NSColor.red,
            NSColor.orange,
            NSColor.yellow,
            NSColor.green,
            NSColor(
                red: 0, green: 0.501960813999176, blue: 1, alpha: 1),
            NSColor(red: 1, green: 0, blue: 1, alpha: 1),
            NSColor(
                red: 0.5019607843137255, green: 0, blue: 1, alpha: 1),
        ]
        let names = [
            "None", "Red", "Orange", "Yellow", "Green", "Blue",
            "Pink", "Purple",
        ].map {
            Bundle.main.localizedString(forKey: $0, value: "", table: nil)
        }
        var items: [[String: Any]] = []
        for index in 0..<colors.count {
            var item: [String: Any] = [:]
            item["name"] = names[index]
            let swatch = (colors[index] as? NSColor)?
                .withAlphaComponent(0.699999988079071)
            if let swatch {
                item["color"] = swatch
            }
            if let provider = displayProvider {
                item["menuImage"] = provider.menuImage(for: swatch)
                let name = item["name"] as? String
                item["editImage"] = provider.editImage(
                    for: swatch, name: name)
            }
            items.append(item)
        }
        return items
    }

    /// Measured -nameForColorTagId: (0x10d0e8): the double
    /// colorTaggingItems call (the count first, then the item) -
    /// the unsigned clamp (the csel at 0x10d124) reads tag 0 for
    /// an id at or past the count, and the answer is the item's
    /// "name" entry.
    public func name(forColorTagId id: Int) -> String? {
        let count = colorTaggingItems().count
        let index = (id >= 0 && id < count) ? id : 0
        return colorTaggingItems()[index]["name"] as? String
    }

    /// Measured -colorForColorTagId: (0x10d18c): the same double
    /// call and clamp over the item's "color" entry - ABSENT for
    /// the NSNull tag 0 (the cast answers nil and the entry never
    /// sets), so both tag 0 and an out-of-range id answer nil.
    public func color(forColorTagId id: Int) -> NSColor? {
        let count = colorTaggingItems().count
        let index = (id >= 0 && id < count) ? id : 0
        return colorTaggingItems()[index]["color"] as? NSColor
    }

    /// Measured -drawSwatchForColor:inBezierPath: (0x10d230): the
    /// pure provider forwarding - the nil provider is the no-op
    /// (the cbz at 0x10d234), the arguments carry through
    /// unchanged.
    public func drawSwatch(
        for color: NSColor?, in bezierPath: NSBezierPath?
    ) {
        displayProvider?.drawSwatch(for: color, in: bezierPath)
    }
}
