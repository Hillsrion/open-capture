import Foundation
import SwiftUI
import ImageCore
import DataCore
import AppCoreShared
import Vision

public final class COFaceDetectionService {
    public static let shared = COFaceDetectionService()

    private init() {}

    public func detectFace(in image: CGImage) -> CGRect? {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        guard (try? handler.perform([request])) != nil,
              let face = request.results?.max(by: {
                  $0.boundingBox.width * $0.boundingBox.height
                      < $1.boundingBox.width * $1.boundingBox.height
              }) else { return nil }
        return Self.topLeftRect(fromVisionRect: face.boundingBox)
    }

    static func topLeftRect(fromVisionRect rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
    }
}

public struct CullGroup: Identifiable {
    public let id = UUID()
    public let name: String
    public var variants: [VariantBase]
}

/// Legacy similarity grouping retained for callers predating TimeBasedGroupingEngine.
public class COSimilarityGroupingEngine {
    public static let shared = COSimilarityGroupingEngine()
    
    public func group(variants: [VariantBase], similarity: Double) -> [CullGroup] {
        // TODO(original parity): replace this legacy round-robin compatibility API
        // with SimilarityCalculator's recovered bitmap descriptor. Cull View uses
        // the faithful metadata/time engine instead of this path.
        guard !variants.isEmpty else { return [] }
        
        let numberOfGroups = max(1, Int(Double(variants.count) * (1.0 - similarity)))
        var groups: [CullGroup] = (0..<numberOfGroups).map { CullGroup(name: "Group \($0 + 1)", variants: []) }
        
        for (index, variant) in variants.enumerated() {
            let groupIndex = index % numberOfGroups
            groups[groupIndex].variants.append(variant)
        }
        
        return groups
    }
}

public class COCullViewController: ObservableObject {
    @Published public var isGroupingEnabled: Bool = false {
        didSet { updateGroups() }
    }
    @Published public var groupingInterval: TimeBasedGroupingInterval = .auto {
        didSet { updateGroups() }
    }
    @Published public var showFaceFocus: Bool = true
    @Published public var groups: [CullGroup] = []
    @Published public var selectedGroup: CullGroup?
    @Published public var allVariants: [VariantBase] = []
    
    public let groupingEngine = TimeBasedGroupingEngine.shared
    
    public init() {}
    
    public func loadVariants(_ variants: [VariantBase]) {
        self.allVariants = variants
        updateGroups()
    }
    
    private func updateGroups() {
        if isGroupingEnabled {
            groups = groupingEngine.group(variants: allVariants, interval: groupingInterval)
            if !groups.contains(where: { $0.id == selectedGroup?.id }) {
                selectedGroup = groups.first
            }
        } else {
            groups = []
            selectedGroup = nil
        }
    }
}
