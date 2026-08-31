import Foundation
import ImageCore

/// Translates AppCoreShared models into ImageCore settings for rendering.
/// Based on _TtC12AppCoreShared16ExportTranslator metadata.
public class ExportTranslator {
    
    public init() {}
    
    public func translate(variant: VariantBase, recipe: OutputRecipe) -> (IC_ProcessSettings, IC_ExportSettings) {
        var processSettings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        var exportSettings = IC_ExportSettings()

        // The recipe's output profile is the final transform after the variant's input profile.
        processSettings.outputProfileID = recipe.iccProfile
        
        // 2. Translate Export specific settings from Recipe
        exportSettings.quality = Int32(recipe.jpegQuality)
        
        switch recipe.format {
        case .jpeg: exportSettings.format = 0
        case .tiff: exportSettings.format = 1
        case .png:  exportSettings.format = 2
        case .psd:  exportSettings.format = 3
        case .dng:  exportSettings.format = 4
        }
        
        exportSettings.iccProfilePath = recipe.iccProfile
        exportSettings.bitsPerChannel = Int32(recipe.bitsPerChannel)
        exportSettings.compression = Int32(recipe.tiffCompression.rawValue)
        exportSettings.scaleMode = Int32(recipe.scaleType.rawValue)
        exportSettings.scaleValue = recipe.scaleValue
        exportSettings.scaleHeight = recipe.scaleHeight
        exportSettings.neverUpscale = recipe.neverUpscale
        exportSettings.resolution = recipe.resolution
        exportSettings.includeCopyrightMetadata = recipe.includeCopyrightMetadata
        exportSettings.includeGPSMetadata = recipe.includeGPSMetadata
        exportSettings.includeCameraMetadata = recipe.includeCameraMetadata
        exportSettings.watermarkType = Int32(recipe.watermarkType.rawValue)
        exportSettings.watermarkText = ExportNaming().evaluate(
            format: recipe.watermarkText,
            for: variant,
            recipe: recipe
        )
        exportSettings.watermarkImagePath = recipe.watermarkImagePath
        exportSettings.watermarkOpacity = Float(recipe.watermarkOpacity / 100)
        exportSettings.watermarkScale = Float(recipe.watermarkScale / 100)
        exportSettings.watermarkPlacementH = Int32(recipe.watermarkPlacementH)
        exportSettings.watermarkPlacementV = Int32(recipe.watermarkPlacementV)
        exportSettings.watermarkFontName = recipe.watermarkFontName
        exportSettings.watermarkFontSize = Float(recipe.watermarkFontSize)
        
        return (processSettings, exportSettings)
    }
}
