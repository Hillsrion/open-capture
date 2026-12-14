import XCTest
import CryptoKit
import SwiftUI
@testable import CaptureOneUI
import AppCoreShared
import DataCore

final class ToolRegistryTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        // Mounting an inspector runs its onAppear handlers, including
        // workspace autosave. Keep the whole test on a disposable workspace.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let previous = COWorkspaceManager.persistenceDirectoryOverride
        COWorkspaceManager.persistenceDirectoryOverride = directory
        let workspace = COWorkspaceManager.shared.activeWorkspace
        addTeardownBlock {
            COWorkspaceManager.shared.activeWorkspace = workspace
            COWorkspaceManager.persistenceDirectoryOverride = previous
            try FileManager.default.removeItem(at: directory)
        }
        COWorkspaceManager.shared.activeWorkspace = try DefaultWorkspacePresetLoader()
            .makeWorkspace(windowKind: .session, name: "RegistryFixture")
    }

    @MainActor
    func testSupportMatchesMountedToolsInDefaultWorkspaces() throws {
        let commands = AppCommandCenter.shared
        let settings = commands.importer.settings
        let interval = commands.timeBasedGroupingInterval
        defer {
            commands.importer.settings = settings
            commands.timeBasedGroupingInterval = interval
        }
        let loader = DefaultWorkspacePresetLoader()
        let context = makeContext()
        XCTAssertNotNil(context.adjustmentController.currentVariant)
        var tools = Set<String>()
        var unavailable = Set<String>()
        for kind in [WorkspaceWindowKind.session, .viewer, .livePreview, .culling] {
            let visible = try loader.makeWorkspace(windowKind: kind).palettes
            let palettes = try loader.allPalettes(for: kind)
            XCTAssertEqual(palettes.prefix(visible.count).map(\.id), visible.map(\.id))
            XCTAssertFalse(palettes.isEmpty, kind.rawValue)
            for config in palettes.flatMap({ $0.allTools }) {
                tools.insert(config.id)
                let view = makeView(config, context: context)
                let pending = try unavailableIDs(in: view)
                if !pending.isEmpty { unavailable.insert(config.id) }
                let location = kind.rawValue + " / " + config.id
                switch ToolRegistry.support(for: config.id) {
                case .implemented, .adapter:
                    XCTAssertTrue(pending.isEmpty, location + " renders " + pending.sorted().joined(separator: ", "))
                case .unavailable:
                    XCTAssertEqual(pending, [config.id], location)
                }
            }
        }
        XCTAssertTrue(tools.isSuperset(of: ["Library", "CameraFocus", "Levels", "FaceFocus",
                                            "LivePreviewInfoTool", "OutputAdjustments", "ExportProcess"]))
        XCTAssertEqual(tools.count, 75)
        XCTAssertTrue(tools.isSuperset(of: ["RetouchFaceSkin", "RetouchSelector", "RetouchEyeBrightening",
                                            "RetouchTeethWhitening", "LCC"]))
        XCTAssertEqual(unavailable, ["CameraFocus", "LivePreviewAdjustments", "LivePreviewComposition",
                                     "LivePreviewInfoTool", "LCC", "RetouchSelector"])
        let directory = try XCTUnwrap(COWorkspaceManager.persistenceDirectoryOverride)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [],
                       "Opening an inspector must not save the workspace")
        print("Workspace tools", tools.count, "pending", unavailable.sorted())
    }

    @MainActor
    func testAllBundledPalettesAndAdditionalToolsBeyondDefault() throws {
        var rows: [String] = []
        var ids = Set<String>()
        var baseline = Set<String>()
        for name in DefaultWorkspacePresetLoader.presetNames {
            let loader = try DefaultWorkspacePresetLoader(presetNamed: name)
            for kind in [WorkspaceWindowKind.session, .viewer, .livePreview, .culling] {
                let key = try XCTUnwrap(kind.toolsKey)
                for palette in try loader.allPalettes(for: kind) {
                    let fixed = palette.fixedTools.map(\.id).joined(separator: ",")
                    let scrolled = palette.scrolledTools.map(\.id).joined(separator: ",")
                    rows.append([name, key, palette.id, fixed, scrolled].joined(separator: "|"))
                    ids.formUnion(palette.allTools.map(\.id))
                }
            }
            if name == "Default" { baseline = ids }
        }
        let bytes = Data(rows.sorted().joined(separator: "\n").utf8)
        XCTAssertEqual(rows.count, 213)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                       "9fcc42492eb3d5cb69f3571ba60a6dc624124336b5bb78f7701b6bfea1b24d27")
        XCTAssertEqual(ids.count, 79)
        let additional = ids.subtracting(baseline)
        XCTAssertEqual(additional, ["Process", "CaptureOneLive", "LivePreviewFocusMeterTool", "ImageServer"])
        let context = makeContext()
        var pending = Set<String>()
        for id in additional {
            let view = makeView(ToolConfiguration(id: id), context: context)
            pending.formUnion(try unavailableIDs(in: view))
        }
        XCTAssertEqual(pending, ["LivePreviewFocusMeterTool", "ImageServer"])
        let directory = try XCTUnwrap(COWorkspaceManager.persistenceDirectoryOverride)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    @MainActor
    func testRetouchHeadersResetOnlyTheirOwnValues() throws {
        let controller = AdjustmentToolController.shared
        let previous = controller.currentVariant
        defer { controller.bind(to: previous) }
        let context = makeContext()
        let variant = try XCTUnwrap(context.adjustmentController.currentVariant)
        controller.bind(to: variant)
        controller.exposure = 0.75
        controller.cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        controller.retouchTeethBrightness = 35
        controller.retouchTeethDesaturation = 41
        controller.retouchEyesLeftIris = 22
        controller.retouchEyesBothSclera = 18
        controller.retouchEyesRightSclera = 19
        controller.darkCirclesAmount = 27
        controller.faceSculptingContouring = 12
        controller.flushPendingAdjustments()
        let crop = controller.cropRect
        let commands = AppCommandCenter.shared
        commands.resetTool("RetouchTeethWhitening")
        XCTAssertEqual(controller.retouchTeethBrightness, 0)
        XCTAssertEqual(controller.retouchTeethDesaturation, 0)
        XCTAssertEqual(controller.retouchEyesLeftIris, 22)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(controller.retouchTeethBrightness, 35)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(controller.retouchTeethBrightness, 0)
        commands.resetTool("RetouchEyeBrightening")
        XCTAssertEqual(controller.retouchEyesLeftIris, 0)
        XCTAssertEqual(controller.retouchEyesBothSclera, 0)
        XCTAssertEqual(controller.retouchEyesRightSclera, 0)
        XCTAssertEqual(controller.darkCirclesAmount, 27)
        commands.resetTool("RetouchFaceSkin")
        XCTAssertEqual(controller.darkCirclesAmount, 0)
        XCTAssertEqual(controller.faceSculptingContouring, 0)
        commands.resetTool("RetouchSelector")
        commands.resetTool("LCC")
        XCTAssertEqual(controller.exposure, 0.75)
        XCTAssertEqual(controller.cropRect, crop)
    }

    @MainActor
    func testRetouchPaletteFitsMinimumInspectorWidth() throws {
        let context = makeContext()
        let workspace = COWorkspaceManager.shared
        workspace.setSelectedPaletteID("RetouchingToolTab", autosave: false)
        let palette = try XCTUnwrap(workspace.activeWorkspace.activePalette())
        XCTAssertEqual(palette.id, "RetouchingToolTab")
        for config in palette.allTools {
            let controller = NSHostingController(rootView: makeView(config, context: context))
            let size = controller.sizeThatFits(in: CGSize(width: 200, height: 500))
            XCTAssertLessThanOrEqual(size.width, 200, config.id)
            XCTAssertGreaterThan(size.height, 24, config.id)
        }
    }

    @MainActor
    func testRetouchControlsMountWithBothSavedAndCurrentIdentifiers() throws {
        let context = makeContext()
        for id in ["RetouchTeethWhitening", "RetouchTeeth", "RetouchEyeBrightening", "RetouchEyes"] {
            XCTAssertNotEqual(ToolRegistry.support(for: id), .unavailable)
            XCTAssertTrue(try unavailableIDs(in: makeView(.init(id: id), context: context)).isEmpty, id)
        }
    }

    @MainActor
    func testNestedFallbackSurvivesTypeErasure() throws {
        let nested = AnyView(VStack {
            AnyView(UnavailableToolView(toolID: "First"))
            UnavailableToolView(toolID: "Second")
        })
        XCTAssertEqual(try unavailableIDs(in: nested), ["First", "Second"])
        XCTAssertTrue(try unavailableIDs(in: AnyView(Text("Restoration pending"))).isEmpty)
        let unknown = ToolConfiguration(id: "UnknownTool")
        XCTAssertEqual(ToolRegistry.support(for: unknown.id), .unavailable)
        XCTAssertEqual(try unavailableIDs(in: makeView(unknown, context: makeContext())), [unknown.id])
    }

    @MainActor
    func testMissingSelectionDoesNotImplyMissingImplementation() throws {
        let context = makeContext()
        for id in ["Annotations", "LocalAdjustments"] {
            XCTAssertTrue(try unavailableIDs(in: makeView(.init(id: id), context: context)).isEmpty, id)
        }
        context.adjustmentController.bind(to: nil)
        for id in ["Annotations", "LocalAdjustments"] {
            XCTAssertTrue(try unavailableIDs(in: makeView(.init(id: id), context: context)).isEmpty, id)
        }
    }

    @MainActor
    private func unavailableIDs(in view: AnyView) throws -> Set<String> {
        // The extra value forces an observable first delivery even for
        // working tools. A missing render must never count as a pass.
        let marker = "mounted"
        var observation: Set<String>?
        let root = view
            .transformPreference(UnavailableToolIDs.self) { $0.insert(marker) }
            .onPreferenceChange(UnavailableToolIDs.self) { observation = $0 }
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 600)
        host.layoutSubtreeIfNeeded()
        let value = try XCTUnwrap(observation)
        XCTAssertTrue(value.contains(marker))
        return value.subtracting([marker])
    }

    @MainActor
    private func makeView(_ config: ToolConfiguration, context: Context) -> AnyView {
        ToolRegistry.view(for: config.id, context: ToolRegistryContext(
            config: config, adjustmentController: context.adjustmentController,
            session: context.session, recipeManager: context.recipeManager,
            batchQueue: context.batchQueue, keywordCache: context.keywordCache
        ))
    }

    @MainActor
    func testOpeningFiltersRestoresSettingsWithoutRewritingTheWorkspace() throws {
        let manager = COWorkspaceManager.shared
        let directory = try XCTUnwrap(COWorkspaceManager.persistenceDirectoryOverride)
        let file = directory.appendingPathComponent("RegistryFixture.coworkspace")
        let config = ToolConfiguration(id: "ImporterFilters")
        let importer = POImporter()
        let panel = ImporterFiltersToolView(config: config, importer: importer)
        _ = try unavailableIDs(in: AnyView(panel))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        manager.setToolStateValue("false", toolID: config.id, key: "includeRAW", autosave: false)
        manager.setToolStateValue("true", toolID: config.id, key: "includeVideo", autosave: false)
        manager.setToolStateValue("2", toolID: config.id, key: "duplicateHandling", autosave: false)
        manager.setToolStateValue("unchanged", toolID: "Other", key: "marker")
        let bytes = try Data(contentsOf: file)
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        for _ in 0..<2 {
            _ = try unavailableIDs(in: AnyView(panel))
            XCTAssertFalse(importer.settings.includeRAW)
            XCTAssertTrue(importer.settings.includeVideo)
            XCTAssertEqual(importer.settings.duplicateHandling, .rename)
        }
        panel.filter(.includeRAW).wrappedValue = false
        panel.duplicateHandling.wrappedValue = .rename
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date)
        panel.filter(.includeVideo).wrappedValue = false
        panel.duplicateHandling.wrappedValue = .skip
        manager.loadWorkspace(named: "RegistryFixture")
        let reopened = POImporter()
        reopened.settings.includeVideo = true
        reopened.settings.duplicateHandling = .rename
        _ = try unavailableIDs(in: AnyView(ImporterFiltersToolView(config: config, importer: reopened)))
        XCTAssertFalse(reopened.settings.includeRAW)
        XCTAssertFalse(reopened.settings.includeVideo)
        XCTAssertEqual(reopened.settings.duplicateHandling, .skip)
        XCTAssertEqual(manager.toolStateValue(toolID: "Other", key: "marker"), "unchanged")
    }

    @MainActor
    func testFilterEditRescansButMountAndDuplicatePolicyKeepTheCurrentPicks() async throws {
        let manager = COWorkspaceManager.shared
        let directory = try XCTUnwrap(COWorkspaceManager.persistenceDirectoryOverride)
        let folder = directory.appendingPathComponent("Capture", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for name in ["a.CR3", "b.jpg", "c.tif", "d.mov", "notes.txt"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let importer = POImporter()
        let config = ToolConfiguration(id: "ImporterFilters")
        let panel = ImporterFiltersToolView(config: config, importer: importer)
        func checkScan(_ names: Set<String>) async throws {
            for _ in 0..<200 {
                if case .idle = importer.status { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            guard case .idle = importer.status else { return XCTFail("Scan did not complete") }
            XCTAssertEqual(Set(importer.discoveredURLs.map(\.lastPathComponent)), names)
            XCTAssertEqual(importer.pickedState.count, names.count)
        }
        importer.scanSource(url: folder)
        try await checkScan(["a.CR3", "b.jpg", "c.tif"])
        importer.pickedState.setPicked(false, for: folder.appendingPathComponent("b.jpg"))
        manager.setToolStateValue("false", toolID: config.id, key: "includeRAW", autosave: false)
        _ = try unavailableIDs(in: AnyView(panel))
        XCTAssertTrue(importer.settings.includeRAW)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("RegistryFixture.coworkspace").path))
        panel.duplicateHandling.wrappedValue = .rename
        guard case .idle = importer.status else { return XCTFail("Unexpected scan") }
        XCTAssertEqual(importer.settings.duplicateHandling, .rename)
        XCTAssertEqual(importer.pickedState.count, 2)
        XCTAssertFalse(importer.pickedState.isPicked(folder.appendingPathComponent("b.jpg")))
        panel.filter(.includeRAW).wrappedValue = false
        try await checkScan(["b.jpg", "c.tif"])
        panel.filter(.includeVideo).wrappedValue = true
        try await checkScan(["b.jpg", "c.tif", "d.mov"])
        panel.filter(.includeJPEG).wrappedValue = false
        panel.filter(.includeTIFF).wrappedValue = false
        try await checkScan(["d.mov"])
    }

    private typealias Context = (
        adjustmentController: AdjustmentToolController,
        session: SessionBase,
        recipeManager: OutputRecipeManager,
        batchQueue: BatchQueue,
        keywordCache: DocumentKeywordCache
    )

    @MainActor
    private func makeContext() -> Context {
        let objectContext = ObjectContext()
        let session = SessionBase(documentUUID: "workspace-registry-tests", type: 0, context: objectContext)
        let image = ImageBase(imageUUID: "img", path: "/tmp/test.raw", context: objectContext)
        let variant = VariantBase(variantUUID: "var", image: image, context: objectContext)
        variant.mcVariant = MCVariant(dictionary: [:])

        let controller = AdjustmentToolController()
        controller.bind(to: variant)

        return (
            adjustmentController: controller,
            session: session,
            recipeManager: OutputRecipeManager.defaultManager(),
            batchQueue: BatchQueue(),
            keywordCache: DocumentKeywordCache(session: session)
        )
    }
}
