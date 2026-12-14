import Foundation
import XCTest
@testable import AppCoreShared

final class WorkspaceLibraryTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        directory = root
        let previous = COWorkspaceManager.persistenceDirectoryOverride
        COWorkspaceManager.persistenceDirectoryOverride = root
        addTeardownBlock {
            COWorkspaceManager.persistenceDirectoryOverride = previous
            try FileManager.default.removeItem(at: root)
        }
    }

    func testBuiltInWorkspaceNamesLoadDistinctLayoutsWithoutUserFiles() {
        let manager = COWorkspaceManager()
        let layouts: [(String, [Int], String, Double)] = [
            ("Default", [5, 12, 7, 3, 15, 4, 8], "OrganizeToolTab", 434),
            ("Default (Legacy)", [2, 9, 7, 8, 4, 12, 8, 2, 4], "ExposureToolTab", 458),
            ("Simplified", [2, 1, 12, 4], "ExposureToolTab", 305),
            ("Wedding", [2, 1, 12, 4, 4, 4, 5, 7], "CompositionToolTab", 418),
            ("Migration", [2, 10, 21, 4, 2, 4], "ExposureToolTab", 380),
            ("Dual Monitor - Large Browser", [2, 8, 7, 4, 5, 7, 2, 4], "ExposureToolTab", 333),
            ("Dual Monitor - Large Viewer", [2, 10, 7, 8, 12, 8, 2, 4], "ExposureToolTab", 475),
            ("Film Negative", [5, 7, 8, 9, 8], "OrganizeToolTab", 434)
        ]
        for (name, counts, selected, width) in layouts {
            manager.loadWorkspace(named: name)
            let current = manager.activeWorkspace
            XCTAssertEqual(current.name, name)
            XCTAssertEqual(current.palettes.map { $0.allTools.count }, counts, name)
            XCTAssertEqual(current.selectedPaletteID, selected, name)
            XCTAssertEqual(current.sidebarWidth, width, name)
            XCTAssertTrue(current.isBundleWorkspace, name)
        }
        XCTAssertEqual(manager.systemWorkspacesAsMenu.map(\.name), layouts.map { $0.0 })
    }

    func testCopiesRoundTripBothZonesForEveryPresetAndWindow() throws {
        let manager = COWorkspaceManager()
        for title in DefaultWorkspacePresetLoader.presetNames {
            try manager.selectWorkspace(.preset(title))
            let windows = [WorkspaceWindowKind.session, .viewer, .livePreview, .culling]
            let initial = windows.map { manager.workspace(for: $0) }
            try manager.saveWorkspaceCopy(named: title + " copy")
            for before in initial {
                let after = manager.workspace(for: before.windowKind)
                let label = title + " / " + before.windowKind.rawValue
                XCTAssertEqual(after.palettes, before.palettes, label)
                XCTAssertEqual(after.selectedPaletteID, before.selectedPaletteID, label)
                XCTAssertEqual(after.sidebarWidth, before.sidebarWidth, label)
                XCTAssertEqual(after.toolbarConfiguration.itemIDs, before.toolbarConfiguration.itemIDs, label)
            }
        }
        XCTAssertEqual(COWorkspaceManager().allWorkspacesAsMenu.count, 16)
    }

    func testResumeRecoversEditsSeparatelyFromNamedLayoutAndSecondarySelection() throws {
        let manager = COWorkspaceManager()
        try manager.restoreLastWorkspace()
        XCTAssertEqual(manager.selection, .preset("Default"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
        try manager.selectWorkspace(.preset("Wedding"))
        manager.setSelectedPaletteID("FrequentToolTab", autosave: false)
        let tool = try XCTUnwrap(manager.activeWorkspace.activePalette()?.scrolledTools.first?.id)
        manager.moveTool(tool, toPinnedArea: true, autosave: false)
        manager.setToolSizeOption(2, for: tool, autosave: false)
        manager.setToolCollapsed(true, for: tool, autosave: false)
        manager.activeWorkspace.sidebarWidth = 379
        manager.activeWorkspace.chromeState.browserLabelsShown = false
        manager.activeWorkspace.chromeState.windowFrame = CGRect(x: 35, y: 27, width: 1200, height: 768)
        let viewerTab = try XCTUnwrap(manager.workspace(for: .viewer).palettes.last?.id)
        manager.setSecondaryPalette(viewerTab, for: .viewer)
        manager.setSecondaryPalette("LivePreviewToolTab", for: .livePreview)
        let initial = manager.activeWorkspace
        XCTAssertEqual(initial.selectedPaletteID, "FrequentToolTab")
        try manager.saveWorkspaceCopy(named: "  Mariage été  ")
        let file = directory.appendingPathComponent("Mariage été.plist")
        let bytes = try Data(contentsOf: file)
        let root = try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        let fixed = try XCTUnwrap(root[WorkspaceWindowKind.session.toolsKey!] as? [String: Any])
        let icons = try XCTUnwrap(fixed["customTabIcons"] as? [String: Int])
        XCTAssertEqual(icons["FrequentToolTab"], 14)
        let custom = try XCTUnwrap(fixed["customTabs"] as? [String: [Any]])
        XCTAssertTrue((custom["FrequentToolTab"]?.first as? [String])?.contains(tool) == true)
        XCTAssertEqual(manager.activeWorkspace.palettes, initial.palettes)
        XCTAssertEqual(manager.activeWorkspace.chromeState, initial.chromeState)
        manager.activeWorkspace.sidebarWidth = 352
        manager.setSelectedPaletteID("LayersToolTab")
        let reopened = COWorkspaceManager()
        try reopened.restoreLastWorkspace()
        XCTAssertEqual(reopened.selection, .file(file))
        XCTAssertEqual(reopened.activeWorkspace.sidebarWidth, 352)
        XCTAssertEqual(reopened.activeWorkspace.selectedPaletteID, "LayersToolTab")
        XCTAssertEqual(reopened.workspace(for: .viewer).selectedPaletteID, viewerTab)
        try reopened.selectWorkspace(.file(file))
        XCTAssertEqual(reopened.activeWorkspace.chromeState, initial.chromeState)
        XCTAssertEqual(reopened.activeWorkspace.toolState, initial.toolState)
        XCTAssertEqual(reopened.workspace(for: .viewer).selectedPaletteID, viewerTab)
        try reopened.selectWorkspace(.preset("Wedding"))
        XCTAssertEqual(reopened.activeWorkspace.sidebarWidth, 418)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testBadNamesMissingAndMalformedFilesDoNotChangeSelectionOrPriorCopy() throws {
        let manager = COWorkspaceManager()
        try manager.selectWorkspace(.preset("Migration"))
        try manager.saveWorkspaceCopy(named: "Studio")
        let file = directory.appendingPathComponent("Studio.plist")
        let bytes = try Data(contentsOf: file)
        let id = manager.activeWorkspace.id
        for name in [" ", "Studio", "studio", "Default", ".current", "../foo", "a:b", "a/b", "foo\nbar"] {
            XCTAssertThrowsError(try manager.saveWorkspaceCopy(named: name), name)
        }
        let missing = directory.appendingPathComponent("Absent.plist")
        XCTAssertThrowsError(try manager.selectWorkspace(.file(missing)))
        let bad = directory.appendingPathComponent("Broken.plist")
        let badBytes = Data("invalid".utf8)
        try badBytes.write(to: bad)
        XCTAssertThrowsError(try manager.selectWorkspace(.file(bad)))
        XCTAssertEqual(manager.activeWorkspace.id, id)
        XCTAssertEqual(manager.activeWorkspace.chromeState.browserMode, 2)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try Data(contentsOf: bad), badBytes)
        try manager.restoreLastWorkspace()
        XCTAssertEqual(manager.activeWorkspace.id, id)
    }

    func testBrokenResumeIsPreservedBeforeFirstWindowAutosave() throws {
        let file = directory.appendingPathComponent(".current.json")
        let bytes = Data("truncated".utf8)
        try bytes.write(to: file)
        let manager = COWorkspaceManager()
        XCTAssertThrowsError(try manager.restoreLastWorkspace())
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        manager.activeWorkspace.sidebarWidth = 390
        manager.saveWorkspace()
        manager.saveWorkspace()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let saved = files.filter { $0.lastPathComponent.hasPrefix(".recovery-") }
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(saved.first)), bytes)
        let reopened = COWorkspaceManager()
        try reopened.restoreLastWorkspace()
        XCTAssertEqual(reopened.activeWorkspace.sidebarWidth, 390)
        XCTAssertTrue(reopened.workspaceReferences.allSatisfy(\.isPreset))
    }
}
