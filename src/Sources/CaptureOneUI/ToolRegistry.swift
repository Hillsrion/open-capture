import SwiftUI
import AppCoreShared
import ImageCore

public enum ToolRuntimeSupport {
    case implemented
    case adapter
    case unavailable
}

public struct ToolRegistryContext {
    public let config: ToolConfiguration
    public let adjustmentController: AdjustmentToolController
    public let session: SessionBase
    public let recipeManager: OutputRecipeManager
    public let batchQueue: BatchQueue
    public let keywordCache: DocumentKeywordCache

    public init(
        config: ToolConfiguration,
        adjustmentController: AdjustmentToolController,
        session: SessionBase,
        recipeManager: OutputRecipeManager,
        batchQueue: BatchQueue,
        keywordCache: DocumentKeywordCache
    ) {
        self.config = config
        self.adjustmentController = adjustmentController
        self.session = session
        self.recipeManager = recipeManager
        self.batchQueue = batchQueue
        self.keywordCache = keywordCache
    }
}

public enum ToolRegistry {
    public static func support(for toolID: String) -> ToolRuntimeSupport {
        entry(for: toolID).support
    }

    public static func view(for toolID: String, context: ToolRegistryContext) -> AnyView {
        entry(for: toolID).build(context)
    }

    private static func entry(for toolID: String) -> ToolEntry {
        switch toolID {
        case "Library":
            return .implemented { context in AnyView(LibraryToolView(session: context.session)) }
        case "BatchRename":
            return .implemented { _ in AnyView(BatchRenameToolView()) }
        case "CloudTransfer":
            return .implemented { _ in AnyView(CloudTransferToolView()) }
        case "MetadataFilters":
            return .implemented { context in
                AnyView(FilterToolView(predicate: Binding(
                    get: { context.adjustmentController.activePredicate },
                    set: { context.adjustmentController.activePredicate = $0 }
                )))
            }
        case "Keywords":
            return .implemented { context in AnyView(KeywordsAssignmentToolView(context: context)) }
        case "KeywordLibrary":
            return .implemented { context in AnyView(KeywordInspectorTool(cache: context.keywordCache)) }
        case "Metadata":
            return .implemented { context in
                AnyView(MetadataInspectorView(adjustmentController: context.adjustmentController))
            }
        case "Camera", "CameraSettings":
            return .implemented { _ in AnyView(CameraToolView()) }
        case "NextCaptureNaming":
            return .implemented { _ in AnyView(NextCaptureNamingToolView()) }
        case "NextCaptureAdjustments":
            return .implemented { _ in AnyView(NextCaptureAdjustmentsToolView()) }
        case "NextCaptureLocation":
            return .implemented { context in AnyView(NextCaptureLocationToolView(config: context.config)) }
        case "NextCaptureMetadata":
            return .implemented { context in AnyView(NextCaptureMetadataToolView(config: context.config)) }
        case "NextCaptureKeywords":
            return .implemented { context in AnyView(NextCaptureKeywordsToolView(config: context.config)) }
        case "LCC":
            return .implemented { context in AnyView(LCCToolView(controller: context.adjustmentController)) }
        case "LivePreviewComposition", "LivePreviewAdjustments", "LivePreviewInfoTool", "CameraFocus":
            return .unavailable(toolID)
        case "AdjustmentsClipboard":
            return .implemented { context in AnyView(AdjustmentsClipboardToolView(config: context.config)) }
        case "NegativeFilm":
            return .implemented { _ in AnyView(NegativeFilmToolView()) }
        case "Normalize":
            return .implemented { _ in AnyView(NormalizeToolView()) }
        case "NextCaptureBackup":
            return .implemented { context in AnyView(NextCaptureBackupToolView(config: context.config)) }
        case "Overlay":
            return .implemented { _ in AnyView(OverlayToolView()) }
        case "LiveForStudio":
            return .implemented { _ in AnyView(LiveForStudioToolView()) }
        case "ExposureEvaluation":
            return .implemented { context in AnyView(ExposureEvaluationToolView(adjustmentController: context.adjustmentController, config: context.config)) }
        case "Histogram":
            return .implemented { context in AnyView(HistogramToolView(controller: context.adjustmentController)) }
        case "ColorReadouts":
            return .implemented { _ in AnyView(ColorReadoutsToolView()) }
        case "LocalAdjustments":
            return .implemented { context in
                AnyView(VariantInspector(controller: context.adjustmentController, toolID: toolID, title: "Layers") {
                    LayerInspectorView(variant: $0)
                })
            }
        case "FocusMask":
            return .implemented { _ in AnyView(FocusMaskToolView()) }
        case "StyleBrushes":
            return .implemented { _ in AnyView(StyleBrushesToolView()) }
        case "LumaRange":
            return .implemented { context in AnyView(LumaRangeInspectorLauncher(adjustmentController: context.adjustmentController)) }
        case "MatchLook":
            return .implemented { context in AnyView(MatchLookToolView(controller: context.adjustmentController)) }
        case "CaptureOneLive":
            return .implemented { _ in AnyView(CaptureOneLiveToolView()) }
        case "RetouchSelector":
            return .implemented { context in AnyView(RetouchSelectorToolView(controller: context.adjustmentController)) }
        case "RetouchFaceSkin", "RetouchFaces":
            return .implemented { context in AnyView(RetouchFaceSkinToolView(controller: context.adjustmentController)) }
        case "BlemishRemoval":
            return .implemented { context in AnyView(BlemishRemovalToolView(controller: context.adjustmentController)) }
        case "EvenSkin":
            return .implemented { context in AnyView(EvenSkinToolView(controller: context.adjustmentController)) }
        case "RetouchTeethWhitening", "RetouchTeeth":
            return .adapter { context in
                AnyView(RetouchTeethToolView(controller: context.adjustmentController, toolID: toolID))
            }
        case "RetouchEyeBrightening", "RetouchEyes":
            return .adapter { context in
                AnyView(RetouchEyesToolView(controller: context.adjustmentController, toolID: toolID))
            }
        case "SmartAdjustments":
            return .implemented { context in AnyView(SmartAdjustmentsToolView(controller: context.adjustmentController)) }
        case "Process":
            // Legacy Quick tab. ProcessInspectorTool.nib contains a summary
            // table, distinct from ExportDialogProcessInspectorTool.
            return .adapter { context in
                AnyView(COToolSection("Process Summary", toolID: toolID) {
                    ProcessSummaryToolView(
                        recipeManager: context.recipeManager,
                        batchQueue: context.batchQueue,
                        variants: context.adjustmentController.currentVariant.map { [$0] } ?? []
                    ).summary
                })
            }
        case "ProcessSummary":
            return .implemented { context in
                AnyView(ProcessSummaryToolView(
                    recipeManager: context.recipeManager,
                    batchQueue: context.batchQueue,
                    variants: context.adjustmentController.currentVariant.map { [$0] } ?? []
                ))
            }
        case "OutputCrossRecipeTokensInspectorTool":
            return .implemented { _ in AnyView(CrossRecipeTokensToolView()) }
        case "ProcessHistory":
            return .implemented { context in AnyView(ProcessHistoryToolView(batchQueue: context.batchQueue)) }
        case "WhiteBalance":
            return .implemented { context in AnyView(WhiteBalanceToolView(controller: context.adjustmentController)) }
        case "Exposure":
            return .implemented { context in AnyView(ExposureToolView(controller: context.adjustmentController)) }
        case "ShadowHighlight":
            return .implemented { context in AnyView(HDRToolView(controller: context.adjustmentController)) }
        case "Levels":
            return .implemented { context in AnyView(LevelsInspectorToolView(controller: context.adjustmentController)) }
        case "Curves":
            return .implemented { context in AnyView(CurvesInspectorToolView(controller: context.adjustmentController)) }
        case "SelectiveColorControl":
            return .implemented { context in AnyView(AdvancedColorEditorView(controller: context.adjustmentController)) }
        case "ColorBalance":
            return .implemented { context in AnyView(ColorBalanceToolView(controller: context.adjustmentController)) }
        case "BlackAndWhite":
            return .implemented { context in AnyView(BlackAndWhiteToolView(controller: context.adjustmentController.blackAndWhiteController)) }
        case "Clarity":
            return .implemented { context in
                AnyView(ClarityToolView(controller: COClarityToolController(adjustmentController: context.adjustmentController)))
            }
        case "Dehaze":
            return .implemented { context in
                AnyView(DehazeToolView(controller: CODehazeToolController(adjustmentController: context.adjustmentController)))
            }
        case "Vignetting":
            return .implemented { context in
                AnyView(VignettingToolView(controller: COVignettingToolController(adjustmentController: context.adjustmentController)))
            }
        case "Crop":
            return .implemented { context in AnyView(CropToolView(controller: context.adjustmentController)) }
        case "AICrop":
            return .implemented { context in AnyView(AICropToolView(controller: context.adjustmentController)) }
        case "Rotation":
            return .implemented { context in AnyView(RotationToolView(controller: context.adjustmentController)) }
        case "Perspective":
            return .implemented { _ in AnyView(KeystoneToolView()) }
        case "LensCorrection":
            return .implemented { context in
                AnyView(LensCorrectionToolView(
                    distortion: Binding(
                        get: { context.adjustmentController.lensDistortion },
                        set: { context.adjustmentController.lensDistortion = $0 }
                    ),
                    sharpnessFalloff: Binding(
                        get: { context.adjustmentController.lensSharpnessFalloff },
                        set: { context.adjustmentController.lensSharpnessFalloff = $0 }
                    ),
                    lightFalloff: Binding(
                        get: { context.adjustmentController.lensLightFalloff },
                        set: { context.adjustmentController.lensLightFalloff = $0 }
                    ),
                    shiftX: Binding(
                        get: { context.adjustmentController.lensShiftX },
                        set: { context.adjustmentController.lensShiftX = $0 }
                    ),
                    shiftY: Binding(
                        get: { context.adjustmentController.lensShiftY },
                        set: { context.adjustmentController.lensShiftY = $0 }
                    )
                ))
            }
        case "Grid":
            return .implemented { context in AnyView(GridToolView(controller: context.adjustmentController)) }
        case "Guides":
            return .implemented { context in AnyView(GuidesToolView(controller: context.adjustmentController)) }
        case "BaseCharacteristics":
            return .implemented { context in AnyView(BaseCharacteristicsToolView(controller: context.adjustmentController)) }
        case "Styles":
            return .implemented { context in AnyView(StyleInspectorTool(controller: context.adjustmentController)) }
        case "Settings":
            return .implemented { context in AnyView(SettingsToolView(config: context.config)) }
        case "Navigator":
            return .implemented { _ in AnyView(NavigatorToolView()) }
        case "Focus":
            return .implemented { _ in AnyView(FocusToolView()) }
        case "Sharpening":
            return .implemented { context in
                AnyView(SharpeningToolView(
                    amount: Binding(get: { context.adjustmentController.sharpAmount }, set: { context.adjustmentController.sharpAmount = $0 }),
                    radius: Binding(get: { context.adjustmentController.sharpRadius }, set: { context.adjustmentController.sharpRadius = $0 }),
                    threshold: Binding(get: { context.adjustmentController.sharpThreshold }, set: { context.adjustmentController.sharpThreshold = $0 }),
                    halo: Binding(get: { context.adjustmentController.sharpHalo }, set: { context.adjustmentController.sharpHalo = $0 })
                ))
            }
        case "Noise":
            return .implemented { context in
                AnyView(NoiseReductionToolView(
                    luminance: Binding(get: { context.adjustmentController.nrLuminance }, set: { context.adjustmentController.nrLuminance = $0 }),
                    details: Binding(get: { context.adjustmentController.nrDetails }, set: { context.adjustmentController.nrDetails = $0 }),
                    color: Binding(get: { context.adjustmentController.nrColor }, set: { context.adjustmentController.nrColor = $0 }),
                    singlePixel: Binding(get: { context.adjustmentController.nrSinglePixel }, set: { context.adjustmentController.nrSinglePixel = $0 })
                ))
            }
        case "Film Grain":
            return .implemented { context in AnyView(FilmGrainToolView(controller: context.adjustmentController)) }
        case "SpotRemoval":
            return .implemented { _ in AnyView(SpotRemovalToolView()) }
        case "LensColorCorrections":
            return .implemented { _ in AnyView(LensColorCorrectionsToolView()) }
        case "Moire":
            return .implemented { context in AnyView(MoireToolView(controller: context.adjustmentController)) }
        case "Annotations":
            return .implemented { context in
                AnyView(VariantInspector(controller: context.adjustmentController, toolID: toolID, title: "Annotations") {
                    AnnotationsInspectorTool(variant: $0)
                })
            }
        case "ExportDialogRecipeList":
            return .implemented { context in AnyView(ExportRecipesToolView(recipeManager: context.recipeManager)) }
        case "ExportLocation":
            return .implemented { context in AnyView(ExportLocationToolView(recipeManager: context.recipeManager)) }
        case "ExportNaming":
            return .implemented { context in
                AnyView(ExportNamingToolView(
                    recipeManager: context.recipeManager,
                    selectedVariant: context.adjustmentController.currentVariant
                ))
            }
        case "FormatAndSize":
            return .implemented { context in AnyView(ExportFormatToolView(recipeManager: context.recipeManager)) }
        case "OutputMetadata":
            return .implemented { context in AnyView(ExportMetadataToolView(recipeManager: context.recipeManager)) }
        case "Watermark":
            return .implemented { context in AnyView(ExportWatermarkToolView(recipeManager: context.recipeManager)) }
        case "ExportQueue":
            return .implemented { context in AnyView(ExportQueueToolView(batchQueue: context.batchQueue)) }
        case "OutputContentCredentials":
            return .implemented { _ in AnyView(ExportContentCredentialsToolView()) }
        case "OutputAdjustments":
            return .implemented { context in AnyView(ExportSharpeningToolView(recipeManager: context.recipeManager)) }
        case "ExportProcess":
            return .implemented { context in
                AnyView(ExportProcessToolView(
                    recipeManager: context.recipeManager,
                    batchQueue: context.batchQueue,
                    controller: context.adjustmentController
                ))
            }
        case "ImporterFilters":
            return .implemented { context in AnyView(ImporterFiltersToolView(config: context.config)) }
        case "ImportFileInfo":
            return .implemented { context in AnyView(ImportFileInfoToolView(config: context.config)) }
        case "FaceFocus":
            return .implemented { context in AnyView(FaceFocusToolView(config: context.config)) }
        case "TimeBasedGrouping":
            return .implemented { context in AnyView(TimeBasedGroupingToolView(config: context.config)) }
        default:
            return .unavailable(toolID)
        }
    }
}

