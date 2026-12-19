import AppCoreShared
import AppKit
import DataCore
import Foundation
import ImageCore

extension AdjustmentToolController {
    private static let skipOptions = "OpenC1.skipLCCOptions"
    private static let wideAngle = "OpenC1.wideAngleLCC"

    @MainActor public func createLCCProfile(for target: VariantBase? = nil, showOptions: Bool = false) {
        guard let variant = target ?? currentVariant, !variant.isReadOnly, lccTaskID == nil else { return }
        flushPendingAdjustments()
        let defaults = UserDefaults.standard
        var technical = defaults.bool(forKey: Self.wideAngle)
        if showOptions || !defaults.bool(forKey: Self.skipOptions) {
            let alert = NSAlert()
            alert.messageText = "Create LCC Options"
            alert.informativeText = "Make sure that the values in the Lens Correction tool are correct before creating an LCC."
            let wide = NSButton(checkboxWithTitle: "Include Wide Angle Lens Correction Data", target: nil, action: nil)
            wide.state = technical ? .on : .off
            let dust = NSButton(checkboxWithTitle: "Include Dust Removal Information", target: nil, action: nil)
            dust.isEnabled = false
            dust.toolTip = "Dust removal is unavailable for this calibration."
            let stack = NSStackView(views: [dust, wide])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.frame.size = stack.fittingSize
            alert.accessoryView = stack
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don't show again"
            alert.addButton(withTitle: "Create")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            technical = wide.state == .on
            defaults.set(technical, forKey: Self.wideAngle)
            defaults.set(alert.suppressionButton?.state == .on, forKey: Self.skipOptions)
        }
        beginLCCAnalysis(for: variant, technical: technical)
    }

    func cancelLCCAnalysis() {
        lccTaskID = nil
    }

    /// The Browser can invoke this on a non-primary variant. Never retarget
    /// completion to whichever thumbnail happens to be selected later.
    package func beginLCCAnalysis(for variant: VariantBase, technical: Bool) {
        guard lccTaskID == nil, !variant.isReadOnly else { return }
        flushPendingAdjustments()
        guard let url = variant.image?.maskingImageURL, let version = RawImageEngine.SourceVersion(at: url) else {
            reportLCC("The original RAW is offline.", for: variant)
            return
        }
        let generation = DataCoreManager.shared.databaseGeneration
        let request = UUID()
        let selection = currentVariant
        let previous = variant.mcVariant?.properties.filter { LCCAdjustment.keys.contains($0.key) } ?? [:]
        lccTaskID = request
        lccMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try LCCCalibration.analyze(at: url, technical: technical) }
            DispatchQueue.main.async { [weak self, weak variant, weak selection] in
                guard let self, self.lccTaskID == request else { return }
                self.lccTaskID = nil
                guard let variant, variant.isAlive, !variant.isReadOnly, self.currentVariant === selection,
                      generation == DataCoreManager.shared.databaseGeneration,
                      variant.image?.maskingImageURL == url, RawImageEngine.SourceVersion(at: url) == version,
                      let model = variant.mcVariant,
                      NSDictionary(dictionary: previous).isEqual(to: model.properties.filter { LCCAdjustment.keys.contains($0.key) })
                else { return }
                do {
                    let analysis = try result.get()
                    let profile = try LCCAdjustment(displayName: url.deletingPathExtension().lastPathComponent,
                                                    data: analysis.archive)
                    try self.commitLCC(profile, to: variant)
                    switch analysis.exposure {
                    case .normal: break
                    case .clipped: self.reportLCC("The LCC reference contains clipped highlights.", for: variant)
                    case .poor: self.reportLCC("The LCC reference is underexposed.", for: variant)
                    }
                } catch { self.reportLCC(error.localizedDescription, for: variant) }
            }
        }
    }

    func reportLCC(_ text: String, for variant: VariantBase) {
        if variant === currentVariant { lccMessage = text }
        else { DispatchQueue.main.async { AppCommandCenter.shared.notice = AppNotice(title: "LCC", message: text) } }
    }

    package func commitLCC(_ profile: LCCAdjustment?, to variant: VariantBase) throws {
        if currentVariant === variant { flushPendingAdjustments() }
        try LCCAdjustment.apply(profile, to: variant)
        if currentVariant === variant {
            lccMessage = nil
            refreshToolValues()
        }
        variant.objectWillChange.send()
        NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
    }

    func changeLCC(color: Bool? = nil, uniform: Bool? = nil, amount: Double? = nil) {
        guard let variant = currentVariant else { return }
        do {
            guard let profile = try LCCAdjustment.current(on: variant) else { return }
            try commitLCC(LCCAdjustment(id: profile.id, displayName: profile.displayName, data: profile.data,
                                        color: color ?? profile.color, uniform: uniform ?? profile.uniform,
                                        amount: amount ?? profile.amount), to: variant)
        } catch { reportLCC(error.localizedDescription, for: variant) }
    }
}
