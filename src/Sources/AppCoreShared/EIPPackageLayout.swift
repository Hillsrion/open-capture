import Foundation

/// The package manifest and version-specific layout measured in Capture One 16.7.
struct EIPPackageLayout {
    struct Profile {
        let id: String
        let path: String
    }

    static let settingsVersion = 1674
    static let settingsDirectory = "CaptureOne/Settings\(settingsVersion)"
    static let currentManifestName = "manifest\(settingsVersion).xml"
    static let settingVersions = [
        50, 70, 80, 81, 82, 90, 91, 100, 110, 120, 130, 131, 140, 141, 152, 165, 166, 1664, 1665, 1670, 1674
    ]

    let rawPath: String
    let settingsPath: String?
    let maskPath: String?
    let lccs: [Profile]
    let iccs: [Profile]

    static func settingsPath(for rawPath: String) -> String {
        "\(settingsDirectory)/\((rawPath as NSString).lastPathComponent).cos"
    }

    static func read(from directory: URL) throws -> EIPPackageLayout? {
        try read { name in
            let url = directory.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try XMLDocument(contentsOf: url, options: [.nodeLoadExternalEntitiesNever]).rootElement()
        }
    }

    static func read(manifestRoot: (String) throws -> XMLElement?) throws -> EIPPackageLayout? {
        guard let root = try manifestRoot("manifest.xml"), root.name == "Manifest" else { return nil }
        let base = try manifest(root)
        for version in settingVersions.reversed() {
            guard let root = try manifestRoot("manifest\(version).xml") else { continue }
            guard root.name == "Manifest" else {
                throw EIPError.invalidArchive("Invalid versioned EIP manifest")
            }
            let layout = try manifest(root)
            guard layout.rawPath == base.rawPath else {
                throw EIPError.invalidArchive("EIP manifests disagree about the RAW path")
            }
            return layout
        }
        return base
    }

    private static func manifest(_ root: XMLElement) throws -> EIPPackageLayout {
        guard let file = root.elements(forName: "File").first,
              let raw = text(file, "RawPath") else {
            throw EIPError.invalidArchive("EIP manifest does not describe a RAW file")
        }
        return EIPPackageLayout(
            rawPath: raw, settingsPath: text(file, "SettingsPath"), maskPath: text(file, "CoMaskPath"),
            lccs: try profiles(file, list: "LCCs", entry: "LCCPath", identifier: "LccID"),
            iccs: try profiles(file, list: "ICCs", entry: "ICCPath", identifier: "IccID")
        )
    }

    private static func text(_ root: XMLElement, _ tag: String) -> String? {
        guard let value = root.elements(forName: tag).first?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private static func profiles(
        _ file: XMLElement, list: String, entry: String, identifier: String
    ) throws -> [Profile] {
        try (file.elements(forName: list).first?.elements(forName: entry) ?? []).map {
            guard let id = $0.attribute(forName: identifier)?.stringValue, !id.isEmpty,
                  let path = $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else {
                throw EIPError.invalidArchive("Invalid EIP profile entry")
            }
            return Profile(id: id, path: path)
        }
    }

    func writeManifests(to directory: URL) throws {
        try writeManifest(name: "manifest.xml", to: directory, baseline: true, includesAdjustments: false)
        for version in Self.settingVersions {
            try writeManifest(
                name: "manifest\(version).xml", to: directory,
                baseline: false, includesAdjustments: version == Self.settingsVersion
            )
        }
    }

    func writeSettingsManifest(to directory: URL) throws {
        let url = directory.appendingPathComponent(Self.currentManifestName)
        if FileManager.default.fileExists(atPath: url.path) {
            let document = try XMLDocument(contentsOf: url, options: [.nodeLoadExternalEntitiesNever])
            guard let root = document.rootElement(), let settingsPath else {
                throw EIPError.invalidArchive("Invalid settings manifest")
            }
            try Self.update("SettingsPath", to: settingsPath, in: root)
            try root.xmlString(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
                .write(to: url, atomically: true, encoding: .utf8)
        } else {
            try writeManifest(name: Self.currentManifestName, to: directory, baseline: false, includesAdjustments: true)
        }
    }

    func adjustmentManifest(settingsPath: String?, maskPath: String?, currentRoot: XMLElement?, lcc: Profile? = nil) throws -> Data {
        let root = currentRoot ?? manifestElement(baseline: false, includesAdjustments: true)
        if let settingsPath { try Self.update("SettingsPath", to: settingsPath, in: root) }
        if let maskPath { try Self.update("CoMaskPath", to: maskPath, in: root) }
        if let lcc {
            guard let file = root.elements(forName: "File").first, file.elements(forName: "LCCs").count <= 1 else {
                throw EIPError.invalidArchive("Invalid LCC profile list")
            }
            let list = Self.profileElements([lcc], list: "LCCs", entry: "LCCPath", identifier: "LccID")
            if let existing = file.elements(forName: "LCCs").first, let child = list.children?.first {
                child.detach()
                existing.addChild(child)
            } else {
                file.addChild(list)
            }
        }
        return Data(root.xmlString(options: [.nodePrettyPrint, .nodeCompactEmptyElement]).utf8)
    }

    private static func update(_ tag: String, to path: String, in root: XMLElement) throws {
        guard root.name == "Manifest", let file = root.elements(forName: "File").first else {
            throw EIPError.invalidArchive("Invalid versioned EIP manifest")
        }
        if let element = file.elements(forName: tag).first { element.stringValue = path }
        else { file.addChild(XMLElement(name: tag, stringValue: path)) }
    }

    private func writeManifest(
        name: String, to directory: URL, baseline: Bool, includesAdjustments: Bool
    ) throws {
        try manifestElement(baseline: baseline, includesAdjustments: includesAdjustments)
            .xmlString(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
            .write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func manifestElement(baseline: Bool, includesAdjustments: Bool) -> XMLElement {
        let root = XMLElement(name: "Manifest")
        if baseline { root.addChild(XMLElement(name: "Platform", stringValue: "0")) }

        let file = XMLElement(name: "File")
        root.addChild(file)
        file.addChild(XMLElement(name: "RawPath", stringValue: rawPath))
        if includesAdjustments {
            if let settingsPath { file.addChild(XMLElement(name: "SettingsPath", stringValue: settingsPath)) }
            file.addChild(Self.profileElements(lccs, list: "LCCs", entry: "LCCPath", identifier: "LccID"))
            file.addChild(Self.profileElements(iccs, list: "ICCs", entry: "ICCPath", identifier: "IccID"))
            if let maskPath { file.addChild(XMLElement(name: "CoMaskPath", stringValue: maskPath)) }
        }

        if baseline {
            root.addChild(XMLElement(name: "Version", stringValue: "1"))
            root.addChild(XMLElement(name: "MinorVersion", stringValue: "3"))
            root.addChild(XMLElement(name: "Type", stringValue: "0"))
        }

        return root
    }

    private static func profileElements(
        _ profiles: [Profile], list: String, entry: String, identifier: String
    ) -> XMLElement {
        let node = XMLElement(name: list)
        for profile in profiles {
            let child = XMLElement(name: entry, stringValue: profile.path)
            if let attribute = XMLNode.attribute(withName: identifier, stringValue: profile.id) as? XMLNode {
                child.addAttribute(attribute)
            }
            node.addChild(child)
        }
        return node
    }
}
