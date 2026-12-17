import SwiftUI
import Foundation
import AppCoreShared
import ImageCore
import DataCore
import Combine

// Spot Removal State (UI-203)
public struct SpotItem: Identifiable, Codable {
    public let id: UUID
    public var type: Int // 0: Dust, 1: Spot
    public var center: CGPoint
    public var radius: Double
    
    public init(id: UUID = UUID(), type: Int = 0, center: CGPoint = CGPoint(x: 0.5, y: 0.5), radius: Double = 10.0) {
        self.id = id
        self.type = type
        self.center = center
        self.radius = radius
    }
}

private final class GradientMaskPreviewJob: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

private final class PendingAdjustmentEdit {
    weak var variant: VariantBase?
    weak var layer: LayerBase?
    let databaseGeneration = DataCoreManager.shared.databaseGeneration
    let before: COVariantHistorySnapshot
    var committed = false
    init(variant: VariantBase) {
        self.variant = variant
        layer = variant.activeLayer
        before = COVariantHistorySnapshot(variant: variant)
    }
}

extension Notification.Name {
    static let COAdjustmentUserEditDidBegin = Notification.Name("COAdjustmentUserEditDidBegin")
}

// Composition State (UI-204)
public struct GuideItem: Identifiable, Codable {
    public let id: UUID
    public var position: Double // 0.0 to 1.0
    public var isVertical: Bool
    
    public init(id: UUID = UUID(), position: Double, isVertical: Bool) {
        self.id = id
        self.position = position
        self.isVertical = isVertical
    }
}

/// Reconstructed controller for managing adjustment tool states.
/// Bridges the UI sliders to the underlying MCVariant settings.
public class AdjustmentToolController: ObservableObject, HardwareActionDelegate {
    public static let shared = AdjustmentToolController()
    
    @Published public var currentVariant: VariantBase? {
        willSet {
            if currentVariant !== newValue {
                flushPendingAdjustments()
                if let currentVariant {
                    if originalSettings != nil, let model = currentVariant.mcVariant {
                        restoreStylePreview(on: currentVariant, mcVariant: model)
                    }
                    let state = inspectionState(for: currentVariant)
                    state.zoom = zoomLevel
                    state.viewport = viewportRect
                    state.point = focusPoint
                    state.focusZoom = focusZoomLevel
                    state.mode = focusAIMode
                }
            }
        }
        didSet {
            if oldValue !== currentVariant {
                viewerHistogram.clear()
                levelsHistogram.clear()
                viewerInspection.frame = nil
                restoreInspectionState(for: currentVariant)
                previewRequest?.cancel()
                previewRequest = nil
                previewRequestID = nil
                retouchPreview = nil
                isDetectingRetouchFaces = false
                retouchPreviewFailed = false
                restoreRetouchSelection(for: currentVariant)
                pendingAdjustmentEdit = nil
                whiteBalancePick?.work.cancel()
                whiteBalancePick = nil
                isInteracting = false
                cancelGradientPreview()
                currentLinearGradient = nil
                currentRadialGradient = nil
            }
            BrushSettingsManager.shared.activeVariant = currentVariant
            if let currentVariant {
                COUndoRedoManager.shared.prepareHistory(for: currentVariant)
            }
            refreshToolValues()
        }
    }
    private var cancellables = Set<AnyCancellable>()
    private var isUpdatingFromModel = false
    private var directLumaOperation: COLumaRangeViewController?
    private var pendingAdjustmentEdit: PendingAdjustmentEdit?
    private var nativeControlBaseline: [String: Double] = [:]
    private var whiteBalanceBaseline: KelvinTint?
    private let whiteBalancePickQueue = DispatchQueue(label: "OpenC1.WhiteBalancePicker", qos: .userInitiated)
    private var whiteBalancePick: (id: UUID, work: DispatchWorkItem)?
    
    // MARK: - Published State
    @Published public var exposure: Float = 0.0
    @Published public var contrast: Float = 0.0
    @Published public var brightness: Float = 0.0
    @Published public var saturation: Float = 0.0
    
    @Published public var kelvin: Float = 5000.0
    @Published public var tint: Float = 0.0
    
    @Published public var highlights: Float = 0.0
    @Published public var shadows: Float = 0.0
    @Published public var whites: Float = 0.0
    @Published public var blacks: Float = 0.0
    
    // Navigator State (UI-203)
    let viewerInspection = ViewerInspection()
    @Published public var zoomLevel: Double = 1.0
    @Published public var viewportRect: CGRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
    
    // Multi-view sync (Pan Cursor Tool spec)
    // Read only while routing pointer events. Shift changes must not request
    // a new image frame and cancel a focused source-handle keyboard gesture.
    public var multiViewPanning: Bool = false
    
    // AI Crop Studio State (UI-204)
    @Published public var aiCropTopMargin: Double = 10.0 {
        didSet { AICropSettingsController.shared.margins.top = aiCropTopMargin }
    }
    @Published public var aiCropBottomMargin: Double = 10.0 {
        didSet { AICropSettingsController.shared.margins.bottom = aiCropBottomMargin }
    }
    @Published public var aiCropLeftMargin: Double = 10.0 {
        didSet { AICropSettingsController.shared.margins.left = aiCropLeftMargin }
    }
    @Published public var aiCropRightMargin: Double = 10.0 {
        didSet { AICropSettingsController.shared.margins.right = aiCropRightMargin }
    }
    @Published public var aiCropShowGuides: Bool = true {
        didSet { AICropSettingsController.shared.showGuides = aiCropShowGuides }
    }
    @Published public var aiCropReferencePoint: Int = 0 { // 0: Center, 1: Top, 2: Eyes
        didSet { AICropSettingsController.shared.referencePoint = aiCropReferencePoint }
    }
    @Published public var aiCropLockAspect: Bool = true {
        didSet { AICropSettingsController.shared.lockAspect = aiCropLockAspect }
    }
    
    // COStyles State (UI-204)
    @Published public var stackCOStyles: Bool = false
    @Published public var styleOpacity: Double = 100.0 // 0 to 100
    
    // Smart Adjustments State (AI-204)
    @Published public var smartExposureEnabled: Bool = true
    @Published public var smartWhiteBalanceEnabled: Bool = true
    @Published public var smartReference: COFaceExposureNormalizer.FaceReference? = nil
    @Published public var smartReferenceVariantID: String? = nil
    
    // Spot Removal State (UI-203)
    @Published public var spots: [SpotItem] = []
    @Published public var selectedSpotID: UUID?
    
    // Levels State (RGB)
    @Published public var levelsBlackPointRGB: Float = 0.0
    @Published public var levelsWhitePointRGB: Float = 1.0
    @Published public var levelsMidtoneRGB: Float = 1.0
    @Published public var levelsTargetBlackRGB: Float = 0.0
    @Published public var levelsTargetWhiteRGB: Float = 1.0
    
    // Levels State (Red)
    @Published public var levelsBlackPointR: Float = 0.0
    @Published public var levelsWhitePointR: Float = 1.0
    @Published public var levelsMidtoneR: Float = 1.0
    @Published public var levelsTargetBlackR: Float = 0.0
    @Published public var levelsTargetWhiteR: Float = 1.0
    
    // Levels State (Green)
    @Published public var levelsBlackPointG: Float = 0.0
    @Published public var levelsWhitePointG: Float = 1.0
    @Published public var levelsMidtoneG: Float = 1.0
    @Published public var levelsTargetBlackG: Float = 0.0
    @Published public var levelsTargetWhiteG: Float = 1.0
    
    // Levels State (Blue)
    @Published public var levelsBlackPointB: Float = 0.0
    @Published public var levelsWhitePointB: Float = 1.0
    @Published public var levelsMidtoneB: Float = 1.0
    @Published public var levelsTargetBlackB: Float = 0.0
    @Published public var levelsTargetWhiteB: Float = 1.0
    
    // Histogram State
    let viewerHistogram = ViewerHistogram()
    let levelsHistogram = ViewerHistogram()
    public var currentHistogram: POHistogram { viewerHistogram.value }
    
