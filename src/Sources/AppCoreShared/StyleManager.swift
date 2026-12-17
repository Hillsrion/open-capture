import Foundation
import Combine

/// Compatibility name used by Capture One's older Styles UI surface.
/// `COStyle` remains the canonical model; both names intentionally describe
/// the same value so parsed styles and in-memory styles follow one code path.
public typealias Style = COStyle

/// Reconstructed Style Manager (STY-002).
/// Mimics _TtC13AppCoreShared13StylesManager protocol implementations.
public class COStyleManager: ObservableObject {
    public static let shared = COStyleManager()
    
    @Published public var stylePacks: [StylePack] = []
    @Published public var userCOStyles: StylePack = StylePack(name: "User Styles", styles: [])
    
    private init() {
        loadBuiltinStyles()
        loadDiscoveredStyles()
    }
    
    /// Scans an application or user folder recursively for `.costyle` files.
    public func loadStyles(from url: URL) {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return }

        let files = enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension.lowercased() == "costyle" }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        
        let knownIDs = Set(stylePacks.flatMap(\.styles).map(\.id))
        let styles = files.compactMap { parseStyle(at: $0) }
            .filter { !knownIDs.contains($0.id) }

        for (category, categoryStyles) in Dictionary(grouping: styles, by: \.category).sorted(by: { $0.key < $1.key }) {
            if let index = stylePacks.firstIndex(where: { $0.name == category }) {
                let existingIDs = Set(stylePacks[index].styles.map(\.id))
                stylePacks[index].styles.append(contentsOf: categoryStyles.filter { !existingIDs.contains($0.id) })
                stylePacks[index].styles.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            } else {
                stylePacks.append(StylePack(name: category, styles: categoryStyles))
            }
        }
        stylePacks.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    
    /// Returns a hierarchical tree representation of styles for UI display.
    public func getStyleTree() -> [StyleTreeItem] {
        var items: [StyleTreeItem] = []
        
        for pack in stylePacks {
            let styleItems = pack.styles.map { StyleTreeItem(name: $0.name, isFolder: false) }
            items.append(StyleTreeItem(name: pack.name, isFolder: true, children: styleItems))
        }
        
        return items
    }

    /// Returns a style by stable ID. Name lookup remains as a compatibility fallback
    /// for import settings persisted before file UUIDs were exposed by the model.
    public func style(withID id: String) -> COStyle? {
        for pack in stylePacks {
            if let style = pack.styles.first(where: { $0.id == id || $0.name == id }) {
                return style
            }
        }
        if let style = userCOStyles.styles.first(where: { $0.id == id || $0.name == id }) {
            return style
        }
        return nil
    }
    
    /// Applies a style's adjustments to a variant.
    /// This bridges STY-001 to the variant's metadata properties.
    public func applyStyle(_ style: COStyle, to variant: VariantBase) {
        print("[Style] Applying style: \(style.name) to \(variant.image?.displayName ?? "Unknown")")
        
        // In original C1, this updates the internal ZADJUSTMENT database table
        for (key, val) in style.adjustments where !CORetouchFaceDetectionManager.SettingsKeys.isIndividualAdjustment(key) {
            variant.mcVariant?.setObject(val.value, forKey: key)
        }
        
        // Update local object state if needed
        variant.objectWillChange.send()
    }
    
    /// Parses the XML style-list format shipped by Capture One 16.7.
    ///
    /// Observed files use `<SL Engine="..."><E K="..." V="..."/></SL>`.
    /// Scalar booleans and numbers are typed; curves, color tuples, correction tables,
    /// and other delimiter-based payloads remain exact strings so no precision or
    /// structure is lost. Explicit `T`/`Type="data"` payloads are decoded from Base64.
    ///
    /// Not covered: `.costylepack` archives, encrypted/binary style files, and nested
    /// adjustment XML. Unknown flat entries are preserved as strings under a `Z...` key.
    func parseStyle(at url: URL) -> COStyle? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }

        let delegate = COStyleXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false

        guard parser.parse(), delegate.didSeeStyleRoot else { return nil }

        let fileName = url.deletingPathExtension().lastPathComponent
        let name = delegate.metadata["Name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = name.flatMap { $0.isEmpty ? nil : $0 } ?? fileName
        let sourceUUID = Self.normalizedUUID(delegate.metadata["UUID"])
        let stableID = sourceUUID ?? "costyle:\(Self.fnv1a64Hex(data))"
        let category = url.deletingLastPathComponent().lastPathComponent

        return COStyle(
            id: stableID,
            name: resolvedName,
            category: category.isEmpty ? "User Styles" : category,
            sourceUUID: sourceUUID,
            source: delegate.metadata["StyleSource"],
            engineVersion: delegate.engineVersion,
            adjustments: delegate.adjustments
        )
    }

    private static func normalizedUUID(_ value: String?) -> String? {
        guard let value, let uuid = UUID(uuidString: value) else { return nil }
        return uuid.uuidString.lowercased()
    }

    private static func fnv1a64Hex(_ data: Data) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "%016llx", hash)
    }
    
    private func loadBuiltinStyles() {
        // Simulation of factory styles
        let bw = COStyle(name: "B&W High Contrast", category: "Built-in", adjustments: [
            "ZEXPOSURE": AnyCodable(0.2),
            "ZCONTRAST": AnyCodable(20.0),
            "ZSATURATION": AnyCodable(-100.0)
        ])
        
        let landscape = COStyle(name: "Landscape Vivid", category: "Built-in", adjustments: [
            "ZCONTRAST": AnyCodable(10.0),
            "ZSATURATION": AnyCodable(15.0)
        ])
        
        self.stylePacks = [
            StylePack(name: "Factory Styles", styles: [bw, landscape])
        ]
    }

    private func loadDiscoveredStyles() {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources)
        }

        if let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            let captureOne = applicationSupport.appendingPathComponent("Capture One", isDirectory: true)
            candidates.append(captureOne.appendingPathComponent("Styles", isDirectory: true))
            candidates.append(captureOne.appendingPathComponent("Styles50", isDirectory: true))
        }

        for candidate in candidates where FileManager.default.fileExists(atPath: candidate.path) {
            loadStyles(from: candidate)
        }
    }
}

