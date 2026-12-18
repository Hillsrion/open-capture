import Foundation

extension EIPManager {
    func packSource(
        at original: URL, outputURL: URL, maskURL: URL? = nil, settingsData: Data? = nil, maskData: Data? = nil,
        iccURL: URL? = nil, requiresMask: Bool = false, lcc: LCCAdjustment? = nil
    ) throws {
        let auxiliaries = try sourceAdjustmentURLs(at: original)
        var staging: URL?
        defer { if let staging { try? FileManager.default.removeItem(at: staging) } }
        func stage(_ bytes: Data?, name: String = "adjustments", extension ext: String) throws -> URL? {
            guard let bytes else { return nil }
            if staging == nil {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("eip-export-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                staging = directory
            }
            guard let staging else { return nil }
            let file = staging.appendingPathComponent(name).appendingPathExtension(ext)
            try bytes.write(to: file)
            return file
        }
        let settings = try stage(settingsData, extension: "cos") ?? auxiliaries.settings
        let mask = try stage(maskData, extension: "comask") ?? maskURL ?? auxiliaries.mask
        guard !requiresMask || mask != nil else { throw PersistedMaskLoader.Failure.missingArchive }
        var profiles = auxiliaries.lccs
        if let lcc {
            let name = original.lastPathComponent + "." + lcc.id
            profiles.removeAll { $0.deletingPathExtension().lastPathComponent == name }
            if let file = try stage(lcc.data, name: name, extension: "lcc") { profiles.append(file) }
        }
        try packToEIP(
            rawURL: original, settingsURL: settings, iccURL: iccURL, maskURL: mask,
            lccURLs: profiles, additionalICCURLs: auxiliaries.iccs, outputURL: outputURL
        )
    }

    func sourceAdjustmentURLs(at original: URL) throws -> (settings: URL?, mask: URL?, lccs: [URL], iccs: [URL]) {
        let inventory = try CatalogExportAuxiliaries.inventory(
            originalURL: original, source: .session(hasDocument: false),
            settingsFolderName: NativeImageSettings.settingsFolder(for: original),
            options: [.settings, .masks, .lccs, .iccs]
        )
        let settings = inventory.files.first { $0.kind == .settings }?.sourceURL ?? adjacent("cos", to: original)
        let mask = inventory.files.first { $0.kind == .localAdjustmentMask }?.sourceURL
            ?? adjacent("comask", to: original)
        return (settings, mask, inventory.files.filter { $0.kind == .lcc }.map(\.sourceURL),
                inventory.files.filter { $0.kind == .icc }.map(\.sourceURL))
    }

    private func adjacent(_ ext: String, to original: URL) -> URL? {
        let candidates = [
            original.deletingPathExtension().appendingPathExtension(ext), original.appendingPathExtension(ext)
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
