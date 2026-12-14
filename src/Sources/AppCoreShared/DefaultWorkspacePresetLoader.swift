import Foundation

#if !SWIFT_PACKAGE
extension Bundle {
    static var module: Bundle {
        return Bundle(for: DefaultWorkspacePresetLoader.self)
    }
}
#endif

public final class DefaultWorkspacePresetLoader {
    // WorkspaceManager.defaultWorkspacesSortOrder, 0x10116f8b4.
    public static let presetNames = [
        "Default", "Default (Legacy)", "Simplified", "Wedding", "Migration",
        "Dual Monitor - Large Browser", "Dual Monitor - Large Viewer", "Film Negative"
    ]

    private let configuration: [String: Any]?
    private let presetName: String?

    public init() {
        configuration = nil
        presetName = "Default"
    }

    public init(presetNamed name: String) throws {
        guard Self.presetNames.contains(name) else { throw WorkspacePresetError.missingPlist }
        configuration = try Self.bundledRoot(name)
        presetName = name
    }

    package init(data: Data) throws {
        configuration = try Self.readRoot(data)
        presetName = nil
    }

    public func makeWorkspace(windowKind: WorkspaceWindowKind, name: String? = nil) throws -> Workspace {
        let root = try loadRootDictionary()
        let title = name ?? presetName ?? "Untitled"
        var workspace = Workspace(
            name: title,
            windowKind: windowKind,
            palettes: parsePalettes(for: windowKind, root: root),
            chromeState: parseChromeState(for: windowKind, root: root),
            toolbarConfiguration: parseToolbarConfiguration(for: windowKind, root: root),
            isBundleWorkspace: title == presetName
        )
        if let data = root["OpenC1." + windowKind.rawValue] as? Data,
           let extras = try? JSONDecoder().decode(WorkspaceExtras.self, from: data) {
            workspace.toolState = extras.toolState
            workspace.chromeState.windowFrame = extras.windowFrame
            workspace.chromeState.browserLabelsShown = extras.labelsShown
            workspace.chromeState.browserThumbnailAspectRatio = extras.aspectRatio
            workspace.toolbarConfiguration = extras.toolbar
        }
        return workspace
    }

