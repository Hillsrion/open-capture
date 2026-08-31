import Foundation
import ImageCore

/// High-level wrapper for an export recipe.
/// Based on _TtC12AppCoreShared12OutputRecipe metadata.
public class OutputRecipe: BaseObject, Identifiable, ExportRecipeInfo {
    public let id: String
    public let mcRecipe: MCRecipe

    private enum Key {
        static let enabled = "MCRecipeKeyRecipeEnabled"
        static let name = "MCRecipeKeyRecipeName"
        static let uniqueIdentifier = "MCRecipeKeyRecipeUniqueIdentifier"
        static let sortIndex = "MCRecipeKeyRecipeSortIndex"
        static let fileName = "MCRecipeKeyFileName"
        static let scalingMethod = "MCRecipeKeyScalingMethod"
        static let scalingFixed = "MCRecipeKeyScalingFixed"
        static let scalingWidth = "MCRecipeKeyScalingWidth"
        static let scalingHeight = "MCRecipeKeyScalingHeight"
        static let scalingLongEdge = "MCRecipeKeyScalingLongEdge"
        static let scalingShortEdge = "MCRecipeKeyScalingShortEdge"
        static let scalingSize = "MCRecipeKeyScalingSize"
        static let scalingWidthByHeight = "MCRecipeKeyScalingWidthByHeight"
        static let scalingNeverUpscale = "MCRecipeKeyScalingNeverUpscale"
        static let tiffBitDepth = "MCRecipeKeyTiffBitDepth"
        static let tiffCompression = "MCRecipeKeyTiffCompressionMethod"
        static let metadataCamera = "MCRecipeKeyMetadataIncludeCameraData"
    }
    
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

    public enum WatermarkType: Int, Codable, CaseIterable {
        case none = 0
        case text = 1
        case image = 2
    }
    
    public init(name: String, recipe: MCRecipe, context: ObjectContext) {
        self.mcRecipe = recipe
        let existingID = recipe.objectForKey(Key.uniqueIdentifier) as? String
        let resolvedID = existingID ?? UUID().uuidString
        self.id = resolvedID
        if existingID == nil { recipe.setObject(resolvedID, forKey: Key.uniqueIdentifier) }
        if recipe.objectForKey(Key.name) == nil { recipe.setObject(name, forKey: Key.name) }
        super.init(managedObjectContext: context)
    }
    
    public var name: String {
        get { mcRecipe.objectForKey(Key.name) as? String ?? "Untitled Recipe" }
        set {
            mcRecipe.setObject(newValue, forKey: Key.name)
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
            let val = number(forKey: Key.scalingMethod)?.intValue
                ?? number(forKey: "MCRecipeKeyScaleType")?.intValue
                ?? 0
            return ScaleType(rawValue: val) ?? .fixed
        }
        set {
            mcRecipe.setObject(newValue.rawValue, forKey: Key.scalingMethod)
            notifyChange()
        }
    }

    /// Value associated with width, height, edge or percentage scaling modes.
    public var scaleValue: Double {
        get {
            number(forKey: scaleValueKey)?.doubleValue
                ?? number(forKey: "MCRecipeKeyScaleValue")?.doubleValue
                ?? 100.0
        }
        set {
            mcRecipe.setObject(max(newValue, 1), forKey: scaleValueKey)
            notifyChange()
        }
    }

    /// Secondary dimension used by Capture One's Width x Height bounding-box mode.
    public var scaleHeight: Double {
        get {
            number(forKey: Key.scalingWidthByHeight)?.doubleValue
                ?? number(forKey: "MCRecipeKeyScaleHeight")?.doubleValue
                ?? scaleValue
        }
        set {
            mcRecipe.setObject(max(newValue, 1), forKey: Key.scalingWidthByHeight)
            notifyChange()
        }
    }

