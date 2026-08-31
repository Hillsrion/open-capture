import Foundation
import ImageCore

/// High-level wrapper for an export recipe.
/// Based on _TtC12AppCoreShared12OutputRecipe metadata.
public class OutputRecipe: BaseObject, Identifiable, ExportRecipeInfo {
    public var id: String { name }
    public let mcRecipe: MCRecipe
    
    public enum FileFormat: String, Codable, CaseIterable {
        case jpeg = "JPEG"
        case tiff = "TIFF"
        case png = "PNG"
        case psd = "PSD"
        case dng = "DNG"
    }
    
    public enum ScaleType: Int, Codable {
        case fixed = 0
        case width = 1
        case height = 2
        case longEdge = 3
        case shortEdge = 4
        case widthAndHeight = 5
        case percentage = 6
    }

    public enum TIFFCompression: Int, Codable, CaseIterable {
        case none = 1
        case lzw = 5
        case zip = 8

        public var title: String {
            switch self {
            case .none: return "None"
            case .lzw: return "LZW"
            case .zip: return "ZIP"
            }
        }
    }
    
    public init(name: String, recipe: MCRecipe, context: ObjectContext) {
        self.mcRecipe = recipe
        self._name = name
        super.init(managedObjectContext: context)
    }
    
    private var _name: String = "Untitled Recipe"
    public var name: String {
        get { _name }
        set {
            _name = newValue
            notifyChange()
        }
    }
    
    public var format: FileFormat {
        get {
            let val = mcRecipe.objectForKey("MCRecipeKeyFileFormat") as? String ?? "JPEG"
            return FileFormat(rawValue: val) ?? .jpeg
        }
        set {
            mcRecipe.setObject(newValue.rawValue, forKey: "MCRecipeKeyFileFormat")
            notifyChange()
        }
    }
    
    public var jpegQuality: Int {
        get { number(forKey: "MCRecipeKeyJpegQuality")?.intValue ?? 80 }
        set {
            mcRecipe.setObject(min(max(newValue, 0), 100), forKey: "MCRecipeKeyJpegQuality")
            notifyChange()
        }
    }
    
