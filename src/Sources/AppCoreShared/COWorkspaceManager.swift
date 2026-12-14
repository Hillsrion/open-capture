import Foundation
import Combine

/// Reconstructed manager for workspace presets and persistence (WS-101).
public class COWorkspaceManager: ObservableObject, Codable {
    public static let shared = COWorkspaceManager()
    public static var persistenceDirectoryOverride: URL?

    @Published public var activeWorkspace: Workspace
    @Published public var allWorkspaces: [Workspace] = []
    
    public var systemWorkspacesAsMenu: [Workspace] {
        return allWorkspaces.filter { $0.isBundleWorkspace }
    }

    public var allWorkspacesAsMenu: [Workspace] {
        systemWorkspacesAsMenu + workspaceReferences.filter { !$0.isPreset }.compactMap {
            try? library.load($0).session
        }
    }

    private var library: WorkspaceLibrary { WorkspaceLibrary(override: Self.persistenceDirectoryOverride) }
    private var document: WorkspaceDocument?
    private var unreadableDirectory: URL?
    @Published public private(set) var selection: WorkspaceReference?
    public var workspaceReferences: [WorkspaceReference] { library.references }

    package init() {
        self.activeWorkspace = Self.createDefaultWorkspace()
        self.allWorkspaces = DefaultWorkspacePresetLoader.presetNames.compactMap {
            try? DefaultWorkspacePresetLoader(presetNamed: $0).makeWorkspace(windowKind: .session)
        }
    }

    /// Called once by the application, never implicitly by mounting an inspector.
    public func restoreLastWorkspace() throws {
        do {
            try apply(library.resume() ?? library.load(.preset("Default")))
            unreadableDirectory = nil
        } catch {
            unreadableDirectory = library.directory
            throw error
        }
    }

    /// The first frame notification after a failed launch can request a save.
    /// Keep the original bytes before allowing any replacement, even then.
    private func protectUnreadableState() throws {
        if unreadableDirectory == library.directory {
            try library.preserveResumeFile()
            unreadableDirectory = nil
        }
    }

    public func selectWorkspace(_ reference: WorkspaceReference) throws {
        let next = try library.load(reference)
        try protectUnreadableState()
        try library.remember(next)
        apply(next)
    }

    public func saveWorkspaceCopy(named name: String) throws {
        try protectUnreadableState()
        let copy = try library.saveCopy(try currentDocument(), named: name)
        try library.remember(copy)
        apply(copy)
    }

    public func workspace(for kind: WorkspaceWindowKind) -> Workspace {
        if kind == .session { return activeWorkspace }
        return document?.secondary[kind] ?? Self.createWorkspace(windowKind: kind)
    }

    public func setSecondaryPalette(_ identifier: String, for kind: WorkspaceWindowKind) {
        guard kind != .session, var current = try? currentDocument(),
              var secondary = current.secondary[kind],
              secondary.palettes.contains(where: { $0.id == identifier }) else { return }
        secondary.chromeState.selectedToolPaletteID = identifier
        current.secondary[kind] = secondary
        objectWillChange.send()
        document = current
        saveWorkspace()
    }

    private func currentDocument() throws -> WorkspaceDocument {
        var current: WorkspaceDocument
        if let document, document.session.id == activeWorkspace.id {
            current = document
        } else {
            current = try WorkspaceDocument(reference: .preset("Default"))
        }
        current.session = activeWorkspace
        return current
    }

    private func apply(_ next: WorkspaceDocument) {
        document = next
        activeWorkspace = next.session
        selection = next.reference
        if !next.reference.isPreset {
            allWorkspaces.removeAll { !$0.isBundleWorkspace && $0.name == next.session.name }
            allWorkspaces.append(next.session)
        }
    }

    enum CodingKeys: CodingKey {
        case activeWorkspace
        case allWorkspaces
    }
    
