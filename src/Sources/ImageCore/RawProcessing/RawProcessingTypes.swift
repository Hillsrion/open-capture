import Foundation
import CoreGraphics
import CoreImage

/// Reconstructed Low-level types for RAW Processing (IMG-001).
/// Based on ImageProcessing.framework v16.7 headers.

public struct IC_RGB32 {
    public var r: UInt32
    public var g: UInt32
    public var b: UInt32
    
    public init(r: UInt32 = 0, g: UInt32 = 0, b: UInt32 = 0) {
        self.r = r
        self.g = g
        self.b = b
    }
}

public struct IC_POINTF {
    public var x: Float
    public var y: Float
    
    public init(x: Float = 0.0, y: Float = 0.0) {
        self.x = x
        self.y = y
    }
}

public struct IC_GradationCurve {
    public var points: [IC_POINTF] // Original: [16{IC_POINTF=ff}]
    public var count: Int32
    public var min: IC_POINTF
    public var max: IC_POINTF
    
    public init() {
        self.points = Array(repeating: IC_POINTF(), count: 16)
        self.count = 0
        self.min = IC_POINTF(x: 0, y: 0)
        self.max = IC_POINTF(x: 1, y: 1)
    }
}

public struct IC_Denoise {
    public var method: Int32
    public var amount: Float
    public var reserved: [Int8] // Original: [1024c]
    public var luminance: Float = 0.0
    public var color: Float = 0.0
    public var singlePixel: Float = 0.0
    public var details: Float = 0.0
    
    public init() {
        self.method = 0
        self.amount = 0.0
        self.reserved = Array(repeating: 0, count: 1024)
    }
}

public struct IC_KeystoneRaw {
    public var horizontal: Float
    public var vertical: Float
    public var amount: Float
    public var aspect: Float
    public var reserved1: Float
    public var reserved2: Float
    public var flags: UInt32
    
    // Compatibility fields for pipeline
    public var keystoneTiltX: Float = 0.0
    public var keystoneTiltY: Float = 0.0
    public var keystoneAmount: Float = 0.0
    public var keystoneAspect: Float = 0.0
    public var keystoneSkew: Float = 0.0
    public var keystoneFocalLength: Float = 35.0
    public var rotation: Double = 0.0
    public var cropRect: CGRect = .zero
    // Original POD angle and post-canvas flip, when loaded from native fields.
    public var nativeCanvasOrientation: NativeRawCanvasGeometry.Orientation?
    
    public init() {
        self.horizontal = 0.0
        self.vertical = 0.0
        self.amount = 0.0
        self.aspect = 0.0
        self.reserved1 = 0.0
        self.reserved2 = 0.0
        self.flags = 0
    }
}

public struct IC_Clarity {
    public var amount: Float
    public var method: Float
    public var type: Int32
    
    // Compatibility for pipeline
    public var structureAmount: Float = 0.0
    public var clarityMethod: Int32 = 0
    
    public init(amount: Float = 0.0, method: Float = 0.0, type: Int32 = 0) {
        self.amount = amount
        self.method = method
        self.type = type
    }
}

public struct IC_Moire {
    public var amount: Float
    public var type: Int32
    
    public init(amount: Float = 0.0, type: Int32 = 0) {
        self.amount = amount
        self.type = type
    }
}

public struct IC_HDRSettings {
    public var highlights: Float = 0.0
    public var shadows: Float = 0.0
    public var whites: Float = 0.0
    public var blacks: Float = 0.0
    public var amount: Float = 0.0 // Added for filmGrain compatibility
    public init() {}
}

public struct IC_Sharpening {
    public var amount: Float = 0.0
    public var radius: Float = 0.0
    public var threshold: Float = 0.0
    public var haloControl: Float = 0.0
    public init() {}
}

public struct IC_NegativeFilmSettings {
    public var isEnabled: Bool = false
    public var filmType: Int32 = 0
    public init() {}
}

