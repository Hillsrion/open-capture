import Foundation
import SQLite3

/// Reconstructed logic for Catalog and Session project management.
public class DatabaseProjectManager {
    
    public enum DocumentType: Int16 {
        case session = 0
        case catalog = 1
    }
    
    public static let shared = DatabaseProjectManager()
    
    private init() {}
    
    /// Reconstructed logic for creating a new Capture One project database.
    public func createProject(at url: URL, type: DocumentType, author: String = "Reconstructed") throws {
        let manager = DataCoreManager.shared
        try manager.openDatabase(at: url)
        
        // 1. Initialize Schema
        try manager.execute(query: DatabaseSchema.createTablesQuery)
        try manager.execute(query: DatabaseSchema.seedEntitiesQuery)

        // 2. Set Version Info (measured from the original 16.7 session document)
        let uuid = UUID().uuidString
        let timestamp = Date().timeIntervalSince1970

        let versionQuery = """
        INSERT INTO ZVERSIONINFO (Z_ENT, ZVERSION, ZCOMPATIBLEVERSION, ZAUTHOR, ZCOMPATIBILITY, ZFORMAT)
        VALUES (32, 1650, 1650, '\(author)', '9.0.0 Mac / 9.0.0 Win / 0.1.0 iOS', '16.5.9.7 Studio Mac');
        """
        try manager.execute(query: versionQuery)

        // 3. Initialize Document Content (the original leaves Z_ENT empty on this singleton)
        let contentQuery = """
        INSERT INTO ZDOCUMENTCONTENT (Z_ENT, Z_PK, ZDOCUMENTUUID, ZDOCUMENTTYPE, ZDATECREATED)
        VALUES (NULL, 1, '\(uuid)', \(type.rawValue), \(timestamp));
        """
        try manager.execute(query: contentQuery)
        
        print("Project created successfully at \(url.path)")
    }
}
