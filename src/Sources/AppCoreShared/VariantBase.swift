import CoreGraphics
import Foundation
import DataCore
import ImageCore

/// Reconstructed Base class for Variant entities in AppCoreShared.
/// Based on version 16.5.9.7 metadata.
public class VariantBase: BaseObject, ColorGradingTarget, Identifiable {
    
    public var id: String { variantUUID }

    public var colorGradingImageURL: URL? {
        guard let path = image?.path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    public var colorGradingImage: CGImage? {
        guard let url = colorGradingImageURL,
              FileManager.default.fileExists(atPath: url.path),
              let developed = RawImageEngine.shared.developImage(
                  at: url,
                  with: VariantProcessSettingsBuilder.makeSettings(for: self),
                  quality: .render
              ) else {
            return nil
        }
        return RawImageEngine.shared.makeCGImage(from: developed)
    }
    
    // MARK: - Properties (Core Identity)
    public let variantUUID: String
    public var tempUUID: String?
    
    // MARK: - Core Data Row IDs (Reconstructed from v16.5)
    public var adjustmentLayerRowID: Int64 = 0
    public var defaultLayerRowID: Int64 = 0
    public var combinedSettingsRowID: Int64 = 0
    public var image_rowid: UInt64 = 0
    
    // MARK: - Geometry & Layout
    public var canvasSize: CGSize = .zero
    
    // MARK: - Relationships
    public var collectionLinks: [Any]? // MOCollectionLink placeholder
    public var primaryInCollections: [Any]?
    
    // MARK: - Internal Row State (Placeholders)
    internal var row: Any?
    
    // MARK: - State Flags
    @objc public var isModified: Bool = false {
        willSet { willChangeValue(forKey: "isModified") }
        didSet { didChangeValue(forKey: "isModified") }
    }

    @objc public var isReadOnly: Bool = false {
        willSet { willChangeValue(forKey: "isReadOnly") }
        didSet { didChangeValue(forKey: "isReadOnly") }
    }

    public var luminanceData: [Float]? {
        guard let samples = image?.getLumaBuffer(), !samples.isEmpty else { return nil }
        return samples
    }

    public var luminanceSize: CGSize? {
        guard let size = image?.lumaBufferSize, size.width > 0, size.height > 0 else { return nil }
        return size
    }

    public var isLoading: Bool
    public var isProxyReady: Bool
    public var isAlive: Bool
    @Published public var isPreviewing: Bool = false
    
    // MARK: - Relationships
    public var image: ImageBase?
    public var mcVariant: MCVariant?
    
    // MARK: - Layers (ENG-005)
    public var layers: [LayerBase] = []
    public var activeLayerIndex: Int = 0
    /// Prevents a partially reconstructed runtime stack from deleting database layers.
    public var hasLoadedPersistedLayers = false
    
    public var activeLayer: LayerBase? {
        guard activeLayerIndex < layers.count else { return nil }
        return layers[activeLayerIndex]
    }
    
    // MARK: - Rating & Color Tag (CORE-009)
    public var rating: Int {
        get { return (mcVariant?.objectForKey("ZRATING") as? Int) ?? 0 }
        set {
            objectWillChange.send()
            mcVariant?.setObject(newValue, forKey: "ZRATING")
            isModified = true
            NotificationCenter.default.post(name: .DCVariantMetadataDidChange, object: nil, userInfo: [
                "uuid": variantUUID,
                "rating": newValue,
                "colorTag": colorTag.rawValue
            ])
        }
    }
    
    public enum ColorTag: Int, Codable, CaseIterable {
        case none = 0
        case red = 1
        case orange = 2
        case yellow = 3
        case green = 4
        case blue = 5
        case purple = 6
        case pink = 7
    }
    
    public var colorTag: ColorTag {
        get {
            let val = (mcVariant?.objectForKey("ZCOLOR_TAG") as? Int) ?? 0
            return ColorTag(rawValue: val) ?? .none
        }
        set {
            objectWillChange.send()
            mcVariant?.setObject(newValue.rawValue, forKey: "ZCOLOR_TAG")
            isModified = true
            NotificationCenter.default.post(name: .DCVariantMetadataDidChange, object: nil, userInfo: [
                "uuid": variantUUID,
                "rating": rating,
                "colorTag": newValue.rawValue
            ])
        }
    }
    
    // MARK: - Metadata (ENG-005)
    public var keywords: [KeywordEntry] = []

    public enum MetadataField: String, CaseIterable {
        case creator = "ZCONTACT_CREATOR"
        case copyright = "ZSTATUS_COPYRIGHTNOTICE"
        case description = "ZCONTENT_DESCRIPTION"
        case headline = "ZCONTENT_HEADLINE"
        case title = "ZSTATUS_TITLE"
        case jobIdentifier = "ZSTATUS_JOBIDENTIFIER"
        case city = "ZIMAGE_CITY"
        case state = "ZIMAGE_STATE"
        case country = "ZIMAGE_COUNTRY"
        case location = "ZIMAGE_LOCATION"
    }

    public func metadataValue(for field: MetadataField) -> String {
        mcVariant?.objectForKey(field.rawValue) as? String ?? ""
    }

    public func setMetadataValue(_ value: String, for field: MetadataField) {
        if mcVariant == nil { mcVariant = MCVariant(dictionary: [:]) }
        guard metadataValue(for: field) != value else { return }
        objectWillChange.send()
        mcVariant?.setObject(value, forKey: field.rawValue)
        NotificationCenter.default.post(
            name: .DCVariantIPTCMetadataDidChange,
            object: self,
            userInfo: ["uuid": variantUUID, "metadata": [field.rawValue: value]]
        )
    }
    
    // MARK: - Annotations (UI-007)
    public var annotations: MCAnnotations = MCAnnotations()
    
    // MARK: - Capabilities (Inferred from MOVariant metadata)
    @objc public var canApplyLensCorrection: Bool {
        return image?.canApplyLensCorrection ?? false
    }
    
    @objc public var canApplyChromaticAberration: Bool {
        return image?.canApplyChromaticAberration ?? false
    }
    
    @objc public var canApplyPurpleDeFringe: Bool {
        return image?.canApplyPurpleDeFringe ?? false
    }
    
    // MARK: - Initialization
    public init(variantUUID: String, image: ImageBase?, context: ObjectContext?) {
        self.variantUUID = variantUUID
        self.image = image
        self.isModified = false
        self.isLoading = false
        self.isProxyReady = false
        self.isAlive = true
        super.init(managedObjectContext: context)
        
        // Add default background layer
        let bgLayer = LayerBase(uuid: UUID().uuidString, name: "Background", type: .background, context: context)
        self.layers = [bgLayer]
    }
    
    // MARK: - Methods
    
    public func reset() {
        willChangeValue(forKey: "isModified")
        self.isModified = false
        didChangeValue(forKey: "isModified")
    }
    
    /// Adds a repair arrow to the active layer if it's a heal/clone layer.
    public func addRepairArrow(source: CGPoint, destination: CGPoint, type: RepairArrow.ArrowType) {
        guard let active = activeLayer, (active.type == .heal || active.type == .clone),
              active.nativeMaskAsset?.coverMetadata == nil else { return }
        let arrow = RepairArrow(source: source, destination: destination, type: type)
        active.repairArrows.append(arrow)
        isModified = true
    }
}