public struct IC_LensCorrectionSettings {
    public var distortionProfile: LensDistortionProfile?
    public var hideDistortedAreas = true
    public var distortion: Float = 0.0
    public var lightFalloff: Float = 0.0
    public var sharpnessFalloff: Float = 0.0
    public var chromaticAberration: Bool = false
    public var diffraction: Bool = false
    public var lccProfileUUID: String? = nil
    package var lccColorCast: LCCColorCast?
    package var lccDust: LCCDustMap?
    var activeLCCDust: LCCDustMap? { lccDustRemovalEnabled ? lccDust : nil }
    package var lccLightModel: LCCLightModel?
    var activeLCCLight: LCCLightModel? { lccLightFalloffEnabled ? lccLightModel : nil }
    var hasLCCCalibration: Bool { lccColorCast != nil || activeLCCLight != nil || activeLCCDust != nil }
    var requiresLCC: Bool { lccProfileUUID != nil || hasLCCCalibration }
    public var lccLightFalloffEnabled: Bool = true
    public var lccLightFalloffAmount: Float = 100.0
    public var lccDustRemovalEnabled: Bool = true
    public var lccUniformityEnabled: Bool = true
    public init() {}
}

public struct IC_FilmGrainSettings {
    public var amount: Float = 0.0
    public var size: Float = 0.0
    public var granularity: Float = 0.0
    public var type: Int32 = 0
    public init() {}
}

public struct ICGradationCurves {
    public var curveX = ICCurve()
    public var curveR = ICCurve()
    public var curveG = ICCurve()
    public var curveB = ICCurve()
    public var curveL = ICCurve()
    public init() {}
}

public struct IC_ExportSettings {
    package static let largePhotoshopFormat: Int32 = 5
    public var format: Int32 // 0: JPEG, 1: TIFF, 2: PNG, 3: PSD, 4: DNG, 5: PSB
    public var quality: Int32
    public var iccProfilePath: String?
    public var bitsPerChannel: Int32
    public var compression: Int32
    public var scaleMode: Int32
    public var scaleValue: Double
    public var scaleHeight: Double
    public var scaleUnit: ExportScaleUnit
    public var neverUpscale: Bool
    public var resolution: Double
    public var includeCopyrightMetadata: Bool
    public var includeGPSMetadata: Bool
    public var includeCameraMetadata: Bool
    public var includeOtherMetadata = true
    public var includeRatingMetadata = false
    public var includeKeywordsMetadata = true
    public var metadataXMP: Data?
    package var annotations: ExportAnnotations?
    package var psdMaskSlots: [ExportMaskRasterizer.Slot] = []
    public var outputSharpening = ExportSharpening()
    public var watermarkType: Int32
    public var watermarkText: String?
    public var watermarkImagePath: String?
    public var watermarkOpacity: Float
    public var watermarkScale: Float
    public var watermarkPlacementH: Int32
    public var watermarkPlacementV: Int32
    public var watermarkFontName: String?
    public var watermarkFontSize: Float
    
    public init() {
        self.format = 0
        self.quality = 80
        self.iccProfilePath = nil
        self.bitsPerChannel = 8
        self.compression = 0
        self.scaleMode = 0
        self.scaleValue = 100
        self.scaleHeight = 100
        self.scaleUnit = .pixels
        self.neverUpscale = true
        self.resolution = 300
        self.includeCopyrightMetadata = true
        self.includeGPSMetadata = false
        self.includeCameraMetadata = true
        self.watermarkType = 0
        self.watermarkText = nil
        self.watermarkImagePath = nil
        self.watermarkOpacity = 1
        self.watermarkScale = 0.15
        self.watermarkPlacementH = 2
        self.watermarkPlacementV = 0
        self.watermarkFontName = "Helvetica Neue"
        self.watermarkFontSize = 36
    }
}

/// Settings specific to a Local Adjustment Layer.
public struct IC_LocalAdjustSettings {
    public var exposure: Float
    public var contrast: Float
    public var brightness: Float
    public var saturation: Float
    public var kelvin: Float
    public var tint: Float
    
    public var clarity: IC_Clarity
    public var moire: IC_Moire
    public var colorBalance: ColorBalanceSettings
    public var hdr: IC_HDRSettings
    public var sharpening: IC_Sharpening
    public var levels: IC_LevelsSettings
    public var gradationCurves: ICGradationCurves
    public var colorCorrectionList: IC_ColorCorrectionList
    public var dehazeAmount: Float
    public var dehazeShadowHue: Float
    public var retouching: IC_RetouchingSettings
    
