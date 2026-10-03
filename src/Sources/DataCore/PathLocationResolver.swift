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
            return URL(fileURLWithPath: macRoot, isDirectory: true)
                .appendingPathComponent(path, isDirectory: true).standardizedFileURL
        }
        guard !path.isEmpty, (path as NSString).isAbsolutePath else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }
}