    private static func bundledRoot(_ name: String) throws -> [String: Any] {
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: name, withExtension: "plist", subdirectory: "Resources/Workspaces")
            ?? bundle.url(forResource: name, withExtension: "plist", subdirectory: "Workspaces")
            ?? bundle.url(forResource: name, withExtension: "plist")
        else { throw WorkspacePresetError.missingPlist }
        return try readRoot(Data(contentsOf: url))
    }

    private static func readRoot(_ data: Data) throws -> [String: Any] {
        guard let root = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let key = WorkspaceWindowKind.session.toolsKey,
              let tools = root[key] as? [String: Any],
              let tabs = tools["tabConfiguration"] as? [String], !tabs.isEmpty,
              Set(tabs).count == tabs.count
        else { throw WorkspacePresetError.invalidPlist }
        return root
    }

    private static let defaultRoot = Result { try bundledRoot("Default") }

    func loadRootDictionary() throws -> [String: Any] {
        let defaults = try Self.defaultRoot.get()
        guard var root = configuration else { return defaults }
        // Film Negative specifies a tab list but no tool arrays. Borrow both
        // zones only for tabs missing from both, preserving explicit empties.
        for kind in [WorkspaceWindowKind.session, .viewer, .livePreview, .culling] {
            guard let fixedKey = kind.toolsKey, let scrollKey = kind.scrolledToolsKey else { continue }
            // The culling chrome key is also its pinned-tool key. Installing
            // that dictionary alone would hide the missing scroll domain.
            if kind.chromeKey != fixedKey && root[kind.chromeKey] == nil {
                root[kind.chromeKey] = defaults[kind.chromeKey]
            }
            guard var fixed = root[fixedKey] as? [String: Any] else {
                root[fixedKey] = defaults[fixedKey]
                root[scrollKey] = defaults[scrollKey]
                continue
            }
            var scroll = root[scrollKey] as? [String: Any] ?? [:]
            let pinned = Self.definitions(fixed)
            let scrolling = Self.definitions(scroll)
            for tab in fixed["tabConfiguration"] as? [String] ?? [] where pinned[tab] == nil && scrolling[tab] == nil {
                fixed[tab] = (defaults[fixedKey] as? [String: Any])?[tab]
                scroll[tab] = (defaults[scrollKey] as? [String: Any])?[tab]
            }
            root[fixedKey] = fixed
            root[scrollKey] = scroll
        }
        return root
    }

    private static func definitions(_ root: [String: Any]) -> [String: Any] {
        let predefined = root.filter {
            $0.key != "tabConfiguration" && !$0.key.hasPrefix("tool-") && $0.value is [Any]
        }
        return predefined.merging(root["customTabs"] as? [String: Any] ?? [:]) { _, custom in custom }
    }

    private func parseChromeState(for windowKind: WorkspaceWindowKind, root: [String: Any]) -> WorkspaceChromeState {
        let chromeDict = root[windowKind.chromeKey] as? [String: Any] ?? [:]
        var chrome = WorkspaceChromeState()
        chrome.selectedToolPaletteID = chromeDict["selected-tool-palette-id"] as? String
        chrome.toolsPosition = WorkspaceToolsPosition(rawValue: chromeDict["tools-position"] as? String ?? "") ?? .left
        chrome.toolsDisplayState = WorkspaceDisplayState(rawValue: chromeDict["tools-display-state"] as? String ?? "") ?? .shown
        chrome.toolsWidth = numberValue(for: "tools-width", in: chromeDict) ?? chrome.toolsWidth
        chrome.browserDisplayState = WorkspaceDisplayState(rawValue: chromeDict["browser-display-state"] as? String ?? "") ?? chrome.browserDisplayState
        chrome.browserPosition = WorkspaceBrowserPosition(rawValue: chromeDict["browser-position"] as? String ?? "") ?? chrome.browserPosition
        chrome.browserWidth = numberValue(for: "browser-width", in: chromeDict) ?? chrome.browserWidth
        chrome.browserHeight = numberValue(for: "browser-height", in: chromeDict) ?? chrome.browserHeight
        if let mode = integerValue(chromeDict["browser-mode"]), (0...2).contains(mode) {
            chrome.browserMode = mode
        }
        chrome.viewerShown = chromeDict["viewer-shown"] as? Bool ?? chrome.viewerShown
        chrome.viewerToolbarShown = chromeDict["viewer-toolbar-shown"] as? Bool ?? chrome.viewerToolbarShown
        chrome.fullScreen = chromeDict["full-screen"] as? Bool ?? chrome.fullScreen
        chrome.maximizeViewer = chromeDict["maximize-viewer"] as? Bool ?? chrome.maximizeViewer
        return chrome
    }

    private func parseToolbarConfiguration(for windowKind: WorkspaceWindowKind, root: [String: Any]) -> ToolbarConfiguration {
        let toolbarKey = "\(windowKind.chromeKey).toolbar"
        guard
            let toolbarRoot = root[toolbarKey] as? [String: Any],
            let toolbarConfiguration = toolbarRoot["toolbarConfiguration"] as? [String: Any],
            let itemIDs = toolbarConfiguration["TB Item Identifiers"] as? [String]
        else {
            return .defaultConfiguration
        }

        let mapped = ToolbarConfiguration(itemIDs: itemIDs).resolvedItemIDs
        return mapped.count >= 4 ? ToolbarConfiguration(itemIDs: mapped) : .defaultConfiguration
    }

    /// Also includes palettes available for customization but absent from
    /// tabConfiguration, such as the session's export tab.
    package func allPalettes(for windowKind: WorkspaceWindowKind) throws -> [WorkspacePaletteDefinition] {
        parsePalettes(for: windowKind, root: try loadRootDictionary(), includeHidden: true)
    }

    private func parsePalettes(for windowKind: WorkspaceWindowKind, root: [String: Any],
                               includeHidden: Bool = false) -> [WorkspacePaletteDefinition] {
        let fixedRoot = (windowKind.toolsKey.flatMap { root[$0] as? [String: Any] }) ?? [:]
        let scrolledRoot = (windowKind.scrolledToolsKey.flatMap { root[$0] as? [String: Any] }) ?? [:]

        let fixed = Self.definitions(fixedRoot)
        let scrolled = Self.definitions(scrolledRoot)
        let available = Set(fixed.keys).union(scrolled.keys)
        var paletteIDs = (fixedRoot["tabConfiguration"] as? [String])
            ?? (scrolledRoot["tabConfiguration"] as? [String]) ?? available.sorted()

        if includeHidden { paletteIDs += available.subtracting(paletteIDs).sorted() }

        return paletteIDs.map { paletteID in
            let fixedTools = parseToolConfigurations(rawPalette: fixed[paletteID])
            let scrolledTools = parseToolConfigurations(rawPalette: scrolled[paletteID])

            let name: String
            let icon: String
            (name, icon) = paletteInfo(for: paletteID)

            return WorkspacePaletteDefinition(
                id: paletteID,
                name: name,
                iconName: icon,
                fixedTools: fixedTools,
                scrolledTools: scrolledTools
            )
        }
    }

    private func parseToolConfigurations(rawPalette: Any?) -> [ToolConfiguration] {
        if let toolIDs = rawPalette as? [String] {
            return toolIDs.map { ToolConfiguration(id: $0) }
        }

        guard
            let paletteArray = rawPalette as? [Any],
            let toolIDs = paletteArray.first as? [String]
        else {
            return []
        }

        let collapsedIndices = Set((paletteArray[safe: 1] as? [Int]) ?? [])
        let rawStates = (paletteArray[safe: 2] as? [[String: Any]]) ?? []

        return toolIDs.enumerated().map { index, toolID in
            let rawState = rawStates[safe: index] ?? [:]
            let sizeOption = integerValue(rawState["sizeOption"])
            let state = rawState.reduce(into: [String: WorkspaceStoredValue]()) { values, entry in
                guard entry.key != "sizeOption", let value = WorkspaceStoredValue(any: entry.value) else {
                    return
                }
                values[entry.key] = value
            }

            return ToolConfiguration(
                id: toolID,
                isCollapsed: collapsedIndices.contains(index),
                sizeOption: sizeOption,
                state: state
            )
        }
    }

    private func integerValue(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return Int(exactly: value.doubleValue) }
        return nil
    }

    private func paletteInfo(for id: String) -> (String, String) {
        switch id {
        case "OrganizeToolTab", "LibraryToolTab": return ("Library", "folder.fill")
        case "CaptureToolTab": return ("Tether", "camera.fill")
        case "ExposureToolTab": return ("Adjust", "sun.max.fill")
        case "ColorToolTab": return ("Color", "paintpalette.fill")
        case "DetailsToolTab": return ("Refine", "magnifyingglass")
        case "LensToolTab": return ("Shape", "scope")
        case "LocalAdjustmentsToolTab": return ("Layers", "square.stack.3d.up.fill")
        case "MetaDataToolTab", "MetadataToolTab": return ("Metadata", "info.circle.fill")
        case "ExportToolTab", "OutputToolTab": return ("Export", "arrow.up.doc.fill")
        case "QuickToolTab": return ("Quick", "bolt.fill")
        case "FrequentToolTab": return ("Frequent", "star")
        case "LayersToolTab": return ("Layers", "square.3.layers.3d")
        case "CorrectionsToolTab": return ("Corrections", "wrench.and.screwdriver")
        case "StylesToolTab": return ("Styles", "square.stack.3d.up")
        case "SettingsToolTab": return ("Style", "square.stack.3d.up")
        case "BlackWhiteToolTab": return ("Black & White", "circle.lefthalf.filled")
        case "CompositionToolTab": return ("Composition", "crop")
        case "NegativeScanToolTab": return ("Scan", "scanner")
        case "NegativeConvertToolTab": return ("Negative", "film")
        case "LivePreviewToolTab": return ("Live View", "viewfinder")
        case "CullingWindowToolTab": return ("Cull", "rectangle.stack")
        case "RetouchingToolTab", "RetouchToolTab": return ("Retouch", "face.smiling.fill")
        default: return (id, "wrench.fill")
        }
    }

    private func numberValue(for key: String, in dict: [String: Any]) -> Double? {
        guard let value = (dict[key] as? NSNumber)?.doubleValue, value.isFinite, value > 0 else { return nil }
        return value
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

public enum WorkspacePresetError: Error {
    case missingPlist
    case invalidPlist
}