    public init() {
        self.exposure = 0.0
        self.contrast = 0.0
        self.brightness = 0.0
        self.saturation = 0.0
        self.kelvin = 0.0
        self.tint = 0.0
        self.clarity = IC_Clarity()
        self.moire = IC_Moire()
        self.colorBalance = ColorBalanceSettings()
        self.hdr = IC_HDRSettings()
        self.sharpening = IC_Sharpening()
        self.levels = IC_LevelsSettings()
        self.gradationCurves = ICGradationCurves()
        self.colorCorrectionList = IC_ColorCorrectionList()
        self.dehazeAmount = 0.0
        self.dehazeShadowHue = 0.0
        self.retouching = IC_RetouchingSettings()
    }
}

/// Parameters recovered from the 16.7 `IC_ProcessSettings` retouching block.
/// Capture One stores a separate generated mask for each facial feature; the
/// reconstructed local-adjustment layer supplies that mask to the renderer.
public struct IC_RetouchingSettings {
    /// One record per detected face (the measured per-face array: the
    /// native fills one 248-byte struct per retouching layer, max 32;
    /// the port carries the face header rect - normalized top-left,
    /// the space the layer masks use - and bounds every retouch
    /// effect by the union of the rects).
    public var faces: [IC_RetouchFace] = []
    public var blemishRemovalAmount: Float = 0
    public var darkCirclesReductionAmount: Float = 0
    public var faceSculptingContouring: Float = 0
    public var skinEveningAmount: Float = 0
    public var skinEveningTexture: Float = 0
    public var teethWhiteningBrightness: Float = 0
    public var teethWhiteningDesaturation: Float = 0
    public var eyeBrightLeftIrisAmount: Float = 0
    public var eyeBrightLeftScleraAmount: Float = 0
    public var eyeBrightRightIrisAmount: Float = 0
    public var eyeBrightRightScleraAmount: Float = 0
    public var eyeBrightBothIrisAmount: Float = 0
    public var eyeBrightBothScleraAmount: Float = 0
    public var includeNeckInBlemishRemoval = false
    public var includeNeckInSkinEvening = false
    /// The layer-level opacity (ZRETOUCHINGOPACITY, default 100). Measured
    /// in TranslateToICRetouchingSettings: it scales only the five skin
    /// fields, never teeth or the eye amounts.
    public var layerOpacity: Float = 100

    /// The blemish protection mask (the IC tail's blemishProtectionMask
    /// handle at +0x1f04): the variant-owned protection raster on the raw
    /// grid (normalized-source samples 0...1), recorded by the protection
    /// cursor tools. The compiled engine consumes the handle image-side;
    /// the port carries the samples and suppresses the blemish effect
    /// under the coverage.
    public var blemishProtectionMask: (width: Int, height: Int, samples: [Float])?

    public init() {}

    package func resolving(_ face: IC_RetouchFace) -> Self {
        var perFace = self
        perFace.faces = []
        if let amount = face.blemishRemovalAmount { perFace.blemishRemovalAmount = amount }
        if let amount = face.darkCirclesReductionAmount { perFace.darkCirclesReductionAmount = amount }
        if let amount = face.faceSculptingContouring { perFace.faceSculptingContouring = amount }
        if let amount = face.skinEveningAmount { perFace.skinEveningAmount = amount }
        if let amount = face.skinEveningTexture { perFace.skinEveningTexture = amount }
        if let amount = face.teethWhiteningBrightness { perFace.teethWhiteningBrightness = amount }
        if let amount = face.teethWhiteningDesaturation { perFace.teethWhiteningDesaturation = amount }
        if let amount = face.eyeBrightLeftIrisAmount { perFace.eyeBrightLeftIrisAmount = amount }
        if let amount = face.eyeBrightRightIrisAmount { perFace.eyeBrightRightIrisAmount = amount }
        if let amount = face.eyeBrightBothIrisAmount { perFace.eyeBrightBothIrisAmount = amount }
        if let amount = face.eyeBrightLeftScleraAmount { perFace.eyeBrightLeftScleraAmount = amount }
        if let amount = face.eyeBrightRightScleraAmount { perFace.eyeBrightRightScleraAmount = amount }
        if let amount = face.eyeBrightBothScleraAmount { perFace.eyeBrightBothScleraAmount = amount }
        if let opacity = face.opacity { perFace.layerOpacity = opacity }
        if let includeNeck = face.includeNeckInBlemishRemoval {
            perFace.includeNeckInBlemishRemoval = includeNeck
        }
        if let includeNeck = face.includeNeckInSkinEvening {
            perFace.includeNeckInSkinEvening = includeNeck
        }

        return perFace
    }

