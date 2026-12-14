import AppKit
import SwiftUI
import XCTest
import AppCoreShared
import CaptureOneUI

final class WorkspaceMenuTests: XCTestCase {
    @MainActor
    func testMenuDispatchCheckmarksAndSameNamedLegacyFile() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let previous = COWorkspaceManager.persistenceDirectoryOverride
        COWorkspaceManager.persistenceDirectoryOverride = directory
        defer {
            COWorkspaceManager.persistenceDirectoryOverride = previous
            try? FileManager.default.removeItem(at: directory)
        }
        let manager = COWorkspaceManager()
        try manager.restoreLastWorkspace()
        let controller = WorkspaceMenuController(manager: manager)
        let menu = controller.menu
        func checked() -> [WorkspaceReference] {
            menu.items.filter { $0.state == .on }.compactMap { $0.representedObject as? WorkspaceReference }
        }
        XCTAssertEqual(checked(), [.preset("Default")])
        let titles = ["Default", "Default (Legacy)", "Simplified", "Wedding", "Migration",
                      "Dual Monitor - Large Browser", "Dual Monitor - Large Viewer", "Film Negative"]
        XCTAssertEqual(menu.items.prefix(8).map(\.title), titles)
        for (index, title) in titles.enumerated() {
            menu.performActionForItem(at: index)
            XCTAssertEqual(checked(), [.preset(title)])
            XCTAssertEqual(manager.activeWorkspace.name, title)
        }
        let file = directory.appendingPathComponent("Default.coworkspace")
        let legacy = try JSONEncoder().encode(manager.activeWorkspace)
        try legacy.write(to: file)
        try manager.saveWorkspaceCopy(named: "Album")
        menu.delegate?.menuNeedsUpdate?(menu)
        guard menu.numberOfItems == 13 else { return XCTFail("Expected 13 menu items, got \(menu.numberOfItems)") }
        XCTAssertTrue(menu.items[8].isSeparatorItem)
        XCTAssertEqual(menu.items[9...10].map(\.title), ["Album", "Default"])
        XCTAssertTrue(menu.items[11].isSeparatorItem)
        XCTAssertEqual(menu.items.last?.title, "Save Workspace…")
        menu.performActionForItem(at: 10)
        XCTAssertEqual(checked(), [.file(file)])
        XCTAssertEqual(manager.activeWorkspace.palettes.count, 5)
        manager.setSelectedPaletteID("NegativeScanToolTab")
        menu.performActionForItem(at: 0)
        XCTAssertEqual(checked(), [.preset("Default")])
        XCTAssertEqual(manager.activeWorkspace.palettes.count, 7)
        XCTAssertEqual(try Data(contentsOf: file), legacy)
    }

    @MainActor
    func testNativeToolbarForEveryPresetIncludesWorkingExposureWarning() throws {
        let app = NSApplication.shared
        let commands = AppCommandCenter.shared
        let saved = commands.showExposureWarning
        let stored = UserDefaults.standard.object(forKey: "ExposureWarningsEnabled")
        defer {
            commands.showExposureWarning = saved
            UserDefaults.standard.set(stored, forKey: "ExposureWarningsEnabled")
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 800),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        for name in DefaultWorkspacePresetLoader.presetNames {
            let layout = try DefaultWorkspacePresetLoader(presetNamed: name).makeWorkspace(windowKind: .session)
            let toolbar = CONativeToolbar(configuration: layout.toolbarConfiguration, commands: commands)
            window.toolbar = toolbar
            let expected = toolbar.toolbarDefaultItemIdentifiers(toolbar)
            XCTAssertEqual(toolbar.items.map(\.itemIdentifier), expected, name)
            XCTAssertEqual(expected.count, name == "Wedding" ? 20 : (name == "Migration" ? 22 : 21), name)
            XCTAssertEqual(expected.prefix(2).map(\.rawValue), ["Import", "Export"], name)
            let item = try XCTUnwrap(toolbar.items.first { $0.itemIdentifier.rawValue == "ExposureWarning" }, name)
            let prior = commands.showExposureWarning
            XCTAssertTrue(app.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
            XCTAssertEqual(commands.showExposureWarning, !prior)
        }
    }

    @MainActor
    func testLeavingAnUntouchedKelvinFieldDoesNotRoundOrCommitTheVariant() throws {
        _ = NSApplication.shared
        var writes: [Float] = []
        let binding = Binding<Float>(get: { writes.last ?? 5100.375 }, set: { writes.append($0) })
        let host = NSHostingView(rootView: COToolValueSlider(label: "Kelvin", value: binding,
                                                            range: 2000...50000, decimalPlaces: 0))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 360, height: 50),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.orderOut(nil) }
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
        func findField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for child in view.subviews {
                if let field = findField(in: child) { return field }
            }
            return nil
        }
        window.makeKeyAndOrderFront(nil)
        settle()
        let field = try XCTUnwrap(findField(in: host))
        XCTAssertTrue(window.makeFirstResponder(field))
        settle()
        XCTAssertTrue(window.makeFirstResponder(nil))
        settle()
        XCTAssertEqual(writes, [], "Closing a panel must preserve the fractional value")
        XCTAssertTrue(window.makeFirstResponder(field))
        settle()
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("5321", replacementRange: editor.selectedRange())
        settle()
        XCTAssertTrue(window.makeFirstResponder(nil))
        settle()
        XCTAssertEqual(writes, [5321])
    }
}
