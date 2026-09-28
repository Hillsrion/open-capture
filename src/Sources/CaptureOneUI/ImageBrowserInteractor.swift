import Foundation
import SwiftUI
import AppCoreShared
import Combine

/// Reconstructed Interactor for managing browser selection and navigation (UI-005).
/// Based on disassembly of _TtC13AppCoreShared22ImageBrowserInteractor.
public class ImageBrowserInteractor: ObservableObject {
    
    @Published public var selectedVariants: Set<String> = [] // Set of Variant UUIDs
    @Published public var primaryVariantUUID: String?
    
    private var cancellables = Set<AnyCancellable>()
    private var allVariants: [VariantBase] = []
    
    public init() {}
    
    public func updateDataSource(with images: [ImageBase]) {
        self.allVariants = images.flatMap { $0.variants }
        let available = Set(allVariants.map(\.variantUUID))
        selectedVariants.formIntersection(available)
        if let primaryVariantUUID, !available.contains(primaryVariantUUID) {
            self.primaryVariantUUID = selectedVariants.first
        }
    }

    /// Table selections are image UUIDs; the rest of the Browser tracks variant UUIDs.
    public func selectImages(_ imageUUIDs: Set<String>, from images: [ImageBase]) {
        let selected = images.filter { imageUUIDs.contains($0.imageUUID) }
            .compactMap(\.primaryVariant)
        selectedVariants = Set(selected.map(\.variantUUID))
        primaryVariantUUID = selected.first?.variantUUID
    }

    /// A context action targets the selection only when the clicked image belongs to it.
    public func actionVariants(for image: ImageBase, in images: [ImageBase]) -> [VariantBase] {
        guard let current = image.primaryVariant else { return [] }
        guard selectedVariants.contains(current.variantUUID) else { return [current] }
        let selected = images.compactMap(\.primaryVariant)
            .filter { selectedVariants.contains($0.variantUUID) }
        return selected.isEmpty ? [current] : selected
    }
    
    /// Handles a click on a variant cell.
    public func select(variant: VariantBase, isMultiSelect: Bool, isRangeSelect: Bool) {
        if isRangeSelect, let primary = primaryVariantUUID {
            // Range selection logic
            selectRange(from: primary, to: variant.variantUUID)
        } else if isMultiSelect {
            // Toggle selection
            if selectedVariants.contains(variant.variantUUID) {
                selectedVariants.remove(variant.variantUUID)
            } else {
                selectedVariants.insert(variant.variantUUID)
                primaryVariantUUID = variant.variantUUID
            }
        } else {
            // Single selection
            selectedVariants = [variant.variantUUID]
            primaryVariantUUID = variant.variantUUID
        }
    }
    
    private func selectRange(from startUUID: String, to endUUID: String) {
        let uuids = allVariants.map { $0.variantUUID }
        guard let startIndex = uuids.firstIndex(of: startUUID),
              let endIndex = uuids.firstIndex(of: endUUID) else { return }
        
        let rangeStart = min(startIndex, endIndex)
        let rangeEnd = max(startIndex, endIndex)
        
        let rangeUUIDs = uuids[rangeStart...rangeEnd]
        selectedVariants.formUnion(rangeUUIDs)
    }
    
    public func clearSelection() {
        selectedVariants.removeAll()
        primaryVariantUUID = nil
    }
}
