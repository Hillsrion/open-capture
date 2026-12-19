import Foundation

/// Service responsible for parsing delimited lists into a hierarchical folder structure.
public class COFolderTemplateService {
    
    public init() {}
    
    /// Parses a delimited string into a list of relative paths.
    /// Supports hierarchy using `/` and common delimiters like `,`, `;`, or newlines.
    public func parseDelimitedList(_ input: String) -> [String] {
        let delimiters = CharacterSet(charactersIn: ",;\n")
        let components = input.components(separatedBy: delimiters)
        
        return components
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
    
    /// Expands a list of relative paths into a full hierarchy.
    /// Example: ["Capture", "Selects", "Output", "Trash/JPG", "Trash/TIF"]
    /// returns all unique paths including parents.
    public func expandHierarchy(_ paths: [String]) -> [String] {
        var allPaths = Set<String>()
        
        for path in paths {
            let components = path.components(separatedBy: "/")
            var currentPath = ""
            for component in components {
                if currentPath.isEmpty {
                    currentPath = component
                } else {
                    currentPath += "/" + component
                }
                allPaths.insert(currentPath)
            }
        }
        
        return Array(allPaths).sorted()
    }
    
    /// Evaluates tokens in the paths using the provided TokenEvaluator.
    public func evaluatePaths(_ paths: [String], evaluator: TokenEvaluator, context: TokenEvaluator.Context) -> [String] {
        return paths.map { evaluator.evaluate(format: $0, context: context) }
    }
}

extension COFolderTemplateService {
    public enum Delimiter: String, CaseIterable {
        case newLine = "New Line"
        case comma = "Comma"
        case semicolon = "Semicolon"
        case tab = "Tab"

        var separators: CharacterSet {
            switch self {
            case .newLine: return .newlines
            case .comma: return CharacterSet(charactersIn: ",")
            case .semicolon: return CharacterSet(charactersIn: ";")
            case .tab: return CharacterSet(charactersIn: "\t")
            }
        }
    }

    public func parseDelimitedList(_ input: String, delimiter: Delimiter) -> [String] {
        input.components(separatedBy: delimiter.separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public struct Series: Equatable {
        public var format: String
        public var count: Int
        public var start: Int

        public init(format: String, count: Int = 1, start: Int = 1) {
            self.format = format
            self.count = count
            self.start = start
        }

        fileprivate func names(sessionName: String) throws -> [String] {
            guard start >= 0, start <= Int.max - (count - 1) else {
                throw CreationError.invalidCounter
            }
            let values = (0..<count).map { offset in
                let value = start + offset
                var name = format
                for digits in 1...6 {
                    name = name.replacingOccurrences(of: "[\(digits) Digit Counter]",
                                                     with: String(format: "%0*ld", digits, value))
                }
                return name.replacingOccurrences(of: "[Session Name]", with: sessionName)
            }
            guard Set(values).count == count else { throw CreationError.duplicate }
            return values
        }
    }

    private enum CreationError: LocalizedError {
        case invalidCount, invalidCounter, duplicate

        var errorDescription: String? {
            switch self {
            case .invalidCount: return "Choose positive counts producing at most 10,000 folder paths."
            case .invalidCounter: return "Choose a nonnegative counter start within the supported range."
            case .duplicate: return "Insert a counter to give each folder a different name."
            }
        }
    }

    public func generate(_ parents: Series, children: Series?, sessionName: String) throws -> [String] {
        // Bound expansion before allocating the preview or iterating either range.
        let childCount = children?.count ?? 1
        guard childCount > 0, parents.count > 0, parents.count <= 10_000 / childCount else {
            throw CreationError.invalidCount
        }
        let roots = try parents.names(sessionName: sessionName)
        guard let children else { return roots }
        let leaves = try children.names(sessionName: sessionName)
        return roots.flatMap { root in leaves.map { root + "/" + $0 } }
    }
}