    public var isNeutral: Bool {
        blemishRemovalAmount == 0
            && darkCirclesReductionAmount == 0
            && faceSculptingContouring == 0
            && skinEveningAmount == 0
            && teethWhiteningBrightness == 0
            && teethWhiteningDesaturation == 0
            && eyeBrightLeftIrisAmount == 0
            && eyeBrightLeftScleraAmount == 0
            && eyeBrightRightIrisAmount == 0
            && eyeBrightRightScleraAmount == 0
            && eyeBrightBothIrisAmount == 0
            && eyeBrightBothScleraAmount == 0
            && !faces.contains(where: { $0.hasAdjustment })
    }
}

/// One detected face's retouching record. The native's per-face struct
/// header is {int32[4] rect, float} - the FaceInfo rect scaled by the
/// raw-to-IC size ratio (fcvtas-rounded) plus faceScale (the detected
/// face's size ratio, the FaceInfo complex value's fifth field, stored at
/// the struct's +0x10); the port carries the rect in the mask space
/// (normalized top-left) and the scale as the face rect's normalized
/// height. The per-face record also carries the fourteen amounts, the opacity and the two neck flags
/// (the measured RetouchingFace Swift struct's field list). nil = the
/// record does not hold the value; the variant-level mirror then applies
/// (the measured GetRetouchingLayerValue precedence: per-face dictionary
/// first, adj layer second, default last).
public struct IC_RetouchFace: Hashable {
    public var rect: CGRect = .zero
    /// The detected face's size ratio (the native's MCFaceInfo.faceSizeRatio,
    /// read into the per-face struct's +0x10 float by
    /// TranslateToICRetouchingSettings). The engine consumes it inside the
    /// compiled retouch effects; the port carries the measured data model.
    public var faceScale: Float = 1.0
    public var blemishRemovalAmount: Float?
    public var darkCirclesReductionAmount: Float?
    public var faceSculptingContouring: Float?
    public var skinEveningAmount: Float?
    public var skinEveningTexture: Float?
    public var teethWhiteningBrightness: Float?
    public var teethWhiteningDesaturation: Float?
    public var eyeBrightLeftIrisAmount: Float?
    public var eyeBrightRightIrisAmount: Float?
    public var eyeBrightBothIrisAmount: Float?
    public var eyeBrightLeftScleraAmount: Float?
    public var eyeBrightRightScleraAmount: Float?
    public var eyeBrightBothScleraAmount: Float?
    public var opacity: Float?
    public var includeNeckInBlemishRemoval: Bool?
    public var includeNeckInSkinEvening: Bool?

    fileprivate var hasAdjustment: Bool {
        [blemishRemovalAmount, darkCirclesReductionAmount, faceSculptingContouring,
         skinEveningAmount, teethWhiteningBrightness, teethWhiteningDesaturation,
         eyeBrightLeftIrisAmount, eyeBrightRightIrisAmount, eyeBrightBothIrisAmount,
         eyeBrightLeftScleraAmount, eyeBrightRightScleraAmount, eyeBrightBothScleraAmount]
            .contains { ($0 ?? 0) != 0 }
    }

    public init() {}
}

/// Compatibility name exposed by the original ImageCore headers.
public typealias IC_LocalAdjustmentSettings = IC_LocalAdjustSettings

public struct IC_RepairArrow {
    public enum Kind: Int32 {
        case heal = 0
        case clone = 1
    }

    public var source: CGPoint
    public var destination: CGPoint
    public var kind: Kind
    public var radius: CGFloat
    public var hardness: Float
    public var opacity: Float

    public init(
        source: CGPoint,
        destination: CGPoint,
        kind: Kind,
        radius: CGFloat,
        hardness: Float,
        opacity: Float
    ) {
        self.source = source
        self.destination = destination
        self.kind = kind
        self.radius = radius
        self.hardness = hardness
        self.opacity = opacity
    }
}