    public var iccProfile: String {
        get { return mcRecipe.objectForKey("MCRecipeKeyICCOutputProfile") as? String ?? "Adobe RGB (1998)" }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyICCOutputProfile")
            notifyChange()
        }
    }
    
    public var scaleType: ScaleType {
        get {
            let val = number(forKey: "MCRecipeKeyScaleType")?.intValue ?? 0
            return ScaleType(rawValue: val) ?? .fixed
        }
        set {
            mcRecipe.setObject(newValue.rawValue, forKey: "MCRecipeKeyScaleType")
            notifyChange()
        }
    }

    /// Value associated with width, height, edge or percentage scaling modes.
    public var scaleValue: Double {
        get { number(forKey: "MCRecipeKeyScaleValue")?.doubleValue ?? 100.0 }
        set {
            mcRecipe.setObject(max(newValue, 1), forKey: "MCRecipeKeyScaleValue")
            notifyChange()
        }
    }

    /// Secondary dimension used by Capture One's Width x Height bounding-box mode.
    public var scaleHeight: Double {
        get { number(forKey: "MCRecipeKeyScaleHeight")?.doubleValue ?? scaleValue }
        set {
            mcRecipe.setObject(max(newValue, 1), forKey: "MCRecipeKeyScaleHeight")
            notifyChange()
        }
    }

    public var neverUpscale: Bool {
        get { bool(forKey: "MCRecipeKeyNeverUpscale", default: true) }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyNeverUpscale")
            notifyChange()
        }
    }

    public var resolution: Double {
        get { number(forKey: "MCRecipeKeyResolution")?.doubleValue ?? 300.0 }
        set {
            mcRecipe.setObject(max(newValue, 1), forKey: "MCRecipeKeyResolution")
            notifyChange()
        }
    }

    public var bitsPerChannel: Int {
        get { number(forKey: "MCRecipeKeyBits")?.intValue ?? (format == .tiff ? 16 : 8) }
        set {
            let supportedValue = newValue > 8 ? 16 : 8
            mcRecipe.setObject(supportedValue, forKey: "MCRecipeKeyBits")
            notifyChange()
        }
    }

    public var tiffCompression: TIFFCompression {
        get {
            let rawValue = number(forKey: "MCRecipeKeyTiffCompression")?.intValue ?? TIFFCompression.lzw.rawValue
            return TIFFCompression(rawValue: rawValue) ?? .lzw
        }
        set {
            mcRecipe.setObject(newValue.rawValue, forKey: "MCRecipeKeyTiffCompression")
            notifyChange()
        }
    }

    public var includeCopyrightMetadata: Bool {
        get { bool(forKey: "MCRecipeKeyMetadataIncludeCopyright", default: true) }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyMetadataIncludeCopyright")
            notifyChange()
        }
    }

    public var includeGPSMetadata: Bool {
        get { bool(forKey: "MCRecipeKeyMetadataIncludeGPS", default: false) }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyMetadataIncludeGPS")
            notifyChange()
        }
    }

    public var includeCameraMetadata: Bool {
        get { bool(forKey: "MCRecipeKeyMetadataIncludeCamera", default: true) }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyMetadataIncludeCamera")
            notifyChange()
        }
    }
    
    public var isEnabled: Bool = true {
        didSet { notifyChange() }
    }
    
    public var outputFolder: String? {
        get { return mcRecipe.objectForKey("MCRecipeKeyDestinationRootFolder") as? String }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyDestinationRootFolder")
            notifyChange()
        }
    }

    public var outputSubfolder: String {
        get { return mcRecipe.objectForKey("MCRecipeKeyDestinationSubFolder") as? String ?? "" }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyDestinationSubFolder")
            notifyChange()
        }
    }
    
    public var fileNameTokens: String {
        get { return mcRecipe.objectForKey("MCRecipeKeyNamingFormat") as? String ?? "[Image Name]" }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyNamingFormat")
            notifyChange()
        }
    }
    
    // EIP Support (CORE-006)
    public var packAsEIP: Bool {
        get { return mcRecipe.objectForKey("MCRecipeKeyPackAsEIP") as? Bool ?? false }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyPackAsEIP")
            notifyChange()
        }
    }
    
    // Annotations Support (UI-204)
    public var includeAnnotations: Bool {
        get { return mcRecipe.objectForKey("MCRecipeKeyIncludeAnnotations") as? Bool ?? false }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyIncludeAnnotations")
            notifyChange()
        }
    }
    
    public var annotationsAsLayer: Bool {
        get { return mcRecipe.objectForKey("MCRecipeKeyAnnotationsAsLayer") as? Bool ?? false }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyAnnotationsAsLayer")
            notifyChange()
        }
    }

    public var preferredFileExtension: String {
        switch format {
        case .jpeg: return "jpg"
        case .tiff: return "tif"
        case .png: return "png"
        case .psd: return "psd"
        case .dng: return "dng"
        }
    }

    private func number(forKey key: String) -> NSNumber? {
        let value = mcRecipe.objectForKey(key)
        if let number = value as? NSNumber { return number }
        if let string = value as? String, let double = Double(string) { return NSNumber(value: double) }
        return nil
    }

    private func bool(forKey key: String, default defaultValue: Bool) -> Bool {
        let value = mcRecipe.objectForKey(key)
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            return ["1", "true", "yes"].contains(string.lowercased())
        }
        return defaultValue
    }
}

/// Manages the collection of recipes.
/// Based on _TtC12AppCoreShared19OutputRecipeManager.
public class OutputRecipeManager: ObservableObject {
    public static let shared = OutputRecipeManager() // Make it a singleton for easier access
    
    @Published public var recipes: [OutputRecipe] = []
    
    // The "primary" recipe is the one that settings are being edited for (orange highlight)
    @Published public var primaryRecipe: OutputRecipe?
    
    public init() {}
    
    public func addRecipe(_ recipe: OutputRecipe) {
        recipes.append(recipe)
        if primaryRecipe == nil {
            primaryRecipe = recipe
        }
    }
    
    public func removeRecipe(_ recipe: OutputRecipe) {
        recipes.removeAll { $0 === recipe }
        if primaryRecipe === recipe {
            primaryRecipe = recipes.first
        }
    }
    
    public var activeRecipes: [OutputRecipe] {
        return recipes.filter { $0.isEnabled }
    }
    
    public static func defaultManager() -> OutputRecipeManager {
        let manager = OutputRecipeManager()
        // Add some default recipes
        let context = ObjectContext()
        manager.addRecipe(OutputRecipe(name: "JPEG Full Size", recipe: MCRecipe(dictionary: [:]), context: context))
        manager.recipes.last?.format = .jpeg
        
        manager.addRecipe(OutputRecipe(name: "TIFF 16-bit", recipe: MCRecipe(dictionary: [:]), context: context))
        manager.recipes.last?.format = .tiff
        
        manager.primaryRecipe = manager.recipes.first
        return manager
    }
}
