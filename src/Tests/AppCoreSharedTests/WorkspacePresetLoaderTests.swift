import XCTest
import CryptoKit
import AppCoreShared
import DataCore

final class WorkspacePresetLoaderTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let previous = WorkspaceManager.persistenceDirectoryOverride
        WorkspaceManager.persistenceDirectoryOverride = directory
        let saved = WorkspaceManager.shared.activeWorkspace
        addTeardownBlock {
            WorkspaceManager.shared.activeWorkspace = saved
            WorkspaceManager.persistenceDirectoryOverride = previous
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testSessionWorkspaceMatchesDecompiledTabOrder() throws {
        let workspace = try DefaultWorkspacePresetLoader().makeWorkspace(windowKind: .session)

        XCTAssertEqual(
            workspace.palettes.map(\.id),
            [
                "OrganizeToolTab",
                "CaptureToolTab",
                "LensToolTab",
                "SettingsToolTab",
                "ExposureToolTab",
                "RetouchingToolTab",
                "DetailsToolTab"
            ]
        )
        XCTAssertEqual(workspace.selectedPaletteID, "OrganizeToolTab")
        XCTAssertEqual(workspace.sidebarWidth, 434)
        let retouch = try XCTUnwrap(workspace.palettes.first { $0.id == "RetouchingToolTab" })
        XCTAssertEqual(retouch.name, "Retouch")
        XCTAssertEqual(retouch.fixedTools.map(\.id), ["RetouchSelector"])
        XCTAssertEqual(retouch.scrolledTools.map(\.id),
                       ["RetouchFaceSkin", "RetouchTeethWhitening", "RetouchEyeBrightening"])
    }

    func testVisibleAndHiddenToolsMatchAllFourWindowsOf167() throws {
        let loader = DefaultWorkspacePresetLoader()
        var rows: [String] = []
        for kind in [WorkspaceWindowKind.session, .viewer, .livePreview, .culling] {
            let key = try XCTUnwrap(kind.toolsKey)
            let palettes = try loader.allPalettes(for: kind)
            for palette in palettes {
                let fixed = palette.fixedTools.map(\.id).joined(separator: ",")
                let scrolled = palette.scrolledTools.map(\.id).joined(separator: ",")
                rows.append([key, palette.id, fixed, scrolled].joined(separator: "|"))
                XCTAssertFalse(palette.name.hasSuffix("ToolTab"), palette.id)
            }
        }
        XCTAssertEqual(rows.count, 30)
        // Independently enumerate the original 16.7.4.24 plist, including
        // palettes found only under .tools.scrolled. See tool_registry.md.
        let bytes = Data(rows.sorted().joined(separator: "\n").utf8)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                       "19e241b678eb0fff8b55f568bc4dfbed8656e30eb072140fb1511f1939fc1c14")
    }

    func testCustomSixTabWorkspaceSurvivesBundledPresetChange() throws {
        let manager = WorkspaceManager.shared
        var old = try DefaultWorkspacePresetLoader().makeWorkspace(windowKind: .session, name: "Custom")
        old.palettes.removeAll { $0.id == "RetouchingToolTab" }
        old.palettes.swapAt(0, 3)
        old.sidebarWidth = 362
        old.chromeState.selectedToolPaletteID = "ExposureToolTab"
        manager.activeWorkspace = old
        manager.moveTool("ColorBalance", toPinnedArea: true, autosave: false)
        manager.setToolStateValue("2", toolID: "Levels", key: "selectedLevelsType")
        let original = manager.activeWorkspace
        let file = try XCTUnwrap(WorkspaceManager.persistenceDirectoryOverride)
            .appendingPathComponent("Custom.coworkspace")
        let bytes = try Data(contentsOf: file)
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        func modificationDate() throws -> Date? {
            try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        }
        XCTAssertEqual(try modificationDate(), date)
        manager.activeWorkspace = WorkspaceManager.createDefaultWorkspace()
        XCTAssertEqual(manager.activeWorkspace.palettes.count, 7)
        manager.loadWorkspace(named: "Custom")
        XCTAssertEqual(manager.activeWorkspace.id, original.id)
        XCTAssertEqual(manager.activeWorkspace.palettes.count, 6)
        XCTAssertEqual(manager.activeWorkspace.palettes, original.palettes)
        XCTAssertEqual(manager.activeWorkspace.chromeState, original.chromeState)
        XCTAssertEqual(manager.toolStateValue(toolID: "Levels", key: "selectedLevelsType"), "2")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try modificationDate(), date)
    }

    func testSessionWorkspacePreservesFixedVsScrolledTools() throws {
        let workspace = try DefaultWorkspacePresetLoader().makeWorkspace(windowKind: .session)
        let organize = try XCTUnwrap(workspace.palettes.first(where: { $0.id == "OrganizeToolTab" }))
        let exposure = try XCTUnwrap(workspace.palettes.first(where: { $0.id == "ExposureToolTab" }))

        XCTAssertEqual(organize.fixedTools.map(\.id), ["Library"])
        XCTAssertEqual(organize.scrolledTools.map(\.id), ["MetadataFilters", "Keywords", "KeywordLibrary", "Metadata"])

        XCTAssertEqual(exposure.fixedTools.map(\.id), ["Histogram", "LocalAdjustments"])
        XCTAssertEqual(
            exposure.scrolledTools.map(\.id),
            [
                "StyleBrushes",
                "MatchLook",
                "WhiteBalance",
                "Exposure",
                "ShadowHighlight",
                "Levels",
                "Curves",
                "SelectiveColorControl",
                "ColorBalance",
                "BlackAndWhite",
                "Clarity",
                "Dehaze",
                "Vignetting"
            ]
        )
    }

    func testOtherPresetWindowsLoadWithExpectedPalettes() throws {
        let loader = DefaultWorkspacePresetLoader()

        XCTAssertEqual(
            try loader.makeWorkspace(windowKind: .viewer).palettes.map(\.id),
            [
                "QuickToolTab",
                "ExposureToolTab",
                "ColorToolTab",
                "CompositionToolTab",
                "DetailsToolTab",
                "SettingsToolTab",
                "MetaDataToolTab"
            ]
        )
        XCTAssertEqual(
            try loader.makeWorkspace(windowKind: .livePreview).palettes.map(\.id),
            ["LivePreviewToolTab", "CaptureToolTab"]
        )
        XCTAssertEqual(
            try loader.makeWorkspace(windowKind: .culling).palettes.map(\.id),
            ["CullingWindowToolTab"]
        )
    }

    func testSelectedPalettePersistsAcrossWorkspaceSaveLoad() {
        let manager = WorkspaceManager.shared
        manager.activeWorkspace = WorkspaceManager.createWorkspace(windowKind: .session, name: "WorkspaceSelectionPersistence")
        manager.setSelectedPaletteID("ExposureToolTab", autosave: false)
        manager.saveWorkspace()

        manager.activeWorkspace = WorkspaceManager.createDefaultWorkspace()
        manager.loadWorkspace(named: "WorkspaceSelectionPersistence")

        XCTAssertEqual(manager.activeWorkspace.selectedPaletteID, "ExposureToolTab")
    }

    func testToolStateFallsBackToPresetDefaultValues() throws {
        let workspace = try DefaultWorkspacePresetLoader().makeWorkspace(windowKind: .session)
        XCTAssertEqual(
            workspace.defaultToolStateValue(toolID: "Levels", key: "selectedLevelsType")?.stringValue,
            "0"
        )
    }

    func testWorkspaceManagerCanMoveAndResizeToolsWithinActivePalette() throws {
        let manager = WorkspaceManager.shared
        manager.activeWorkspace = WorkspaceManager.createWorkspace(windowKind: .session, name: "WorkspaceToolMutation")
        manager.setSelectedPaletteID("ExposureToolTab", autosave: false)

        manager.moveTool("ColorBalance", toPinnedArea: true, autosave: false)
        manager.setToolSizeOption(3, for: "ColorBalance", autosave: false)

        let palette = try XCTUnwrap(manager.activeWorkspace.activePalette())
        XCTAssertTrue(palette.fixedTools.contains(where: { $0.id == "ColorBalance" }))
        XCTAssertEqual(
            palette.fixedTools.first(where: { $0.id == "ColorBalance" })?.sizeOption,
            3
        )
    }
}
