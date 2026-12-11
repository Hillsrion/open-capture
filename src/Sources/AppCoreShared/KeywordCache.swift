import Foundation
import DataCore

/// Reconstructed Keyword Cache for a session (CORE-005).
/// Based on disassembly of DocumentKeywordCache.
public class DocumentKeywordCache: ObservableObject {
    @Published public var library: KeywordLibrary
    private let session: SessionBase
    
    public init(session: SessionBase) {
        self.session = session
        self.library = KeywordLibrary()
        loadFromDatabase()
    }
    
    /// Loads all keywords from the session database.
    public func loadFromDatabase() {
        guard DataCoreManager.shared.db != nil else { return }
        do {
            let reader = DataCoreManager.shared.reader()
            let rows = try reader.fetchAllKeywords()
            
            var entries: [KeywordEntry] = []
            for row in rows {
                if let uuid = row["ZUUID"] as? String,
                   let name = row["ZNAME"] as? String {
                    // Reconstructed: parent logic would require re-linking after all entries are loaded
                    let entry = KeywordEntry(id: uuid, name: name, parent: nil)
                    entries.append(entry)
                }
            }
            
            DispatchQueue.main.async {
                self.library.rootKeywords = entries
            }
        } catch {
            print("[KeywordCache] Failed to load keywords: \(error)")
        }
    }
    
    public func assignKeyword(_ keyword: KeywordEntry, to variant: VariantBase) {
        let path = VariantBase.keywordPath(keyword)
        guard !variant.keywords.contains(where: { VariantBase.keywordPath($0) == path }) else { return }
        variant.persistAssignedKeywords(variant.keywords + [keyword])
    }

    public func removeKeyword(_ keyword: KeywordEntry, from variant: VariantBase) {
        variant.persistAssignedKeywords(variant.keywords.filter { $0.id != keyword.id })
    }
}
