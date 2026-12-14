import Foundation

/// A display name alone cannot distinguish an installed preset from a user's
/// older JSON workspace of the same name.
public enum WorkspaceReference: Codable, Hashable {
    case preset(String)
    case file(URL)

    // Directory enumeration can return a decomposed spelling of a name
    // written with precomposed accents, and a URL with a different base.
    private var identity: String {
        switch self {
        case .preset(let title): return "preset:" + title
        case .file(let url): return "file:" + url.path
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.identity == rhs.identity }
    public func hash(into hasher: inout Hasher) { hasher.combine(identity) }

    public var name: String {
        switch self {
        case .preset(let name): return name
        case .file(let url): return url.deletingPathExtension().lastPathComponent
        }
    }

    public var isPreset: Bool {
        if case .preset = self { return true }
        return false
    }
}

public enum WorkspaceLibraryError: LocalizedError {
    case invalidName
    case duplicateName
    case unreadable
    case missing

    public var errorDescription: String? {
        switch self {
        case .invalidName: return "Enter a workspace name without path separators or leading periods."
        case .duplicateName: return "That workspace name is already in use. Choose another name."
        case .unreadable: return "The selected workspace could not be read. The current layout has been kept."
        case .missing: return "The selected workspace is no longer available."
        }
    }
}

struct WorkspaceDocument: Codable {
    var reference: WorkspaceReference
    var session: Workspace
    var secondary: [WorkspaceWindowKind: Workspace]
    /// Preserve unmodeled domains such as floating windows and toolbar metadata
    /// when making a named copy. A changed tab need not discard other domains.
    var original: Data?

    init(reference: WorkspaceReference, data: Data? = nil) throws {
        self.reference = reference
        let loader: DefaultWorkspacePresetLoader
        switch reference {
        case .preset(let name):
            loader = try DefaultWorkspacePresetLoader(presetNamed: name)
            session = try loader.makeWorkspace(windowKind: .session)
        case .file(let url):
            guard let data else { throw WorkspaceLibraryError.missing }
            if url.pathExtension.lowercased() == "coworkspace" {
                loader = DefaultWorkspacePresetLoader()
                session = try JSONDecoder().decode(Workspace.self, from: data)
                guard session.windowKind == .session, !session.palettes.isEmpty else {
                    throw WorkspaceLibraryError.unreadable
                }
            } else {
                loader = try DefaultWorkspacePresetLoader(data: data)
                session = try loader.makeWorkspace(windowKind: .session, name: reference.name)
                original = data
            }
            session.isBundleWorkspace = false
        }
        secondary = [:]
        for kind in [WorkspaceWindowKind.viewer, .livePreview, .culling] {
            secondary[kind] = try loader.makeWorkspace(windowKind: kind, name: reference.name)
        }
    }

    func propertyListData() throws -> Data {
        let loader: DefaultWorkspacePresetLoader
        if let original {
            loader = try DefaultWorkspacePresetLoader(data: original)
        } else if case .preset(let name) = reference {
            loader = try DefaultWorkspacePresetLoader(presetNamed: name)
        } else {
            loader = DefaultWorkspacePresetLoader()
        }
        var root = try loader.loadRootDictionary()
        for workspace in [session] + Array(secondary.values) {
            let kind = workspace.windowKind
            guard let fixedKey = kind.toolsKey, let scrollKey = kind.scrolledToolsKey else { continue }
            if kind.chromeKey != fixedKey {
                let chrome = workspace.chromeState
                var settings = root[kind.chromeKey] as? [String: Any] ?? [:]
                settings["selected-tool-palette-id"] = workspace.selectedPaletteID
                settings["tools-position"] = chrome.toolsPosition.rawValue
                settings["tools-display-state"] = chrome.toolsDisplayState.rawValue
                settings["tools-width"] = chrome.toolsWidth
                settings["browser-display-state"] = chrome.browserDisplayState.rawValue
                settings["browser-position"] = chrome.browserPosition.rawValue
                settings["browser-width"] = chrome.browserWidth
                settings["browser-height"] = chrome.browserHeight
                settings["browser-mode"] = chrome.browserMode
                settings["viewer-shown"] = chrome.viewerShown
                settings["viewer-toolbar-shown"] = chrome.viewerToolbarShown
                settings["full-screen"] = chrome.fullScreen
                settings["maximize-viewer"] = chrome.maximizeViewer
                root[kind.chromeKey] = settings
            }
            for key in [fixedKey, scrollKey] {
                var zone = root[key] as? [String: Any] ?? [:]
                var custom = zone["customTabs"] as? [String: Any] ?? [:]
                if key == fixedKey || zone["tabConfiguration"] != nil {
                    zone["tabConfiguration"] = workspace.palettes.map(\.id)
                }
                for tab in workspace.palettes {
                    let tools = key == fixedKey ? tab.fixedTools : tab.scrolledTools
                    let encoded: [Any] = [
                        tools.map(\.id), tools.indices.filter { tools[$0].isCollapsed },
                        tools.map { tool -> [String: Any] in
                            var state = tool.state.mapValues(\.propertyListValue)
                            if let size = tool.sizeOption { state["sizeOption"] = size }
                            return state
                        }
                    ]
                    if custom[tab.id] != nil { custom[tab.id] = encoded }
                    else { zone[tab.id] = encoded }
                }
                if !custom.isEmpty { zone["customTabs"] = custom }
                root[key] = zone
            }
            // Extra state that has no equivalent in the original tool arrays.
            root["OpenC1." + kind.rawValue] = try JSONEncoder().encode(WorkspaceExtras(workspace))
        }
        return try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
    }
}

private extension WorkspaceStoredValue {
    var propertyListValue: Any {
        switch self {
        case .string(let value): return value
        case .int(let value): return value
        case .double(let value): return value
        case .bool(let value): return value
        case .stringArray(let value): return value
        }
    }
}

struct WorkspaceExtras: Codable {
    let toolState: [String: WorkspaceStoredValue]
    let windowFrame: CGRect?
    let toolbar: ToolbarConfiguration
    let labelsShown: Bool
    let aspectRatio: Int

