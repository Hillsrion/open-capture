import Foundation

#if !SWIFT_PACKAGE
extension Bundle {
    static var module: Bundle {
        return Bundle(for: DefaultWorkspacePresetLoader.self)
    }
}
#endif

public final class DefaultWorkspacePresetLoader {
    public init() {}

    public func makeWorkspace(windowKind: WorkspaceWindowKind, name: String = "Default") throws -> Workspace {
        let root = try loadRootDictionary()
        let chrome = parseChromeState(for: windowKind, root: root)
        let toolbarConfiguration = parseToolbarConfiguration(for: windowKind, root: root)
        let palettes = parsePalettes(for: windowKind, root: root)

        return Workspace(
            name: name,
            windowKind: windowKind,
            palettes: palettes,
            chromeState: chrome,
            toolbarConfiguration: toolbarConfiguration
        )
    }

    private func loadRootDictionary() throws -> [String: Any] {
        // The application and other editions in the source checkout may each
        // contain a Default.plist. Only use the preset shipped by this module.
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: "Default", withExtension: "plist", subdirectory: "Resources/Workspaces")
            ?? bundle.url(forResource: "Default", withExtension: "plist", subdirectory: "Workspaces")
            ?? bundle.url(forResource: "Default", withExtension: "plist")
        else { throw WorkspacePresetError.missingPlist }
        let data = try Data(contentsOf: url)
        guard let root = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let key = WorkspaceWindowKind.session.toolsKey,
              let tools = root[key] as? [String: Any],
              let tabs = tools["tabConfiguration"] as? [String], !tabs.isEmpty
        else { throw WorkspacePresetError.invalidPlist }
        return root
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

        let mapped = itemIDs.compactMap(normalizedToolbarIdentifier)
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

        var paletteIDs =
            (fixedRoot["tabConfiguration"] as? [String]) ??
            (scrolledRoot["tabConfiguration"] as? [String]) ??
            fixedRoot.keys.filter { !$0.hasPrefix("tool-") && $0 != "tabConfiguration" }.sorted()

        if includeHidden {
            let extra = Set(fixedRoot.keys).union(scrolledRoot.keys).subtracting(paletteIDs)
            paletteIDs += extra.filter { $0 != "tabConfiguration" && !$0.hasPrefix("tool-") }.sorted()
        }

        return paletteIDs.map { paletteID in
            let fixedTools = parseToolConfigurations(rawPalette: fixedRoot[paletteID])
            let scrolledTools = parseToolConfigurations(rawPalette: scrolledRoot[paletteID])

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
        if let value = value as? Double { return Int(value) }
        if let value = value as? Float { return Int(value) }
        if let value = value as? NSNumber { return value.intValue }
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

    private func normalizedToolbarIdentifier(_ id: String) -> String? {
        if id.contains("NSToolbarFlexibleSpaceItem") { return "FlexibleSpace" }
        if id.contains("NSToolbarSpaceItem") { return "Space" }
        
        let components = id.components(separatedBy: ".")
        return components.last
    }

    private func numberValue(for key: String, in dict: [String: Any]) -> Double? {
        if let val = dict[key] as? Double { return val }
        if let val = dict[key] as? Float { return Double(val) }
        if let val = dict[key] as? Int { return Double(val) }
        return nil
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