/// Configuration for a single Local Adjustment Layer.
public struct IC_LocalAdjustCfg {
    public var layerId: UInt32
    public var settings: IC_LocalAdjustSettings
    public var opacity: Float
    public var isVisible: Bool
    public var maskData: [Float]? // Reconstructed: Pointer/Buffer to the actual mask
    public var maskWidth: Int
    public var maskHeight: Int
    // Top-down pixel origin and complete grid for cropped portrait maps.
    // Ordinary layer masks continue to occupy the entire image.
    package var portraitPlacement: PortraitPlacement?
    package struct PortraitPlacement: Hashable {
        package let x, y, width, height: Int
        package init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }
    public var repairArrows: [IC_RepairArrow]
    package var nativeRepair: NativeRepairRenderInput? = nil
    package var nativeRepairOwner: UUID? = nil
    
    // Compatibility for pipeline
    public var exposure: Float { settings.exposure }
    public var colorBalance: ColorBalanceSettings { settings.colorBalance }
    
    public init(layerId: UInt32 = 0) {
        self.layerId = layerId
        self.settings = IC_LocalAdjustSettings()
        self.opacity = 1.0
        self.isVisible = true
        self.maskData = nil
        self.maskWidth = 0
        self.maskHeight = 0
        self.repairArrows = []
    }
}

/// The master structure for development settings.
/// Mimics the internal IC_ProcessSettings from ImageProcessing.framework.
public struct IC_Levels {
    public var shadow: Float = 0.0
    public var highlight: Float = 1.0
    public var midtone: Float = 1.0
    public var targetShadow: Float = 0.0
    public var targetHighlight: Float = 1.0
    public init() {}
}

public struct IC_LevelsSettings {
    public var levelsRGB = IC_Levels()
    public var levelsR = IC_Levels()
    public var levelsG = IC_Levels()
    public var levelsB = IC_Levels()
    public init() {}
}

/// Processing quality tiers used to build dynamic operation chains.
public enum IC_ProcessQuality: Int32 {
    case display = 0
    case render = 1
    case export = 2
}

/// Destination is independent of quality. Native cache identity includes the
/// output type (0x11f3104), even when two destinations happen to share operations.
public enum IC_RenderDestination: Int32, Hashable {
    case normal = 0
    case automask20 = 20
    case computedLuma23 = 23

    var isMaskGuide: Bool { self != .normal }
}

/// Aggregates parameters used when building an operation chain.
public struct SImageOperationAllParameters {
    public var settings: IC_ProcessSettings
    public var quality: IC_ProcessQuality
    public var destination: IC_RenderDestination
    public var isInteractive: Bool
    public var viewport: CGRect?
    public var fullSize: CGSize?
    public var tileRect: CGRect?
    // Neutral full-resolution decode before user WB/exposure. No proxy/guide
    // can supply this prepass or enter the native repair branch.
    var nativeRepairSource: CIImage?

    public init(settings: IC_ProcessSettings,
                quality: IC_ProcessQuality,
                isInteractive: Bool = false,
                viewport: CGRect? = nil,
                fullSize: CGSize? = nil,
                tileRect: CGRect? = nil,
                destination: IC_RenderDestination = .normal) {
        self.settings = settings
        self.quality = quality
        self.destination = destination
        self.isInteractive = isInteractive
        self.viewport = viewport
        self.fullSize = fullSize
        self.tileRect = tileRect
    }
}
public struct IC_BlackAndWhiteSettings {
    public var enabled: Bool = false
    public var red: Float = 0.0
    public var yellow: Float = 0.0
    public var green: Float = 0.0
    public var cyan: Float = 0.0
    public var blue: Float = 0.0
    public var magenta: Float = 0.0
    
    public var splitToneHighlightHue: Float = 0.0
    public var splitToneHighlightSaturation: Float = 0.0
    public var splitToneShadowHue: Float = 0.0
    public var splitToneShadowSaturation: Float = 0.0
    
    public init() {}
}

public struct IC_ProcessSettings {
    public var engineVersion: Int32 = 1600
    
    // Basic Development
    public var exposure: Float
    public var contrast: Float
    public var brightness: Float
    public var saturation: Float
    
    // White Balance
    public var kelvin: Float
    public var tint: Float
    package var rawWhiteBalance: RAWWhiteBalance?
    
    // Compatibility fields for old pipeline
    public var whiteBalanceTemperature: Double {
        get { Double(kelvin) }
        set { kelvin = Float(newValue) }
    }
    public var whiteBalanceTint: Double {
        get { Double(tint) }
        set { tint = Float(newValue) }
    }
    