    public var neverUpscale: Bool {
        get {
            if mcRecipe.objectForKey(Key.scalingNeverUpscale) != nil {
                return bool(forKey: Key.scalingNeverUpscale, default: true)
            }
            return bool(forKey: "MCRecipeKeyNeverUpscale", default: true)
        }
        set {
            mcRecipe.setObject(newValue, forKey: Key.scalingNeverUpscale)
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
        get {
            number(forKey: Key.tiffBitDepth)?.intValue
                ?? number(forKey: "MCRecipeKeyBits")?.intValue
                ?? (format == .tiff ? 16 : 8)
        }
        set {
            let supportedValue = newValue > 8 ? 16 : 8
            mcRecipe.setObject(supportedValue, forKey: Key.tiffBitDepth)
            notifyChange()
        }
    }

    public var tiffCompression: TIFFCompression {
        get {
            let rawValue = number(forKey: Key.tiffCompression)?.intValue
                ?? number(forKey: "MCRecipeKeyTiffCompression")?.intValue
                ?? TIFFCompression.lzw.rawValue
            return TIFFCompression(rawValue: rawValue) ?? .lzw
        }
        set {
            mcRecipe.setObject(newValue.rawValue, forKey: Key.tiffCompression)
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
        get {
            if mcRecipe.objectForKey(Key.metadataCamera) != nil {
                return bool(forKey: Key.metadataCamera, default: true)
            }
            return bool(forKey: "MCRecipeKeyMetadataIncludeCamera", default: true)
        }
        set {
            mcRecipe.setObject(newValue, forKey: Key.metadataCamera)
            notifyChange()
        }
    }
    
    public var isEnabled: Bool {
        get { bool(forKey: Key.enabled, default: true) }
        set {
            mcRecipe.setObject(newValue, forKey: Key.enabled)
            notifyChange()
        }
    }

    public var sortIndex: Int {
        get { number(forKey: Key.sortIndex)?.intValue ?? 0 }
        set {
            mcRecipe.setObject(newValue, forKey: Key.sortIndex)
            notifyChange()
        }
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
        get {
            mcRecipe.objectForKey(Key.fileName) as? String
                ?? mcRecipe.objectForKey("MCRecipeKeyNamingFormat") as? String
                ?? "[Image Name]"
        }
        set {
            mcRecipe.setObject(newValue, forKey: Key.fileName)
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

    public var includeOverlay: Bool {
        get { bool(forKey: "MCRecipeKeyIncludeOverlay", default: false) }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyIncludeOverlay")
            notifyChange()
        }
    }

    public var watermarkType: WatermarkType {
        get {
            let rawValue = number(forKey: "MCRecipeKeyWatermarkType")?.intValue ?? 0
            return WatermarkType(rawValue: rawValue) ?? .none
        }
        set {
            mcRecipe.setObject(newValue.rawValue, forKey: "MCRecipeKeyWatermarkType")
            notifyChange()
        }
    }

    public var watermarkText: String {
        get { mcRecipe.objectForKey("MCRecipeKeyWatermarkText") as? String ?? "© [Date] [Image Name]" }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyWatermarkText")
            notifyChange()
        }
    }

    public var watermarkImagePath: String {
        get { mcRecipe.objectForKey("MCRecipeKeyWatermarkImageFilePath") as? String ?? "" }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyWatermarkImageFilePath")
            notifyChange()
        }
    }

    public var watermarkOpacity: Double {
        get {
            let key = watermarkType == .image
                ? "MCRecipeKeyWatermarkImageOpacity"
                : "MCRecipeKeyWatermarkTextOpacity"
            return number(forKey: key)?.doubleValue ?? 100
        }
        set {
            let key = watermarkType == .image
                ? "MCRecipeKeyWatermarkImageOpacity"
                : "MCRecipeKeyWatermarkTextOpacity"
            mcRecipe.setObject(min(max(newValue, 0), 100), forKey: key)
            notifyChange()
        }
    }

    public var watermarkScale: Double {
        get {
            let key = watermarkType == .image
                ? "MCRecipeKeyWatermarkImageScale"
                : "MCRecipeKeyWatermarkTextScale"
            return number(forKey: key)?.doubleValue ?? 15
        }
        set {
            let key = watermarkType == .image
                ? "MCRecipeKeyWatermarkImageScale"
                : "MCRecipeKeyWatermarkTextScale"
            mcRecipe.setObject(min(max(newValue, 1), 100), forKey: key)
            notifyChange()
        }
    }

    public var watermarkPlacementH: Int {
        get {
            let key = watermarkType == .image
                ? "MCRecipeKeyWatermarkImagePlacementH"
                : "MCRecipeKeyWatermarkTextPlacementH"
            return min(max(number(forKey: key)?.intValue ?? 2, 0), 2)
        }
        set {
            let key = watermarkType == .image
                ? "MCRecipeKeyWatermarkImagePlacementH"
                : "MCRecipeKeyWatermarkTextPlacementH"
            mcRecipe.setObject(min(max(newValue, 0), 2), forKey: key)
            notifyChange()
        }
    }

    public var watermarkPlacementV: Int {
        get {
            let key = watermarkType == .image
                ? "MCRecipeKeyWatermarkImagePlacementV"
                : "MCRecipeKeyWatermarkTextPlacementV"
            return min(max(number(forKey: key)?.intValue ?? 0, 0), 2)
        }
        set {
            let key = watermarkType == .image
                ? "MCRecipeKeyWatermarkImagePlacementV"
                : "MCRecipeKeyWatermarkTextPlacementV"
            mcRecipe.setObject(min(max(newValue, 0), 2), forKey: key)
            notifyChange()
        }
    }

    public var watermarkFontName: String {
        get { mcRecipe.objectForKey("MCRecipeKeyWatermarkFontName") as? String ?? "Helvetica Neue" }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyWatermarkFontName")
            notifyChange()
        }
    }

