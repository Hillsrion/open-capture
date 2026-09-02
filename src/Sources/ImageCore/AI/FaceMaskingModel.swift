import CoreML

/// Reconstructed wrapper for FaceMaskingModel CoreML model.
/// Used for precise skin and face segmentation.
public class FaceMaskingModelInput: MLFeatureProvider {
    
    /// Input image as MLMultiArray
    public var input: MLMultiArray
    
    /// Region of Interest (ROIs) for specific face detection
    public var rois: MLMultiArray
    
    public var featureNames: Set<String> {
        return ["input", "rois"]
    }
    
    public func featureValue(for featureName: String) -> MLFeatureValue? {
        if featureName == "input" {
            return MLFeatureValue(multiArray: input)
        } else if featureName == "rois" {
            return MLFeatureValue(multiArray: rois)
        }
        return nil
    }
    
    public init(input: MLMultiArray, rois: MLMultiArray) {
        self.input = input
        self.rois = rois
    }
}

/// Output wrapper for FaceMaskingModel.
public class FaceMaskingModelOutput: MLFeatureProvider {
    
    public let provider: MLFeatureProvider
    
    /// Resulting segmentation mask
    public var output: MLMultiArray {
        return provider.featureValue(for: "output")!.multiArrayValue!
    }
    
    public var featureNames: Set<String> {
        return provider.featureNames
    }
    
    public func featureValue(for featureName: String) -> MLFeatureValue? {
        return provider.featureValue(for: featureName)
    }
    
    public init(features: MLFeatureProvider) {
        self.provider = features
    }
}

/// Main class for FaceMaskingModel inference.
public class FaceMaskingModel {
    
    public let model: MLModel
    
    public class var urlOfModelInThisBundle: URL? {
        let bundle = Bundle.module
        return bundle.url(forResource: "FaceMaskingModel", withExtension: "mlmodelc")
            ?? bundle.url(forResource: "Resources/FaceMaskingModel", withExtension: "mlmodelc")
    }
    
    public init(model: MLModel) {
        self.model = model
    }
    
    public convenience init(configuration: MLModelConfiguration = AIConfiguration.default) throws {
        guard let url = type(of: self).urlOfModelInThisBundle else {
            throw NSError(
                domain: "ImageCore.AI",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "FaceMaskingModel.mlmodelc not found in bundle."]
            )
        }
        let model = try MLModel(contentsOf: url, configuration: configuration)
        self.init(model: model)
    }
    
    public func prediction(input: FaceMaskingModelInput) throws -> FaceMaskingModelOutput {
        let outFeatures = try model.prediction(from: input)
        return FaceMaskingModelOutput(features: outFeatures)
    }
}
