import Foundation

/// Resolves Capture One's PathLocation rows without changing their stored path style.
public enum PathLocationResolver {
    public static func resolve(_ row: [String: Any], documentFolder: URL?) -> URL? {
        let path = row["ZRELATIVEPATH"] as? String ?? ""
        if (row["ZISRELATIVE"] as? Int ?? 0) != 0 {
            return documentFolder?.appendingPathComponent(path, isDirectory: true).standardizedFileURL
        }
        let macRoot = row["ZMACROOT"] as? String ?? ""
        if !macRoot.isEmpty {
            // Native _resolvedPath (0x159720) maps URL-scheme network roots back to
            // /Volumes/<share>, rather than treating "smb://..." as a local directory.
            if macRoot.contains("://") {
                guard let network = URL(string: macRoot), let host = network.host else { return nil }
                let share = network.pathComponents.last(where: { $0 != "/" }) ?? host
                return URL(fileURLWithPath: "/Volumes", isDirectory: true)
                    .appendingPathComponent(share, isDirectory: true)
                    .appendingPathComponent(path, isDirectory: true).standardizedFileURL
            }
            return URL(fileURLWithPath: macRoot, isDirectory: true)
                .appendingPathComponent(path, isDirectory: true).standardizedFileURL
        }
        let volume = row["ZVOLUME"] as? String ?? ""
        if !volume.isEmpty {
            // Native volume-only rows are valid even without ZMACROOT (0x159990).
            let volumesRoot = URL(fileURLWithPath: "/Volumes", isDirectory: true)
            var volumeURL = volumesRoot.appendingPathComponent(volume, isDirectory: true)
            if !FileManager.default.fileExists(atPath: volumeURL.path) {
                // Measured remount disambiguation: MOPathLocation caches
                // volumeLowercaseCached, so a share that remounts under different
                // casing still matches its stored location; LeafVolumeCache drops
                // its leaf-path facts on didUnmountVolume: and re-learns them.
                if let remounted = Self.remountedVolume(named: volume, in: volumesRoot) {
                    volumeURL = volumesRoot.appendingPathComponent(remounted, isDirectory: true)
                }
            }
            return volumeURL
                .appendingPathComponent(path, isDirectory: true).standardizedFileURL
        }
        // Compatibility with older reconstructed absolute-path rows. Windows-only roots
        // still need C1's drive-to-mounted-volume mapping before they can be resolved here.
        guard !path.isEmpty, (path as NSString).isAbsolutePath else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }

    /// Finds a mounted entry matching the stored volume name case-insensitively -
    /// the remount case MOPathLocation's volumeLowercaseCached exists for.
    public static func remountedVolume(named volume: String, in directory: URL) -> String? {
        let mounted = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return mounted.first { $0.compare(volume, options: [.caseInsensitive]) == .orderedSame }
    }
}