    public var watermarkFontSize: Double {
        get { number(forKey: "MCRecipeKeyWatermarkFontSize")?.doubleValue ?? 36 }
        set {
            mcRecipe.setObject(min(max(newValue, 8), 288), forKey: "MCRecipeKeyWatermarkFontSize")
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

    private var scaleValueKey: String {
        switch scaleType {
        case .fixed: return Key.scalingFixed
        case .width: return Key.scalingWidth
        case .height: return Key.scalingHeight
        case .longEdge: return Key.scalingLongEdge
        case .shortEdge: return Key.scalingShortEdge
        case .widthAndHeight: return Key.scalingWidth
        case .percentage: return Key.scalingSize
        }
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
        recipe.sortIndex = recipes.count
        recipes.append(recipe)
        if primaryRecipe == nil {
            primaryRecipe = recipe
        }
    }
    
    public func removeRecipe(_ recipe: OutputRecipe) {
        recipes.removeAll { $0 === recipe }
        normalizeSortIndexes()
        if primaryRecipe === recipe {
            primaryRecipe = recipes.first
        }
    }
    
    public var activeRecipes: [OutputRecipe] {
        recipes.filter { $0.isEnabled }.sorted { $0.sortIndex < $1.sortIndex }
    }

    public func moveRecipes(fromOffsets: IndexSet, toOffset: Int) {
        var reordered = recipes
        let moving = fromOffsets.sorted().map { reordered[$0] }
        for index in fromOffsets.sorted(by: >) { reordered.remove(at: index) }
        let removedBeforeDestination = fromOffsets.filter { $0 < toOffset }.count
        let insertion = max(0, min(toOffset - removedBeforeDestination, reordered.count))
        reordered.insert(contentsOf: moving, at: insertion)
        recipes = reordered
        normalizeSortIndexes()
    }

    public func saveRecipes(to url: URL) throws {
        let dictionaries = recipes
            .sorted { $0.sortIndex < $1.sortIndex }
            .map { $0.mcRecipe.properties }
        let data = try PropertyListSerialization.data(fromPropertyList: dictionaries, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
    }

    public func loadRecipes(from url: URL, context: ObjectContext = ObjectContext()) throws {
        let data = try Data(contentsOf: url)
        let propertyList = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dictionaries = propertyList as? [[String: Any]] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        recipes = dictionaries.enumerated().map { index, dictionary in
            let recipe = MCRecipe(dictionary: dictionary)
            let name = dictionary["MCRecipeKeyRecipeName"] as? String ?? "Untitled Recipe"
            let output = OutputRecipe(name: name, recipe: recipe, context: context)
            if recipe.objectForKey("MCRecipeKeyRecipeSortIndex") == nil { output.sortIndex = index }
            return output
        }
        recipes.sort { $0.sortIndex < $1.sortIndex }
        primaryRecipe = recipes.first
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

    private func normalizeSortIndexes() {
        for (index, recipe) in recipes.enumerated() { recipe.sortIndex = index }
    }
}
