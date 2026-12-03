import Foundation
import Combine
import ImageCore
import AppCoreShared

/// High-fidelity Match Look Controller (AI-204).
/// Coordinates AI color grading transfer from reference images.
public class COMatchLookController: ObservableObject {
    public static let shared = COMatchLookController()
    
    @Published public var referenceVariant: VariantBase?
    @Published public var impact: Float = 100.0
    @Published public var isProcessing: Bool = false

    @Published public var matchExposure = true
    @Published public var matchWhiteBalance = true
    @Published public var matchBrightness = true
    @Published public var matchContrast = true
    @Published public var matchSaturation = true
    @Published public var matchHDRHighlightsShadows = true
    @Published public var matchHDRWhitesBlacks = true
    @Published public var matchColorBalanceHMS = true
    @Published public var matchColorBalanceMaster = true
    @Published public var matchColorEditor = true
    @Published public var matchLevels = true
    @Published public var matchLumaCurve = true
    @Published public var matchColorChannelCurves = true
    @Published public var matchBlackAndWhite = true
    @Published public var lastError: String?

    // Measured BLOCKED(original parity): the layer-based application contract exists -
    // MatchLookIC2MC carries processSettingsMatchLookLayerIndex/variantLookLayerIndex
    // (adjustmentsFromSettingsContainer:... 0x1e5650, settingsContainerFromSettingsContainer:
    // ... 0x1e584c, bridging through translateMatchLookOutputToMc:) - but the batch
    // normalization and automatic-white-balance jobs run through the Main-side
    // MatchLookJobManager (stripped Swift) and its AppCoreShared
    // MatchLookJobManagerProtocol implementation; those contracts are not
    // statically recoverable, so the controls stay absent rather than approximated.

    private let gradingEngine = COColorGradingEngine.shared
    
    private init() {}
    
    /// Sets the current selection as the reference for Match Look.
    public func setSelectionAsReference() {
        if let current = AdjustmentToolController.shared.currentVariant {
            self.referenceVariant = current
            print("[MatchLook] Reference set to: \(current.variantUUID)")
        }
    }
    
    /// Clears the reference.
    public func clearReference() {
        self.referenceVariant = nil
        lastError = nil
    }

    public var adjustmentOptions: MatchLookAdjustmentOptions {
        var options: MatchLookAdjustmentOptions = []
        if matchExposure { options.insert(.exposure) }
        if matchWhiteBalance { options.insert(.whiteBalance) }
        if matchBrightness { options.insert(.brightness) }
        if matchContrast { options.insert(.contrast) }
        if matchSaturation { options.insert(.saturation) }
        if matchHDRHighlightsShadows { options.insert(.hdrHighlightShadow) }
        if matchHDRWhitesBlacks { options.insert(.hdrWhiteBlack) }
        if matchColorBalanceHMS { options.insert(.colorBalanceHMS) }
        if matchColorBalanceMaster { options.insert(.colorBalanceMaster) }
        if matchColorEditor { options.insert(.basicColorEdits) }
        if matchLevels { options.insert(.targetLevels) }
        if matchLumaCurve { options.insert(.lumaCurve) }
        if matchColorChannelCurves { options.insert(.colorChannelCurves) }
        if matchBlackAndWhite { options.insert(.blackAndWhite) }
        return options
    }
    
    /// Applies the look from the reference to the target variants.
    public func applyToSelection(targets: [VariantBase]) {
        guard let reference = referenceVariant else {
            lastError = "Choose a reference variant first."
            return
        }
        let options = adjustmentOptions
        guard !options.isEmpty else {
            lastError = "Enable at least one adjustment."
            return
        }
        var seen = Set<String>()
        let uniqueTargets = targets.filter {
            $0.variantUUID != reference.variantUUID && seen.insert($0.variantUUID).inserted
        }
        guard !uniqueTargets.isEmpty else {
            lastError = "Select at least one variant other than the reference."
            return
        }

        isProcessing = true
        lastError = nil
        gradingEngine.transferGrade(
            from: reference,
            to: uniqueTargets,
            options: options,
            impact: impact / 100.0
        ) { result in
            defer { self.isProcessing = false }
            do {
                let transfers = try result.get()
                let variantsByID = Dictionary(uniqueKeysWithValues: uniqueTargets.map { ($0.variantUUID, $0) })
                let persistenceErrors = transfers.compactMap { transfer -> String? in
                    guard let target = variantsByID[transfer.targetVariantUUID] else { return nil }
                    return MatchLookAdjustmentApplier.apply(
                        transfer,
                        options: options,
                        referenceVariantUUID: reference.variantUUID,
                        to: target
                    ).persistenceError
                }
                if AdjustmentToolController.shared.currentVariant.map({ variantsByID[$0.variantUUID] != nil }) == true {
                    AdjustmentToolController.shared.refreshToolValues()
                }
                if !persistenceErrors.isEmpty {
                    self.lastError = "The look was applied, but some database values could not be saved: \(persistenceErrors.joined(separator: "; "))"
                }
                print("[MatchLook] Applied look to \(transfers.count) variants.")
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }
}
