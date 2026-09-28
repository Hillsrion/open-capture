import Foundation

/// Reconstructed Token Naming Manager (LOGIC-204).
/// Resolves strings like "[Image Name]_[Sequence ID]" based on variant metadata.
public class COTokenNamingManager {
    public static let shared = COTokenNamingManager()
    
    private init() {}
    
    public func resolve(format: String, variant: VariantBase, counter: Int, jobName: String = "", recipe: OutputRecipe? = nil) -> String {
        let tokens = CaptureNamingFormatter.parse(formatString: format)
        return resolve(tokens: tokens, variant: variant, counter: counter, jobName: jobName, recipe: recipe)
    }
    
    public func resolve(tokens: [CaptureNamingToken], variant: VariantBase, counter: Int, jobName: String = "", recipe: OutputRecipe? = nil) -> String {
        var result = ""
        
        for token in tokens {
            switch token.type {
            case .camera:
                result += variant.cameraName ?? "Unknown Camera"
            case .date:
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyyMMdd"
                result += formatter.string(from: Date())
            case .counter:
                result += String(format: "%04d", counter)
            case .sessionName:
                result += "CaptureSession" // Placeholder for real session name
            case .imageName:
                result += variant.image?.displayName ?? "Untitled"
            case .jobName:
                result += jobName.isEmpty ? "Job" : jobName
            case .recipeName:
                result += recipe?.name ?? "Recipe"
            case .subfolder:
                result += "Selects"
            case .delimiter:
                result += "_"
            case .customText:
                result += token.name
            }
        }
        
        return result
    }
}

extension VariantBase {
    public var cameraName: String? {
        // Reconstructed from v16.5 metadata: ZCAMERA
        return (mcVariant?.objectForKey( "ZCAMERA") as? String)
    }
    
    public var renameName: String? {
        return (mcVariant?.objectForKey( "ZNAME") as? String)
    }
}