    // High Dynamic Range
    public var highlight: Float {
        get { hdr.highlights }
        set { hdr.highlights = newValue }
    }
    public var shadow: Float {
        get { hdr.shadows }
        set { hdr.shadows = newValue }
    }
    public var white: Float {
        get { hdr.whites }
        set { hdr.whites = newValue }
    }
    public var black: Float {
        get { hdr.blacks }
        set { hdr.blacks = newValue }
    }
    
    public var hdr = IC_HDRSettings()
    
    // Details
    public var sharpening = IC_Sharpening()
    public var noiseReduction = IC_Denoise()
    public var negativeFilm = IC_NegativeFilmSettings()
    public var lensCorrection = IC_LensCorrectionSettings()
    public var filmGrain = IC_FilmGrainSettings()
    public var blackAndWhite = IC_BlackAndWhiteSettings()
    public var gradationCurves = ICGradationCurves()
    public var dehazeAmount: Float = 0.0
    public var dehazeShadowHue: Float = 0.0
    public var levels = IC_LevelsSettings()
    public var clarity = IC_Clarity()
    public var colorCorrectionList = IC_ColorCorrectionList()
    
    // Levels (Compatibility)
    public var levelsShadow: Float {
        get { levels.levelsRGB.shadow }
        set { levels.levelsRGB.shadow = newValue }
    }
    public var levelsHighlight: Float {
        get { levels.levelsRGB.highlight }
        set { levels.levelsRGB.highlight = newValue }
    }
    public var levelsMidtone: Float {
        get { levels.levelsRGB.midtone }
        set { levels.levelsRGB.midtone = newValue }
    }
    public var levelsTargetShadow: Float {
        get { levels.levelsRGB.targetShadow }
        set { levels.levelsRGB.targetShadow = newValue }
    }
    public var levelsTargetHighlight: Float {
        get { levels.levelsRGB.targetHighlight }
        set { levels.levelsRGB.targetHighlight = newValue }
    }
    
    // Legacy support
    public var sharpeningAmount: Float {
        get { sharpening.amount }
        set { sharpening.amount = newValue }
    }
    public var denoise: IC_Denoise {
        get { noiseReduction }
        set { noiseReduction = newValue }
    }
    
    // Geometry
    public var keystone: IC_KeystoneRaw
    public var geometry: IC_KeystoneRaw {
        get { keystone }
        set { keystone = newValue }
    }
    
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    
    // Color Grading (IMG-004)
    public var colorBalance: ColorBalanceSettings
    
    // Local Adjustments (v16.7 parity: array of 16 layers)
    public var localAdjustments: [IC_LocalAdjustCfg]

    // A detected face belongs to the variant, independently of the 16
    // editable layer slots. Only active feature masks take part in rendering.
    package var portraitAdjustments: [IC_LocalAdjustCfg] = []
    var renderAdjustments: [IC_LocalAdjustCfg] {
        portraitAdjustments.isEmpty ? localAdjustments : localAdjustments + portraitAdjustments
    }
    
    // Color (v16.7 additions)
    public var colorBalanceShadows: IC_RGB32
    public var colorBalanceMidtones: IC_RGB32
    public var colorBalanceHighlights: IC_RGB32
    
    // Additional compatibility fields
    public var isSoftProofingEnabled: Bool = false
    public var proofingProfileID: String? = nil
    public var showGamutWarning: Bool = false
    
    // Color management
    public var inputProfileID: String? = nil
    public var outputProfileID: String? = nil
    public var toneCurveID: String = "Auto"
    
    public init() {
        self.exposure = 0.0
        self.contrast = 0.0
        self.brightness = 0.0
        self.saturation = 0.0
        self.kelvin = 5000.0
        self.tint = 0.0
        self.keystone = IC_KeystoneRaw()
        self.flipHorizontal = false
        self.flipVertical = false
        self.colorBalance = ColorBalanceSettings()
        self.localAdjustments = (0..<16).map { IC_LocalAdjustCfg(layerId: UInt32($0)) }
        self.colorBalanceShadows = IC_RGB32()
        self.colorBalanceMidtones = IC_RGB32()
        self.colorBalanceHighlights = IC_RGB32()
    }
}