    init(_ workspace: Workspace) {
        toolState = workspace.toolState
        windowFrame = workspace.chromeState.windowFrame
        toolbar = workspace.toolbarConfiguration
        labelsShown = workspace.chromeState.browserLabelsShown
        aspectRatio = workspace.chromeState.browserThumbnailAspectRatio
    }
}

struct WorkspaceLibrary {
    let directory: URL
    let legacy: [URL]
    private let files = FileManager.default
    private var resumeFile: URL { directory.appendingPathComponent(".current.json") }

    init(override: URL?) {
        if let override {
            directory = override
            legacy = []
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            directory = support.appendingPathComponent("OpenC1/Workspaces")
            // Existing installations and earlier builds are read-only sources.
            legacy = ["CaptureOne/Workspaces", "Capture One/Workspaces"].map { support.appendingPathComponent($0) }
        }
    }

    var references: [WorkspaceReference] {
        let userFiles = ([directory] + legacy).flatMap { location -> [URL] in
            let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
            let contents = (try? files.contentsOfDirectory(at: location, includingPropertiesForKeys: keys,
                                                           options: .skipsHiddenFiles)) ?? []
            // Use the same base as saveCopy. macOS can enumerate /var as /private/var.
            return contents.filter { url in
                guard ["coworkspace", "plist"].contains(url.pathExtension.lowercased()),
                      let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
                return values.isRegularFile == true && values.isSymbolicLink == false
            }.map { location.appendingPathComponent($0.lastPathComponent) }
        }
        let users = userFiles.map(WorkspaceReference.file).sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            if order == .orderedSame, case .file(let lhs) = $0, case .file(let rhs) = $1 { return lhs.path < rhs.path }
            return order == .orderedAscending
        }
        return DefaultWorkspacePresetLoader.presetNames.map(WorkspaceReference.preset) + users
    }

    func load(_ reference: WorkspaceReference) throws -> WorkspaceDocument {
        switch reference {
        case .preset: return try WorkspaceDocument(reference: reference)
        case .file:
            guard case .file(let url) = references.first(where: { $0 == reference }) else {
                throw WorkspaceLibraryError.missing
            }
            do { return try WorkspaceDocument(reference: .file(url), data: Data(contentsOf: url)) }
            catch { throw WorkspaceLibraryError.unreadable }
        }
    }

    func resume() throws -> WorkspaceDocument? {
        guard files.fileExists(atPath: resumeFile.path) else { return nil }
        let current = try JSONDecoder().decode(WorkspaceDocument.self, from: Data(contentsOf: resumeFile))
        guard current.session.windowKind == .session, !current.session.palettes.isEmpty,
              current.session.sidebarWidth > 0 else { throw WorkspaceLibraryError.unreadable }
        return current
    }

    func preserveResumeFile() throws {
        let recovery = directory.appendingPathComponent(".recovery-" + UUID().uuidString + ".json")
        try files.copyItem(at: resumeFile, to: recovery)
    }

    func remember(_ document: WorkspaceDocument) throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(document).write(to: resumeFile, options: .atomic)
    }

    func saveCopy(_ document: WorkspaceDocument, named proposed: String) throws -> WorkspaceDocument {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.valid(name) else { throw WorkspaceLibraryError.invalidName }
        guard !references.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw WorkspaceLibraryError.duplicateName
        }
        let url = directory.appendingPathComponent(name).appendingPathExtension("plist")
        let data = try document.propertyListData()
        let copy = try WorkspaceDocument(reference: .file(url), data: data)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .withoutOverwriting)
        return copy
    }

    static func valid(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains(":")
            && name.rangeOfCharacter(from: .controlCharacters) == nil
    }
}
