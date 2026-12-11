import AppKit
import Foundation
import SwiftUI
import AppCoreShared

/// Reconstructed Interactor for managing browser selection and navigation (UI-005).
/// Based on disassembly of _TtC13AppCoreShared22ImageBrowserInteractor.
public class ImageBrowserInteractor: ObservableObject {
    
    @Published public var selectedVariants: Set<String> = [] // Set of Variant UUIDs
    @Published public var primaryVariantUUID: String?
    
    private var allVariants: [VariantBase] = []
    
    public init() {}
    
    public func updateDataSource(with images: [ImageBase]) {
        updateVariants(images.flatMap(\.variants))
    }

    func updateVariants(_ variants: [VariantBase]) {
        allVariants = variants
        let available = Set(allVariants.map(\.variantUUID))
        selectedVariants.formIntersection(available)
        ensureSelectedAnchor()
    }

    @discardableResult
    func selectItems(_ variantIDs: Set<String>) -> VariantBase? {
        setSelection(allVariants.filter { variantIDs.contains($0.variantUUID) })
    }

    /// Maps image-based selection from legacy callers to variant UUIDs.
    public func selectImages(_ imageUUIDs: Set<String>, from images: [ImageBase]) {
        setSelection(images.filter { imageUUIDs.contains($0.imageUUID) }.compactMap(\.primaryVariant))
    }

    @discardableResult
    private func setSelection(_ variants: [VariantBase]) -> VariantBase? {
        selectedVariants = Set(variants.map(\.variantUUID))
        primaryVariantUUID = variants.first?.variantUUID
        return variants.first
    }

    /// A context action targets the selection only when the clicked image belongs to it.
    public func actionVariants(for image: ImageBase, in images: [ImageBase]) -> [VariantBase] {
        guard let current = image.primaryVariant else { return [] }
        return actionVariants(for: current, among: images.compactMap(\.primaryVariant))
    }

    func actionVariants(for variant: VariantBase) -> [VariantBase] {
        actionVariants(for: variant, among: allVariants)
    }

    private func actionVariants(for current: VariantBase, among variants: [VariantBase]) -> [VariantBase] {
        guard selectedVariants.contains(current.variantUUID) else { return [current] }
        let selected = variants.filter { selectedVariants.contains($0.variantUUID) }
        return selected.isEmpty ? [current] : selected
    }
    
    func selectFromBrowser(_ variant: VariantBase, current: VariantBase?,
                           modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) -> VariantBase? {
        select(variant: variant, isMultiSelect: modifiers.contains(.command),
               isRangeSelect: modifiers.contains(.shift), current: current)
    }

    /// Returns the variant the Viewer should show after the selection changes.
    @discardableResult
    public func select(variant: VariantBase, isMultiSelect: Bool, isRangeSelect: Bool,
                       current: VariantBase? = nil) -> VariantBase? {
        if isRangeSelect, let primary = primaryVariantUUID,
           selectRange(from: primary, to: variant.variantUUID) {
            return variant
        }
        if isMultiSelect {
            if selectedVariants.contains(variant.variantUUID) {
                selectedVariants.remove(variant.variantUUID)
                ensureSelectedAnchor()
                if let current, selectedVariants.contains(current.variantUUID) { return current }
                return allVariants.first { $0.variantUUID == primaryVariantUUID }
            } else {
                selectedVariants.insert(variant.variantUUID)
                primaryVariantUUID = variant.variantUUID
            }
        } else {
            selectedVariants = [variant.variantUUID]
            primaryVariantUUID = variant.variantUUID
        }
        return variant
    }

    private func ensureSelectedAnchor() {
        if let primaryVariantUUID, selectedVariants.contains(primaryVariantUUID) { return }
        primaryVariantUUID = allVariants.first { selectedVariants.contains($0.variantUUID) }?.variantUUID
    }

    private func selectRange(from startUUID: String, to endUUID: String) -> Bool {
        let uuids = allVariants.map { $0.variantUUID }
        guard let startIndex = uuids.firstIndex(of: startUUID),
              let endIndex = uuids.firstIndex(of: endUUID) else { return false }
        
        let rangeStart = min(startIndex, endIndex)
        let rangeEnd = max(startIndex, endIndex)
        
        let rangeUUIDs = uuids[rangeStart...rangeEnd]
        selectedVariants.formUnion(rangeUUIDs)
        return true
    }
    
    public func clearSelection() {
        selectedVariants.removeAll()
        primaryVariantUUID = nil
    }
}
