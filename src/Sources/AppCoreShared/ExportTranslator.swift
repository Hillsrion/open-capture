import Foundation
import ImageCore

/// Translates AppCoreShared models into ImageCore settings for rendering.
/// Based on _TtC12AppCoreShared16ExportTranslator metadata.
public class ExportTranslator {
    
    public init() {}
    
    public func translate(variant: VariantBase, recipe: OutputRecipe) -> (IC_ProcessSettings, IC_ExportSettings) {
        var processSettings = IC_ProcessSettings()
        var exportSettings = IC_ExportSettings()
        
        // 1. Translate Basic Adjustments from Variant's MCVariant
        if let mc = variant.mcVariant {
            processSettings.exposure = Float((mc.objectForKey("ZEXPOSURE") as? Double) ?? 0.0)
            processSettings.contrast = Float((mc.objectForKey("ZCONTRAST") as? Double) ?? 0.0)
            processSettings.brightness = Float((mc.objectForKey("ZBRIGHTNESS") as? Double) ?? 0.0)
            processSettings.saturation = Float((mc.objectForKey("ZSATURATION") as? Double) ?? 0.0)
            
            processSettings.whiteBalanceTemperature = (mc.objectForKey("ZWB_TEMP") as? Double) ?? 5000.0
            processSettings.whiteBalanceTint = (mc.objectForKey("ZWB_TINT") as? Double) ?? 0.0
            processSettings.colorBalance = ColorBalanceStorage.settings(from: mc)
        }
        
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
        
        return (processSettings, exportSettings)
    }
}
