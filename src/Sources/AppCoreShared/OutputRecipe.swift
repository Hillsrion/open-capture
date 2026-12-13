import Foundation
import Combine
import ImageCore

/// High-level wrapper for an export recipe.
/// Based on _TtC12AppCoreShared12OutputRecipe metadata.
public class OutputRecipe: BaseObject, Identifiable, ExportRecipeInfo {
    internal static let unsupportedOutputSharpening = "The recipe’s output sharpening settings are unavailable."
    internal static let unsupportedKeywordLibrary = "Keywords from selected Capture One libraries are omitted."
    public let id: String
    public let mcRecipe: MCRecipe

    // MCRecipe is a property dictionary. Its writes are invisible to SwiftUI.
    @Published private var revision: UInt = 0

    public override func notifyChange() {
        super.notifyChange()
        revision &+= 1
    }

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
        static let widthByHeightWidth = "ExportWidthByHeightWidth"
        static let scalingNeverUpscale = "MCRecipeKeyScalingNeverUpscale"
        static let boundingBoxWidth = "ExportBoundingBoxWidth"
        static let boundingBoxHeight = "ExportBoundingBoxHeight"
        static let scalingUnits = "ExportScaleUnits"
        static let tiffBitDepth = "MCRecipeKeyTiffBitDepth"
        static let tiffCompression = "MCRecipeKeyTiffCompressionMethod"
        static let metadataCamera = "MCRecipeKeyMetadataIncludeCameraData"
        static let metadataOther = "MCRecipeKeyMetadataIncludeAllOther"
        static let metadataRating = "MCRecipeKeyMetadataIncludeRating"
        static let metadataKeywords = "MCRecipeKeyMetadataIncludeKeywords"
        static let nativeFields = "ExportNativeRecipeFields"
        static let importNotes = "ExportNativeRecipeImportNotes"
        static let outputSharpening = "ExportOutputSharpening"
        static let cropMethod = "ExportCropMethod"
    }
    
    public enum FileFormat: String, Codable, CaseIterable {
        case jpeg = "JPEG"
        case tiff = "TIFF"
        case png = "PNG"
        case psd = "PSD"
        case psb = "PSB"
        case dng = "DNG"

        public var isPhotoshopDocument: Bool { self == .psd || self == .psb }
    }
    
    public enum ScaleType: Int, Codable {
        case fixed = 0
        case width = 1
        case height = 2
        case longEdge = 3
        case shortEdge = 4
        case widthAndHeight = 5
        case percentage = 6
        case boundingBox = 7

        public var usesTwoDimensions: Bool { self == .widthAndHeight || self == .boundingBox }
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
        if recipe.objectForKey(Key.widthByHeightWidth) == nil,
           recipe.objectForKey(Key.scalingWidthByHeight) != nil {
            recipe.setObject(recipe.objectForKey(Key.scalingWidth), forKey: Key.widthByHeightWidth)
        }
        super.init(managedObjectContext: context)
    }

    public var importNotes: [String] {
        let legacyMetadataNote = "Review metadata before sharing. Some native metadata options are unavailable."
        var notes = (mcRecipe.objectForKey(Key.importNotes) as? [String] ?? []).filter {
            $0 != legacyMetadataNote && $0 != Self.unsupportedKeywordLibrary &&
            ($0 != Self.unsupportedCrop || mcRecipe.objectForKey(Key.cropMethod) == nil)
        }
        if mcRecipe.objectForKey(Key.metadataKeywords) == nil,
           let mode = nativeFields["MetadataIncludeKeywords"], !["0", "1"].contains(mode) {
            notes.append(Self.unsupportedKeywordLibrary)
        }
        let nativeMode = nativeFields["SharpeningOutputControl"].flatMap(Int.init)
            .flatMap(ExportSharpening.Mode.init(rawValue:))
        if nativeMode != nil || mcRecipe.objectForKey(Key.outputSharpening) != nil {
            return notes.filter { $0 != Self.unsupportedOutputSharpening }
        }
        return notes
    }

    internal var nativeFields: [String: String] {
        mcRecipe.objectForKey(Key.nativeFields) as? [String: String] ?? [:]
    }

    static let unsupportedCrop = "The native crop export mode is unavailable. The variant crop will be applied."

    public enum CropMethod: Int {
        case respect = 0
        case ignore = 1
    }

    public var cropMethod: CropMethod {
        get {
            let raw = number(forKey: Key.cropMethod)?.intValue ?? nativeFields["cropExportMethod"].flatMap(Int.init)
            return raw.flatMap(CropMethod.init(rawValue:)) ?? .respect
        }
        set {
            mcRecipe.setObject(newValue.rawValue, forKey: Key.cropMethod)
            notifyChange()
        }
    }

    public var outputSharpening: ExportSharpening {
        get {
            let stored = mcRecipe.objectForKey(Key.outputSharpening) as? [String: Double]
            let fields = nativeFields
            var value = ExportSharpening()
            let mode = stored?["mode"].flatMap(Int.init(exactly:)) ?? fields["SharpeningOutputControl"].flatMap(Int.init)
            let unit = stored?["distanceUnit"].flatMap(Int.init(exactly:))
                ?? fields["SharpeningOutputViewingDistanceUnit"].flatMap(Int.init)
            value.mode = mode.flatMap(ExportSharpening.Mode.init(rawValue:)) ?? value.mode
            value.distanceUnit = unit.flatMap(ExportSharpening.DistanceUnit.init(rawValue:)) ?? value.distanceUnit
            value.amount = stored?["amount"] ?? fields["SharpeningOutputAmount"].flatMap(Double.init) ?? value.amount
            value.radius = stored?["radius"] ?? fields["SharpeningOutputRadius"].flatMap(Double.init) ?? value.radius
            value.threshold = stored?["threshold"] ?? fields["SharpeningOutputThreshold"].flatMap(Double.init) ?? value.threshold
            value.viewingDistance = stored?["distance"] ?? fields["SharpeningOutputViewingDistance"].flatMap(Double.init)
                ?? value.viewingDistance
            return value
        }
        set {
            mcRecipe.setObject([
                "mode": Double(newValue.mode.rawValue),
                "amount": newValue.amount,
                "radius": newValue.radius,
                "threshold": newValue.threshold,
                "distance": newValue.viewingDistance,
                "distanceUnit": Double(newValue.distanceUnit.rawValue)
            ], forKey: Key.outputSharpening)
            notifyChange()
        }
    }

    internal convenience init(
        name: String, nativeID: String?, nativeFields: [String: String], context: ObjectContext
    ) {
        let model = MCRecipe(dictionary: [Key.nativeFields: nativeFields])
        model.setObject(nativeID, forKey: Key.uniqueIdentifier)
        self.init(name: name, recipe: model, context: context)
    }

    internal func recordImportNotes(_ notes: [String]) {
        mcRecipe.setObject(notes, forKey: Key.importNotes)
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
                ?? (scaleType == .widthAndHeight ? number(forKey: Key.scalingWidth)?.doubleValue : nil)
                ?? number(forKey: "MCRecipeKeyScaleValue")?.doubleValue
                ?? 100.0
        }
        set {
            setDimension(newValue, forKey: scaleValueKey)
        }
    }

    public var scaleUnit: ExportScaleUnit {
        get {
            let units = mcRecipe.objectForKey(Key.scalingUnits) as? [String: Int]
            return units?[String(scaleType.rawValue)].flatMap(ExportScaleUnit.init(rawValue:)) ?? .pixels
        }
        set {
            var units = mcRecipe.objectForKey(Key.scalingUnits) as? [String: Int] ?? [:]
            units[String(scaleType.rawValue)] = newValue.rawValue
            mcRecipe.setObject(units, forKey: Key.scalingUnits)
            notifyChange()
        }
    }

    /// Height in the active two-dimensional scale mode's unit.
    public var scaleHeight: Double {
        get {
            number(forKey: scaleHeightKey)?.doubleValue
                ?? number(forKey: "MCRecipeKeyScaleHeight")?.doubleValue
                ?? scaleValue
        }
        set {
            setDimension(newValue, forKey: scaleHeightKey)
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

    public var includeOtherMetadata: Bool {
        get { bool(forKey: Key.metadataOther, default: nativeFields["MetadataIncludeAllOther"] != "0") }
        set {
            mcRecipe.setObject(newValue, forKey: Key.metadataOther)
            notifyChange()
        }
    }

    public var includeRatingMetadata: Bool {
        get { bool(forKey: Key.metadataRating, default: nativeFields["MetadataIncludeRating"] == "1") }
        set {
            mcRecipe.setObject(newValue, forKey: Key.metadataRating)
            notifyChange()
        }
    }

    public var includeKeywordsMetadata: Bool {
        get { bool(forKey: Key.metadataKeywords, default: (nativeFields["MetadataIncludeKeywords"] ?? "1") == "1") }
        set {
            mcRecipe.setObject(newValue, forKey: Key.metadataKeywords)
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
    
    public var includeMasksAsAlphaChannels: Bool {
        get { mcRecipe.objectForKey("MCRecipeKeyIncludeMasksAsAlphaChannels") as? Bool ?? false }
        set {
            mcRecipe.setObject(newValue, forKey: "MCRecipeKeyIncludeMasksAsAlphaChannels")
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
        get { return mcRecipe.objectForKey("MCRecipeKeyAnnotationsAsLayer") as? Bool ?? format.isPhotoshopDocument }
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
        case .psb: return "psb"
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
        case .widthAndHeight: return Key.widthByHeightWidth
        case .percentage: return Key.scalingSize
        case .boundingBox: return Key.boundingBoxWidth
        }
    }

    private var scaleHeightKey: String {
        scaleType == .boundingBox ? Key.boundingBoxHeight : Key.scalingWidthByHeight
    }

    private func setDimension(_ value: Double, forKey key: String) {
        guard value.isFinite else { return }
        if scaleUnit == .pixels || scaleType == .percentage {
            mcRecipe.setObject(max(value, 1), forKey: key)
        } else {
            guard value > 0 else { return }
            mcRecipe.setObject(value, forKey: key)
        }
        notifyChange()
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
    
    private var recipeChanges: AnyCancellable?
    @Published public var recipes: [OutputRecipe] = [] {
        didSet {
            recipeChanges = Publishers.MergeMany(recipes.map(\.objectWillChange))
                .sink { [weak self] _ in self?.objectWillChange.send() }
        }
    }
    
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
