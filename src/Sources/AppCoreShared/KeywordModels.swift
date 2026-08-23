import Foundation
import Combine

/// Reconstructed Keyword model with Hierarchy support (MET-003).
/// Based on P1::DataCore::Tree<Keyword> architecture.
public class KeywordEntry: Identifiable, Codable, ObservableObject {
    public let id: String
    @Published public var name: String
    public weak var parent: KeywordEntry? {
        didSet {
            storedParentID = parent?.id
        }
    }
    @Published public var children: [KeywordEntry]? = nil

    private var storedParentID: String?

    /// Remains available after decoding, before the manager has re-linked the parent object.
    public var parentID: String? {
        parent?.id ?? storedParentID
    }

    public init(id: String = UUID().uuidString, name: String, parent: KeywordEntry? = nil) {
        self.id = id
        self.name = name
        self.parent = parent
        self.storedParentID = parent?.id
    }
    
    /// Returns the full hierarchical path string.
    /// Original C1 uses '>' or '|' as separators.
    public var fullPath: String {
        if let parent = parent {
            return "\(parent.fullPath) > \(name)"
        }
        return name
    }
    
    // Codable conformance (simplified)
    enum CodingKeys: String, CodingKey {
        case id, name, parentID
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(parentID, forKey: .parentID)
    }
    
    required public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        parent = nil
        storedParentID = try container.decodeIfPresent(String.self, forKey: .parentID)
    }
}

/// Reconstructed Keyword Dictionary / Library (MET-004).
/// Mimics _TtC13AppCoreShared21KeywordLibraryManager.
public class KeywordLibrary: ObservableObject {
    @Published public var rootKeywords: [KeywordEntry] = []

    public init() {}

    /// Adds a root or child keyword, returning an existing sibling with the same name when present.
    @discardableResult
    public func addKeyword(name: String, parent: KeywordEntry? = nil) -> KeywordEntry {
        let siblings = parent?.children ?? rootKeywords
        if let existing = siblings.first(where: { $0.name == name }) {
            return existing
        }

        let keyword = KeywordEntry(name: name, parent: parent)
        if let parent {
            if parent.children == nil {
                parent.children = []
            }
            parent.children?.append(keyword)
        } else {
            rootKeywords.append(keyword)
        }
        return keyword
    }

    public func children(of keyword: KeywordEntry) -> [KeywordEntry] {
        keyword.children ?? []
    }

    public func keyword(withID id: String) -> KeywordEntry? {
        var pending = rootKeywords
        while let candidate = pending.popLast() {
            if candidate.id == id {
                return candidate
            }
            pending.append(contentsOf: candidate.children ?? [])
        }
        return nil
    }

    /// Adds a keyword at a specific path (ex: "Places/France/Paris")
    public func addKeyword(at path: String) {
        let components = path
            .components(separatedBy: CharacterSet(charactersIn: ">|/"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var lastParent: KeywordEntry?

        for component in components {
            lastParent = addKeyword(name: component, parent: lastParent)
        }
    }
    
    /// Loads keywords from a flat text file (Lightroom/Media Pro format).
    public func importFromText(_ content: String) {
        let lines = content.components(separatedBy: .newlines)
        for line in lines where !line.isEmpty {
            // Logic to handle tabbed hierarchies (Lightroom style) or slash paths
            addKeyword(at: line)
        }
    }
}