private final class COStyleXMLParserDelegate: NSObject, XMLParserDelegate {
    private static let metadataKeys: Set<String> = ["Name", "StyleSource", "UUID"]
    private static let booleanKeys: Set<String> = ["BwEnabled"]
    private static let keyAliases: [String: String] = [
        "Color_tag_index": "ZCOLOR_TAG_INDEX",
        "Highlight": "ZLEVELSHIGHLIGHT",
        "HighlightRecoveryEx": "ZHIGHLIGHTRECOVERY",
        "Shadow": "ZLEVELSSHADOW",
        "TargetHighlight": "ZLEVELSTARGETHIGHLIGHT",
        "TargetShadow": "ZLEVELSTARGETSHADOW",
        "WhiteBalanceTemperature": "ZKELVIN",
        "WhiteBalanceTint": "ZTINT"
    ]

    var didSeeStyleRoot = false
    var engineVersion: Int?
    var metadata: [String: String] = [:]
    var adjustments: [String: AnyCodable] = [:]

    private var elementDepth = 0
    private var currentEntry: (key: String, type: String?, value: String?)?
    private var textBuffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        defer { elementDepth += 1 }

        switch elementName {
        case "SL" where elementDepth == 0:
            didSeeStyleRoot = true
            engineVersion = attributeDict["Engine"].flatMap(Int.init)
        case "E" where didSeeStyleRoot && elementDepth == 1:
            guard let key = attributeDict["K"], !key.isEmpty else { return }
            currentEntry = (
                key: key,
                type: attributeDict["T"] ?? attributeDict["Type"],
                value: attributeDict["V"]
            )
            textBuffer = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard currentEntry != nil else { return }
        textBuffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        elementDepth = max(0, elementDepth - 1)
        guard elementName == "E", let entry = currentEntry else { return }
        defer {
            currentEntry = nil
            textBuffer = ""
        }

        let rawValue = entry.value ?? textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.metadataKeys.contains(entry.key) {
            metadata[entry.key] = rawValue
            return
        }

        let key = Self.keyAliases[entry.key] ?? Self.databaseKey(for: entry.key)
        adjustments[key] = AnyCodable(Self.typedValue(rawValue, type: entry.type, key: entry.key))
    }

    private static func databaseKey(for key: String) -> String {
        if key.hasPrefix("Z") { return key }
        return "Z" + key.uppercased()
    }

    private static func typedValue(_ value: String, type: String?, key: String) -> Any {
        switch type?.lowercased() {
        case "bool", "boolean":
            return bool(from: value) ?? value
        case "int", "integer", "long":
            return Int(value) ?? value
        case "float", "double", "number", "real":
            return Double(value) ?? value
        case "data", "base64":
            return Data(base64Encoded: value, options: [.ignoreUnknownCharacters]) ?? value
        case "string":
            return value
        default:
            break
        }

        if booleanKeys.contains(key), let value = bool(from: value) {
            return value
        }
        if ["true", "false", "yes", "no"].contains(value.lowercased()),
           let boolean = bool(from: value) {
            return boolean
        }
        if value.rangeOfCharacter(from: CharacterSet(charactersIn: ",;")) == nil {
            if let integer = Int(value) { return integer }
            if let number = Double(value), number.isFinite { return number }
        }
        return value
    }

    private static func bool(from value: String) -> Bool? {
        switch value.lowercased() {
        case "1", "true", "yes": return true
        case "0", "false", "no": return false
        default: return nil
        }
    }
}
