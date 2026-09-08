import Foundation
import Combine
import AppCoreShared

/// Reconstructed ViewModel for Match Look Tool (v16.5+).
public class MatchLookViewModel: ObservableObject {
    @Published public var isMatching: Bool = false
    private let controller = COMatchLookController.shared
    
    public var selectedReferenceVariant: VariantBase? {
        didSet {
            controller.referenceVariant = selectedReferenceVariant
        }
    }
    
    public init() {
        controller.$isProcessing
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: &$isMatching)
    }
    
    public func matchExposureAndColor(to variants: [VariantBase]) {
        controller.applyToSelection(targets: variants)
    }
}