private struct ToolEntry {
    let support: ToolRuntimeSupport
    let build: (ToolRegistryContext) -> AnyView

    static func implemented(_ build: @escaping (ToolRegistryContext) -> AnyView) -> ToolEntry {
        ToolEntry(support: .implemented, build: build)
    }

    static func adapter(_ build: @escaping (ToolRegistryContext) -> AnyView) -> ToolEntry {
        ToolEntry(support: .adapter, build: build)
    }

    static func unavailable(_ toolID: String) -> ToolEntry {
        ToolEntry(support: .unavailable) { _ in
            AnyView(UnavailableToolView(toolID: toolID))
        }
    }
}

/// Propagate the actual fallback through type-erased and nested inspectors.
/// A collapsed tool still has this state even when its text is hidden.
struct UnavailableToolIDs: PreferenceKey {
    static var defaultValue: Set<String> { [] }

    static func reduce(value: inout Set<String>, nextValue: () -> Set<String>) {
        value.formUnion(nextValue())
    }
}

public struct UnavailableToolView: View {
    let toolID: String

    public init(toolID: String) {
        self.toolID = toolID
    }

    private var title: String {
        switch toolID {
        case "CameraFocus": return "Camera Focus"
        case "ImageServer": return "Capture Pilot"
        case "LivePreviewFocusMeterTool": return "Focus Meter"
        case "LivePreviewComposition": return "Live View Composition"
        case "LivePreviewAdjustments": return "Live View Adjustments"
        case "LivePreviewInfoTool": return "Live View Info"
        default: return toolID
        }
    }