    // Curves State
    @Published public var curvesPointsRGB: [CGPoint] = [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)]
    @Published public var curvesPointsLuma: [CGPoint] = [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)]
    @Published public var curvesPointsRed: [CGPoint] = [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)]
    @Published public var curvesPointsGreen: [CGPoint] = [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)]
    @Published public var curvesPointsBlue: [CGPoint] = [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)]
    @Published public var curvesSelectedChannel: Int = 0 // 0: RGB, 1: Luma, 2: Red, 3: Green, 4: Blue
    
    // Base Characteristics (UI-204)
    @Published public var iccProfile: String = "Generic RGB"
    @Published public var toneCurve: String = "Auto"
    @Published public var engineVersion: String = "Capture One 16"
    public var isProStandard: Bool { iccProfile.localizedCaseInsensitiveContains("ProStandard") }
    
    // Color Editor (UI-204)
    @Published public var colorEditorMode: Int = 0 // 0: Basic, 1: Advanced, 2: Skin Tone
    @Published public var directColorEditorEnabled: Bool = false
    
    // Negative Film (UI-202)
    @Published public var negativeFilmEnabled: Bool = false
    @Published public var negativeFilmType: Int = 0 // 0: B&W, 1: Color
    
    // Ratings & Color Tag
    @Published public var rating: Int = 0
    @Published public var colorTag: VariantBase.ColorTag = .none
    
    // Clarity & Structure
    @Published public var clarityAmount: Float = 0.0
    @Published public var structureAmount: Float = 0.0
    @Published public var clarityMethod: Int = 0 // 0: Classic, 1: Punch, 2: Neutral, 3: Natural
    
    // Advanced Color Editor
    @Published public var colorCorrections: [IC_ColorCorrection] = []
    
    // Basic Color Editor (UI-204)
    @Published public var basicColorHue: [Double] = Array(repeating: 0.0, count: 8)
    @Published public var basicColorSat: [Double] = Array(repeating: 0.0, count: 8)
    @Published public var basicColorLum: [Double] = Array(repeating: 0.0, count: 8)
    
    // Skin Tone Uniformity & Amount
    @Published public var skinHueUniformity: Float = 0.0
    @Published public var skinSatUniformity: Float = 0.0
    @Published public var skinLumaUniformity: Float = 0.0
    @Published public var skinHueAmount: Float = 0.0
    @Published public var skinSatAmount: Float = 0.0
    @Published public var skinLumaAmount: Float = 0.0
    
    // Lens Correction (ENG-006)
    @Published public var lensDistortion: Double = 0.0
    @Published public var lensSharpnessFalloff: Double = 0.0
    @Published public var lensLightFalloff: Double = 0.0
    @Published public var lensShiftX: Float = 0.0
    @Published public var lensShiftY: Float = 0.0
    @Published public var clipDistortedEdges: Bool = false
    
    // Black & White (UI-202)
    @Published public var blackAndWhiteEnabled: Bool = false
    @Published public var bwRed: Double = 0.0
    @Published public var bwYellow: Double = 0.0
    @Published public var bwGreen: Double = 0.0
    @Published public var bwCyan: Double = 0.0
    @Published public var bwBlue: Double = 0.0
    @Published public var bwMagenta: Double = 0.0
    @Published public var bwSplitToneHighlightHue: Double = 0.0
    @Published public var bwSplitToneHighlightSaturation: Double = 0.0
    @Published public var bwSplitToneShadowHue: Double = 0.0
    @Published public var bwSplitToneShadowSaturation: Double = 0.0
    
    // Dehaze & Vignetting (UI-202)
    @Published public var dehazeAmount: Double = 0.0
    @Published public var dehazeShadowToneHue: Double = 0.0
    @Published public var dehazeColor: Color = .gray
    @Published public var vignettingAmount: Double = 0.0
    @Published public var vignettingMethod: Int = 0
    
    // Match Look (TOOL-301)
    @Published public var matchLookImpact: Float = 100.0
    @Published public var matchLookReferenceVariantID: String? = nil
    
    // Moire (UI-203)
    @Published public var moireAmount: Double = 0.0
    @Published public var moirePattern: Double = 0.0
    
    // Crop & Rotation (UI-204)
    @Published public var cropRect: CGRect = .zero
    @Published public var rotationAngle: Double = 0.0
    @Published public var isCropOrientationSwapped: Bool = false
    @Published public var flipHorizontal: Bool = false
    @Published public var flipVertical: Bool = false
    @Published public var keystoneVertical: Double = 0.0
    @Published public var keystoneHorizontal: Double = 0.0
    @Published public var cropRatioIndex: Int = 0
    @Published public var cropGridIndex: Int = 0 // 0: 3x3, 1: Golden Ratio, etc.
    @Published public var cropShowMask: Bool = true
    @Published public var cropMaskOpacity: Double = 50.0
    @Published public var cropMaskBrightness: Double = 0.0
    @Published public var respectFujifilmInCameraCrop: Bool = true
    @Published public var customRatios: [String] = []
    
    // Grid & Guides (UI-204)
    @Published public var gridTypeIndex: Int = 0
    @Published public var gridColorIndex: Int = 0 // 0: White, 1: Gray, 2: Black, 3: Amber
    @Published public var gridFollowCrop: Bool = true
    @Published public var gridFibonacciClockwise: Bool = false
    @Published public var gridFibonacciMirror: Bool = false
    @Published public var guides: [GuideItem] = []
    
    private func updateIfChanged<T: Equatable>(_ property: inout T, _ newValue: T) {
        if property != newValue {
            property = newValue
        }
    }
    
    // Keystone State (AI-003)
    @Published public var keystoneTiltX: Double = 0.0
    @Published public var keystoneTiltY: Double = 0.0
    @Published public var keystoneAmount: Double = 100.0
    @Published public var keystoneAspect: Double = 0.0
    @Published public var keystoneSkew: Double = 0.0
    @Published public var keystoneFocalLength: Double = 35.0
    @Published public var keystonePoints: KeystonePoints? = nil // TETH-004
    
    // Focus Tool State (UI-203)
    @Published public var focusPoint: CGPoint = CGPoint(x: 0.5, y: 0.5)
    @Published public var focusZoomIndex: Int = 0 // 0: 100%, 1: 200%, 2: 400%
    @Published public var focusAIMode: Int = 0 // 0: Manual, 1: Eye, 2: Face
    @Published public var focusZoomLevel: Double = 1.0 // Legacy/Flexible support
    
    // Masking State (UI-204)
    @Published public var showMaskOverlay: Bool = false
    @Published public var maskOverlayVersion: Int = 0
    @Published public var currentLinearGradient: LinearGradientMask? = nil
    @Published public var currentRadialGradient: RadialGradientMask? = nil
    private let gradientPreviewQueue = DispatchQueue(label: "CaptureOne.GradientMaskPreview", qos: .userInitiated)
    private let gradientPreviewOwner = UUID()
    private var gradientPreviewJob: GradientMaskPreviewJob?
    private weak var gradientPreviewLayer: LayerBase?
    
    // Luma Range State (UI-204)
    @Published public var lumaRangeRadius: Double = 5.0
    @Published public var lumaRangeSensitivity: Double = 50.0
    
    // Smart Adjustments (AI-002)
    
    // Soft Proofing (ENG-011)
    @Published public var isSoftProofingEnabled: Bool = false
    @Published public var proofingProfileID: String = "sRGB"
    @Published public var showGamutWarning: Bool = false
    
    // Masking Preferences (GAP-404)
    @Published public var maskVisibilityMode: Int = 2 { // 0: Never, 1: Always, 2: Only When Brushing, 3: Grayscale
        didSet { applyMaskVisibilityMode() }
    }
    @Published public var maskColorIndex: Int = 0 // 0: Red, 1: Green, 2: Blue
    @Published public var maskRefineEdge: Double = 0.0
    @Published public var maskFeather: Double = 0.0
    
    @Published public var chromaticAberration: Bool = false
    @Published public var diffraction: Bool = false
    @Published public var isLCCActive: Bool = false
    @Published public var lccProfileUUID: String? = nil
    @Published public var lccLightFalloffEnabled: Bool = true
    @Published public var lccLightFalloffAmount: Double = 100.0
    @Published public var lccDustRemovalEnabled: Bool = true
    @Published public var lccUniformityEnabled: Bool = true

    // Noise Reduction (ENG-007)
    @Published public var nrLuminance: Double = 50.0
    @Published public var nrDetails: Double = 50.0
    @Published public var nrColor: Double = 50.0
    @Published public var nrSinglePixel: Double = 0.0
    
    // Sharpening (ENG-007)
    @Published public var sharpAmount: Double = 100.0
    @Published public var sharpRadius: Double = 0.8
    @Published public var sharpThreshold: Double = 1.0
    @Published public var sharpHalo: Double = 0.0

    // Film Grain (ENG-008)
    @Published public var filmGrainAmount: Double = 0.0
    @Published public var filmGrainDensity: Double = 50.0
    @Published public var filmGrainGranularity: Double = 50.0
    @Published public var filmGrainType: IC_FilmGrainType = .fine

    // Color Balance (UI-003)
    @Published public var cbShadow: ColorBalanceValue = .neutral
    @Published public var cbMidtone: ColorBalanceValue = .neutral
    @Published public var cbHighlight: ColorBalanceValue = .neutral
    @Published public var cbMaster: ColorBalanceValue = .neutral

    // AI Retouching (AI-204)
    @Published public var blemishAmount: Double = 0.0
    @Published public var includeNeckInBlemishRemoval = false
    @Published public var darkCirclesAmount: Double = 0.0
    @Published public var faceSculptingContouring: Double = 0.0
    @Published public var evenSkinAmount: Double = 0.0
    @Published public var evenSkinTexture: Double = 0.0
    @Published public var includeNeckInSkinEvening = false
    @Published public var retouchTeethBrightness: Double = 0.0
    @Published public var retouchTeethDesaturation: Double = 0.0
    @Published public var retouchEyesBothIris: Double = 0.0
    @Published public var retouchEyesBothSclera: Double = 0.0
    @Published public var retouchEyesLeftIris: Double = 0.0
    @Published public var retouchEyesLeftSclera: Double = 0.0
    @Published public var retouchEyesRightIris: Double = 0.0
    @Published public var retouchEyesRightSclera: Double = 0.0
    /// The retouch layer opacity. Measured as the RetouchFaceSkin tool's
    /// first affectedVariantKey with default 100 (ZRETOUCHINGOPACITY).
    @Published public var retouchingOpacity: Double = 100.0
    @Published public private(set) var isDetectingRetouchFaces = false
    @Published public private(set) var detectedRetouchFaceCount = 0

    @Published public var isInteracting: Bool = false
    
    // The inspector owns its model while mounted. A strong cache here
    // would retain both controllers after the document is closed.
    private weak var cachedBlackAndWhiteController: COBlackAndWhiteToolController?
    public var blackAndWhiteController: COBlackAndWhiteToolController {
        if let cachedBlackAndWhiteController { return cachedBlackAndWhiteController }
        let controller = COBlackAndWhiteToolController(adjustmentController: self)
        cachedBlackAndWhiteController = controller
        return controller
    }

    // Live Preview State (UI-010)
    private var originalSettings: [String: Any]?
    @Published public var previewingCOStyle: COStyle?

    /// Compatibility surface used by the original Styles tool.
    public var previewingStyle: Style? { previewingCOStyle }

    /// Compatibility surface for the original stacking preference name.
    public var stackStyles: Bool {
        get { stackCOStyles }
        set { stackCOStyles = newValue }
    }

    // Filtering State
    @Published public var activePredicate: COFilterPredicate = COFilterPredicate()
    
    public init() {
        setupChangeObservers()
        setupRecipeSync()
        setupNegativeFilmSync()
        setupZoomViewportSync()
        setupTetheringSync()
    }
    
    private func setupTetheringSync() {
        COTetherCaptureService.shared.onVariantIngested = { [weak self] newVariant in
            guard let self = self else { return }
            
            let primary = self.currentVariant
            // Logic: In a real app, we might track the last captured variant specifically
            // For now, we use currentVariant as reference if mode is 'Primary' or 'Last'.
            
            CONextCaptureAdjustmentsController.shared.applyAdjustmentsToNextCapture(
                newVariant: newVariant, 
                lastVariant: primary, // Simplified: use current as last for this simulation
                primaryVariant: primary
            )
            
            // Auto-select the new variant if needed
            DispatchQueue.main.async {
                self.currentVariant = newVariant
            }
        }
    }
    
    // Viewport and focus navigation must never start a photo adjustment,
    // persist scalar edits, or enter the document undo stack.
    private final class InspectionState {
        var zoom: Double?
        var viewport: CGRect?
        var point: CGPoint?
        var focusZoom: Double?
        var mode: Int?
        var selectedFace: CGRect?
    }

    private let inspectionStates = NSMapTable<VariantBase, InspectionState>.weakToStrongObjects()

    private func inspectionState(for variant: VariantBase) -> InspectionState {
        if let existing = inspectionStates.object(forKey: variant) { return existing }
        let state = InspectionState()
        inspectionStates.setObject(state, forKey: variant)
        return state
    }

    private func restoreInspectionState(for variant: VariantBase?) {
        let state = variant.flatMap { inspectionStates.object(forKey: $0) }
        let model = variant?.mcVariant
        // Keep the current inspection point while stepping through new images.
        // A previously visited variant restores its own framing.
        let previousViewport = viewportRect
        let storedZoom = state?.zoom ?? model?.objectForKey("ZZOOM_LEVEL") as? Double ?? (variant == nil ? 1 : zoomLevel)
        zoomLevel = storedZoom.isFinite && storedZoom > 0 ? storedZoom : 1
        let size = 1 / max(1, zoomLevel)
        let saved = state?.viewport ?? model?.objectForKey("ZVIEWPORT_RECT") as? CGRect
        let x = saved?.midX ?? previousViewport.midX
        let y = saved?.midY ?? previousViewport.midY
        viewportRect = CGRect(x: max(0, min(1 - size, x - size / 2)), y: max(0, min(1 - size, y - size / 2)),
                              width: size, height: size)
        focusZoomLevel = state?.focusZoom ?? model?.objectForKey("ZFOCUS_ZOOM") as? Double ?? 1
        focusPoint = state?.point ?? model?.objectForKey("ZFOCUS_POINT") as? CGPoint ?? focusPoint
        focusAIMode = state?.mode ?? model?.objectForKey("ZFOCUS_AI_MODE") as? Int ?? focusAIMode
    }

    private func setupZoomViewportSync() {
        // Keep the initial zoom/viewport calculation, but classify its immediate
        // subscription emission as internal setup, not an image adjustment.
        let previous = isUpdatingFromModel
        isUpdatingFromModel = true
        defer { isUpdatingFromModel = previous }
        $zoomLevel
            .sink { [weak self] zoom in
                guard let self = self else { return }
                
                // Fit is 1. Older workspaces can also store 0. The Viewer
                // converts the drawable's actual pixel ratio to this scale.
                let size: CGFloat = 1 / max(1, zoom)
                
                let current = self.viewportRect
                // Keep the center of the viewport same if possible
                let centerX = current.origin.x + current.width / 2
                let centerY = current.origin.y + current.height / 2
                let newOriginX = max(0, min(1.0 - size, centerX - size / 2))
                let newOriginY = max(0, min(1.0 - size, centerY - size / 2))
                self.viewportRect = CGRect(x: newOriginX, y: newOriginY, width: size, height: size)
            }
            .store(in: &cancellables)
    }
    
    private func mapLevels(black: Float, white: Float, midtone: Float, tBlack: Float, tWhite: Float) -> IC_Levels {
        var l = IC_Levels()
        l.shadow = black
        l.highlight = white
        l.midtone = midtone
        l.targetShadow = tBlack
        l.targetHighlight = tWhite
        return l
    }
    
    private func mapCurve(_ pts: [CGPoint]) -> ICCurve {
        var curve = ICCurve()
        curve.count = Int32(min(pts.count, 16))
        for i in 0..<Int(curve.count) {
            curve.points[i] = ICCurvePoint(x: Float(pts[i].x), y: Float(pts[i].y))
        }
        return curve
    }
    
    private func setupNegativeFilmSync() {
        $negativeFilmEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self = self else { return }
                // Automatically switch Curves to Negative preset (diagonal 1,1 to 0,0)
                // if they are currently at default (0,0 to 1,1)
                if enabled {
                    if self.curvesPointsRGB == [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)] {
                        self.curvesPointsRGB = [CGPoint(x: 0.0, y: 1.0), CGPoint(x: 1.0, y: 0.0)]
                    }
                } else {
                    if self.curvesPointsRGB == [CGPoint(x: 0.0, y: 1.0), CGPoint(x: 1.0, y: 0.0)] {
                        self.curvesPointsRGB = [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)]
                    }
                }
            }
            .store(in: &cancellables)
    }
    
    private func setupRecipeSync() {
        // Automatically update proofing profile when primary recipe changes
        OutputRecipeManager.shared.$primaryRecipe
            .sink { [weak self] recipe in
                if let recipe = recipe {
                    // Map recipe profile string to internal ID
                    // This is a simplification: in reality it might need mapping
                    self?.isUpdatingFromModel = true
                    self?.proofingProfileID = recipe.iccProfile
                    self?.isUpdatingFromModel = false
                }
            }
            .store(in: &cancellables)
    }
    
    private func setupChangeObservers() {
        // Evaluate the 'isUpdatingFromModel' flag synchronously at the moment the value changes,
        // BEFORE the debounce delays the execution. This mimics Capture One's 'ChangeOrigin' (User vs Internal).
        let observe = { [weak self] (publisher: AnyPublisher<Void, Never>) -> AnyPublisher<Void, Never> in
            publisher
                // Published emits its initial value on subscription. Treating
                // that emission as a user edit overwrites a variant shortly
                // after binding it with the controller's neutral defaults.
                .dropFirst()
                .filter { _ in self?.isUpdatingFromModel == false }
                .eraseToAnyPublisher()
        }
        
        // Observe all published properties and commit changes when they change
        let publishers: [AnyPublisher<Void, Never>] = [
            observe($exposure.map { _ in }.eraseToAnyPublisher()),
            observe($contrast.map { _ in }.eraseToAnyPublisher()),
            observe($brightness.map { _ in }.eraseToAnyPublisher()),
            observe($saturation.map { _ in }.eraseToAnyPublisher()),
            observe($cbMaster.map { _ in }.eraseToAnyPublisher()),
            observe($cbShadow.map { _ in }.eraseToAnyPublisher()),
            observe($cbMidtone.map { _ in }.eraseToAnyPublisher()),
            observe($cbHighlight.map { _ in }.eraseToAnyPublisher()),
            observe($kelvin.map { _ in }.eraseToAnyPublisher()),
            observe($tint.map { _ in }.eraseToAnyPublisher()),
            observe($highlights.map { _ in }.eraseToAnyPublisher()),
            observe($shadows.map { _ in }.eraseToAnyPublisher()),
            observe($whites.map { _ in }.eraseToAnyPublisher()),
            observe($blacks.map { _ in }.eraseToAnyPublisher()),
            observe($levelsBlackPointRGB.map { _ in }.eraseToAnyPublisher()),
            observe($levelsWhitePointRGB.map { _ in }.eraseToAnyPublisher()),
            observe($levelsMidtoneRGB.map { _ in }.eraseToAnyPublisher()),
            observe($levelsTargetBlackRGB.map { _ in }.eraseToAnyPublisher()),
            observe($levelsTargetWhiteRGB.map { _ in }.eraseToAnyPublisher()),
            observe($levelsBlackPointR.map { _ in }.eraseToAnyPublisher()),
            observe($levelsWhitePointR.map { _ in }.eraseToAnyPublisher()),
            observe($levelsMidtoneR.map { _ in }.eraseToAnyPublisher()),
            observe($levelsTargetBlackR.map { _ in }.eraseToAnyPublisher()),
            observe($levelsTargetWhiteR.map { _ in }.eraseToAnyPublisher()),
            observe($levelsBlackPointG.map { _ in }.eraseToAnyPublisher()),
            observe($levelsWhitePointG.map { _ in }.eraseToAnyPublisher()),
            observe($levelsMidtoneG.map { _ in }.eraseToAnyPublisher()),
            observe($levelsTargetBlackG.map { _ in }.eraseToAnyPublisher()),
            observe($levelsTargetWhiteG.map { _ in }.eraseToAnyPublisher()),
            observe($levelsBlackPointB.map { _ in }.eraseToAnyPublisher()),
            observe($levelsWhitePointB.map { _ in }.eraseToAnyPublisher()),
            observe($levelsMidtoneB.map { _ in }.eraseToAnyPublisher()),
            observe($levelsTargetBlackB.map { _ in }.eraseToAnyPublisher()),
            observe($levelsTargetWhiteB.map { _ in }.eraseToAnyPublisher()),
            observe($curvesPointsRGB.map { _ in }.eraseToAnyPublisher()),
            observe($curvesPointsLuma.map { _ in }.eraseToAnyPublisher()),
            observe($curvesPointsRed.map { _ in }.eraseToAnyPublisher()),
            observe($curvesPointsGreen.map { _ in }.eraseToAnyPublisher()),
            observe($curvesPointsBlue.map { _ in }.eraseToAnyPublisher()),
            observe($curvesSelectedChannel.map { _ in }.eraseToAnyPublisher()),
            observe($rating.map { _ in }.eraseToAnyPublisher()),
            observe($colorTag.map { _ in }.eraseToAnyPublisher()),
            observe($activePredicate.map { _ in }.eraseToAnyPublisher()),
            observe($clarityAmount.map { _ in }.eraseToAnyPublisher()),
            observe($structureAmount.map { _ in }.eraseToAnyPublisher()),
            observe($clarityMethod.map { _ in }.eraseToAnyPublisher()),
            observe($colorCorrections.map { _ in }.eraseToAnyPublisher()),
            observe($basicColorHue.map { _ in }.eraseToAnyPublisher()),
            observe($basicColorSat.map { _ in }.eraseToAnyPublisher()),
            observe($basicColorLum.map { _ in }.eraseToAnyPublisher()),
            observe($skinHueUniformity.map { _ in }.eraseToAnyPublisher()),
            observe($skinSatUniformity.map { _ in }.eraseToAnyPublisher()),
            observe($skinLumaUniformity.map { _ in }.eraseToAnyPublisher()),
            observe($skinHueAmount.map { _ in }.eraseToAnyPublisher()),
            observe($skinSatAmount.map { _ in }.eraseToAnyPublisher()),
            observe($skinLumaAmount.map { _ in }.eraseToAnyPublisher()),
            observe($lensDistortion.map { _ in }.eraseToAnyPublisher()),
            observe($lensSharpnessFalloff.map { _ in }.eraseToAnyPublisher()),
            observe($lensLightFalloff.map { _ in }.eraseToAnyPublisher()),
            observe($lensShiftX.map { _ in }.eraseToAnyPublisher()),
            observe($lensShiftY.map { _ in }.eraseToAnyPublisher()),
            observe($clipDistortedEdges.map { _ in }.eraseToAnyPublisher()),
            observe($chromaticAberration.map { _ in }.eraseToAnyPublisher()),
            observe($diffraction.map { _ in }.eraseToAnyPublisher()),
            observe($isLCCActive.map { _ in }.eraseToAnyPublisher()),
            observe($lccProfileUUID.map { _ in }.eraseToAnyPublisher()),
            observe($lccLightFalloffEnabled.map { _ in }.eraseToAnyPublisher()),
            observe($lccLightFalloffAmount.map { _ in }.eraseToAnyPublisher()),
            observe($lccDustRemovalEnabled.map { _ in }.eraseToAnyPublisher()),
            observe($lccUniformityEnabled.map { _ in }.eraseToAnyPublisher()),
            observe($isSoftProofingEnabled.map { _ in }.eraseToAnyPublisher()),
            observe($proofingProfileID.map { _ in }.eraseToAnyPublisher()),
            observe($showGamutWarning.map { _ in }.eraseToAnyPublisher()),
            observe($showMaskOverlay.map { _ in }.eraseToAnyPublisher()),
            observe($maskVisibilityMode.map { _ in }.eraseToAnyPublisher()),
            observe($maskColorIndex.map { _ in }.eraseToAnyPublisher()),
            observe($maskRefineEdge.map { _ in }.eraseToAnyPublisher()),
            observe($maskFeather.map { _ in }.eraseToAnyPublisher()),
            observe($keystoneTiltX.map { _ in }.eraseToAnyPublisher()),
            observe($keystoneTiltY.map { _ in }.eraseToAnyPublisher()),
            observe($keystoneAmount.map { _ in }.eraseToAnyPublisher()),
            observe($keystoneAspect.map { _ in }.eraseToAnyPublisher()),
            observe($keystoneSkew.map { _ in }.eraseToAnyPublisher()),
            observe($keystoneFocalLength.map { _ in }.eraseToAnyPublisher()),
            observe($nrLuminance.map { _ in }.eraseToAnyPublisher()),
            observe($nrDetails.map { _ in }.eraseToAnyPublisher()),
            observe($nrColor.map { _ in }.eraseToAnyPublisher()),
            observe($nrSinglePixel.map { _ in }.eraseToAnyPublisher()),
            observe($sharpAmount.map { _ in }.eraseToAnyPublisher()),
            observe($sharpRadius.map { _ in }.eraseToAnyPublisher()),
            observe($sharpThreshold.map { _ in }.eraseToAnyPublisher()),
            observe($sharpHalo.map { _ in }.eraseToAnyPublisher()),
            observe($iccProfile.map { _ in }.eraseToAnyPublisher()),
            observe($toneCurve.map { _ in }.eraseToAnyPublisher()),
            observe($flipHorizontal.map { _ in }.eraseToAnyPublisher()),
            observe($flipVertical.map { _ in }.eraseToAnyPublisher()),
            observe($filmGrainAmount.map { _ in }.eraseToAnyPublisher()),
            observe($filmGrainDensity.map { _ in }.eraseToAnyPublisher()),
            observe($filmGrainGranularity.map { _ in }.eraseToAnyPublisher()),
            observe($filmGrainType.map { _ in }.eraseToAnyPublisher()),
            observe($stackCOStyles.map { _ in }.eraseToAnyPublisher()),
            observe($blackAndWhiteEnabled.map { _ in }.eraseToAnyPublisher()),
            observe($bwRed.map { _ in }.eraseToAnyPublisher()),
            observe($bwYellow.map { _ in }.eraseToAnyPublisher()),
            observe($bwGreen.map { _ in }.eraseToAnyPublisher()),
            observe($bwCyan.map { _ in }.eraseToAnyPublisher()),
            observe($bwBlue.map { _ in }.eraseToAnyPublisher()),
            observe($bwMagenta.map { _ in }.eraseToAnyPublisher()),
            observe($bwSplitToneHighlightHue.map { _ in }.eraseToAnyPublisher()),
            observe($bwSplitToneHighlightSaturation.map { _ in }.eraseToAnyPublisher()),
            observe($bwSplitToneShadowHue.map { _ in }.eraseToAnyPublisher()),
            observe($bwSplitToneShadowSaturation.map { _ in }.eraseToAnyPublisher()),
            observe($dehazeAmount.map { _ in }.eraseToAnyPublisher()),
            observe($dehazeColor.map { _ in }.eraseToAnyPublisher()),
            observe($vignettingAmount.map { _ in }.eraseToAnyPublisher()),
            observe($vignettingMethod.map { _ in }.eraseToAnyPublisher()),
            observe($matchLookImpact.map { _ in }.eraseToAnyPublisher()),
            observe($matchLookReferenceVariantID.map { _ in }.eraseToAnyPublisher()),
            observe($moireAmount.map { _ in }.eraseToAnyPublisher()),
            observe($moirePattern.map { _ in }.eraseToAnyPublisher()),
            observe($cropRect.map { _ in }.eraseToAnyPublisher()),
            observe($rotationAngle.map { _ in }.eraseToAnyPublisher()),
            observe($lumaRangeRadius.map { _ in }.eraseToAnyPublisher()),
            observe($lumaRangeSensitivity.map { _ in }.eraseToAnyPublisher()),
            observe($aiCropTopMargin.map { _ in }.eraseToAnyPublisher()),
            observe($aiCropBottomMargin.map { _ in }.eraseToAnyPublisher()),
            observe($aiCropLeftMargin.map { _ in }.eraseToAnyPublisher()),
            observe($aiCropRightMargin.map { _ in }.eraseToAnyPublisher()),
            observe($aiCropShowGuides.map { _ in }.eraseToAnyPublisher()),
            observe($aiCropReferencePoint.map { _ in }.eraseToAnyPublisher()),
            observe($aiCropLockAspect.map { _ in }.eraseToAnyPublisher()),
            observe($spots.map { _ in }.eraseToAnyPublisher()),
            observe($negativeFilmEnabled.map { _ in }.eraseToAnyPublisher()),
            observe($negativeFilmType.map { _ in }.eraseToAnyPublisher()),
            observe($cropRatioIndex.map { _ in }.eraseToAnyPublisher()),
            observe($cropGridIndex.map { _ in }.eraseToAnyPublisher()),
            observe($cropShowMask.map { _ in }.eraseToAnyPublisher()),
            observe($cropMaskOpacity.map { _ in }.eraseToAnyPublisher()),
            observe($cropMaskBrightness.map { _ in }.eraseToAnyPublisher()),
            observe($gridTypeIndex.map { _ in }.eraseToAnyPublisher()),
            observe($gridColorIndex.map { _ in }.eraseToAnyPublisher()),
            observe($guides.map { _ in }.eraseToAnyPublisher()),
            observe($blemishAmount.map { _ in }.eraseToAnyPublisher()),
            observe($includeNeckInBlemishRemoval.map { _ in }.eraseToAnyPublisher()),
            observe($darkCirclesAmount.map { _ in }.eraseToAnyPublisher()),
            observe($faceSculptingContouring.map { _ in }.eraseToAnyPublisher()),
            observe($evenSkinAmount.map { _ in }.eraseToAnyPublisher()),
            observe($evenSkinTexture.map { _ in }.eraseToAnyPublisher()),
            observe($includeNeckInSkinEvening.map { _ in }.eraseToAnyPublisher()),
            observe($retouchTeethBrightness.map { _ in }.eraseToAnyPublisher()),
            observe($retouchTeethDesaturation.map { _ in }.eraseToAnyPublisher()),
            observe($retouchEyesBothIris.map { _ in }.eraseToAnyPublisher()),
            observe($retouchEyesBothSclera.map { _ in }.eraseToAnyPublisher()),
            observe($retouchEyesLeftIris.map { _ in }.eraseToAnyPublisher()),
            observe($retouchEyesLeftSclera.map { _ in }.eraseToAnyPublisher()),
            observe($retouchEyesRightIris.map { _ in }.eraseToAnyPublisher()),
            observe($retouchEyesRightSclera.map { _ in }.eraseToAnyPublisher()),
            observe($retouchingOpacity.map { _ in }.eraseToAnyPublisher())
        ]

        
        let mergedPublishers = Publishers.MergeMany(publishers).share()
        
        // Track interacting state: set true on any change
        mergedPublishers
            .sink { [weak self] _ in
                guard let self, let variant = self.currentVariant else { return }
                if let pending = self.pendingAdjustmentEdit, pending.variant === variant, pending.layer === variant.activeLayer {
                    pending.committed = false
                } else {
                    self.pendingAdjustmentEdit = PendingAdjustmentEdit(variant: variant)
                }
                if !self.isInteracting {
                    self.isInteracting = true
                }
                // Invalidate frozen mask guides BEFORE this pending edit's
                //16ms commit, including hardware edits during an async Apply.
                NotificationCenter.default.post(name: .COAdjustmentUserEditDidBegin, object: self)
            }
            .store(in: &cancellables)
            
        // Track interacting state: set false after 100ms of no changes (Snappy/Nervous transition)
        mergedPublishers
            .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.flushPendingAdjustments()
            }
            .store(in: &cancellables)
            
        // Listen for Undo/Redo/Reset notifications to refresh the UI
        NotificationCenter.default.publisher(for: .COUndoRedoDidUpdate)
            .merge(with: NotificationCenter.default.publisher(for: .COVariantAdjustmentsDidReset))
            .sink { [weak self] notification in
                guard let self else { return }
                if let variant = notification.object as? VariantBase, variant !== self.currentVariant { return }
                self.restoreRetouchSelection(for: self.currentVariant)
                self.refreshToolValues()
            }
            .store(in: &cancellables)
            
        // Commit changes to the model (16ms throttle/debounce for 60fps)
        mergedPublishers
            .debounce(for: .milliseconds(16), scheduler: RunLoop.main) // ~60fps
            .sink { [weak self] _ in
                self?.commitPendingAdjustment()
            }
            .store(in: &cancellables)
    }

    /// Close a real pending user edit before a modal captures its source. Queued
    /// debounce callbacks become no-ops, not late commits over the mask session.
    func flushPendingAdjustments() {
        guard let pending = pendingAdjustmentEdit else { return }
        commitPendingAdjustment()
        guard pendingAdjustmentEdit === pending, let variant = pending.variant, pending.committed else { return }
        pendingAdjustmentEdit = nil
        isInteracting = false
        if persistNativeControls(on: variant, before: pending.before) {
            COUndoRedoManager.shared.pushState(for: variant, actionName: "Adjustment")
        }
    }

    private func commitPendingAdjustment() {
        guard !isUpdatingFromModel else { return }
        guard let pending = pendingAdjustmentEdit else { return }
        guard let variant = pending.variant, variant.isAlive, !variant.isReadOnly,
              variant === currentVariant, variant.activeLayer === pending.layer,
              pending.databaseGeneration == DataCoreManager.shared.databaseGeneration else {
            pendingAdjustmentEdit = nil; isInteracting = false; return
        }
        if !pending.committed {
            applyChangesToModel(to: variant)
            pending.committed = true
        }
    }
    
    /// Temporarily applies a style for live preview (hover).
    public func temporarilyApplyCOStyle(_ style: COStyle?) {
        guard let variant = currentVariant, let mc = variant.mcVariant else { return }
        flushPendingAdjustments()

        if let style {
            // A second hovered style must start from the same unmodified base,
            // rather than accumulating the first preview's adjustments.
            if let originalSettings {
                mc.properties = originalSettings
            } else {
                originalSettings = mc.properties
            }

            applyStyleAdjustments(style, to: mc)
            updateStyleControls(with: style.adjustments)
            previewingCOStyle = style
            variant.isPreviewing = true
        } else {
            restoreStylePreview(on: variant, mcVariant: mc)
        }

        variant.objectWillChange.send()
    }

    /// Compatibility entry point exposed by the original Styles tool.
    public func temporarilyApplyStyle(_ style: Style?) {
        temporarilyApplyCOStyle(style)
    }
    
    /// Feature: COStyles in Layers
    public func applyCOStyleToNewLayer(_ style: COStyle) {
        guard let variant = currentVariant else { return }
        print("[AdjustmentToolController] Applying COStyle \(style.name) to New Layer")

        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Apply Style to New Layer") {
            let newLayer = COLayerManager.shared.createLayer(
                for: variant,
                name: style.name,
                type: .adjustment
            )
            if newLayer.mcLayer == nil { newLayer.mcLayer = MCAdjLayer(dictionary: [:]) }
            for (key, adjustment) in style.adjustments where !RetouchKeys.isIndividualAdjustment(key) {
                newLayer.mcLayer?.setObject(adjustment.value, forKey: key)
            }
            variant.isModified = true
        }
    }
    
    /// Permanently applies a style to the current variant.
    public func applyCOStyle(_ style: COStyle) {
        guard let variant = currentVariant, !variant.isReadOnly, let mc = variant.mcVariant else { return }
        flushPendingAdjustments()

        // A click while hovering applies to the pre-hover state, not on top of
        // the temporary preview. This also closes the preview lifecycle.
        restoreStylePreview(on: variant, mcVariant: mc)

        // COHistoryStack stores complete post-operation snapshots. Seeding the
        // current state makes the first style application undoable as well.
        COUndoRedoManager.shared.pushState(for: variant, actionName: "Before Apply Style")

        // Capture One's non-stacking mode replaces existing adjustments with a
        // neutral baseline before adding the selected style.
        if !stackCOStyles {
            isUpdatingFromModel = true
            resetToNeutral()
            isUpdatingFromModel = false
            applyChangesToModel(to: variant, resettingTools: true)
        }

        // Preserve every parsed style key in the model, including adjustments
        // that do not yet have a dedicated UI control.
        applyStyleAdjustments(style, to: mc)
        updateStyleControls(with: style.adjustments)
        variant.isModified = true
        variant.objectWillChange.send()
        COUndoRedoManager.shared.pushState(for: variant, actionName: "Apply Style")
        print("[Adjustment] COStyle applied: \(style.name)")
    }

    /// Compatibility entry point exposed by the original Styles tool.
    public func applyStyle(_ style: Style) {
        applyCOStyle(style)
    }

    private func applyStyleAdjustments(_ style: COStyle, to mc: MCVariant) {
        for (key, adjustment) in style.adjustments where !RetouchKeys.isIndividualAdjustment(key) {
            mc.setObject(adjustment.value, forKey: key)
        }
    }

    private func updateStyleControls(with adjustments: [String: AnyCodable]) {
        isUpdatingFromModel = true
        for (key, adjustment) in adjustments {
            applyAdjustmentValue(adjustment.value, forKey: key)
        }
        isUpdatingFromModel = false
    }

    private func updateStyleControls(from mc: MCVariant) {
        let keys = ["ZEXPOSURE", "ZCONTRAST", "ZBRIGHTNESS", "ZSATURATION", "ZKELVIN", "ZTINT"]
        isUpdatingFromModel = true
        for key in keys {
            applyAdjustmentValue(mc.objectForKey(key) ?? getDefaultValue(for: key), forKey: key)
        }
        isUpdatingFromModel = false
    }

    private func restoreStylePreview(on variant: VariantBase, mcVariant mc: MCVariant) {
        if let originalSettings {
            mc.properties = originalSettings
            updateStyleControls(from: mc)
        }
        originalSettings = nil
        previewingCOStyle = nil
        variant.isPreviewing = false
    }
    
    public func resetToNeutral(includeComposition: Bool = true) {
        self.exposure = 0.0
        self.contrast = 0.0
        self.brightness = 0.0
        self.saturation = 0.0
        self.kelvin = 5000.0
        self.tint = 0.0
        
        self.highlights = 0.0
        self.shadows = 0.0
        self.whites = 0.0
        self.blacks = 0.0
        
        self.clarityAmount = 0.0
        self.structureAmount = 0.0
        
        self.sharpAmount = 100.0
        self.sharpRadius = 0.8
        self.sharpThreshold = 1.0
        
        self.nrLuminance = 50.0
        self.nrDetails = 50.0
        self.nrColor = 50.0
        
        self.vignettingAmount = 0.0
        self.dehazeAmount = 0.0
        
        if includeComposition {
            self.cropRect = .zero
            self.rotationAngle = 0.0
        }
        
        self.commitChanges(to: currentVariant)
    }
    
    private func applyAdjustmentValue(_ value: Any?, forKey key: String) {
        // Map dictionary keys to published properties
        switch key {
        case "ZEXPOSURE": exposure = numericFloat(value, default: 0.0)
        case "ZCONTRAST": contrast = numericFloat(value, default: 0.0)
        case "ZBRIGHTNESS": brightness = numericFloat(value, default: 0.0)
        case "ZSATURATION": saturation = numericFloat(value, default: 0.0)
        case "ZKELVIN": kelvin = numericFloat(value, default: 5000.0)
        case "ZTINT": tint = numericFloat(value, default: 0.0)
        default: break
        }
    }

    private func numericFloat(_ value: Any?, default defaultValue: Float) -> Float {
        switch value {
        case let value as Float: return value
        case let value as Double: return Float(value)
        case let value as NSNumber: return value.floatValue
        default: return defaultValue
        }
    }
    
    private func getDefaultValue(for key: String) -> Any {
        switch key {
        case "ZKELVIN": return 5000.0
        default: return 0.0
        }
    }
    
    /// Binds the controller to a specific variant.
    public func bind(to variant: VariantBase?) {
        self.currentVariant = variant
        refreshToolValues()
    }
    
    // MARK: - AI Masking Actions (AI-001)
    
    /// Triggers the AI Subject Masking for the currently active layer.
    public func runSubjectMasking() {
        guard let variant = currentVariant, 
              let activeLayer = variant.activeLayer,
              activeLayer.nativeMaskAsset == nil,
              let image = variant.image else { return }
        
        print("[AI] Requesting Subject Mask for layer: \(activeLayer.name)")
        
        let generation = DataCoreManager.shared.databaseGeneration
        SubjectMaskingEngine.shared.selectSubjectResult(for: image) { [weak self, weak variant, weak activeLayer] result in
            guard let self,
                  let variant,
                  variant.isAlive,
                  let result,
                  let targetLayer = activeLayer,
                  targetLayer.nativeMaskAsset == nil,
                  variant.layers.contains(where: { $0 === targetLayer }),
                  variant.image === image,
                  generation == DataCoreManager.shared.databaseGeneration else { return }

            COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Select Subject") {
                targetLayer.setMask(result.samples, width: result.width, height: result.height)
                targetLayer.objectWillChange.send()
                variant.isModified = true
            }
            self.notifyMaskUpdated()
            
            // 2. Trigger UI Refresh
            DispatchQueue.main.async {
                self.objectWillChange.send()
                self.refreshToolValues() // Re-develop with new mask
                print("[AI] Subject Mask applied to layer: \(targetLayer.name)")
            }
        }
    }
    
    public func notifyMaskUpdated() {
        maskOverlayVersion &+= 1
    }

    /// A modal mask preview changes viewer display, not image adjustments/history.
    /// Suppress observers synchronously, before their debounce queues a commit.
    func setTransientMaskDisplay(mode: Int, overlay: Bool? = nil) {
        let previous = isUpdatingFromModel
        isUpdatingFromModel = true
        defer { isUpdatingFromModel = previous }
        maskVisibilityMode = mode
        if let overlay { showMaskOverlay = overlay }
    }
    
    private func applyMaskVisibilityMode() {
        switch maskVisibilityMode {
        case 0:
            showMaskOverlay = false
        case 1, 3:
            showMaskOverlay = true
        default:
            break
        }
        notifyMaskUpdated()
    }
    
    // MARK: - RAW Engine Bridge (IMG-003)
    
    /// Converts the current UI adjustment state into a low-level IC_ProcessSettings object.
    /// This is the "Bridge" between the UI and the RAW rendering engine.
    public func toProcessSettings() -> IC_ProcessSettings {
        guard let currentVariant else { return IC_ProcessSettings() }
        var settings = VariantProcessSettingsBuilder.makeSettings(for: currentVariant, includeMaskPreviews: true)
        settings.isSoftProofingEnabled = isSoftProofingEnabled
        settings.proofingProfileID = proofingProfileID
        settings.showGamutWarning = showGamutWarning
        if isSoftProofingEnabled {
            settings.outputProfileID = proofingProfileID
        }
        return settings
    }

    func selectWhiteBalancePreset(_ mode: CameraWhiteBalancePreset.Mode) {
        guard let variant = currentVariant, !variant.isReadOnly, variant.mcVariant != nil else { return }
        flushPendingAdjustments()
        whiteBalancePick?.work.cancel()
        whiteBalancePick = nil
        guard let preset = VariantWhiteBalance.presets(for: variant).first(where: { $0.mode == mode }) else {
            if mode == .shot { COAdjustmentResetService.shared.reset(variant, mode: .tool("White Balance")) }
            return
        }
        guard VariantWhiteBalance.mode(for: variant) != mode else { return }
        applyWhiteBalanceGains(preset.gains, to: variant)
    }

    @MainActor
    func pickWhiteBalance(at point: CGPoint, in variant: VariantBase, sourceSize: CGSize) {
        let proxyURL = VariantWhiteBalance.cachedProxy(for: variant)
        requestRawWhiteBalance(for: variant, measure: { url in
            RawWhiteBalancePicker.gains(at: point, in: url, rawSize: sourceSize, proxyURL: proxyURL)
        }) { [weak self, weak variant] gains in
            guard let self, let variant, AppCommandCenter.shared.selectedCursorToolID == "Picker_WB" else { return }
            if let gains {
                self.applyWhiteBalanceGains(gains, to: variant)
            } else {
                AppCommandCenter.shared.notice = AppNotice(title: "White Balance",
                    message: "Unable to sample white balance from this RAW image.")
            }
        }
    }

    @MainActor
    func estimateAutomaticWhiteBalance(for variant: VariantBase, completion: @escaping (String?) -> Void) {
        let size = variant.image?.size ?? .zero
        let proxyURL = VariantWhiteBalance.cachedProxy(for: variant)
        requestRawWhiteBalance(for: variant, measure: { url in
            AutomaticRAWWhiteBalance.gains(in: url, rawSize: size, proxyURL: proxyURL)
        }, completion: completion)
    }

    @MainActor
    private func requestRawWhiteBalance(for variant: VariantBase,
                                        measure: @escaping @Sendable (URL) -> String?,
                                        completion: @escaping (String?) -> Void) {
        guard currentVariant === variant, variant.isAlive, !variant.isReadOnly,
              variant.mcVariant != nil else { return }
        flushPendingAdjustments()
        whiteBalancePick?.work.cancel()
        whiteBalancePick = nil
        guard let url = variant.image?.maskingImageURL else {
            completion(nil)
            return
        }
        let id = UUID()
        let generation = DataCoreManager.shared.databaseGeneration
        let baseline = KelvinTint(kelvin: kelvin, tint: tint)
        let work = DispatchWorkItem { [weak self, weak variant] in
            let gains = measure(url)
            DispatchQueue.main.async { [weak self, weak variant] in
                guard let self, self.whiteBalancePick?.id == id else { return }
                self.whiteBalancePick = nil
                guard let variant,
                      self.currentVariant === variant, variant.isAlive, !variant.isReadOnly,
                      variant.image?.maskingImageURL == url, DataCoreManager.shared.databaseGeneration == generation,
                      KelvinTint(kelvin: self.kelvin, tint: self.tint) == baseline else { return }
                completion(gains)
            }
        }
        whiteBalancePick = (id, work)
        whiteBalancePickQueue.async(execute: work)
    }

    func applyWhiteBalanceGains(_ gains: String, to variant: VariantBase, actionName: String = "White Balance") {
        guard let model = variant.mcVariant else { return }
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: actionName) {
            let wasModified = variant.isModified
            variant.isModified = true
            do {
                try LayerStackPersistence.saveScalarAdjustments([:], whiteBalance: gains, on: variant)
                model.setObject(gains, forKey: "ZWHITEBALANCE")
                model.setObject(nil, forKey: "ZKELVIN")
                model.setObject(nil, forKey: "ZTINT")
                refreshToolValues()
                NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
            } catch {
                variant.isModified = wasModified
                NotificationCenter.default.post(name: .COLayerPersistenceDidFail, object: variant,
                                                userInfo: ["message": error.localizedDescription])
            }
        }
    }
    
    public func refreshToolValues() {
        guard let variant = currentVariant, let mc = variant.mcVariant else {
            nativeControlBaseline = [:]
            whiteBalanceBaseline = nil
            return
        }
        
        self.isUpdatingFromModel = true
        
        // 1. Determine active source (Layer or Global)
        let source: Any?
        if let activeLayer = variant.activeLayer, activeLayer.type != .background {
            source = activeLayer.mcLayer
        } else {
            source = mc
        }
        func getFloat(_ key: String, _ defaultVal: Float) -> Float {
            let val = (source as? MCVariant)?.objectForKey(key) ?? (source as? MCAdjLayer)?.objectForKey(key)
            if let f = val as? Float { return f }
            if let d = val as? Double { return Float(d) }
            return defaultVal
        }
        
        func getDouble(_ key: String, _ defaultVal: Double) -> Double {
            let val = (source as? MCVariant)?.objectForKey(key) ?? (source as? MCAdjLayer)?.objectForKey(key)
            if let d = val as? Double { return d }
            if let f = val as? Float { return Double(f) }
            return defaultVal
        }

        let individual = selectedRetouchValues
        func getVariantDouble(_ keys: [String], _ defaultVal: Double) -> Double {
            if let key = keys.first, let value = individual[key] as? NSNumber { return value.doubleValue }
            for key in keys {
                if let value = mc.objectForKey(key) as? NSNumber { return value.doubleValue }
            }
            return defaultVal
        }

        func getVariantBool(_ keys: [String], _ defaultVal: Bool) -> Bool {
            if let key = keys.first, let value = individual[key] as? NSNumber { return value.boolValue }
            for key in keys {
                if let value = mc.objectForKey(key) as? NSNumber { return value.boolValue }
            }
            return defaultVal
        }

        func getLayerOrVariantDouble(_ key: String, _ defaultVal: Double) -> Double {
            variant.activeLayer?.type == .adjustment ? getDouble(key, defaultVal) : getVariantDouble([key], defaultVal)
        }

        // 2. Map properties back to published floats
        updateIfChanged(&exposure, getFloat("ZEXPOSURE", 0.0))
        updateIfChanged(&contrast, getFloat("ZCONTRAST", 0.0))
        updateIfChanged(&brightness, getFloat("ZBRIGHTNESS", 0.0))
        updateIfChanged(&saturation, getFloat("ZSATURATION", 0.0))
        
        updateIfChanged(&clarityAmount, getFloat("ZCLARITY_AMOUNT", 0.0))
        updateIfChanged(&structureAmount, getFloat("ZSTRUCTURE_AMOUNT", 0.0))
        updateIfChanged(&clarityMethod, Int(getFloat("ZCLARITY_METHOD", 0.0)))
        
        // Capture One stores the Color Balance tool on the variant rather than
        // redirecting it to whichever mask layer happens to be selected.
        let colorBalanceSettings = ColorBalanceStorage.settings(from: mc)
        updateIfChanged(&cbMaster, colorBalanceSettings.master)
        updateIfChanged(&cbShadow, colorBalanceSettings.shadow)
        updateIfChanged(&cbMidtone, colorBalanceSettings.midtone)
        updateIfChanged(&cbHighlight, colorBalanceSettings.highlight)
        
        let whiteBalance = VariantWhiteBalance.values(for: variant)
        updateIfChanged(&kelvin, whiteBalance.kelvin)
        updateIfChanged(&tint, whiteBalance.tint)
        whiteBalanceBaseline = whiteBalance
        
        updateIfChanged(&highlights, Float(getLayerOrVariantDouble("ZHIGHLIGHTS", 0)))
        updateIfChanged(&shadows, Float(getLayerOrVariantDouble("ZSHADOWS", 0)))
        updateIfChanged(&whites, Float(getLayerOrVariantDouble("ZWHITES", 0)))
        updateIfChanged(&blacks, Float(getLayerOrVariantDouble("ZBLACKS", 0)))
        
        updateIfChanged(&blackAndWhiteEnabled, getVariantBool(["ZBW_ENABLED", "ZBWENABLED"], false))
        updateIfChanged(&bwRed, getVariantDouble(["ZBW_RED", "ZBWRED"], 0.0))
        updateIfChanged(&bwYellow, getVariantDouble(["ZBW_YELLOW", "ZBWYELLOW"], 0.0))
        updateIfChanged(&bwGreen, getVariantDouble(["ZBW_GREEN", "ZBWGREEN"], 0.0))
        updateIfChanged(&bwCyan, getVariantDouble(["ZBW_CYAN", "ZBWCYAN"], 0.0))
        updateIfChanged(&bwBlue, getVariantDouble(["ZBW_BLUE", "ZBWBLUE"], 0.0))
        updateIfChanged(&bwMagenta, getVariantDouble(["ZBW_MAGENTA", "ZBWMAGENTA"], 0.0))
        updateIfChanged(&bwSplitToneHighlightHue, getVariantDouble(["ZBW_ST_HL_HUE"], 0))
        updateIfChanged(&bwSplitToneHighlightSaturation, getVariantDouble(["ZBW_ST_HL_SAT"], 0))
        updateIfChanged(&bwSplitToneShadowHue, getVariantDouble(["ZBW_ST_SH_HUE"], 0))
        updateIfChanged(&bwSplitToneShadowSaturation, getVariantDouble(["ZBW_ST_SH_SAT"], 0))
        
        // The measured Z-forms come first; the CamelCase and legacy keys
        // stay as fallbacks for documents written by earlier builds.
        let retouchKeys = CORetouchFaceDetectionManager.SettingsKeys.self
        updateIfChanged(&blemishAmount, getVariantDouble([retouchKeys.blemishRemovalAmount, "RetouchingBlemishRemovalAmount", "ZBLEMISH_AMOUNT"], 0))
        updateIfChanged(&includeNeckInBlemishRemoval, getVariantBool([retouchKeys.includeNeckInBlemishRemoval, "RetouchingIncludeNeckInBlemishRemoval"], false))
        updateIfChanged(&darkCirclesAmount, getVariantDouble([retouchKeys.darkCirclesReductionAmount, "RetouchingDarkCirclesReductionAmount", "ZRETOUCH_FACE_SMOOTHING"], 0))
        updateIfChanged(&faceSculptingContouring, getVariantDouble([retouchKeys.faceSculptingContouring, "RetouchingFaceSculptingContouring", "ZRETOUCH_FACE_UNIFORMITY"], 0))
        updateIfChanged(&evenSkinAmount, getVariantDouble([retouchKeys.skinEveningAmount, "RetouchingSkinEveningAmount", "ZEVEN_SKIN_AMOUNT"], 0))
        updateIfChanged(&evenSkinTexture, getVariantDouble([retouchKeys.skinEveningTexture, "RetouchingSkinEveningTexture", "ZEVEN_SKIN_TEXTURE"], 0))
        updateIfChanged(&includeNeckInSkinEvening, getVariantBool([retouchKeys.includeNeckInSkinEvening, "RetouchingIncludeNeckInSkinEvening"], false))
        updateIfChanged(&retouchTeethBrightness, getVariantDouble([retouchKeys.teethWhiteningBrightness, "RetouchingTeethWhiteningBrightness", "ZRETOUCH_TEETH_IMPACT"], 0))
        updateIfChanged(&retouchTeethDesaturation, getVariantDouble([retouchKeys.teethWhiteningDesaturation, "RetouchingTeethWhiteningDesaturation", "ZRETOUCH_TEETH_IMPACT"], 0))
        updateIfChanged(&retouchEyesBothIris, getVariantDouble([retouchKeys.eyeBrightBothIrisAmount, "RetouchingEyeBrightBothIrisAmount"], 0))
        updateIfChanged(&retouchEyesBothSclera, getVariantDouble([retouchKeys.eyeBrightBothScleraAmount, "RetouchingEyeBrightBothScleraAmount"], 0))
        updateIfChanged(&retouchEyesLeftIris, getVariantDouble([retouchKeys.eyeBrightLeftIrisAmount, "RetouchingEyeBrightLeftIrisAmount", "ZRETOUCH_EYES_L_IMPACT"], 0))
        updateIfChanged(&retouchEyesLeftSclera, getVariantDouble([retouchKeys.eyeBrightLeftScleraAmount, "RetouchingEyeBrightLeftScleraAmount", "ZRETOUCH_EYES_L_IMPACT"], 0))
        updateIfChanged(&retouchEyesRightIris, getVariantDouble([retouchKeys.eyeBrightRightIrisAmount, "RetouchingEyeBrightRightIrisAmount", "ZRETOUCH_EYES_R_IMPACT"], 0))
        updateIfChanged(&retouchEyesRightSclera, getVariantDouble([retouchKeys.eyeBrightRightScleraAmount, "RetouchingEyeBrightRightScleraAmount", "ZRETOUCH_EYES_R_IMPACT"], 0))
        updateIfChanged(&retouchingOpacity, getVariantDouble([retouchKeys.opacity, "RetouchingOpacity"], 100))
        
        updateIfChanged(&dehazeAmount, getLayerOrVariantDouble("ZDEHAZE_AMOUNT", 0))
        let loadedHue = getLayerOrVariantDouble("ZDEHAZE_SHADOW_HUE", 0)
        let oldHue = dehazeShadowToneHue
        updateIfChanged(&dehazeShadowToneHue, loadedHue)
        if oldHue != loadedHue {
            dehazeColor = Color(hue: loadedHue, saturation: 0.5, brightness: 0.5)
        }
        updateIfChanged(&vignettingAmount, getDouble("ZVIGNETTING_AMOUNT", 0.0))
        updateIfChanged(&vignettingMethod, Int(getDouble("ZVIGNETTING_METHOD", 0.0)))
        
        updateIfChanged(&matchLookImpact, Float(getDouble("ZMATCH_LOOK_IMPACT", 100.0)))
        updateIfChanged(&matchLookReferenceVariantID, mc.objectForKey("ZMATCH_LOOK_REF_ID") as? String)
        
        updateIfChanged(&moireAmount, getDouble("ZMOIRE_AMOUNT", 0.0))
        updateIfChanged(&moirePattern, getDouble("ZMOIRE_PATTERN", 0.0))
        
        let canvas = VariantCanvasGeometry(for: variant)
        updateIfChanged(&cropRect, canvas.cropRect)
        updateIfChanged(&rotationAngle, canvas.rotationAngle)
        
        // Lens Correction
        updateIfChanged(&lensDistortion, getDouble("ZLENS_DISTORTION", 0.0))
        updateIfChanged(&lensSharpnessFalloff, getDouble("ZLENS_SHARPNESS_FALLOFF", 0.0))
        updateIfChanged(&lensLightFalloff, getDouble("ZLENS_LIGHT_FALLOFF", 0.0))
        updateIfChanged(&lensShiftX, getFloat("ZLENS_SHIFT_X", 0.0))
        updateIfChanged(&lensShiftY, getFloat("ZLENS_SHIFT_Y", 0.0))
        updateIfChanged(&clipDistortedEdges, (mc.objectForKey("ZCLIP_DISTORTED_EDGES") as? Bool) ?? false)
        updateIfChanged(&chromaticAberration, (mc.objectForKey("ZCHROMATIC_ABERRATION") as? Bool) ?? false)
        updateIfChanged(&diffraction, (mc.objectForKey("ZDIFFRACTION") as? Bool) ?? false)
        updateIfChanged(&isLCCActive, (mc.objectForKey("ZLCC_ACTIVE") as? Bool) ?? false)
        updateIfChanged(&lccProfileUUID, mc.objectForKey("ZLCC_PROFILE_UUID") as? String)
        updateIfChanged(&lccLightFalloffEnabled, (mc.objectForKey("ZLCC_LIGHTFALLOFF_ENABLED") as? Bool) ?? true)
        updateIfChanged(&lccLightFalloffAmount, (mc.objectForKey("ZLCC_LIGHTFALLOFF_AMOUNT") as? Double) ?? 100.0)
        updateIfChanged(&lccDustRemovalEnabled, (mc.objectForKey("ZLCC_DUSTREMOVAL_ENABLED") as? Bool) ?? true)
        updateIfChanged(&lccUniformityEnabled, (mc.objectForKey("ZLCC_UNIFORMITY_ENABLED") as? Bool) ?? true)
        
        // Keystone
        updateIfChanged(&keystoneTiltX, getDouble("ZKEYSTONE_TILTX", 0.0))
        updateIfChanged(&keystoneTiltY, getDouble("ZKEYSTONE_TILTY", 0.0))
        updateIfChanged(&keystoneAmount, getDouble("ZKEYSTONE_AMOUNT", 100.0))
        updateIfChanged(&keystoneAspect, getDouble("ZKEYSTONE_ASPECT", 0.0))
        updateIfChanged(&keystoneSkew, getDouble("ZKEYSTONE_SKEW", 0.0))
        updateIfChanged(&keystoneFocalLength, getDouble("ZKEYSTONE_FOCALLENGTH", 35.0))
        
        // Noise Reduction
        updateIfChanged(&nrLuminance, getDouble("ZNR_LUMINANCE", 50.0))
        updateIfChanged(&nrDetails, getDouble("ZNR_DETAILS", 50.0))
        updateIfChanged(&nrColor, getDouble("ZNR_COLOR", 50.0))
        updateIfChanged(&nrSinglePixel, getDouble("ZNR_SINGLE_PIXEL", 0.0))
        
        // Sharpening
        updateIfChanged(&sharpAmount, getDouble("ZSHARP_AMOUNT", variant.activeLayer?.type == .adjustment ? 0 : 100))
        updateIfChanged(&sharpRadius, getDouble("ZSHARP_RADIUS", 0.8))
        updateIfChanged(&sharpThreshold, getDouble("ZSHARP_THRESHOLD", 1.0))
        updateIfChanged(&sharpHalo, getDouble("ZSHARP_HALO", 0.0))

        updateIfChanged(&iccProfile, (mc.objectForKey("ZICC_PROFILE") as? String) ?? "Generic RGB")
        updateIfChanged(&toneCurve, CaptureOneFilmCurveID.displayName((mc.objectForKey("ZTONE_CURVE") as? String) ?? "Auto"))
        updateIfChanged(&flipHorizontal, canvas.flipHorizontal)
        updateIfChanged(&flipVertical, canvas.flipVertical)
        updateIfChanged(&negativeFilmEnabled, (mc.objectForKey("ZNEGATIVE_FILM_ENABLED") as? Bool) ?? false)
        updateIfChanged(&negativeFilmType, Int(getDouble("ZNEGATIVE_FILM_TYPE", 0)))
        updateIfChanged(&filmGrainAmount, getDouble("ZFILM_GRAIN_AMOUNT", 0))
        updateIfChanged(&filmGrainDensity, getDouble("ZFILM_GRAIN_DENSITY", 50))
        updateIfChanged(&filmGrainGranularity, getDouble("ZFILM_GRAIN_GRANULARITY", 50))
        let storedFilmGrainType = Int32(getDouble("ZFILM_GRAIN_TYPE", 0))
        updateIfChanged(&filmGrainType, IC_FilmGrainType(rawValue: storedFilmGrainType) ?? .fine)
        
        // Levels (RGB)
        updateIfChanged(&levelsBlackPointRGB, getFloat("ZLEVELS_BLACK_RGB", 0.0))
        updateIfChanged(&levelsWhitePointRGB, getFloat("ZLEVELS_WHITE_RGB", 1.0))
        updateIfChanged(&levelsMidtoneRGB, getFloat("ZLEVELS_MIDTONE_RGB", 1.0))
        updateIfChanged(&levelsTargetBlackRGB, getFloat("ZLEVELS_TBLACK_RGB", 0.0))
        updateIfChanged(&levelsTargetWhiteRGB, getFloat("ZLEVELS_TWHITE_RGB", 1.0))
        
        // Levels (Red)
        updateIfChanged(&levelsBlackPointR, getFloat("ZLEVELS_BLACK_R", 0.0))
        updateIfChanged(&levelsWhitePointR, getFloat("ZLEVELS_WHITE_R", 1.0))
        updateIfChanged(&levelsMidtoneR, getFloat("ZLEVELS_MIDTONE_R", 1.0))
        updateIfChanged(&levelsTargetBlackR, getFloat("ZLEVELS_TBLACK_R", 0.0))
        updateIfChanged(&levelsTargetWhiteR, getFloat("ZLEVELS_TWHITE_R", 1.0))
        
        // Levels (Green)
        updateIfChanged(&levelsBlackPointG, getFloat("ZLEVELS_BLACK_G", 0.0))
        updateIfChanged(&levelsWhitePointG, getFloat("ZLEVELS_WHITE_G", 1.0))
        updateIfChanged(&levelsMidtoneG, getFloat("ZLEVELS_MIDTONE_G", 1.0))
        updateIfChanged(&levelsTargetBlackG, getFloat("ZLEVELS_TBLACK_G", 0.0))
        updateIfChanged(&levelsTargetWhiteG, getFloat("ZLEVELS_TWHITE_G", 1.0))
        
        // Levels (Blue)
        updateIfChanged(&levelsBlackPointB, getFloat("ZLEVELS_BLACK_B", 0.0))
        updateIfChanged(&levelsWhitePointB, getFloat("ZLEVELS_WHITE_B", 1.0))
        updateIfChanged(&levelsMidtoneB, getFloat("ZLEVELS_MIDTONE_B", 1.0))
        updateIfChanged(&levelsTargetBlackB, getFloat("ZLEVELS_TBLACK_B", 0.0))
        updateIfChanged(&levelsTargetWhiteB, getFloat("ZLEVELS_TWHITE_B", 1.0))
        
        updateIfChanged(&curvesPointsRGB, (mc.objectForKey("ZCURVE_POINTS_RGB") as? [CGPoint]) ?? [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)])
        updateIfChanged(&curvesPointsLuma, (mc.objectForKey("ZCURVE_POINTS_LUMA") as? [CGPoint]) ?? [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)])
        updateIfChanged(&curvesPointsRed, (mc.objectForKey("ZCURVE_POINTS_RED") as? [CGPoint]) ?? [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)])
        updateIfChanged(&curvesPointsGreen, (mc.objectForKey("ZCURVE_POINTS_GREEN") as? [CGPoint]) ?? [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)])
        updateIfChanged(&curvesPointsBlue, (mc.objectForKey("ZCURVE_POINTS_BLUE") as? [CGPoint]) ?? [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 1.0, y: 1.0)])
        updateIfChanged(&curvesSelectedChannel, (mc.objectForKey("ZCURVE_SELECTED_CHANNEL") as? Int) ?? 0)
        
        if let data = mc.objectForKey("ZSPOTS") as? Data,
           let decoded = try? JSONDecoder().decode([SpotItem].self, from: data) {
            self.spots = decoded
        } else {
            self.spots = []
        }
        
        self.aiCropTopMargin = getDouble("ZAI_CROP_TOP", 10.0)
        self.aiCropBottomMargin = getDouble("ZAI_CROP_BOTTOM", 10.0)
        self.aiCropLeftMargin = getDouble("ZAI_CROP_LEFT", 10.0)
        self.aiCropRightMargin = getDouble("ZAI_CROP_RIGHT", 10.0)
        self.aiCropShowGuides = (mc.objectForKey("ZAI_CROP_SHOW_GUIDES") as? Bool) ?? true
        self.aiCropReferencePoint = (mc.objectForKey("ZAI_CROP_REF_POINT") as? Int) ?? 0
        self.aiCropLockAspect = (mc.objectForKey("ZAI_CROP_LOCK_ASPECT") as? Bool) ?? true
        
        if let storedStackStyles = mc.objectForKey("ZSTACK_STYLES") as? Bool {
            self.stackCOStyles = storedStackStyles
        }
        self.styleOpacity = getDouble("ZSTYLE_OPACITY", 100.0)

        self.cropRatioIndex = (mc.objectForKey("ZCROP_RATIO") as? Int) ?? 0
        self.cropGridIndex = (mc.objectForKey("ZCROP_GRID") as? Int) ?? 0
        self.cropShowMask = (mc.objectForKey("ZCROP_SHOW_MASK") as? Bool) ?? true
        self.cropMaskOpacity = getDouble("ZCROP_MASK_OPACITY", 50.0)
        self.cropMaskBrightness = getDouble("ZCROP_MASK_BRIGHTNESS", 0.0)
        
        self.gridTypeIndex = (mc.objectForKey("ZGRID_TYPE") as? Int) ?? 0
        self.gridColorIndex = (mc.objectForKey("ZGRID_COLOR") as? Int) ?? 0
        
        if let data = mc.objectForKey("ZGUIDES") as? Data,
           let decoded = try? JSONDecoder().decode([GuideItem].self, from: data) {
            self.guides = decoded
        } else {
            self.guides = []
        }

        if let data = mc.objectForKey("ZCOLOR_CORRECTIONS") as? Data,
           let decoded = try? JSONDecoder().decode([IC_ColorCorrection].self, from: data) {
            self.colorCorrections = decoded
        } else {
            self.colorCorrections = []
        }
        
        self.basicColorHue = (mc.objectForKey("ZBASIC_COLOR_HUE") as? [Double]) ?? Array(repeating: 0.0, count: 8)
        self.basicColorSat = (mc.objectForKey("ZBASIC_COLOR_SAT") as? [Double]) ?? Array(repeating: 0.0, count: 8)
        self.basicColorLum = (mc.objectForKey("ZBASIC_COLOR_LUM") as? [Double]) ?? Array(repeating: 0.0, count: 8)
        
        updateIfChanged(&skinHueUniformity, getFloat("ZSKIN_HUE_UNI", 0.0))
        updateIfChanged(&skinSatUniformity, getFloat("ZSKIN_SAT_UNI", 0.0))
        updateIfChanged(&skinLumaUniformity, getFloat("ZSKIN_LUMA_UNI", 0.0))
        updateIfChanged(&skinHueAmount, getFloat("ZSKIN_HUE_AMT", 0.0))
        updateIfChanged(&skinSatAmount, getFloat("ZSKIN_SAT_AMT", 0.0))
        updateIfChanged(&skinLumaAmount, getFloat("ZSKIN_LUMA_AMT", 0.0))
        
        self.rating = (mc.objectForKey("ZRATING") as? Int) ?? 0
        self.colorTag = VariantBase.ColorTag(rawValue: (mc.objectForKey("ZCOLOR_TAG") as? Int) ?? 0) ?? .none
        
        // Masking Preferences (GAP-404)
        self.showMaskOverlay = (mc.objectForKey("ZSHOW_MASK_OVERLAY") as? Bool) ?? false
        self.maskVisibilityMode = (mc.objectForKey("ZMASK_VISIBILITY_MODE") as? Int) ?? 2
        self.maskColorIndex = (mc.objectForKey("ZMASK_COLOR_INDEX") as? Int) ?? 0
        self.maskRefineEdge = getDouble("ZMASK_REFINE_EDGE", 0.0)
        self.maskFeather = getDouble("ZMASK_FEATHER", 0.0)
        
        retouchBaseline = retouchingValues
        nativeControlBaseline = nativeGlobalToolValues().merging(nativeLocalToolValues()) { _, local in local }
        self.isUpdatingFromModel = false
    }

    private func nativeGlobalToolValues() -> [String: Double] {
        var values: [String: Double] = [
            "BwEnabled": blackAndWhiteEnabled ? 1 : 0, "BwRed": bwRed, "BwYellow": bwYellow,
            "BwGreen": bwGreen, "BwCyan": bwCyan, "BwBlue": bwBlue, "BwMagenta": bwMagenta,
            "BwLightHue": bwSplitToneHighlightHue, "BwLightSaturation": bwSplitToneHighlightSaturation,
            "BwDarkHue": bwSplitToneShadowHue, "BwDarkSaturation": bwSplitToneShadowSaturation
        ]
        if currentVariant?.activeLayer?.type == .background || currentVariant?.activeLayer == nil {
            values.merge(layerToolValues()) { _, current in current }
            values.merge([
                "CnrAmount": nrColor, "CleanLongExposureAmount": nrSinglePixel,
                "FilmGrainAmount": filmGrainAmount, "FilmGrainDensity": filmGrainDensity,
                "FilmGrainGranularity": filmGrainGranularity, "FilmGrainType": Double(filmGrainType.rawValue)
            ]) { _, current in current }
        } else if currentVariant?.activeLayer?.type != .adjustment {
            values.merge(hdrAndDehazeToolValues()) { _, current in current }
        }
        return values
    }

    private func nativeLocalToolValues() -> [String: Double] {
        currentVariant?.activeLayer?.type == .adjustment ? layerToolValues() : [:]
    }

    private func layerToolValues() -> [String: Double] {
        hdrAndDehazeToolValues().merging([
            "Exposure": Double(exposure), "Contrast": Double(contrast),
            "Brightness": Double(brightness), "Saturation": Double(saturation),
            "Clarity": Double(clarityAmount), "ClarityStructure": Double(structureAmount),
            "ClarityMethod": Double(clarityMethod),
            "NrAmount": nrLuminance, "NoiseDetailsAmount": nrDetails,
            "UsmAmount": sharpAmount, "UsmRadius": sharpRadius,
            "UsmThreshold": sharpThreshold, "UsmHaloControl": sharpHalo
        ]) { _, current in current }
    }

    private func hdrAndDehazeToolValues() -> [String: Double] {
        [
            "HighlightRecoveryEx": Double(highlights), "ShadowRecovery": Double(shadows),
            "WhiteRecovery": Double(whites), "BlackRecovery": Double(blacks),
            "DehazeAmount": dehazeAmount
        ]
    }

    private func persistNativeControls(on variant: VariantBase, before: COVariantHistorySnapshot) -> Bool {
        let globalControls = nativeGlobalToolValues()
        let localControls = nativeLocalToolValues()
        func changes(in controls: [String: Double]) -> [String: Double] {
            controls.filter { key, value in
                nativeControlBaseline[key].map { $0 != value } ?? false
            }
        }
        let whiteBalance = KelvinTint(kelvin: kelvin, tint: tint)
        let gains = whiteBalanceBaseline == whiteBalance ? nil :
            VariantWhiteBalance.editedGains(for: variant, kelvin: kelvin, tint: tint)
        let previousProfile = (before.properties["ZICC_PROFILE"] ?? before.properties["ZICCPROFILE"]) as? String ?? "Generic RGB"
        let previousCurve = (before.properties["ZTONE_CURVE"] ?? before.properties["ZFILMCURVE"]) as? String ?? "Auto"
        let profileEdit = iccProfile == previousProfile ? nil : iccProfile
        let curveEdit = toneCurve == CaptureOneFilmCurveID.displayName(previousCurve) ? nil :
            variant.mcVariant?.objectForKey("ZTONE_CURVE") as? String
        do {
            try LayerStackPersistence.saveScalarAdjustments(changes(in: globalControls), localValues: changes(in: localControls),
                                                            whiteBalance: gains, inputProfile: profileEdit,
                                                            filmCurve: curveEdit, on: variant)
            if let gains {
                variant.mcVariant?.setObject(gains, forKey: "ZWHITEBALANCE")
                variant.mcVariant?.setObject(nil, forKey: "ZKELVIN")
                variant.mcVariant?.setObject(nil, forKey: "ZTINT")
                let saved = VariantWhiteBalance.values(for: variant)
                isUpdatingFromModel = true
                updateIfChanged(&kelvin, saved.kelvin)
                updateIfChanged(&tint, saved.tint)
                isUpdatingFromModel = false
            }
            whiteBalanceBaseline = KelvinTint(kelvin: kelvin, tint: tint)
            nativeControlBaseline = globalControls.merging(localControls) { _, local in local }
            return true
        } catch {
            before.apply(to: variant)
            refreshToolValues()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
            NotificationCenter.default.post(name: .COLayerPersistenceDidFail, object: variant,
                                            userInfo: ["message": error.localizedDescription])
            return false
        }
    }

    /// Commits explicit edits and publishes their render update.
    public func commitChanges(to variant: VariantBase?) {
        guard let variant, !isUpdatingFromModel else { return }
        if pendingAdjustmentEdit?.variant === variant {
            flushPendingAdjustments()
        } else {
            let before = COVariantHistorySnapshot(variant: variant)
            applyChangesToModel(to: variant)
            if variant === currentVariant { _ = persistNativeControls(on: variant, before: before) }
        }
    }

    private func applyChangesToModel(to variant: VariantBase?, resettingTools: Bool = false) {
        guard let variant = variant, let mc = variant.mcVariant, !isUpdatingFromModel else { return }
        
        self.isUpdatingFromModel = true
        defer { self.isUpdatingFromModel = false }
        
        let colorBalanceSettings = ColorBalanceStorage.normalizedSettings(
            ColorBalanceSettings(
                master: cbMaster,
                shadow: cbShadow,
                midtone: cbMidtone,
                highlight: cbHighlight
            )
        )
        updateIfChanged(&cbMaster, colorBalanceSettings.master)
        
        // 1. Update active layer/global properties
        if let activeLayer = variant.activeLayer, activeLayer.type != .background {
            if activeLayer.mcLayer == nil { activeLayer.mcLayer = MCAdjLayer(dictionary: [:]) }
            activeLayer.mcLayer?.setObject(exposure, forKey: "ZEXPOSURE")
            activeLayer.mcLayer?.setObject(contrast, forKey: "ZCONTRAST")
            activeLayer.mcLayer?.setObject(brightness, forKey: "ZBRIGHTNESS")
            activeLayer.mcLayer?.setObject(saturation, forKey: "ZSATURATION")
            activeLayer.mcLayer?.setObject(clarityAmount, forKey: "ZCLARITY_AMOUNT")
            activeLayer.mcLayer?.setObject(structureAmount, forKey: "ZSTRUCTURE_AMOUNT")
            activeLayer.mcLayer?.setObject(clarityMethod, forKey: "ZCLARITY_METHOD")
            if activeLayer.type == .adjustment {
                activeLayer.mcLayer?.setObject(highlights, forKey: "ZHIGHLIGHTS")
                activeLayer.mcLayer?.setObject(shadows, forKey: "ZSHADOWS")
                activeLayer.mcLayer?.setObject(whites, forKey: "ZWHITES")
                activeLayer.mcLayer?.setObject(blacks, forKey: "ZBLACKS")
                activeLayer.mcLayer?.setObject(dehazeAmount, forKey: "ZDEHAZE_AMOUNT")
                activeLayer.mcLayer?.setObject(dehazeShadowToneHue, forKey: "ZDEHAZE_SHADOW_HUE")
            }
            
            // Per-layer Lens Correction (if supported by Engine)
            activeLayer.mcLayer?.setObject(lensDistortion, forKey: "ZLENS_DISTORTION")
            activeLayer.mcLayer?.setObject(lensSharpnessFalloff, forKey: "ZLENS_SHARPNESS_FALLOFF")
            activeLayer.mcLayer?.setObject(lensLightFalloff, forKey: "ZLENS_LIGHT_FALLOFF")
            
            // Per-layer NR/Sharpening
            activeLayer.mcLayer?.setObject(nrLuminance, forKey: "ZNR_LUMINANCE")
            activeLayer.mcLayer?.setObject(nrDetails, forKey: "ZNR_DETAILS")
            activeLayer.mcLayer?.setObject(nrColor, forKey: "ZNR_COLOR")
            activeLayer.mcLayer?.setObject(sharpAmount, forKey: "ZSHARP_AMOUNT")
            activeLayer.mcLayer?.setObject(sharpRadius, forKey: "ZSHARP_RADIUS")
            activeLayer.mcLayer?.setObject(sharpThreshold, forKey: "ZSHARP_THRESHOLD")
            activeLayer.mcLayer?.setObject(sharpHalo, forKey: "ZSHARP_HALO")
            
            
        } else {
            mc.setObject(exposure, forKey: "ZEXPOSURE")
            mc.setObject(contrast, forKey: "ZCONTRAST")
            mc.setObject(brightness, forKey: "ZBRIGHTNESS")
            mc.setObject(saturation, forKey: "ZSATURATION")
            mc.setObject(clarityAmount, forKey: "ZCLARITY_AMOUNT")
            mc.setObject(structureAmount, forKey: "ZSTRUCTURE_AMOUNT")
            mc.setObject(clarityMethod, forKey: "ZCLARITY_METHOD")
            
            mc.setObject(lensDistortion, forKey: "ZLENS_DISTORTION")
            mc.setObject(lensSharpnessFalloff, forKey: "ZLENS_SHARPNESS_FALLOFF")
            mc.setObject(lensLightFalloff, forKey: "ZLENS_LIGHT_FALLOFF")
            
            mc.setObject(nrLuminance, forKey: "ZNR_LUMINANCE")
            mc.setObject(nrDetails, forKey: "ZNR_DETAILS")
            mc.setObject(nrColor, forKey: "ZNR_COLOR")
            mc.setObject(nrSinglePixel, forKey: "ZNR_SINGLE_PIXEL")
            
            mc.setObject(sharpAmount, forKey: "ZSHARP_AMOUNT")
            mc.setObject(sharpRadius, forKey: "ZSHARP_RADIUS")
            mc.setObject(sharpThreshold, forKey: "ZSHARP_THRESHOLD")
            mc.setObject(sharpHalo, forKey: "ZSHARP_HALO")
            
        }

        // The original MOVariant owns retouching amounts; generated feature masks
        // live in its retouching layer and are independent of the selected layer.
        commitRetouchChanges(on: variant, model: mc)

        // Color Balance is variant-global even while a local adjustment layer is active.
        ColorBalanceStorage.apply(colorBalanceSettings, to: mc)
        
        // 2. Global updates
        let whiteBalance = VariantWhiteBalance.values(for: variant)
        if resettingTools || kelvin != whiteBalance.kelvin || tint != whiteBalance.tint {
            mc.setObject(kelvin, forKey: "ZKELVIN")
            mc.setObject(tint, forKey: "ZTINT")
        }
        if variant.activeLayer?.type != .adjustment {
            mc.setObject(highlights, forKey: "ZHIGHLIGHTS")
            mc.setObject(shadows, forKey: "ZSHADOWS")
            mc.setObject(whites, forKey: "ZWHITES")
            mc.setObject(blacks, forKey: "ZBLACKS")
            mc.setObject(dehazeAmount, forKey: "ZDEHAZE_AMOUNT")
            mc.setObject(dehazeShadowToneHue, forKey: "ZDEHAZE_SHADOW_HUE")
        }
        
        mc.setObject(blackAndWhiteEnabled, forKey: "ZBW_ENABLED")
        mc.setObject(bwRed, forKey: "ZBW_RED")
        mc.setObject(bwYellow, forKey: "ZBW_YELLOW")
        mc.setObject(bwGreen, forKey: "ZBW_GREEN")
        mc.setObject(bwCyan, forKey: "ZBW_CYAN")
        mc.setObject(bwBlue, forKey: "ZBW_BLUE")
        mc.setObject(bwMagenta, forKey: "ZBW_MAGENTA")
        mc.setObject(bwSplitToneHighlightHue, forKey: "ZBW_ST_HL_HUE")
        mc.setObject(bwSplitToneHighlightSaturation, forKey: "ZBW_ST_HL_SAT")
        mc.setObject(bwSplitToneShadowHue, forKey: "ZBW_ST_SH_HUE")
        mc.setObject(bwSplitToneShadowSaturation, forKey: "ZBW_ST_SH_SAT")
        
        mc.setObject(vignettingAmount, forKey: "ZVIGNETTING_AMOUNT")
        mc.setObject(vignettingMethod, forKey: "ZVIGNETTING_METHOD")
        
        mc.setObject(Double(matchLookImpact), forKey: "ZMATCH_LOOK_IMPACT")
        if let refID = matchLookReferenceVariantID {
            mc.setObject(refID, forKey: "ZMATCH_LOOK_REF_ID")
        }
        
        mc.setObject(moireAmount, forKey: "ZMOIRE_AMOUNT")
        mc.setObject(moirePattern, forKey: "ZMOIRE_PATTERN")
        
        let previousCanvas = VariantCanvasGeometry(for: variant)
        // Unrelated slider commits must not shadow the saved native fields
        // with a redundant UI override. TODO(original geometry saving): write
        // edited controls back to the native adjustment/combined rows.
        let changedCrop = cropRect != previousCanvas.cropRect
        let changedOrientation = rotationAngle != previousCanvas.rotationAngle
            || flipHorizontal != previousCanvas.flipHorizontal || flipVertical != previousCanvas.flipVertical
        if changedCrop { mc.setObject(cropRect, forKey: "ZCROP_RECT") }
        if rotationAngle != previousCanvas.rotationAngle { mc.setObject(rotationAngle, forKey: "ZROTATION_ANGLE") }
        
        mc.setObject(lensShiftX, forKey: "ZLENS_SHIFT_X")
        mc.setObject(lensShiftY, forKey: "ZLENS_SHIFT_Y")
        mc.setObject(clipDistortedEdges, forKey: "ZCLIP_DISTORTED_EDGES")
        mc.setObject(chromaticAberration, forKey: "ZCHROMATIC_ABERRATION")
        mc.setObject(diffraction, forKey: "ZDIFFRACTION")
        mc.setObject(isLCCActive, forKey: "ZLCC_ACTIVE")
        mc.setObject(lccProfileUUID, forKey: "ZLCC_PROFILE_UUID")
        mc.setObject(lccLightFalloffEnabled, forKey: "ZLCC_LIGHTFALLOFF_ENABLED")
        mc.setObject(lccLightFalloffAmount, forKey: "ZLCC_LIGHTFALLOFF_AMOUNT")
        mc.setObject(lccDustRemovalEnabled, forKey: "ZLCC_DUSTREMOVAL_ENABLED")
        mc.setObject(lccUniformityEnabled, forKey: "ZLCC_UNIFORMITY_ENABLED")

        let currentProfile = (mc.objectForKey("ZICC_PROFILE") as? String) ?? "Generic RGB"
        if iccProfile != currentProfile { mc.setObject(iccProfile, forKey: "ZICC_PROFILE") }
        let currentCurve = (mc.objectForKey("ZTONE_CURVE") as? String) ?? "Auto"
        if toneCurve != CaptureOneFilmCurveID.displayName(currentCurve) {
            mc.setObject(CaptureOneFilmCurveID.resourceName(toneCurve, matching: currentCurve), forKey: "ZTONE_CURVE")
        }
        if flipHorizontal != previousCanvas.flipHorizontal { mc.setObject(flipHorizontal, forKey: "ZFLIP_HORIZONTAL") }
        if flipVertical != previousCanvas.flipVertical { mc.setObject(flipVertical, forKey: "ZFLIP_VERTICAL") }
        if changedOrientation && !changedCrop {
            // An inherited raw center projects to a different canvas position.
            // Refresh the control without turning its stale value into an edit.
            updateIfChanged(&cropRect, VariantCanvasGeometry(for: variant).cropRect)
        }
        mc.setObject(negativeFilmEnabled, forKey: "ZNEGATIVE_FILM_ENABLED")
        mc.setObject(negativeFilmType, forKey: "ZNEGATIVE_FILM_TYPE")
        mc.setObject(filmGrainAmount, forKey: "ZFILM_GRAIN_AMOUNT")
        mc.setObject(filmGrainDensity, forKey: "ZFILM_GRAIN_DENSITY")
        mc.setObject(filmGrainGranularity, forKey: "ZFILM_GRAIN_GRANULARITY")
        mc.setObject(filmGrainType.rawValue, forKey: "ZFILM_GRAIN_TYPE")
        
        mc.setObject(keystoneTiltX, forKey: "ZKEYSTONE_TILTX")
        mc.setObject(keystoneTiltY, forKey: "ZKEYSTONE_TILTY")
        mc.setObject(keystoneAmount, forKey: "ZKEYSTONE_AMOUNT")
        mc.setObject(keystoneAspect, forKey: "ZKEYSTONE_ASPECT")
        mc.setObject(keystoneSkew, forKey: "ZKEYSTONE_SKEW")
        mc.setObject(keystoneFocalLength, forKey: "ZKEYSTONE_FOCALLENGTH")
        
        // Levels RGB
        mc.setObject(levelsBlackPointRGB, forKey: "ZLEVELS_BLACK_RGB")
        mc.setObject(levelsWhitePointRGB, forKey: "ZLEVELS_WHITE_RGB")
        mc.setObject(levelsMidtoneRGB, forKey: "ZLEVELS_MIDTONE_RGB")
        mc.setObject(levelsTargetBlackRGB, forKey: "ZLEVELS_TBLACK_RGB")
        mc.setObject(levelsTargetWhiteRGB, forKey: "ZLEVELS_TWHITE_RGB")
        
        // Levels Red
        mc.setObject(levelsBlackPointR, forKey: "ZLEVELS_BLACK_R")
        mc.setObject(levelsWhitePointR, forKey: "ZLEVELS_WHITE_R")
        mc.setObject(levelsMidtoneR, forKey: "ZLEVELS_MIDTONE_R")
        mc.setObject(levelsTargetBlackR, forKey: "ZLEVELS_TBLACK_R")
        mc.setObject(levelsTargetWhiteR, forKey: "ZLEVELS_TWHITE_R")
        
        // Levels Green
        mc.setObject(levelsBlackPointG, forKey: "ZLEVELS_BLACK_G")
        mc.setObject(levelsWhitePointG, forKey: "ZLEVELS_WHITE_G")
        mc.setObject(levelsMidtoneG, forKey: "ZLEVELS_MIDTONE_G")
        mc.setObject(levelsTargetBlackG, forKey: "ZLEVELS_TBLACK_G")
        mc.setObject(levelsTargetWhiteG, forKey: "ZLEVELS_TWHITE_G")
        
        // Levels Blue
        mc.setObject(levelsBlackPointB, forKey: "ZLEVELS_BLACK_B")
        mc.setObject(levelsWhitePointB, forKey: "ZLEVELS_WHITE_B")
        mc.setObject(levelsMidtoneB, forKey: "ZLEVELS_MIDTONE_B")
        mc.setObject(levelsTargetBlackB, forKey: "ZLEVELS_TBLACK_B")
        mc.setObject(levelsTargetWhiteB, forKey: "ZLEVELS_TWHITE_B")
        
        mc.setObject(curvesPointsRGB, forKey: "ZCURVE_POINTS_RGB")
        mc.setObject(curvesPointsLuma, forKey: "ZCURVE_POINTS_LUMA")
        mc.setObject(curvesPointsRed, forKey: "ZCURVE_POINTS_RED")
        mc.setObject(curvesPointsGreen, forKey: "ZCURVE_POINTS_GREEN")
        mc.setObject(curvesPointsBlue, forKey: "ZCURVE_POINTS_BLUE")
        mc.setObject(curvesSelectedChannel, forKey: "ZCURVE_SELECTED_CHANNEL")
        
        mc.setObject(aiCropTopMargin, forKey: "ZAI_CROP_TOP")
        mc.setObject(aiCropBottomMargin, forKey: "ZAI_CROP_BOTTOM")
        mc.setObject(aiCropLeftMargin, forKey: "ZAI_CROP_LEFT")
        mc.setObject(aiCropRightMargin, forKey: "ZAI_CROP_RIGHT")
        mc.setObject(aiCropShowGuides, forKey: "ZAI_CROP_SHOW_GUIDES")
        mc.setObject(aiCropReferencePoint, forKey: "ZAI_CROP_REF_POINT")
        mc.setObject(aiCropLockAspect, forKey: "ZAI_CROP_LOCK_ASPECT")

        mc.setObject(stackCOStyles, forKey: "ZSTACK_STYLES")
        mc.setObject(styleOpacity, forKey: "ZSTYLE_OPACITY")

        if let encodedSpots = try? JSONEncoder().encode(spots) {
            mc.setObject(encodedSpots, forKey: "ZSPOTS")
        }
        
        mc.setObject(cropRatioIndex, forKey: "ZCROP_RATIO")
        mc.setObject(cropGridIndex, forKey: "ZCROP_GRID")
        mc.setObject(cropShowMask, forKey: "ZCROP_SHOW_MASK")
        mc.setObject(cropMaskOpacity, forKey: "ZCROP_MASK_OPACITY")
        mc.setObject(cropMaskBrightness, forKey: "ZCROP_MASK_BRIGHTNESS")
        mc.setObject(gridTypeIndex, forKey: "ZGRID_TYPE")
        mc.setObject(gridColorIndex, forKey: "ZGRID_COLOR")
        if let encodedGuides = try? JSONEncoder().encode(guides) {
            mc.setObject(encodedGuides, forKey: "ZGUIDES")
        }
        
        mc.setObject(showMaskOverlay, forKey: "ZSHOW_MASK_OVERLAY")
        mc.setObject(maskVisibilityMode, forKey: "ZMASK_VISIBILITY_MODE")
        mc.setObject(maskColorIndex, forKey: "ZMASK_COLOR_INDEX")
        mc.setObject(maskRefineEdge, forKey: "ZMASK_REFINE_EDGE")
        mc.setObject(maskFeather, forKey: "ZMASK_FEATHER")

        
        if let encoded = try? JSONEncoder().encode(colorCorrections) {
            mc.setObject(encoded, forKey: "ZCOLOR_CORRECTIONS")
        }
        
        mc.setObject(basicColorHue, forKey: "ZBASIC_COLOR_HUE")
        mc.setObject(basicColorSat, forKey: "ZBASIC_COLOR_SAT")
        mc.setObject(basicColorLum, forKey: "ZBASIC_COLOR_LUM")
        
        mc.setObject(skinHueUniformity, forKey: "ZSKIN_HUE_UNI")
        mc.setObject(skinSatUniformity, forKey: "ZSKIN_SAT_UNI")
        mc.setObject(skinLumaUniformity, forKey: "ZSKIN_LUMA_UNI")
        mc.setObject(skinHueAmount, forKey: "ZSKIN_HUE_AMT")
        mc.setObject(skinSatAmount, forKey: "ZSKIN_SAT_AMT")
        mc.setObject(skinLumaAmount, forKey: "ZSKIN_LUMA_AMT")
        
        mc.setObject(rating, forKey: "ZRATING")
        mc.setObject(colorTag.rawValue, forKey: "ZCOLOR_TAG")
        
        let settings = toProcessSettings()
        if let image = variant.image {
            print("[Adjustment] Invalidating render for \(variant.variantUUID) at \(image.path) with exposure: \(settings.exposure)")
        }

        NotificationCenter.default.post(
            name: .COVariantProcessSettingsDidChange,
            object: variant
        )

        print("[Adjustment] Committing changes for \(variant.variantUUID)")
        
        variant.isModified = true
    }
    
    // MARK: - Smart Adjustments (AI-002)
    
    public func setSmartReference() {
        guard let variant = currentVariant else { return }
        print("[Smart] Setting reference for \(variant.variantUUID)")
        COSmartAdjustmentManager.shared.setAsReference(variant)
        self.smartReference = COSmartAdjustmentManager.shared.reference
        self.smartReferenceVariantID = COSmartAdjustmentManager.shared.referenceVariantID
    }
    
    public func applySmartAdjustments(to variants: [VariantBase]) {
        let settings = COSmartAdjustmentManager.Settings(
            exposureEnabled: smartExposureEnabled,
            whiteBalanceEnabled: smartWhiteBalanceEnabled
        )
        COSmartAdjustmentManager.shared.applyToVariants(variants, settings: settings)
        refreshToolValues()
    }
    
    // MARK: - AI Crop (Consistency)
    
    public func setAICropReference() {
        AICropSettingsController.shared.setReference(from: currentVariant)
    }
    
    public func applyAICrop() {
        // Apply to current variant (or selection in real app)
        if let variant = currentVariant {
            AICropSettingsController.shared.applyToVariants([variant])
        }
    }
    
    // MARK: - AI Masking (GAP-401)
    
    // Compatibility entry point for the old single-layer action. The dialog
    // exposes explicit Add/Intersect/Subtract and native component editing.
    public func computeLumaRange(
        start: Double,
        end: Double,
        falloffStart: Double,
        falloffEnd: Double,
        radius: Double = 0,
        sensitivity: Double = 50
    ) {
        guard let layer = currentVariant?.activeLayer, layer.type == .adjustment, layer.nativeMaskAsset == nil else { return }
        directLumaOperation?.cancel()
        let operation = COLumaRangeViewController(adjustmentController: self,
            operation: .add(layer.hasUnboundEmptyMask ? .add : .intersect))
        directLumaOperation = operation
        operation.completion = { [weak self, weak operation] _ in
            if self?.directLumaOperation === operation { self?.directLumaOperation = nil }
        }
        operation.begin()
        operation.rangeMin = start; operation.rangeMax = end
        operation.falloffMin = falloffStart; operation.falloffMax = falloffEnd
        operation.radius = radius; operation.sensitivity = sensitivity
        operation.apply()
    }
    
    public func applyMagicBrush(at point: CGPoint, tolerance: Double) {
        guard let variant = currentVariant else { return }
        print("[AdjustmentToolController] Requesting Magic Brush at \(point) with tolerance \(tolerance) for \(variant.variantUUID)")
        // TODO: The original routes scripting/programmatic requests through the same
        // sampled-pixel interaction context as COMagicBrushController. This method has
        // no image/canvas context yet, so pointer interaction remains the faithful path.
    }

    public func autoKeystone() {
        guard let variant = currentVariant, let image = variant.image else { return }
        print("[AdjustmentToolController] Running Auto-Keystone for \(variant.variantUUID)")
        let url = URL(fileURLWithPath: image.path)
        guard let source = NSImage(contentsOf: url) else { return }
        var proposedRect = CGRect(origin: .zero, size: source.size)
        guard let cgImage = source.cgImage(
            forProposedRect: &proposedRect,
            context: nil,
            hints: nil
        ) else { return }
        let lines = KeystoneEngine.detectGuidelines(in: cgImage)
        guard !lines.vertical.isEmpty || !lines.horizontal.isEmpty else { return }
        var settings = toProcessSettings()
        KeystoneEngine.calculateTransform(from: lines, settings: &settings)

        withAnimation {
            self.keystoneTiltX = Double(settings.geometry.keystoneTiltX)
            self.keystoneTiltY = Double(settings.geometry.keystoneTiltY)
            self.keystoneAmount = Double(settings.geometry.keystoneAmount)
        }
    }

    public func applyKeystone() {
        guard let variant = currentVariant else { return }
        print("[AdjustmentToolController] Applying manual keystone correction.")
        // Finalize warp based on current guidelines/points
        self.commitChanges(to: variant)
    }

    public func createLCCProfile() {
        guard let variant = currentVariant else { return }
        print("[AdjustmentToolController] Creating LCC Profile for \(variant.variantUUID)")
        
        // Simulate engine analysis
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.lccProfileUUID = UUID().uuidString
            self.isLCCActive = true
            self.commitChanges(to: variant)
            print("[AdjustmentToolController] LCC Profile Created and Applied.")
        }
    }

    // MARK: - Retouching (ENG-005)

    /// The measured retouch settings keys (see
    /// CORetouchFaceDetectionManager.SettingsKeys): native Capture One
    /// writes the amount flags onto the variant's Z-settings, so the
    /// sliders commit the uppercase Z-forms.
    private var retouchingValues: [String: Any] {
        let keys = CORetouchFaceDetectionManager.SettingsKeys.self
        return [
            keys.opacity: retouchingOpacity,
            keys.blemishRemovalAmount: blemishAmount,
            keys.includeNeckInBlemishRemoval: includeNeckInBlemishRemoval,
            keys.darkCirclesReductionAmount: darkCirclesAmount,
            keys.faceSculptingContouring: faceSculptingContouring,
            keys.skinEveningAmount: evenSkinAmount,
            keys.skinEveningTexture: evenSkinTexture,
            keys.includeNeckInSkinEvening: includeNeckInSkinEvening,
            keys.teethWhiteningBrightness: retouchTeethBrightness,
            keys.teethWhiteningDesaturation: retouchTeethDesaturation,
            keys.eyeBrightBothIrisAmount: retouchEyesBothIris,
            keys.eyeBrightBothScleraAmount: retouchEyesBothSclera,
            keys.eyeBrightLeftIrisAmount: retouchEyesLeftIris,
            keys.eyeBrightLeftScleraAmount: retouchEyesLeftSclera,
            keys.eyeBrightRightIrisAmount: retouchEyesRightIris,
            keys.eyeBrightRightScleraAmount: retouchEyesRightSclera
        ]
    }

    private typealias RetouchKeys = CORetouchFaceDetectionManager.SettingsKeys
    private var retouchBaseline: [String: Any] = [:]
    @Published public private(set) var selectedRetouchFaceIndex: Int?
    @Published public private(set) var retouchTargets: [RetouchTarget] = []

    private var retouchPreview: CORetouchFaceDetectionManager.Preview?
    private var previewRequest: DispatchWorkItem?
    private var previewRequestID: UUID?
    @Published public private(set) var retouchPreviewFailed = false

    public func prepareRetouchSelector() {
        guard let variant = currentVariant, variant.portraitLoadingError == nil,
              let image = variant.image, !image.path.isEmpty, !isDetectingRetouchFaces, retouchPreview == nil else { return }
        let url = URL(fileURLWithPath: image.path)
        let generation = DataCoreManager.shared.databaseGeneration
        let requestID = UUID()
        previewRequestID = requestID
        isDetectingRetouchFaces = true
        retouchPreviewFailed = false
        previewRequest = CORetouchFaceDetectionManager.shared.preview(at: url, needsDetection: retouchTargets.isEmpty) {
            [weak self, weak variant, weak image] preview in
            guard let self, self.previewRequestID == requestID else { return }
            self.previewRequest = nil
            self.previewRequestID = nil
            self.isDetectingRetouchFaces = false
            guard let variant, self.currentVariant === variant, variant.isAlive,
                  let image, variant.image === image, URL(fileURLWithPath: image.path) == url,
                  DataCoreManager.shared.databaseGeneration == generation else { return }
            self.flushPendingAdjustments()
            self.retouchPreview = preview
            self.retouchPreviewFailed = preview == nil
            self.restoreRetouchSelection(for: variant)
            self.refreshToolValues()
        }
    }

    public func retouchThumbnail(for target: RetouchTarget) -> CGImage? {
        guard let image = retouchPreview?.image else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let side = min(width, height, max(target.rect.width * width, target.rect.height * height) * 1.18)
        let x = min(width - side, max(0, target.rect.midX * width - side / 2))
        let y = min(height - side, max(0, target.rect.midY * height - side / 2))
        return image.cropping(to: CGRect(x: x, y: y, width: side, height: side).integral)
    }

    public struct RetouchTarget: Equatable, Identifiable {
        public let id: Int
        public let rect: CGRect
    }

    private func restoreRetouchSelection(for variant: VariantBase?) {
        let saved = variant.flatMap { inspectionStates.object(forKey: $0)?.selectedFace }
        let records = RetouchKeys.records(in: variant?.mcVariant) ?? []
        retouchTargets = records.prefix(32).enumerated().compactMap { id, record in
            guard let rect = record[RetouchKeys.face] as? CGRect, !rect.isEmpty,
                  CGRect(x: 0, y: 0, width: 1, height: 1).contains(rect) else { return nil }
            return RetouchTarget(id: id, rect: rect)
        }.sorted { a, b in
            if a.rect.midX != b.rect.midX { return a.rect.midX < b.rect.midX }
            return a.rect.midY == b.rect.midY ? a.id < b.id : a.rect.midY < b.rect.midY
        }
        if records.isEmpty, let preview = retouchPreview {
            retouchTargets = preview.faces.enumerated().map { RetouchTarget(id: $0.offset, rect: $0.element.faceRect) }
        }
        detectedRetouchFaceCount = retouchTargets.count
        selectedRetouchFaceIndex = retouchTargets.firstIndex { $0.rect == saved }
    }

    private var selectedTarget: RetouchTarget? {
        guard let index = selectedRetouchFaceIndex, retouchTargets.indices.contains(index) else { return nil }
        return retouchTargets[index]
    }

    // Per-face retouch records are independent of the sixteen editable
    // adjustment layers. Hiding a record preserves all of its overrides.
    private func portraitIndices(_ rows: [[String: Any]]) -> [Int] {
        let targets = selectedTarget.map { [$0] } ?? retouchTargets
        return targets.compactMap { target in
            guard rows.indices.contains(target.id),
                  rows[target.id][RetouchKeys.face] as? CGRect == target.rect,
                  rows[target.id][CORetouchFaceDetectionManager.Geometry.key] is Data else { return nil }
            return target.id
        }
    }

    var retouchVisible: Bool? {
        guard let rows = RetouchKeys.records(in: currentVariant?.mcVariant) else { return nil }
        let indices = portraitIndices(rows)
        guard !indices.isEmpty else { return nil }
        return indices.contains { rows[$0][RetouchKeys.hidden] as? Bool != true }
    }

    func toggleRetouchVisibility() {
        guard let variant = currentVariant, !variant.isReadOnly, let model = variant.mcVariant else { return }
        flushPendingAdjustments()
        guard let visible = retouchVisible, var rows = RetouchKeys.records(in: model) else { return }
        let before = COVariantHistorySnapshot(variant: variant)
        for i in portraitIndices(rows) {
            if visible { rows[i][RetouchKeys.hidden] = true }
            else { rows[i].removeValue(forKey: RetouchKeys.hidden) }
        }
        model.setObject(rows, forKey: RetouchKeys.retouchingLayers)
        variant.isModified = true
        guard persistNativeControls(on: variant, before: before) else { return }
        restoreRetouchSelection(for: variant)
        COUndoRedoManager.shared.pushState(for: variant, actionName: visible ? "Hide retouching" : "Show retouching")
        NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
    }

    private var selectedRetouchValues: [String: Any] {
        guard let target = selectedTarget,
              let rows = RetouchKeys.records(in: currentVariant?.mcVariant),
              rows.indices.contains(target.id), rows[target.id][RetouchKeys.face] as? CGRect == target.rect else { return [:] }
        var values: [String: Any] = [:]
        for (column, key) in RetouchKeys.FaceRecord.variantKeysByColumn {
            values[key] = rows[target.id][column]
        }
        return values
    }

    /// The displayed index is left-to-right. IDs retain the original record order.
    public func selectRetouchFace(_ index: Int?) {
        guard let variant = currentVariant, selectedRetouchFaceIndex != index else { return }
        if let index, !retouchTargets.indices.contains(index) { return }
        flushPendingAdjustments()
        selectedRetouchFaceIndex = index
        inspectionState(for: variant).selectedFace = selectedTarget?.rect
        refreshToolValues()
    }

    private func commitRetouchChanges(on variant: VariantBase, model: MCVariant) {
        let values = retouchingValues
        let changed = values.filter { key, value in
            (value as? NSNumber) != (retouchBaseline[key] as? NSNumber)
        }
        guard !changed.isEmpty else { return }
        let target = selectedTarget
        if let preview = retouchPreview, !preview.faces.isEmpty,
           (RetouchKeys.records(in: model) ?? []).isEmpty {
            let size = CGSize(width: preview.image.width, height: preview.image.height)
            model.setObject(CORetouchFaceDetectionManager.makeRecords(faces: preview.faces, imageSize: size,
                                                                     exifOrientation: preview.exifOrientation),
                            forKey: RetouchKeys.retouchingLayers)
        }
        if let target {
            guard let rows = RetouchKeys.records(in: model),
                  rows.indices.contains(target.id), rows[target.id][RetouchKeys.face] as? CGRect == target.rect else { return }
        } else {
            for (key, value) in changed { model.setObject(value, forKey: key) }
        }
        CORetouchFaceDetectionManager.refreshRetouchingLayerRecords(on: variant, values: changed,
                                                                    recordIndex: target?.id)
        retouchBaseline = values
    }

    public func resetIndividualRetouch() {
        guard let variant = currentVariant, !variant.isReadOnly, let model = variant.mcVariant,
              let target = selectedTarget else { return }
        flushPendingAdjustments()
        guard var rows = RetouchKeys.records(in: model),
              rows.indices.contains(target.id), rows[target.id][RetouchKeys.face] as? CGRect == target.rect else { return }
        var changed = false
        for column in RetouchKeys.FaceRecord.variantKeysByColumn.keys {
            if rows[target.id].removeValue(forKey: column) != nil { changed = true }
        }
        guard changed else { return }
        let before = COVariantHistorySnapshot(variant: variant)
        model.setObject(rows, forKey: RetouchKeys.retouchingLayers)
        variant.isModified = true
        refreshToolValues()
        guard persistNativeControls(on: variant, before: before) else { return }
        COUndoRedoManager.shared.pushState(for: variant, actionName: "Reset individual adjustments")
        NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
    }

    private weak var repairEditingVariant: VariantBase?

    public func detectAndApplyPortraitRetouch() {
        guard let variant = currentVariant, !variant.isReadOnly, !isDetectingRetouchFaces else { return }
        isDetectingRetouchFaces = true
        CORetouchFaceDetectionManager.shared.runAIPortraitRetouch(for: variant) { [weak self] count in
            guard let self, self.currentVariant === variant else { return }
            self.restoreRetouchSelection(for: variant)
            self.detectedRetouchFaceCount = count
            self.isDetectingRetouchFaces = false
            self.refreshToolValues()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        }
    }

    public func addRepairArrow(
        at destination: CGPoint,
        type: RepairArrow.ArrowType,
        radius: CGFloat = 0.02,
        hardness: Float = 0.5,
        opacity: Float = 1
    ) {
        guard let variant = currentVariant, let image = variant.image else { return }
        guard let activeLayer = variant.activeLayer, (activeLayer.type == .heal || activeLayer.type == .clone),
              activeLayer.nativeMaskAsset?.coverMetadata == nil else {
            print("[AdjustmentToolController] Cannot add repair arrow to non-retouch layer")
            return
        }
        
        let clampedRadius = max(0.001, radius)
        let clampedHardness = max(0, min(1, hardness))
        let clampedOpacity = max(0, min(1, opacity))
        let source = RetouchEngine.shared.autoPickSource(
            for: destination,
            brushRadius: clampedRadius,
            hardness: clampedHardness,
            opacity: clampedOpacity,
            existingArrows: activeLayer.repairArrows.map(Self.nativeSearchArrow),
            in: image
        )
        COUndoRedoManager.shared.performGrouped(
            for: variant,
            actionName: type == .heal ? "Heal Retouch" : "Clone Retouch"
        ) {
            let arrow = RepairArrow(
                source: source,
                destination: destination,
                type: type,
                radius: clampedRadius,
                hardness: clampedHardness,
                opacity: clampedOpacity
            )
            activeLayer.repairArrows.append(arrow)
            activeLayer.objectWillChange.send()
            variant.isModified = true
        }
        NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        print("[AdjustmentToolController] Added \(type) repair arrow to \(activeLayer.name)")
    }
    
    public func resetRetouching() {
        guard let variant = currentVariant, let activeLayer = variant.activeLayer,
              activeLayer.nativeMaskAsset?.coverMetadata == nil else { return }
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Reset Retouching") {
            activeLayer.repairArrows.removeAll()
            activeLayer.objectWillChange.send()
            variant.isModified = true
        }
        NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        print("[AdjustmentToolController] Reset retouching for \(activeLayer.name)")
    }

    /// The selected native repair arrow (the original's selectedRepairArrowID
    /// surface), owned here so the Layers inspector's actions share it with
    /// the Viewer.
    @Published var nativeRepairArrowSelection: NativeRepairArrowSelection?

    public func autoPickSource(for arrow: RepairArrow) {
        guard let variant = currentVariant,
              let image = variant.image,
              variant.activeLayer?.nativeMaskAsset?.coverMetadata == nil,
              variant.activeLayer?.repairArrows.contains(where: { $0.id == arrow.id }) == true else { return }
        let others = variant.activeLayer?.repairArrows.filter { $0.id != arrow.id } ?? []
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Auto-Pick Repair Source") {
            arrow.sourcePoint = RetouchEngine.shared.autoPickSource(
                for: arrow.destinationPoint,
                brushRadius: arrow.radius,
                hardness: arrow.hardness,
                opacity: arrow.opacity,
                existingArrows: others.map(Self.nativeSearchArrow),
                in: image
            )
            variant.activeLayer?.objectWillChange.send()
            variant.isModified = true
        }
        NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
    }

    /// The native "Auto-Pick Source": re-run the decoded analysis for the
    /// selected Cover arrow's destination and move its Vec source in one
    /// history item - the same source-move session a manual drag commits.
    /// The raw-canvas geometry is rebuilt exactly as the render pipeline
    /// builds it (the raster IS the raw grid, and the orientation comes
    /// from the process settings), guarded by the pipeline's own
    /// native-geometry condition.
    @discardableResult
    public func autoPickNativeRepairSource() -> Bool {
        guard let selection = nativeRepairArrowSelection,
              let variant = currentVariant, !variant.isReadOnly,
              let layer = variant.activeLayer, selection.matches(variant: variant, layer: layer),
              let asset = layer.nativeMaskAsset, selection.asset == asset,
              let arrows = asset.coverMetadata?.arrows, arrows.indices.contains(selection.index),
              let image = variant.image else { return false }
        let settings = toProcessSettings()
        let orientation = settings.geometry.nativeCanvasOrientation
        guard orientation != nil || (settings.geometry.rotation == 0 && !settings.flipHorizontal
                && !settings.flipVertical),
              let geometry = NativeRawCanvasGeometry(rawWidth: asset.raster.width,
                                                     rawHeight: asset.raster.height,
                                                     rotation: orientation?.rotation ?? 0,
                                                     flip: orientation?.flip ?? .none),
              let inputs = NativeRepairAutoPickInputs.rePick(arrowIndex: selection.index, arrows: arrows,
                                                             zoneBoxes: asset.storedRepairZoneBoxes(),
                                                             rawSize: geometry.rawSize,
                                                             geometry: geometry) else { return false }
        // The re-pick simulates the arrow's next stroke with the
        // process-wide drawing revision the stroke's BeginPath would
        // capture (the shared counter, not a fixed seed).
        let picked = RetouchEngine.shared.autoPickNativeSource(
            for: inputs.target, brushRadius: inputs.brushRadius, hardness: 1, opacity: 1,
            existingArrows: inputs.existingArrows, rawZoneBoxes: inputs.rawZoneBoxes,
            rawSize: inputs.rawSize, drawing: asset.raster,
            drawingRevision: RetouchEngine.shared.drawingRevision(), in: image)
        guard let source = geometry.rawPixel(fromNormalizedImagePoint: picked),
              let session = try? NativeCoverArrowSourceSession(variant: variant, layer: layer,
                                                                index: selection.index) else { return false }
        flushPendingAdjustments()
        guard (try? session.commitSource(source)) == true, let installed = layer.nativeMaskAsset else {
            session.cancel()
            return false
        }
        nativeRepairArrowSelection = NativeRepairArrowSelection(variant: variant, layer: layer,
                                                                asset: installed, index: selection.index)
        return true
    }

    /// The arrow's own values for the native search's cover mask and reuse pass.
    private static func nativeSearchArrow(_ arrow: RepairArrow) -> RetouchEngine.ExistingArrow {
        RetouchEngine.ExistingArrow(
            source: arrow.sourcePoint,
            destination: arrow.destinationPoint,
            radius: arrow.radius,
            hardness: arrow.hardness,
            opacity: arrow.opacity
        )
    }

    public func beginRepairArrowEditing() {
        guard let variant = currentVariant, variant.activeLayer?.nativeMaskAsset?.coverMetadata == nil else { return }
        endRepairArrowEditing()
        repairEditingVariant = variant
        COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Move Repair Arrow")
    }

    public func repairArrowDidChange() {
        guard let variant = repairEditingVariant, variant.isAlive,
              variant.activeLayer?.nativeMaskAsset?.coverMetadata == nil else { return }
        variant.activeLayer?.objectWillChange.send()
        variant.isModified = true
        NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
    }

    public func endRepairArrowEditing() {
        guard let variant = repairEditingVariant else { return }
        COUndoRedoManager.shared.endGrouping(for: variant)
        repairEditingVariant = nil
    }

    public func resetCrop() {
        self.cropRect = .zero
        self.isCropOrientationSwapped = false
        // Also reset ratio index to Unconstrained if needed, or keep it. 
        // Capture One usually keeps the ratio but clears the box.
        self.commitChanges(to: currentVariant)
    }

    public func invertCrop() {
        let current = self.cropRect
        guard current != .zero else { return }
        
        self.isCropOrientationSwapped.toggle()
        
        // Swap width and height
        self.cropRect = CGRect(x: current.minX, y: current.minY, width: current.height, height: current.width)
        self.commitChanges(to: currentVariant)
    }

    @MainActor public func syncFocusPoint() {
        syncFocusPoint(to: AppCommandCenter.shared.selectedVariantsForExport)
    }

    func syncFocusPoint(to selection: [VariantBase]) {
        guard let currentVariant, selection.contains(where: { $0 === currentVariant }) else { return }
        for variant in selection where variant !== currentVariant && variant.isAlive && !variant.isReadOnly {
            inspectionState(for: variant).point = focusPoint
        }
    }

    public func resetVignetting() {
        self.vignettingAmount = 0.0
        self.vignettingMethod = 0
        self.commitChanges(to: currentVariant)
    }

    public func resetDehaze() {
        flushPendingAdjustments()
        if let variant = currentVariant, COAdjustmentResetService.shared.resetNativeTool(variant, id: "Dehaze") { return }
        self.dehazeAmount = 0.0
        self.dehazeColor = .gray
        self.commitChanges(to: currentVariant)
    }

    public func autoLevels() {
        print("[AdjustmentToolController] Auto Levels triggered.")
        // Simulation: adjust points to standard 0-255 range if needed
        self.commitChanges(to: currentVariant)
    }

    public func commitLinearGradient(_ gradient: LinearGradientMask) {
        // Native compounds route through the measured update-or-add dispatch
        // inside GradientMaskEditor.applyLinear; covers/Luma still refuse there.
        cancelGradientPreview()
        defer { currentLinearGradient = nil; currentRadialGradient = nil }
        guard let variant = currentVariant else { return }
        do {
            if try GradientMaskEditor.applyLinear(gradient, to: variant) { notifyMaskUpdated() }
        } catch {
            reportGradientFailure(error, variant: variant)
        }
    }

    public func commitRadialGradient(_ gradient: RadialGradientMask) {
        // Native compounds route through the measured update-or-add dispatch
        // inside GradientMaskEditor.applyRadial; covers/Luma still refuse there.
        cancelGradientPreview()
        defer { currentLinearGradient = nil; currentRadialGradient = nil }
        guard let variant = currentVariant else { return }
        do {
            if try GradientMaskEditor.applyRadial(gradient, to: variant) { notifyMaskUpdated() }
        } catch {
            reportGradientFailure(error, variant: variant)
        }
    }

    public func previewLinearGradient(_ gradient: LinearGradientMask) {
        previewGradient { layer, size in
            try GradientMaskGeometry.parameters(linear: gradient, dimensions: size, previous: layer.nativeProceduralParameters)
        }
    }

    public func previewRadialGradient(_ gradient: RadialGradientMask) {
        previewGradient { layer, size in
            try GradientMaskGeometry.parameters(radial: gradient, dimensions: size, previous: layer.nativeProceduralParameters)
        }
    }

    public func cancelGradientPreview() {
        gradientPreviewJob?.cancel()
        gradientPreviewJob = nil
        gradientPreviewLayer?.clearMaskPreview(owner: gradientPreviewOwner)
        gradientPreviewLayer = nil
        notifyMaskUpdated()
    }

    private func previewGradient(_ make: (LayerBase, GradientMaskGeometry.Dimensions) throws -> NativeMaskArchive.ProceduralParameters) {
        // MEASURED (COMPOSITE_NOTES.md "The gradient tool's app-level
        // commit"): the original's tool commit routes through the mask
        // object's component API (maskByUpdatingOrAddingComponent:error:),
        // never flattening a native compound/Luma root. The update-or-add
        // policy is measured and ported (applyToolGradient), so the drag
        // preview now shows the SAME composed result in memory for native
        // targets; covers still refuse exactly like the commit.
        guard let variant = currentVariant, variant.isAlive, !variant.isReadOnly,
              let layer = variant.activeLayer, layer.type == .adjustment else {
            cancelGradientPreview()
            return
        }
        if let previous = gradientPreviewLayer, previous !== layer { cancelGradientPreview() }
        let nativeAsset: NativeMaskAsset?
        if let asset = layer.nativeMaskAsset, asset.kind == .composite || asset.kind == .luma {
            nativeAsset = asset
        } else if layer.nativeMaskAsset != nil {
            // A cover asset: the commit's toolTarget refuses it; the preview
            // shows nothing rather than a composition the commit cannot make.
            return
        } else {
            nativeAsset = nil
        }
        do {
            let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
            let parameters = try make(layer, size)
            let target = GradientMaskInteractionTarget(variant: variant, layer: layer)
            gradientPreviewJob?.cancel()
            let job = GradientMaskPreviewJob()
            gradientPreviewJob = job
            gradientPreviewLayer = layer
            // Coalesce queued requests; a running full-resolution CPU raster is
            // discarded on cancellation, never published into another layer.
            // TODO(native performance parity): GPU/cooperative in-kernel cancellation.
            gradientPreviewQueue.async { [weak self, weak variant, weak layer] in
                guard !job.isCancelled else { return }
                let result = Result { () -> NativeMaskArchive.Raster in
                    if let nativeAsset {
                        return try GradientMaskEditor.toolPreviewRaster(parameters, of: nativeAsset, size: size)
                    }
                    return try parameters.raster(width: size.width, height: size.height)
                }
                guard !job.isCancelled else { return }
                DispatchQueue.main.async {
                    guard let self, let variant, let layer, !job.isCancelled,
                          self.gradientPreviewJob === job else { return }
                    guard target.matches(self.currentVariant) else {
                        self.cancelGradientPreview()
                        return
                    }
                    switch result {
                    case .success(let raster):
                        if layer.setMaskPreview(raster.pixels.map { Float($0) / 255 }, width: raster.width,
                                                height: raster.height, owner: self.gradientPreviewOwner) {
                            self.notifyMaskUpdated()
                            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
                        }
                    case .failure(let error):
                        self.cancelGradientPreview()
                        self.reportGradientFailure(error, variant: variant)
                    }
                }
            }
        } catch {
            cancelGradientPreview()
            reportGradientFailure(error, variant: variant)
        }
    }

    private func reportGradientFailure(_ error: Error, variant: VariantBase) {
        NotificationCenter.default.post(name: .COLayerPersistenceDidFail, object: variant,
                                        userInfo: ["message": error.localizedDescription])
    }

    // MARK: - Hardware Controllers (INT-005)
    
    public func handleHardwareAction(actionID: String, delta: Double) {
        // Ensure we execute on the main thread since we are mutating @Published properties
        DispatchQueue.main.async {
            switch actionID {
            case "adjustExposure":
                self.exposure = max(-4.0, min(4.0, self.exposure + Float(delta)))
            case "adjustContrast":
                self.contrast = max(-50.0, min(50.0, self.contrast + Float(delta)))
            case "adjustKelvin":
                self.kelvin = max(800.0, min(14000.0, self.kelvin + Float(delta)))
            default:
                print("[AdjustmentToolController] Unhandled hardware action: \(actionID)")
            }
            // The @Published state change will automatically trigger `commitChanges()`
            // because of the Combine observers setup in `init()`.
        }
    }
}
