import Foundation

/// Rebases a directory subtree using path components, never a textual sibling prefix.
public struct FolderPathRelocation {
    public let source: URL
    public let destination: URL

    public init(source: URL, destination: URL) {
        self.source = source.standardizedFileURL
        self.destination = destination.standardizedFileURL
    }

    public func relocate(_ url: URL) -> URL? {
        let components = url.standardizedFileURL.pathComponents
        let prefix = source.pathComponents
        guard components.starts(with: prefix) else { return nil }
        return components.dropFirst(prefix.count).reduce(destination) {
            $0.appendingPathComponent($1)
        }.standardizedFileURL
    }

    public func relocateStoredPath(_ path: String, relativeTo root: URL?) -> String? {
        if (path as NSString).isAbsolutePath {
            return relocate(URL(fileURLWithPath: path))?.path
        }
        guard !path.isEmpty, let root,
              let relocated = relocate(root.appendingPathComponent(path)) else { return nil }
        return Self.relativePath(from: root, to: relocated)
    }

    public static func relativePath(from root: URL, to url: URL) -> String {
        let base = root.standardizedFileURL.pathComponents
        let target = url.standardizedFileURL.pathComponents
        let common = zip(base, target).prefix { $0 == $1 }.count
        let components = Array(repeating: "..", count: base.count - common) + target.dropFirst(common)
        return components.isEmpty ? "." : components.joined(separator: "/")
    }
}