    public var body: some View {
        COToolSection(title, toolID: toolID, showDefaultActions: false) {
            Text("Unavailable in this version of Open C1")
                .font(.system(size: 11))
                .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .preference(key: UnavailableToolIDs.self, value: [toolID])
    }
}

private struct LevelsInspectorToolView: View {
    @ObservedObject var controller: AdjustmentToolController
    // Unlike Curves, Levels has no Luma tab. Changing tabs is a UI action.
    @State private var channel = 0
    @ObservedObject private var histogram: ViewerHistogram

    init(controller: AdjustmentToolController) {
        self.controller = controller
        histogram = controller.levelsHistogram
    }

    var body: some View {
        POLevelsControl(
            blackPointRGB: $controller.levelsBlackPointRGB,
            whitePointRGB: $controller.levelsWhitePointRGB,
            midtoneRGB: $controller.levelsMidtoneRGB,
            targetBlackRGB: $controller.levelsTargetBlackRGB,
            targetWhiteRGB: $controller.levelsTargetWhiteRGB,
            blackPointR: $controller.levelsBlackPointR,
            whitePointR: $controller.levelsWhitePointR,
            midtoneR: $controller.levelsMidtoneR,
            targetBlackR: $controller.levelsTargetBlackR,
            targetWhiteR: $controller.levelsTargetWhiteR,
            blackPointG: $controller.levelsBlackPointG,
            whitePointG: $controller.levelsWhitePointG,
            midtoneG: $controller.levelsMidtoneG,
            targetBlackG: $controller.levelsTargetBlackG,
            targetWhiteG: $controller.levelsTargetWhiteG,
            blackPointB: $controller.levelsBlackPointB,
            whitePointB: $controller.levelsWhitePointB,
            midtoneB: $controller.levelsMidtoneB,
            targetBlackB: $controller.levelsTargetBlackB,
            targetWhiteB: $controller.levelsTargetWhiteB,
            histogram: .constant(histogram.value),
            selectedChannel: $channel,
            isNegative: controller.negativeFilmEnabled
        )
        .modifier(HistogramSampler(controller: controller, histogram: histogram,
                                   source: channel == 0 ? .commonLevels : .separateLevels))
    }
}

private struct CurvesInspectorToolView: View {
    @ObservedObject var controller: AdjustmentToolController

    var body: some View {
        POCurvesControl(
            pointsRGB: $controller.curvesPointsRGB,
            pointsLuma: $controller.curvesPointsLuma,
            pointsRed: $controller.curvesPointsRed,
            pointsGreen: $controller.curvesPointsGreen,
            pointsBlue: $controller.curvesPointsBlue,
            selectedChannel: $controller.curvesSelectedChannel,
            isNegative: controller.negativeFilmEnabled
        )
    }
}

private struct VariantInspector<Content: View>: View {
    @ObservedObject var controller: AdjustmentToolController
    let toolID: String
    let title: String
    let content: (VariantBase) -> Content

    var body: some View {
        if let variant = controller.currentVariant {
            content(variant)
        } else {
            COToolSection(title, toolID: toolID, showDefaultActions: false) {
                Text("No image selected")
                    .font(.system(size: 11))
                    .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
        }
    }
}