    public required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        activeWorkspace = try container.decode(Workspace.self, forKey: .activeWorkspace)
        allWorkspaces = try container.decode([Workspace].self, forKey: .allWorkspaces)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(activeWorkspace, forKey: .activeWorkspace)
        try container.encode(allWorkspaces, forKey: .allWorkspaces)
    }

    public func saveWorkspace() {
        do {
            // An edit changes the current layout, never the chosen preset file.
            if document?.session.id == activeWorkspace.id || activeWorkspace.isBundleWorkspace &&
                DefaultWorkspacePresetLoader.presetNames.contains(activeWorkspace.name) {
                try protectUnreadableState()
                try library.remember(try currentDocument())
                return
            }
            // Compatibility for clients that construct a named workspace
            // directly and save it through the pre-library API.
            guard WorkspaceLibrary.valid(activeWorkspace.name) else { throw WorkspaceLibraryError.invalidName }
            let directory = library.directory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(activeWorkspace.name).appendingPathExtension("coworkspace")
            if FileManager.default.fileExists(atPath: file.path) {
                let prior = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
                guard prior.id == activeWorkspace.id else { throw WorkspaceLibraryError.duplicateName }
            }
            try JSONEncoder().encode(activeWorkspace).write(to: file, options: .atomic)
        } catch {
            print("[Workspace] Failed to save workspace: \(error)")
        }
    }

    public func loadWorkspace(named name: String) {
        // Legacy callers name their saved JSON files directly. The menu uses
        // typed references and can distinguish same-named system and user items.
        let references = workspaceReferences
        guard let reference = references.first(where: { !$0.isPreset && $0.name == name })
            ?? references.first(where: { $0.name == name }) else { return }
        do { try selectWorkspace(reference) }
        catch { print("[Workspace] Failed to open workspace: \(error)") }
    }

    public func toolStateValue(toolID: String, key: String) -> String? {
        let compositeKey = "\(toolID).\(key)"
        if let override = activeWorkspace.toolState[compositeKey] {
            return override.stringValue
        }

        return activeWorkspace.defaultToolStateValue(toolID: toolID, key: key)?.stringValue
    }

    public func setToolStateValue(_ value: String?, toolID: String, key: String, autosave: Bool = true) {
        let compositeKey = "\(toolID).\(key)"
        if let value {
            activeWorkspace.toolState[compositeKey] = .string(value)
        } else {
            activeWorkspace.toolState.removeValue(forKey: compositeKey)
        }

        if autosave {
            saveWorkspace()
        }
    }

    public func setSelectedPaletteID(_ paletteID: String, autosave: Bool = true) {
        objectWillChange.send()
        var updatedWorkspace = activeWorkspace
        updatedWorkspace.chromeState.selectedToolPaletteID = paletteID
        activeWorkspace = updatedWorkspace
        
        if autosave {
            saveWorkspace()
        }
    }

    public func moveTool(_ toolID: String, toPinnedArea pinned: Bool, autosave: Bool = true) {
        guard let paletteIndex = activeWorkspace.palettes.firstIndex(where: { $0.id == activeWorkspace.selectedPaletteID }) else {
            return
        }

        var palette = activeWorkspace.palettes[paletteIndex]
        let fixedIndex = palette.fixedTools.firstIndex(where: { $0.id == toolID })
        let scrolledIndex = palette.scrolledTools.firstIndex(where: { $0.id == toolID })

        if pinned {
            // Target is pinned area
            if let scrolledIndex {
                let tool = palette.scrolledTools.remove(at: scrolledIndex)
                palette.fixedTools.append(tool)
            }
        } else {
            // Target is scrollable area
            if let fixedIndex {
                let tool = palette.fixedTools.remove(at: fixedIndex)
                palette.scrolledTools.insert(tool, at: 0)
            }
        }

        activeWorkspace.palettes[paletteIndex] = palette
        if autosave {
            saveWorkspace()
        }
    }

    public func removeTool(_ toolID: String, autosave: Bool = true) {
        guard let paletteIndex = activeWorkspace.palettes.firstIndex(where: { $0.id == activeWorkspace.selectedPaletteID }) else {
            return
        }

        var palette = activeWorkspace.palettes[paletteIndex]
        palette.fixedTools.removeAll { $0.id == toolID }
        palette.scrolledTools.removeAll { $0.id == toolID }
        activeWorkspace.palettes[paletteIndex] = palette

        if autosave {
            saveWorkspace()
        }
    }

    public func removePalette(_ paletteID: String, autosave: Bool = true) {
        activeWorkspace.palettes.removeAll { $0.id == paletteID }
        if activeWorkspace.chromeState.selectedToolPaletteID == paletteID {
            activeWorkspace.chromeState.selectedToolPaletteID = activeWorkspace.palettes.first?.id
        }
        if autosave {
            saveWorkspace()
        }
    }

    public func setToolSizeOption(_ sizeOption: Int?, for toolID: String, autosave: Bool = true) {
        guard let paletteIndex = activeWorkspace.palettes.firstIndex(where: { $0.id == activeWorkspace.selectedPaletteID }) else {
            return
        }

        var palette = activeWorkspace.palettes[paletteIndex]
        if let fixedIndex = palette.fixedTools.firstIndex(where: { $0.id == toolID }) {
            palette.fixedTools[fixedIndex].sizeOption = sizeOption
        }
        if let scrolledIndex = palette.scrolledTools.firstIndex(where: { $0.id == toolID }) {
            palette.scrolledTools[scrolledIndex].sizeOption = sizeOption
        }
        activeWorkspace.palettes[paletteIndex] = palette
        setToolStateValue(sizeOption.map(String.init), toolID: toolID, key: "sizeOption", autosave: autosave)
    }

    public func hasToolConfiguration(_ toolID: String) -> Bool {
        // 1. Check override in toolState
        if toolStateValue(toolID: toolID, key: "isCollapsed") != nil {
            return true
        }
        
        // 2. Check layout definition
        for palette in activeWorkspace.palettes {
            if palette.allTools.contains(where: { $0.id == toolID }) {
                return true
            }
        }
        
        return false
    }

    public func isToolCollapsed(_ toolID: String) -> Bool {
        // 1. Check override in toolState
        if let value = toolStateValue(toolID: toolID, key: "isCollapsed") {
            return value == "true"
        }
        
        // 2. Check layout definition
        for palette in activeWorkspace.palettes {
            if let tool = palette.allTools.first(where: { $0.id == toolID }) {
                return tool.isCollapsed
            }
        }
        
        return false
    }

    public func setToolCollapsed(_ collapsed: Bool, for toolID: String, autosave: Bool = true) {
        // Update all occurrences in all palettes
        for (pIdx, palette) in activeWorkspace.palettes.enumerated() {
            var updatedPalette = palette
            var modified = false
            
            for (tIdx, tool) in palette.fixedTools.enumerated() {
                if tool.id == toolID {
                    updatedPalette.fixedTools[tIdx].isCollapsed = collapsed
                    modified = true
                }
            }
            for (tIdx, tool) in palette.scrolledTools.enumerated() {
                if tool.id == toolID {
                    updatedPalette.scrolledTools[tIdx].isCollapsed = collapsed
                    modified = true
                }
            }
            
            if modified {
                activeWorkspace.palettes[pIdx] = updatedPalette
            }
        }
        
        setToolStateValue(collapsed ? "true" : "false", toolID: toolID, key: "isCollapsed", autosave: autosave)
    }

    public func expandAllTools(in paletteID: String) {
        guard let paletteIndex = activeWorkspace.palettes.firstIndex(where: { $0.id == paletteID }) else { return }
        let palette = activeWorkspace.palettes[paletteIndex]
        for tool in palette.allTools {
            setToolCollapsed(false, for: tool.id, autosave: false)
        }
        saveWorkspace()
    }

    public func collapseAllTools(in paletteID: String) {
        guard let paletteIndex = activeWorkspace.palettes.firstIndex(where: { $0.id == paletteID }) else { return }
        let palette = activeWorkspace.palettes[paletteIndex]
        for tool in palette.allTools {
            setToolCollapsed(true, for: tool.id, autosave: false)
        }
        saveWorkspace()
    }

    public static func createDefaultWorkspace() -> Workspace {
        createWorkspace(windowKind: .session, name: "Default")
    }

    public static func createWorkspace(windowKind: WorkspaceWindowKind, name: String? = nil) -> Workspace {
        let workspaceName = name ?? "Default"
        let loader = workspaceName == "Default" ? DefaultWorkspacePresetLoader()
            : (try? DefaultWorkspacePresetLoader(presetNamed: workspaceName)) ?? DefaultWorkspacePresetLoader()
        if let workspace = try? loader.makeWorkspace(
            windowKind: windowKind,
            name: workspaceName
        ) {
            return workspace
        }
        // Keep startup resilient when an installed bundle is missing its preset resource.
        return fallbackWorkspace(windowKind: windowKind, name: workspaceName)
    }

    public static func createSimplifiedWorkspace() -> Workspace {
        createWorkspace(windowKind: .session, name: "Simplified")
    }

    private static func fallbackWorkspace(windowKind: WorkspaceWindowKind, name: String) -> Workspace {
        let libraryPalette = WorkspacePaletteDefinition(
            id: "LibraryToolTab", name: "Library", iconName: "folder.fill",
            fixedTools: [ToolConfiguration(id: "Library")],
            scrolledTools: [ToolConfiguration(id: "CloudTransfer"), ToolConfiguration(id: "MetadataFilters"), ToolConfiguration(id: "Keywords"), ToolConfiguration(id: "KeywordLibrary"), ToolConfiguration(id: "Metadata"), ToolConfiguration(id: "BatchRename")]
        )
        
        let capturePalette = WorkspacePaletteDefinition(
            id: "CaptureToolTab", name: "Capture", iconName: "camera.fill",
            fixedTools: [ToolConfiguration(id: "Camera"), ToolConfiguration(id: "CameraFocus")],
            scrolledTools: [ToolConfiguration(id: "CameraSettings"), ToolConfiguration(id: "NextCaptureNaming"), ToolConfiguration(id: "NextCaptureLocation"), ToolConfiguration(id: "NextCaptureAdjustments"), ToolConfiguration(id: "Overlay"), ToolConfiguration(id: "LiveForStudio"), ToolConfiguration(id: "NextCaptureMetadata"), ToolConfiguration(id: "NextCaptureKeywords"), ToolConfiguration(id: "NextCaptureBackup")]
        )
        
        let colorPalette = WorkspacePaletteDefinition(
            id: "ColorToolTab", name: "Color", iconName: "paintpalette.fill",
            fixedTools: [ToolConfiguration(id: "Histogram"), ToolConfiguration(id: "LocalAdjustments")],
            scrolledTools: [ToolConfiguration(id: "BaseCharacteristics"), ToolConfiguration(id: "WhiteBalance"), ToolConfiguration(id: "SelectiveColorControl"), ToolConfiguration(id: "ColorBalance"), ToolConfiguration(id: "NegativeFilm"), ToolConfiguration(id: "BlackAndWhite"), ToolConfiguration(id: "Normalize")]
        )
        
        let exposurePalette = WorkspacePaletteDefinition(
            id: "ExposureToolTab", name: "Exposure", iconName: "sun.max.fill",
            fixedTools: [ToolConfiguration(id: "Histogram"), ToolConfiguration(id: "LocalAdjustments")],
            scrolledTools: [ToolConfiguration(id: "AdjustmentsClipboard"), ToolConfiguration(id: "SmartAdjustments"), ToolConfiguration(id: "StyleBrushes"), ToolConfiguration(id: "MatchLook"), ToolConfiguration(id: "Exposure"), ToolConfiguration(id: "ShadowHighlight"), ToolConfiguration(id: "Levels"), ToolConfiguration(id: "Curves"), ToolConfiguration(id: "Clarity"), ToolConfiguration(id: "Dehaze")]
        )
        
        let lensPalette = WorkspacePaletteDefinition(
            id: "LensToolTab", name: "Lens", iconName: "scope",
            fixedTools: [ToolConfiguration(id: "LensCorrection")],
            scrolledTools: [ToolConfiguration(id: "Crop"), ToolConfiguration(id: "AICrop"), ToolConfiguration(id: "Rotation"), ToolConfiguration(id: "Perspective"), ToolConfiguration(id: "Vignetting"), ToolConfiguration(id: "Grid"), ToolConfiguration(id: "Guides")]
        )
        
        let detailsPalette = WorkspacePaletteDefinition(
            id: "DetailsToolTab", name: "Details", iconName: "magnifyingglass",
            fixedTools: [ToolConfiguration(id: "Navigator"), ToolConfiguration(id: "Focus")],
            scrolledTools: [ToolConfiguration(id: "Sharpening"), ToolConfiguration(id: "Noise"), ToolConfiguration(id: "Film Grain"), ToolConfiguration(id: "SpotRemoval"), ToolConfiguration(id: "LensColorCorrections"), ToolConfiguration(id: "Moire")]
        )
        
        let exportPalette = WorkspacePaletteDefinition(
            id: "ExportToolTab", name: "Export", iconName: "arrow.up.doc.fill",
            fixedTools: [ToolConfiguration(id: "ExportDialogRecipeList")],
            scrolledTools: [ToolConfiguration(id: "ExportLocation"), ToolConfiguration(id: "ExportNaming"), ToolConfiguration(id: "FormatAndSize"), ToolConfiguration(id: "OutputAdjustments"), ToolConfiguration(id: "Watermark"), ToolConfiguration(id: "OutputMetadata"), ToolConfiguration(id: "ExportProcess"), ToolConfiguration(id: "OutputContentCredentials"), ToolConfiguration(id: "ExportQueue")]
        )

        let retouchPalette = WorkspacePaletteDefinition(
            id: "RetouchToolTab", name: "Retouch", iconName: "face.smiling.fill",
            fixedTools: [ToolConfiguration(id: "RetouchFaceSkin")],
            scrolledTools: [ToolConfiguration(id: "BlemishRemoval"), ToolConfiguration(id: "EvenSkin"), ToolConfiguration(id: "RetouchTeeth"), ToolConfiguration(id: "RetouchEyes")]
        )

        var chrome = WorkspaceChromeState()
        chrome.selectedToolPaletteID = exposurePalette.id
        chrome.toolsWidth = 362.0
        let ws = Workspace(name: name, windowKind: windowKind, palettes: [libraryPalette, capturePalette, colorPalette, exposurePalette, lensPalette, detailsPalette, exportPalette, retouchPalette], chromeState: chrome)
        return ws
    }
}

/// Reconstructed model for window and palette coordination (v16.5+).
public class COWorkspaceLayout: Codable {
    public weak var manager: COWorkspaceManager?

    public init(manager: COWorkspaceManager?) {
        self.manager = manager
    }
}

/// Backward-compatible name retained for callers and tests predating the `CO` prefix.
public typealias WorkspaceManager = COWorkspaceManager
