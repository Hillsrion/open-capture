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
    // Copies of a document retain identical variant and layer identifiers.
    // A sidecar must never be published through a different document's writer.
    var persistedDocumentURL: URL?
    var nativeScalarAdjustments: NativeScalarAdjustments?
    var savedNativeScalarAdjustments: NativeScalarAdjustments?
    var portraitPersistence: PortraitPersistence?
    public internal(set) var portraitLoadingError: String?
    var savedLocalAdjustments: [String: NativeLocalAdjustments.Saved] = [:]

    package var defaultCameraProfileID: String? {
        nativeScalarAdjustments?.defaults.fields["ICCProfile"] ?? mcVariant?.objectForKey("ZICCPROFILE") as? String
    }
    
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
                "colorTag": colorTag.rawValue,
                "changedColumns": ["ZBASIC_RATING"]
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
                "colorTag": newValue.rawValue,
                "changedColumns": ["ZBASIC_LABEL", "ZCOLOR_TAG_INDEX"]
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
        guard !isReadOnly else { return }
        guard metadataValue(for: field) != value else { return }
        applySynchronizedMetadata([field.rawValue: value])
        postMetadataChange([field.rawValue: value])
    }

    public func applySynchronizedMetadata(_ values: [String: Any]) {
        guard !values.isEmpty else { return }
        if mcVariant == nil { mcVariant = MCVariant(dictionary: [:]) }
        objectWillChange.send()
        for (key, value) in values { mcVariant?.setObject(value, forKey: key) }
        if let rating = values["ZBASIC_RATING"] as? Int {
            mcVariant?.setObject(rating, forKey: "ZRATING")
        }
        if let color = values["ZCOLOR_TAG_INDEX"] as? Int {
            mcVariant?.setObject(color, forKey: "ZCOLOR_TAG")
        }
        if let payload = values["ZCONTENT_KEYWORDS"] as? String {
            let existing = Dictionary(keywords.map { (Self.keywordPath($0), $0) }, uniquingKeysWith: { first, _ in first })
            keywords = payload.split(separator: ",").compactMap {
                let path = $0.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "||")[0]
                guard !path.isEmpty else { return nil }
                return existing[path] ?? KeywordEntry(name: path)
            }
        }
    }

    func persistAssignedKeywords(_ entries: [KeywordEntry]) {
        guard !isReadOnly, entries.map(\.id) != keywords.map(\.id) else { return }
        let value = entries.map(Self.keywordPath).joined(separator: ", ")
        objectWillChange.send()
        keywords = entries
        if mcVariant == nil { mcVariant = MCVariant(dictionary: [:]) }
        mcVariant?.setObject(value, forKey: "ZCONTENT_KEYWORDS")
        postMetadataChange(["ZCONTENT_KEYWORDS": value])
    }

    static func keywordPath(_ entry: KeywordEntry) -> String {
        entry.fullPath.replacingOccurrences(of: " > ", with: "|")
    }

    private func postMetadataChange(_ values: [String: Any]) {
        NotificationCenter.default.post(
            name: .DCVariantIPTCMetadataDidChange,
            object: self,
            userInfo: ["uuid": variantUUID, "metadata": values]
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

    // MARK: - The blemish protection mask (measured: MOVariant's
    // retouchingBlemishProtectionMask and its (State) accessors)

    /// The protection mask's UUID - the Z-key property the adjustment layer
    /// references (the adj-layer mirror 201, ZRETOUCHINGBLEMISHPROTECTION-
    /// MASKUUID, read through the same variant property surface as the
    /// retouching mirrors). The native stores the mask itself image-side
    /// (getLAMaskWithUUID:); the port keeps the raster below and documents
    /// the image-side store as the port approximation.
    public var blemishProtectionMaskUUID: UUID? {
        get {
            (mcVariant?.objectForKey(CORetouchFaceDetectionManager.SettingsKeys.blemishProtectionMaskUUID) as? String)
                .flatMap(UUID.init(uuidString:))
        }
        set {
            objectWillChange.send()
            if let newValue {
                mcVariant?.setObject(newValue.uuidString,
                                     forKey: CORetouchFaceDetectionManager.SettingsKeys.blemishProtectionMaskUUID)
            } else {
                mcVariant?.setObject(nil,
                                     forKey: CORetouchFaceDetectionManager.SettingsKeys.blemishProtectionMaskUUID)
            }
            isModified = true
        }
    }

    /// The variant-owned protection raster (normalized-source samples 0...1
    /// on the raw grid) - the mask the blemish-protection cursor tools paint
    /// (the measured routing: the protection tools target this mask, never a
    /// layer). Lazily created by the first protection stroke, which also
    /// records its UUID; the reset clears both.
    public internal(set) var blemishProtectionMask: [Float]?
    public internal(set) var blemishProtectionMaskWidth = 0
    public internal(set) var blemishProtectionMaskHeight = 0

    /// -[MOVariant retouchingBlemishProtectionMask]: the lazily-created mask
    /// - the getter materializes the raster on the raw grid when the UUID is
    /// set (or on the first paint) and records the UUID.
    public func ensureBlemishProtectionMask(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        if blemishProtectionMask?.count == width * height { return true }
        blemishProtectionMask = [Float](repeating: 0, count: width * height)
        blemishProtectionMaskWidth = width
        blemishProtectionMaskHeight = height
        if blemishProtectionMaskUUID == nil {
            blemishProtectionMaskUUID = UUID()
        }
        return true
    }

    /// The protection stroke's live deposit (the raster's mid-gesture
    /// update; the grid must already have been materialized).
    public func setBlemishProtectionMask(_ samples: [Float]) {
        guard blemishProtectionMaskWidth > 0, blemishProtectionMaskHeight > 0,
              samples.count == blemishProtectionMaskWidth * blemishProtectionMaskHeight else { return }
        blemishProtectionMask = samples
    }

    /// -[MOVariant(State) removeBlemishProtectionMask]: a nil UUID is a
    /// NO-OP; otherwise the UUID property and the mask are cleared together.
    public func removeBlemishProtectionMask() {
        guard blemishProtectionMaskUUID != nil else { return }
        blemishProtectionMaskUUID = nil
        blemishProtectionMask = nil
        blemishProtectionMaskWidth = 0
        blemishProtectionMaskHeight = 0
        objectWillChange.send()
    }

    /// The undo/redo restore path (the annotations apply pattern): writes
    /// the Z-key and the raster without marking the variant modified - the
    /// snapshot round-trip is not a user edit and must not dirty the
    /// variant or publish a spurious mask identity.
    func restoreBlemishProtectionMaskState(uuid: UUID?, width: Int, height: Int, samples: [Float]?) {
        if let uuid {
            mcVariant?.setObject(uuid.uuidString,
                                 forKey: CORetouchFaceDetectionManager.SettingsKeys.blemishProtectionMaskUUID)
        } else {
            mcVariant?.setObject(nil,
                                 forKey: CORetouchFaceDetectionManager.SettingsKeys.blemishProtectionMaskUUID)
        }
        blemishProtectionMask = samples
        blemishProtectionMaskWidth = width
        blemishProtectionMaskHeight = height
        objectWillChange.send()
    }
}
