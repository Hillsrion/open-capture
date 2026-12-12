import XCTest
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
        XCTAssertEqual(unavailable, ["CameraFocus", "LivePreviewAdjustments", "LivePreviewComposition",
                                     "LivePreviewInfoTool", "OutputAdjustments", "ExportProcess"])
        let directory = try XCTUnwrap(COWorkspaceManager.persistenceDirectoryOverride)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [],
                       "Opening an inspector must not save the workspace")
        print("Workspace tools", tools.count, "pending", unavailable.sorted())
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
