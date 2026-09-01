import SwiftUI
import Combine
import AppCoreShared
import ImageCore

/// Reconstructed Keystone Controller (UI-204).
/// Manages the 4-point interactive guides and the perspective warp state.
public class COKeystoneController: ObservableObject {
    public static let shared = COKeystoneController()
    
    @Published public var points: KeystonePoints {
        didSet {
            if !isLoadingVariant { syncWithAdjustmentController() }
        }
    }
    @Published public var mode: KeystoneMode = .verticalAndHorizontal
    @Published public var amount: Double = 100.0 {
        didSet {
            if !isLoadingVariant { syncWithAdjustmentController() }
        }
    }
    @Published public var isVisible: Bool = false
    private var isLoadingVariant = false
    
    public enum KeystoneMode: Int, CaseIterable {
        case vertical = 0
        case horizontal = 1
        case verticalAndHorizontal = 2
    }
    
    private init() {
        // Initialize with default 4 points in a normalized quad
        self.points = KeystonePoints(
            p0: CGPoint(x: 0.2, y: 0.2), // Top Left
            p1: CGPoint(x: 0.8, y: 0.2), // Top Right
            p2: CGPoint(x: 0.2, y: 0.8), // Bottom Left
            p3: CGPoint(x: 0.8, y: 0.8)  // Bottom Right
        )
    }
    
    public func updatePoint(_ index: Int, to location: CGPoint) {
        switch index {
        case 0: points.p0 = location
        case 1: points.p1 = location
        case 2: points.p2 = location
        case 3: points.p3 = location
        default: break
        }
    }
    
    public func resetPoints() {
        self.points = KeystonePoints(
            p0: CGPoint(x: 0.2, y: 0.2),
            p1: CGPoint(x: 0.8, y: 0.2),
            p2: CGPoint(x: 0.2, y: 0.8),
            p3: CGPoint(x: 0.8, y: 0.8)
        )
    }

    public func prepareForEditing(from adjustment: AdjustmentToolController) {
        isLoadingVariant = true
        if let storedPoints = adjustment.keystonePoints {
            points = storedPoints
        }
        amount = adjustment.keystoneAmount
        isLoadingVariant = false
    }
    
    public func apply() {
        print("[COKeystoneController] Applying keystone correction based on points: \(points), Amount: \(amount)")
        AdjustmentToolController.shared.applyKeystone()
    }
    
    private func syncWithAdjustmentController() {
        let adjustment = AdjustmentToolController.shared
        adjustment.keystonePoints = points
        adjustment.keystoneAmount = amount

        let leftVertical = atan2(points.p2.x - points.p0.x, points.p2.y - points.p0.y)
        let rightVertical = atan2(points.p3.x - points.p1.x, points.p3.y - points.p1.y)
        let topHorizontal = atan2(points.p1.y - points.p0.y, points.p1.x - points.p0.x)
        let bottomHorizontal = atan2(points.p3.y - points.p2.y, points.p3.x - points.p2.x)
        let radiansToDegrees = 180.0 / Double.pi

        if mode != .horizontal {
            adjustment.keystoneTiltX = max(
                -45,
                min(45, Double((leftVertical - rightVertical) * 0.5) * radiansToDegrees)
            )
        }
        if mode != .vertical {
            adjustment.keystoneTiltY = max(
                -45,
                min(45, Double((topHorizontal - bottomHorizontal) * 0.5) * radiansToDegrees)
            )
        }
        adjustment.keystoneSkew = max(
            -100,
            min(100, Double((leftVertical + rightVertical) * 0.5) * radiansToDegrees)
        )
    }
}
